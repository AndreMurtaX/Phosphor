#!/usr/bin/env python3
"""check-examples.py -- every BASIC example in the documentation compiles.

WHAT THIS EXISTS FOR. coverage.py already refuses a documented name that is not
registered, in prose and inside code blocks. It cannot refuse a block whose names
are all real and whose SYNTAX is wrong, and that is not hypothetical: on
2026-09-06 four examples in the tree did not compile, two of them written that
same day, and one of them was the worked example on the dictionary page — the one
a reader is most likely to copy. Every function it called existed. `case "x" :
println …` simply is not how a case label is written, and nothing said so.

So each ```basic block is handed to the compiler. Compiled, not run: an example
may open a file, fetch a URL or show a window, and none of that belongs in a
gate. What is checked is that a reader who copies the block gets a program the
compiler accepts.

A CHEAT SHEET IS NOT A PROGRAM. A block fenced ```basic notation is a summary of
syntax rather than something to run, and is skipped. The marker rides on the
fence, so it moves with the block and cannot rot the way a list of file:line
exemptions would -- and because a renderer highlights on the first word of the
fence, the block still reads as BASIC on the page.

AND NO PROGRAM IN THE TREE CALLS A FUNCTION WITHOUT ITS PARENTHESES AS A VALUE
(ledger r1, 2026-10-08). `p$ = date$` compiles and runs with "" where the date
should be: the bare name is a variable nobody assigned. The compiler cannot
refuse it -- which names are functions depends on the host -- so `phosphor
compile --check` reports it, and this gate asks that question of every
documentation block AND of every .bas git knows (tests/negative excepted: those
exist not to compile). The corpus is where the defect class was found: a bare
call disarmed a randomness test in tests/suite/53_bounds.bas for five days. A
file that reads such a name ON PURPOSE is exempt in BARE_EXEMPT, with the reason;
an exemption that no longer fires is a failure, so the list cannot outlive what
it excuses.

AND AGAINST THE HOSTS THE CORPUS RUNS UNDER (2026-10-08, second adversarial
round). `compile --check` judges against phosphor.exe's registry, and 128 of the
153 programs run under a TEST host that registers more names of no arguments --
probe_count, server_url$, gui_test_asked and the rest -- so a bare one of those
was a variable here and never reported. The signatures those hosts register are
read from their sources (TEST_HOST_SOURCES) and handed to `--names`, the union of
all of them: a name one test host provides is a function wherever a test runs.

AND THE GALLERY IS WHOLE (2026-12-29). docs/gallery.md presents every program of
examples/. It is judged against the programs: each has a section, with the command
that runs it and a picture or the first lines of what it writes; the picture is
there; the lines are in <name>.expected, read as a terminal shows them; and the
first change it proposes, `this` -> `that`, is applied to a copy, which must hold
`this` exactly once and compile. A page of promises about files that change needs
no less.

Exit 0 = every example compiles and nothing reads a function as a variable.
Exit 1 = otherwise, each named with the compiler's own message.
"""
import glob
import io
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NOTATION = '```basic notation'
BARE_WARNING = 'read as a variable that nothing assigns'

# The sources whose registrations make the test hosts' extra names.
# THE HOSTS THE CORPUS RUNS UNDER, by name -- not every test source (2026-10-08,
# third pass). The globs this replaced also read the probes, whose engines run no
# corpus file, and brought in `done:` from a program text a probe builds, so a
# corpus file's own variable called `done` was reported as a bare call.
TEST_HOST_SOURCES = ['tests/PhosphorTestLib.pas', 'host/console/phosphortest.lpr',
                     'host/packages/phosphorpkgtest.lpr', 'host/packages/phosphorhttptest.lpr',
                     'host/gui/phosphorguitest.lpr', 'tests/PhosphorGameTestLib.pas']
REGISTRATION = re.compile(r"\.(?:Add|AddHost)\('([A-Za-z_][A-Za-z0-9_]*[$%@?]?:[n%$@?*]*)'")


def test_host_signatures():
    """Every 'name:codes' a test host registers, sorted, de-duplicated."""
    sigs = set()
    for pat in TEST_HOST_SOURCES:
        for f in glob.glob(os.path.join(ROOT, *pat.split('/'))):
            sigs.update(REGISTRATION.findall(io.open(f, encoding='utf-8',
                                                     errors='ignore').read()))
    return sorted(sigs)

# path -> why it reads a function's name as a variable on purpose.
BARE_EXEMPT = {
    'tests/suite/19_language_contract.bas':
        'pins r1 itself: `err` read bare is the global nobody set and answers 0 '
        'while `err()` answers 2 -- the contract the warning exists to report',
}


SOURCE_DIRS = [
    ('engine',), ('engine', 'libs'),
    ('host', 'console'), ('host', 'packages'), ('host', 'gui', 'libs'),
]


def newest_source():
    """When the compiler this gate uses was last changed, and which file did it."""
    newest, who = 0.0, None
    for parts in SOURCE_DIRS:
        d = os.path.join(ROOT, *parts)
        for pat in ('*.pas', '*.lpr'):
            for f in glob.glob(os.path.join(d, pat)):
                t = os.path.getmtime(f)
                if t > newest:
                    newest, who = t, os.path.relpath(f, ROOT)
    return newest, who


def phosphor():
    """The binary to compile with. Built by scripts/build; a missing one is a
    FAILURE and not a skip -- a gate that quietly does not run reads as a pass.

    AND SO IS A STALE ONE, which is the harder half. scripts/test-suite does not
    build bin/phosphor.exe -- that is scripts/build's job -- but it RUNS this
    gate, so after an engine edit the gate would compile every documentation
    example with the compiler as it was BEFORE the edit and report a pass on it.
    That is the same trap CLAUDE.md records for bin/phosphortest.exe, which is
    built by the test runners and not by build.ps1, and which produced four wrong
    conclusions in one day by being run unrebuilt.

    A binary older than the newest source it was built from is therefore an
    ERROR, not a warning: it says which file is newer, so the reader knows the
    answer is to build rather than to look for a defect. It does not build the
    binary itself -- a gate that repairs what it is measuring cannot report on
    it."""
    exe = os.path.join(ROOT, 'bin', 'phosphor.exe' if os.name == 'nt' else 'phosphor')
    if not os.path.isfile(exe):
        return None, None
    newest, who = newest_source()
    if newest > os.path.getmtime(exe):
        return None, who
    return exe, None


def docfiles():
    out = [os.path.join(ROOT, 'README.md')]
    out += sorted(glob.glob(os.path.join(ROOT, 'docs', '*.md')))
    out += sorted(glob.glob(os.path.join(ROOT, 'docs', 'libraries', '*.md')))
    return out


def blocks(path):
    """(first line number, body, is_notation) for each BASIC block."""
    lines = io.open(path, encoding='utf-8', errors='ignore').read().split('\n')
    i = 0
    while i < len(lines):
        fence = lines[i].strip().lower()
        if fence == '```basic' or fence == NOTATION:
            j = i + 1
            body = []
            while j < len(lines) and not lines[j].strip().startswith('```'):
                body.append(lines[j])
                j += 1
            yield i + 2, body, fence == NOTATION
            i = j
        i += 1


def corpus():
    """Every .bas git knows, committed or not, but not the negatives."""
    r = subprocess.run(['git', 'ls-files', '--cached', '--others', '--exclude-standard',
                        '*.bas'], cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        return None
    return sorted(p for p in set(r.stdout.split('\n'))
                  if p and not p.startswith('tests/negative/'))


def bare_names(stderr):
    """The names the r1 warning lists, or [] when it did not fire."""
    if BARE_WARNING not in stderr:
        return []
    return re.findall(r'^\s+(\S+)\s+\(first read at line \d+\)', stderr, re.M)


def main():
    exe, stale = phosphor()
    if not exe:
        if stale:
            print('FAIL  check-examples: bin/phosphor is OLDER than %s' % stale)
            print('      It would compile every example with the compiler as it')
            print('      was before that edit, and report a pass on it. Run')
            print('      scripts/build first.')
        else:
            print('FAIL  check-examples: no phosphor binary -- run scripts/build first')
        return 1

    tmp = tempfile.mkdtemp(prefix='phosphor-examples-')
    src = os.path.join(tmp, 'block.bas')
    out = os.path.join(tmp, 'block.pbc')
    names_file = os.path.join(tmp, 'test-hosts.names')
    sigs = test_host_signatures()
    if not sigs:
        print('FAIL  check-examples: no test-host registration was found in %s'
              % ', '.join(TEST_HOST_SOURCES))
        return 1
    io.open(names_file, 'w', encoding='utf-8', newline='\n').write('\n'.join(sigs) + '\n')
    # THE NAMES FILE IS ASKED FIRST, on a program with nothing in it to report:
    # a file the binary refuses (exit 2) used to make every corpus compile "fail",
    # which the loop below skips as some other runner's problem -- so a refused
    # file silently reported nothing at all (2026-10-08, third pass).
    io.open(src, 'w', encoding='utf-8', newline='\n').write('x = 1\n')
    r = subprocess.run([exe, 'compile', '--check', '--names', names_file, src, out],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode != 0:
        print('FAIL  check-examples: compile --check refused the test hosts\' names '
              '(exit %d): %s' % (r.returncode, (r.stderr or r.stdout).strip()))
        return 1
    total = compiled = skipped = 0
    bad = []
    doc_bare = []

    for doc in docfiles():
        for first, body, notation in blocks(doc):
            total += 1
            if notation:
                skipped += 1
                continue
            io.open(src, 'w', encoding='utf-8', newline='\n').write('\n'.join(body) + '\n')
            r = subprocess.run([exe, 'compile', '--check', src, out],
                               capture_output=True, text=True,
                               stdin=subprocess.DEVNULL)
            if r.returncode == 0:
                compiled += 1
                names = bare_names(r.stderr)
                if names:
                    # Reported with the corpus findings, at the line in the DOCUMENT:
                    # it compiled, so "does not compile" would be the wrong heading.
                    rel = os.path.relpath(doc, ROOT).replace(os.sep, '/')
                    at = re.search(r'\(first read at line (\d+)\)', r.stderr)
                    line = first + int(at.group(1)) - 1 if at else first
                    doc_bare.append((rel, str(line), names))
            else:
                msg = (r.stderr or r.stdout).strip().split('\n')[-1]
                msg = re.sub(r'^.*block\.bas:', '', msg)
                rel = os.path.relpath(doc, ROOT).replace(os.sep, '/')
                bad.append((rel, first, msg.strip()))

    files = corpus()
    if files is None:
        print('FAIL  check-examples: git ls-files failed; the corpus is unknown')
        return 1
    bare_bad, fired = list(doc_bare), set()
    for rel in files:
        r = subprocess.run([exe, 'compile', '--check', '--names', names_file,
                            os.path.join(ROOT, rel), out],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL)
        # A file that does not compile (exit 1) is its own runner's failure, not
        # this one's. Exit 2 is the binary REFUSING to run the check at all, which
        # is this gate's failure and is never a skip.
        if r.returncode == 2:
            print('FAIL  check-examples: compile --check refused %s: %s'
                  % (rel, (r.stderr or r.stdout).strip()))
            return 1
        names = bare_names(r.stderr) if r.returncode == 0 else []
        if not names:
            continue
        if rel in BARE_EXEMPT:
            fired.add(rel)
            continue
        line = re.search(r'\(first read at line (\d+)\)', r.stderr)
        bare_bad.append((rel, line.group(1) if line else '?', names))
    stale = sorted(set(BARE_EXEMPT) - fired)

    if bare_bad or stale:
        if bare_bad:
            print('PROGRAMS THAT READ A FUNCTION AS A VARIABLE NOTHING ASSIGNS:')
            for rel, line, names in bare_bad:
                print('  %s:%s  %s -- did you mean %s()?' % (rel, line, ', '.join(names),
                                                              names[0]))
            print('')
            print('Without its parentheses a call is read as a variable, which holds')
            print('"" or 0. Add the parentheses; if the file reads it on purpose,')
            print('exempt it in BARE_EXEMPT with the reason.')
        for rel in stale:
            print('STALE BARE_EXEMPT entry: %s no longer reads a function bare' % rel)
        if not bad:
            return 1

    if bad:
        print('EXAMPLES THAT DO NOT COMPILE:')
        for rel, first, msg in bad:
            print('  %s:%d  %s' % (rel, first, msg))
        print('')
        print('The line number in the message counts from the start of the block.')
        print('If the block is a syntax summary rather than a program, fence it')
        print('%s instead.' % NOTATION)
        return 1

    wrong = gallery(exe, files, out)
    if wrong:
        print('%s IS NOT TRUE OF THE PROGRAMS:' % GALLERY)
        for what in wrong:
            print('  ' + what)
        return 1

    print('examples: %d of %d BASIC blocks compile, %d fenced as notation; '
          'none of them and none of %d programs reads a function as a variable '
          '(%d exempt with a reason)'
          % (compiled, total, skipped, len(files), len(BARE_EXEMPT)))
    return 0


GALLERY = 'docs/gallery.md'


def as_shown(text):
    """The lines a terminal shows of what a program wrote: its cursor moves obeyed."""
    rows, row, col = {}, 1, 1
    for part in re.findall(r'\x1b\[[0-9;?]*[A-Za-z]|\n|[^\x1b\n]+', text.replace('\r', '')):
        if part == '\n':
            row, col = row + 1, 1
        elif part[0] != '\x1b':
            line = rows.get(row, '').ljust(col - 1)
            rows[row] = line[:col - 1] + part + line[col - 1 + len(part):]
            col += len(part)
        elif part[-1] == 'H':
            at = [int(n) for n in part[2:-1].split(';') if n] + [1, 1]
            row, col = at[0], at[1]
    return [rows.get(n, '').rstrip() for n in range(1, max(rows, default=0) + 1)]


def gallery(exe, files, out):
    """What is wrong with the gallery, a sentence for each."""
    page = open(os.path.join(ROOT, GALLERY), encoding='utf-8').read().replace('\r', '')
    wrong = []
    for shown in re.findall(r'!\[[^\]]*\]\(([^)]+)\)|<img[^>]*src="([^"]+)"', page):
        name = shown[0] or shown[1]
        if not os.path.isfile(os.path.join(ROOT, 'docs', name)):
            wrong.append('it shows %s, which is not there' % name)
    sections = dict(re.findall(r'^### (\S+)\n(.*?)(?=^#{2,3} |\Z)', page, re.M | re.S))
    programs = {os.path.basename(f)[:-4]: f for f in files
                if re.fullmatch(r'examples/[^/]+\.bas', f)}
    for name in sorted(set(sections) - set(programs)):
        wrong.append('%s has a section and is no program of examples/' % name)
    for name, rel in sorted(programs.items()):
        text = sections.get(name)
        if text is None:
            wrong.append('%s has no section' % rel)
            continue
        if not re.search(r'^phosphor %s$' % re.escape(rel), text, re.M):
            wrong.append('%s: the command that runs it is not there' % name)
        blocks = re.findall(r'^```text\n(.*?)^```', text, re.M | re.S)
        if not blocks and '![' not in text:
            wrong.append('%s: neither a picture nor what it writes' % name)
        expected = os.path.join(ROOT, rel[:-4] + '.expected')
        for block in blocks:
            want = [line.rstrip() for line in block.rstrip('\n').split('\n')]
            have = []
            if os.path.isfile(expected):
                have = as_shown(open(expected, encoding='utf-8', newline='').read())
            if not any(have[i:i + len(want)] == want for i in range(len(have))):
                wrong.append('%s: it does not write what the page says' % name)
        change = re.search(r'^\*\*Change it\*\*\n\n1\. `([^`]+)` \u2192 `([^`]+)`: ', text, re.M)
        if not change:
            wrong.append('%s: its first change is not `this` \u2192 `that`' % name)
            continue
        source = open(os.path.join(ROOT, rel), encoding='utf-8', newline='').read()
        if source.count(change.group(1)) != 1:
            wrong.append('%s: `%s` is there %d times, not once'
                         % (name, change.group(1), source.count(change.group(1))))
            continue
        # Beside the output, for a program may INCLUDE nothing here but its own text.
        copy = os.path.join(os.path.dirname(out), 'changed.bas')
        with open(copy, 'w', encoding='utf-8', newline='') as f:
            f.write(source.replace(change.group(1), change.group(2)))
        r = subprocess.run([exe, 'compile', '--check', copy, out], capture_output=True,
                           text=True, stdin=subprocess.DEVNULL)
        if r.returncode != 0:
            wrong.append('%s: changed as the page says it does not compile: %s'
                         % (name, (r.stderr or r.stdout).strip()))
    return wrong


if __name__ == '__main__':
    sys.exit(main())
