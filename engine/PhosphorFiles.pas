{ Opening a file to read it, for every library that does.

  WHY NOT TFileStream EVERYWHERE. On Unix it takes a shared flock() even when told
  fmShareDenyNone. On Linux nothing notices: flock and the fcntl locks other
  programs use are two worlds. On macOS they are ONE, so while SQLite held a write
  lock a program could not read the database's bytes ("Resource temporarily
  unavailable"), and while it read them SQLite could not write. A reader that
  asked to deny nothing must not lock, so there it opens the file itself.

  The caller has asked the sandbox about APath already, as before any primitive:
  scripts/check-sandbox.py knows this name as one. }
unit PhosphorFiles;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes;

{ Raises EFOpenError, as TFileStream.Create does. The caller frees it. }
function OpenToRead(const APath: String): TStream;

implementation

{$IFDEF DARWIN}
uses
  RTLConsts;

{ libc's; the engine boundary keeps the Unix units out. Its third argument is
  read only when a file is created. }
function LibcOpen(APath: PChar; AFlags: LongInt): LongInt; cdecl; external 'c' name 'open';

type
  TReadFile = class(THandleStream)
  public
    destructor Destroy; override;
  end;

destructor TReadFile.Destroy;
begin
  FileClose(Handle);
  inherited Destroy();
end;

function OpenToRead(const APath: String): TStream;
const
  O_RDONLY  = 0;
  O_CLOEXEC = $1000000;
var
  fd: LongInt;
begin
  fd := LibcOpen(PChar(APath), O_RDONLY or O_CLOEXEC);
  if fd < 0 then
    raise EFOpenError.CreateFmt(SFOpenErrorEx, [APath, SysErrorMessage(GetLastOSError())]);
  Result := TReadFile.Create(fd);
end;
{$ELSE}
function OpenToRead(const APath: String): TStream;
begin
  Result := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
end;
{$ENDIF}

end.
