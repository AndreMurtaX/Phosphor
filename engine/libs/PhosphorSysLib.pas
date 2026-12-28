{******************************************************************************
  Phosphor BASIC -- system library (a function package)

  MIT License. Copyright (c) 2026 Andre Murta.

  Process arguments, path separators, the platform's known directories,
  generated names, directory make/remove, file existence/removal, environment
  variables and a small colour table. Many of these answer differently per
  platform and a few are empty on desktop by design, so the tests assert that a
  call returns (rather than raising) and that a value is non-empty, not any
  particular string. mkdir/rmdir/chdir answer 1; forcedirectories reports.
  Colours are a self-contained name<->number table (the engine has no GUI).
******************************************************************************}
unit PhosphorSysLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils,
  {$IFDEF WINDOWS} windirs, {$ENDIF}   // the RTL's wide special-folder reader
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorSandbox, PhosphorVM,
  PhosphorIoLib;   // IoGate: a refusal here is recorded in ioerror() too

procedure RegisterSysFuncs(Reg: TPhosphorRegistry);

{ TEXT FROM THE HOST, AS THE ENGINE'S UTF-8 (2026-10-09, round 3). Every string
  in the engine is UTF-8 bytes. On Windows the RTL's narrow readers of the
  environment and of the known folders hand back the ANSI code page instead:
  GetEnvironmentVariable(String) reads GetEnvironmentStringsA -- characters
  outside the code page become '?' -- and tags the bytes CP_OEMCP, so
  environ$("PHX_A") of 'ação日本€' answered 'aþÒo??Ç', and a non-ASCII name was
  never found at all (it was converted to OEM before the compare). GetTempDir
  reads TEMP that way, and GetUserDir and GetAppConfigDir convert the wide
  folder path to the ANSI code page. These read the wide forms and encode
  them as UTF-8; on every other platform the environment and the paths are
  already bytes and the RTL's readers are used as they are. }
function HostEnv(const AName: String): String;
function HostTempDir: String;
function HostUserDir: String;

{ THE UNIX TEMP DIRECTORY'S TWO DECISIONS, compiled on every system so that
  tests/probe_crt.lpr runs them on both (round 10, 2026-10-11).
  UnixCwdFromGetcwd: the working directory a getcwd call answered, or '' when
  it answered none. AReturned is what the call returned, ABuf the whole
  buffer it was handed. FPC 3.2.2's Linux fpgetcwd answers
  the SYSCALL's result as a pointer -- -1, never nil, when it fails -- and the
  RTL's GetDir, which ExpandFileName asks, copied the untouched buffer
  regardless: with the working directory deleted, a relative TMPDIR=rel made
  temppath$ '/rel/' and tempfilename$ six bytes of a stack address followed by
  '/rel/TMP00000.tmp'. A directory is answered only when the call succeeded and
  the buffer holds a full path, '/' first and NUL-terminated inside it (Linux
  answers '(unreachable)...' for one outside the process's root).
  UnixFullTempDir: AValue as a full directory with a trailing '/': as written
  when it begins with '/', otherwise ACwd + '/' + AValue -- '' for an empty
  value, or a relative one with no working directory to make it full against,
  which the caller then skips as it skips an unset one. A leading '~' is a
  directory NAMED '~': the environment is not shell-expanded, and
  ExpandFileName's tilde expansion (FPC_FEXPAND_TILDE) made TMPDIR='~/y' the
  user's $HOME/y/ while '~x' and '~user/z' were already relative names. }
function UnixCwdFromGetcwd(AReturned: PtrInt; const ABuf: array of Char): String;
function UnixFullTempDir(const AValue, ACwd: String): String;
function HostAppConfigDir: String;

{ WELL-FORMED UTF-8, AND WHAT IS NOT (2026-10-09, round 4). On Windows the
  environment is UTF-16 and HostEnv converts it, so a name that is not
  well-formed UTF-8 is never asked about and a value is always UTF-8 (an
  unpaired surrogate becomes U+FFFD). On Linux the environment is bytes, and
  until round 4 HostEnv handed both straight through: a name of ill-formed
  bytes was looked up, and a value of ill-formed bytes came back as they were.
  The same rule now holds on both: the name must be well-formed, and in the
  value every maximal ill-formed subsequence is ONE U+FFFD -- the Unicode
  Standard's "substitution of maximal subparts" (chapter 3, U+FFFD
  substitution), which is also what Python's errors='replace' does. Exported so
  a probe can sweep them on a machine whose environment never needs them. }
function IsWellFormedUtf8(const S: String): Boolean;
function Utf8Scrub(const S: String): String;
{ UTF-16 to UTF-8 with an unpaired surrogate as U+FFFD -- where FPC's UTF8Encode
  drops it without a trace (rtl/inc/ustrings.inc, UnicodeToUtf8). Exported for the
  console host, which reads its command line and console input as UTF-16. }
function WideToUtf8(const W: UnicodeString): String;
{ Does W hold a surrogate that is not one half of a pair? Such a word converts
  to U+FFFD, so it can be shown -- but it cannot name a file. }
function HasUnpairedSurrogate(const W: UnicodeString): Boolean;

implementation

uses
  PhosphorBudget;   // round 7: environ$ and the colour names are priced by length

{ The length of the well-formed UTF-8 sequence that starts at S[I] (1 to 4),
  or, when none does, MINUS the length of its maximal subpart: the longest
  prefix of some well-formed sequence (at least 1). Table 3-7 of the Unicode
  Standard: the second byte's range depends on the first (E0 A0..BF, ED 80..9F,
  F0 90..BF, F4 80..8F), every other continuation is 80..BF. }
function Utf8SeqAt(const S: String; I: Integer): Integer;
var b, need, k, lo2, hi2: Integer;
begin
  b := Ord(S[I]);
  if b < $80 then Exit(1);
  lo2 := $80; hi2 := $BF;
  if (b >= $C2) and (b <= $DF) then need := 1
  else if (b >= $E0) and (b <= $EF) then
  begin
    need := 2;
    if b = $E0 then lo2 := $A0 else if b = $ED then hi2 := $9F;
  end
  else if (b >= $F0) and (b <= $F4) then
  begin
    need := 3;
    if b = $F0 then lo2 := $90 else if b = $F4 then hi2 := $8F;
  end
  else Exit(-1);                     // 80..C1, F5..FF: no sequence starts here
  for k := 1 to need do
  begin
    if I + k > Length(S) then Exit(-k);
    b := Ord(S[I + k]);
    if k = 1 then
    begin
      if (b < lo2) or (b > hi2) then Exit(-1);
    end
    else if (b < $80) or (b > $BF) then Exit(-k);
  end;
  Result := need + 1;
end;

function IsWellFormedUtf8(const S: String): Boolean;
var i, n: Integer;
begin
  i := 1;
  while i <= Length(S) do
  begin
    n := Utf8SeqAt(S, i);
    if n < 0 then Exit(False);
    Inc(i, n);
  end;
  Result := True;
end;

function Utf8Scrub(const S: String): String;
var i, n, o: Integer;
begin
  if IsWellFormedUtf8(S) then Exit(S);
  SetLength(Result, 3 * Length(S));  // a byte becomes at most EF BF BD
  o := 0;
  i := 1;
  while i <= Length(S) do
  begin
    n := Utf8SeqAt(S, i);
    if n > 0 then
    begin
      Move(S[i], Result[o + 1], n);
      Inc(o, n);
      Inc(i, n);
    end
    else
    begin
      Result[o + 1] := Chr($EF);
      Result[o + 2] := Chr($BF);
      Result[o + 3] := Chr($BD);
      Inc(o, 3);
      Inc(i, -n);
    end;
  end;
  SetLength(Result, o);
end;

{$IFDEF WINDOWS}
{ The OS's own lookup, so a name matches exactly as Windows matches it -- with
  its Unicode case folding. The RTL's wide reader, GetEnvironmentVariable
  (UnicodeString), walks the block itself and folds only a..z, so 'ção' would
  not find 'ÇÃO', which Windows calls the same variable. Declared here, from
  kernel32 -- the unit the RTL itself links -- rather than through the
  'windows' unit, which the engine boundary keeps out. }
function GetEnvironmentVariableW(lpName, lpBuffer: PWideChar; nSize: LongWord): LongWord;
  stdcall; external 'kernel32.dll' name 'GetEnvironmentVariableW';
{ The Windows directory, the last place HostTempDir looks. The answer is the
  length written, without its NUL, or the size needed when it did not fit.
  Same unit, same reason, as above. }
function GetWindowsDirectoryW(lpBuffer: PWideChar; uSize: LongWord): LongWord;
  stdcall; external 'kernel32.dll' name 'GetWindowsDirectoryW';
{ A path made full the way Windows makes one -- against the working directory,
  and for a drive-relative 'C:' or 'C:x' against that drive's own current
  directory -- the call GetTempPathW makes on the value it picks. }
function GetFullPathNameW(lpFileName: PWideChar; nBufferLength: LongWord; lpBuffer: PWideChar;
  lpFilePart: Pointer): LongWord; stdcall; external 'kernel32.dll' name 'GetFullPathNameW';
{$ENDIF}

{ Outside the Windows block, both of these: the interface declares them and
  the console host calls them on every OS. Does W hold a surrogate that is not
  half of a pair -- a UTF-16 string no UTF-8 can spell exactly? }
function HasUnpairedSurrogate(const W: UnicodeString): Boolean;
var i, n: Integer; c: Word;
begin
  Result := False;
  n := Length(W);
  i := 1;
  while i <= n do
  begin
    c := Word(W[i]);
    if (c >= $D800) and (c <= $DBFF) then
    begin
      if (i < n) and (Word(W[i + 1]) >= $DC00) and (Word(W[i + 1]) <= $DFFF) then
        Inc(i)
      else
        Exit(True);
    end
    else if (c >= $DC00) and (c <= $DFFF) then
      Exit(True);
    Inc(i);
  end;
end;

{ UTF-16 to the engine's UTF-8: a surrogate pair is one code point, and an
  unpaired surrogate -- which a Windows environment block can hold -- is
  U+FFFD, Utf8Char's own answer for one. }
function WideToUtf8(const W: UnicodeString): String;
var i, n, cp, o: Integer; hi, lo: Word; ch, buf: String;
begin
  n := Length(W);
  SetLength(buf, 3 * n);           // a UTF-16 unit is at most 3 bytes; a pair, 4 for 2
  o := 0;
  i := 1;
  while i <= n do
  begin
    hi := Word(W[i]);
    cp := hi;
    if (hi >= $D800) and (hi <= $DBFF) and (i < n) then
    begin
      lo := Word(W[i + 1]);
      if (lo >= $DC00) and (lo <= $DFFF) then
      begin
        cp := $10000 + ((Integer(hi) - $D800) shl 10) + (Integer(lo) - $DC00);
        Inc(i);
      end;
    end;
    ch := Utf8Char(cp);
    Move(ch[1], buf[o + 1], Length(ch));
    Inc(o, Length(ch));
    Inc(i);
  end;
  Result := Copy(buf, 1, o);
end;

{$IFDEF WINDOWS}
{ The engine's UTF-8 to UTF-16, STRICTLY: False for bytes that are not
  well-formed UTF-8 (a stray continuation byte, a truncated or overlong
  sequence, a surrogate, a code point past U+10FFFF). No variable can be named
  by such bytes, and a lenient decoder would turn them into some other name. }
function Utf8ToWide(const S: String; out W: UnicodeString): Boolean;
var i, n, k, need, o: Integer; cp, lo: LongWord; b: Byte; buf: UnicodeString;
begin
  Result := False;
  W := '';
  n := Length(S);
  SetLength(buf, n);               // never more UTF-16 units than UTF-8 bytes
  o := 0;
  i := 1;
  while i <= n do
  begin
    b := Ord(S[i]);
    if b < $80 then begin cp := b; need := 0; lo := 0; end
    else if (b >= $C2) and (b <= $DF) then begin cp := b and $1F; need := 1; lo := $80; end
    else if (b >= $E0) and (b <= $EF) then begin cp := b and $0F; need := 2; lo := $800; end
    else if (b >= $F0) and (b <= $F4) then begin cp := b and $07; need := 3; lo := $10000; end
    else Exit;
    if i + need > n then Exit;
    for k := 1 to 3 do             // the continuation bytes: at most three
    begin
      if k > need then Break;
      b := Ord(S[i + k]);
      if (b and $C0) <> $80 then Exit;
      cp := (cp shl 6) or (b and $3F);
    end;
    if (cp < lo) or (cp > $10FFFF) or ((cp >= $D800) and (cp <= $DFFF)) then Exit;
    if cp >= $10000 then
    begin
      buf[o + 1] := WideChar($D800 + ((cp - $10000) shr 10));
      buf[o + 2] := WideChar($DC00 + ((cp - $10000) and $3FF));
      Inc(o, 2);
    end
    else
    begin
      buf[o + 1] := WideChar(cp);
      Inc(o);
    end;
    Inc(i, need + 1);
  end;
  W := Copy(buf, 1, o);
  Result := True;
end;
{$ENDIF}

{$IFDEF WINDOWS}
{ The value AS WINDOWS HOLDS IT, in UTF-16, before any conversion: False for a
  variable that is not set (or is empty), or a name no UTF-16 can spell. A
  caller that is about to use the value as a PATH asks this, because an unpaired
  surrogate converts to U+FFFD -- right for a value that is shown, wrong for one
  that names a directory (HostTempDir). }
function HostEnvWide(const AName: String; out AValue: UnicodeString): Boolean;
var wn, buf: UnicodeString; got: LongWord;
begin
  AValue := '';
  Result := False;
  if not Utf8ToWide(AName, wn) then Exit;
  { One read into a buffer of the largest value Windows sets: "the maximum size
    of a user-defined environment variable is 32,767 characters"
    (SetEnvironmentVariable's documentation). The answer is the length written,
    without its NUL, or 0 for a variable that is not set. A larger answer is the
    size a longer value would need; no such value can be set, but were one read
    the RTL's own wide reader copies it whole -- the same characters, matched by
    name with a..z folding only. }
  SetLength(buf, 32768);
  got := GetEnvironmentVariableW(PWideChar(wn), PWideChar(buf), 32768);
  if got = 0 then Exit;
  if got < 32768 then
    AValue := Copy(buf, 1, got)
  else
    AValue := GetEnvironmentVariable(wn);
  Result := AValue <> '';
end;
{$ENDIF}

function HostEnv(const AName: String): String;
{$IFDEF WINDOWS}
var w: UnicodeString;
begin
  Result := '';
  if HostEnvWide(AName, w) then Result := WideToUtf8(w);
end;
{$ELSE}
begin
  // the rule the Windows branch keeps by converting (see IsWellFormedUtf8)
  if not IsWellFormedUtf8(AName) then Exit('');
  Result := Utf8Scrub(GetEnvironmentVariable(AName));
end;
{$ENDIF}

{ The RTL's GetTempDir(False) -- TEMP, then TMP, with a trailing separator --
  read through HostEnv on Windows. A host that installed OnGetTempDir is asked,
  as the RTL asks it. Under a sandbox, the scratch directory inside the root:
  the decision temppath$ and cfg_path$ make, made here so that no caller can
  reach the real one by forgetting it. }
{ WITH NEITHER SET, THE OS IS ASKED (2026-10-09, round 4). The RTL's
  GetTempDir answers '' on Windows when TEMP and TMP are both unset, and the
  round-3 rewrite kept that: temppath$ was "" and tempfilename$ the RELATIVE
  'TMP00000.tmp', a file in whatever the working directory was. Windows'
  GetTempPathW goes on to USERPROFILE and then the Windows directory, which is
  what every other program on the machine would call its temp directory. The
  order with either variable set is unchanged (TEMP first, as the RTL reads it
  -- GetTempPathW would take TMP first). Linux's RTL already falls back to
  /tmp/. }
{ A VALUE THAT CANNOT NAME A DIRECTORY IS NOT ONE (round 7, 2026-10-11). TEMP
  holding an unpaired surrogate was converted to U+FFFD and used: temppath$
  answered tdir<U+FFFD>, and a program wrote into THAT directory -- neither the
  one TEMP names nor the one Windows calls its temp directory. The rule the
  console host keeps for a word on its command line (RefuseBadWord): such a
  value reads as a different path, so it is not used as one. It is skipped as
  if unset -- TEMP, then TMP, then GetTempPathW. }
{ AND THE ORDER GOES ON PAST AN UNUSABLE ANSWER (round 8, 2026-10-11). Round 7
  stopped there: when what GetTempPathW answered could not be spelled, the
  answer was "". But GetTempPathW re-reads the very variable just skipped, so
  TEMP=x<D800> with TMP unset -- one bad variable, a perfectly good profile
  folder -- answered "", and temppath$() + name became a RELATIVE name: a
  program wrote, read and deleted its scratch files in whatever directory it
  was started from. The order is now finished here, the way Windows documents
  it, skipping each value that cannot name a directory: TEMP, TMP, what
  GetTempPathW answers (with neither set, the OS's own temp directory),
  USERPROFILE, then the Windows directory's Temp. Windows always names its own
  directory, so this never answers "" (only a host's OnGetTempDir can). }
{ A FULL PATH, AND ONE RULE FOR WHAT IS SKIPPED (round 9, 2026-10-11). Each
  value was used as it was written, so TEMP=foo answered foo\ -- a RELATIVE
  name, the very thing round 8 had just removed by another door, resolved
  against whatever directory the program was in when it used it -- TEMP=C:
  answered C:\, the root of the drive, where Windows names that drive's
  current directory, and TEMP=" " answered " \". GetTempPathW makes the value
  it picks full (GetFullPathNameW), and so does this now: against the working
  directory at the time of the call, as Windows does, and a value that no
  full path can be made of (" ") is skipped like an unpaired surrogate. And
  the order is now Windows' own, done here, with no call to GetTempPathW at
  all -- that call re-read the variables just skipped, and ended at the
  Windows directory where the fallback written here ended at its Temp
  subdirectory, so with USERPROFILE unset an UNUSABLE TEMP answered
  C:\Windows\Temp\ and an UNSET one C:\Windows\: "skipped as if unset" was
  false. TEMP (first, as the RTL reads it), TMP, USERPROFILE, the Windows
  directory -- each skipped by the same rule. Linux makes a relative TEMP,
  TMP or TMPDIR full against the working directory too. }
{$IFDEF WINDOWS}
function UsableTempWide(const W: UnicodeString): Boolean;
begin
  Result := (W <> '') and not HasUnpairedSurrogate(W);
end;

{ A kernel32 path answer: AFn writes into a buffer and answers the length
  written, or the size it needs when the buffer was short; a second call with
  that size reads it. '' when it fails. }
type
  TWidePathFn = function(ABuf: PWideChar; ASize: LongWord): LongWord;

function WindowsDirPath(ABuf: PWideChar; ASize: LongWord): LongWord;
begin
  Result := GetWindowsDirectoryW(ABuf, ASize);
end;

function AskWidePath(AFn: TWidePathFn): UnicodeString;
var buf: UnicodeString; got: LongWord;
begin
  Result := '';
  SetLength(buf, 1024);
  got := AFn(PWideChar(buf), 1024);
  if got >= 1024 then
  begin
    SetLength(buf, got + 1);
    got := AFn(PWideChar(buf), got + 1);
    if got >= LongWord(Length(buf)) then got := 0;
  end;
  if got > 0 then Result := Copy(buf, 1, got);
end;

{ W, if it can name a directory, made full as GetFullPathNameW makes it, with
  a trailing backslash, in UTF-8. '' for a value that cannot: unset or empty,
  holding an unpaired surrogate, or one no full path can be made of. The
  buffer is the longest path Windows has (32767 units and its NUL). }
function FullTempDir(const W: UnicodeString): String;
var buf: UnicodeString; got: LongWord;
begin
  Result := '';
  if not UsableTempWide(W) then Exit;
  SetLength(buf, 32768);
  got := GetFullPathNameW(PWideChar(W), 32768, PWideChar(buf), nil);
  if (got = 0) or (got >= 32768) then Exit;
  buf := Copy(buf, 1, got);
  if not UsableTempWide(buf) then Exit;
  Result := IncludeTrailingPathDelimiter(WideToUtf8(buf));
end;
{$ENDIF}

function UnixCwdFromGetcwd(AReturned: PtrInt; const ABuf: array of Char): String;
var i, n: Integer;
begin
  Result := '';
  if (AReturned = 0) or (AReturned = -1) or (Length(ABuf) = 0) then Exit;
  n := 0;
  for i := 0 to High(ABuf) do
  begin
    if ABuf[i] = #0 then Break;
    Inc(n);
  end;
  if (n = 0) or (n > High(ABuf)) or (ABuf[0] <> '/') then Exit;
  // the buffer's bytes, then the path's: no larger than what getcwd was handed
  SetLength(Result, Length(ABuf));
  Move(ABuf[0], Result[1], Length(ABuf));
  Result := Copy(Result, 1, n);
end;

function UnixFullTempDir(const AValue, ACwd: String): String;
begin
  Result := '';
  if AValue = '' then Exit;
  if AValue[1] = '/' then
    Result := AValue
  else
  begin
    if ACwd = '' then Exit;
    Result := ACwd;
    if Result[Length(Result)] <> '/' then Result := Result + '/';
    Result := Result + AValue;
  end;
  if Result[Length(Result)] <> '/' then Result := Result + '/';
end;

{$IFNDEF WINDOWS}
{ The RTL's getcwd, by the name BaseUnix itself binds it to (rtl/unix/
  bunxh.inc) -- the engine uses no Unix unit. On macOS the RTL makes no system
  calls of its own: it binds libc, so this does too. }
{$IFDEF DARWIN}
function SysGetcwd(APath: PChar; ASize: SizeUInt): PChar; cdecl; external 'c' name 'getcwd';
{$ELSE}
function SysGetcwd(APath: PChar; ASize: SizeUInt): PChar; external name 'FPC_SYSC_GETCWD';
{$ENDIF}

function UnixCwd: String;
var buf: array[0..4095] of Char; r: PChar;
begin
  FillChar(buf, SizeOf(buf), 0);
  r := SysGetcwd(@buf[0], SizeOf(buf));
  Result := UnixCwdFromGetcwd(PtrInt(r), buf);
end;

{ One candidate made full, or '' to skip it. A relative value is joined to the
  working directory and only then normalised ('.' and '..') by ExpandFileName,
  which -- handed a full path -- neither asks for the working directory nor
  expands a tilde. }
function UnixTempFrom(const AValue: String): String;
begin
  if AValue = '' then Exit('');
  if AValue[1] = '/' then Exit(UnixFullTempDir(AValue, ''));
  Result := UnixFullTempDir(AValue, UnixCwd());
  if Result <> '' then Result := IncludeTrailingPathDelimiter(ExpandFileName(Result));
end;
{$ENDIF}

function HostTempDir: String;
{$IFDEF WINDOWS}
var w: UnicodeString;
{$ENDIF}
begin
  if SandboxActive then Exit(SandboxScratchPath);
  {$IFDEF WINDOWS}
  if Assigned(OnGetTempDir) then
  begin
    // a host's own answer, made full by the same rule when it is not
    Result := GetTempDir(False);
    if (Result <> '') and Utf8ToWide(Result, w) then Result := FullTempDir(w);
    Exit;
  end;
  Result := '';
  if HostEnvWide('TEMP', w) then Result := FullTempDir(w);
  if (Result = '') and HostEnvWide('TMP', w) then Result := FullTempDir(w);
  if (Result = '') and HostEnvWide('USERPROFILE', w) then Result := FullTempDir(w);
  if Result = '' then Result := FullTempDir(AskWidePath(@WindowsDirPath));
  {$ELSE}
  // TEMP, TMP, TMPDIR, then /tmp/ -- the RTL's order -- each made full, and
  // one that cannot be skipped as if unset, as on Windows (round 10)
  if Assigned(OnGetTempDir) then Exit(UnixTempFrom(GetTempDir(False)));
  Result := UnixTempFrom(GetEnvironmentVariable('TEMP'));
  if Result = '' then Result := UnixTempFrom(GetEnvironmentVariable('TMP'));
  if Result = '' then Result := UnixTempFrom(GetEnvironmentVariable('TMPDIR'));
  if Result = '' then Result := '/tmp/';
  {$ENDIF}
end;

{ GetUserDir: the profile folder, from the RTL's wide reader on Windows; under a
  sandbox, the scratch directory, as for HostTempDir. }
function HostUserDir: String;
begin
  if SandboxActive then Exit(SandboxScratchPath);
  {$IFDEF WINDOWS}
  Result := WideToUtf8(GetWindowsSpecialDirUnicode(CSIDL_PROFILE));
  {$ELSE}
  Result := GetUserDir;
  {$ENDIF}
end;

{$IFDEF WINDOWS}
{ Same unit, same reason, as GetEnvironmentVariableW above. hModule 0 is this
  process's executable; the answer is the length written, or nSize when the
  path was cut short. }
function GetModuleFileNameW(hModule: PtrUInt; lpFilename: PWideChar; nSize: LongWord): LongWord;
  stdcall; external 'kernel32.dll' name 'GetModuleFileNameW';

{ The application's name for its configuration directory: what the RTL's
  ApplicationName means -- the executable's file name without its extension,
  unless a host named the application (OnGetApplicationName) -- but read from
  the WIDE module name. False when that name cannot be spelled. }
function HostAppName(out AName: String): Boolean;
var buf, base: UnicodeString; got: LongWord; size, i: Integer;
begin
  AName := '';
  size := 1024;
  repeat
    SetLength(buf, size);
    got := GetModuleFileNameW(0, PWideChar(buf), size);
    if got < LongWord(size) then Break;
    size := size * 2;
  until size > 65536;
  if (got = 0) or (got >= LongWord(size)) then
  begin
    AName := ApplicationName;          // no wide name to read: the RTL's own
    Exit(True);
  end;
  base := Copy(buf, 1, got);
  for i := Length(base) downto 1 do
    if (base[i] = '\') or (base[i] = '/') or (base[i] = ':') then
    begin
      base := Copy(base, i + 1, MaxInt);
      Break;
    end;
  for i := Length(base) downto 1 do    // ChangeFileExt(.., ''): from the last dot
    if base[i] = '.' then
    begin
      base := Copy(base, 1, i - 1);
      Break;
    end;
  if HasUnpairedSurrogate(base) then Exit(False);
  if Assigned(OnGetApplicationName) then AName := OnGetApplicationName()
  else AName := WideToUtf8(base);
  Result := True;
end;
{$ENDIF}

{ GetAppConfigDir(False), spelled as the RTL spells it on Windows -- the local
  application-data folder, then the vendor's name when there is one, then the
  application's -- from the wide folder path. }
{ AND THE NAME FROM THE WIDE MODULE NAME TOO (round 7, 2026-10-11). This said
  ApplicationName came from ParamStr(0), "which the RTL already answers in
  UTF-8". Without the LCL it does not: SysUtils' ParamStr(0) is
  GetModuleFileNameA (rtl/win/syswin.inc), so an engine-only embedder named
  pemb<e-acute>.exe answered ...\pemb<E9>\, a lone CP1252 byte, and
  pemb<alpha>.exe the
  best-fit ...\pemba\ -- the directory of an application named pemba. With the
  LCL, Application.Title is ParamStrUTF8, which DROPS an unpaired surrogate,
  so ph<U+D800>x.exe answered phx.exe's directory. The name is now read wide,
  and one holding an unpaired surrogate names no directory of its own: by the
  rule HostTempDir and the console host keep, it is not used as a path, and
  the answer is '' -- cfg_path$ then answers what it answers when the
  platform names no configuration directory. A host that names the
  application itself (the LCL's Application.Title) is still asked, as the RTL
  asks it. On Linux the name stays the RTL's raw bytes: they ARE the
  directory on disk, and scrubbing them would name another. }
function HostAppConfigDir: String;
{$IFDEF WINDOWS}
var w: UnicodeString; name: String;
{$ENDIF}
begin
  {$IFDEF WINDOWS}
  w := GetWindowsSpecialDirUnicode(CSIDL_LOCAL_APPDATA);
  if w = '' then Exit(GetAppConfigDir(False));
  if not HostAppName(name) then Exit('');
  Result := IncludeTrailingPathDelimiter(WideToUtf8(w));
  if VendorName <> '' then Result := IncludeTrailingPathDelimiter(Result + VendorName);
  Result := IncludeTrailingPathDelimiter(Result + name);
  {$ELSE}
  Result := GetAppConfigDir(False);
  {$ENDIF}
end;

const
  ColorNames: array[0..15] of String =
    ('Black', 'Maroon', 'Green', 'Olive', 'Navy', 'Purple', 'Teal', 'Gray',
     'Silver', 'Red', 'Lime', 'Yellow', 'Blue', 'Fuchsia', 'Aqua', 'White');
  ColorVals: array[0..15] of Integer =
    (0, $000080, $008000, $008080, $800000, $800080, $808000, $808080,
     $C0C0C0, $0000FF, $00FF00, $00FFFF, $FF0000, $FF00FF, $FFFF00, $FFFFFF);

// --- process arguments ------------------------------------------------------
{ The PROGRAM's command line, which the host hands the engine (ProgramPath and
  ProgramArgs) -- not the process's. Until 2026-10-10 these read ParamCount and
  ParamStr, so under `phosphor` the script saw the interpreter's own argv (the
  .bas file as argument 1, `run` before it when it was typed) and could be given
  nothing else: the console host refused any argument after the file. }
function t_paramcount(AVM: TObject; const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValInt(Length(TPhosphorVM(AVM).ProgramArgs));
end;
function t_paramstr(AVM: TObject; const Args: array of TValue; out Err: TPhosphorError): TValue;
var n: Integer; vm: TPhosphorVM;
begin
  Err := NoError();
  vm := TPhosphorVM(AVM);
  n := ArgI32(Args[0]);
  { UTF-8 on every system, by the rule environ$ keeps (round 5): Linux hands a
    process raw bytes, and what is not a well-formed character comes back as
    U+FFFD, one per maximal ill-formed subpart. }
  if n = 0 then Exit(ValStr(Utf8Scrub(vm.ProgramPath)));
  if (n < 1) or (n > Length(vm.ProgramArgs)) then Exit(ValStr(''));
  Result := ValStr(Utf8Scrub(vm.ProgramArgs[n - 1]));
end;

// --- separators -------------------------------------------------------------
function t_dirseparator(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(PathDelim); end;
function t_pathseparator(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(PathSep); end;
function t_altseparator(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  {$IFDEF WINDOWS} Result := ValStr('/'); {$ELSE} Result := ValStr(''); {$ENDIF}
end;

// --- known and optional paths -----------------------------------------------
// Under a sandbox these answer INSIDE the root. Redirecting is better than
// refusing: a script that keeps its working files in the platform's temp
// directory then runs unchanged and contained, instead of failing on its first
// write for a reason it cannot see.
function t_temppath(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if SandboxActive then Result := ValStr(SandboxScratchPath)
  else Result := ValStr(HostTempDir);
end;
function t_homepath(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if SandboxActive then Result := ValStr(SandboxScratchPath)
  else Result := ValStr(HostUserDir);
end;
function t_documentspath(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if SandboxActive then Result := ValStr(SandboxScratchPath)
  else Result := ValStr(IncludeTrailingPathDelimiter(HostUserDir) + 'Documents' + PathDelim);
end;
// Reports the cage; it cannot open it. There is no setter registered for a
// script to call -- only the host, in Pascal, can set or clear a root.
function t_sandboxroot(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(SandboxRoot); end;
// Answered but empty on desktop by design (the tests only require they return).
function t_emptypath(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(''); end;

// --- generated names --------------------------------------------------------
function GuidHex(WithSeparators: Boolean): String;
var g: TGUID; s: String;
begin
  CreateGUID(g);
  s := GUIDToString(g);                 // "{XXXXXXXX-XXXX-...-XXXXXXXXXXXX}"
  s := Copy(s, 2, Length(s) - 2);       // drop the braces
  if WithSeparators then Result := s
  else Result := StringReplace(s, '-', '', [rfReplaceAll]);
end;
{ NO TEMP DIRECTORY, NO NAME (2026-10-09, round 4). Handed '', the RTL's
  GetTempFileName asks its own GetTempDir -- the ANSI reader round 3 replaced --
  and, that being '' too, answered the bare 'TMP00000.tmp': a relative name,
  resolved against the working directory. HostTempDir now answers whenever the
  OS has a temp directory at all; when a host's OnGetTempDir answers none, the
  answer is "", which a program can see, and never a relative name. }
function t_tempfilename(const Args: array of TValue; out Err: TPhosphorError): TValue;
var dir: String;
begin
  Err := NoError();
  if SandboxActive then Exit(ValStr(SandboxScratchPath + GuidHex(False) + '.tmp'));
  dir := HostTempDir;
  if dir = '' then Exit(ValStr(''));
  Result := ValStr(GetTempFileName(dir, ''));   // the RTL's search, in the UTF-8 temp dir
end;
function t_randomfilename(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(GuidHex(False)); end;
function t_guidfilename(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(GuidHex(AsDouble(Args[0]) <> 0)); end;

// --- directories, files -----------------------------------------------------
// THEY ANSWER WHAT HAPPENED. Until 2026-10-07 these four answered 1 whatever
// the filesystem said -- Plan9Basic's behaviour, kept "for the oracle" -- so
// mkdir of a directory that existed, rmdir of a full one, chdir to nowhere and
// kill of a missing file all reported success and set no error. dir_create
// and dir_delete had been fixed for exactly that a month before; the classic
// names are the same operations and had been left behind. Now 1 means it
// happened, 0 means it did not, and ioerror() says which kind of 0: 3 tried
// and failed, 5 refused (see IoAnswer). tests/suite/77_sys_answers.bas.
// A path the BUDGET refuses is neither: it is this call's peLimit, as it is
// at dir_create and dir_setcurrent, through GateRefused (round 9 -- these
// answered it as 0 with ioerror 3, and nothing latched, so the loop that made
// it ran on). The directory doors and kill price the path at the rate the OS
// work over it was measured at (BudgetMilliOsPath; kill BudgetMilliOs),
// not the query rate.
function t_mkdir(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not (IoGateAt(Args[0].Str, puWrite, BudgetMilliOsPath) or GateRefused('mkdir', Err)) then
    Exit(ValInt(0));
  Result := IoAnswer(CreateDir(Args[0].Str));
end;
function t_rmdir(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not (IoGateAt(Args[0].Str, puDelete, BudgetMilliOsPath) or GateRefused('rmdir', Err)) then
    Exit(ValInt(0));
  Result := IoAnswer(RemoveDir(Args[0].Str));
end;
function t_forcedirectories(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not (IoGateAt(Args[0].Str, puWrite, BudgetMilliOsPath) or
          GateRefused('forcedirectories', Err)) then Exit(ValInt(0));
  // Through IoAnswer like the other mutators: a success left a refusal's 5
  // standing, and a failure recorded nothing, so it read as "refused" (2026-10-07).
  Result := IoAnswer(ForceDirectories(Args[0].Str));
end;
function t_chdir(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not (IoGateAt(Args[0].Str, puRead, BudgetMilliOsPath) or GateRefused('chdir', Err)) then
    Exit(ValInt(0));
  { "" names no directory. The sandbox refuses it, but with none in force the
    RTL's ChDir returns early on '' and reports no error, so SetCurrentDir('') is
    True and this answered 1 having moved nothing (2026-10-07). Refused, as the
    reference says, with or without a sandbox. }
  if Args[0].Str = '' then Exit(IoRefused());
  Result := IoAnswer(SetCurrentDir(Args[0].Str));
end;
function t_fileexists(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not (IoGate(Args[0].Str, puRead) or GateRefused('fileexists', Err)) then
    Exit(ValInt(0));
  Result := IoQueried(FileExists(Args[0].Str, AsDouble(Args[1]) <> 0));
end;
function t_kill(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not (IoGateAt(Args[0].Str, puDelete, BudgetMilliOs) or GateRefused('kill', Err)) then
    Exit(ValInt(0));
  Result := IoAnswer(DeleteFile(Args[0].Str));
end;

// --- environment ------------------------------------------------------------
{ A NAME THAT IS NO VARIABLE ANSWERS "" (2026-10-09, round 2). The OS is not
  asked about a name nobody can have set: on Windows environ$("") answered
  "C:=C:\..." -- the empty name matched the first entry of the environment
  block, one of the hidden per-drive "=C:" entries cmd.exe keeps there. A name
  holding "=" cannot be set (the "=" ends it), and one holding NUL is read by
  the OS only up to the NUL -- a different name from the one the program
  passed, so "PATH" + chr$(0) + "X" would be asking about PATH. }
function t_environ(const Args: array of TValue; out Err: TPhosphorError): TValue;
var name: String;
begin
  Err := NoError();
  name := Args[0].Str;
  { The name goes to the OS as a wide string and is looked up there: 8.2 ns a
    byte, measured. 200 lookups of a 50 MB name ran 72891 ms under a 2000 ms
    ceiling before this was asked (round 7). }
  if not BudgetLinearOk('environ$', Length(name), BudgetMilliOs, Err) then Exit(ValStr(''));
  // one scan for either character
  if (name = '') or (LastDelimiter('=' + #0, name) > 0) then
    Exit(ValStr(''));
  Result := ValStr(HostEnv(name));   // UTF-8 in and out, on Windows too (round 3)
end;

// --- colours ----------------------------------------------------------------
{ A COLOUR IS AN UNSIGNED 32-BIT NUMBER (2026-10-09, round 2): $AABBGGRR, the
  alpha byte on top -- alphacolor("Red") is 4278190335, which the page has always
  shown. The literal used to be read into a SIGNED 32-bit Integer, so
  color("4294967295") was -1 and color("2147483648") -2147483648, and
  alphacolor("$80FF0000") OR-ed the alpha byte into a negative number and
  answered -65536. It is read whole now, and a literal outside 0..2^32 - 1
  names no colour: 0, as an unknown name does. }
const
  MaxColor = Int64($FFFFFFFF);

{ A LITERAL IS SIGN AND MAGNITUDE, AT ANY LENGTH (2026-10-09, round 4). The
  literal used to go to FPC's TryStrToInt64, which reads a radix magnitude as a
  QWord, reinterprets it as an Int64 and only then negates it -- so
  color("-$FFFFFFFFFFFFFFFF") was -(-1) = 1 and color("-$FFFFFFFF00000001")
  white -- and which reads through a 255-byte ShortString, so "$", 300 zeros
  and "FF" (the literal 255) was refused; it also stopped at a NUL. Round 3
  fixed exactly this at the input # door (PhosphorVM's ReadRadixText, a local
  routine nothing else can call), and the rule here is that one: the sign
  applies to the magnitude the digits spell, however many digits there are.
  The SHAPE accepted is the one FPC's reader accepted, unchanged: leading
  blanks and tabs, one optional sign, then decimal digits or a '$', 'x', '0x',
  '&' or '%' prefix and at least one digit valid in that base. A NUL is no
  digit. True with the magnitude, saturated past MaxColor (AOver), and the
  sign; the caller decides what is a colour. AStop is the byte the read stopped
  at, which is what the call is charged for (round 8). }
function ReadColorLiteral(const S: String; out AMag: Int64; out ANeg, AOver: Boolean;
                          out AStop: Integer): Boolean;
var n, base, dv: Integer; c: Char;
begin
  Result := False;
  AMag := 0;
  ANeg := False;
  AOver := False;
  n := Length(S);
  AStop := 1;
  while (AStop <= n) and (S[AStop] in [' ', #9]) do Inc(AStop);
  if (AStop <= n) and (S[AStop] in ['+', '-']) then
  begin
    ANeg := S[AStop] = '-';
    Inc(AStop);
  end;
  if AStop > n then Exit;
  base := 10;
  if S[AStop] in ['$', 'x', 'X'] then begin base := 16; Inc(AStop); end
  else if S[AStop] = '&' then begin base := 8; Inc(AStop); end
  else if S[AStop] = '%' then begin base := 2; Inc(AStop); end
  else if (S[AStop] = '0') and (AStop < n) and (S[AStop + 1] in ['x', 'X']) then
    begin base := 16; Inc(AStop, 2); end;
  if AStop > n then Exit;                        // a sign or a prefix with no digit
  while AStop <= n do
  begin
    c := S[AStop];
    if c in ['0'..'9'] then dv := Ord(c) - Ord('0')
    else if c in ['a'..'f'] then dv := Ord(c) - Ord('a') + 10
    else if c in ['A'..'F'] then dv := Ord(c) - Ord('A') + 10
    else Exit;                               // NUL, a blank, anything else
    if dv >= base then Exit;                 // '8' in octal, 'A' in decimal
    // keep reading past the largest colour, so a bad digit later still
    // makes the text no literal, but stop growing: the answer is "too big"
    if not AOver then
    begin
      AMag := AMag * base + dv;
      if AMag > MaxColor then AOver := True;
    end;
    Inc(AStop);
  end;
  Result := True;
end;

{ ARead: how many bytes of AName the answer read. A name is compared with every
  colour name, and each comparison stops at the shorter of the two, so that part
  is bounded by the table; the literal read is not, and stops where it stops. }
function ColorOf(const AName: String; out ARead: Int64): Int64;
var i, stop: Integer; mag: Int64; neg, over: Boolean;
begin
  ARead := 0;
  for i := 0 to High(ColorNames) do
  begin
    Inc(ARead, Length(ColorNames[i]));
    if SameText(ColorNames[i], AName) then Exit(ColorVals[i]);
  end;
  // a '$bbggrr' or decimal literal also reads; -0 is 0, any other negative
  // and anything past 2^32 - 1 is no colour
  if ReadColorLiteral(AName, mag, neg, over, stop) and not over and ((not neg) or (mag = 0)) then
    Result := mag
  else
    Result := 0;
  Inc(ARead, stop);
end;

{ The whole unsigned value, in hex. The number used to be narrowed by ArgI32,
  which CLAMPS: everything from 2^31 up printed "$7FFFFFFF". A negative number is
  its 32-bit pattern, as the page has always said ("$FFFFFFFF" for -1), so the
  domain is -2^31 .. 2^32 - 1; outside it no 32-bit pattern spells the number,
  and the answer is "" -- this library answers, it does not raise. }
function t_colortostr(const Args: array of TValue; out Err: TPhosphorError): TValue;
var n: Int64; i: Integer;
begin
  Err := NoError();
  n := ArgI64(Args[0]);
  if (n < Low(Integer)) or (n > MaxColor) then Exit(ValStr(''));
  n := n and MaxColor;
  for i := 0 to High(ColorVals) do
    if ColorVals[i] = n then begin Result := ValStr(ColorNames[i]); Exit; end;
  Result := ValStr('$' + IntToHex(n, 6));
end;
{ A name compared against every colour name, then read as a literal --
  CHARGED FOR WHAT IT READ (round 8). It was asked a REWRITE of the whole text up
  front, and the read stops at the first byte that is no digit: color() of a
  4 MB word was charged about 3800 times what it cost. }
function t_color(const Args: array of TValue; out Err: TPhosphorError): TValue;
var v, read: Int64;
begin
  Err := NoError();
  v := ColorOf(Args[0].Str, read);
  if not BudgetLinearAfterOk('color', read, BudgetMilliScan, Err) then Exit(ValInt(0));
  Result := ValInt(v);
end;
function t_alphacolor(const Args: array of TValue; out Err: TPhosphorError): TValue;
var v, read: Int64;
begin
  Err := NoError();
  v := ColorOf(Args[0].Str, read);
  if not BudgetLinearAfterOk('alphacolor', read, BudgetMilliScan, Err) then Exit(ValInt(0));
  Result := ValInt(v or Int64($FF000000));   // opaque alpha
end;

procedure RegisterSysFuncs(Reg: TPhosphorRegistry);
const
  OptPaths: array[0..17] of String =
    ('shareddocumentspath$', 'librarypath$', 'cachepath$', 'publicpath$',
     'picturespath$', 'sharedpicturespath$', 'camerapath$', 'sharedcamerapath$',
     'musicpath$', 'sharedmusicpath$', 'moviespath$', 'sharedmoviespath$',
     'alarmspath$', 'sharedalarmspath$', 'downloadspath$', 'shareddownloadspath$',
     'ringtonespath$', 'sharedringtonespath$');
var i: Integer;
begin
  Reg.AddHost('paramcount:',   @t_paramcount);
  Reg.AddHost('paramstr$:n',   @t_paramstr);
  Reg.Add('dirseparator$:',    @t_dirseparator);
  Reg.Add('pathseparator$:',   @t_pathseparator);
  Reg.Add('altseparator$:',    @t_altseparator);
  Reg.Add('temppath$:',        @t_temppath);
  Reg.Add('sandboxroot$:',     @t_sandboxroot);
  Reg.Add('homepath$:',        @t_homepath);
  Reg.Add('documentspath$:',   @t_documentspath);
  for i := 0 to High(OptPaths) do
    Reg.Add(OptPaths[i] + ':', @t_emptypath);
  Reg.Add('tempfilename$:',    @t_tempfilename);
  Reg.Add('randomfilename$:',  @t_randomfilename);
  Reg.Add('guidfilename$:n',   @t_guidfilename);
  Reg.Add('mkdir:$',           @t_mkdir);
  Reg.Add('rmdir:$',           @t_rmdir);
  Reg.Add('forcedirectories:$',@t_forcedirectories);
  Reg.Add('chdir:$',           @t_chdir);
  Reg.Add('fileexists:$n',     @t_fileexists);
  Reg.Add('kill:$',            @t_kill);
  Reg.Add('environ$:$',        @t_environ);
  Reg.Add('colortostr$:n',     @t_colortostr);
  Reg.Add('color:$',           @t_color);
  Reg.Add('alphacolor:$',      @t_alphacolor);
end;

end.
