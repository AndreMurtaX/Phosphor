{******************************************************************************
  phosphorgametest -- the runner for tests/games

  MIT License. Copyright (c) 2026 Andre Murta.

  A host of its own, and not phosphorpkgtest, for two reasons. A game waits for its next
  frame, and a wait is priced against the step ceiling that host sets: six frames would
  spend it. This one has a clock instead. And these tests need keys nobody pressed.

  IT SHOWS NOTHING. The runner sets SDL_VIDEO_DRIVER=dummy and
  SDL_RENDER_DRIVER=software: the same pixels on every machine, and no window on
  anybody's desktop.
******************************************************************************}
program phosphorgametest;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

uses
  SysUtils, Classes,
  PhosphorEngine, PhosphorTestLib, PhosphorSdl, PhosphorGameLib, PhosphorGameAudio,
  PhosphorGameTestLib;

function ReadSource(const APath: String): String;
var
  fs: TFileStream;
begin
  Result := '';
  fs := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, fs.Size);
    if Length(Result) > 0 then fs.ReadBuffer(Result[1], Length(Result));
  finally
    fs.Free;
  end;
end;

procedure WriteSummary;
var
  s: String;
begin
  s := 'passed: ' + IntToStr(AssertsPassed) + #10 +
       'failed: ' + IntToStr(AssertsFailed) + #10;
  FileWrite(StdOutputHandle, s[1], Length(s));
end;

var
  eng: TPhosphorEngine;
  why: String;
  i, rc: Integer;
begin
  { --sdl-check: can THIS binary load the libraries? 0 = all. }
  if ParamStr(1) = '--sdl-check' then
  begin
    if SdlLoad(why) and TtfLoad(why) and MixLoad(why) then Halt(0);
    Writeln(StdErr, why);
    Halt(1);
  end;
  if (ParamCount < 1) or not FileExists(ParamStr(1)) then
  begin
    Writeln(StdErr, 'usage: phosphorgametest <file.bas> | --sdl-check');
    Halt(2);
  end;
  eng := TPhosphorEngine.Create();
  eng.SandboxRoot := GetCurrentDir;
  eng.TimeoutMs := 20000;
  try
    RegisterTestFuncs(eng.Registry);
    RegisterGameFuncs(eng.Registry);
    RegisterGameAudioFuncs(eng.Registry);
    RegisterGameTestFuncs(eng.Registry);
    ResetTestState();
    rc := eng.Run(ReadSource(ParamStr(1)));
    if rc <> 0 then
    begin
      Writeln(StdErr, Format('phosphorgametest: %s:%d: %s', [ParamStr(1), eng.ErrorLine, eng.ErrorMessage]));
      WriteSummary();
      Halt(2);
    end;
    for i := 0 to Failures.Count - 1 do Writeln(StdErr, '  FAIL ', Failures[i]);
    WriteSummary();
    if AssertsFailed = 0 then Halt(0) else Halt(1);
  finally
    eng.Free;
  end;
end.
