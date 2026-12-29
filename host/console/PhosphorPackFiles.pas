{******************************************************************************
  Phosphor BASIC -- the files that go with a packed program

  MIT License. Copyright (c) 2026 Andre Murta.

  `pack` makes one file, and a game needs more: its pictures, and the SDL libraries.
  This copies them. It only ever writes the files it is copying: nothing that stands in
  the target and not in the source is touched, and nothing is removed.
******************************************************************************}
unit PhosphorPackFiles;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

{ AFile to ATo, unless the bytes are there already. }
function CopyOneFile(const AFrom, ATo: String; out AWhy: String): Boolean;
{ The folder AFrom, all of it, as the folder ATo. A link is recreated with ALinks, which
  a macOS framework is built from, and refused without: the pictures of a game may not
  point at a file that the other machine has not got. }
function CopyFolder(const AFrom, ATo: String; ALinks: Boolean; out AWhy: String): Boolean;
{ Whether AInner is ATree or in it. }
function FolderHolds(const ATree, AInner: String): Boolean;

implementation

uses
  {$IFDEF UNIX} BaseUnix, {$ENDIF} SysUtils, Classes;

const
  DEEPEST = 32;

function Whole(const APath: String): String;
begin
  Result := ExcludeTrailingPathDelimiter(ExpandFileName(APath));
end;

function FolderHolds(const ATree, AInner: String): Boolean;
var
  tree, inner: String;
begin
  tree := Whole(ATree) + PathDelim;
  inner := Whole(AInner) + PathDelim;
  {$IFNDEF LINUX}
  tree := LowerCase(tree);
  inner := LowerCase(inner);
  {$ENDIF}
  Result := Copy(inner, 1, Length(tree)) = tree;
end;

function SameBytes(const AFrom, ATo: String): Boolean;
var
  a, b: TFileStream;
  x, y: array[0..65535] of Byte;
  n: LongInt;
begin
  Result := False;
  if not FileExists(ATo) then Exit;
  a := nil;
  b := nil;
  try
    try
      a := TFileStream.Create(AFrom, fmOpenRead or fmShareDenyNone);
      b := TFileStream.Create(ATo, fmOpenRead or fmShareDenyNone);
      if a.Size <> b.Size then Exit;
      repeat
        n := a.Read(x, SizeOf(x));
        if n <= 0 then Exit(True);
        if (b.Read(y, n) <> n) or (CompareByte(x, y, n) <> 0) then Exit;
      until False;
    except
      on EStreamError do ;
    end;
  finally
    a.Free;
    b.Free;
  end;
end;

function CopyOneFile(const AFrom, ATo: String; out AWhy: String): Boolean;
var
  a, b: TFileStream;
  {$IFDEF UNIX} info: Stat; {$ENDIF}
begin
  AWhy := '';
  if SameBytes(AFrom, ATo) then Exit(True);
  Result := False;
  a := nil;
  b := nil;
  try
    try
      a := TFileStream.Create(AFrom, fmOpenRead or fmShareDenyNone);
      { macOS remembers the signature of a file, and kills what loads one that was
        written over: the new bytes need a new file. }
      {$IFDEF UNIX} if FileExists(ATo) then DeleteFile(ATo); {$ENDIF}
      b := TFileStream.Create(ATo, fmCreate);
      if a.Size > 0 then b.CopyFrom(a, 0);
      Result := True;
    except
      on E: Exception do AWhy := E.Message;
    end;
  finally
    a.Free;
    b.Free;
  end;
  {$IFDEF UNIX}
  if Result and (FpStat(AFrom, info) = 0) then FpChmod(ATo, info.st_mode and &777);
  {$ENDIF}
end;

function CopyLevel(const AFrom, ATo: String; ALinks: Boolean; ADepth: Integer;
                   out AWhy: String): Boolean;
var
  found: TSearchRec;
  source, target: String;
begin
  AWhy := '';
  if ADepth > DEEPEST then
  begin
    AWhy := AFrom + ' is more than ' + IntToStr(DEEPEST) + ' folders deep';
    Exit(False);
  end;
  if not ForceDirectories(ATo) then
  begin
    AWhy := 'cannot make the folder ' + ATo;
    Exit(False);
  end;
  Result := True;
  if FindFirst(IncludeTrailingPathDelimiter(AFrom) + AllFilesMask, faAnyFile {$IFDEF UNIX} or faSymLink {$ENDIF}, found) <> 0 then
  begin
    FindClose(found);
    Exit;
  end;
  try
    repeat
      if (found.Name = '.') or (found.Name = '..') then Continue;
      source := IncludeTrailingPathDelimiter(AFrom) + found.Name;
      target := IncludeTrailingPathDelimiter(ATo) + found.Name;
      { The attribute of a link on Windows, a junction included. }
      if (found.Attr and {$IFDEF WINDOWS} $400 {$ELSE} faSymLink {$ENDIF}) <> 0 then
      begin
        if not ALinks then
        begin
          AWhy := source + ' is a link, and what it names would not go with it';
          Exit(False);
        end;
        {$IFDEF UNIX}
        if fpReadLink(target) <> fpReadLink(source) then
        begin
          FpUnlink(target);
          if FpSymlink(PChar(fpReadLink(source)), PChar(target)) <> 0 then
          begin
            AWhy := 'cannot make the link ' + target;
            Exit(False);
          end;
        end;
        {$ENDIF}
      end
      else if (found.Attr and faDirectory) <> 0 then
      begin
        if not CopyLevel(source, target, ALinks, ADepth + 1, AWhy) then Exit(False);
      end
      else if not CopyOneFile(source, target, AWhy) then
        Exit(False);
    until FindNext(found) <> 0;
  finally
    FindClose(found);
  end;
end;

function CopyFolder(const AFrom, ATo: String; ALinks: Boolean; out AWhy: String): Boolean;
begin
  AWhy := '';
  if FolderHolds(AFrom, ATo) then
  begin
    { The very folder is there already, which is a game packed beside its source. }
    if FolderHolds(ATo, AFrom) then Exit(True);
    AWhy := ATo + ' is inside ' + AFrom;
    Exit(False);
  end;
  Result := CopyLevel(AFrom, ATo, ALinks, 1, AWhy);
end;

end.
