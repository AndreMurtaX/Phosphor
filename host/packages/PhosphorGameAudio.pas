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

type
  TGameSound = class
    Hnd: Int64;
    Audio: PMixAudio;             // nil once its game is gone
    Bytes: Int64;
    destructor Destroy; override;
  end;

  TVoice = record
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

{ A file into something that can be played. nil = game_error() or E. }
function LoadAudio(const AWhat, AName: String; out ABytes: Int64;
                   var E: TPhosphorError): PMixAudio;
var
  bytes: RawByteString;
  traps: TSdlTraps;
begin
  Result := nil;
  ABytes := 0;
  if not MixerReady(AWhat) then Exit;
  if not GameLoadBytes(AWhat, AName, bytes, E) then Exit;
  if bytes <> '' then
  begin
    traps := SdlEnter();
    try
      { Kept as the file has it and decoded while it plays: ten minutes of MP3 unpacked
        are 200 MB. }
      Result := MIX_LoadAudio_IO(GMixer, SDL_IOFromConstMem(@bytes[1], Length(bytes)), False, True);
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
      MIX_StopTrack(GVoices[i].Track, 0);
      MIX_SetTrackAudio(GVoices[i].Track, nil);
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
  if GMusic <> nil then
  begin
    MIX_StopTrack(GMusic, 0);
    MIX_SetTrackAudio(GMusic, nil);
  end;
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
  if Result then begin ASound := TGameSound(o); GameFound(); end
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
begin
  E := NoError();
  Result := ValHandle(0);
  if not GameHandleOk('sound@', A[0]) then Exit;
  audio := LoadAudio('sound@', A[1].Str, bytes, E);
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
  Result := ValHandle(0);
  if SoundOf('sound_free@', A[0], s) then FreeHandle(s.Hnd);
end;

{ A track nobody hears: one that ended, a new one, or the one that began first. }
function FreeVoice: Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(GVoices) do
  begin
    if not MIX_TrackPlaying(GVoices[i].Track) then Exit(i);
    if (Result < 0) or (GVoices[i].Started < GVoices[Result].Started) then Result := i;
  end;
  if Length(GVoices) = MOST_VOICES then Exit;
  i := Length(GVoices);
  SetLength(GVoices, i + 1);
  GVoices[i].Track := MIX_CreateTrack(GMixer);
  GVoices[i].Sound := nil;
  if GVoices[i].Track <> nil then Exit(i);
  SetLength(GVoices, i);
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
  Result := A[0];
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
    MIX_StopTrack(GVoices[v].Track, 0);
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
  Result := A[0];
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
    if (GVoices[i].Sound = s) and MIX_TrackPlaying(GVoices[i].Track) then Exit(ValBool(True));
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
  options: LongWord;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := A[0];
  if not GameHandleOk(WHAT, A[0]) then Exit;
  loops := 0;
  if GameArgOn(A[2]) then loops := -1;
  path := GamePathOf(A[1].Str);
  if not BudgetLinearOk(WHAT, Length(path), BudgetMilliCopy, E) then Exit;
  { Asked again for what it is playing, it goes on, as sprite_play@ does. }
  if (GMusicPath = path) and (path <> '') and
     (MIX_TrackPlaying(GMusic) or MIX_TrackPaused(GMusic)) then
  begin
    MIX_SetTrackLoops(GMusic, loops);
    Exit;
  end;
  audio := LoadAudio(WHAT, A[1].Str, bytes, E);
  if audio = nil then Exit;                       // what was playing plays on
  traps := SdlEnter();
  try
    DropMusic();
    GMusicAudio := audio;
    GMusicBytes := bytes;
    GMusicPath := path;
    if GMusic = nil then GMusic := MIX_CreateTrack(GMixer);
    options := SDL_CreateProperties();
    SDL_SetNumberProperty(options, 'SDL_mixer.play.loops', loops);
    if (GMusic = nil) or not MIX_SetTrackAudio(GMusic, audio) or
       not MIX_SetTrackGain(GMusic, GMusicVolume / 100) or
       not MIX_PlayTrack(GMusic, options) then
    begin
      MixFailed(WHAT);
      DropMusic();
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
  Result := A[0];
  if not GameHandleOk('music_stop@', A[0]) then Exit;
  if GMusic = nil then Exit;
  traps := SdlEnter();
  DropMusic();
  SdlLeave(traps);
end;

function f_musicpause(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := A[0];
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
  Result := A[0];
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
  Result := A[0];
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
