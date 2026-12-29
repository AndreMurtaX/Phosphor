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

procedure RegisterGameAudioFuncs(Reg: TPhosphorRegistry);

implementation

const
  RATE = 48000;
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

var
  GMixer: PMixMixer = nil;
  GSilent: Boolean = False;       // GMixer mixes into memory
  GVoices: array of TVoice;
  GStarts: Int64 = 0;
  GSounds: array of TGameSound;
  GMusic: PMixTrack = nil;
  GMusicAudio: PMixAudio = nil;
  GMusicPath: String = '';
  GMusicBytes: Int64 = 0;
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
function OggWhole(const ABytes: RawByteString): Boolean;
var
  p: PByte;
  size, at, long, i: Int64;
  j, k: Integer;
  sum: LongWord;
begin
  if GCrc[1] = 0 then
    for j := 0 to 255 do
    begin
      sum := LongWord(j) shl 24;
      for k := 1 to 8 do
        if sum and $80000000 <> 0 then sum := (sum shl 1) xor $04C11DB7 else sum := sum shl 1;
      GCrc[j] := sum;
    end;
  Result := False;
  p := PByte(ABytes);
  size := Length(ABytes);
  at := 0;
  repeat
    if (at + 27 > size) or (p[at] <> Ord('O')) or (p[at + 1] <> Ord('g')) or
       (p[at + 2] <> Ord('g')) or (p[at + 3] <> Ord('S')) then Exit;
    long := 27 + p[at + 26];
    if at + long > size then Exit;
    for j := 0 to p[at + 26] - 1 do long := long + p[at + 27 + j];
    if at + long > size then Exit;
    sum := 0;
    for i := 0 to long - 1 do
      if (i >= 22) and (i <= 25) then sum := (sum shl 8) xor GCrc[sum shr 24]
      else sum := (sum shl 8) xor GCrc[(sum shr 24) xor p[at + i]];
    if sum <> LongWord(p[at + 22]) or LongWord(p[at + 23]) shl 8 or
              LongWord(p[at + 24]) shl 16 or LongWord(p[at + 25]) shl 24 then Exit;
    Result := p[at + 5] and 4 <> 0;                 // the last page of its stream
    at := at + long;
  until at = size;
end;

{ A WAV that says it has no channels, or no samples a second, is divided by them. The
  reader keeps the channels in a byte. }
function WavSound(const ABytes: RawByteString): Boolean;
var
  p: PByte;
  size, at, long: Int64;
begin
  Result := True;
  p := PByte(ABytes);
  size := Length(ABytes);
  at := 12;
  while at + 8 <= size do
  begin
    long := LEtoN(PLongWord(p + at + 4)^);
    if long = 0 then Break;                         // the reader stops there too
    if (p[at] = Ord('f')) and (p[at + 1] = Ord('m')) and (p[at + 2] = Ord('t')) and (p[at + 3] = Ord(' ')) then
    begin
      if (long < 16) or (at + 24 > size) then Exit(False);
      { The compressed kinds are read on past the sixteen. }
      if not (LEtoN(PWord(p + at + 8)^) in [1, 3]) and (long < 18) then Exit(False);
      if (LEtoN(PWord(p + at + 10)^) and $FF = 0) or (LEtoN(PLongWord(p + at + 12)^) = 0) or
         (LEtoN(PWord(p + at + 20)^) = 0) or (LEtoN(PWord(p + at + 22)^) = 0) then Exit(False);
    end;
    at := at + 8 + long + long and 1;
  end;
end;

{ Does it begin to sound? ALoops: for a thousandth of a second at least. The mixer starts a
  loop over until it has what it was asked for, and from a shorter one it may never have it. }
function Sounds(const ABytes: RawByteString; AOptions: LongWord; out ALoops: Boolean): Boolean;
const
  MOST_RATE = 768000;
var
  kind: RawByteString;
  decoder: Pointer;
  spec: TSdlAudioSpec;
  buffer: array of Byte;
  got: LongInt;
  enough, have: Int64;
begin
  Result := False;
  ALoops := False;
  if Length(ABytes) < 12 then Exit;
  { The library has readers for more kinds than the four that are promised, and nobody has
    tried those here. An MP3 begins with its tags or with eleven bits set. }
  kind := Copy(ABytes, 1, 4);
  if kind = 'OggS' then begin if not OggWhole(ABytes) then Exit; end
  else if kind = 'RIFF' then begin if not WavSound(ABytes) then Exit; end
  else if (kind <> 'fLaC') and (Copy(kind, 1, 3) <> 'ID3') and
          ((Ord(kind[1]) <> $FF) or (Ord(kind[2]) and $E0 <> $E0)) then Exit;
  decoder := MIX_CreateAudioDecoder_IO(SDL_IOFromConstMem(@ABytes[1], Length(ABytes)), True, AOptions);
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
        again, and the reader trusts the length of a WAV's list of them. }
      options := SDL_CreateProperties();
      SDL_SetBooleanProperty(options, 'SDL_mixer.audio.load.ignore_loops', True);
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

procedure DropMusic;
begin
  if GMusic <> nil then MIX_DestroyTrack(GMusic);
  GMusic := nil;
  if GMusicAudio <> nil then MIX_DestroyAudio(GMusicAudio);
  GMusicAudio := nil;
  GMusicPath := '';
  GameLedgerAdd(-GMusicBytes);
  GMusicBytes := 0;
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
    MIX_DestroyMixer(GMixer);           // and its tracks
    MIX_Quit();
  finally
    SdlLeave(traps);
  end;
  GMixer := nil;
  GMusic := nil;
  GVoices := nil;
end;

{ What would have been heard in ASeconds, when nobody can. }
procedure Stepped(ASeconds: Double);
var
  buffer: array of Single;
  frames, i: Integer;
begin
  if not GSilent or (GMixer = nil) then Exit;
  frames := Round(ASeconds * RATE);     // a step is 0.1 s at most
  GameHeardLeft := 0;
  GameHeardRight := 0;
  if frames < 1 then Exit;
  buffer := nil;
  SetLength(buffer, frames * 2);
  if MIX_Generate(GMixer, @buffer[0], frames * 2 * SizeOf(Single)) < 0 then Exit;
  for i := 0 to frames - 1 do
  begin
    GameHeardLeft := Max(GameHeardLeft, Abs(buffer[i * 2]));
    GameHeardRight := Max(GameHeardRight, Abs(buffer[i * 2 + 1]));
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
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameHandleOk(WHAT, A[0]) then Exit;
  loops := 0;
  if GameArgOn(A[2]) then loops := -1;
  path := GamePathOf(A[1].Str);
  if not BudgetLinearOk(WHAT, Length(path), BudgetMilliCopy, E) then Exit;
  { Asked again for what it is playing, it goes on, as sprite_play@ does. }
  if (GMusic <> nil) and (GMusicPath = path) and
     (MIX_TrackPlaying(GMusic) or MIX_TrackPaused(GMusic)) then
  begin
    if GMusicLoops then MIX_SetTrackLoops(GMusic, loops);
    Exit;
  end;
  audio := LoadAudio(WHAT, A[1].Str, bytes, mayloop, E);
  if audio = nil then Exit;                       // what was playing plays on
  if not mayloop then loops := 0;
  traps := SdlEnter();
  try
    options := SDL_CreateProperties();
    SDL_SetNumberProperty(options, 'SDL_mixer.play.loops', loops);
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
      DropMusic();
      GMusic := track;
      GMusicAudio := audio;
      GMusicBytes := bytes;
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
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameHandleOk('music_stop@', A[0]) then Exit;
  if GMusic = nil then Exit;
  traps := SdlEnter();
  DropMusic();
  SdlLeave(traps);
end;

function f_musicpause(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameHandleOk('music_pause@', A[0]) then Exit;
  if GMusic = nil then Exit;
  if GameArgOn(A[1]) then MIX_PauseTrack(GMusic) else MIX_ResumeTrack(GMusic);
end;

function f_musicplaying(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValBool(False);
  if not GameHandleOk('music_playing?', A[0]) then Exit;
  Result := ValBool((GMusic <> nil) and MIX_TrackPlaying(GMusic) and not MIX_TrackPaused(GMusic));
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
  if GMusic <> nil then MIX_SetTrackGain(GMusic, n / 100);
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
  Reg.Add('music_stop@:@', @f_musicstop);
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
