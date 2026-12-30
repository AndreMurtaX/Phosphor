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
examples/. It is judged against the programs: each has one section, named in the
list at the top, with the command that runs it and a picture or lines of what it
writes, which are in <name>.expected, read as a terminal shows them; and the first
change it proposes, `this` -> `that`, is applied to a copy, which must hold `this`
exactly once, compile with nothing to be warned of, and be another program than
before. A page of promises about files that change needs no less. Pages that are
false in one way each are judged first (proven), and every one must be refused.

AND THE PICTURES of every page are there, by the same letters, large and small: a
Windows disk would forgive what the web does not. AND A SCENE OF examples/sparks.bas
CAN BE COPIED: its header says that a part needs nothing from the rest of the file,
so no part may: every name in it is its own, for one that is not local is a variable
of the game it is copied into, and fireworks that kept their pause in `rest` halved
that of swarm.bas; and it stays whole when a camera moves, or says how (parts).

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
    r = subprocess.run(['git', '-c', 'core.quotePath=false', 'ls-files', '--cached', '--others',
                        '--exclude-standard', '*.bas'], cwd=ROOT, capture_output=True, encoding='utf-8', errors='replace')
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
    # A page may quote any character, and the pipe of a Windows console holds few:
    # what it cannot hold is written as \uNNNN, and the sentence still arrives.
    sys.stdout.reconfigure(errors='backslashreplace')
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
                       capture_output=True, encoding='utf-8', errors='replace', stdin=subprocess.DEVNULL)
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
                               capture_output=True, encoding='utf-8', errors='replace',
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
                           capture_output=True, encoding='utf-8', errors='replace', stdin=subprocess.DEVNULL)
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

    page = read(os.path.join(ROOT, GALLERY))
    programs = {os.path.basename(f)[:-4]: f for f in files
                if re.fullmatch(r'examples/[^/]+\.bas', f)}
    for title, wrong in [
            ('THE CHECK OF THE GALLERY NO LONGER JUDGES:', proven(exe, out)),
            ('%s IS NOT TRUE OF THE PROGRAMS:' % GALLERY, gallery(exe, page, programs, out)),
            ('PICTURES THAT NOBODY WILL SEE:', pictures()),
            ('%s HAS A PART THAT CANNOT BE COPIED ALONE:' % PARTS,
             parts(exe, read(os.path.join(ROOT, PARTS)), out))]:
        if wrong:
            print(title)
            for what in wrong:
                print('  ' + what)
            return 1

    print('examples: %d of %d BASIC blocks compile, %d fenced as notation; '
          'none of them and none of %d programs reads a function as a variable '
          '(%d exempt with a reason)'
          % (compiled, total, skipped, len(files), len(BARE_EXEMPT)))
    return 0


GALLERY = 'docs/gallery.md'
PARTS = 'examples/sparks.bas'


def read(path):
    with open(path, encoding='utf-8-sig', newline='') as f:
        return f.read().replace('\r\n', '\n')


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


def compiled(exe, source, out, known={}):
    """What the compiler says of a text: (its complaint or '', what it wrote)."""
    if source not in known:
        # One name for all, for what is written may hold it.
        src = os.path.join(os.path.dirname(out), 'changed.bas')
        with open(src, 'w', encoding='utf-8', newline='') as f:
            f.write(source)
        r = subprocess.run([exe, 'compile', '--check', src, out], capture_output=True,
                           encoding='utf-8', errors='replace', stdin=subprocess.DEVNULL)
        said = ' '.join((r.stderr or (r.stdout if r.returncode else '')).split())
        with open(out, 'rb') as f:
            known[source] = (said.replace(src, 'it')[:200], f.read() if not r.returncode else b'')
    return known[source]


def there(folder, name):
    """Whether that file is there and not empty, its name letter for letter."""
    path = os.path.normpath(os.path.join(folder, name))
    if not os.path.isfile(path) or os.path.getsize(path) == 0:
        return False
    while len(path) > len(ROOT):
        path, last = os.path.split(path)
        if last not in os.listdir(path):
            return False
    return True


def shown(text):
    """The files of the pictures a text shows, in either way of writing them."""
    return [a or b or c for a, b, c in re.findall(
        r'!\[[^\]]*\]\(\s*([^)\s]+)(?:\s+"[^"]*")?\s*\)'
        r'|<img\b[^>]*?\ssrc=(?:"([^"]+)"|\'([^\']+)\')', text)]


def pictures():
    """The pictures the pages show that are not there."""
    return ['%s shows %s, which is not there, by those letters, or is empty'
            % (os.path.relpath(doc, ROOT).replace(os.sep, '/'), name)
            for doc in docfiles() for name in shown(read(doc))
            if '://' not in name and not there(os.path.dirname(doc), name)]


def gallery(exe, page, programs, out):
    """What is wrong with the gallery, a sentence for each."""
    page = re.sub(r'<!--.*?(?:-->|\Z)', '', page, flags=re.S)
    wrong = []
    found = re.findall(r'^### +(\S+)[ \t]*\n(.*?)(?=^#{2,3} |\Z)', page, re.M | re.S)
    sections = dict(found)
    for name in sorted(sections):
        if name not in programs:
            wrong.append('%s has a section and is no program of examples/' % name)
        if [n for n, _ in found].count(name) > 1:
            wrong.append('%s has more than one section' % name)
    top = page.split('\n## ')[0]
    for name, rel in sorted(programs.items()):
        text = sections.get(name)
        if text is None:
            wrong.append('%s has no section' % rel)
            continue
        if '[%s](#%s)' % (name, name) not in top:
            wrong.append('%s: the list at the top has no [%s](#%s)' % (name, name, name))
        fences = re.findall(r'^```([^\n]*)\n(.*?)^```', text, re.M | re.S)
        command = 'phosphor ' + rel
        if command not in [body.strip() for _, body in fences]:
            wrong.append('%s: a block with `%s` and nothing else is not there' % (name, command))
        blocks = [body for kind, body in fences if kind.strip() == 'text']
        for kind, body in fences:
            if kind.strip() != 'text' and body.strip() != command:
                wrong.append('%s: a block is neither its command nor ```text: %s'
                             % (name, body.strip()[:60]))
        if not blocks and not shown(text):
            wrong.append('%s: neither a picture nor what it writes' % name)
        expected = os.path.join(ROOT, rel[:-4] + '.expected')
        have = as_shown(read(expected)) if os.path.isfile(expected) else []
        for block in blocks:
            want = [line.rstrip() for line in block.rstrip('\n').split('\n')]
            if not any(want):
                wrong.append('%s: what it writes is empty' % name)
                continue
            # How far the page is right, from wherever it is right the longest.
            right = max([next((n for n, line in enumerate(want)
                               if have[i + n:i + n + 1] != [line]), len(want))
                         for i in range(len(have))], default=0)
            if right < len(want):
                wrong.append('%s: it does not write `%s` there (what it writes is in %s)'
                             % (name, want[right], rel[:-4] + '.expected'))
        change = re.search(r'^\*\*Change it\*\*\n\n1\. `([^`]+)`\s\u2192\s`([^`]+)`:\s', text, re.M)
        if not change:
            wrong.append('%s: under **Change it** the first is not 1. `this` -> `that`: why' % name)
            continue
        this, that = change.groups()
        source = read(os.path.join(ROOT, rel))
        if source.count(this) != 1:
            wrong.append('%s: `%s` is in %s %d times, not once'
                         % (name, this, rel, source.count(this)))
            continue
        said, after = compiled(exe, source.replace(this, that), out)
        if said:
            wrong.append('%s: with `%s` the compiler says: %s' % (name, that, said))
        elif after == compiled(exe, source, out)[1]:
            wrong.append('%s: with `%s` it is the same program as before' % (name, that))
    return wrong


# A page of two programs that is true, and what makes it false, one thing at a time.
TRUE_PAGE = """[cave](#cave), [inventory](#inventory)

## All

### cave

![Cave](images/game-cave.png)

```
phosphor examples/cave.bas
```

**Change it**

1. `const GRAVITY = 620` \u2192 `const GRAVITY = 300`: the moon.

### inventory

```
phosphor examples/inventory.bas
```

```text
  Coffee, 6  <- buy more
worth 262
```

**Change it**

1. `it@.quantity < 10` \u2192 `it@.quantity < 50`: more to buy.
"""
STILL_TRUE = [
    ('![Cave](images/game-cave.png)', '<img alt="x" src="images/game-cave.png" width="320">'),
    ('game-cave.png)', 'game-cave.png "Cave")'),
    ('### cave\n', '### cave \n'),
    ('`: the moon', '`:\n   the moon'),
]
FALSE = [
    ('### cave\n', '### cavern\n', 'has no section'),
    ('### cave\n', '### cave\n\n### cave\n', 'more than one section'),
    ('### cave\n', '<!--\n### cave\n', 'has no section'),
    ('[cave](#cave)', '[cave](#cavern)', 'the list at the top'),
    ('phosphor examples/cave.bas', 'phosphor cave.bas', 'and nothing else is not there'),
    ('**Change', '```\nphosphor cave.bas\n```\n\n**Change', 'neither its command nor'),
    ('![Cave](images/game-cave.png)', '![', 'neither a picture nor'),
    ('worth 262', 'worth 263', 'does not write `worth 263`'),
    ('  Coffee, 6  <- buy more\nworth 262\n', '\n', 'is empty'),
    ('1. `const', '1. Write `const', 'the first is not'),
    ('`const GRAVITY = 620`', '`const GRAVITY = 621`', '0 times'),
    ('`const GRAVITY = 620`', '`GRAVITY`', 'times, not once'),
    ('GRAVITY = 300', 'GRAVITY = (', 'the compiler says'),
    ('GRAVITY = 300', 'GRAVITY = 300 : nosuch(1)', 'nosuch'),
    ('GRAVITY = 300', 'GRAVITY  =  620', 'the same program'),
    ('`it@.quantity < 50`', '`it@.quantity < len(date$)`', 'date$'),
]


def proven(exe, out):
    """Where the check of the gallery passes what is false, or refuses what is true."""
    programs = {name: 'examples/%s.bas' % name for name in ('cave', 'inventory')}
    wrong = []
    for before, after in [('', '')] + STILL_TRUE:
        said = gallery(exe, TRUE_PAGE.replace(before, after, 1), programs, out)
        if said:
            wrong.append('a true page, with %r, was refused: %s' % (after, said[0]))
    for before, after, because in FALSE:
        said = gallery(exe, TRUE_PAGE.replace(before, after, 1), programs, out)
        if not any(because in what for what in said):
            wrong.append('a page with %r passed, or for another reason: %s' % (after, said))
    images = os.path.join(ROOT, 'docs', 'images')
    if there(images, 'Game-Cave.PNG') or not there(images, 'game-cave.png'):
        wrong.append('the letters of the name of a picture are not looked at')
    for body, because in PARTS_FALSE + [(TRUE_PART, None)]:
        said = parts(exe, 'const WIDE = 320\ng@ = 0\nk = 1 : gust = 9\nsub show()\nendsub\n'
                          'rem --- a ---\n%s\n\' --- b ---\nsub other() local rest\n  rest = 1\nendsub\n'
                     % (TRUE_PART.replace('  x = 0', body) if because else body), out)
        if because is None and said:
            wrong.append('a true part was refused: %s' % said)
        elif because and not any(because in what for what in said):
            wrong.append('a part with `%s` passed, or for another reason: %s' % (body, said))
    for before, after, because in PARTS_ASTRAY:
        said = parts(exe, 'g@ = 0\n\' --- a ---\n' + TRUE_PART.replace(before, after), out)
        if before not in TRUE_PART or not any(because in what for what in said):
            wrong.append('a part with %r passed, or for another reason: %s' % (after, said))
    return wrong


# A part that can be copied; what it may not have in place of `x = 0`; and what it may
# not leave out. It ends its blocks in two words and in one, and has both comments: all are the language.
TRUE_PART = """' With game_camera@(g@, cx, cy):  a(b@, x - cx)
type bang
  s@, n
  rest = 0.5e1, on?                   : rem WIDE is only said
end type
function make@() local b@
  b@ = bang@(particles@(g@), 1)
  return b@
end function
sub a(b@, x) local i, p@
  x = 0
  for i = 1 to 2
    b@.rest -= i : b@.on? = not b@.on?
  next
  for each p@ in b@.s@
    draw_text@(g@, x, i, "WIDE " + str$(i), 255)
  next
endsub
"""
PARTS_FALSE = [('  x = WIDE', 'WIDE'), ('  show()', 'show'), ('  x = gust', 'gust'),
               ('  x = nobody', 'nobody'), ('  x = rest', 'rest'), ('  rest = 1', 'rest'),
               ('  if x > 1 then hidden = 1', 'hidden'), ('  input told', 'told')]
PARTS_ASTRAY = [('game_camera@', 'a camera', 'camera'),
                ('x = 0', 'x = game_width(g@)', 'window'),
                ('0.5e1', 'gust', 'gust'),
                ('end type\n', 'end type\nstate = 1\n', 'state')]


def words():
    """What is no name of a variable: the words the compiler keeps, read from it, and
    those that have a meaning only inside a statement."""
    source = read(os.path.join(ROOT, 'engine', 'PhosphorCompiler.pas'))
    body = source[source.index('function TPhosphorCompiler.IsReservedWord'):]
    kept = set(re.findall(r"'(\w+)'", body[:body.index('Result := True')]))
    return kept | {'sub', 'endsub', 'type', 'endtype', 'each', 'in'}


def parts(exe, source, out):
    """What the parts of a program, from one `' --- name ---` to the next, need of
    the rest of it other than g@, or do to it. A name that is not local is a variable
    of the whole program, and one nobody assigned is 0 and no error: so a part copied
    without its constant runs, and draws everything in a corner; and one that keeps
    something in a variable takes it from the game it is copied into."""
    pieces = re.split(r"^(?:rem|') --- (.*?) -+$\n", source, flags=re.M)
    if len(pieces) < 3:
        return ['it has no part between lines of dashes']
    known = words() | {'g@'}
    # A name that is called is a function, and the compiler knows those there are; one
    # after a dot is a field, and one after a digit the e of 1e5.
    name_ = r'(?<![\w.$%@?])([A-Za-z_]\w*[$%@?]?)(?![\w$%@?]|\s*\()'
    wrong = []
    for name, text in zip(pieces[1::2], pieces[2::2]):
        said = compiled(exe, 'g@ = 0\n' + text, out)[0]
        if said:
            wrong.append('%s: alone, the compiler says: %s' % (name, said))
        # No string, then no comment, in either way of writing one.
        code = re.sub(r'"(?:\\.|[^"\\\n])*"', '""', text)
        code = re.sub(r":?\s*\brem\b.*|'.*", '', code, flags=re.I)
        # The fields of a type are its own; what they begin with is not.
        code = re.sub(r'^(type +\w+)\n(.*?)^end *type',
                      lambda m: re.sub(r'(^|,)\s*[A-Za-z_]\w*[$%@?]?(?=\s*(?:[,=]|$))', r'\1',
                                       m.group(2), flags=re.M), code, flags=re.M | re.S | re.I)
        routine = re.compile(r'^((?:sub|function)\b[^\n]*)\n(.*?)^end *(?:sub|function)\b',
                             re.M | re.S | re.I)
        for head, body in routine.findall(code) + [('outside its routines', routine.sub('', code))]:
            own = known | {n.lower() for n in re.findall(r'[A-Za-z_]\w*[$%@?]?', head)}
            for n in sorted({n for n in re.findall(name_, body) if n.lower() not in own}):
                wrong.append('%s: %s uses %s, which is not local: it is a variable of the '
                             'game the part is copied into' % (name, head.split('(')[0], n))
        # A camera moves the particles and not what is drawn, nor the window.
        made = len(re.findall(r'(?<!\w)particles@\(', code, re.I))
        if made > len(re.findall(r'particles_camera@\(particles@\(g@\), 0, 0\)', code, re.I)):
            if 'game_width(' in code:
                wrong.append('%s: its measures are of the window, and a camera takes it out '
                             'of there: particles_camera@(p@, 0, 0)' % name)
            elif 'draw_' in code and 'game_camera@' not in text:
                wrong.append('%s: a camera moves its particles and not what it draws, and it '
                             'does not say what to write then' % name)
    return wrong


if __name__ == '__main__':
    sys.exit(main())
