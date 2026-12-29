{******************************************************************************
  Phosphor BASIC -- the part of SDL3, SDL3_ttf and SDL3_mixer that games call

  MIT License. Copyright (c) 2026 Andre Murta.

  Declarations only, written from SDL's public headers (SDL 3.4, SDL_ttf 3.2,
  SDL_mixer 3.2, zlib licence, see THIRD-PARTY.md): the calls we use and no others. Nothing here is
  linked. SdlLoad looks for the library when a program first asks for a game, beside
  the program first and then where the system keeps libraries, so a host with this
  unit in it starts on a machine that never heard of SDL.

  EVERY CALL IS MADE BETWEEN SdlEnter AND SdlLeave. Graphics drivers divide by zero
  and overflow as a matter of course, and Free Pascal has those traps armed.
******************************************************************************}
unit PhosphorSdl;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Math, dynlibs;

const
  SDL_INIT_VIDEO   = $00000020;
  SDL_INIT_GAMEPAD = $00002000;

  SDL_WINDOW_RESIZABLE = QWord($20);

  SDL_PIXELFORMAT_RGBA32 = LongWord($16762004);    // R first in memory (ABGR8888)
  SDL_TEXTUREACCESS_STATIC = 0;
  SDL_TEXTUREACCESS_TARGET = 2;
  SDL_SCALEMODE_NEAREST = 0;
  SDL_SCALEMODE_LINEAR  = 1;
  SDL_BLENDMODE_NONE = 0;
  SDL_BLENDMODE_BLEND = 1;
  SDL_BLENDMODE_MUL = 8;
  SDL_BLENDMODE_BLEND_PREMULTIPLIED = $10;
  SDL_BLENDMODE_ADD_PREMULTIPLIED = $20;
  SDL_LOGICAL_PRESENTATION_LETTERBOX = 2;
  SDL_FLIP_HORIZONTAL = 1;
  SDL_FLIP_VERTICAL   = 2;

  SDL_EVENT_QUIT                   = $100;
  SDL_EVENT_WINDOW_FOCUS_LOST      = $20F;
  SDL_EVENT_WINDOW_CLOSE_REQUESTED = $210;
  SDL_EVENT_KEY_DOWN               = $300;
  SDL_EVENT_KEY_UP                 = $301;
  SDL_EVENT_MOUSE_MOTION           = $400;
  SDL_EVENT_MOUSE_BUTTON_DOWN      = $401;
  SDL_EVENT_MOUSE_BUTTON_UP        = $402;
  SDL_EVENT_MOUSE_WHEEL            = $403;
  SDL_EVENT_GAMEPAD_BUTTON_DOWN    = $651;
  SDL_EVENT_GAMEPAD_BUTTON_UP      = $652;
  SDL_EVENT_GAMEPAD_ADDED          = $653;
  SDL_EVENT_GAMEPAD_REMOVED        = $654;

  SDL_SCANCODES = 512;

  SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK = LongWord($FFFFFFFF);
  SDL_AUDIO_F32 = LongWord({$IFDEF ENDIAN_BIG}$9120{$ELSE}$8120{$ENDIF});

type
  PSdlWindow = Pointer;
  PSdlRenderer = Pointer;
  PSdlTexture = Pointer;
  PSdlGamepad = Pointer;
  PSdlIO = Pointer;
  PTtfFont = Pointer;
  PMixMixer = Pointer;
  PMixAudio = Pointer;
  PMixTrack = Pointer;

  TSdlAudioSpec = record format: LongWord; channels, freq: LongInt; end;
  PSdlAudioSpec = ^TSdlAudioSpec;
  TMixStereoGains = record left, right: Single; end;
  PMixStereoGains = ^TMixStereoGains;

  TSdlFPoint = record x, y: Single; end;
  TSdlFRect = record x, y, w, h: Single; end;
  PSdlFRect = ^TSdlFRect;
  TSdlFColor = record r, g, b, a: Single; end;
  TSdlVertex = record
    position: TSdlFPoint;
    color: TSdlFColor;
    tex_coord: TSdlFPoint;
  end;
  PSdlVertex = ^TSdlVertex;

  PSdlSurface = ^TSdlSurface;
  TSdlSurface = record
    flags, format: LongWord;
    w, h, pitch: LongInt;
    pixels: Pointer;
    refcount: LongInt;
    reserved: Pointer;
  end;

  PSdlDisplayMode = ^TSdlDisplayMode;
  TSdlDisplayMode = record
    displayID, format: LongWord;
    w, h: LongInt;
    pixel_density, refresh_rate: Single;
    refresh_rate_numerator, refresh_rate_denominator: LongInt;
    internal: Pointer;
  end;

  // The union, 128 bytes. `which` is the pad in a gamepad event.
  PSdlEvent = ^TSdlEvent;
  TSdlEvent = record
    typ, reserved: LongWord;
    timestamp: QWord;
    case Integer of
      0: (key: record windowID, which, scancode, key: LongWord; md, raw: Word; down, rep: Boolean; end);
      1: (motion: record windowID, which, state: LongWord; x, y, xrel, yrel: Single; end);
      2: (button: record windowID, which: LongWord; button: Byte; down: Boolean; clicks, pad: Byte; x, y: Single; end);
      3: (wheel: record windowID, which: LongWord; x, y: Single; end);
      4: (pad: record which: LongWord; button: Byte; down: Boolean; end);
      5: (size: array[0..111] of Byte);
  end;

var
  SDL_GetVersion: function: LongInt; cdecl;
  SDL_GetError: function: PAnsiChar; cdecl;
  SDL_SetHint: function(name, value: PAnsiChar): Boolean; cdecl;
  SDL_Init: function(flags: LongWord): Boolean; cdecl;
  SDL_Quit: procedure; cdecl;
  SDL_free: procedure(p: Pointer); cdecl;
  SDL_GetTicksNS: function: QWord; cdecl;
  SDL_DelayPrecise: procedure(ns: QWord); cdecl;
  SDL_GetCurrentVideoDriver: function: PAnsiChar; cdecl;

  SDL_CreateWindow: function(title: PAnsiChar; w, h: LongInt; flags: QWord): PSdlWindow; cdecl;
  SDL_DestroyWindow: procedure(w: PSdlWindow); cdecl;
  SDL_SetWindowFullscreen: function(w: PSdlWindow; fullscreen: Boolean): Boolean; cdecl;
  SDL_RaiseWindow: function(w: PSdlWindow): Boolean; cdecl;
  SDL_GetPrimaryDisplay: function: LongWord; cdecl;
  SDL_GetCurrentDisplayMode: function(display: LongWord): PSdlDisplayMode; cdecl;

  SDL_CreateRenderer: function(w: PSdlWindow; name: PAnsiChar): PSdlRenderer; cdecl;
  SDL_DestroyRenderer: procedure(r: PSdlRenderer); cdecl;
  SDL_FlushRenderer: function(r: PSdlRenderer): Boolean; cdecl;
  SDL_GetRenderOutputSize: function(r: PSdlRenderer; w, h: PLongInt): Boolean; cdecl;
  SDL_GetRendererName: function(r: PSdlRenderer): PAnsiChar; cdecl;
  SDL_SetRenderVSync: function(r: PSdlRenderer; vsync: LongInt): Boolean; cdecl;
  SDL_SetWindowSize: function(w: PSdlWindow; width, height: LongInt): Boolean; cdecl;
  SDL_SetWindowPosition: function(w: PSdlWindow; x, y: LongInt): Boolean; cdecl;
  SDL_SetRenderLogicalPresentation: function(r: PSdlRenderer; w, h, mode: LongInt): Boolean; cdecl;
  SDL_SetRenderTarget: function(r: PSdlRenderer; t: PSdlTexture): Boolean; cdecl;
  SDL_SetRenderDrawColor: function(r: PSdlRenderer; cr, cg, cb, ca: Byte): Boolean; cdecl;
  SDL_RenderClear: function(r: PSdlRenderer): Boolean; cdecl;
  SDL_RenderPresent: function(r: PSdlRenderer): Boolean; cdecl;
  SDL_RenderLine: function(r: PSdlRenderer; x1, y1, x2, y2: Single): Boolean; cdecl;
  SDL_RenderLines: function(r: PSdlRenderer; p: Pointer; count: LongInt): Boolean; cdecl;
  SDL_RenderRect: function(r: PSdlRenderer; rc: PSdlFRect): Boolean; cdecl;
  SDL_RenderFillRect: function(r: PSdlRenderer; rc: PSdlFRect): Boolean; cdecl;
  SDL_RenderFillRects: function(r: PSdlRenderer; rects: PSdlFRect; n: LongInt): Boolean; cdecl;
  SDL_RenderGeometry: function(r: PSdlRenderer; t: PSdlTexture; v: PSdlVertex; nv: LongInt;
    idx: PLongInt; ni: LongInt): Boolean; cdecl;
  SDL_RenderDebugText: function(r: PSdlRenderer; x, y: Single; s: PAnsiChar): Boolean; cdecl;
  SDL_RenderTexture: function(r: PSdlRenderer; t: PSdlTexture; src, dst: PSdlFRect): Boolean; cdecl;
  SDL_RenderTextureRotated: function(r: PSdlRenderer; t: PSdlTexture; src, dst: PSdlFRect;
    angle: Double; center: Pointer; flip: LongInt): Boolean; cdecl;
  SDL_RenderReadPixels: function(r: PSdlRenderer; rc: Pointer): PSdlSurface; cdecl;
  SDL_ConvertSurface: function(s: PSdlSurface; format: LongWord): PSdlSurface; cdecl;
  SDL_DestroySurface: procedure(s: PSdlSurface); cdecl;

  SDL_CreateTexture: function(r: PSdlRenderer; format: LongWord; access, w, h: LongInt): PSdlTexture; cdecl;
  SDL_UpdateTexture: function(t: PSdlTexture; rc, pixels: Pointer; pitch: LongInt): Boolean; cdecl;
  SDL_DestroyTexture: procedure(t: PSdlTexture); cdecl;
  SDL_SetTextureAlphaMod: function(t: PSdlTexture; a: Byte): Boolean; cdecl;
  SDL_SetTextureColorMod: function(t: PSdlTexture; r, g, b: Byte): Boolean; cdecl;
  SDL_SetRenderDrawBlendMode: function(r: PSdlRenderer; mode: LongWord): Boolean; cdecl;
  SDL_SetTextureBlendMode: function(t: PSdlTexture; mode: LongWord): Boolean; cdecl;
  SDL_SetTextureScaleMode: function(t: PSdlTexture; mode: LongInt): Boolean; cdecl;

  SDL_PollEvent: function(e: PSdlEvent): Boolean; cdecl;
  SDL_PushEvent: function(e: PSdlEvent): Boolean; cdecl;
  SDL_ConvertEventToRenderCoordinates: function(r: PSdlRenderer; e: PSdlEvent): Boolean; cdecl;
  SDL_GetKeyFromName: function(name: PAnsiChar): LongWord; cdecl;
  SDL_GetScancodeFromKey: function(key: LongWord; md: Pointer): LongInt; cdecl;
  SDL_OpenGamepad: function(id: LongWord): PSdlGamepad; cdecl;
  SDL_CloseGamepad: procedure(p: PSdlGamepad); cdecl;
  SDL_RumbleGamepad: function(p: PSdlGamepad; low, high: Word; ms: LongWord): Boolean; cdecl;
  SDL_GetGamepadAxis: function(p: PSdlGamepad; axis: LongInt): SmallInt; cdecl;

  SDL_IOFromConstMem: function(mem: Pointer; size: SizeUInt): PSdlIO; cdecl;
  SDL_CreateProperties: function: LongWord; cdecl;
  SDL_SetBooleanProperty: function(props: LongWord; name: PAnsiChar; value: Boolean): Boolean; cdecl;
  SDL_SetStringProperty: function(props: LongWord; name, value: PAnsiChar): Boolean; cdecl;
  SDL_SetPointerProperty: function(props: LongWord; name: PAnsiChar; value: Pointer): Boolean; cdecl;
  SDL_SetNumberProperty: function(props: LongWord; name: PAnsiChar; value: Int64): Boolean; cdecl;
  SDL_DestroyProperties: procedure(props: LongWord); cdecl;

  TTF_Init: function: Boolean; cdecl;
  TTF_Quit: procedure; cdecl;
  TTF_OpenFontIO: function(io: PSdlIO; closeio: Boolean; ptsize: Single): PTtfFont; cdecl;
  TTF_CloseFont: procedure(f: PTtfFont); cdecl;
  TTF_GetStringSize: function(f: PTtfFont; s: PAnsiChar; len: SizeUInt; out w, h: LongInt): Boolean; cdecl;
  // The colour is four bytes, R first, passed as every ABI here passes four bytes.
  TTF_RenderText_Blended: function(f: PTtfFont; s: PAnsiChar; len: SizeUInt; color: LongWord): PSdlSurface; cdecl;

  MIX_Init: function: Boolean; cdecl;
  MIX_Quit: procedure; cdecl;
  MIX_CreateMixerDevice: function(device: LongWord; spec: PSdlAudioSpec): PMixMixer; cdecl;
  MIX_CreateMixer: function(spec: PSdlAudioSpec): PMixMixer; cdecl;
  MIX_DestroyMixer: procedure(m: PMixMixer); cdecl;
  MIX_SetMixerGain: function(m: PMixMixer; gain: Single): Boolean; cdecl;
  MIX_Generate: function(m: PMixMixer; buffer: Pointer; len: LongInt): LongInt; cdecl;
  MIX_LoadAudioWithProperties: function(props: LongWord): PMixAudio; cdecl;
  MIX_DestroyAudio: procedure(a: PMixAudio); cdecl;
  MIX_CreateTrack: function(m: PMixMixer): PMixTrack; cdecl;
  MIX_SetTrackAudio: function(t: PMixTrack; a: PMixAudio): Boolean; cdecl;
  MIX_SetTrackGain: function(t: PMixTrack; gain: Single): Boolean; cdecl;
  MIX_SetTrackStereo: function(t: PMixTrack; g: PMixStereoGains): Boolean; cdecl;
  MIX_SetTrackLoops: function(t: PMixTrack; loops: LongInt): Boolean; cdecl;
  MIX_PlayTrack: function(t: PMixTrack; options: LongWord): Boolean; cdecl;
  MIX_StopTrack: function(t: PMixTrack; fade: Int64): Boolean; cdecl;
  MIX_TrackMSToFrames: function(t: PMixTrack; ms: Int64): Int64; cdecl;
  MIX_GetTrackFadeFrames: function(t: PMixTrack): Int64; cdecl;
  MIX_PauseTrack: function(t: PMixTrack): Boolean; cdecl;
  MIX_ResumeTrack: function(t: PMixTrack): Boolean; cdecl;
  MIX_TrackPlaying: function(t: PMixTrack): Boolean; cdecl;
  MIX_TrackPaused: function(t: PMixTrack): Boolean; cdecl;
  MIX_DestroyTrack: procedure(t: PMixTrack); cdecl;
  MIX_CreateAudioDecoder_IO: function(io: PSdlIO; closeio: Boolean; props: LongWord): Pointer; cdecl;
  MIX_DestroyAudioDecoder: procedure(d: Pointer); cdecl;
  MIX_GetAudioDecoderFormat: function(d: Pointer; spec: PSdlAudioSpec): Boolean; cdecl;
  MIX_DecodeAudio: function(d, buffer: Pointer; len: LongInt; spec: PSdlAudioSpec): LongInt; cdecl;

{ Whether the library is here. AWhy says why not, in a sentence for the user. }
function SdlLoad(out AWhy: String): Boolean;
function TtfLoad(out AWhy: String): Boolean;
function MixLoad(out AWhy: String): Boolean;
{ Another function of the SDL3 that is loaded, by its whole name; nil without it. }
function SdlEntry(const AName: String): Pointer;

var
  { Where the program's executable is, ending in a separator, when the host knows it
    better than ParamStr(0): on macOS that is what was typed. }
  SdlFolder: String = '';

{ The file of each library on this system, SDL3 first, for whoever has to ship it. }
function SdlFileNames: TStringArray;

type
  TSdlTraps = record
    Mask: TFPUExceptionMask;
    {$IFDEF CPUX86_64}Csr: LongWord;{$ENDIF}
  end;

function SdlEnter: TSdlTraps;
procedure SdlLeave(const ATraps: TSdlTraps);

implementation

const
  SDL_MINIMUM = 3004000;      // 3.4.0
  {$IFDEF WINDOWS}
  SDL_FILE = 'SDL3.dll';
  TTF_FILE = 'SDL3_ttf.dll';
  MIX_FILE = 'SDL3_mixer.dll';
  {$ELSE}{$IFDEF DARWIN}
  SDL_FILE = 'SDL3.framework/Versions/A/SDL3';
  TTF_FILE = 'SDL3_ttf.framework/Versions/A/SDL3_ttf';
  MIX_FILE = 'SDL3_mixer.framework/Versions/A/SDL3_mixer';
  {$ELSE}
  SDL_FILE = 'libSDL3.so.0';
  TTF_FILE = 'libSDL3_ttf.so.0';
  MIX_FILE = 'libSDL3_mixer.so.0';
  {$ENDIF}{$ENDIF}

var
  GSdl: TLibHandle = NilHandle;
  GTtf: TLibHandle = NilHandle;
  GMix: TLibHandle = NilHandle;

function SdlEnter: TSdlTraps;
begin
  Result.Mask := GetExceptionMask();
  {$IFDEF CPUX86_64}
  Result.Csr := GetMXCSR();
  {$ENDIF}
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow,
                    exUnderflow, exPrecision]);
end;

procedure SdlLeave(const ATraps: TSdlTraps);
begin
  {$IFDEF CPUX86_64}
  SetMXCSR(ATraps.Csr);        // the sticky flags too: none of SDL's survives here
  {$ENDIF}
  SetExceptionMask(ATraps.Mask);
end;

function SdlEntry(const AName: String): Pointer;
begin
  if GSdl = NilHandle then Exit(nil);
  Result := GetProcedureAddress(GSdl, AName);
end;

function SdlFileNames: TStringArray;
begin
  Result := nil;
  SetLength(Result, 3);
  {$IFDEF DARWIN}
  Result[0] := 'SDL3.framework';
  Result[1] := 'SDL3_ttf.framework';
  Result[2] := 'SDL3_mixer.framework';
  {$ELSE}
  Result[0] := SDL_FILE;
  Result[1] := TTF_FILE;
  Result[2] := MIX_FILE;
  {$ENDIF}
end;

{ Beside the program, then the system's own. A .app keeps them where Apple says a
  bundle keeps its libraries. }
function OpenLib(const AFile, ABare: String): TLibHandle;
var
  dir: String;
  traps: TSdlTraps;
begin
  dir := SdlFolder;
  if dir = '' then dir := ExtractFilePath(ParamStr(0));
  traps := SdlEnter();
  try
    Result := LoadLibrary(dir + AFile);
    {$IFDEF DARWIN}
    if Result = NilHandle then Result := LoadLibrary(dir + '../Frameworks/' + AFile);
    if Result = NilHandle then Result := LoadLibrary('/opt/homebrew/lib/' + ABare);
    {$ENDIF}
    if Result = NilHandle then Result := LoadLibrary(ABare);
  finally
    SdlLeave(traps);
  end;
end;

function SdlLoad(out AWhy: String): Boolean;
var
  lib: TLibHandle;
  missing: String;
  v: LongInt;

  procedure Need(out AProc: Pointer; const AName: String);
  begin
    AProc := GetProcedureAddress(lib, 'SDL_' + AName);
    if (AProc = nil) and (missing = '') then missing := 'SDL_' + AName;
  end;

begin
  AWhy := '';
  if GSdl <> NilHandle then Exit(True);
  lib := OpenLib(SDL_FILE, {$IFDEF DARWIN}'libSDL3.dylib'{$ELSE}SDL_FILE{$ENDIF});
  if lib = NilHandle then
  begin
    AWhy := 'a game needs the SDL3 library, and it is neither beside the program nor on this system';
    Exit(False);
  end;
  missing := '';
  Need(Pointer(SDL_GetVersion), 'GetVersion');
  if missing = '' then
  begin
    v := SDL_GetVersion();
    if v < SDL_MINIMUM then
      missing := Format('version %d.%d.%d, and a game needs 3.4.0',
                        [v div 1000000, v div 1000 mod 1000, v mod 1000]);
  end;
  Need(Pointer(SDL_GetError), 'GetError');
  Need(Pointer(SDL_SetHint), 'SetHint');
  Need(Pointer(SDL_Init), 'Init');
  Need(Pointer(SDL_Quit), 'Quit');
  Need(Pointer(SDL_free), 'free');
  Need(Pointer(SDL_GetTicksNS), 'GetTicksNS');
  Need(Pointer(SDL_DelayPrecise), 'DelayPrecise');
  Need(Pointer(SDL_GetCurrentVideoDriver), 'GetCurrentVideoDriver');
  Need(Pointer(SDL_CreateWindow), 'CreateWindow');
  Need(Pointer(SDL_DestroyWindow), 'DestroyWindow');
  Need(Pointer(SDL_SetWindowFullscreen), 'SetWindowFullscreen');
  Need(Pointer(SDL_RaiseWindow), 'RaiseWindow');
  Need(Pointer(SDL_GetPrimaryDisplay), 'GetPrimaryDisplay');
  Need(Pointer(SDL_GetCurrentDisplayMode), 'GetCurrentDisplayMode');
  Need(Pointer(SDL_CreateRenderer), 'CreateRenderer');
  Need(Pointer(SDL_DestroyRenderer), 'DestroyRenderer');
  Need(Pointer(SDL_FlushRenderer), 'FlushRenderer');
  Need(Pointer(SDL_GetRenderOutputSize), 'GetRenderOutputSize');
  Need(Pointer(SDL_GetRendererName), 'GetRendererName');
  Need(Pointer(SDL_SetRenderVSync), 'SetRenderVSync');
  Need(Pointer(SDL_SetWindowSize), 'SetWindowSize');
  Need(Pointer(SDL_SetWindowPosition), 'SetWindowPosition');
  Need(Pointer(SDL_SetRenderLogicalPresentation), 'SetRenderLogicalPresentation');
  Need(Pointer(SDL_SetRenderTarget), 'SetRenderTarget');
  Need(Pointer(SDL_SetRenderDrawColor), 'SetRenderDrawColor');
  Need(Pointer(SDL_SetRenderDrawBlendMode), 'SetRenderDrawBlendMode');
  Need(Pointer(SDL_RenderClear), 'RenderClear');
  Need(Pointer(SDL_RenderPresent), 'RenderPresent');
  Need(Pointer(SDL_RenderLine), 'RenderLine');
  Need(Pointer(SDL_RenderLines), 'RenderLines');
  Need(Pointer(SDL_RenderRect), 'RenderRect');
  Need(Pointer(SDL_RenderFillRect), 'RenderFillRect');
  Need(Pointer(SDL_RenderFillRects), 'RenderFillRects');
  Need(Pointer(SDL_RenderGeometry), 'RenderGeometry');
  Need(Pointer(SDL_RenderDebugText), 'RenderDebugText');
  Need(Pointer(SDL_RenderTexture), 'RenderTexture');
  Need(Pointer(SDL_RenderTextureRotated), 'RenderTextureRotated');
  Need(Pointer(SDL_RenderReadPixels), 'RenderReadPixels');
  Need(Pointer(SDL_ConvertSurface), 'ConvertSurface');
  Need(Pointer(SDL_DestroySurface), 'DestroySurface');
  Need(Pointer(SDL_CreateTexture), 'CreateTexture');
  Need(Pointer(SDL_UpdateTexture), 'UpdateTexture');
  Need(Pointer(SDL_DestroyTexture), 'DestroyTexture');
  Need(Pointer(SDL_SetTextureAlphaMod), 'SetTextureAlphaMod');
  Need(Pointer(SDL_SetTextureColorMod), 'SetTextureColorMod');
  Need(Pointer(SDL_SetTextureBlendMode), 'SetTextureBlendMode');
  Need(Pointer(SDL_SetTextureScaleMode), 'SetTextureScaleMode');
  Need(Pointer(SDL_PollEvent), 'PollEvent');
  Need(Pointer(SDL_PushEvent), 'PushEvent');
  Need(Pointer(SDL_ConvertEventToRenderCoordinates), 'ConvertEventToRenderCoordinates');
  Need(Pointer(SDL_GetKeyFromName), 'GetKeyFromName');
  Need(Pointer(SDL_GetScancodeFromKey), 'GetScancodeFromKey');
  Need(Pointer(SDL_OpenGamepad), 'OpenGamepad');
  Need(Pointer(SDL_CloseGamepad), 'CloseGamepad');
  Need(Pointer(SDL_RumbleGamepad), 'RumbleGamepad');
  Need(Pointer(SDL_GetGamepadAxis), 'GetGamepadAxis');
  Need(Pointer(SDL_IOFromConstMem), 'IOFromConstMem');
  Need(Pointer(SDL_CreateProperties), 'CreateProperties');
  Need(Pointer(SDL_SetNumberProperty), 'SetNumberProperty');
  Need(Pointer(SDL_SetBooleanProperty), 'SetBooleanProperty');
  Need(Pointer(SDL_SetStringProperty), 'SetStringProperty');
  Need(Pointer(SDL_SetPointerProperty), 'SetPointerProperty');
  Need(Pointer(SDL_DestroyProperties), 'DestroyProperties');
  if missing <> '' then
  begin
    AWhy := 'the SDL3 library found here cannot run a game: ' + missing;
    if Pos('SDL_', missing) = 1 then AWhy := AWhy + ' is missing';
    UnloadLibrary(lib);
    Exit(False);
  end;
  GSdl := lib;
  Result := True;
end;

function TtfLoad(out AWhy: String): Boolean;
var
  lib: TLibHandle;
  ok: Boolean;

  procedure Need(out AProc: Pointer; const AName: String);
  begin
    AProc := GetProcedureAddress(lib, 'TTF_' + AName);
    ok := ok and (AProc <> nil);
  end;

begin
  AWhy := '';
  if GTtf <> NilHandle then Exit(True);
  if not SdlLoad(AWhy) then Exit(False);
  lib := OpenLib(TTF_FILE, {$IFDEF DARWIN}'libSDL3_ttf.dylib'{$ELSE}TTF_FILE{$ENDIF});
  if lib = NilHandle then
  begin
    AWhy := 'a font needs the SDL3_ttf library, and it is neither beside the program nor on this system';
    Exit(False);
  end;
  ok := True;
  Need(Pointer(TTF_Init), 'Init');
  Need(Pointer(TTF_Quit), 'Quit');
  Need(Pointer(TTF_OpenFontIO), 'OpenFontIO');
  Need(Pointer(TTF_CloseFont), 'CloseFont');
  Need(Pointer(TTF_GetStringSize), 'GetStringSize');
  Need(Pointer(TTF_RenderText_Blended), 'RenderText_Blended');
  if not ok then
  begin
    AWhy := 'the SDL3_ttf library found here is not one this program knows';
    UnloadLibrary(lib);
    Exit(False);
  end;
  GTtf := lib;
  Result := True;
end;

function MixLoad(out AWhy: String): Boolean;
var
  lib: TLibHandle;
  ok: Boolean;

  procedure Need(out AProc: Pointer; const AName: String);
  begin
    AProc := GetProcedureAddress(lib, 'MIX_' + AName);
    ok := ok and (AProc <> nil);
  end;

begin
  AWhy := '';
  if GMix <> NilHandle then Exit(True);
  if not SdlLoad(AWhy) then Exit(False);
  lib := OpenLib(MIX_FILE, {$IFDEF DARWIN}'libSDL3_mixer.dylib'{$ELSE}MIX_FILE{$ENDIF});
  if lib = NilHandle then
  begin
    AWhy := 'a sound needs the SDL3_mixer library, and it is neither beside the program nor on this system';
    Exit(False);
  end;
  ok := True;
  Need(Pointer(MIX_Init), 'Init');
  Need(Pointer(MIX_Quit), 'Quit');
  Need(Pointer(MIX_CreateMixerDevice), 'CreateMixerDevice');
  Need(Pointer(MIX_CreateMixer), 'CreateMixer');
  Need(Pointer(MIX_DestroyMixer), 'DestroyMixer');
  Need(Pointer(MIX_SetMixerGain), 'SetMixerGain');
  Need(Pointer(MIX_Generate), 'Generate');
  Need(Pointer(MIX_LoadAudioWithProperties), 'LoadAudioWithProperties');
  Need(Pointer(MIX_DestroyAudio), 'DestroyAudio');
  Need(Pointer(MIX_CreateTrack), 'CreateTrack');
  Need(Pointer(MIX_SetTrackAudio), 'SetTrackAudio');
  Need(Pointer(MIX_SetTrackGain), 'SetTrackGain');
  Need(Pointer(MIX_SetTrackStereo), 'SetTrackStereo');
  Need(Pointer(MIX_SetTrackLoops), 'SetTrackLoops');
  Need(Pointer(MIX_PlayTrack), 'PlayTrack');
  Need(Pointer(MIX_StopTrack), 'StopTrack');
  Need(Pointer(MIX_TrackMSToFrames), 'TrackMSToFrames');
  Need(Pointer(MIX_GetTrackFadeFrames), 'GetTrackFadeFrames');
  Need(Pointer(MIX_PauseTrack), 'PauseTrack');
  Need(Pointer(MIX_ResumeTrack), 'ResumeTrack');
  Need(Pointer(MIX_TrackPlaying), 'TrackPlaying');
  Need(Pointer(MIX_TrackPaused), 'TrackPaused');
  Need(Pointer(MIX_DestroyTrack), 'DestroyTrack');
  Need(Pointer(MIX_CreateAudioDecoder_IO), 'CreateAudioDecoder_IO');
  Need(Pointer(MIX_DestroyAudioDecoder), 'DestroyAudioDecoder');
  Need(Pointer(MIX_GetAudioDecoderFormat), 'GetAudioDecoderFormat');
  Need(Pointer(MIX_DecodeAudio), 'DecodeAudio');
  if not ok then
  begin
    AWhy := 'the SDL3_mixer library found here is not one this program knows';
    UnloadLibrary(lib);
    Exit(False);
  end;
  GMix := lib;
  Result := True;
end;

end.
