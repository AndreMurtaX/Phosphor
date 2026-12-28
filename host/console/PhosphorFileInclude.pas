{******************************************************************************
  Phosphor BASIC -- `include` over files, for a host that runs programs from disk

  MIT License. Copyright (c) 2026 Andre Murta.

  The engine asks for an included file's text through TPhosphorEngine.OnInclude and
  opens nothing itself. This is the answer the console hosts give; an embedder may
  copy it.

  A NAME IS RELATIVE TO THE FILE THAT WROTE IT, not to the current directory: a
  library includes its own parts wherever the program that uses it is started.

  THE SANDBOX DECIDES WHAT MAY BE INCLUDED, as it does for every other read. A
  compile error quotes the text it could not read, so an unguarded include would
  show a confined script the inside of any file.

  A FILE IS READ ONCE and the text kept for the life of the object. The REPL
  compiles its whole session again at every line, and the debugger compiles the
  program again to evaluate an expression; both need the text they had before.
******************************************************************************}
unit PhosphorFileInclude;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, PhosphorSandbox;

type
  TFileIncludes = class
  private
    FBase: String;
    FKeys: TStringList;       // the files read; the text is at the same index of FTexts
    FTexts: TStringList;
  public
    { AMain is the program's own path, or '' for the current directory. }
    constructor Create(const AMain: String);
    destructor Destroy; override;
    { A TPhosphorIncludeFunc. }
    function Load(const AFrom, AName: String;
                  out AKey, AShown, AText, AError: String): Boolean;
  end;

{ A whole file as a String, without a UTF-8 byte-order mark. Raises as
  TFileStream does. }
function ReadSourceFile(const APath: String): String;

implementation

function ReadSourceFile(const APath: String): String;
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
  if (Length(Result) >= 3) and (Result[1] = #$EF) and
     (Result[2] = #$BB) and (Result[3] = #$BF) then
    Delete(Result, 1, 3);
end;

function IsAbsolute(const APath: String): Boolean;
begin
  Result := (APath <> '') and
    ((APath[1] in ['/', '\']) or ((Length(APath) > 1) and (APath[2] = ':')));
end;

constructor TFileIncludes.Create(const AMain: String);
begin
  inherited Create();
  FBase := ExtractFilePath(AMain);
  FKeys := TStringList.Create();
  FKeys.CaseSensitive := True;
  FTexts := TStringList.Create();
end;

destructor TFileIncludes.Destroy;
begin
  FKeys.Free;
  FTexts.Free;
  inherited Destroy();
end;

function TFileIncludes.Load(const AFrom, AName: String;
  out AKey, AShown, AText, AError: String): Boolean;
var
  path: String;
  i: Integer;
begin
  Result := False;
  AKey := ''; AShown := ''; AText := ''; AError := '';
  if (AName = '') or (Pos(#0, AName) > 0) then
  begin
    AError := 'not a file name';
    Exit;
  end;
  if IsAbsolute(AName) then AShown := AName
  else AShown := ExtractFilePath(AFrom) + AName;
  if IsAbsolute(AShown) then path := AShown else path := FBase + AShown;

  if not SandboxAllows(path, puRead) then
  begin
    AError := 'outside the sandbox';
    Exit;
  end;
  // One spelling per file: through links and "..", and on Windows in one case.
  AKey := RealPathOf(path);
  {$IFDEF WINDOWS}
  AKey := UTF8Encode(UnicodeLowerCase(UTF8Decode(AKey)));
  {$ENDIF}
  i := FKeys.IndexOf(AKey);
  if i < 0 then
  begin
    if not FileExists(path) then
    begin
      AError := 'file not found';
      Exit;
    end;
    try
      AText := ReadSourceFile(path);
    except
      on E: Exception do
      begin
        AError := E.Message;
        Exit;
      end;
    end;
    FKeys.Add(AKey);
    FTexts.Add(AText);
  end
  else
    AText := FTexts[i];
  Result := True;
end;

end.
