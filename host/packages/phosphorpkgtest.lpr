{******************************************************************************
  phosphorpkgtest -- the headless runner for the opt-in host packages

  MIT License. Copyright (c) 2026 Andre Murta.

  Like phosphortest, but it also registers the OPT-IN packages under host/packages/
  (base64, zip, ...) -- the ones a real host would choose to include -- and runs a
  .bas file that exercises them, reporting the assertion tally byte-exact. The
  engine itself is unchanged and unaware; these packages plug in through the same
  registry, from outside the engine.
******************************************************************************}
program phosphorpkgtest;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

uses
  SysUtils, Classes,
  PhosphorEngine, PhosphorTestLib,
  PhosphorBase64Lib, PhosphorZipLib, PhosphorGzipLib, PhosphorSqliteLib, PhosphorCrtLib,
  PhosphorWebLib;

function ReadSource(const APath: String): String;
var fs: TFileStream; len: Int64;
begin
  Result := '';
  fs := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    len := fs.Size;
    SetLength(Result, len);
    if len > 0 then fs.ReadBuffer(Result[1], len);
  finally
    fs.Free;
  end;
  if (Length(Result) >= 3) and (Result[1] = #$EF) and
     (Result[2] = #$BB) and (Result[3] = #$BF) then
    Delete(Result, 1, 3);
end;

procedure WriteSummary;
var s: String;
begin
  s := 'passed: ' + IntToStr(AssertsPassed) + #10 +
       'failed: ' + IntToStr(AssertsFailed) + #10;
  FileWrite(StdOutputHandle, s[1], Length(s));
end;

var
  eng: TPhosphorEngine;
  path: String;
  rc, i: Integer;
begin
  { --sqlite-check : report (via exit code) whether THIS binary can load the
    SQLite runtime, so the suite can library-gate the sqlite corpus on what the
    runner can actually do (exit 0 = available). The same shape phosphorhttptest
    has used for OpenSSL all along.

    It replaces a guess. Both runners used to look for a library FILE in a list
    of directories they had thought of -- two on Windows, seven plus ldconfig on
    Linux -- and the Windows list missed the PATH, where this machine's copy
    lives. Three corpora and 169 assertions were skipped behind a yellow SKIP
    line while PACKAGES OK was printed, for as long as the guess existed. A gate
    that asks the wrong question answers confidently. }
  if ParamStr(1) = '--sqlite-check' then
    Halt(Ord(not SqliteAvailable));

  if ParamCount < 1 then
  begin
    Writeln(StdErr, 'usage: phosphorpkgtest <file.bas> | --sqlite-check');
    Halt(2);
  end;
  path := ParamStr(1);
  if not FileExists(path) then
  begin
    Writeln(StdErr, 'phosphorpkgtest: file not found: ', path);
    Halt(2);
  end;

  eng := TPhosphorEngine.Create();
  // A TEST RUNNER IS ALWAYS SANDBOXED, with no flag to turn it off. The suite
  // exists to run code that is being changed, which is exactly the code most
  // likely to name a path it did not mean to; on 2026-09-05 an unbounded run of a
  // defective dir_delete erased thirteen projects outside this checkout. The
  // working directory is the root -- every test writes under bin/ , which is
  // inside it -- so nothing a test names can resolve outside the checkout.
  eng.SandboxRoot := GetCurrentDir;
  // AND ALWAYS BUDGETED (ledger n17). With no ceiling the library budget is
  // inert -- BudgetAllows and BudgetCharge answer "go ahead" without measuring --
  // so every meter in every package ran unexercised and a broken one could not
  // fail a test here. This is the ceiling docs/embedding.md prescribes, so the
  // corpus also proves each package works within what an embedder is told to
  // set. Steps and not TimeoutMs: a step ceiling is deterministic, and the Linux
  // VM's timers have been measured oversleeping sevenfold.
  // tests/packages/12_budget_live.bas asserts it is armed.
  eng.MaxSteps := 1000000;

  try
    RegisterTestFuncs(eng.Registry);
    RegisterBase64Funcs(eng.Registry);
    RegisterZipFuncs(eng.Registry);
    RegisterGzipFuncs(eng.Registry);
    RegisterWebFuncs(eng.Registry);
    RegisterSqliteFuncs(eng.Registry);
    RegisterCrtFuncs(eng.Registry);
    ResetTestState();
    rc := eng.Run(ReadSource(path));
    if rc <> 0 then
    begin
      Writeln(StdErr, Format('phosphorpkgtest: %s:%d: %s', [path, eng.ErrorLine, eng.ErrorMessage]));
      WriteSummary();
      Halt(2);
    end;
    for i := 0 to Failures.Count - 1 do
      Writeln(StdErr, '  FAIL ', Failures[i]);
    WriteSummary();
    if AssertsFailed = 0 then Halt(0) else Halt(1);
  finally
    eng.Free;
  end;
end.
