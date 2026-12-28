{******************************************************************************
  Phosphor BASIC -- SQLite (an OPT-IN host package)

  MIT License. Copyright (c) 2026 Andre Murta.

  An opt-in package (host/packages/, RegisterSqliteFuncs) over the raw sqlite3 C
  API through FPC's dynamic binding (SQLite3Dyn). Unlike base64/zip it needs an
  EXTERNAL runtime library (sqlite3.dll on Windows, libsqlite3.so on Linux); the
  binding loads it at RUNTIME, so the unit always compiles, but the functions
  only work where the library is installed -- sqlite_available() reports whether
  it loaded, and the package test suite skips this package where it did not.

  Why the raw binding and not SQLdb: this is the full statement-level surface
  (prepare -> step -> reset -> finalize, per-parameter binding, per-column type
  and value access, a JSON row bridge). sqlite3_prepare_v2/bind/step/column map
  to it one-for-one; SQLdb's TSQLQuery would have been a second layer to fight.
  There is ONE API here -- a handle from sqlite_open@ serves every function,
  simple and statement-level alike -- never two half-APIs on two drivers.

  Indices are 1-BASED, like everything else in Phosphor (strings, arrays, JSON,
  string lists). A bind parameter and a column are both addressed from 1; the
  package maps that onto SQLite's own convention (bind params are 1-based, result
  columns 0-based) so the BASIC side stays uniformly 1-based. This is a deliberate
  divergence from the reference, whose SQL indices were 0-based.

  A statement (prepared or cursor) is a handle too, validated through
  PhosphorHandles exactly like the database handle. No cursor may outlive its
  connection: closing a database FINALIZES and INVALIDATES every statement opened
  on it (FreeHandle nils each statement's registry slot), so a stale statement id
  is refused by IsHandle, never dereferenced into a freed sqlite3_stmt.

    sqlite_available()              1 if the SQLite library loaded, else 0
    sqlite_open@()                  open an in-memory database          -> handle
    sqlite_open@(path$)             open a file (":memory:" too)        -> handle
    sqlite_isopen(db@)              1 while the handle is an open database
    sqlite_path$(db@)               the file the database was opened on
    sqlite_version$()               the SQLite library version
    sqlite_close(db@)               close and free the database (and its cursors)

    sqlite_exec(db@, sql$)          run a non-query statement           -> 1/0
    sqlite_scalar$(db@, sql$)       first column of the first row, as text
    sqlite_scalar(db@, sql$)        ... as a number
    sqlite_query$(db@, sql$)        all rows: columns tab-joined, rows newline-joined

    sqlite_changes(db@)             rows the last statement changed
    sqlite_totalchanges(db@)        rows changed this session
    sqlite_lastid(db@)              last inserted row id

    sqlite_tableexists(db@, t$)     1 if table t exists
    sqlite_tables@(db@)             a JSON array of the user table names
    sqlite_columns@(db@, t$)        a JSON array of (name,type,notnull,pk) per column

    sqlite_prepare@(db@, sql$)      a prepared statement                -> handle
    sqlite_query@(db@, sql$)        a cursor (a prepared SELECT)        -> handle
    sqlite_step(s@)                 1 if it landed on a row, 0 at the end
    sqlite_eof(s@)                  1 unless the cursor is on a row
    sqlite_reset(s@)                re-run the statement from the top
    sqlite_clearbind(s@)            drop every bound value
    sqlite_finalize(s@)             finish and free the statement

    sqlite_bindstr(s@, i, v$)       bind a string   to parameter i (1-based)
    sqlite_bindnum(s@, i, v)        bind a number   to parameter i
    sqlite_bindnull(s@, i)          bind SQL NULL   to parameter i
    sqlite_bindjson(s@, obj@)       bind a JSON object's members BY NAME (:key)

    sqlite_colcount(s@)             how many columns the result has
    sqlite_colname$(s@, i)          the name of column i (1-based)
    sqlite_colindex(s@, name$)      the 1-based index of a column by name (0 if none)
    sqlite_coltype(s@, i)           the SQLite type code of column i in this row
    sqlite_coltypename$(code)       the name of a type code (integer/float/text/...)

    sqlite_getstr$(s@, i)           column i as text     (by position)
    sqlite_getnum(s@, i)            column i as a number (by position)
    sqlite_gets$(s@, name$)         a column as text     (by name)
    sqlite_getn(s@, name$)          a column as a number (by name)
    sqlite_isnull(s@, i)            1 if column i is NULL (by position)
    sqlite_isn(s@, name$)           1 if a column is NULL (by name)
    sqlite_isblob(s@, i)            1 if column i is a blob

    sqlite_row@(s@)                 the current row as a JSON object
    sqlite_fetchone@(s@)            step, then the new current row as a JSON object
    sqlite_fetchall@(s@)            every remaining row as a JSON array

    sqlite_insertjson(db@, t$, o@)  insert a JSON object as a row        -> rows
    sqlite_updatejson(db@, t$, o@, where$)  update rows from a JSON object -> rows

    sqlite_begin(db@)               BEGIN a transaction
    sqlite_commit(db@)              COMMIT it
    sqlite_rollback(db@)            ROLL it back
    sqlite_intrans(db@)             1 while a transaction is open

    sqlite_escape$(s$)              double every apostrophe
    sqlite_quote$(s$)               escape and wrap in apostrophes

    sqlite_error()                  the last SQLite error code (0 = none)
    sqlite_errormsg$()              the last error message
    sqlite_strerror$(code)          the English name of an error code
    sqlite_clearerror()             reset the last-error code and message

    sqlite_backup(db@, path$)       write a standalone copy of the database
    sqlite_vacuum(db@)              compact the database

  THE SANDBOX, AND THE PATHS THAT ARRIVE INSIDE A STRING.

  Two of these functions take a path -- sqlite_open@(path$) and
  sqlite_backup(db@, path$) -- and both ask PhosphorSandbox.SandboxAllows before
  acting. That is the easy half, and it is not enough, because SQL NAMES FILES OF
  ITS OWN:

    sqlite_exec(db@, "attach database '/etc/passwd' as x")   reads AND writes
    sqlite_exec(db@, "vacuum into 'C:/elsewhere/copy.db'")   writes a full copy

  The path there is not an argument -- it is a few characters inside a query --
  so a gate on the arguments never sees it. A confined script used that to read
  any database on the disk and to drop complete copies of its own outside the
  root, while file_writealltext to the same directory was refused.

  Parsing the SQL would be the wrong answer: SQL has too many spellings and the
  parser would be wrong for ever. SQLite already has the mechanism -- the
  AUTHORIZER (sqlite3_set_authorizer), which its own parser consults for every
  statement -- so this unit installs one on every connection, in-memory ones
  included, and answers the file questions there. Measured on SQLite 3.49.1 and
  3.48.0 rather than assumed:

    ATTACH DATABASE 'p' AS x  -> SQLITE_ATTACH with 'p'   (any spelling, any
                                 case, comments and newlines between the tokens)
    ATTACH DATABASE ? AS x    -> SQLITE_ATTACH with NULL  (a name we cannot see)
    VACUUM INTO 'p'           -> SQLITE_ATTACH with 'p', BEFORE the file is made
    VACUUM                    -> SQLITE_ATTACH with ''    (sqlite's own scratch)

  So VACUUM INTO -- the one that carries a path but is not an ATTACH statement --
  arrives at the same door, and denying it costs nothing else. What a sandboxed
  program loses: an ATTACH or a VACUUM INTO naming a path outside the root, a
  filename given as a BOUND PARAMETER (the authorizer is handed NULL for it, and
  a name the gate cannot read is a name it must not approve -- inline it with
  sqlite_quote$ instead), a 'file:' URI, PRAGMA temp_store_directory /
  data_store_directory pointed out of the root, and PRAGMA data_store_directory
  moved between preparing an ATTACH and stepping it. Everything inside the root
  still works: ATTACH, VACUUM INTO, sqlite_backup, plain VACUUM, ':memory:',
  and relative names of all three.

  THE SAME BASE, AND THE SAME MOMENT. A gate that answers about a different file
  from the one SQLite opens is no gate at all, and there are two ways for them to
  drift apart. Both were live escapes; both are closed here rather than argued
  about, because each was measured against the shipped library:

    THE BASE. SandboxAllows resolves a relative name with ExpandFileName, which
    is arithmetic over the PROCESS's current directory. SQLite resolves it through
    its VFS, which on Windows prefers the sqlite3_data_directory global when that
    is set -- and PRAGMA data_store_directory sets it, for the whole process, on
    any connection. A script that stepped one level down and pointed the pragma
    back at the root made '../x.db' mean root/x.db to the gate and root/../x.db to
    SQLite. So every script-supplied database name is now resolved by SQLITE'S OWN
    RESOLVER first -- sqlite3_vfs_find(nil)^.xFullPathname, the very call the pager
    makes on its way to the file -- and the gate judges what comes back. With no
    data directory set that answer is exactly ExpandFileName's, measured, so
    nothing legitimate moves.

    THE MOMENT. ATTACH is authorized when the statement is PREPARED and opens its
    file when the statement is STEPPED; VACUUM INTO is authorized at step. Between
    a prepare and a step a script can chdir, or move the data directory, and the
    name the authorizer approved then names a different file -- measured: the file
    landed one directory above where the callback had been told. So an ATTACH
    filename approved under a root is REMEMBERED with its statement and asked
    again at every step, against the base in force then. Which door is answered
    when:

      sqlite_exec / sqlite_scalar / sqlite_query   prepare and step in one call,
                                                   no script runs between them
      sqlite_prepare@ + sqlite_step, ATTACH        prepare AND step
      sqlite_prepare@ + sqlite_step, VACUUM INTO   step (its callback arrives there)
      sqlite_open@ / sqlite_backup                 their own argument, before the call

  A build with SQLITE_OMIT_AUTHORIZATION does not export sqlite3_set_authorizer
  (one is installed on this machine). There the promise cannot be kept, so a
  SANDBOXED host is refused the connection outright rather than handed one whose
  SQL is ungoverned; an unsandboxed host is unaffected and behaves exactly as it
  always did. The same rule covers a build with no sqlite3_vfs_find to ask: under
  a root an unresolvable name is refused, never guessed at.
******************************************************************************}
unit PhosphorSqliteLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, Math, ctypes, fpjson, SQLite3Dyn,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorHandles, PhosphorJsonLib,
  PhosphorSandbox, PhosphorBudget, PhosphorIoLib;

{ WHETHER THE RUNTIME LIBRARY LOADED, asked rather than guessed.

  A test runner has to decide whether to run this package's corpus or skip it,
  and the honest question is "can THIS binary load SQLite" -- not "does a file
  called sqlite3.dll sit in one of the two places I thought of". The runner used
  to guess by path and got it wrong on the machine this was written on: three
  corpora, 169 assertions, skipped behind a yellow SKIP line that reads like
  ordinary output, while PACKAGES OK was printed anyway. The OpenSSL gate in the
  same runner already asked its binary; this makes the two consistent.

  phosphorpkgtest --sqlite-check exits 0 when this answers True. }
function SqliteAvailable: Boolean;

procedure RegisterSqliteFuncs(Reg: TPhosphorRegistry);

implementation

var
  GReady: Boolean = False;   // the SQLite runtime library loaded at unit init
  GLastErr: Integer = 0;     // module-level last-error, the ioerror/valcode pattern
  GLastMsg: String = '';
  { Set by the authorizer when IT refused, so exec/prepare/step can report the
    package's own words instead of sqlite's "not authorized". Cleared
    immediately before each call that can prepare or step a statement. }
  GAuthDenied: Boolean = False;
  { Set with a refusal of a FIFO, a socket or a device (SpecialRefused), so
    RefusePath says that and not "outside the sandbox root"; RefusePath
    clears it. }
  GSpecialRefused: Boolean = False;
  { The ATTACH filename the authorizer APPROVED while preparing, so the statement
    can carry it and be asked again at step -- see DoStep. '' when there was none
    (or no sandbox, where there is nothing to re-check). }
  GAuthPath: String = '';

{ NO FPU EXCEPTION MAY BE RAISED INSIDE C CODE (2026-10-09, round 4).

  The VM runs a program with the invalid-operation trap UNMASKED, on purpose (see
  TPhosphorVM.EnterFPU and NonFinite in engine/PhosphorVM.pas): a NaN made by
  the program's own arithmetic must stop at the instruction that made it. This
  package called into sqlite3 with that mask live -- and SQLite's C code makes
  NaNs and compares infinities as a matter of course: Inf - Inf, Inf * 0,
  sqrt(-1), acos(2), and a literal 1e999 compared at PREPARE. Each one raised
  EInvalidOp in the middle of SQLite, and the unwind went straight through the C
  frames. SQLite's own cleanup never ran and neither did this unit's
  sqlite3_finalize: the statement's write transaction stayed open while the
  autocommit flag said none was, so every later insert that answered 1 was
  never committed; sqlite3_close then answered BUSY to nobody, the file stayed
  open and locked, and a new connection found the rows gone. Valid SQL --
  Python's sqlite3 answers every one of those statements (NULL for a NaN, inf
  for 1e999).

  So every call into the library runs with EVERY FPU exception masked, the way
  C code expects to be called, and the VM's state is put back exactly as it was
  on the way out. Exactly: on x86-64 the whole MXCSR is saved and restored --
  mask, rounding and the sticky status flags -- so a flag SQLite raised while
  masked does not survive into the program; the x87 control word goes back
  through SetExceptionMask, whose Set8087CW clears any pending x87 exception
  (fnclex) before it unmasks. A NaN SQLite makes is SQLite's to answer, and it
  answers NULL; an infinity is an ordinary REAL to SQLite, and reaches the program
  as its text ('Inf') or -- read as a number -- meets the VM's finiteness refusal
  at the call, as every non-finite library result does (docs/libraries/num.md).

  WHERE THE MASK IS SET. Every registered function is entered through Masked
  (see the w_ wrappers above RegisterSqliteFuncs), so a call made from a script
  cannot reach the library unmasked whatever its body does; the two destructors
  and the unit's initialization, which run outside any script call (the VM's
  handle teardown, process start), set it themselves. }
type
  TSqlFpu = record
    Mask: TFPUExceptionMask;
    {$IFDEF CPUX86_64}
    Csr: DWord;
    {$ENDIF}
  end;

function SqlFpuEnter: TSqlFpu;
begin
  Result.Mask := GetExceptionMask();
  {$IFDEF CPUX86_64}
  Result.Csr := GetMXCSR();
  {$ENDIF}
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow,
                    exUnderflow, exPrecision]);
end;

procedure SqlFpuLeave(const ASaved: TSqlFpu);
begin
  {$IFDEF CPUX86_64}
  SetMXCSR(ASaved.Csr);          // SSE: mask, rounding and flags, as they were
  {$ENDIF}
  SetExceptionMask(ASaved.Mask); // x87 (and SSE's mask again, to the same value)
end;

type
  TSqliteStmt = class;

  { A database handle: the sqlite3 connection plus every statement opened on it.
    The children are finalized (and their handle ids invalidated) when the db is
    freed, so no cursor can outlive its connection. }
  TSqliteDb = class
    DbPtr: psqlite3;
    Path: String;
    Children: TFPList;   // of TSqliteStmt
    constructor Create(ADb: psqlite3; const APath: String);
    { Finalize every statement and close the connection; SQLite's answer.
      SQLITE_OK leaves DbPtr nil. See the body for the BUSY case. }
    function CloseConn: Integer;
    destructor Destroy; override;
  end;

  { A prepared statement / cursor handle. It knows its owner and its own registry
    id so the owner can revoke it on close. }
  TSqliteStmt = class
    StmtPtr: psqlite3_stmt;
    Owner: TSqliteDb;
    HandleId: Int64;
    OnRow: Boolean;      // the most recent step landed on a row
    Stepped: Boolean;    // step has been called at least once
    Done: Boolean;       // a step has reported the end; only sqlite_reset re-opens it
    { The ATTACH filename this statement was authorized with, under a sandbox.
      SQLite opens that file when the statement is STEPPED, not when it was
      prepared, and the base a relative name resolves against can move in
      between -- so the question is asked again there. '' = nothing to re-ask. }
    AuthPath: String;
    { The declared type of each column AS THE ROW ARRIVED. sqlite3_column_type
      reports the CURRENT representation, and reading a column as text converts it
      in place -- so sqlite_coltype answered BLOB before a sqlite_getstr$ and TEXT
      after it, for the same row, with no step in between. Captured once per row so
      the answer depends on the data rather than on the order the program asked. }
    RowTypes: array of Integer;
    constructor Create(AOwner: TSqliteDb; AStmt: psqlite3_stmt);
    destructor Destroy; override;
  end;

constructor TSqliteDb.Create(ADb: psqlite3; const APath: String);
begin
  inherited Create();
  DbPtr := ADb;
  Path := APath;
  Children := TFPList.Create();
end;

{ CLOSING IS A QUESTION, AND ITS ANSWER WAS THROWN AWAY.

  This used to call sqlite3_close and ignore what it said, under a comment that
  every statement had been finalized "so this cannot be BUSY". That was true of
  the statements a SCRIPT holds, which are children here; it was not true of
  the ones the package prepares for itself inside one call, and a Pascal
  exception through any of those (an FPU trap in SQLite, fpjson's raise on a
  nested member) skipped their finalize. sqlite3_close then answered BUSY, the
  connection, its file handle and its open transaction lived on for the life of
  the process, and sqlite_close answered 1 (2026-10-09, round 4).

  Those exits are closed now (every internal prepare is finalized in a finally,
  and no FPU exception can be raised in the library). And the close itself no
  longer trusts that: a BUSY answer is met by finalizing every statement SQLite
  still knows on this connection -- sqlite3_next_stmt walks them, and none of
  them can belong to a script, whose statements were freed just above -- and
  asking again. What survives that is reported to the caller, not dropped. }
function TSqliteDb.CloseConn: Integer;
var st: psqlite3_stmt; fpu: TSqlFpu;
begin
  // Finalize and invalidate every child statement FIRST. FreeHandle frees the
  // TSqliteStmt (its destructor calls sqlite3_finalize) and nils its registry
  // slot, so a stale statement id afterwards is rejected by IsHandle rather than
  // dereferenced into a freed sqlite3_stmt. Each child removes itself from the
  // list as it is freed, so always take the last.
  if Children <> nil then
    while Children.Count > 0 do
      FreeHandle(TSqliteStmt(Children[Children.Count - 1]).HandleId);
  if DbPtr = nil then Exit(SQLITE_OK);
  fpu := SqlFpuEnter();
  try
    Result := sqlite3_close(DbPtr);
    if (Result = SQLITE_BUSY) and Assigned(sqlite3_next_stmt) then
    begin
      st := sqlite3_next_stmt(DbPtr, nil);
      while st <> nil do
      begin
        sqlite3_finalize(st);
        st := sqlite3_next_stmt(DbPtr, nil);
      end;
      Result := sqlite3_close(DbPtr);
    end;
    if Result = SQLITE_OK then DbPtr := nil;
  finally
    SqlFpuLeave(fpu);
  end;
end;

destructor TSqliteDb.Destroy;
var fpu: TSqlFpu;
begin
  CloseConn();
  { Still open means SQLite refused even after every statement was finalized --
    which nothing in this package can cause (an unfinished sqlite3_backup is the
    other holder, and none is ever made). The object is going away regardless,
    so hand the connection to sqlite3_close_v2, which closes it the moment the
    last holder lets go, rather than leak it outright. }
  if (DbPtr <> nil) and Assigned(sqlite3_close_v2) then
  begin
    fpu := SqlFpuEnter();
    try
      sqlite3_close_v2(DbPtr);
    finally
      SqlFpuLeave(fpu);
    end;
  end;
  DbPtr := nil;
  Children.Free;
  Children := nil;
  inherited Destroy();
end;

constructor TSqliteStmt.Create(AOwner: TSqliteDb; AStmt: psqlite3_stmt);
begin
  inherited Create();
  Owner := AOwner;
  StmtPtr := AStmt;
  OnRow := False;
  Stepped := False;
  Done := False;
  HandleId := 0;
end;

destructor TSqliteStmt.Destroy;
var fpu: TSqlFpu;
begin
  if StmtPtr <> nil then
  begin
    // Reached from the VM's handle teardown too, outside any script call; see
    // SqlFpuEnter.
    fpu := SqlFpuEnter();
    try
      sqlite3_finalize(StmtPtr);
    finally
      SqlFpuLeave(fpu);
    end;
    StmtPtr := nil;
  end;
  if (Owner <> nil) and (Owner.Children <> nil) then
    Owner.Children.Remove(Self);
  inherited Destroy();
end;

// --- helpers ----------------------------------------------------------------
function PtrStr(P: PAnsiChar): String;
begin
  if P = nil then Result := '' else Result := P;
end;

{ A column's text, all of it.

  PtrStr treats the pointer as a C string and stops at the first NUL, so a text or
  blob column holding an embedded zero came back TRUNCATED: `length(b)` reported 4
  for x'41004243' while every reader here returned 1 byte. SQLite says how many
  bytes there are; ask it. (PtrStr stays for the genuinely NUL-terminated things --
  an error message, a column name.) }
{ A column's text is copied out of SQLite's buffer: CHARGED for its bytes
  before the copy (round 8 -- a text column is as long as the script made it,
  and sqlite_getstr$ of a 100 MB value in a loop copied it unpriced). A refusal
  answers '' and latches the budget; the caller reports it (BudgetSpent). }
function ColStr(AStmt: psqlite3_stmt; ACol: Integer): String;
var p: PAnsiChar; n: Integer;
begin
  p := PAnsiChar(sqlite3_column_text(AStmt, ACol));
  if p = nil then Exit('');
  n := sqlite3_column_bytes(AStmt, ACol);
  if n <= 0 then Exit('');
  if not BudgetLinearAfter(n, BudgetMilliMove) then Exit('');
  SetLength(Result, n);
  Move(p^, Result[1], n);
end;

function GetDb(AId: Int64; out ADb: TSqliteDb): Boolean;
var o: TObject;
begin
  o := HandleObj(AId);
  Result := o is TSqliteDb;
  if Result then ADb := TSqliteDb(o) else ADb := nil;
end;

function GetStmt(AId: Int64; out AStmt: TSqliteStmt): Boolean;
var o: TObject;
begin
  o := HandleObj(AId);
  Result := o is TSqliteStmt;
  if Result then AStmt := TSqliteStmt(o) else AStmt := nil;
end;

{ ONE REFUSAL, WHATEVER DOOR IT CAME THROUGH. sqlite_open@ has answered these
  words since the day a confined run created a database in C:\Dev; a path refused
  inside a query, or as sqlite_backup's argument, is the same refusal and says the
  same thing. SQLITE_CANTOPEN is the code sqlite_open@ already reports, so
  sqlite_error() reads alike at all four. }
procedure RefusePath;
begin
  GLastErr := 14;   // SQLITE_CANTOPEN
  if GSpecialRefused then
    GLastMsg := 'refused: the path is not a file but a FIFO, a socket or a device'
  else
    GLastMsg := 'refused: the path is outside the sandbox root';
  GSpecialRefused := False;
end;

{ A FIFO, A SOCKET OR A DEVICE IS NO DATABASE (round 11). SQLite opens a name
  itself, and a FIFO under it -- or under the journal or the WAL beside it,
  which opening a database reads when it is there -- blocks that open or the
  first read past every ceiling. True, with RefusePath's words set up, when
  AFull or one of those two companions is one. }
function SpecialRefused(const AFull: String; ACompanions: Boolean): Boolean;
begin
  Result := (IoSpecialKind(AFull) <> '') or
            (ACompanions and ((IoSpecialKind(AFull + '-journal') <> '') or
                              (IoSpecialKind(AFull + '-wal') <> '')));
  if Result then GSpecialRefused := True;
end;

{ RESOLVE THE NAME THE WAY SQLITE IS ABOUT TO RESOLVE IT.

  SandboxAllows expands a relative name against the PROCESS's current directory.
  SQLite expands it through its VFS, which on Windows prefers the
  sqlite3_data_directory global when that is set. PRAGMA data_store_directory
  sets that global -- process-wide, from any connection, measured -- so the two
  bases can be made to differ, and then the same '../x.db' is inside the root for
  the gate and one level above it for SQLite. That was a live escape.

  xFullPathname is the function the pager itself calls on the way to opening a
  database file, so asking it removes the disagreement by construction rather
  than by modelling SQLite's rules here and keeping the model right for ever.
  FPC's binding is a second reason to ask rather than read: sqlite3.inc declares
  sqlite3_data_directory inside an "ifndef win32", so on Windows the global cannot
  be read from Pascal at all.

  Measured on 3.48.0, with no data directory set, against a working directory
  A: 'x.db' -> A\x.db, '../up.db' -> the parent, 'x/../y.db' -> A\y.db -- the
  same answers ExpandFileName gives, so nothing legitimate moves. With one set,
  the answer is the data directory, which is the whole point.

  False when there is nothing to ask (no sqlite3_vfs_find in this build, or the
  call failed): the caller turns that into a refusal under a root.

  The buffer is a fixed local rather than a dynamic array on purpose. Its size is
  SQLite's, not a script's -- mxPathname is 1040 on the win32 VFS and 512 on the
  unix one -- and nOut is capped at what the buffer holds, so a VFS claiming an
  absurd mxPathname makes xFullPathname REFUSE rather than write past the end.
  It also keeps a gate consulted once per statement off the heap. }
function SqlFullPath(const AName: String; out AFull: String): Boolean;
var
  vfs: psqlite3_vfs;
  buf: array[0..4095] of AnsiChar;
  n: Integer;
begin
  AFull := '';
  Result := False;
  if not Assigned(sqlite3_vfs_find) then Exit;
  vfs := sqlite3_vfs_find(nil);
  if (vfs = nil) or (not Assigned(vfs^.FullPathname)) then Exit;
  n := vfs^.mxPathname + 1;             // what SQLite's own callers pass
  if n > High(buf) then n := High(buf); // never more than there is room for
  if n < 2 then Exit;
  FillChar(buf[0], SizeOf(buf), 0);
  if vfs^.FullPathname(vfs, PAnsiChar(AName), n, @buf[0]) <> SQLITE_OK then Exit;
  AFull := PtrStr(PAnsiChar(@buf[0]));
  Result := AFull <> '';
end;

{ THE FILE A NAME MEANS, for the gate to judge -- one rule, three doors.

  Result False: the name must not be approved at all. AFull '' with Result True:
  the name is no file (':memory:', SQLite's anonymous scratch, or a name that
  cannot be read where there is no root to bound it), so there is nothing to
  judge. Otherwise AFull is the file SQLite will open.

  Why the answer is handed back instead of judged here: each door asks
  SandboxAllows in ITS OWN body. scripts/check-sandbox.py reads routine bodies
  and cannot follow a call, so a door whose guard has moved into a helper reads
  to that gate as a door with no guard -- and it is the check that catches this
  entire class. The hard half, resolution, stays in one place; the visible half
  stays where the primitive is.

  APresent is False when SQLite handed the authorizer NULL -- an ATTACH whose
  filename is a bound parameter, resolved after the callback has answered. A name
  that cannot be read cannot be judged, and under a root an unjudged name must
  not be approved; with no root there is nothing to bound, so it passes as it
  always has. }
function SqlTarget(const AName: String; APresent: Boolean; out AFull: String): Boolean;
begin
  AFull := '';
  if not APresent then Exit(not SandboxActive);
  { '' is SQLite's own anonymous scratch database -- what plain VACUUM attaches,
    and what `ATTACH '' AS x` makes: a private temporary file with a name nobody
    chose. ':memory:' is no file at all. Neither is a path a script steered, and
    IsPerilousPath would refuse the first of them. }
  if (AName = '') or (AName = ':memory:') then Exit(True);
  if not SandboxActive then
  begin
    { With no root there is nothing to escape from, and the name is judged exactly
      as it always was: an unsandboxed host is not asked a new question. }
    AFull := AName;
    Exit(True);
  end;
  { A URI filename resolves by rules the gate does not model (a query string can
    move the file, name a VFS, or reopen it read-write). URI filenames are OFF
    unless the library was compiled with SQLITE_USE_URI -- measured: 'file:...'
    came back "unable to open database" -- but a host drops its own sqlite3 in
    beside the binary, so under a root they are refused rather than guessed at. }
  if (Length(AName) >= 5) and SameText(Copy(AName, 1, 5), 'file:') then Exit(False);
  Result := SqlFullPath(AName, AFull);
end;

{ The gate, asked about a filename SQLite found inside a statement. }
function SqlPathAllowed(const AName: String; APresent: Boolean): Boolean;
var full: String;
begin
  Result := SqlTarget(AName, APresent, full);
  if Result and (full <> '') then Result := SandboxAllows(full, puWrite);
end;

{ SQLite's own parser, telling us every file its statements are about to name.
  Installed on every connection by OpenDatabase.

  Everything not about a file answers SQLITE_OK: this is a path gate, not a
  policy on what SQL may do. It must not raise -- it is called from C, where a
  Pascal exception has nowhere to go -- so the body is wrapped and an unexpected
  failure DENIES. }
function SandboxAuthorizer(pUserData: Pointer; code: cint;
                           s1, s2, s3, s4: PAnsiChar): cint; cdecl;
var nm, full: String;
begin
  Result := SQLITE_OK;
  try
    case code of
      SQLITE_ATTACH:
        { ATTACH DATABASE '<file>', and VACUUM INTO '<file>', which SQLite
          implements as one: arg1 is the filename, and the callback runs BEFORE
          the file is opened or created.

          An APPROVED name is remembered as well as approved. For an ATTACH this
          callback arrives while the statement is PREPARED and the file is opened
          when it is STEPPED, so the answer is only as good as the base still
          being what it was; DoStep asks again with the name kept here. (VACUUM
          INTO's callback arrives at step already -- measured -- so its answer
          needs no repeat, and it costs nothing to remember it anyway.) }
        begin
          nm := PtrStr(s1);
          if not SqlPathAllowed(nm, s1 <> nil) then
          begin
            GAuthDenied := True;
            Result := SQLITE_DENY;
          end
          { ...and a FIFO, a socket or a device under the name, or under its
            journal's or WAL's, is no database (round 11): SpecialRefused. }
          else if (s1 <> nil) and SqlTarget(nm, True, full) and (full <> '') and
                  SpecialRefused(full, True) then
          begin
            GAuthDenied := True;
            Result := SQLITE_DENY;
          end
          else if SandboxActive and (s1 <> nil) and (nm <> '') and (nm <> ':memory:') then
            GAuthPath := nm;
        end;
      SQLITE_PRAGMA:
        { Two pragmas take a directory, and this bounds the DIRECTORY: neither may
          point outside the root. arg2 nil is a query rather than a set, and ''
          restores the default.

          It is no longer load-bearing against the desync, and that is deliberate.
          Round one gated the pragma and believed the base could then not move --
          but an inside-the-root directory moves it just as far, and the escape
          survived. Pointing it anywhere inside the root is now HARMLESS, because
          the gate resolves through the base rather than assuming one: SqlTarget
          asks SQLite where the file goes, and DoStep asks again at the moment it
          goes there. What is left here is an ordinary path rule on an ordinary
          path argument -- temp_store_directory has never been anything else. }
        if SandboxActive and (s2 <> nil) and (PtrStr(s2) <> '') then
        begin
          nm := LowerCase(PtrStr(s1));
          if ((nm = 'temp_store_directory') or (nm = 'data_store_directory'))
             and (not SandboxAllows(PtrStr(s2), puWrite)) then
          begin
            GAuthDenied := True;
            Result := SQLITE_DENY;
          end;
        end;
      SQLITE_FUNCTION:
        { load_extension() names a file and then RUNS it. Nothing here calls
          sqlite3_enable_load_extension, so SQLite already refuses it -- measured
          -- but a default someone else chose is not a guarantee this package
          made, and it is the same class: a path inside a statement. }
        if SandboxActive and (s2 <> nil) and SameText(PtrStr(s2), 'load_extension') then
        begin
          GAuthDenied := True;
          Result := SQLITE_DENY;
        end;
    end;
  except
    GAuthDenied := True;
    Result := SQLITE_DENY;
  end;
end;

{ True when the connection may be handed to a script. A build without the
  authorizer (SQLITE_OMIT_AUTHORIZATION does not export it) can still serve an
  UNSANDBOXED host exactly as before; a sandboxed one it cannot serve at all,
  and saying so is better than a cage with a door in the back. }
function InstallAuthorizer(ADb: psqlite3): Boolean;
begin
  Result := False;
  if Assigned(sqlite3_set_authorizer) then
    Result := sqlite3_set_authorizer(ADb, @SandboxAuthorizer, nil) = SQLITE_OK;
  if not Result then Result := not SandboxActive;
end;

procedure SetErrFromDb(ADb: TSqliteDb);
begin
  if (ADb <> nil) and (ADb.DbPtr <> nil) then
  begin
    GLastErr := sqlite3_errcode(ADb.DbPtr);
    GLastMsg := PtrStr(sqlite3_errmsg(ADb.DbPtr));
  end;
end;

{ THE TEXT OF A STATEMENT IS READ WHOLE BEFORE IT CAN DO ANYTHING (round 9).
  sqlite3_prepare_v2 and sqlite3_exec tokenize every byte of what they are
  given -- a 4 MB comment included -- and the length is in hand before the
  call, so this is RULE 1 work and not the one sqlite3_step the binding cannot
  interrupt: 3000 sqlite_prepare@ of 4 MB of SQL ran 24296 ms under MaxSteps
  1000000 alone and reported success. Priced here, where every statement this
  package hands SQLite passes, and written into the caller's error. }
const
  SqlTextMilli = BudgetMilliRewrite;

{ Run a non-query statement (or several, ';'-separated). Records the error on
  failure. Autocommit is on unless a BEGIN opened a transaction. }
function ExecSql(const AWho: String; ADb: TSqliteDb; const ASql: String;
                 var Err: TPhosphorError): Boolean;
var rc: Integer; msg: PAnsiChar;
begin
  Result := False;
  if not BudgetLinearOk(AWho, Length(ASql), SqlTextMilli, Err) then Exit;
  if (ADb = nil) or (ADb.DbPtr = nil) then Exit;
  msg := nil;
  GAuthDenied := False;
  GAuthPath := '';
  rc := sqlite3_exec(ADb.DbPtr, PAnsiChar(ASql), nil, nil, @msg);
  if msg <> nil then sqlite3_free(msg);
  Result := (rc = SQLITE_OK);
  // A path refused inside the SQL says so in this package's words, not sqlite's.
  if not Result then
    if GAuthDenied then RefusePath else SetErrFromDb(ADb);
end;

function PrepareStmt(const AWho: String; ADb: TSqliteDb; const ASql: String;
                     out AStmt: psqlite3_stmt; var Err: TPhosphorError): Boolean;
var rc: Integer;
begin
  AStmt := nil;
  if not BudgetLinearOk(AWho, Length(ASql), SqlTextMilli, Err) then Exit(False);
  if (ADb = nil) or (ADb.DbPtr = nil) then Exit(False);
  GAuthDenied := False;
  GAuthPath := '';
  rc := sqlite3_prepare_v2(ADb.DbPtr, PAnsiChar(ASql), -1, @AStmt, nil);
  Result := (rc = SQLITE_OK) and (AStmt <> nil);
  if not Result then
  begin
    if GAuthDenied then RefusePath else SetErrFromDb(ADb);
    if AStmt <> nil then begin sqlite3_finalize(AStmt); AStmt := nil; end;
  end;
end;

{ Register a freshly prepared statement as a child of its database. The filename
  the authorizer approved during THAT prepare travels with it; only a statement
  handed back to a script needs it, because only there can script code run --
  a chdir, a pragma -- between the prepare and the step. }
function RegisterStmt(AOwner: TSqliteDb; AStmt: psqlite3_stmt): TValue;
var s: TSqliteStmt;
begin
  { From the Create on, the statement belongs to s, whose destructor finalizes
    it; if registering raises, s is freed here so the statement goes with it
    rather than holding the connection open (see TSqliteDb.CloseConn). }
  s := TSqliteStmt.Create(AOwner, AStmt);
  try
    s.AuthPath := GAuthPath;
    s.HandleId := RegisterHandle(s);
  except
    s.Free;
    raise;
  end;
  AOwner.Children.Add(s);
  Result := ValHandle(s.HandleId);
end;

{ Step, tracking the on-row / stepped state. Returns 1 for a row, 0 otherwise. }
function DoStep(AStmt: TSqliteStmt): Integer;
var rc, i: Integer;
begin
  { AN EXHAUSTED CURSOR STAYS EXHAUSTED, EVERY SUBSEQUENT TIME.

    sqlite3_prepare_v2 gives sqlite3_step an automatic reset: stepping again after
    SQLITE_DONE silently RE-RUNS the statement from the top. This asked sqlite3
    and believed the answer, so step 4 of a two-row result handed back row 1 again
    and sqlite_eof dropped from 1 back to 0. A drain loop still terminated, which
    is why no suite saw it -- but a second pass over the same handle double-counted
    every row, a defensive `if sqlite_step(c@) = 1` re-read a result already
    consumed, and a loop that re-checks an exhausted cursor never ended at all.
    sqlite_reset is the documented way to "re-run the statement from the top", and
    it is now the only way; it clears this latch.

    Latched on SQLITE_DONE ONLY. An rc that is neither ROW nor DONE -- SQLITE_BUSY
    above all -- is a step the caller may legitimately retry, and latching that
    would answer 0 forever for a cursor that was never finished: a new wrong
    answer in place of the old one. }
  if AStmt.Done then
  begin
    AStmt.OnRow := False;
    SetLength(AStmt.RowTypes, 0);
    Exit(0);
  end;
  { THE AUTHORIZER ANSWERED AT PREPARE. SQLITE OPENS THE FILE HERE.

    For an ATTACH those are two different moments, and between them a script may
    move either base a relative name resolves against -- dir_setcurrent, or
    PRAGMA data_store_directory, which is a process-wide global. Measured on
    3.48.0: prepared in A\sub, stepped from A, `attach '../q2.db'` was authorized
    as A\q2.db and created the file one directory ABOVE A. So the same question is
    asked again now, against the base in force now, before the step that would
    create anything. Empty unless a sandbox was active at prepare, so an
    unsandboxed run and every ordinary cursor pay nothing. }
  if (AStmt.AuthPath <> '') and (not SqlPathAllowed(AStmt.AuthPath, True)) then
  begin
    RefusePath();
    AStmt.OnRow := False;
    SetLength(AStmt.RowTypes, 0);
    Exit(0);
  end;
  AStmt.Stepped := True;
  { VACUUM INTO's callback arrives HERE rather than at prepare, so a refusal can
    land on the step -- and did, reported as sqlite's own "authorization denied"
    (23) instead of this package's words. Cleared before, read after. }
  GAuthDenied := False;
  rc := sqlite3_step(AStmt.StmtPtr);
  SetLength(AStmt.RowTypes, 0);
  if rc = SQLITE_ROW then
  begin
    AStmt.OnRow := True;
    // The types are captured HERE, the moment the row arrives. Reading a column as
    // text converts it in place, so asking afterwards reports the conversion's type
    // rather than the row's -- sqlite_isblob answered 1 before a sqlite_getstr$ and
    // 0 after it, for the same row, with no step in between.
    SetLength(AStmt.RowTypes, sqlite3_column_count(AStmt.StmtPtr));
    for i := 0 to High(AStmt.RowTypes) do
      AStmt.RowTypes[i] := sqlite3_column_type(AStmt.StmtPtr, i);
    Result := 1;
  end
  else
  begin
    AStmt.OnRow := False;
    Result := 0;
    if rc = SQLITE_DONE then
      AStmt.Done := True
    else if GAuthDenied then
      RefusePath()
    else
    begin
      GLastErr := rc;
      SetErrFromDb(AStmt.Owner);
    end;
  end;
end;

{ A column value as a Phosphor number: an integer stays an integer. }
function ColNum(AStmt: TSqliteStmt; ACol: Integer): TValue;
begin
  if sqlite3_column_type(AStmt.StmtPtr, ACol) = SQLITE_INTEGER then
    Result := ValInt(sqlite3_column_int64(AStmt.StmtPtr, ACol))
  else
    Result := ValDouble(sqlite3_column_double(AStmt.StmtPtr, ACol));
end;

{ The 0-based C column index for a 1-based BASIC name lookup, or -1 if absent. }
function FindCol(AStmt: TSqliteStmt; const AName: String): Integer;
var i, cnt: Integer;
begin
  Result := -1;
  cnt := sqlite3_column_count(AStmt.StmtPtr);
  for i := 0 to cnt - 1 do
    if SameText(PtrStr(sqlite3_column_name(AStmt.StmtPtr, i)), AName) then
      Exit(i);
end;

{ Double-quote-wrap a SQL identifier (a table name), doubling internal quotes. }
{ ESCAPING IS A REPLACE (round 8: neither door asked anything). Priced by the
  model PhosphorBudget states for a search -- the quotes are its first-byte
  hits, each one a splice -- plus the answer copied once, at most twice the
  text. }
function EscapePriceOk(const AWho, S: String; AQuote: Char; var Err: TPhosphorError): Boolean;
var hits, units: Int64;
begin
  units := BudgetSearchCostHits(S, AQuote, False, hits);
  if units < High(Int64) div 2 then
    units := units + BudgetMilliUnits(hits, BudgetMilliItem) +
             BudgetMilliUnits(Int64(Length(S)) + hits, BudgetMilliCopy);
  Result := BudgetAllows(units);
  if not Result then Err := BudgetRefusal(AWho);
end;

function QuoteIdent(const AName: String): String;
begin
  Result := '"' + StringReplace(AName, '"', '""', [rfReplaceAll]) + '"';
end;

function EscapeSql(const S: String): String;
begin
  Result := StringReplace(S, '''', '''''', [rfReplaceAll]);
end;

{ Bind one fpjson node to a 1-based sqlite parameter.

  AN INTEGER IS BOUND AS AN INTEGER, whatever width fpjson gave it (2026-10-09,
  round 3, found by the JSON fixer). Only ntInteger -- 32 bits -- was bound with
  bind_int64; an ntInt64 went through AsFloat, so 2^53+1 was stored as the REAL
  9007199254740992 and every integer past 2^31 changed its SQL type. An ntQWord
  (past 2^63-1) cannot be an SQLite INTEGER, so it is a REAL -- read from its
  exact digits by the one correctly rounded reader, not by FPC's QWord-to-Double
  conversion, which is one ulp off for some of them. }
procedure BindNode(AStmt: psqlite3_stmt; AParam: Integer; ANode: TJSONData;
  const ANested: String);
var s: String;
begin
  case ANode.JSONType of
    { A NESTED MEMBER IS BOUND AS ITS JSON TEXT (2026-10-09, round 4). This
      routine used to send it to fpjson's AsString, which RAISES for an array or
      an object ("Cannot convert data from array value"): mid-bind, past every
      finalize, so insertjson leaked its statement and the connection could not
      be closed. Its text is the one json_stringify$ writes for that member --
      the same reading json_gets$ gives a nested member -- and the caller has
      rendered it already (ANested, see NestedTexts), because a member with NO
      text has to be found before anything is bound, not halfway through. }
    jtArray, jtObject:
      sqlite3_bind_text(AStmt, AParam, PAnsiChar(ANested), Length(ANested),
        sqlite3_destructor_type(SQLITE_TRANSIENT));
    jtNumber:
      case TJSONNumber(ANode).NumberType of
        ntInteger, ntInt64:
          sqlite3_bind_int64(AStmt, AParam, ANode.AsInt64);
        ntQWord:
          sqlite3_bind_double(AStmt, AParam, ReadNumberText(ANode.AsString).Value);
      else
        sqlite3_bind_double(AStmt, AParam, ANode.AsFloat);
      end;
    jtNull:
      sqlite3_bind_null(AStmt, AParam);
    jtBoolean:
      sqlite3_bind_int64(AStmt, AParam, Ord(ANode.AsBoolean));
  else
    begin
      s := ANode.AsString;
      sqlite3_bind_text(AStmt, AParam, PAnsiChar(s), Length(s),
        sqlite3_destructor_type(SQLITE_TRANSIENT));
    end;
  end;
end;

{ THE TEXT EACH NESTED MEMBER WILL BE BOUND AS, before anything is bound.

  ATexts[i] is the JSON text of member i when it is an array or an object and
  AWanted[i] is True (bindjson passes False for a key no parameter names: it is
  never bound, so it is never asked). Result False names the first member that
  has NO text -- JsonText answers '' exactly when the renderer refused, and no
  array or object has '' as its text ('[]' at the least). There are two
  refusals: the run's budget ran out while rendering (reported as the budget
  refusal, AErr), or the member holds a non-finite number, which a tree this
  package built can carry (a fetched REAL 1e999) and which json_stringify$
  refuses to write -- reported as SQLITE_MISMATCH with the member's name. Either
  way the caller binds NOTHING: a refusal halfway through a bind left the
  members before it bound and the rest stale, and the next step wrote a row of
  the two mixed. }
function NestedTexts(AObj: TJSONObject; const AWanted: array of Boolean;
  const AFn: String; out ATexts: TStringArray; out AErr: TPhosphorError): Boolean;
var i: Integer; n: TJSONData; e2: TPhosphorError;
begin
  AErr := NoError();
  Result := True;
  SetLength(ATexts, AObj.Count);
  for i := 0 to AObj.Count - 1 do
  begin
    ATexts[i] := '';
    n := AObj.Items[i];
    if (not AWanted[i]) or not (n.JSONType in [jtArray, jtObject]) then Continue;
    e2 := NoError();
    ATexts[i] := JsonText(n, False, 2, 0, AFn, e2);
    if IsError(e2) then
    begin
      if BudgetSpent() then
        AErr := BudgetRefusal(AFn)
      else
      begin
        GLastErr := SQLITE_MISMATCH;
        GLastMsg := AFn + ': member "' + AObj.Names[i] +
                    '" holds a number out of range and has no JSON text';
      end;
      Exit(False);
    end;
  end;
end;

{ The current row as a fresh JSON object (empty when the cursor is not on a row),
  or nil with AWhy set when a column's name cannot be a JSON member name.

  ONE MEMBER PER COLUMN NAME, AND THE LAST COLUMN OF A NAME WINS (2026-10-08). A
  row object cannot hold two members of one name, and SQL makes such rows all
  the time: `select * from a join b` where both tables have an `id`. fpjson's Add
  RAISED on the second -- "Duplicate object member" -- so a join of two tables
  with an id could not be fetched at all. The later column now replaces the
  earlier, as a row read into a dictionary does; aliasing (`a.id as a_id`) keeps
  both. A name past 255 bytes cannot be kept apart from its neighbours (see
  JSON_MAX_NAME in PhosphorJsonLib) and is refused. }
function BuildRowObject(AStmt: TSqliteStmt; out AWhy: String): TJSONObject;
var i, cnt, at: Integer; nm: String;
begin
  AWhy := '';
  Result := TJSONObject.Create();
  if not AStmt.OnRow then Exit;
  cnt := sqlite3_column_count(AStmt.StmtPtr);
  for i := 0 to cnt - 1 do
  begin
    nm := PtrStr(sqlite3_column_name(AStmt.StmtPtr, i));
    if Length(nm) > 255 then
    begin
      AWhy := Format('column %d''s name is %d bytes, and a json member name is at ' +
                     'most 255 -- alias it shorter', [i + 1, Length(nm)]);
      FreeAndNil(Result);
      Exit;
    end;
    at := Result.IndexOfName(nm);
    if at >= 0 then Result.Delete(at);
    case sqlite3_column_type(AStmt.StmtPtr, i) of
      SQLITE_INTEGER: Result.Add(nm, sqlite3_column_int64(AStmt.StmtPtr, i));
      SQLITE_FLOAT:   Result.Add(nm, sqlite3_column_double(AStmt.StmtPtr, i));
      SQLITE_NULL:    Result.Add(nm, TJSONNull.Create());
    else
      Result.Add(nm, ColStr(AStmt.StmtPtr, i));
    end;
  end;
end;

function OpenDatabase(const AWho, APath: String; var Err: TPhosphorError): TValue;
var p: psqlite3; rc: Integer; full: String;
begin
  Result := ValHandle(0);
  // The path is resolved (SqlTarget) and handed to the OS: priced first.
  if not BudgetLinearOk(AWho, Length(APath), BudgetMilliOs, Err) then Exit;
  if not GReady then Exit;
  { THE GUARD LIVES HERE, not only in the registered function, so every caller is
    covered including any added later. ':memory:' is not a path -- sqlite reads it
    as "no file at all" -- so it is the one name that bypasses the check without
    touching a disk.

    It asks the SAME question the authorizer asks, through the same resolver, and
    for the same reason: sqlite3_open resolves a relative name through the VFS
    too, so a data directory pointed back at the root turned sqlite_open@'s own
    argument into a file one level outside it. Judging the name the process's
    working directory spells was never judging the file that gets created.

    '' is refused here where SQL allows it: inside a statement it names SQLite's
    anonymous scratch database, but as an ARGUMENT it is a path a program
    computed by accident, and IsPerilousPath has refused it since the day a
    confined run wrote into C:\Dev. }
  if (APath <> ':memory:') and
     ((APath = '') or (not SqlTarget(APath, True, full))
                   or (not SandboxAllows(full, puWrite))
                   or SpecialRefused(full, True)) then
  begin
    RefusePath();
    Exit;
  end;
  p := nil;
  rc := sqlite3_open(PAnsiChar(APath), @p);
  if (rc <> SQLITE_OK) or (p = nil) then
  begin
    GLastErr := rc;
    if p <> nil then
    begin
      GLastMsg := PtrStr(sqlite3_errmsg(p));
      sqlite3_close(p);
    end;
    Exit;
  end;
  { AND THE SECOND DOOR, BEFORE ANY SQL CAN RUN. The check above bounds the file
    this handle is opened ON; every other file it can reach is named inside a
    statement -- ATTACH, VACUUM INTO -- where an argument gate never looks. The
    authorizer is SQLite's own parser answering that question, so it goes on here,
    on EVERY connection including ':memory:' (the escape that was reported began
    at sqlite_open@() with no argument at all). }
  if not InstallAuthorizer(p) then
  begin
    sqlite3_close(p);
    GLastErr := 14;   // SQLITE_CANTOPEN
    GLastMsg := 'refused: this SQLite build has no authorizer, so a sandboxed ' +
                'host cannot bound the files SQL names';
    Exit;
  end;
  Result := ValHandle(RegisterHandle(TSqliteDb.Create(p, APath)));
end;

// --- connection -------------------------------------------------------------
function f_available(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValInt(Ord(GReady)); end;

function f_open_mem(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := OpenDatabase('sqlite_open@', ':memory:', Err); end;

{ A DATABASE IS A FILE. This package asked the gate nowhere, and
  check-sandbox.py could not see it: sqlite3_open is a C call, not one of the
  Pascal primitives the gate scans for. A run confined by --sandbox created an
  8KB database in C:\Dev on 2026-09-06 while an ordinary write to the same
  directory was refused.

  puWrite, not puRead: sqlite3_open CREATES the file when it is not there, so a
  read-only-looking call is a write. sqlite_open@ with no argument opens an
  in-memory database and touches nothing, which is why only this arity is
  guarded. }
function f_open(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := OpenDatabase('sqlite_open@', Args[0].Str, Err);   // which prices and gates it
end;

function f_close(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; rc: Integer;
begin
  Err := NoError();
  // TYPE-CHECKED before freeing. This used to free whatever the handle named, so
  // sqlite_close(o@) on a JSON object returned 1 and destroyed it -- a
  // use-after-free waiting for the next read of o@. Lenient about a stale handle
  // (0, like every other free), strict about freeing something it does not own.
  if not GetDb(Args[0].Hnd, db) then Exit(ValInt(0));
  { 1 MEANS CLOSED. It used to mean "the handle was freed", while sqlite3_close
    answered BUSY unread and the database stayed open and locked underneath. Ask
    first: a refusal is reported like any other failure here -- 0, with SQLite's
    code and message left for sqlite_error() -- and the handle stays open, so
    the program can see it (sqlite_isopen) and close it again. }
  rc := db.CloseConn();
  if rc <> SQLITE_OK then
  begin
    GLastErr := rc;
    GLastMsg := PtrStr(sqlite3_errmsg(db.DbPtr));   // still open: it can be asked
    Exit(ValInt(0));
  end;
  Result := ValInt(Ord(FreeHandle(Args[0].Hnd)));   // closed already; frees the object
end;

function f_isopen(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(Ord(GetDb(Args[0].Hnd, db)));
end;

function f_path(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValStr('');
  if GetDb(Args[0].Hnd, db) then Result := ValStr(db.Path);
end;

function f_version(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if GReady then Result := ValStr(PtrStr(sqlite3_libversion())) else Result := ValStr('');
end;

// --- simple query -----------------------------------------------------------
function f_exec(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  Result := ValInt(Ord(ExecSql('sqlite_exec', db, Args[1].Str, Err)));
end;

function f_scalar_str(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt;
begin
  Err := NoError();
  Result := ValStr('');
  if not GetDb(Args[0].Hnd, db) then Exit;
  if not PrepareStmt('sqlite_scalar$', db, Args[1].Str, st, Err) then Exit;
  { EVERY STATEMENT PREPARED INSIDE A CALL IS FINALIZED IN A FINALLY -- here and
    in every routine below that prepares one. One that is not, on any exit an
    exception takes, holds the connection open after sqlite_close (see
    TSqliteDb.CloseConn). }
  try
    if sqlite3_step(st) = SQLITE_ROW then Result := ValStr(ColStr(st, 0));
    if BudgetSpent() then begin Err := BudgetRefusal('sqlite_scalar$'); Result := ValStr(''); end;
    { A path refused inside the SQL can be refused at the STEP rather than at the
      prepare -- VACUUM INTO's callback arrives there -- and this route reported
      nothing at all for it: no code, no message, an empty answer. PrepareStmt
      cleared the flag just above, and only the refusal is recorded, so an
      ordinary step failure still answers exactly what it always answered. }
    if GAuthDenied then RefusePath();
  finally
    sqlite3_finalize(st);
  end;
end;

function f_scalar_num(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt;
begin
  Err := NoError();
  Result := ValDouble(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  if not PrepareStmt('sqlite_scalar', db, Args[1].Str, st, Err) then Exit;
  try
    if sqlite3_step(st) = SQLITE_ROW then Result := ValDouble(sqlite3_column_double(st, 0));
    { A path refused inside the SQL can be refused at the STEP rather than at the
      prepare -- VACUUM INTO's callback arrives there -- and this route reported
      nothing at all for it: no code, no message, an empty answer. PrepareStmt
      cleared the flag just above, and only the refusal is recorded, so an
      ordinary step failure still answers exactly what it always answered. }
    if GAuthDenied then RefusePath();
  finally
    sqlite3_finalize(st);
  end;
end;

function f_query_str(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt; r, row: String; i, cnt: Integer;
begin
  Err := NoError();
  Result := ValStr('');
  if not GetDb(Args[0].Hnd, db) then Exit;
  if not PrepareStmt('sqlite_query$', db, Args[1].Str, st, Err) then Exit;
  r := '';
  { A RESULT SET IS A LOOP WITH NO ARGUMENT ON IT. "select * from big" steps a
    row at a time inside one opCall, and neither the SQL text nor anything else in
    hand says how many rows that is -- RULE 2, so each row is charged and the loop
    stops when the run's budget does. (A single sqlite3_step over a
    non-indexed join can itself run for minutes and is NOT interruptible through
    this binding: sqlite3_progress_handler is not among the entry points
    SQLite3Dyn imports. That is stated in scripts/check-budget.py rather than
    left to be discovered.) }
  try
    while sqlite3_step(st) = SQLITE_ROW do
    begin
      row := '';
      cnt := sqlite3_column_count(st);
      for i := 0 to cnt - 1 do
      begin
        if i > 0 then row := row + #9;
        row := row + ColStr(st, i);
      end;
      r := r + row + #10;
      if not BudgetCharge(Int64(1) + Length(row)) then
      begin
        Err := BudgetRefusal('sqlite_query$');
        Exit(ValStr(''));   // the finally finalizes
      end;
    end;
    { A path refused inside the SQL can be refused at the STEP rather than at the
      prepare -- VACUUM INTO's callback arrives there -- and this route reported
      nothing at all for it: no code, no message, an empty answer. PrepareStmt
      cleared the flag above and only the first failing step can set it, so the
      loop has already ended by the time this is read. }
    if GAuthDenied then RefusePath();
  finally
    sqlite3_finalize(st);
  end;
  Result := ValStr(r);
end;

// --- bookkeeping ------------------------------------------------------------
function f_changes(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(sqlite3_changes(db.DbPtr));
end;

function f_totalchanges(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(sqlite3_total_changes(db.DbPtr));
end;

function f_lastid(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(sqlite3_last_insert_rowid(db.DbPtr));
end;

// --- introspection ----------------------------------------------------------
function f_tableexists(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt; nm: String;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  if not PrepareStmt('sqlite_tableexists', db,
                     'SELECT 1 FROM sqlite_master WHERE type=''table'' AND name=?', st, Err) then Exit;
  try
    nm := Args[1].Str;
    sqlite3_bind_text(st, 1, PAnsiChar(nm), Length(nm), sqlite3_destructor_type(SQLITE_TRANSIENT));
    if sqlite3_step(st) = SQLITE_ROW then Result := ValInt(1);
  finally
    sqlite3_finalize(st);
  end;
end;

function f_tables(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt; arr: TJSONArray;
begin
  Err := NoError();
  Result := ValHandle(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  arr := TJSONArray.Create();
  try
    if PrepareStmt('sqlite_tables@', db, 'SELECT name FROM sqlite_master WHERE type=''table'' AND ' +
      'name NOT LIKE ''sqlite_%'' ORDER BY name', st, Err) then
    try
      while sqlite3_step(st) = SQLITE_ROW do
      begin
        // Add(TJSONData): the plain-string array overload re-encodes any byte >= $80,
        // so a table holding accented text came back mojibake.
        arr.Add(TJSONString.Create(ColStr(st, 0)));
        if not BudgetCharge(BudgetUnitsPerStep) then
        begin
          Err := BudgetRefusal('sqlite_tables@');
          Break;   // the array so far is handed back, as it always was
        end;
      end;
    finally
      sqlite3_finalize(st);
    end;
  except
    arr.Free;
    raise;
  end;
  Result := ValHandle(JsonRegisterNode(arr, True));
end;

function f_columns(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt; arr: TJSONArray; o: TJSONObject;
begin
  Err := NoError();
  Result := ValHandle(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  // The table name is quoted (a replace) and handed to SQLite in a statement.
  if not EscapePriceOk('sqlite_columns@', Args[1].Str, '"', Err) then Exit;
  arr := TJSONArray.Create();
  try
    if PrepareStmt('sqlite_columns@', db, 'PRAGMA table_info(' + QuoteIdent(Args[1].Str) + ')', st, Err) then
    try
      while sqlite3_step(st) = SQLITE_ROW do
      begin
        o := TJSONObject.Create();
        arr.Add(o);
        o.Add('name', ColStr(st, 1));
        o.Add('type', ColStr(st, 2));
        o.Add('notnull', sqlite3_column_int64(st, 3));
        o.Add('pk', sqlite3_column_int64(st, 5));
        if not BudgetCharge(BudgetUnitsPerStep) then
        begin
          Err := BudgetRefusal('sqlite_columns@');
          Break;   // the array so far is handed back, as it always was
        end;
      end;
    finally
      sqlite3_finalize(st);
    end;
  except
    arr.Free;
    raise;
  end;
  Result := ValHandle(JsonRegisterNode(arr, True));
end;

// --- prepared statements ----------------------------------------------------
function f_prepare(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; st: psqlite3_stmt;
begin
  Err := NoError();
  Result := ValHandle(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  if PrepareStmt('sqlite_prepare@', db, Args[1].Str, st, Err) then Result := RegisterStmt(db, st);
end;

function f_step(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetStmt(Args[0].Hnd, s) then Result := ValInt(DoStep(s));
end;

function f_eof(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValInt(1);
  if GetStmt(Args[0].Hnd, s) then Result := ValInt(Ord(not s.OnRow));
end;

function f_reset(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  sqlite3_reset(s.StmtPtr);
  s.OnRow := False;
  s.Stepped := False;
  s.Done := False;     // the one call that re-opens an exhausted cursor -- see DoStep
  Result := ValInt(1);
end;

function f_clearbind(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  sqlite3_clear_bindings(s.StmtPtr);
  Result := ValInt(1);
end;

function f_finalize(const Args: array of TValue; out Err: TPhosphorError): TValue;
var st: TSqliteStmt;
begin
  Err := NoError();
  if not GetStmt(Args[0].Hnd, st) then Exit(ValInt(0));   // frees only a statement
  Result := ValInt(Ord(FreeHandle(Args[0].Hnd)));   // frees + revokes the statement id
end;

// --- binding (parameters are 1-based) ---------------------------------------
function f_bindstr(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; v: String;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  v := Args[2].Str;
  sqlite3_bind_text(s.StmtPtr, ArgI32(Args[1]), PAnsiChar(v), Length(v),
    sqlite3_destructor_type(SQLITE_TRANSIENT));
  Result := ValInt(1);
end;

function f_bindnum(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; p: Integer;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  p := ArgI32(Args[1]);
  if Args[2].Kind = vkInt then
    sqlite3_bind_int64(s.StmtPtr, p, Args[2].Int)
  else
    sqlite3_bind_double(s.StmtPtr, p, AsDouble(Args[2]));
  Result := ValInt(1);
end;

function f_bindnull(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  sqlite3_bind_null(s.StmtPtr, ArgI32(Args[1]));
  Result := ValInt(1);
end;

function f_bindjson(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; node: TJSONData; obj: TJSONObject; i: Integer;
    params: array of Integer; wanted: array of Boolean; texts: TStringArray;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  if not JsonNodeFromHandle(Args[1].Hnd, node) then Exit;
  if not (node is TJSONObject) then Exit;
  obj := TJSONObject(node);
  // A parameter looked up per member, and the nested ones rendered (charged).
  if not BudgetLinearOk('sqlite_bindjson', obj.Count, BudgetMilliNode, Err) then Exit;
  // Match by name: a parameter written :key. A key with no such parameter is
  // skipped, exactly as the reference documents -- and is never rendered.
  SetLength(params, obj.Count);
  SetLength(wanted, obj.Count);
  for i := 0 to obj.Count - 1 do
  begin
    params[i] := sqlite3_bind_parameter_index(s.StmtPtr, PAnsiChar(':' + obj.Names[i]));
    wanted[i] := params[i] > 0;
  end;
  // All or nothing: a member with no text is found before anything is bound,
  // and the statement's bindings are then left exactly as they were.
  if not NestedTexts(obj, wanted, 'sqlite_bindjson', texts, Err) then Exit;
  for i := 0 to obj.Count - 1 do
    if wanted[i] then BindNode(s.StmtPtr, params[i], obj.Items[i], texts[i]);
  Result := ValInt(1);
end;

// --- column metadata (columns are 1-based) ----------------------------------
function f_colcount(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetStmt(Args[0].Hnd, s) then Result := ValInt(sqlite3_column_count(s.StmtPtr));
end;

function f_colname(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValStr('');
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := ArgI32(Args[1]) - 1;
  if (c >= 0) and (c < sqlite3_column_count(s.StmtPtr)) then
    Result := ValStr(PtrStr(sqlite3_column_name(s.StmtPtr, c)));
end;

function f_colindex(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(0);   // 0 = not found (1-based indices start at 1)
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := FindCol(s, Args[1].Str);
  if c >= 0 then Result := ValInt(c + 1);
end;

function f_coltype(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(SQLITE_NULL);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := ArgI32(Args[1]) - 1;
  if s.OnRow and (c >= 0) and (c < sqlite3_column_count(s.StmtPtr)) then
    if (c >= 0) and (c <= High(s.RowTypes)) then Result := ValInt(s.RowTypes[c])
    else Result := ValInt(sqlite3_column_type(s.StmtPtr, c));
end;

function f_coltypename(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  case ArgI32(Args[0]) of
    SQLITE_INTEGER: Result := ValStr('integer');
    SQLITE_FLOAT:   Result := ValStr('float');
    SQLITE_TEXT:    Result := ValStr('text');
    SQLITE_BLOB:    Result := ValStr('blob');
    SQLITE_NULL:    Result := ValStr('null');
  else
    Result := ValStr('unknown');
  end;
end;

// --- row getters ------------------------------------------------------------
function f_getstr(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValStr('');
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := ArgI32(Args[1]) - 1;
  if s.OnRow and (c >= 0) and (c < sqlite3_column_count(s.StmtPtr)) then
    Result := ValStr(ColStr(s.StmtPtr, c));
  if BudgetSpent() then begin Err := BudgetRefusal('sqlite_getstr$'); Result := ValStr(''); end;
end;

function f_getnum(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := ArgI32(Args[1]) - 1;
  if s.OnRow and (c >= 0) and (c < sqlite3_column_count(s.StmtPtr)) then
    Result := ColNum(s, c);
end;

function f_gets(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValStr('');
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := FindCol(s, Args[1].Str);
  if s.OnRow and (c >= 0) then Result := ValStr(ColStr(s.StmtPtr, c));
  if BudgetSpent() then begin Err := BudgetRefusal('sqlite_gets$'); Result := ValStr(''); end;
end;

function f_getn(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := FindCol(s, Args[1].Str);
  if s.OnRow and (c >= 0) then Result := ColNum(s, c);
end;

function f_isnull(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(1);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := ArgI32(Args[1]) - 1;
  if s.OnRow and (c >= 0) and (c < sqlite3_column_count(s.StmtPtr)) then
    Result := ValInt(Ord(sqlite3_column_type(s.StmtPtr, c) = SQLITE_NULL));
end;

function f_isn(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(1);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := FindCol(s, Args[1].Str);
  if s.OnRow and (c >= 0) then
    Result := ValInt(Ord(sqlite3_column_type(s.StmtPtr, c) = SQLITE_NULL));
end;

function f_isblob(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; c: Integer;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  c := ArgI32(Args[1]) - 1;
  if s.OnRow and (c >= 0) and (c < sqlite3_column_count(s.StmtPtr)) then
    if (c >= 0) and (c <= High(s.RowTypes)) then
      Result := ValInt(Ord(s.RowTypes[c] = SQLITE_BLOB))
    else Result := ValInt(Ord(sqlite3_column_type(s.StmtPtr, c) = SQLITE_BLOB));
end;

// --- rows as JSON -----------------------------------------------------------
{ The row as a registered JSON document, or the reason it cannot be one.

  A ROW WHOSE TEXT THE BUDGET STOPPED COPYING IS NOT A ROW (round 9). ColStr
  answers '' when its charge is refused, and latches -- it says so, and says the
  caller reports. This caller did not ask: sqlite_row@ and sqlite_fetchone@
  handed back an object whose refused column and every text column after it
  were "", rc = 0, the 1-byte id of a row beside a 20 MB column included. The
  object is freed and the refusal named, as sqlite_getstr$ beside it does. }
function RowValue(const AWho: String; AStmt: TSqliteStmt;
                  out Err: TPhosphorError): TValue;
var o: TJSONObject; why: String;
begin
  o := BuildRowObject(AStmt, why);
  if BudgetSpent() then
  begin
    o.Free;
    Err := BudgetRefusal(AWho);
    Exit(ValHandle(0));
  end;
  if o = nil then
  begin
    Err := MakeError(peRuntime, why);
    Exit(ValHandle(0));
  end;
  Result := ValHandle(JsonRegisterNode(o, True));
end;

function f_row(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValHandle(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  Result := RowValue('sqlite_row@', s, Err);
end;

function f_fetchone(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt;
begin
  Err := NoError();
  Result := ValHandle(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  DoStep(s);   // advance, then hand back the new current row (empty object at end)
  Result := RowValue('sqlite_fetchone@', s, Err);
end;

function f_fetchall(const Args: array of TValue; out Err: TPhosphorError): TValue;
var s: TSqliteStmt; arr: TJSONArray; row: TJSONObject; why: String;
begin
  Err := NoError();
  Result := ValHandle(0);
  if not GetStmt(Args[0].Hnd, s) then Exit;
  arr := TJSONArray.Create();
  if not s.Stepped then DoStep(s);   // a fresh cursor: land on the first row
  // CHARGED PER ROW, like sqlite_query$ and sqlite_tables@ beside it. This loop
  // was the one member of the family left out: it accumulates EVERY row of a
  // query into a JSON array inside one opCall, so a select over a large table
  // built the whole answer with no ceiling able to look at it. The refusal is
  // reported rather than swallowed, because a short array is a wrong answer.
  while s.OnRow do
  begin
    if not BudgetCharge(BudgetUnitsPerStep) then
    begin
      arr.Free;
      Err := BudgetRefusal('sqlite_fetchall@');
      Exit(ValHandle(0));
    end;
    row := BuildRowObject(s, why);
    { Asked of EVERY row, not only at the top of the next: the charge above
      sees a latch that the previous row's ColStr set, but the LAST row has no
      next, and its emptied text columns went out inside a success (round 9). }
    if BudgetSpent() then
    begin
      row.Free;
      arr.Free;
      Err := BudgetRefusal('sqlite_fetchall@');
      Exit(ValHandle(0));
    end;
    if row = nil then
    begin
      arr.Free;
      Err := MakeError(peRuntime, why);
      Exit(ValHandle(0));
    end;
    arr.Add(row);
    DoStep(s);
  end;
  Result := ValHandle(JsonRegisterNode(arr, True));
end;

// --- JSON write path --------------------------------------------------------
function f_insertjson(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; node: TJSONData; obj: TJSONObject; st: psqlite3_stmt;
    cols, vals, sql: String; i: Integer; wanted: array of Boolean; texts: TStringArray;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  if not JsonNodeFromHandle(Args[2].Hnd, node) then Exit;
  if not (node is TJSONObject) then Exit;
  obj := TJSONObject(node);
  if obj.Count = 0 then Exit;
  if not BudgetLinearOk('sqlite_insertjson', obj.Count, BudgetMilliNode, Err) then Exit;
  cols := '';
  vals := '';
  for i := 0 to obj.Count - 1 do
  begin
    { QUADRATIC APPEND, charged as it goes (round 7): the column list is rebuilt
      per member, and a script's object decides how many there are. }
    if not (BudgetAppend(Length(cols)) and BudgetAppend(Length(vals))) then
    begin Err := BudgetRefusal('sqlite_insertjson'); Exit; end;
    if i > 0 then begin cols := cols + ', '; vals := vals + ', '; end;
    cols := cols + QuoteIdent(obj.Names[i]);
    vals := vals + '?';
  end;
  sql := 'INSERT INTO ' + QuoteIdent(Args[1].Str) + ' (' + cols + ') VALUES (' + vals + ')';
  SetLength(wanted, obj.Count);
  for i := 0 to obj.Count - 1 do wanted[i] := True;
  if not NestedTexts(obj, wanted, 'sqlite_insertjson', texts, Err) then Exit;
  if not PrepareStmt('sqlite_insertjson', db, sql, st, Err) then Exit;
  try
    for i := 0 to obj.Count - 1 do
      BindNode(st, i + 1, obj.Items[i], texts[i]);
    if sqlite3_step(st) = SQLITE_DONE then Result := ValInt(sqlite3_changes(db.DbPtr))
    else SetErrFromDb(db);
  finally
    sqlite3_finalize(st);
  end;
end;

function f_updatejson(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; node: TJSONData; obj: TJSONObject; st: psqlite3_stmt;
    sets, sql, where: String; i: Integer; wanted: array of Boolean; texts: TStringArray;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  if not JsonNodeFromHandle(Args[2].Hnd, node) then Exit;
  if not (node is TJSONObject) then Exit;
  obj := TJSONObject(node);
  if obj.Count = 0 then Exit;
  if not BudgetLinearOk('sqlite_updatejson', obj.Count, BudgetMilliNode, Err) then Exit;
  sets := '';
  for i := 0 to obj.Count - 1 do
  begin
    // QUADRATIC APPEND, charged as it goes (round 7), as sqlite_insertjson's.
    if not BudgetAppend(Length(sets)) then
    begin Err := BudgetRefusal('sqlite_updatejson'); Exit; end;
    if i > 0 then sets := sets + ', ';
    sets := sets + QuoteIdent(obj.Names[i]) + ' = ?';
  end;
  where := Args[3].Str;
  sql := 'UPDATE ' + QuoteIdent(Args[1].Str) + ' SET ' + sets;
  if where <> '' then sql := sql + ' WHERE ' + where;
  SetLength(wanted, obj.Count);
  for i := 0 to obj.Count - 1 do wanted[i] := True;
  if not NestedTexts(obj, wanted, 'sqlite_updatejson', texts, Err) then Exit;
  if not PrepareStmt('sqlite_updatejson', db, sql, st, Err) then Exit;
  try
    for i := 0 to obj.Count - 1 do
      BindNode(st, i + 1, obj.Items[i], texts[i]);
    if sqlite3_step(st) = SQLITE_DONE then Result := ValInt(sqlite3_changes(db.DbPtr))
    else SetErrFromDb(db);
  finally
    sqlite3_finalize(st);
  end;
end;

// --- transactions -----------------------------------------------------------
function f_begin(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(Ord(ExecSql('sqlite_begin', db, 'BEGIN', Err)));
end;

function f_commit(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(Ord(ExecSql('sqlite_commit', db, 'COMMIT', Err)));
end;

function f_rollback(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(Ord(ExecSql('sqlite_rollback', db, 'ROLLBACK', Err)));
end;

function f_intrans(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then
    Result := ValInt(Ord(sqlite3_get_autocommit(db.DbPtr) = 0));
end;

// --- text helpers -----------------------------------------------------------
function f_escape(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not EscapePriceOk('sqlite_escape$', Args[0].Str, '''', Err) then Exit(ValStr(''));
  Result := ValStr(EscapeSql(Args[0].Str));
end;

function f_quote(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not EscapePriceOk('sqlite_quote$', Args[0].Str, '''', Err) then Exit(ValStr(''));
  Result := ValStr('''' + EscapeSql(Args[0].Str) + '''');
end;

// --- errors -----------------------------------------------------------------
function f_error(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValInt(GLastErr); end;

function f_errormsg(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(GLastMsg); end;

function f_strerror(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if GReady then Result := ValStr(PtrStr(sqlite3_errstr(ArgI32(Args[0]))))
  else Result := ValStr('');
end;

function f_clearerror(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); GLastErr := 0; GLastMsg := ''; Result := ValInt(0); end;

// --- maintenance ------------------------------------------------------------
function f_backup(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb; full: String;
begin
  Err := NoError();
  Result := ValInt(0);
  if not GetDb(Args[0].Hnd, db) then Exit;
  // The path is resolved, escaped into SQL and handed to the OS: priced first.
  if not BudgetLinearOk('sqlite_backup', Length(Args[1].Str), BudgetMilliOs, Err) then Exit;
  { A PATH ARGUMENT IS A PATH ARGUMENT, whichever language spends it. This one
    was pasted into VACUUM INTO with no gate at all, so a confined script wrote a
    complete copy of its database -- every row -- anywhere on the disk, while
    file_writealltext to the same directory answered 0. The authorizer would
    catch it now as well (VACUUM INTO reaches it as SQLITE_ATTACH), but the
    argument is checked here too, where sqlite_open@ checks its own: an
    argument-shaped hole gets an argument-shaped guard, and the refusal then
    carries this package's words rather than sqlite's.

    Nothing automatic will notice if this line is deleted. check-sandbox.py
    scans for OS primitives and its only SQLite one is the literal string
    'sqlite3_open'; this routine contains no primitive at all, so the gate does
    not even consider it and reports clean either way. That is what
    tests/packages/10_sqlite_sandbox.bas is for.

    Resolved through the shared rule before it is judged: the destination goes
    into VACUUM INTO, which SQLite resolves through its VFS, so a gate that
    resolved it against the process's working directory instead answered about a
    different file the moment a data directory was set -- measured, 8192 bytes
    outside the root. '' is refused here for the reason OpenDatabase gives. }
  if (Args[1].Str = '') or (not SqlTarget(Args[1].Str, True, full))
                        or (not SandboxAllows(full, puWrite))
                        or SpecialRefused(full, True) then
  begin
    RefusePath();
    Exit;
  end;
  // VACUUM INTO writes a fresh, self-contained copy of the whole database.
  Result := ValInt(Ord(ExecSql('sqlite_backup', db,
                               'VACUUM INTO ''' + EscapeSql(Args[1].Str) + '''', Err)));
end;

function f_vacuum(const Args: array of TValue; out Err: TPhosphorError): TValue;
var db: TSqliteDb;
begin
  Err := NoError();
  Result := ValInt(0);
  if GetDb(Args[0].Hnd, db) then Result := ValInt(Ord(ExecSql('sqlite_vacuum', db, 'VACUUM', Err)));
end;

function SqliteAvailable: Boolean;
begin
  Result := GReady;
end;

{ EVERY DOOR INTO THE LIBRARY, ENTERED WITH THE FPU MASKED.

  Each registered function is reached through one of these, and each is only
  Masked(@f_name): the body runs with every FPU exception masked and the VM's
  state is restored on every exit, an exception's included. See SqlFpuEnter for
  why. Wrapping the DOOR rather than each sqlite3_* call means a call site
  added later cannot be the one that forgot; RegisterSqliteFuncs names only
  w_ functions, and a f_ function registered directly would be that mistake.
  Functions that never reach the library (the escapers, the error readers) go
  through the same door, so the rule has no exceptions to keep track of. }
function Masked(AFn: TPhosphorFunc; const Args: array of TValue;
  out Err: TPhosphorError): TValue;
var fpu: TSqlFpu;
begin
  Err := NoError();
  fpu := SqlFpuEnter();
  try
    Result := AFn(Args, Err);
  finally
    SqlFpuLeave(fpu);
  end;
end;

function w_available(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_available, Args, Err); end;

function w_open_mem(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_open_mem, Args, Err); end;

function w_open(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_open, Args, Err); end;

function w_close(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_close, Args, Err); end;

function w_isopen(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_isopen, Args, Err); end;

function w_path(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_path, Args, Err); end;

function w_version(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_version, Args, Err); end;

function w_exec(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_exec, Args, Err); end;

function w_scalar_str(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_scalar_str, Args, Err); end;

function w_scalar_num(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_scalar_num, Args, Err); end;

function w_query_str(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_query_str, Args, Err); end;

function w_changes(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_changes, Args, Err); end;

function w_totalchanges(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_totalchanges, Args, Err); end;

function w_lastid(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_lastid, Args, Err); end;

function w_tableexists(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_tableexists, Args, Err); end;

function w_tables(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_tables, Args, Err); end;

function w_columns(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_columns, Args, Err); end;

function w_prepare(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_prepare, Args, Err); end;

function w_step(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_step, Args, Err); end;

function w_eof(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_eof, Args, Err); end;

function w_reset(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_reset, Args, Err); end;

function w_clearbind(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_clearbind, Args, Err); end;

function w_finalize(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_finalize, Args, Err); end;

function w_bindstr(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_bindstr, Args, Err); end;

function w_bindnum(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_bindnum, Args, Err); end;

function w_bindnull(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_bindnull, Args, Err); end;

function w_bindjson(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_bindjson, Args, Err); end;

function w_colcount(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_colcount, Args, Err); end;

function w_colname(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_colname, Args, Err); end;

function w_colindex(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_colindex, Args, Err); end;

function w_coltype(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_coltype, Args, Err); end;

function w_coltypename(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_coltypename, Args, Err); end;

function w_getstr(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_getstr, Args, Err); end;

function w_getnum(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_getnum, Args, Err); end;

function w_gets(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_gets, Args, Err); end;

function w_getn(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_getn, Args, Err); end;

function w_isnull(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_isnull, Args, Err); end;

function w_isn(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_isn, Args, Err); end;

function w_isblob(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_isblob, Args, Err); end;

function w_row(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_row, Args, Err); end;

function w_fetchone(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_fetchone, Args, Err); end;

function w_fetchall(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_fetchall, Args, Err); end;

function w_insertjson(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_insertjson, Args, Err); end;

function w_updatejson(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_updatejson, Args, Err); end;

function w_begin(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_begin, Args, Err); end;

function w_commit(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_commit, Args, Err); end;

function w_rollback(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_rollback, Args, Err); end;

function w_intrans(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_intrans, Args, Err); end;

function w_escape(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_escape, Args, Err); end;

function w_quote(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_quote, Args, Err); end;

function w_error(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_error, Args, Err); end;

function w_errormsg(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_errormsg, Args, Err); end;

function w_strerror(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_strerror, Args, Err); end;

function w_clearerror(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_clearerror, Args, Err); end;

function w_backup(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_backup, Args, Err); end;

function w_vacuum(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := Masked(@f_vacuum, Args, Err); end;

procedure RegisterSqliteFuncs(Reg: TPhosphorRegistry);
begin
  // connection
  Reg.Add('sqlite_available:',      @w_available);
  Reg.Add('sqlite_open@:',          @w_open_mem);
  Reg.Add('sqlite_open@:$',         @w_open);
  Reg.Add('sqlite_close:@',         @w_close);
  Reg.Add('sqlite_isopen:@',        @w_isopen);
  Reg.Add('sqlite_path$:@',         @w_path);
  Reg.Add('sqlite_version$:',       @w_version);
  // simple query
  Reg.Add('sqlite_exec:@$',         @w_exec);
  Reg.Add('sqlite_scalar$:@$',      @w_scalar_str);
  Reg.Add('sqlite_scalar:@$',       @w_scalar_num);
  Reg.Add('sqlite_query$:@$',       @w_query_str);
  // bookkeeping
  Reg.Add('sqlite_changes:@',       @w_changes);
  Reg.Add('sqlite_totalchanges:@',  @w_totalchanges);
  Reg.Add('sqlite_lastid:@',        @w_lastid);
  // introspection
  Reg.Add('sqlite_tableexists:@$',  @w_tableexists);
  Reg.Add('sqlite_tables@:@',       @w_tables);
  Reg.Add('sqlite_columns@:@$',     @w_columns);
  // prepared statements / cursors
  Reg.Add('sqlite_prepare@:@$',     @w_prepare);
  Reg.Add('sqlite_query@:@$',       @w_prepare);   // a cursor is a prepared SELECT
  Reg.Add('sqlite_step:@',          @w_step);
  Reg.Add('sqlite_eof:@',           @w_eof);
  Reg.Add('sqlite_reset:@',         @w_reset);
  Reg.Add('sqlite_clearbind:@',     @w_clearbind);
  Reg.Add('sqlite_finalize:@',      @w_finalize);
  // binding (parameters 1-based)
  Reg.Add('sqlite_bindstr:@n$',     @w_bindstr);
  Reg.Add('sqlite_bindnum:@nn',     @w_bindnum);
  Reg.Add('sqlite_bindnull:@n',     @w_bindnull);
  Reg.Add('sqlite_bindjson:@@',     @w_bindjson);
  // column metadata (columns 1-based)
  Reg.Add('sqlite_colcount:@',      @w_colcount);
  Reg.Add('sqlite_colname$:@n',     @w_colname);
  Reg.Add('sqlite_colindex:@$',     @w_colindex);
  Reg.Add('sqlite_coltype:@n',      @w_coltype);
  Reg.Add('sqlite_coltypename$:n',  @w_coltypename);
  // row getters
  Reg.Add('sqlite_getstr$:@n',      @w_getstr);
  Reg.Add('sqlite_getnum:@n',       @w_getnum);
  Reg.Add('sqlite_gets$:@$',        @w_gets);
  Reg.Add('sqlite_getn:@$',         @w_getn);
  Reg.Add('sqlite_isnull:@n',       @w_isnull);
  Reg.Add('sqlite_isn:@$',          @w_isn);
  Reg.Add('sqlite_isblob:@n',       @w_isblob);
  // rows as JSON
  Reg.Add('sqlite_row@:@',          @w_row);
  Reg.Add('sqlite_fetchone@:@',     @w_fetchone);
  Reg.Add('sqlite_fetchall@:@',     @w_fetchall);
  // JSON write path
  Reg.Add('sqlite_insertjson:@$@',  @w_insertjson);
  Reg.Add('sqlite_updatejson:@$@$', @w_updatejson);
  // transactions
  Reg.Add('sqlite_begin:@',         @w_begin);
  Reg.Add('sqlite_commit:@',        @w_commit);
  Reg.Add('sqlite_rollback:@',      @w_rollback);
  Reg.Add('sqlite_intrans:@',       @w_intrans);
  // text helpers
  Reg.Add('sqlite_escape$:$',       @w_escape);
  Reg.Add('sqlite_quote$:$',        @w_quote);
  // errors
  Reg.Add('sqlite_error:',          @w_error);
  Reg.Add('sqlite_errormsg$:',      @w_errormsg);
  Reg.Add('sqlite_strerror$:n',     @w_strerror);
  Reg.Add('sqlite_clearerror:',     @w_clearerror);
  // maintenance
  Reg.Add('sqlite_backup:@$',       @w_backup);
  Reg.Add('sqlite_vacuum:@',        @w_vacuum);
end;

{ A LIBRARY THAT LOADED IS NOT A LIBRARY THAT WORKS. FPC's loader resolves each
  entry point by name and leaves a nil where the DLL has none -- and this unit
  called them unconditionally. The first Windows CI run (2026-10-09) found a
  sqlite3.dll on the runner image's PATH with which sqlite_open@ was an ACCESS
  VIOLATION, in three test files. Every entry point this unit calls without
  asking first must be there, or the library counts as absent: GReady stays
  False and sqlite_available() answers 0, which is a question a script can ask,
  instead of a crash it cannot. sqlite3_set_authorizer and sqlite3_vfs_find are
  NOT in the list: both are asked about where they are used. }
var
  GInitFpu: TSqlFpu;   // the initialization's saved FPU state (see SqlFpuEnter)

function SqliteComplete: Boolean;
begin
  Result := Assigned(sqlite3_open) and Assigned(sqlite3_close) and
    Assigned(sqlite3_prepare_v2) and Assigned(sqlite3_step) and
    Assigned(sqlite3_finalize) and Assigned(sqlite3_reset) and
    Assigned(sqlite3_exec) and Assigned(sqlite3_free) and
    Assigned(sqlite3_errmsg) and Assigned(sqlite3_errcode) and
    Assigned(sqlite3_errstr) and Assigned(sqlite3_libversion) and
    Assigned(sqlite3_changes) and Assigned(sqlite3_total_changes) and
    Assigned(sqlite3_last_insert_rowid) and Assigned(sqlite3_get_autocommit) and
    Assigned(sqlite3_bind_double) and Assigned(sqlite3_bind_int64) and
    Assigned(sqlite3_bind_null) and Assigned(sqlite3_bind_text) and
    Assigned(sqlite3_bind_parameter_index) and Assigned(sqlite3_clear_bindings) and
    Assigned(sqlite3_column_count) and Assigned(sqlite3_column_type) and
    Assigned(sqlite3_column_name) and Assigned(sqlite3_column_text) and
    Assigned(sqlite3_column_bytes) and Assigned(sqlite3_column_double) and
    Assigned(sqlite3_column_int64) and Assigned(sqlite3_progress_handler)
    { Asked for as the mark of a library that can refuse extensions, and never
      called. Apple builds its SQLite with no extension loading in it at all, so
      there the name is missing for the best of reasons. }
    {$IFNDEF DARWIN} and Assigned(sqlite3_enable_load_extension){$ENDIF};
end;

initialization
  // Load the SQLite runtime library once. On a box without it TryInitializeSqlite
  // returns -1 without raising: GReady stays False,
  // sqlite_available() answers 0, and the package test skips. (This comment used
  // to name "this Windows dev machine" as such a box. It is not one -- the loader
  // finds a sqlite3.dll on the PATH here, and the RUNNER's path guess was what
  // could not see it.) We do NOT release
  // it at finalization -- the OS reclaims it at process exit, and releasing early
  // would unload the library before PhosphorHandles frees any lingering database
  // (whose destructor calls sqlite3_close).
  { Loading runs the library's own initialization code; it is a call into C like
    any other, so it runs masked too (see SqlFpuEnter). }
  GInitFpu := SqlFpuEnter();
  try
    GReady := TryInitializeSqlite('') > 0;
    {$IFDEF UNIX}
    { FPC asks for `libsqlite3.so`, the name only the -dev package installs. A
      stock system carries the RUNTIME soname alone, so on Linux -- the VM, WSL, any
      machine nobody put headers on -- there was no SQLite at all, and the package
      suite skipped its three SQLite files, the sandbox corpus among them, behind a
      yellow line (found 2026-10-09 by a CI rule that a skip is a failure). The
      OpenSSL-3 soname, one directory over, is the same defect. A failed attempt
      leaves the loader's count at zero, so a second name can be tried. }
    if not GReady then GReady := TryInitializeSqlite('libsqlite3.so.0') > 0;
    {$ENDIF}
    if GReady and not SqliteComplete() then
    begin
      ReleaseSqlite;
      GReady := False;
    end;
  finally
    SqlFpuLeave(GInitFpu);
  end;

end.
