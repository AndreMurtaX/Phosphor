#!/usr/bin/env python3
"""check-sandbox.py -- no filesystem call escapes the sandbox gate.

The engine has four execution ceilings. Three of them (MaxSteps, TimeoutMs,
MaxOutputBytes) are enforced in one place each, in the VM, so they cannot be
forgotten. The fourth -- the filesystem root -- is enforced at every call that
touches a path, which is exactly the kind of rule that rots: the next library
function that opens a file is one `SandboxAllows` away from being a hole, and
nothing would say so.

This is what says so. Every routine in engine/ and host/packages/ that reaches an
OS filesystem primitive must also ask the gate (PhosphorSandbox.SandboxAllows),
or be listed below with the reason it does not have to be.

Exit 0 = every filesystem call is gated. Exit 1 = a hole; the routine is named.

Run standalone, or through scripts/test-suite.{ps1,sh} which runs it before the
suite.
"""
import glob
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# The OS calls that reach the filesystem. Reads are here too: with a root set, a
# script must not be able to read outside it either.
PRIMITIVES = [
    'DeleteFile', 'RemoveDir', 'CreateDir', 'ForceDirectories', 'RenameFile',
    'SetCurrentDir', 'FindFirst', 'TFileStream.Create', 'OpenToRead', 'FileExists',
    'DirectoryExists', 'FileAge', 'FileSetDate', 'AssignFile', 'LoadFromFile',
    'SaveToFile', 'FileCreate', 'FileOpen',
    'GetTempFileName', 'GetTempDir', 'GetUserDir',
    # An INI file is a file. These were missing, and PhosphorConfigLib opened one
    # by path with no guard at all -- a sandboxed script could read and write an
    # .ini anywhere on the disk while file_writealltext to the same path was
    # refused. Found by an agent READING the library to document it, not by any
    # check: the gate only knows the primitives it is told about.
    'TIniFile.Create', 'TMemIniFile.Create', 'TCustomIniFile.Create',
    # A LIBRARY THAT OPENS ITS OWN FILES IS STILL OPENING A FILE. These were
    # missing, and the two packages that use them escaped the sandbox entirely:
    # a run confined by --sandbox wrote a zip and created an 8KB sqlite database
    # in C:\Dev while file_writealltext to the same place was refused. The gate
    # reported clean throughout, because it knew only the Pascal primitives and
    # TZipper and sqlite3_open are neither.
    'TZipper', 'TUnZipper', 'sqlite3_open',
    # The LCL's own loaders, for host/gui/libs below. NOT 'AddFile': it is a
    # method name common enough (TStringList, a multipart form builder, a zip
    # writer adding a STRING) that it reported nine routines that never touch a
    # path. A primitive that cries wolf teaches people to widen ALLOWED.
    'Picture.LoadFrom',
    # A PATH STORED FOR OPENSSL TO OPEN LATER. The setter is where the script's
    # string becomes a file OpenSSL reads, so the setter must ask. http_ca_file$
    # stored one with no gate until 2026-10-09 -- a confined script used an
    # outside file as its CA bundle and read the answer off the next request --
    # while http_clientcert, beside it, had always asked. Neither assignment is
    # a Pascal file call, so this list had no way to tell the two apart.
    'gCAFile :=', '.ClientCert :=', '.ClientKey :=',
    # THE OS'S OWN DOORS, declared in a unit rather than reached through the RTL
    # (round 10, 2026-10-11): file_kind$, path_canonical$ and file_getsize ask
    # kernel32 directly, and the RTL's attribute and link readers name a path
    # too. The new code was gated, but nothing here would have flagged a future
    # routine that called these without asking.
    # GetFullPathNameW is NOT here: it is arithmetic on the string, documented
    # as touching no file (it does not even check that the path exists).
    'CreateFileW', 'GetFileAttributesExW', 'GetFileAttributesW',
    'GetFinalPathNameByHandleW', 'FileGetAttr', 'FileGetSymLinkTarget',
]
# DeleteTree and CopyTree are NOT in that list: they are this project's own
# helpers and they ask the gate themselves, at every level of their recursion.

# IoGateAt is the same door at a caller's rate (round 9); IoGate calls it.
GATE = re.compile(r'\b(?:Sandbox(?:Allows|Active|ScratchPath|Root)|IoGate(?:At)?)\b')

# THE UNITS THAT OWN ioerror() ASK THROUGH IoGate, NEVER AROUND IT (ledger n10,
# d62). IoGate (engine/libs/PhosphorIoLib.pas) is SandboxAllows plus the one thing
# a refusal there owes the script: ioerror() = 5, "access denied". Before it, a
# refusal recorded 2 in one function, 3 in five, and nothing in the rest, so
# ioerror() kept the previous call's code and a script read that as this call's.
# A bare SandboxAllows in one of these units is that defect waiting to come back:
# it would gate the path and still say nothing. The one allowed call is the
# door's own body: IoGateAt since round 9, which IoGate calls at the query rate.
IOERR_UNITS = ('PhosphorIoLib.pas', 'PhosphorSysLib.pas', 'PhosphorStrListLib.pas')
BARE_ASK = re.compile(r'\bSandboxAllows\s*\(')


def bare_asks():
    """Routines in the ioerror units that ask the sandbox around IoGate."""
    bad = []
    for path in sources():
        base = os.path.basename(path)
        if base not in IOERR_UNITS:
            continue
        with open(path, encoding='utf-8') as fh:
            text = strip_comments(fh.read())
        for name, body in routines_of(text):
            if BARE_ASK.search(body) and not (base == 'PhosphorIoLib.pas' and name == 'IoGateAt'):
                bad.append('%s:%s' % (base, name))
    return bad

# A routine may skip the gate only for a reason written down here. The key is
# "<file>:<routine>"; the value is why. Anything not listed and not gated fails.
ALLOWED = {
    # ROUND 10's OWN DOORS. The kernel32 declarations carry the OS name in their
    # 'external ... name' clause and are not routines a script reaches; the
    # helpers are reached only from routines that ask the gate first.
    'PhosphorIoLib.pas:IoGetFileAttributesExW': 'a kernel32 declaration, not a routine',
    'PhosphorIoLib.pas:IoCreateFileW': 'a kernel32 declaration, not a routine',
    'PhosphorIoLib.pas:KindCreateFileW': 'a kernel32 declaration, not a routine',
    'PhosphorIoLib.pas:KindGetFileAttributesW': 'a kernel32 declaration, not a routine',
    'PhosphorIoLib.pas:KindGetFinalPathNameByHandleW': 'a kernel32 declaration, not a routine',
    'PhosphorIoLib.pas:WinFileNow': 'reached only from t_file_getsize and t_file_gettime, '
        'each of which asks IoGateAt/IoGate for the same path first',
    'PhosphorIoLib.pas:KindOpenFinal': 'reached only from KindOfWin and CanonicalWin, '
        'each of which asks IoGateAt for the path first',
    'PhosphorIoLib.pas:KindFinalName': 'reached only from KindOpenFinal (above), on a handle it opened',
    # ROUND 11's open check. Asking the gate here as well ran the sandbox's walk
    # twice per open (+70% on a sandboxed read, measured by the review).
    'PhosphorIoLib.pas:UnixKind': 'reached only from KindOfUnix, which asks IoGateAt first, '
        'and from IoSpecialKind (below)',
    'PhosphorIoLib.pas:IoSpecialKind': 'asked by a door AFTER its own gate, about the same path '
        '(a zip entry or a SQLite journal: beside the folder or the database it gated), just '
        'before its open; it opens a handle with no access rights and reads nothing',
    'PhosphorFiles.pas:OpenToRead': 'the primitive itself: its callers are the ones asked, by its name in PRIMITIVES',
    'PhosphorSandbox.pas:IsDirectoryEntry': 'part of the gate: asks what an entry is so the gate can judge it',
    'PhosphorSandbox.pas:IsLinkEntry': 'part of the gate: asks what an entry is so the gate can judge it',
    # The gate itself: these three ARE the check, so they cannot ask it.
    'PhosphorSandbox.pas:LinkTarget': 'resolves the path the gate then judges',
    'PhosphorSandbox.pas:SetSandboxRoot': 'installs the root; host-only, no script reaches it',
    'PhosphorSandbox.pas:SandboxScratchPath': 'creates the scratch dir INSIDE the root',
    # Reads of a fixed OS-owned path, with no script-supplied component: a script
    # cannot steer these anywhere, so a root would bound nothing.
    'PhosphorPlatformLib.pas:ReadFirstLine': 'reads /etc/os-release and friends; the path is a constant in this unit',
    'PhosphorPlatformLib.pas:ReadProductVersion': 'macOS only: reads SystemVersion.plist, a constant path in this unit',
    'PhosphorHttpLib.pas:LocateCABundle': 'probes the platform CA bundle list, a constant array',
    'PhosphorHttpLib.pas:initialization': 'installs the bundle LocateCABundle found in its constant '
        'list; no script has run yet',
    'PhosphorSqliteLib.pas:SqliteComplete': 'asks only whether each entry point RESOLVED '
        '(Assigned(sqlite3_open) and the rest); calls none of them and opens nothing',
    'PhosphorHttpLib.pas:ApplyClient': 'copies the certificate and key paths f_http_clientcert '
        'already gated (absolute, the same string) onto the request; no script string arrives '
        'here unjudged',
    # Routines that name a zip type without ever binding a path to it. The two
    # constructors that DO bind one ask the gate; these three are the registration
    # table, and a helper that inspects an already-open archive.
    'PhosphorZipLib.pas:RegisterZipFuncs': 'the registration table; opens nothing',
    'PhosphorZipLib.pas:ArchiveIsSafe': 'inspects an already-open TUnZipper, binds no path',
    'PhosphorZipLib.pas:ArchiveFitsBudget': 'the size half of the same inspection: adds up the '
        'declared entry sizes of an already-open TUnZipper and binds no path',
}

SCAN_DIRS = [
    os.path.join(ROOT, 'engine'),
    os.path.join(ROOT, 'engine', 'libs'),
    os.path.join(ROOT, 'host', 'packages'),
    # host/gui/libs WAS NOT SCANNED, and 17 units live there. One of them reads
    # files from disk on a path the script supplies. A directory left out of this
    # list is not a directory that passes the check -- it is one the check has
    # never looked at, and nothing said so.
    os.path.join(ROOT, 'host', 'gui', 'libs'),
]
# The hosts are deliberately NOT scanned. The sandbox bounds the SCRIPT, not the
# program that chose to run one: a host reading the file named on its own command
# line is doing its job, before any script exists to be bounded. What is scanned
# is everything a script can reach through a registered function.
SCAN_FILES = []

# A unit's INITIALIZATION and FINALIZATION sections are routines of their own
# here. Without them the code there was read as the tail of whatever routine came
# last, and judged in its name: on 2026-10-09 the unit's own
# `gCAFile := LocateCABundle()` was reported as a hole in PreferOpenSSL3Pair,
# which never touches a path -- the same misattribution the zip fixer met that
# day with a class block. A gate that names the wrong routine teaches people to
# exempt the wrong one.
ROUTINE = re.compile(r'^(?:(?:function|procedure|constructor|destructor)\s+'
                     r'([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)?)'
                     r'|(initialization|finalization)\b)',
                     re.MULTILINE)


def strip_comments(text):
    """Pascal comments and string literals out, in ONE left-to-right pass.

    Whichever opens first -- a string, a '//', a '{' or a '(*' -- decides how far
    that stretch runs, which is how the compiler reads it. This used to be four
    regex substitutions run in a fixed order, '//' first, so a '//' INSIDE a
    string literal -- 'http://' -- was taken for a comment and ate the closing
    quote, and every literal after it paired with the wrong partner: on
    2026-10-06 that hid PhosphorHttpLib's LocateCABundle from this gate entirely
    (ledger n26). check-boundary.py found the same ordering defect in the boundary
    checks; this is the same class, in a gate that had not been asked. Line
    breaks inside a comment are kept, so a routine header stays on its line."""
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "'":
            j = i + 1
            while j < n:
                if text[j] == "'":
                    if j + 1 < n and text[j + 1] == "'":
                        j += 2
                        continue
                    break
                if text[j] == '\n':          # a Pascal literal never spans a line
                    break
                j += 1
            out.append("''")
            i = j + 1 if j < n and text[j] == "'" else j
            continue
        if c == '/' and text.startswith('//', i):
            j = text.find('\n', i)
            i = n if j < 0 else j
            continue
        if c == '{':
            j = text.find('}', i + 1)
            end = n if j < 0 else j + 1
            out.append('\n' * text.count('\n', i, end) or ' ')
            i = end
            continue
        if c == '(' and text.startswith('(*', i):
            j = text.find('*)', i + 2)
            end = n if j < 0 else j + 2
            out.append('\n' * text.count('\n', i, end) or ' ')
            i = end
            continue
        out.append(c)
        i += 1
    return ''.join(out)


def routines_of(text):
    """Split into top-level routine bodies. A nested helper's calls count against
    the routine that encloses it -- conservative on purpose: the enclosing
    routine is where the guard belongs anyway."""
    marks = [(m.start(), m.group(1) or m.group(2)) for m in ROUTINE.finditer(text)]
    for i, (pos, name) in enumerate(marks):
        end = marks[i + 1][0] if i + 1 < len(marks) else len(text)
        yield name, text[pos:end]


def sources():
    seen = set()
    for d in SCAN_DIRS:
        if not os.path.isdir(d):
            continue
        for fn in sorted(os.listdir(d)):
            if fn.endswith('.pas'):
                p = os.path.join(d, fn)
                if p not in seen:
                    seen.add(p)
                    yield p
    for p in SCAN_FILES:
        if os.path.isfile(p) and p not in seen:
            seen.add(p)
            yield p



# --- no test may name a filesystem root and a removal in the same breath -------
_SEP = r'\\/'          # both separators, spelled once
ROOT_ARG = re.compile(
    r'dir_delete\s*\(\s*(?:'
    r'"\s*"'                          # the empty path, or whitespace only
    r'|"[' + _SEP + r']+"'            # a bare separator: the filesystem root
    r'|"[A-Za-z]:[' + _SEP + r']*"'   # C:  C:\  C:/  C:\\ ...
    r'|"[A-Za-z]:"\s*\+'              # "C:" + something
    r'|bs\$'                          # the bare-separator variable this tree uses
    r')')

# The patterns above catch a root only when it LOOKS like one. "C:/.",
# "C:/dir/.." and "//server/share/.." are the same directories written so that
# they do not, which is the whole reason the guard in engine/PhosphorSandbox.pas
# stopped being a textual rule. This gate had the same weakness and gets the same
# fix: pull the literal argument out and RESOLVE it before judging it.
LITERAL_ARG = re.compile(r'''dir_delete\s*\(\s*(?:"([^"]*)"|'([^']*)')''')


def resolves_to_a_root(text):
    """Does this path literal name a filesystem root, in ANY spelling?

    The mirror, in Python, of IsPerilousPath: collapse the '.' and '..' segments
    and ask whether what is left is nothing but a volume -- a drive, a share, a
    server -- with no directory under it. '..' at the top is clamped, exactly as
    FExpand clamps it, so "C:/a/../../.." is still the drive root.

    A RELATIVE literal counts only when it is made of nothing but dot segments
    ('.', '..', './..'), which are a root when the working directory is one.
    "sub/.." is left alone: where it lands depends on the working directory, and
    a check that cries wolf teaches people to widen it (see the note on
    'Picture.LoadFrom' above -- this project has already paid for that once).
    """
    p = text.replace('/', '\\')
    if p.strip() == '':
        return True
    low = p.lower()
    # The extended-length and device spellings of a volume, written plainly:
    # "\\?\C:\" IS "C:\", and "\\?\UNC\srv\shr" IS "\\srv\shr".
    if low.startswith('\\\\?\\unc\\') or low.startswith('\\\\.\\unc\\'):
        p = '\\\\' + p[8:]
    elif ((low.startswith('\\\\?\\') or low.startswith('\\\\.\\'))
            and len(p) >= 6 and p[5] == ':'):
        p = p[4:]
    rooted = True
    if len(p) >= 2 and p[1] == ':':               # C:  C:\  C:\dir
        rest = p[2:]
    elif p.startswith('\\\\'):                    # \\server  \\server\share
        seg = [s for s in p[2:].split('\\') if s != '']
        if len(seg) <= 2:
            return True                           # a server root or a share root
        rest = '\\' + '\\'.join(seg[2:])
    elif p.startswith('\\'):                      # \dir -- the current drive
        rest = p
    else:
        rooted = False                            # relative to somewhere unknown
        rest = p
    stack = []
    for seg in rest.split('\\'):
        if seg in ('', '.'):
            continue
        if seg == '..':
            if stack:
                stack.pop()
            continue
        stack.append(seg)
    if stack:
        return False                              # a real directory survived
    return rooted or set(p) <= set('.\\ ')


def no_root_deletes():
    """A test must never CALL the recursive remover on a drive or filesystem root.

    Not because such a call would succeed -- the perilous-path rule refuses it,
    and has since the rule was written -- but because a file that contains the
    call spelled against a root is one edit, or one regression in that rule, away
    from being the disaster it was written to prove against. This project has
    already lost thirteen working trees to a defective dir_delete.

    The property is proven where it can be ASKED instead of attempted:
    tests/probe_sandbox.lpr calls SandboxAllows and IsPerilousPath, both pure
    functions that answer True or False and touch nothing.

    Comment lines are exempt -- prose explaining the history is not a call -- but
    the spelling is discouraged even there.
    """
    bad = []
    for pat in ('tests/**/*.bas', 'tests/**/*.lpr', 'examples/**/*.bas'):
        for path in glob.glob(os.path.join(ROOT, pat), recursive=True):
            for n, line in enumerate(io.open(path, encoding='utf-8',
                                             errors='ignore'), 1):
                stripped = line.strip()
                if stripped.startswith(('rem ', "'", '//', '{', '*')):
                    continue
                hit = ROOT_ARG.search(line)
                if not hit:
                    for m in LITERAL_ARG.finditer(line):
                        lit = m.group(1) if m.group(1) is not None else m.group(2)
                        if resolves_to_a_root(lit):
                            hit = m
                            break
                if hit:
                    rel = os.path.relpath(path, ROOT).replace(os.sep, '/')
                    bad.append((rel, n, stripped[:88]))
    if bad:
        print('A TEST CALLS THE RECURSIVE REMOVER ON A FILESYSTEM ROOT:')
        for rel, n, text in bad:
            print('  %s:%d  %s' % (rel, n, text))
        print('')
        print('Ask the gate instead of attempting the removal: SandboxAllows and')
        print('IsPerilousPath both answer True or False and touch nothing. See the')
        print('block in tests/probe_sandbox.lpr for the shape.')
        return False
    return True


def main():
    holes = []
    gated = 0
    unused = set(ALLOWED)
    for path in sources():
        base = os.path.basename(path)
        with open(path, encoding='utf-8') as fh:
            text = strip_comments(fh.read())
        for name, body in routines_of(text):
            hits = [p for p in PRIMITIVES if p in body]
            if not hits:
                continue
            key = '%s:%s' % (base, name)
            if key in ALLOWED:
                unused.discard(key)
                continue
            if GATE.search(body):
                gated += 1
                continue
            holes.append((key, sorted(set(hits))))

    if holes:
        print('SANDBOX HOLES -- these reach the filesystem without asking the gate:')
        for key, hits in holes:
            print('  %-52s %s' % (key, ', '.join(hits)))
        print('')
        print('Add SandboxAllows(<path>, puRead|puWrite|puDelete) to each, or list it')
        print('in ALLOWED in scripts/check-sandbox.py with the reason it is exempt.')
        return 1

    print('sandbox gate: %d routines reach the filesystem, all %d gated, '
          '%d exempt by name' % (gated + len(ALLOWED) - len(unused),
                                 gated, len(ALLOWED) - len(unused)))
    if unused:
        # A stale exemption is a rule nobody is checking any more.
        print('STALE EXEMPTIONS -- listed in ALLOWED but no longer present:')
        for key in sorted(unused):
            print('  ' + key)
        return 1

    bare = bare_asks()
    if bare:
        print('A REFUSAL THAT WOULD NOT REACH ioerror() -- these ask the sandbox')
        print('directly in a unit that owns ioerror(); ask through IoGate instead:')
        for key in bare:
            print('  ' + key)
        return 1

    # The second rule this file carries: no test may CALL the recursive remover
    # on a root. See no_root_deletes for why a passing test is not enough.
    if not no_root_deletes():
        return 1
    print('and no test calls a recursive removal on a filesystem root.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
