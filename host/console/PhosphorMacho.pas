{ A program inside a macOS executable, without breaking its signature.

  `phosphor pack` makes an application by copying this executable and putting a
  program behind it. macOS on Apple silicon runs nothing whose signature does not
  match, and that copy's does not: one page of it was changed (the pack mark), and
  the kernel ends such a process with SIGKILL before its first instruction.

  So the program goes INSIDE: into __LINKEDIT, the last segment, where the old
  signature was, and `codesign` -- part of every macOS -- signs the result ad hoc.
  The file is then an ordinary signed executable:

      [the copy, up to its signature] [zeros] [the program] [its trailer] [signature]

  and whoever ships it can sign it again with a certificate of their own
  (`codesign -f -s "Developer ID ..."`), which data hung after the end of the
  image would forbid.

  Little-endian, 64-bit Mach-O: what FPC writes for both Mac processors. Compiled
  on macOS only. }
unit PhosphorMacho;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes;

{ Take the signature off AStub, pad it, and write in its headers the size it will
  have with ATail bytes behind it. The caller then appends exactly ATail bytes. }
function MachoMakeRoom(AStub: TMemoryStream; ATail: Int64; out AWhy: String): Boolean;
{ The bytes the signature takes at the end of the file; 0 when it has none. }
function MachoSignatureSize(AFile: TStream): Int64;
{ Sign APath ad hoc, as AName. AAgain replaces the signature it has. }
function MachoSign(const APath, AName: String; AAgain: Boolean; out AWhy: String): Boolean;

{ macOS RUNS NO FILE CALLED x.app: that name is a folder's, a bundle's, and a copy
  of /bin/echo under it is killed as ours was. So `pack game.pbc Game.app` makes
  the folder -- what Finder shows as one icon and opens with a double click.
  MacIsBundleName asks the name; MacMakeBundle makes the folder and its
  Info.plist and answers where the executable goes. }
function MacIsBundleName(const APath: String): Boolean;
function MacMakeBundle(const APath: String; out AExe, AWhy: String): Boolean;

implementation

const
  MH_MAGIC_64       = $FEEDFACF;
  LC_SYMTAB         = $2;
  LC_SEGMENT_64     = $19;
  LC_CODE_SIGNATURE = $1D;
  HEADER_SIZE       = 32;
  { The signature starts on a 16-byte boundary, so the trailer ends on one. }
  SIGN_ALIGN        = 16;
  PAGE              = 16384;

type
  TMachHeader = packed record
    Magic, Cpu, Sub, Kind, NCmds, CmdSize, Flags, Reserved: LongWord;
  end;
  TCommand = packed record
    Cmd, Size: LongWord;
  end;
  PSegment = ^TSegment;
  TSegment = packed record
    Head: TCommand;
    Name: array[0..15] of Char;
    VmAddr, VmSize, FileOff, FileSize: QWord;
  end;
  PSymtab = ^TSymtab;
  TSymtab = packed record
    Head: TCommand;
    SymOff, NSyms, StrOff, StrSize: LongWord;
  end;
  PLinkData = ^TLinkData;
  TLinkData = packed record
    Head: TCommand;
    DataOff, DataSize: LongWord;
  end;

function MachoMakeRoom(AStub: TMemoryStream; ATail: Int64; out AWhy: String): Boolean;
var
  base: PByte;
  head: ^TMachHeader;
  cmd: ^TCommand;
  link: PSegment;
  syms: PSymtab;
  sign: PLinkData;
  at, room, finish: Int64;
  i: Integer;
  lastIsSign: Boolean;
begin
  Result := False;
  AWhy := 'this executable is not laid out as a macOS one';
  base := AStub.Memory;
  head := Pointer(base);
  if (AStub.Size < HEADER_SIZE) or (head^.Magic <> MH_MAGIC_64) or
     (HEADER_SIZE + Int64(head^.CmdSize) > AStub.Size) then Exit;
  link := nil; syms := nil; sign := nil;
  lastIsSign := False;
  at := HEADER_SIZE;
  for i := 1 to head^.NCmds do
  begin
    if at + SizeOf(TCommand) > HEADER_SIZE + Int64(head^.CmdSize) then Exit;
    cmd := Pointer(base + at);
    if cmd^.Size < SizeOf(TCommand) then Exit;
    lastIsSign := cmd^.Cmd = LC_CODE_SIGNATURE;
    if lastIsSign then sign := Pointer(cmd)
    else if cmd^.Cmd = LC_SYMTAB then syms := Pointer(cmd)
    else if (cmd^.Cmd = LC_SEGMENT_64) and (PSegment(cmd)^.Name = '__LINKEDIT') then
      link := PSegment(cmd);
    at := at + cmd^.Size;
  end;
  if (link = nil) or (syms = nil) then Exit;
  finish := AStub.Size;
  if sign <> nil then
  begin
    if (not lastIsSign) or (sign^.DataOff > finish) or
       (Int64(sign^.DataOff) + sign^.DataSize <> finish) then Exit;
    finish := sign^.DataOff;
    head^.NCmds := head^.NCmds - 1;
    head^.CmdSize := head^.CmdSize - sign^.Head.Size;
    FillChar(sign^, sign^.Head.Size, 0);
  end;
  room := finish + ATail;
  room := (room + SIGN_ALIGN - 1) div SIGN_ALIGN * SIGN_ALIGN;
  if room > High(LongWord) then
  begin
    AWhy := 'the application would be larger than 4 GB';
    Exit;
  end;
  { The string table is the last thing in the segment, and codesign refuses a file
    with bytes there that nothing accounts for: it is said to reach the end. }
  link^.FileSize := QWord(room) - link^.FileOff;
  link^.VmSize := (link^.FileSize + PAGE - 1) div PAGE * PAGE;
  syms^.StrSize := LongWord(room) - syms^.StrOff;
  // Last: setting the size may move the memory everything above points into.
  AStub.Size := finish;
  AStub.Size := room - ATail;
  if AStub.Size > finish then FillChar(PByte(AStub.Memory)[finish], AStub.Size - finish, 0);
  AWhy := '';
  Result := True;
end;

function MachoSignatureSize(AFile: TStream): Int64;
var
  head: TMachHeader;
  cmd: TLinkData;
  at: Int64;
  i: Integer;
begin
  Result := 0;
  AFile.Position := 0;
  if (AFile.Read(head, SizeOf(head)) <> SizeOf(head)) or (head.Magic <> MH_MAGIC_64) then Exit;
  at := HEADER_SIZE;
  for i := 1 to head.NCmds do
  begin
    AFile.Position := at;
    if AFile.Read(cmd, SizeOf(cmd)) <> SizeOf(cmd) then Exit;
    if cmd.Head.Cmd = LC_CODE_SIGNATURE then Exit(cmd.DataSize);
    if cmd.Head.Size < SizeOf(TCommand) then Exit;
    at := at + cmd.Head.Size;
  end;
end;

function MachoSign(const APath, AName: String; AAgain: Boolean; out AWhy: String): Boolean;
const
  { codesign reports its successes too ("replacing existing signature"). Its words
    are passed on only when it fails; the names travel as arguments, unread by
    the shell. }
  QUIETLY = 'said=$(/usr/bin/codesign "$@" 2>&1) || { echo "$said" >&2; exit 1; }';
var
  code: Integer;
begin
  AWhy := '';
  try
    if AAgain then
      code := ExecuteProcess('/bin/sh', ['-c', QUIETLY, 'sh', '--force', '-s', '-', '-i', AName, APath])
    else
      code := ExecuteProcess('/bin/sh', ['-c', QUIETLY, 'sh', '-s', '-', '-i', AName, APath]);
    if code <> 0 then AWhy := 'codesign answered ' + IntToStr(code);
  except
    on E: Exception do AWhy := 'codesign: ' + E.Message;
  end;
  Result := AWhy = '';
end;

function BundleName(const APath: String): String;
begin
  Result := ExtractFileName(ExcludeTrailingPathDelimiter(APath));
  SetLength(Result, Length(Result) - 4);
end;

function MacIsBundleName(const APath: String): Boolean;
var
  n: String;
begin
  n := ExtractFileName(ExcludeTrailingPathDelimiter(APath));
  Result := (Length(n) > 4) and SameText(Copy(n, Length(n) - 3, 4), '.app');
end;

function XmlText(const S: String): String;
begin
  Result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
end;

{ What a bundle identifier may hold: letters, digits, '-' and '.'. }
function IdentifierOf(const AName: String): String;
var
  i: Integer;
begin
  Result := 'phosphor.app.';
  for i := 1 to Length(AName) do
    if AName[i] in ['a'..'z', 'A'..'Z', '0'..'9'] then Result := Result + Copy(AName, i, 1)
    else Result := Result + '-';
end;

function MacMakeBundle(const APath: String; out AExe, AWhy: String): Boolean;
var
  root, name: String;
  info: TStringList;
begin
  Result := False;
  AWhy := '';
  root := ExcludeTrailingPathDelimiter(APath);
  name := BundleName(APath);
  AExe := root + '/Contents/MacOS/' + name;
  if FileExists(root) and not DirectoryExists(root) then
  begin
    AWhy := 'a file has that name, and an application is a folder on macOS';
    Exit;
  end;
  if not ForceDirectories(root + '/Contents/MacOS') then
  begin
    AWhy := 'the folder could not be made';
    Exit;
  end;
  info := TStringList.Create();
  try
    info.LineBreak := #10;
    info.Add('<?xml version="1.0" encoding="UTF-8"?>');
    info.Add('<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">');
    info.Add('<plist version="1.0">');
    info.Add('<dict>');
    info.Add('  <key>CFBundleExecutable</key><string>' + XmlText(name) + '</string>');
    info.Add('  <key>CFBundleName</key><string>' + XmlText(name) + '</string>');
    info.Add('  <key>CFBundleIdentifier</key><string>' + IdentifierOf(name) + '</string>');
    info.Add('  <key>CFBundlePackageType</key><string>APPL</string>');
    info.Add('  <key>CFBundleShortVersionString</key><string>1.0</string>');
    info.Add('  <key>CFBundleVersion</key><string>1</string>');
    info.Add('  <key>NSHighResolutionCapable</key><true/>');
    info.Add('</dict>');
    info.Add('</plist>');
    try
      // Its author may have written a better one: an icon, a version of their own.
      if not FileExists(root + '/Contents/Info.plist') then
        info.SaveToFile(root + '/Contents/Info.plist');
    except
      on E: Exception do
      begin
        AWhy := E.Message;
        Exit;
      end;
    end;
  finally
    info.Free;
  end;
  Result := True;
end;

end.
