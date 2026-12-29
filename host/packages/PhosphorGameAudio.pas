{******************************************************************************
  Phosphor BASIC -- the sounds and the music of a game (an OPT-IN host package)

  MIT License. Copyright (c) 2026 Andre Murta.

  Over SDL3_mixer, which has readers of its own for WAV, OGG, MP3 and FLAC. The library
  and the machine's audio are asked for at the first sound, not when the game opens.
  docs/libraries/game-audio.md is the reference.

  A MACHINE WITH NO AUDIO PLAYS THE GAME IN SILENCE. The mixer then mixes into memory,
  and each step of the game takes from it what would have been heard since the last one,
  so a sound still ends when it should and a program that waits for it goes on. The
  tests listen there too (GameAudioDeaf).

  VOICES. Each time a sound is played it takes one of MOST_VOICES tracks, so it may
  overlap itself; with none free, the one that began first is cut. Music has a track of
  its own.
******************************************************************************}
unit PhosphorGameAudio;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Math,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorHandles, PhosphorBudget,
  PhosphorSdl, PhosphorGameLib;

const
  MOST_VOICES = 32;

var
  { Behave as a machine with no audio. For the tests. }
  GameAudioDeaf: Boolean = False;
  { The loudest left and right of the last step, 0..1, while mixing into memory. }
  GameHeardLeft: Double = 0;
  GameHeardRight: Double = 0;
  { From the first to the last of it that is over 0.01 at the left, in seconds. }
  GameHeardFor: Double = 0;

procedure RegisterGameAudioFuncs(Reg: TPhosphorRegistry);

implementation

const
  RATE = 48000;
  LONGEST_FADE = 60;              // in seconds
  MILLI_PER_BYTE = 512;           // 4 ns: its sums, and its first moment decoded

type
  TGameSound = class
    Hnd: Int64;
    Audio: PMixAudio;             // nil once its game is gone
    Bytes: Int64;
    destructor Destroy; override;
  end;

  TVoice = record
    { Of one sound: a track used again begins with the end of what it had. }
    Track: PMixTrack;
    Sound: TGameSound;
    Started: Int64;
  end;

  { A tune. The mixer fades from the gain of the track, so a fade that begins in the
    middle of another begins from Level, the share of its loudness that was heard. }
  TMusic = record
    Track: PMixTrack;
    Audio: PMixAudio;
    Bytes: Int64;
    Level: Double;
    Fade: Int64;                  // how many frames its fade takes, in or out
    Ending: Boolean;              // it was told to stop, and fades
  end;

var
  GMixer: PMixMixer = nil;
  GSilent: Boolean = False;       // GMixer mixes into memory
  GVoices: array of TVoice;
  GStarts: Int64 = 0;
  GSounds: array of TGameSound;
  GMusic: TMusic;
  { The one before, while it fades and the new one grows. }
  GOldMusic: TMusic;
  GMusicPath: String = '';
  GMusicLoops: Boolean = False;   // it is long enough to begin again
  GMusicVolume: Double = 100;
  GVolume: Double = 100;

procedure MixFailed(const AWhat: String);
begin
  GameFail(GAME_ERR_SDL, AWhat + ': ' + String(SDL_GetError()));
end;

{ The mixer, made at the first call. False = game_error(). }
function MixerReady(const AWhat: String): Boolean;
var
  why: String;
  spec: TSdlAudioSpec;
  traps: TSdlTraps;
begin
  if GMixer <> nil then Exit(True);
  Result := False;
  if not MixLoad(why) then begin GameFail(GAME_ERR_SDL, AWhat + ': ' + why); Exit; end;
  traps := SdlEnter();
  try
    if not MIX_Init() then begin MixFailed(AWhat); Exit; end;
    GSilent := False;
    if not GameAudioDeaf then
      GMixer := MIX_CreateMixerDevice(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, nil);
    if GMixer = nil then
    begin
      GameFail(GAME_ERR_SDL, AWhat + ': no sound will be heard, because this machine''s audio does not open');
      spec.format := SDL_AUDIO_F32;
      spec.channels := 2;
      spec.freq := RATE;
      GMixer := MIX_CreateMixer(@spec);
      GSilent := True;
    end;
    if GMixer = nil then
    begin
      MixFailed(AWhat);
      MIX_Quit();
      Exit;
    end;
    MIX_SetMixerGain(GMixer, GVolume / 100);
    Result := True;
  finally
    SdlLeave(traps);
  end;
end;

var
  GCrc: array[Byte] of LongWord;

{ An OGG file is pages, each with a sum of its own bytes. The reader trusts lengths it finds
  inside, and one wrong byte there ends the program: a file whose sums are wrong, or that
  stops in the middle of a page, does not reach it. }
function OggWhole(var ABytes: RawByteString): Boolean;
const
  LOOP: array[1..4] of AnsiChar = ('L', 'O', 'O', 'P');
type
  TReading = (rdSkip, rdMaker, rdCount, rdLength, rdText);
var
  p: PByte;
  size, at, long, i, left: Int64;
  j, k, packet, digits, same: Integer;
  number: LongWord;
  reading: TReading;
  marked, named, over: Boolean;

  function SumOf: LongWord;
  var
    i: Int64;
  begin
    Result := 0;
    for i := 0 to long - 1 do
      if (i >= 22) and (i <= 25) then Result := (Result shl 8) xor GCrc[Result shr 24]
      else Result := (Result shl 8) xor GCrc[(Result shr 24) xor p[at + i]];
  end;

  { The second packet: a name, the maker's text, and so many texts like LOOPSTART=100,
    each after its length. A page may end anywhere in it. }
  procedure Comment(AByte: PByte);
  begin
    if reading in [rdMaker, rdCount, rdLength] then
    begin
      number := number shr 8 or LongWord(AByte^) shl 24;
      Inc(digits);
      if digits < 4 then Exit;
      digits := 0;
      left := number;
      same := 0;
      case reading of
        rdMaker: reading := rdSkip;
        rdCount: reading := rdLength;
      else reading := rdText;
      end;
      if left > 0 then Exit;
    end
    else
    begin
      if (reading = rdText) and (same >= 0) and (same < 4) then
      begin
        if UpCase(AnsiChar(AByte^)) <> LOOP[same + 1] then same := -1
        else
        begin
          Inc(same);
          if same = 4 then begin AByte^ := Ord('x'); marked := True; end;
        end;
      end;
      Dec(left);
      if left > 0 then Exit;
    end;
    { A text is over, or was empty. }
    if reading = rdText then reading := rdLength
    else if reading = rdSkip then
    begin
      if named then reading := rdCount else reading := rdMaker;
      named := True;
    end;
  end;

begin
  if GCrc[1] = 0 then
    for j := 0 to 255 do
    begin
      number := LongWord(j) shl 24;
      for k := 1 to 8 do
        if number and $80000000 <> 0 then number := (number shl 1) xor $04C11DB7 else number := number shl 1;
      GCrc[j] := number;
    end;
  Result := False;
  UniqueString(ABytes);
  p := PByte(ABytes);
  size := Length(ABytes);
  at := 0;
  packet := 0;
  digits := 0;
  same := 0;
  number := 0;
  named := False;
  reading := rdSkip;
  left := 7;
  over := False;
  repeat
    if (at + 27 > size) or not CompareMem(p + at, PAnsiChar('OggS'), 4) then
    begin
      if not over then Exit;
      SetLength(ABytes, at);                        // a tag after the end, or zeros
      Break;
    end;
    long := 27 + p[at + 26];
    if at + long > size then Exit;
    for j := 0 to p[at + 26] - 1 do long := long + p[at + 27 + j];
    if at + long > size then Exit;
    if SumOf() <> LEtoN(PLongWord(p + at + 22)^) then Exit;
    if packet < 2 then
    begin
      marked := False;
      i := at + 27 + p[at + 26];
      for j := 0 to p[at + 26] - 1 do
      begin
        for k := 1 to p[at + 27 + j] do
        begin
          if packet = 1 then Comment(p + i);
          Inc(i);
        end;
        if p[at + 27 + j] < 255 then Inc(packet);
      end;
      if marked then PLongWord(p + at + 22)^ := NtoLE(SumOf());
    end;
    over := p[at + 5] and 4 <> 0;                   // the last page of its stream
    at := at + long;
  until at = size;
  Result := True;
end;

{ The nearest Single to a Double, by their bits: what is not a number, or too large, is
  silence and no trap. }
function SingleBits(ABits: QWord): LongWord;
var
  d: Double absolute ABits;
  s: Single;
begin
  s := 0;
  if (ABits shr 52) and $7FF < 1023 + 127 then s := d;
  Result := PLongWord(@s)^;
end;

{ A WAV as its reader takes it without a mistake: the format, the samples and no more, so
  what is looked at here is all that it reads.
    No channels or no samples a second are divided by; it keeps the channels in a byte.
    Samples of 64 bits, which is what numpy writes, become 32: with one channel it loses
      its place among them.
    Channels given to no loudspeaker, a mask of 0, would be silent: such a format is
      written as the plain one, which says nothing of loudspeakers.
    An MP3 in a WAV is the MP3. }
function WavSound(var ABytes: RawByteString; out AIsMp3: Boolean): Boolean;
const
  MP3 = $55;
  EXTENSIBLE = $FFFE;
var
  p: PByte;
  size, at, long, data, many, i: Int64;
  fmt: RawByteString;
  f: PByte;
  kind: Word;
begin
  Result := False;
  AIsMp3 := False;
  p := PByte(ABytes);
  size := Length(ABytes);
  fmt := '';
  data := 0;
  many := 0;
  at := 12;
  while (at + 8 <= size) and ((fmt = '') or (data = 0)) do
  begin
    long := LEtoN(PLongWord(p + at + 4)^);
    if at + 8 + long > size then Exit;
    if (data = 0) and CompareMem(p + at, PAnsiChar('data'), 4) then
    begin
      data := at + 8;
      many := long;
    end
    else if (fmt = '') and CompareMem(p + at, PAnsiChar('fmt '), 4) then
    begin
      if long < 16 then Exit;
      fmt := Copy(ABytes, at + 9, long);
    end;
    at := at + 8 + long + long and 1;
  end;
  if (fmt = '') or (data = 0) then Exit;
  if Odd(Length(fmt)) then SetLength(fmt, Length(fmt) + 1);  // whatever it is, it is not read
  f := PByte(fmt);
  kind := LEtoN(PWord(f)^);
  if kind = EXTENSIBLE then
  begin
    if Length(fmt) < 40 then Exit;
    kind := LEtoN(PWord(f + 24)^);
    { The loudspeakers it names are dropped with it, whichever they are: SDL_mixer leaves out
      without a word every channel whose loudspeaker it has no place for, and the plain
      format is heard whole. IMA ADPCM says one thing more, the samples of a block; the
      other ADPCM's table is not where the plain format has it, so that one stays. }
    if kind <> 2 then
    begin
      if kind = 17 then
      begin
        PWord(f + 16)^ := NtoLE(Word(2));
        SetLength(fmt, 20);
      end
      else
        SetLength(fmt, 16);
      f := PByte(fmt);
      PWord(f)^ := NtoLE(kind);
    end;
  end;
  if kind = MP3 then
  begin
    AIsMp3 := True;
    ABytes := Copy(ABytes, data + 1, many);
    Exit(ABytes <> '');
  end;
  { The two ADPCM say more after the sixteen, and are read by the block. }
  if (kind in [2, 17]) and ((Length(fmt) < 20) or (PWord(f + 12)^ = 0)) then Exit;
  if (f[2] = 0) or (PLongWord(f + 4)^ = 0) or (PWord(f + 14)^ = 0) then Exit;
  UniqueString(ABytes);
  p := PByte(ABytes);
  if (kind = 3) and (LEtoN(PWord(f + 14)^) = 64) then
  begin
    for i := 0 to many div 8 - 1 do
      PLongWord(p + data + i * 4)^ := NtoLE(SingleBits(LEtoN(PQWord(p + data + i * 8)^)));
    many := many div 8 * 4;
    PWord(f + 14)^ := NtoLE(Word(32));
    PWord(f + 12)^ := NtoLE(Word(f[2] * 4));
  end;
  at := 20 + Length(fmt) + 8;
  if at + many > size then SetLength(ABytes, at + many);
  p := PByte(ABytes);
  Move(p[data], p[at], many);
  SetLength(ABytes, at + many);
  p := PByte(ABytes);
  PLongWord(p + 4)^ := NtoLE(LongWord(at + many - 8));
  Move(PAnsiChar('WAVEfmt ')^, p[8], 8);
  PLongWord(p + 16)^ := NtoLE(LongWord(Length(fmt)));
  Move(f^, p[20], Length(fmt));
  Move(PAnsiChar('data')^, p[at - 8], 4);
  PLongWord(p + at - 4)^ := NtoLE(LongWord(many));
  Result := many > 0;
end;

{ How long the tags in front of a sound are: ID3v2, with the zeros after it, and APE. Any
  kind of file may have them. }
function TagsBefore(const ABytes: RawByteString): Int64;
var
  p: PByte;
  size, at: Int64;
begin
  p := PByte(ABytes);
  size := Length(ABytes);
  Result := 0;
  repeat
    at := Result;
    if (at + 10 <= size) and CompareMem(p + at, PAnsiChar('ID3'), 3) and
       ((p[at + 6] or p[at + 7] or p[at + 8] or p[at + 9]) < $80) then
    begin
      Result := at + 10 + LongWord(p[at + 6]) shl 21 + LongWord(p[at + 7]) shl 14 +
                LongWord(p[at + 8]) shl 7 + p[at + 9];
      if p[at + 5] and $10 <> 0 then Result := Result + 10;
      while (Result < size) and (p[Result] = 0) do Inc(Result);
    end
    else if (at + 32 <= size) and CompareMem(p + at, PAnsiChar('APETAGEX'), 8) then
      Result := at + 32 + LEtoN(PLongWord(p + at + 12)^);
  until (Result = at) or (Result >= size);
end;

{ Are there four pieces of an MP3 near the beginning, all alike and each right after the
  other, or fewer and then the end? The reader is content with less, and plays a program or
  a picture as noise, as loud as it can be. }
function Mp3Begins(var ABytes: RawByteString): Boolean;
const
  RATES: array[0..2] of Integer = (44100, 48000, 32000);
  KILOBITS: array[0..4, 1..14] of Word =
    ((32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448),    // 1, layer 1
     (32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384),       // 1, layer 2
     (32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320),        // 1, layer 3
     (32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256),       // 2, layer 1
     (8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160));           // 2, layers 2 and 3
  LOOK = 65536;
  OFFSETS: array[0..3] of Integer = (32, 17, 9, 32);
var
  p: PByte;
  size, at, next: Int64;
  many: Integer;

  { What may follow so few pieces that they prove little: a tag, or, after two of them,
    zeros to the end. }
  function Over(APlace: Int64): Boolean;
  begin
    Result := (APlace + 3 <= size) and CompareMem(p + APlace, PAnsiChar('TAG'), 3) or
              (APlace + 8 <= size) and CompareMem(p + APlace, PAnsiChar('APETAGEX'), 8);
    if Result then Exit;
    if (many < 2) and (APlace < size) then Exit;
    while (APlace < size) and (p[APlace] = 0) do Inc(APlace);
    Result := APlace = size;
  end;

  { 0 = no piece begins there. }
  function Long(APlace: Int64): Integer;
  var
    layer, rate, bits, row: Integer;
    old: Boolean;
  begin
    Result := 0;
    if APlace + 4 > size then Exit;
    if (p[APlace] <> $FF) or (p[APlace + 1] and $E0 <> $E0) then Exit;
    layer := 4 - (p[APlace + 1] shr 1) and 3;
    bits := p[APlace + 2] shr 4;
    rate := (p[APlace + 2] shr 2) and 3;
    if (layer = 4) or (rate = 3) or (bits = 0) or (bits = 15) or
       ((p[APlace + 1] shr 3) and 3 = 1) then Exit;
    old := (p[APlace + 1] shr 3) and 3 = 3;                 // MPEG 1
    rate := RATES[rate];
    if not old then
      if (p[APlace + 1] shr 3) and 3 = 2 then rate := rate div 2 else rate := rate div 4;
    if old then row := layer - 1 else row := Min(4, layer + 2);
    bits := KILOBITS[row, bits] * 1000;
    if layer = 1 then Result := (12 * bits div rate + (p[APlace + 2] shr 1) and 1) * 4
    else
    begin
      if (layer = 3) and not old then Result := 72 else Result := 144;
      Result := Result * bits div rate + (p[APlace + 2] shr 1) and 1;
    end;
  end;

  { Are they pieces of one file: the same kind, the same rate? One may have a checksum and
    the next none. }
  function Alike(APlace, AOther: Int64): Boolean;
  begin
    Result := (Long(APlace) > 0) and ((p[APlace + 1] xor p[AOther + 1]) and $FE = 0) and
              ((p[APlace + 2] xor p[AOther + 2]) and $0C = 0);
  end;

  { How many pieces follow, as the first one of a file may say, and itself; it holds no
    sound. 0: this one is not of that kind, or does not say how many. }
  function Counted(APlace: Int64): Int64;
  var
    k: Integer;
    at_: Int64;
  begin
    Result := 0;
    for k := 0 to 7 do
    begin
      { Behind what a piece of its kind has first: 32, 17 or 9 bytes, and 2 of a checksum. }
      at_ := APlace + 4 + OFFSETS[k and 3] + (k shr 2) * 2;
      if at_ + 18 > size then Continue;
      if CompareMem(p + at_, PAnsiChar('Xing'), 4) or CompareMem(p + at_, PAnsiChar('Info'), 4) then
      begin
        if p[at_ + 7] and 1 = 1 then Result := BEtoN(PLongWord(p + at_ + 8)^);
      end
      else if CompareMem(p + at_, PAnsiChar('VBRI'), 4) then
        Result := BEtoN(PLongWord(p + at_ + 14)^);
      if Result > 0 then Exit(Result + 1);
    end;
  end;

  { A file that begins with its count, joined to another: the reader stops at that count, and
    what follows is never heard. If there are more pieces than it says, all counts are taken
    out. The end is answered. }
  function Uncounted(AFrom, ATill: Int64): Int64;
  var
    says, look: Int64;
    n, long_: Integer;
  begin
    Result := ATill;
    says := Counted(AFrom);
    if says = 0 then Exit;
    n := 0;
    look := AFrom;
    while (look < ATill) and (Long(look) > 0) do
    begin
      look := look + Long(look);
      Inc(n);
    end;
    if n <= says + 1 then Exit;
    Result := AFrom;
    look := AFrom;
    while (look < ATill) and (Long(look) > 0) do
    begin
      long_ := Min(Long(look), ATill - look);
      if Counted(look) = 0 then
      begin
        if Result <> look then Move(p[look], p[Result], long_);
        Result := Result + long_;
      end;
      look := look + long_;
    end;
  end;

  { Leaves the pieces of the sound, from AFrom on, and nothing between or after them: the
    reader hears a piece only when another follows it, or the end, and does not always find
    its way over what interrupts them. After something else, three in a row that are alike
    are sound again, and fewer are chance.

    Files are joined, and the reader goes on into a part of another rate; but it passes over
    a part of fewer than SURE pieces, or a little less, that another kind follows. Of two
    such neighbours the shorter is left out here, or a crumb would silence what is before it. }
  procedure OnlyPieces(AFrom: Int64);
  const
    SURE = 13;
  type
    TPart = record
      From, Till: Int64;
      Many: Integer;
      Joined: Boolean;                              // one with the part before it
    end;
  var
    part: array of TPart;
    count, i, k: Integer;
    look, one, last, into: Int64;
  begin
    part := nil;
    count := 0;
    look := AFrom;
    repeat
      if count = Length(part) then SetLength(part, count * 2 + 8);
      with part[count] do
      begin
        From := look;
        Many := 0;
        last := look;
        while Alike(look, From) and (look + Long(look) <= size) do
        begin
          last := look;
          look := look + Long(look);
          Inc(Many);
        end;
        Till := look;
        Joined := False;
        { A file cut in the middle of a piece and joined to the next: that piece says it is
          longer than it is, and the next file begins inside it. }
        if (Many > 0) and (look < size) then look := last + 1;
      end;
      Inc(count);
      while look <= size - 4 do
      begin
        if p[look] = $FF then
        begin
          one := look + Long(look);
          if Alike(look, look) and Alike(one, look) and Alike(one + Long(one), look) then Break;
        end;
        Inc(look);
      end;
      if (look <= size - 4) and (look < part[count - 1].Till) then
      begin
        part[count - 1].Till := last;
        Dec(part[count - 1].Many);
      end;
    until look > size - 4;
    { k is the last part that stays. }
    k := 0;
    for i := 1 to count - 1 do
    begin
      if Alike(part[i].From, part[k].From) then
      begin
        part[i].Many := Min(SURE, part[i].Many) + Min(SURE, part[k].Many);
        part[i].Joined := True;
      end
      else if (part[k].Many < SURE) and (part[i].Many < part[k].Many) then
        Continue
      else if part[k].Many < SURE then
      begin
        while part[k].Joined do Dec(k);
        Dec(k);
      end;
      Inc(k);
      part[k] := part[i];
      if (k > 0) and not part[k].Joined and Alike(part[k].From, part[k - 1].From) then
      begin
        part[k].Many := Min(SURE, part[k].Many) + Min(SURE, part[k - 1].Many);
        part[k].Joined := True;
      end;
    end;
    into := AFrom;
    for i := 0 to k do
    begin
      if into <> part[i].From then Move(p[part[i].From], p[into], part[i].Till - part[i].From);
      into := into + part[i].Till - part[i].From;
    end;
    into := Uncounted(AFrom, into);
    SetLength(ABytes, p - PByte(ABytes) + into);
  end;

begin
  Result := True;
  UniqueString(ABytes);
  p := PByte(ABytes);
  size := Length(ABytes);
  { Nothing but zeros may stand before it at any length. }
  at := 0;
  while (at < size) and (p[at] = 0) do Inc(at);
  size := size - at;
  p := p + at;
  at := 0;
  while at < Min(size, LOOK) do
  begin
    next := at;
    many := 0;
    while (many < 4) and Alike(next, at) do
    begin
      next := next + Long(next);
      Inc(many);
    end;
    if (many = 4) or ((many > 0) and (next <= size) and Over(next)) or ((many > 1) and (next > size)) then
    begin
      OnlyPieces(at);
      Exit;
    end;
    Inc(at);
  end;
  Result := False;
end;

{ Does it begin to sound, and with which reader? The bytes are left as the reader gets
  them, and AOptions name it: a file is never read as another kind than the one looked at.
  ALoops: for a thousandth of a second at least. The mixer starts a loop over until it has
  what it was asked for, and from a shorter one it may never have it. }
function Sounds(var ABytes: RawByteString; AOptions: LongWord; out ALoops: Boolean): Boolean;
const
  MOST_RATE = 768000;
  { Ours, and what a system's own SDL3_mixer may have in its place. }
  READERS: array[0..3, 0..1] of PAnsiChar =
    (('WAV', 'WAV'), ('STBVORBIS', 'VORBIS'), ('DRFLAC', 'FLAC'), ('DRMP3', 'MPG123'));
var
  kind: RawByteString;
  reader, i: Integer;
  mp3: Boolean;
  decoder: Pointer;
  spec: TSdlAudioSpec;
  buffer: array of Byte;
  got: LongInt;
  before, enough, have: Int64;
begin
  Result := False;
  ALoops := False;
  before := TagsBefore(ABytes);
  if before > 0 then Delete(ABytes, 1, before);
  if Length(ABytes) < 12 then Exit;
  kind := Copy(ABytes, 1, 4);
  { An MP3 has no beginning of its own: it may be cut anywhere, and its reader looks for
    the first piece that is whole. }
  reader := 3;
  if kind = 'OggS' then
  begin
    reader := 1;
    if not OggWhole(ABytes) then Exit;
  end
  else if kind = 'RIFF' then
  begin
    if not WavSound(ABytes, mp3) then Exit;
    if not mp3 then reader := 0;
  end
  else if kind = 'fLaC' then reader := 2;
  if (reader = 3) and not Mp3Begins(ABytes) then Exit;
  decoder := nil;
  for i := 0 to 1 do
    if decoder = nil then
    begin
      SDL_SetStringProperty(AOptions, 'SDL_mixer.audio.decoder', READERS[reader, i]);
      decoder := MIX_CreateAudioDecoder_IO(SDL_IOFromConstMem(@ABytes[1], Length(ABytes)), True, AOptions);
    end;
  if decoder = nil then Exit;
  try
    if not MIX_GetAudioDecoderFormat(decoder, @spec) or (spec.channels < 1) or (spec.freq < 1) then Exit;
    { The low byte of a format is its bits. }
    enough := Max(2, spec.freq div 1000) * Int64(spec.channels) * ((LongWord(spec.format) and $FF) div 8);
    have := 0;
    buffer := nil;
    SetLength(buffer, 65536 * Max(1, spec.channels div 1024));
    repeat
      got := MIX_DecodeAudio(decoder, @buffer[0], Length(buffer), @spec);
      if got > 0 then have := have + got;
    until (got <= 0) or (have >= enough) or (spec.freq > MOST_RATE);
    Result := have > 0;
    ALoops := (have >= enough) and (spec.freq <= MOST_RATE);
  finally
    MIX_DestroyAudioDecoder(decoder);
  end;
end;

{ A file into something that can be played. nil = game_error() or E. }
function LoadAudio(const AWhat, AName: String; out ABytes: Int64; out ALoops: Boolean;
                   var E: TPhosphorError): PMixAudio;
var
  bytes: RawByteString;
  options: LongWord;
  traps: TSdlTraps;
begin
  Result := nil;
  ABytes := 0;
  ALoops := False;
  if not MixerReady(AWhat) then Exit;
  if not GameLoadBytes(AWhat, AName, bytes, E) then Exit;
  if not BudgetLinearOk(AWhat, Length(bytes), MILLI_PER_BYTE, E) then Exit;
  if bytes <> '' then
  begin
    traps := SdlEnter();
    try
      { Kept as the file has it and decoded while it plays: ten minutes of MP3 unpacked
        are 200 MB. A file's own loops are left out: `again` says whether it is played
        again. Its tags too: whoever takes them off decides what the rest is. }
      options := SDL_CreateProperties();
      SDL_SetBooleanProperty(options, 'SDL_mixer.audio.load.ignore_loops', True);
      SDL_SetBooleanProperty(options, 'SDL_mixer.audio.load.skip_metadata_tags', True);
      if Sounds(bytes, options, ALoops) then
      begin
        SDL_SetPointerProperty(options, 'SDL_mixer.audio.load.preferred_mixer', GMixer);
        SDL_SetPointerProperty(options, 'SDL_mixer.audio.load.iostream', SDL_IOFromConstMem(@bytes[1], Length(bytes)));
        SDL_SetBooleanProperty(options, 'SDL_mixer.audio.load.closeio', True);
        Result := MIX_LoadAudioWithProperties(options);
      end;
      SDL_DestroyProperties(options);
    finally
      SdlLeave(traps);
    end;
  end;
  if Result = nil then
  begin
    GameFail(GAME_ERR_CONTENT, AWhat + ': "' + GamePathOf(AName) + '" is not a sound this program can read');
    Exit;
  end;
  ABytes := Length(bytes);
  GameLedgerAdd(ABytes);
end;

{ No voice is left saying ASound; its track is free for another. }
procedure Hush(ASound: TGameSound);
var
  i: Integer;
begin
  for i := 0 to High(GVoices) do
    if GVoices[i].Sound = ASound then
    begin
      MIX_DestroyTrack(GVoices[i].Track);
      GVoices[i].Track := nil;
      GVoices[i].Sound := nil;
    end;
end;

destructor TGameSound.Destroy;
var
  i: Integer;
  traps: TSdlTraps;
begin
  if Audio <> nil then
  begin
    traps := SdlEnter();
    try
      Hush(Self);
      MIX_DestroyAudio(Audio);
    finally
      SdlLeave(traps);
    end;
    for i := 0 to High(GSounds) do
      if GSounds[i] = Self then
      begin
        GSounds[i] := GSounds[High(GSounds)];
        SetLength(GSounds, Length(GSounds) - 1);
        Break;
      end;
  end;
  GameLedgerAdd(-Bytes);
  inherited Destroy;
end;

procedure DropTune(var M: TMusic);
begin
  if M.Track <> nil then MIX_DestroyTrack(M.Track);
  if M.Audio <> nil then MIX_DestroyAudio(M.Audio);
  GameLedgerAdd(-M.Bytes);
  M := Default(TMusic);
end;

procedure DropMusic;
begin
  DropTune(GMusic);
  GMusicPath := '';
end;

function Heard(const M: TMusic): Boolean;
begin
  Result := (M.Track <> nil) and MIX_TrackPlaying(M.Track) and not MIX_TrackPaused(M.Track);
end;

procedure SetLoudness(const M: TMusic);
begin
  if M.Track <> nil then MIX_SetTrackGain(M.Track, GMusicVolume / 100 * M.Level);
end;

{ It fades from what is heard of it now, and is over in ASeconds, or sooner when it was
  ending already. One that is silent has nothing to fade. }
procedure FadeTune(var M: TMusic; ASeconds: Double);
var
  frames, left: Int64;
begin
  if M.Track = nil then Exit;
  frames := 0;
  if (ASeconds > 0) and Heard(M) then
    frames := MIX_TrackMSToFrames(M.Track, Round(ASeconds * 1000));
  if frames <= 0 then begin DropTune(M); Exit; end;
  left := MIX_GetTrackFadeFrames(M.Track);           // below 0 when it goes down
  if M.Ending and (-left <= frames) then Exit;
  if (left <> 0) and (M.Fade > 0) then
    if left < 0 then M.Level := M.Level * EnsureRange(-left / M.Fade, 0.0, 1.0)
    else M.Level := M.Level * EnsureRange(1 - left / M.Fade, 0.0, 1.0);
  SetLoudness(M);
  if MIX_StopTrack(M.Track, frames) then
  begin
    M.Fade := frames;
    M.Ending := True;
  end
  else DropTune(M);
end;

{ The music gives its place to another, and is heard while it fades. }
procedure MusicMakesRoom(ASeconds: Double);
begin
  FadeTune(GMusic, ASeconds);
  if (GMusic.Track <> nil) or (ASeconds <= 0) then
  begin
    DropTune(GOldMusic);
    GOldMusic := GMusic;
    GMusic := Default(TMusic);
  end;
  DropMusic();
end;

{ The game is closing. By game_close@, AFree: its sounds are handles, and go. When the
  engine frees every handle at the end of a run, each sound is freed by itself and only
  has to know that there is no mixer now. }
procedure Closing(AFree: Boolean);
var
  i: Integer;
  traps: TSdlTraps;
begin
  if AFree then
  begin
    for i := High(GSounds) downto 0 do FreeHandle(GSounds[i].Hnd);
    Exit;
  end;
  GMusicVolume := 100;
  GVolume := 100;
  GameHeardLeft := 0;
  GameHeardRight := 0;
  if GMixer = nil then Exit;
  traps := SdlEnter();
  try
    for i := 0 to High(GSounds) do
    begin
      Hush(GSounds[i]);
      MIX_DestroyAudio(GSounds[i].Audio);
      GSounds[i].Audio := nil;
    end;
    GSounds := nil;
    DropMusic();
    DropTune(GOldMusic);
    MIX_DestroyMixer(GMixer);           // and its tracks
    MIX_Quit();
  finally
    SdlLeave(traps);
  end;
  GMixer := nil;
  GVoices := nil;
end;

{ What would have been heard in ASeconds, when nobody can. }
procedure Stepped(ASeconds: Double);
var
  buffer: array of Single;
  frames, i, first: Integer;
begin
  if GMixer = nil then Exit;
  if GMusic.Ending and not MIX_TrackPlaying(GMusic.Track) and not MIX_TrackPaused(GMusic.Track) then
    DropMusic();
  if (GOldMusic.Track <> nil) and not MIX_TrackPlaying(GOldMusic.Track) and
     not MIX_TrackPaused(GOldMusic.Track) then
    DropTune(GOldMusic);
  if not GSilent then Exit;
  frames := Round(ASeconds * RATE);     // a step is 0.1 s at most
  GameHeardLeft := 0;
  GameHeardRight := 0;
  GameHeardFor := 0;
  first := -1;
  if frames < 1 then Exit;
  buffer := nil;
  SetLength(buffer, frames * 2);
  if MIX_Generate(GMixer, @buffer[0], frames * 2 * SizeOf(Single)) < 0 then Exit;
  for i := 0 to frames - 1 do
  begin
    GameHeardLeft := Max(GameHeardLeft, Abs(buffer[i * 2]));
    GameHeardRight := Max(GameHeardRight, Abs(buffer[i * 2 + 1]));
    if Abs(buffer[i * 2]) > 0.01 then
    begin
      if first < 0 then first := i;
      GameHeardFor := (i - first + 1) / RATE;
    end;
  end;
end;

// --- arguments ---------------------------------------------------------------

function Between(const AWhat, AName: String; const V: TValue; ALow, AHigh: Integer;
                 out ANum: Double; var E: TPhosphorError): Boolean;
begin
  ANum := AsDouble(V);
  Result := not IsNan(ANum) and (ANum >= ALow) and (ANum <= AHigh);
  if not Result then
    E := MakeError(peRuntime, Format('%s: %s must be between %d and %d', [AWhat, AName, ALow, AHigh]));
end;

function SoundOf(const AWhat: String; const V: TValue; out ASound: TGameSound): Boolean;
var
  o: TObject;
begin
  o := HandleObj(V.Hnd);
  Result := (o is TGameSound) and (TGameSound(o).Audio <> nil);
  if Result then ASound := TGameSound(o)
  else
  begin
    ASound := nil;
    GameNoSuch(V, AWhat + ': this is not a sound of an open game');
  end;
end;

// --- sounds ------------------------------------------------------------------

function f_sound(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TGameSound;
  audio: PMixAudio;
  bytes: Int64;
  mayloop: Boolean;
begin
  E := NoError();
  Result := GameNothing();
  if not GameHandleOk('sound@', A[0]) then Exit;
  audio := LoadAudio('sound@', A[1].Str, bytes, mayloop, E);
  if audio = nil then Exit;
  s := TGameSound.Create;
  s.Audio := audio;
  s.Bytes := bytes;
  SetLength(GSounds, Length(GSounds) + 1);
  GSounds[High(GSounds)] := s;
  s.Hnd := RegisterHandle(s);
  Result := ValHandle(s.Hnd);
end;

function f_soundfree(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TGameSound;
begin
  E := NoError();
  Result := GameNothing();
  if not SoundOf('sound_free@', A[0], s) then Exit;
  FreeHandle(s.Hnd);
  Result := ValHandle(0);
end;

{ A place with a new track: one whose sound ended, another, or that of the one that began
  first. -1 when there is none to be had. }
function FreeVoice: Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(GVoices) do
  begin
    if (GVoices[i].Track = nil) or not MIX_TrackPlaying(GVoices[i].Track) then begin Result := i; Break; end;
    if (Result < 0) or (GVoices[i].Started < GVoices[Result].Started) then Result := i;
    if (i = High(GVoices)) and (Length(GVoices) < MOST_VOICES) then Result := -1;
  end;
  if Result < 0 then
  begin
    Result := Length(GVoices);
    SetLength(GVoices, Result + 1);
  end;
  with GVoices[Result] do
  begin
    if Track <> nil then MIX_DestroyTrack(Track);
    Sound := nil;
    Track := MIX_CreateTrack(GMixer);
    if Track = nil then Result := -1;
  end;
end;

function f_soundplay(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'sound_play@';
var
  s: TGameSound;
  volume, pan: Double;
  sides: TMixStereoGains;
  v: Integer;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  volume := 100;
  pan := 0;
  if Length(A) > 1 then
    if not Between(WHAT, 'the volume', A[1], 0, 100, volume, E) or
       not Between(WHAT, 'the side', A[2], -100, 100, pan, E) then Exit;
  if not SoundOf(WHAT, A[0], s) then Exit;
  traps := SdlEnter();
  try
    v := FreeVoice();
    if v < 0 then begin MixFailed(WHAT); Exit; end;
    GVoices[v].Sound := s;
    Inc(GStarts);
    GVoices[v].Started := GStarts;
    sides.left := Min(1.0, 1 - pan / 100);
    sides.right := Min(1.0, 1 + pan / 100);
    if not MIX_SetTrackAudio(GVoices[v].Track, s.Audio) or
       not MIX_SetTrackGain(GVoices[v].Track, volume / 100) or
       not MIX_SetTrackStereo(GVoices[v].Track, @sides) or
       not MIX_PlayTrack(GVoices[v].Track, 0) then MixFailed(WHAT);
  finally
    SdlLeave(traps);
  end;
end;

function f_soundstop(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TGameSound;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SoundOf('sound_stop@', A[0], s) then Exit;
  traps := SdlEnter();
  Hush(s);
  SdlLeave(traps);
end;

function f_soundplaying(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TGameSound;
  i: Integer;
begin
  E := NoError();
  Result := ValBool(False);
  if not SoundOf('sound_playing?', A[0], s) then Exit;
  for i := 0 to High(GVoices) do
    if (GVoices[i].Sound = s) and (GVoices[i].Track <> nil) and MIX_TrackPlaying(GVoices[i].Track) then Exit(ValBool(True));
end;

// --- music -------------------------------------------------------------------

function f_musicplay(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'music_play@';
var
  path: String;
  audio: PMixAudio;
  bytes: Int64;
  loops: Integer;
  mayloop: Boolean;
  track: PMixTrack;
  options: LongWord;
  seconds: Double;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  seconds := 0;
  if (Length(A) > 3) and not Between(WHAT, 'the seconds', A[3], 0, LONGEST_FADE, seconds, E) then Exit;
  if not GameHandleOk(WHAT, A[0]) then Exit;
  loops := 0;
  if GameArgOn(A[2]) then loops := -1;
  path := GamePathOf(A[1].Str);
  if not BudgetLinearOk(WHAT, Length(path), BudgetMilliCopy, E) then Exit;
  { Asked again for what it is playing, it goes on, as sprite_play@ does. }
  if (GMusic.Track <> nil) and (GMusicPath = path) and not GMusic.Ending and
     (MIX_TrackPlaying(GMusic.Track) or MIX_TrackPaused(GMusic.Track)) then
  begin
    if GMusicLoops then MIX_SetTrackLoops(GMusic.Track, loops);
    Exit;
  end;
  audio := LoadAudio(WHAT, A[1].Str, bytes, mayloop, E);
  if audio = nil then Exit;                       // what was playing plays on
  if not mayloop then loops := 0;
  traps := SdlEnter();
  try
    options := SDL_CreateProperties();
    SDL_SetNumberProperty(options, 'SDL_mixer.play.loops', loops);
    if seconds > 0 then
      SDL_SetNumberProperty(options, 'SDL_mixer.play.fade_in_milliseconds', Round(seconds * 1000));
    track := MIX_CreateTrack(GMixer);
    if (track = nil) or not MIX_SetTrackAudio(track, audio) or
       not MIX_SetTrackGain(track, GMusicVolume / 100) or
       not MIX_PlayTrack(track, options) then
    begin
      MixFailed(WHAT);                            // and what was playing plays on
      if track <> nil then MIX_DestroyTrack(track);
      MIX_DestroyAudio(audio);
      GameLedgerAdd(-bytes);
    end
    else
    begin
      MusicMakesRoom(seconds);
      GMusic.Track := track;
      GMusic.Audio := audio;
      GMusic.Bytes := bytes;
      GMusic.Level := 1;
      if seconds > 0 then GMusic.Fade := MIX_TrackMSToFrames(track, Round(seconds * 1000));
      GMusicPath := path;
      GMusicLoops := mayloop;
    end;
    SDL_DestroyProperties(options);
  finally
    SdlLeave(traps);
  end;
end;

function f_musicstop(const A: array of TValue; out E: TPhosphorError): TValue;
var
  seconds: Double;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  seconds := 0;
  if (Length(A) > 1) and
     not Between('music_stop@', 'the seconds', A[1], 0, LONGEST_FADE, seconds, E) then Exit;
  if not GameHandleOk('music_stop@', A[0]) then Exit;
  if (GMusic.Track = nil) and (GOldMusic.Track = nil) then Exit;
  traps := SdlEnter();
  FadeTune(GOldMusic, seconds);
  FadeTune(GMusic, seconds);
  SdlLeave(traps);
end;

function f_musicpause(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameHandleOk('music_pause@', A[0]) then Exit;
  if GOldMusic.Track <> nil then
    if GameArgOn(A[1]) then MIX_PauseTrack(GOldMusic.Track) else MIX_ResumeTrack(GOldMusic.Track);
  if GMusic.Track = nil then Exit;
  if GameArgOn(A[1]) then MIX_PauseTrack(GMusic.Track) else MIX_ResumeTrack(GMusic.Track);
end;

function f_musicplaying(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValBool(False);
  if not GameHandleOk('music_playing?', A[0]) then Exit;
  Result := ValBool(Heard(GMusic) or Heard(GOldMusic));
end;

function f_musicvolume(const A: array of TValue; out E: TPhosphorError): TValue;
var
  n: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not Between('music_volume@', 'the volume', A[1], 0, 100, n, E) then Exit;
  if not GameHandleOk('music_volume@', A[0]) then Exit;
  GMusicVolume := n;
  SetLoudness(GMusic);
  SetLoudness(GOldMusic);
end;

function f_gamevolume(const A: array of TValue; out E: TPhosphorError): TValue;
var
  n: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not Between('game_volume@', 'the volume', A[1], 0, 100, n, E) then Exit;
  if not GameHandleOk('game_volume@', A[0]) then Exit;
  GVolume := n;
  if GMixer <> nil then MIX_SetMixerGain(GMixer, n / 100);
end;

procedure RegisterGameAudioFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('sound@:@$', @f_sound);
  Reg.Add('sound_free@:@', @f_soundfree);
  Reg.Add('sound_play@:@', @f_soundplay);
  Reg.Add('sound_play@:@nn', @f_soundplay);
  Reg.Add('sound_stop@:@', @f_soundstop);
  Reg.Add('sound_playing?:@', @f_soundplaying);
  Reg.Add('music_play@:@$n', @f_musicplay);
  Reg.Add('music_play@:@$?', @f_musicplay);
  Reg.Add('music_play@:@$nn', @f_musicplay);
  Reg.Add('music_play@:@$?n', @f_musicplay);
  Reg.Add('music_stop@:@', @f_musicstop);
  Reg.Add('music_stop@:@n', @f_musicstop);
  Reg.Add('music_pause@:@n', @f_musicpause);
  Reg.Add('music_pause@:@?', @f_musicpause);
  Reg.Add('music_playing?:@', @f_musicplaying);
  Reg.Add('music_volume@:@n', @f_musicvolume);
  Reg.Add('game_volume@:@n', @f_gamevolume);
end;

initialization
  GameClosing := @Closing;
  GameStepped := @Stepped;
end.
