{******************************************************************************
  Phosphor BASIC -- 2D games: a window, sprites and input (an OPT-IN host package)

  MIT License. Copyright (c) 2026 Andre Murta.

  The window, the graphics card, the keyboard and the pads are SDL3's (PhosphorSdl).
  What is here is the part a BASIC program sees: a game, its sprites, its fonts, what
  the draw_ calls asked for, and the step that shows it all. docs/libraries/game.md is
  the reference; docs/superpowers/specs/2026-12-28-charts-and-games-design.md is why.

  NO LCL. An embedder can have games with no GUI. When there is one, PhosphorGameGui
  fills GameMayOpen and adds a sprite made from a canvas bitmap.

  TWO KINDS OF MISTAKE. What the machine refuses -- no library, no such file, a handle
  that is 0 or gone -- is game_error(), and the program goes on: a missing picture is a
  sprite that does not show. A wrong argument is a BASIC error at its line.

  WHAT WAS SHOWN CAN BE SAVED. A step builds the list of what it draws and keeps it
  until the next one, with the pictures it names, so game_save@ draws the last frame
  again, whatever the program did to its sprites since.
******************************************************************************}
unit PhosphorGameLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, Math,
  PhosphorFiles, PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorHandles,
  PhosphorSandbox, PhosphorBudget, PhosphorIoLib, PhosphorSdl, PhosphorPicture,
  PhosphorSvg;

const
  GAME_ERR_HANDLE  = 1;    // a handle that is 0, freed or of another kind
  GAME_ERR_FILE    = 2;    // not found, not allowed, or not readable
  GAME_ERR_CONTENT = 3;    // read, and not a picture or a font
  GAME_ERR_SDL     = 4;    // SDL is not here, or refused
  GAME_ERR_SCREEN  = 5;    // no display on this machine

var
  { The folder a relative name starts at, ending in a separator: the program's own.
    '' leaves it to the current folder. The host sets it. }
  GameFolder: String = '';
  { Asked before a window opens. False, with E, refuses: a form is showing. }
  GameMayOpen: function(out E: TPhosphorError): Boolean = nil;
  { May this step be taken here? Not inside an event of a form. }
  GameMayStep: function(out E: TPhosphorError): Boolean = nil;

{ Whether a game's window is open now. }
function GameIsOpen: Boolean;

{ A sprite from pixels somebody else holds: AWidth * AHeight * 4 bytes, R G B A, the
  colour NOT multiplied by the opacity. For PhosphorGameGui. }
function GameSpriteOf(const AWhat: String; AGame: Int64; APixels: TPicturePixels;
                      out E: TPhosphorError): TValue;
{ Ask the ledger for a picture of this size, for the same caller. }
function GamePictureFits(const AWhat: String; AWidth, AHeight: Int64;
                         out E: TPhosphorError): Boolean;
procedure GameFail(ACode: Integer; const AText: String);
procedure GameNoSuch(const V: TValue; const AText: String);
{ What a call answers that failed: a 0 that says so. And what one answers that changes
  something: what it was given. }
function GameNothing: TValue;
function GameSame(const V: TValue): TValue;

{ For the package that adds sound to a game (PhosphorGameAudio). }
function GameHandleOk(const AWhat: String; const V: TValue): Boolean;
function GameArgOn(const V: TValue): Boolean;
function GamePathOf(const AName: String): String;
function GameLoadBytes(const AWhat, AName: String; out ABytes: RawByteString;
                       var E: TPhosphorError): Boolean;
{ Bytes the game holds, or gives back; LoadBytes refuses what does not fit. }
procedure GameLedgerAdd(ABytes: Int64);

{ The tiles of a picture, each with its edge pixels once more around it. }
function EdgedTiles(APixels: TPicturePixels; ATileW, ATileH, AAcross, ADown: Integer): TPicturePixels;

var
  { The game is closing: AFree by game_close@, and then once more, when it goes. }
  GameClosing: procedure(AFree: Boolean) = nil;
  { A step was shown, so many seconds after the last. Called with SDL's traps set. }
  GameStepped: procedure(ASeconds: Double) = nil;

var
  { For a host that shows a game to nobody: SDL was told to draw in memory, and that is
    not a machine with no display. GameLooked comes after each step, and GameCome when one
    opens, or could not for want of SDL: the program knows, and may well not say it. }
  GameUnseen: Boolean = False;
  GameLooked: procedure = nil;
  GameCome: procedure(const AWhyNot: String) = nil;

{ What the last step showed, as a PNG. }
function GameShows(out APng: RawByteString; out AWide, AHigh: Integer; out ATitle: String): Boolean;
{ As of a person, for the next step to read. The key has the names of key_down?. }
procedure GamePress(const AName: String; ADown: Boolean);
procedure GameClick(X, Y: Integer);

procedure RegisterGameFuncs(Reg: TPhosphorRegistry);

{ How large the window of a game of AWidth by AHeight begins on a screen. }
procedure GameWindowSize(AWidth, AHeight, AScreenW, AScreenH: Integer; out AWinW, AWinH: Integer);

{ game_save@ of a window ATimes the game: what a test sees of a larger one. }
function GameSaveTimes(const A: array of TValue; ATimes: Integer; out E: TPhosphorError): TValue;

implementation

const
  FRAME_NS = 16666667;              // 60 a second
  LONGEST_DELTA = 0.1;
  LEDGER_BYTES = Int64(1) shl 30;   // what a game's pictures may hold at once
  FARTHEST = 1e6;                   // a coordinate, either way
  LARGEST = 16384;                  // a side: of the game, a picture, a sprite as drawn
  MOST_COMMANDS = 1000000;          // draw_ calls between two steps
  MOST_PADS = 8;
  MOST_PARTICLES = 100000;          // of one game
  SOURCE_BYTES = 512;
  DOT_SIZES = 8;                    // of the dot, each twice the one before: 2 to 256
  DOT_WIDTH = 8;                    // at scale 1
  STICK_REST = 0.15;                // a stick at rest is seldom at 0
  SPRITE_BYTES = 256;
  SMALLEST_TILE = 4;
  MOST_PLACES = 4000000;            // of one map
  MOST_REPEATED = 20000000;         // of the maps that repeat, in one step
  MOST_SHARE = 10;                  // of the camera's way, either way
  { Measured with tests/games on the owner's PC: 40 ns to decode a pixel, 128 units a
    ns; a sprite is some 500 ns of BASIC's time a step. }
  MILLI_PER_PIXEL = 5120;
  MILLI_PER_DRAW = 64000;
  MILLI_PER_PARTICLE = 12800;       // moved, and drawn or not
  { A step drawn with no card, in pixels of 2.5 ns. The first four only say when to look at
    the clock, and are on the high side; a look is due every 10 ms. }
  LOOK_EVERY = 4000000;
  SPRITE_PIXEL = 8;                 // each of a sprite, and of the box it turns in
  DRAWN_PIXEL = 32;                 // each of the box round a drawing
  ONE_DRAWING = 2000;               // any of them, however small
  { The rest is what the budget is asked for, half of what was measured or less: only what
    is surely too long is refused before it is drawn. }
  MILLI_PER_PAINT = 320;
  LEAST_TURNED = 3;                 // a pixel of a sprite at an angle
  LEAST_FULL_CIRCLE = 5;
  LEAST_DRAWING = 60;
  MILLI_PER_LOOK = 2560;            // one sprite asked whether it is hit
  MILLI_PER_TILE = 12800;           // drawn
  MILLI_PER_SVG = 1280;             // ten nanoseconds, which is what PhosphorSvg counts

type
  TGame = class;

  { A picture in the graphics card, shared by the sprites that show it. }
  TGamePicture = class
    Game: TGame;
    Texture: PSdlTexture;
    Width, Height: Integer;
    Refs: Integer;                  // sprites
    Shown: Int64;                   // the last step that drew it
    Smooth: ShortInt;               // what the texture is set to; -1 before it is set
    Blend: LongWord;                // and this
    destructor Destroy; override;
  end;

  TGameFont = class
    Game: TGame;
    Hnd: Int64;
    Bytes: RawByteString;           // SDL_ttf reads from here for as long as it lives
    Font: PTtfFont;
    destructor Destroy; override;
  end;

  { One line of text in one font, drawn in white and tinted when shown. }
  TGameText = class
    Picture: TGamePicture;
    Seen: Int64;                    // the last step that asked for it
  end;

  TBlend = (blNormal, blLight, blShade);
  THitShape = (hsPicture, hsBox, hsCircle);

  TSprite = class
    Game: TGame;
    Hnd: Int64;
    Place: Integer;                 // in Game.Sprites
    Serial: Int64;
    Picture: TGamePicture;
    X, Y, Angle, Scale: Double;
    FlipX, FlipY, Visible: Boolean;
    Opacity: Byte;
    Tint: LongWord;
    Layer: Int64;
    ShareX, ShareY: Double;         // how much of the camera's way it goes
    Blend: TBlend;
    FrameW, FrameH, Frame: Integer;
    Playing, Loop: Boolean;
    First, Last: Integer;
    Fps, Played: Double;
    Shape: THitShape;
    HitW, HitH: Double;             // HitW is the radius of a circle
    Tag: String;
    destructor Destroy; override;
    function Frames: Integer;
    procedure Animate(ASeconds: Double);
  end;

  { One tile shown as Tile to Last in turn. }
  TMovingTile = record
    Tile, Last: Integer;
    Fps, Played: Double;
  end;

  { A picture cut in equal tiles, and which of them is at each place of a grid whose
    corner is the world's 0, 0. The picture here has each tile with an edge around it of
    its own last pixels: a smoothed tile would otherwise show a line of its neighbour. }
  TTileMap = class
    Game: TGame;
    Hnd: Int64;
    Picture: TGamePicture;
    TileW, TileH, Columns, Rows: Integer;
    Tiles, Across: Integer;         // in the picture, and in a row of it
    Places: array of LongInt;       // 0 is empty
    Solid: array of Boolean;        // by tile, from 1
    Moving: array of TMovingTile;
    Looks: array of LongInt;        // by tile, what is shown for it; empty with none moving
    ShareX, ShareY: Double;
    Repeats, Layered: Boolean;      // with no layer it is behind every sprite
    Layer, Serial: Int64;
    destructor Destroy; override;
    procedure Animate(ASeconds: Double);
    function InSight(out ALeft, ATop: Double; out C1, C2, R1, R2: Integer): Boolean;
  end;

  { What a step shows of a map: the places in sight. }
  TShownMap = record
    Picture: TGamePicture;
    TileW, TileH, Across, Columns, Rows: Integer;
    X, Y: Double;
    Before: Integer;                // the sprite that is the first in front of it
    Places: array of LongInt;
  end;

  { What each particle has of its own, all of it since it was born. }
  TParticle = record
    X, Y: Double;                   // where it was born
    SpeedX, SpeedY, PullX, PullY: Single;
    Age, Life: Double;
    Angle, Spin: Double;
    Scale1, Scale2: Single;
    Opacity1, Opacity2: Byte;
    Tint1, Tint2: LongWord;
  end;

  TPair = record First, Last: Double; end;

  { Where particles come from, and those it has thrown, the oldest first. }
  TParticles = class
    Game: TGame;
    Hnd: Int64;
    Serial, Layer: Int64;           // its place among the sprites
    Picture: TGamePicture;          // nil: the dot
    X, Y, AreaW, AreaH: Double;
    Flow, Owed: Double;             // Owed: the part of one that has come since the last
    Life, Speed, Way, Pull, Scale, Opacity, Spin: TPair;
    Tint1, Tint2: LongWord;
    ShareX, ShareY: Double;
    Blend: TBlend;
    Paused: Boolean;
    Seed: QWord;
    Born: Int64;                    // so many so far, also those there was no room for
    Items: array of TParticle;
    Count: Integer;
    destructor Destroy; override;
    procedure Grow(ASeconds: Double);
    procedure Give(ASeconds: Double);
    procedure Throw(AMany: Int64; AYoungest, ABetween: Double);
    procedure Show;
  end;

  TDrawn = record
    Picture: TGamePicture;
    Soft: Boolean;                  // the dot: Play knows how large, and picks one
    Src, Dst: TSdlFRect;
    Angle: Double;
    Flip: LongInt;
    Opacity: Byte;
    Blend: TBlend;
    Tint: LongWord;
    Layer: Int64;
  end;

  TCommandKind = (ckLine, ckRect, ckFillRect, ckCircle, ckFillCircle, ckText, ckPicture);
  TCommand = record
    Kind: TCommandKind;
    Color: LongWord;
    Opacity: Byte;
    X, Y, W, H: Single;
    Text: String;
    Picture: TGamePicture;
  end;
  TCommands = record
    Items: array of TCommand;
    Count: Integer;
  end;

  TPad = record
    Id: LongWord;
    Device: PSdlGamepad;
    Down, Hit: array[0..31] of Boolean;
  end;

  TGame = class
    Hnd: Int64;
    Title: String;
    Window: PSdlWindow;
    Renderer: PSdlRenderer;
    Width, Height: Integer;
    Background: LongWord;
    Smooth, Closed: Boolean;
    NoCard: Boolean;                // the processor draws, and only in whole pixels
    CameraX, CameraY: Double;
    Step: Int64;
    Due, Stepped: QWord;            // when the next frame is, and when the last one was
    Delta: Double;
    FpsFrom: QWord;
    FpsFrames: Integer;
    Fps: Double;
    Sprites: TFPList;               // by creation, nil where one was freed
    Holes: Integer;
    Order: TFPList;                 // the live ones, back to front
    Unordered: Boolean;
    Serials: Int64;
    Pictures: TFPList;
    Maps: TFPList;                  // back to front
    Sources: TFPList;               // of particles, back to front
    SourcesMade: Int64;
    Particles: Integer;             // of all of them
    Dots: array[0..DOT_SIZES - 1] of TGamePicture;
    Fonts: TFPList;
    Texts: TStringList;
    Drawing, Shown: TCommands;      // being asked for, and on the screen
    DrawOpacity: Byte;              // of the drawings asked for from here to the next step
    ShownSprites: array of TDrawn;
    ShownCount: Integer;
    ShownMaps: array of TShownMap;
    ShownBackground: LongWord;
    ShownSmooth: Boolean;
    constructor Create;
    destructor Destroy; override;
    procedure Forget(ASprite: TSprite);
    procedure FreeUnseen;
    procedure Sort;
    function TilesInSight: Int64;
    function RepeatedInSight: Int64;
    procedure PlaceMap(AMap: TTileMap);
    procedure ComposeMaps;
    function SourceAt(ALayer, ASerial: Int64): Integer;
    procedure MoveParticles;
    procedure Compose;
    function WindowTimes: Double;
    function Play(const AWhat: String; ATimes: Double; var E: TPhosphorError): Boolean;
    function InPlace(ASprite: TSprite; out AX, AY, AWide, AHigh: Double): Boolean;
    procedure ReadInput;
  end;

var
  GGame: TGame = nil;
  GErr: Integer = 0;
  GErrMsg: String = '';
  GLedger: Int64 = 0;
  GKeyDown, GKeyHit: array[0..SDL_SCANCODES - 1] of Boolean;
  GMouseX, GMouseY, GWheel: Double;
  GMouseDown, GMouseHit: array[1..5] of Boolean;
  GPads: array of TPad;

// --- errors ------------------------------------------------------------------

procedure GameFail(ACode: Integer; const AText: String);
begin
  GErr := ACode;
  GErrMsg := AText;
end;

{ The 0 a call that failed answers. It says so in a field a handle does not use, which goes
  with it wherever the program puts it. }
function GameNothing: TValue;
begin
  Result := ValHandle(0);
  Result.Int := 1;
end;

{ What a call that changes something answers: what it was given, and of a 0 that it failed. }
function GameSame(const V: TValue): TValue;
begin
  Result := V;
  if V.Hnd = 0 then Result.Int := 1;
end;

{ A handle that is none. A 0 that a failed call answered has its reason already:
  sprite_move@(sprite@(g@, "missing.png"), 1, 1) is a missing file. Any other is a mistake
  of its own. }
procedure GameNoSuch(const V: TValue; const AText: String);
begin
  if (V.Hnd <> 0) or (V.Int = 0) or (GErr = 0) then GameFail(GAME_ERR_HANDLE, AText);
end;

procedure SdlFailed(const AWhat: String);
begin
  GameFail(GAME_ERR_SDL, AWhat + ': ' + String(SDL_GetError()));
end;

function f_error(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValInt(GErr);
end;

function f_errmsg(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValStr(GErrMsg);
end;

function f_clearerror(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValInt(GErr);
  GErr := 0;
  GErrMsg := '';
end;

// --- arguments ---------------------------------------------------------------

function ArgOn(const V: TValue): Boolean;
begin
  case V.Kind of
    vkBool: Result := V.Bl;
    vkInt: Result := V.Int <> 0;
    vkDouble: Result := V.Num <> 0;
  else
    Result := False;
  end;
end;

function Bad(const AWhat, AText: String; out E: TPhosphorError): Boolean;
begin
  E := MakeError(peRuntime, AWhat + ': ' + AText);
  Result := False;
end;

{ A number between two bounds, NaN being between none. }
{ As BASIC writes it, whatever the machine's own point is. }
function Plain(ANumber: Double): String;
var
  how: TFormatSettings;
begin
  how := DefaultFormatSettings;
  how.DecimalSeparator := '.';
  Result := FloatToStr(ANumber, how);
end;

function Num(const AWhat, AName: String; const V: TValue; ALow, AHigh: Double;
             out ANum: Double; var E: TPhosphorError): Boolean;
begin
  ANum := AsDouble(V);
  Result := not IsNan(ANum) and (ANum >= ALow) and (ANum <= AHigh);
  if not Result then
  begin
    E := MakeError(peRuntime, Format('%s: %s must be between %s and %s',
      [AWhat, AName, Plain(ALow), Plain(AHigh)]));
    ANum := 0;
  end;
end;

function Place(const AWhat: String; const VX, VY: TValue; out AX, AY: Double;
               var E: TPhosphorError): Boolean;
begin
  AY := 0;
  Result := Num(AWhat, 'x', VX, -FARTHEST, FARTHEST, AX, E) and
            Num(AWhat, 'y', VY, -FARTHEST, FARTHEST, AY, E);
end;

function GameColor(const V: TValue): LongWord;
begin
  Result := LongWord(ArgI64(V) and $FFFFFF);
end;

procedure Rgb(AColor: LongWord; out R, G, B: Byte);
begin
  R := AColor and 255;
  G := (AColor shr 8) and 255;
  B := (AColor shr 16) and 255;
end;

function GameOf(const AWhat: String; const V: TValue; out AGame: TGame): Boolean;
var
  o: TObject;
begin
  o := HandleObj(V.Hnd);
  Result := o is TGame;
  if Result then AGame := TGame(o)
  else
  begin
    AGame := nil;
    GameNoSuch(V, AWhat + ': this is not an open game');
  end;
end;

function SpriteOf(const AWhat: String; const V: TValue; out ASprite: TSprite): Boolean;
var
  o: TObject;
begin
  o := HandleObj(V.Hnd);
  Result := (o is TSprite) and (TSprite(o).Game <> nil);
  if Result then ASprite := TSprite(o)
  else
  begin
    ASprite := nil;
    GameNoSuch(V, AWhat + ': this is not a sprite of an open game');
  end;
end;

// --- the ledger --------------------------------------------------------------

function GamePictureFits(const AWhat: String; AWidth, AHeight: Int64;
                         out E: TPhosphorError): Boolean;
begin
  E := NoError();
  if (AWidth < 1) or (AHeight < 1) or (AWidth > LARGEST) or (AHeight > LARGEST) then
    Exit(Bad(AWhat, Format('a picture may be up to %d by %d, and this one is %d by %d',
                           [LARGEST, LARGEST, AWidth, AHeight]), E));
  if GLedger + AWidth * AHeight * 4 > LEDGER_BYTES then
    Exit(Bad(AWhat, Format('a picture of %d by %d does not fit: a game''s pictures ' +
                           'may hold 1024 MB, and %d are in use',
                           [AWidth, AHeight, GLedger div (1024 * 1024)]), E));
  Result := BudgetLinearOk(AWhat, AWidth * AHeight, MILLI_PER_PIXEL, E);
end;

destructor TGamePicture.Destroy;
begin
  if Game <> nil then
  begin
    Game.Pictures.Remove(Self);
    if Texture <> nil then SDL_DestroyTexture(Texture);
  end;
  GLedger := GLedger - Int64(Width) * Height * 4;
  inherited Destroy;
end;

{ The pixels, multiplied by their opacity already, into the card. nil = game_error. }
function Upload(const AWhat: String; AGame: TGame; AWidth, AHeight: Integer;
                APixels: Pointer; APitch: Integer): TGamePicture;
var
  t: PSdlTexture;
  traps: TSdlTraps;
begin
  Result := nil;
  traps := SdlEnter();
  try
    t := SDL_CreateTexture(AGame.Renderer, SDL_PIXELFORMAT_RGBA32,
                           SDL_TEXTUREACCESS_STATIC, AWidth, AHeight);
    if (t = nil) or not SDL_UpdateTexture(t, nil, APixels, APitch) then
    begin
      SdlFailed(AWhat);
      if t <> nil then SDL_DestroyTexture(t);
      Exit;
    end;
    SDL_SetTextureBlendMode(t, SDL_BLENDMODE_BLEND_PREMULTIPLIED);
  finally
    SdlLeave(traps);
  end;
  Result := TGamePicture.Create;
  Result.Game := AGame;
  Result.Texture := t;
  Result.Width := AWidth;
  Result.Height := AHeight;
  Result.Smooth := -1;
  Result.Blend := SDL_BLENDMODE_BLEND_PREMULTIPLIED;
  Result.Shown := -1;
  AGame.Pictures.Add(Result);
  GLedger := GLedger + Int64(AWidth) * AHeight * 4;
end;

{ One sprite fewer shows it. The last frame may still need it. }
procedure Release(APicture: TGamePicture);
var
  traps: TSdlTraps;
begin
  Dec(APicture.Refs);
  if APicture.Refs > 0 then Exit;
  if (APicture.Game <> nil) and (APicture.Shown = APicture.Game.Step) and
     (APicture.Game.Step > 0) then Exit;          // FreeUnseen, at the next step
  traps := SdlEnter();
  try
    APicture.Free;
  finally
    SdlLeave(traps);
  end;
end;

destructor TGameFont.Destroy;
var
  traps: TSdlTraps;
begin
  if Game <> nil then
  begin
    Game.Fonts.Remove(Self);
    if Font <> nil then
    begin
      traps := SdlEnter();
      TTF_CloseFont(Font);
      SdlLeave(traps);
    end;
  end;
  GLedger := GLedger - Length(Bytes);
  inherited Destroy;
end;

// --- a sprite ----------------------------------------------------------------

destructor TSprite.Destroy;
begin
  if Game <> nil then Game.Forget(Self);
  if Picture <> nil then Release(Picture);
  GLedger := GLedger - SPRITE_BYTES;
  inherited Destroy;
end;

function TSprite.Frames: Integer;
begin
  Result := (Picture.Width div FrameW) * (Picture.Height div FrameH);
end;

procedure TSprite.Animate(ASeconds: Double);
var
  count, at: Int64;
begin
  if not Playing then Exit;
  Played := Played + ASeconds;
  count := Abs(Last - First) + 1;
  { A step is not to the nanosecond, and 60 or 30 a second falls on whole ones. }
  at := Trunc(Played * Fps + 0.01);
  if at >= count then
    if Loop then
    begin
      at := at mod count;
      Played := Played - Int(Played * Fps / count) * count / Fps;   // never far from 0
    end
    else
    begin
      at := count - 1;
      Playing := False;
    end;
  if Last >= First then Frame := First + at else Frame := First - at;
end;

function NewSprite(AGame: TGame; APicture: TGamePicture): TSprite;
begin
  Result := TSprite.Create;
  GLedger := GLedger + SPRITE_BYTES;
  Inc(AGame.Serials);
  Inc(APicture.Refs);
  Result.Game := AGame;
  Result.Serial := AGame.Serials;
  Result.Picture := APicture;
  Result.Scale := 1;
  Result.ShareX := 1;
  Result.ShareY := 1;
  Result.Visible := True;
  Result.Opacity := 255;
  Result.Tint := $FFFFFF;
  Result.FrameW := APicture.Width;
  Result.FrameH := APicture.Height;
  Result.Frame := 1;
  Result.Place := AGame.Sprites.Add(Result);
  AGame.Unordered := True;
  Result.Hnd := RegisterHandle(Result);
end;

function SpriteRoom(const AWhat: String; out E: TPhosphorError): Boolean;
begin
  E := NoError();
  Result := (GLedger + SPRITE_BYTES <= LEDGER_BYTES) or
            Bad(AWhat, 'a game''s pictures and sprites may hold 1024 MB, and they do', E);
end;

function GameSpriteOf(const AWhat: String; AGame: Int64; APixels: TPicturePixels;
                      out E: TPhosphorError): TValue;
var
  g: TGame;
  p: TGamePicture;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf(AWhat, ValHandle(AGame), g) then Exit;
  if not SpriteRoom(AWhat, E) then Exit;
  APixels.Premultiply;
  p := Upload(AWhat, g, APixels.Width, APixels.Height, @APixels.Data[0], APixels.Width * 4);
  if p <> nil then Result := ValHandle(NewSprite(g, p).Hnd);
end;

// --- the game ----------------------------------------------------------------

function GameIsOpen: Boolean;
begin
  Result := GGame <> nil;
end;

constructor TGame.Create;
begin
  inherited Create;
  Sprites := TFPList.Create;
  Order := TFPList.Create;
  Pictures := TFPList.Create;
  Maps := TFPList.Create;
  Sources := TFPList.Create;
  Fonts := TFPList.Create;
  Texts := TStringList.Create;
  Texts.Sorted := True;
  Texts.CaseSensitive := True;
  Texts.UseLocale := False;
  Smooth := True;
  ShownSmooth := True;
  DrawOpacity := 255;
end;

procedure CloseText(AText: TGameText);
begin
  AText.Picture.Free;
  AText.Free;
end;

procedure ForgetInput;
var
  i: Integer;
begin
  FillChar(GKeyDown, SizeOf(GKeyDown), 0);
  FillChar(GKeyHit, SizeOf(GKeyHit), 0);
  FillChar(GMouseDown, SizeOf(GMouseDown), 0);
  FillChar(GMouseHit, SizeOf(GMouseHit), 0);
  GMouseX := 0;
  GMouseY := 0;
  GWheel := 0;
  for i := 0 to High(GPads) do SDL_CloseGamepad(GPads[i].Device);
  GPads := nil;
end;

{ Its sprites and fonts are handles of their own and may outlive it for a moment, when
  the engine frees every handle at the end of a run: each is told the game is gone. }
destructor TGame.Destroy;
var
  i: Integer;
  traps: TSdlTraps;
begin
  if Assigned(GameClosing) then GameClosing(False);
  traps := SdlEnter();
  try
    for i := 0 to Sprites.Count - 1 do
      if Sprites[i] <> nil then TSprite(Sprites[i]).Game := nil;
    for i := 0 to Maps.Count - 1 do TTileMap(Maps[i]).Game := nil;
    for i := 0 to Sources.Count - 1 do TParticles(Sources[i]).Game := nil;
    for i := 0 to High(Dots) do
      if Dots[i] <> nil then Dots[i].Refs := 0;
    for i := 0 to Texts.Count - 1 do CloseText(TGameText(Texts.Objects[i]));
    for i := 0 to Fonts.Count - 1 do
    begin
      if TGameFont(Fonts[i]).Font <> nil then TTF_CloseFont(TGameFont(Fonts[i]).Font);
      TGameFont(Fonts[i]).Font := nil;
      TGameFont(Fonts[i]).Game := nil;
    end;
    for i := Pictures.Count - 1 downto 0 do
      with TGamePicture(Pictures[i]) do
      begin
        SDL_DestroyTexture(Texture);
        Texture := nil;
        Game := nil;
        if Refs = 0 then Free;                    // only the last frame wanted it
      end;
    if Window <> nil then ForgetInput();
    if Renderer <> nil then SDL_DestroyRenderer(Renderer);
    if Window <> nil then SDL_DestroyWindow(Window);
    if Assigned(TTF_Quit) and (Fonts.Count > 0) then TTF_Quit();
    SDL_Quit();
  finally
    SdlLeave(traps);
  end;
  Sprites.Free;
  Order.Free;
  Pictures.Free;
  Maps.Free;
  Sources.Free;
  Fonts.Free;
  Texts.Free;
  if GGame = Self then GGame := nil;
  inherited Destroy;
end;

procedure TGame.Forget(ASprite: TSprite);
var
  i, n: Integer;
begin
  Sprites[ASprite.Place] := nil;
  Inc(Holes);
  Unordered := True;
  if (Holes > 32) and (Holes > Sprites.Count div 2) then
  begin
    n := 0;
    for i := 0 to Sprites.Count - 1 do
      if Sprites[i] <> nil then
      begin
        Sprites[n] := Sprites[i];
        TSprite(Sprites[n]).Place := n;
        Inc(n);
      end;
    Sprites.Count := n;
    Holes := 0;
  end;
end;

function BackToFront(A, B: Pointer): Integer;
begin
  Result := CompareValue(TSprite(A).Layer, TSprite(B).Layer);
  if Result = 0 then Result := CompareValue(TSprite(A).Serial, TSprite(B).Serial);
end;

procedure TGame.Sort;
var
  i: Integer;
  layered: Boolean;
begin
  if not Unordered then Exit;
  Order.Count := 0;
  layered := False;
  for i := 0 to Sprites.Count - 1 do
    if Sprites[i] <> nil then
    begin
      if (Order.Count > 0) and (TSprite(Sprites[i]).Layer < TSprite(Order.Last).Layer) then
        layered := True;
      Order.Add(Sprites[i]);
    end;
  if layered then Order.Sort(@BackToFront);
  Unordered := False;
end;

destructor TTileMap.Destroy;
begin
  if Game <> nil then Game.Maps.Remove(Self);
  if Picture <> nil then Release(Picture);
  GLedger := GLedger - Int64(Columns) * Rows * SizeOf(LongInt);
  inherited Destroy;
end;

{ The first and the last place of ACount that the span from ALow to AHigh touches. }
function PlacesIn(ALow, AHigh: Double; ASize, ACount: Integer; out AFirst, ALast: Integer): Boolean;
begin
  AFirst := Floor(EnsureRange(ALow / ASize, 0.0, ACount * 1.0));
  ALast := Ceil(EnsureRange(AHigh / ASize, 0.0, ACount * 1.0)) - 1;
  Result := AFirst <= ALast;
end;

{ The same of a map that begins again where it ends, counted from its first. }
function PlacesOn(ALow, AHigh: Double; ASize: Integer; out AFirst, ALast: Integer): Boolean;
begin
  AFirst := Floor(EnsureRange(ALow / ASize, -1e9, 1e9));
  ALast := Ceil(EnsureRange(AHigh / ASize, -1e9, 1e9)) - 1;
  Result := AFirst <= ALast;
end;

{ N counted round and round in ACount. }
function Around(N, ACount: Int64): Integer;
begin
  Result := ((N mod ACount) + ACount) mod ACount;
end;

{ The places in the window, and where in the map the window's corner is. }
function TTileMap.InSight(out ALeft, ATop: Double; out C1, C2, R1, R2: Integer): Boolean;
begin
  ALeft := Game.CameraX * ShareX;
  ATop := Game.CameraY * ShareY;
  if Repeats then
    Result := PlacesOn(ALeft, ALeft + Game.Width, TileW, C1, C2) and
              PlacesOn(ATop, ATop + Game.Height, TileH, R1, R2)
  else
    Result := PlacesIn(ALeft, ALeft + Game.Width, TileW, Columns, C1, C2) and
              PlacesIn(ATop, ATop + Game.Height, TileH, Rows, R1, R2);
end;

{ What has gone by of Fps pictures a second, from 0 to ACount - 1 and round again. }
function TurnOf(var APlayed: Double; AFps: Double; ACount: Integer): Integer;
var
  at: Int64;
begin
  at := Trunc(APlayed * AFps + 0.01);
  if at >= ACount then
  begin
    at := at mod ACount;
    APlayed := APlayed - Int(APlayed * AFps / ACount) * ACount / AFps;   // never far from 0
  end;
  Result := at;
end;

procedure TTileMap.Animate(ASeconds: Double);
var
  i, at: Integer;
begin
  for i := 0 to High(Moving) do
    with Moving[i] do
    begin
      Played := Played + ASeconds;
      at := TurnOf(Played, Fps, Abs(Last - Tile) + 1);
      if Last >= Tile then Looks[Tile] := Tile + at else Looks[Tile] := Tile - at;
    end;
end;

function TGame.TilesInSight: Int64;
var
  i, c1, c2, r1, r2: Integer;
  x, y: Double;
begin
  Result := 0;
  for i := 0 to Maps.Count - 1 do
  begin
    Result := Result + Length(TTileMap(Maps[i]).Moving);
    if TTileMap(Maps[i]).InSight(x, y, c1, c2, r1, r2) then
      Result := Result + Int64(c2 - c1 + 1) * (r2 - r1 + 1);
  end;
end;

{ A small map that repeats fills any window: what it costs is not in its own size. }
function TGame.RepeatedInSight: Int64;
var
  i, c1, c2, r1, r2: Integer;
  x, y: Double;
begin
  Result := 0;
  for i := 0 to Maps.Count - 1 do
    if TTileMap(Maps[i]).Repeats and TTileMap(Maps[i]).InSight(x, y, c1, c2, r1, r2) then
      Result := Result + Int64(c2 - c1 + 1) * (r2 - r1 + 1);
end;

{ Where it belongs: those with no layer first, then by layer, and the older behind. }
procedure TGame.PlaceMap(AMap: TTileMap);
var
  i: Integer;

  function Behind(AOther: TTileMap): Boolean;
  begin
    if AMap.Layered <> AOther.Layered then Exit(AOther.Layered);
    if AMap.Layered and (AMap.Layer <> AOther.Layer) then Exit(AMap.Layer < AOther.Layer);
    Result := AMap.Serial < AOther.Serial;
  end;

begin
  Maps.Remove(AMap);
  i := Maps.Count;
  while (i > 0) and Behind(TTileMap(Maps[i - 1])) do Dec(i);
  Maps.Insert(i, AMap);
end;

procedure TGame.ComposeMaps;
var
  i, n, c1, c2, r1, r2, row, at, part, under: Integer;
  left, top: Double;
  m: TTileMap;
begin
  n := 0;
  under := 0;
  SetLength(ShownMaps, Maps.Count);
  for i := 0 to Maps.Count - 1 do
  begin
    m := TTileMap(Maps[i]);
    if not m.InSight(left, top, c1, c2, r1, r2) then Continue;
    if m.Layered then
      while (under < ShownCount) and (ShownSprites[under].Layer < m.Layer) do Inc(under);
    with ShownMaps[n] do
    begin
      Before := 0;
      if m.Layered then Before := under;
      Picture := m.Picture;
      TileW := m.TileW;
      TileH := m.TileH;
      Across := m.Across;
      Columns := c2 - c1 + 1;
      Rows := r2 - r1 + 1;
      X := Double(c1) * m.TileW - left;
      Y := Double(r1) * m.TileH - top;
      if NoCard then
      begin
        { It cuts each tile to whole pixels by itself, which leaves lines between them. }
        X := Floor(X + 0.5);
        Y := Floor(Y + 0.5);
      end;
      SetLength(Places, Columns * Rows);
      for row := 0 to Rows - 1 do
      begin
        at := 0;
        while at < Columns do                         // more than once when it repeats
        begin
          part := Around(Int64(c1) + at, m.Columns);
          Move(m.Places[Int64(Around(Int64(r1) + row, m.Rows)) * m.Columns + part],
               Places[row * Columns + at], Min(m.Columns - part, Columns - at) * SizeOf(LongInt));
          at := at + m.Columns - part;
        end;
      end;
      if m.Looks <> nil then
        for at := 0 to High(Places) do Places[at] := m.Looks[Places[at]];
    end;
    m.Picture.Shown := Step;
    Inc(n);
  end;
  SetLength(ShownMaps, n);
end;

{ Where a sprite is seen, and how large; False when it is not. }
function TGame.InPlace(ASprite: TSprite; out AX, AY, AWide, AHigh: Double): Boolean;
var
  far: Double;
begin
  Result := False;
  with ASprite do
  begin
    AWide := FrameW * Scale;
    AHigh := FrameH * Scale;
    AX := X - CameraX * ShareX;
    AY := Y - CameraY * ShareY;
    if not Visible or (Opacity = 0) or (Scale = 0) then Exit;
  end;
  far := (AWide + AHigh) / 2 + 1;                 // no corner is farther than this
  Result := (AX + far >= 0) and (AY + far >= 0) and (AX - far <= Width) and (AY - far <= Height);
end;

// --- particles ---------------------------------------------------------------

destructor TParticles.Destroy;
begin
  if Game <> nil then
  begin
    Game.Sources.Delete(Game.SourceAt(Layer, Serial));
    Game.Particles := Game.Particles - Count;
  end;
  if Picture <> nil then Release(Picture);
  GLedger := GLedger - SOURCE_BYTES;
  inherited Destroy;
end;

{ They grow older, and those whose time is over are gone. The others keep their order. }
procedure TParticles.Grow(ASeconds: Double);
var
  i, n: Integer;
begin
  if Paused then Exit;
  n := 0;
  for i := 0 to Count - 1 do
  begin
    Items[i].Age := Items[i].Age + ASeconds;
    if Items[i].Age >= Items[i].Life then Continue;
    if n < i then Items[n] := Items[i];
    Inc(n);
  end;
  Game.Particles := Game.Particles - (Count - n);
  Count := n;
  { A great burst that is over gives back what it held. }
  if n = 0 then Items := nil
  else if Length(Items) > n * 4 + 64 then SetLength(Items, n + n div 2);
end;

{ What has flowed in the last so many seconds, each as old as it is by now. }
procedure TParticles.Give(ASeconds: Double);
var
  came: Double;
begin
  if Paused or (Flow <= 0) then Exit;
  came := Owed + ASeconds * Flow;
  Owed := Frac(came);
  if came >= 1 then Throw(Trunc(came), Owed / Flow, 1 / Flow);
end;

{ The AIndex-th number, from 0 and never 1, that the ANumber-th particle of a source draws.
  It is worked out from those two and not from the one before (splitmix64), so what is gone
  before it is seen costs nothing and changes nothing. }
function Drawn(ASeed: QWord; ANumber: Int64; AIndex: Integer): Double;
var
  z: QWord;
begin
  {$PUSH}{$Q-}{$R-}
  z := ASeed + (QWord(ANumber) * 8 + QWord(AIndex) + 1) * QWord($9E3779B97F4A7C15);
  z := (z xor (z shr 30)) * QWord($BF58476D1CE4E5B9);
  z := (z xor (z shr 27)) * QWord($94D049BB133111EB);
  z := z xor (z shr 31);
  {$POP}
  Result := (z shr 11) / 9007199254740992.0;         // 2^53
end;

{ So many more, the youngest of an age and each before it older by ABetween. Those whose life
  is shorter than that were born and are gone, and take no room; where there is no room for
  all the others, the youngest have it, which live the longest. }
procedure TParticles.Throw(AMany: Int64; AYoungest, ABetween: Double);
var
  i, oldest: Int64;
  room, alive: Integer;
  heading, pace: Double;

  function Between(const APair: TPair; AIndex: Integer): Double;
  begin
    Result := APair.First + (APair.Last - APair.First) * Drawn(Seed, Born + AMany - 1 - i, AIndex);
  end;

begin
  room := MOST_PARTICLES - Game.Particles;
  alive := 0;
  oldest := -1;
  i := 0;
  { From the youngest on, more than half of those looked at live, so this is never long. }
  while (i < AMany) and (alive < room) and (AYoungest + i * ABetween < Life.Last) do
  begin
    if AYoungest + i * ABetween < Between(Life, 0) then
    begin
      Inc(alive);
      oldest := i;
    end;
    Inc(i);
  end;
  if Length(Items) < Count + alive then SetLength(Items, Count + alive + (Count + alive) div 2);
  i := oldest + 1;
  while i > 0 do
  begin
    Dec(i);
    with Items[Count] do
    begin
      Age := AYoungest + i * ABetween;
      Life := Between(Self.Life, 0);
      if Age >= Life then Continue;
      pace := Between(Self.Speed, 1);
      heading := DegToRad(Self.Way.First + (Drawn(Seed, Born + AMany - 1 - i, 2) - 0.5) * Self.Way.Last);
      SpeedX := Cos(heading) * pace;
      SpeedY := Sin(heading) * pace;
      X := Self.X + (Drawn(Seed, Born + AMany - 1 - i, 3) - 0.5) * AreaW;
      Y := Self.Y + (Drawn(Seed, Born + AMany - 1 - i, 4) - 0.5) * AreaH;
      Spin := Between(Self.Spin, 5);
      Angle := 0;
      if (Self.Spin.First <> 0) or (Self.Spin.Last <> 0) then
        Angle := Drawn(Seed, Born + AMany - 1 - i, 6) * 360;
      PullX := Pull.First;
      PullY := Pull.Last;
      Scale1 := Scale.First;
      Scale2 := Scale.Last;
      Opacity1 := Round(Opacity.First);
      Opacity2 := Round(Opacity.Last);
      Tint1 := Self.Tint1;
      Tint2 := Self.Tint2;
    end;
    Inc(Count);
    Inc(Game.Particles);
  end;
  Born := Born + AMany;
end;

{ Into what the game shows, as sprites are. }
procedure TParticles.Show;
var
  i, wide, high: Integer;
  far, size, x1, y1, share: Double;

  function Part(A, B: Byte): LongWord;
  begin
    Result := Trunc(A + (Integer(B) - A) * share + 0.5);
  end;

begin
  wide := DOT_WIDTH;
  high := DOT_WIDTH;
  if Picture <> nil then
  begin
    wide := Picture.Width;
    high := Picture.Height;
  end;
  for i := 0 to Count - 1 do
    with Items[i], Game.ShownSprites[Game.ShownCount] do
    begin
      share := Age / Life;
      size := Scale1 + (Scale2 - Scale1) * share;
      Opacity := Part(Opacity1, Opacity2);
      if (size <= 0) or (Opacity = 0) then Continue;
      x1 := X + (SpeedX + PullX * Age / 2) * Age - Game.CameraX * ShareX;
      y1 := Y + (SpeedY + PullY * Age / 2) * Age - Game.CameraY * ShareY;
      far := (wide + high) * size / 2 + 1;           // no corner is farther than this
      if (x1 + far < 0) or (y1 + far < 0) or (x1 - far > Game.Width) or (y1 - far > Game.Height) then
        Continue;
      Dst.w := wide * size;
      Dst.h := high * size;
      Dst.x := x1 - Dst.w / 2;
      Dst.y := y1 - Dst.h / 2;
      Picture := Self.Picture;
      Soft := Picture = nil;
      if not Soft then
      begin
        Src.x := 0;
        Src.y := 0;
        Src.w := Picture.Width;
        Src.h := Picture.Height;
        Picture.Shown := Game.Step;
      end;
      { The dot is round: to turn it would only cost time. }
      Angle := 0;
      if not Soft then Angle := Items[i].Angle + Spin * Age;
      Angle := Angle - 360 * Int(Angle / 360);
      Flip := 0;
      Blend := Self.Blend;
      Tint := Part(Byte(Tint1), Byte(Tint2)) or
              Part(Byte(Tint1 shr 8), Byte(Tint2 shr 8)) shl 8 or
              Part(Byte(Tint1 shr 16), Byte(Tint2 shr 16)) shl 16;
      Layer := Self.Layer;
      Inc(Game.ShownCount);
    end;
end;

function ByMaking(A, B: Pointer): Integer;
begin
  Result := CompareValue(TParticles(A).Serial, TParticles(B).Serial);
end;

{ Which of the sources, back to front, is the first not behind this place. }
function TGame.SourceAt(ALayer, ASerial: Int64): Integer;
var
  past, middle: Integer;
begin
  Result := 0;
  past := Sources.Count;
  while Result < past do
  begin
    middle := (Result + past) div 2;
    with TParticles(Sources[middle]) do
      if (Layer < ALayer) or ((Layer = ALayer) and (Serial < ASerial)) then Result := middle + 1
      else past := middle;
  end;
end;

{ First the dead go, of every source, and then what flows comes, the oldest source first. }
procedure TGame.MoveParticles;
var
  i: Integer;
  made: TFPList;
begin
  if Sources.Count = 0 then Exit;
  for i := 0 to Sources.Count - 1 do TParticles(Sources[i]).Grow(Delta);
  made := TFPList.Create;
  try
    made.Assign(Sources);
    made.Sort(@ByMaking);
    for i := 0 to made.Count - 1 do TParticles(made[i]).Give(Delta);
  finally
    made.Free;
  end;
end;

{ What this step shows, from what the sprites are now. }
procedure TGame.Compose;
var
  i, n, col, cols, source: Integer;
  s: TSprite;
  w, h, x, y: Double;
  swap: TCommands;

  { The particles that are behind this sprite, or all that are left. }
  procedure SourcesBefore(ASprite: TSprite);
  var
    p: TParticles;
  begin
    while source < Sources.Count do
    begin
      p := TParticles(Sources[source]);
      if (ASprite <> nil) and ((p.Layer > ASprite.Layer) or
         ((p.Layer = ASprite.Layer) and (p.Serial > ASprite.Serial))) then Exit;
      ShownCount := n;
      p.Show();
      n := ShownCount;
      Inc(source);
    end;
  end;

begin
  Sort();
  Inc(Step);
  n := Order.Count + Particles;
  if Length(ShownSprites) < n then SetLength(ShownSprites, n + n div 2);
  n := 0;
  source := 0;
  for i := 0 to Order.Count - 1 do
  begin
    s := TSprite(Order[i]);
    SourcesBefore(s);
    if not InPlace(s, x, y, w, h) then Continue;
    cols := s.Picture.Width div s.FrameW;
    col := (s.Frame - 1) mod cols;
    with ShownSprites[n] do
    begin
      Picture := s.Picture;
      Soft := False;
      Src.x := col * s.FrameW;
      Src.y := (s.Frame - 1) div cols * s.FrameH;
      Src.w := s.FrameW;
      Src.h := s.FrameH;
      { The centre of a picture with an odd side is its middle pixel, and x, y is that
        pixel: half a pixel off, a smoothed picture would be a blurred one. }
      Dst.x := x - w / 2;
      Dst.y := y - h / 2;
      if (s.Scale = 1) and Odd(s.FrameW) then Dst.x := Dst.x + 0.5;
      if (s.Scale = 1) and Odd(s.FrameH) then Dst.y := Dst.y + 0.5;
      Dst.w := w;
      Dst.h := h;
      Angle := s.Angle;
      Flip := Ord(s.FlipX) * SDL_FLIP_HORIZONTAL + Ord(s.FlipY) * SDL_FLIP_VERTICAL;
      Opacity := s.Opacity;
      Blend := s.Blend;
      Tint := s.Tint;
      Layer := s.Layer;
    end;
    s.Picture.Shown := Step;
    Inc(n);
  end;
  SourcesBefore(nil);
  ShownCount := n;
  ComposeMaps();
  ShownBackground := Background;
  ShownSmooth := Smooth;
  swap := Shown;
  Shown := Drawing;
  Drawing := swap;
  Drawing.Count := 0;
  DrawOpacity := 255;
  FreeUnseen();
end;

{ Pictures no sprite has and this step did not draw, and lines of text it did not. }
procedure TGame.FreeUnseen;
var
  i: Integer;
  t: TGameText;
begin
  for i := Texts.Count - 1 downto 0 do
  begin
    t := TGameText(Texts.Objects[i]);
    if t.Seen < Step then
    begin
      CloseText(t);
      Texts.Delete(i);
    end;
  end;
  for i := Pictures.Count - 1 downto 0 do
    with TGamePicture(Pictures[i]) do
      if (Refs = 0) and (Shown < Step) then Free;
end;

const
  { The pixels are multiplied by their opacity already, and these are the ways for that. }
  BlendModes: array[TBlend] of LongWord = (SDL_BLENDMODE_BLEND_PREMULTIPLIED,
    SDL_BLENDMODE_ADD_PREMULTIPLIED, SDL_BLENDMODE_MUL);

procedure Stamp(R: PSdlRenderer; const D: TDrawn; ASmooth: Boolean);
var
  cr, cg, cb: Byte;
begin
  if D.Picture.Smooth <> Ord(ASmooth) then
  begin
    SDL_SetTextureScaleMode(D.Picture.Texture, Ord(ASmooth));
    D.Picture.Smooth := Ord(ASmooth);
  end;
  if D.Picture.Blend <> BlendModes[D.Blend] then
  begin
    SDL_SetTextureBlendMode(D.Picture.Texture, BlendModes[D.Blend]);
    D.Picture.Blend := BlendModes[D.Blend];
  end;
  Rgb(D.Tint, cr, cg, cb);
  // The pixels carry their opacity in their colour, so the sprite's goes there too.
  SDL_SetTextureColorMod(D.Picture.Texture, cr * D.Opacity div 255, cg * D.Opacity div 255,
                         cb * D.Opacity div 255);
  SDL_SetTextureAlphaMod(D.Picture.Texture, D.Opacity);
  if (D.Angle = 0) and (D.Flip = 0) then
    SDL_RenderTexture(R, D.Picture.Texture, @D.Src, @D.Dst)
  else
    SDL_RenderTextureRotated(R, D.Picture.Texture, @D.Src, @D.Dst, D.Angle, nil, D.Flip);
end;

const
  { A side that goes through the very middle of a pixel may give it to both its triangles.
    Turned and moved by so little, none does. }
  OFF_CENTRE = 0.3;
  OFF_PIXEL = 0.013;

{ A circle's line that is seen through: a line drawn from point to point paints the pixel
  where two meet twice, and here that shows. So each pixel is asked for by itself, an
  eighth of the circle at a time. }
procedure Ring(R: PSdlRenderer; const C: TCommand; AWidth, AHeight: Integer);
var
  dots: array of TSdlFRect;
  n, x, y, atx, aty: Integer;

  procedure Dot(AX, AY: Integer);
  begin
    if (AX < 0) or (AY < 0) or (AX >= AWidth) or (AY >= AHeight) then Exit;
    if n = Length(dots) then SetLength(dots, n * 2 + 64);
    dots[n].x := AX;
    dots[n].y := AY;
    dots[n].w := 1;
    dots[n].h := 1;
    Inc(n);
  end;

  { The four that mirror each other; a side of 0 is its own mirror. }
  procedure Four(AX, AY: Integer);
  begin
    Dot(atx + AX, aty + AY);
    if AX > 0 then Dot(atx - AX, aty + AY);
    if AY > 0 then Dot(atx + AX, aty - AY);
    if (AX > 0) and (AY > 0) then Dot(atx - AX, aty - AY);
  end;

begin
  dots := nil;
  n := 0;
  atx := Floor(C.X);
  aty := Floor(C.Y);
  x := 0;
  y := Round(C.W);
  while x <= y do
  begin
    Four(x, y);
    if x < y then Four(y, x);
    Inc(x);
    y := Round(Sqrt(Max(Sqr(Double(C.W)) - Sqr(Double(x)), 0.0)));
  end;
  if n > 0 then SDL_RenderFillRects(R, @dots[0], n);
end;

{ And a box's four sides, of which none has the corner of another, on the same pixels as
  SDL_RenderRect: a line for each side, from the pixel of one corner to that of the next.
  Without a card SDL takes the pixel a corner is in; a card, the one whose centre is
  nearest, and the lower of two. }
procedure Sides(R: PSdlRenderer; const C: TCommand; ANoCard: Boolean);
var
  far: Single;
  x1, y1, x2, y2: Integer;

  function PixelOf(AValue: Double): Integer;
  begin
    if ANoCard then Result := Floor(AValue) else Result := -Floor(0.5 - AValue);
  end;

  procedure Box(ALeft, ATop, ARight, ABottom: Integer);
  var
    rc: TSdlFRect;
  begin
    if (ARight < ALeft) or (ABottom < ATop) then Exit;
    rc.x := ALeft;
    rc.y := ATop;
    rc.w := ARight - ALeft + 1;
    rc.h := ABottom - ATop + 1;
    SDL_RenderFillRect(R, @rc);
  end;

begin
  far := C.X + C.W - 1;
  x1 := PixelOf(Min(C.X, far));
  x2 := PixelOf(Max(C.X, far));
  far := C.Y + C.H - 1;
  y1 := PixelOf(Min(C.Y, far));
  y2 := PixelOf(Max(C.Y, far));
  Box(x1, y1, x2, y1);
  if y2 > y1 then Box(x1, y2, x2, y2);
  Box(x1, y1 + 1, x1, y2 - 1);
  if x2 > x1 then Box(x2, y1 + 1, x2, y2 - 1);
end;

procedure Circle(R: PSdlRenderer; const C: TCommand);
var
  p: array[0..256] of TSdlFPoint;
  v: array[0..256] of TSdlVertex;
  idx: array[0..767] of LongInt;
  n, i: Integer;
  s, co, from: Double;
  cr, cg, cb: Byte;
begin
  n := EnsureRange(Ceil(4 * Sqrt(C.W)) + 8, 12, 255);
  from := 0;
  if C.Opacity < 255 then from := OFF_CENTRE;
  for i := 0 to n do
  begin
    SinCos(2 * Pi * (i + from) / n, s, co);
    p[i].x := C.X + C.W * co;
    p[i].y := C.Y + C.W * s;
  end;
  if C.Kind = ckCircle then
  begin
    SDL_RenderLines(R, @p[0], n + 1);
    Exit;
  end;
  Rgb(C.Color, cr, cg, cb);
  FillChar(v, SizeOf(v), 0);
  for i := 0 to n do
  begin
    v[i].position := p[i];
    if i = n then
    begin
      v[i].position.x := C.X;
      v[i].position.y := C.Y;
      if C.Opacity < 255 then
      begin
        v[i].position.x := C.X + OFF_PIXEL;
        v[i].position.y := C.Y + OFF_PIXEL * 2;
      end;
    end;
    v[i].color.r := cr / 255;
    v[i].color.g := cg / 255;
    v[i].color.b := cb / 255;
    v[i].color.a := C.Opacity / 255;
  end;
  for i := 0 to n - 1 do
  begin
    idx[i * 3] := n;
    idx[i * 3 + 1] := i;
    idx[i * 3 + 2] := (i + 1) mod n;
  end;
  SDL_RenderGeometry(R, nil, @v[0], n + 1, @idx[0], n * 3);
end;

{ The tiles side by side in one go, sharing their corners: no line can open between two. }
procedure StampMap(R: PSdlRenderer; const M: TShownMap; ASmooth: Boolean);
const
  AT_ONCE = 1024;
var
  v: array of TSdlVertex;
  idx: array of LongInt;
  row, col, n, t, k: Integer;
  u1, v1: Double;

  procedure Send;
  begin
    if n > 0 then SDL_RenderGeometry(R, M.Picture.Texture, @v[0], n * 4, @idx[0], n * 6);
    n := 0;
  end;

begin
  if M.Picture.Smooth <> Ord(ASmooth) then
  begin
    SDL_SetTextureScaleMode(M.Picture.Texture, Ord(ASmooth));
    M.Picture.Smooth := Ord(ASmooth);
  end;
  v := nil;
  idx := nil;
  SetLength(v, AT_ONCE * 4);
  SetLength(idx, AT_ONCE * 6);
  for k := 0 to High(v) do
    with v[k].color do begin r := 1; g := 1; b := 1; a := 1; end;
  for k := 0 to AT_ONCE - 1 do
  begin
    idx[k * 6] := k * 4;
    idx[k * 6 + 1] := k * 4 + 1;
    idx[k * 6 + 2] := k * 4 + 2;
    idx[k * 6 + 3] := k * 4;
    idx[k * 6 + 4] := k * 4 + 2;
    idx[k * 6 + 5] := k * 4 + 3;
  end;
  n := 0;
  for row := 0 to M.Rows - 1 do
    for col := 0 to M.Columns - 1 do
    begin
      t := M.Places[row * M.Columns + col] - 1;
      if t < 0 then Continue;
      u1 := (t mod M.Across) * (M.TileW + 2) + 1;
      v1 := (t div M.Across) * (M.TileH + 2) + 1;
      for k := 0 to 3 do                              // round from the top left
        with v[n * 4 + k] do
        begin
          position.x := M.X + Double(col + Ord(k in [1, 2])) * M.TileW;
          position.y := M.Y + Double(row + Ord(k in [2, 3])) * M.TileH;
          tex_coord.x := (u1 + Ord(k in [1, 2]) * M.TileW) / M.Picture.Width;
          tex_coord.y := (v1 + Ord(k in [2, 3]) * M.TileH) / M.Picture.Height;
        end;
      Inc(n);
      if n = AT_ONCE then Send();
    end;
  Send();
end;

{ The area of the upright box round one that is turned; SDL makes a picture of that size. }
function BoxOf(AWide, AHigh, AAngle: Double): Double;
var
  c, si: Double;
begin
  SinCos(DegToRad(AAngle), si, c);
  c := Abs(c);
  si := Abs(si);
  Result := (AWide * c + AHigh * si) * (AWide * si + AHigh * c);
end;

{ How many pixels of the window one of the game is wide. }
function TGame.WindowTimes: Double;
var
  outw, outh: LongInt;
begin
  Result := 1;
  if SDL_GetRenderOutputSize(Renderer, @outw, @outh) then Result := Min(outw / Width, outh / Height);
end;

{ The last step's picture, onto whatever the renderer draws on now. False when the run's
  time is over. Nobody foretells here what a frame costs: three rounds of prices were
  wrong at one end or the other. The clock is asked before each drawing that is large and
  after so many small ones, so a run ends late by one drawing at the most, and one that
  alone is surely longer than what is left is not begun. ATimes: how many pixels one of the
  game is wide there. The window may be larger than the game, or smaller. }
function TGame.Play(const AWhat: String; ATimes: Double; var E: TPhosphorError): Boolean;
var
  i: Integer;
  since, least, times: Double;

  { Before a drawing. APixels and ALeast: above, LOOK_EVERY and what follows it, in pixels
    of the game. }
  function InTime(APixels, ALeast: Double): Boolean;
  begin
    Result := True;
    if not NoCard or not BudgetActive then Exit;
    since := since + ONE_DRAWING + APixels * Max(times, 1.0);
    least := least + LEAST_DRAWING + ALeast * times;
    if since < LOOK_EVERY then Exit;
    SDL_FlushRenderer(Renderer);                    // what was asked for so far is drawn now
    if not BudgetCharge(BudgetClockEvery) then
    begin
      E := BudgetRefusal(AWhat);
      Exit(False);
    end;
    Result := BudgetLinearOk(AWhat, Trunc(Min(least, 1e12)), MILLI_PER_PAINT, E);
    since := 0;
    least := 0;
  end;

  { The box round a drawing, as much of it as is in the game. }
  function Room(const C: TCommand): Double;
  var
    left, top, right, bottom: Double;
  begin
    if C.Kind = ckText then Exit(Double(Length(C.Text)) * 64);
    left := C.X;
    top := C.Y;
    right := C.W;                                   // of a line, its other end
    bottom := C.H;
    case C.Kind of
      ckRect, ckFillRect: begin right := left + C.W; bottom := top + C.H; end;
      ckCircle, ckFillCircle:
      begin
        left := left - C.W; right := left + 2.0 * C.W;
        top := top - C.W; bottom := top + 2.0 * C.W;
      end;
      ckPicture: begin right := left + C.Picture.Width; bottom := top + C.Picture.Height; end;
    end;
    Result := Max(0.0, Min(Max(left, right), 1.0 * Width) - Max(Min(left, right), 0.0) + 1) *
              Max(0.0, Min(Max(top, bottom), 1.0 * Height) - Max(Min(top, bottom), 0.0) + 1);
  end;

var
  cr, cg, cb: Byte;
  rc: TSdlFRect;
  d: TDrawn;
  area, sure: Double;
  nextmap: Integer;

  { The dot, as large as it is painted or the next larger: one that is stretched is not round. }
  procedure PickDot(var ADrawn: TDrawn);
  var
    n: Integer;
  begin
    n := 0;
    while (n < DOT_SIZES - 1) and (2 shl n < ADrawn.Dst.w * ATimes) do Inc(n);
    ADrawn.Picture := Dots[n];
    ADrawn.Src.x := 0;
    ADrawn.Src.y := 0;
    ADrawn.Src.w := Dots[n].Width;
    ADrawn.Src.h := Dots[n].Height;
  end;

  { The maps that are behind this sprite and not yet drawn. }
  function MapsBefore(ASprite: Integer): Boolean;
  begin
    Result := True;
    while (nextmap <= High(ShownMaps)) and (ShownMaps[nextmap].Before <= ASprite) do
    begin
      with ShownMaps[nextmap] do
        if not InTime(Double(Columns) * TileW * Rows * TileH * SPRITE_PIXEL, 0) then Exit(False);
      StampMap(Renderer, ShownMaps[nextmap], ShownSmooth);
      Inc(nextmap);
    end;
  end;

begin
  SDL_SetRenderDrawBlendMode(Renderer, SDL_BLENDMODE_NONE);
  Rgb(ShownBackground, cr, cg, cb);
  SDL_SetRenderDrawColor(Renderer, cr, cg, cb, 255);
  SDL_RenderClear(Renderer);
  since := 0;
  least := 0;
  times := Sqr(ATimes);
  nextmap := 0;
  for i := 0 to ShownCount - 1 do
  begin
    if not MapsBefore(i) then Exit(False);
    with ShownSprites[i] do
    begin
      area := Double(Dst.w) * Dst.h;
      { By a quarter, or a half, a turn costs little more than none. }
      if (Angle = 0) or (Frac(Angle / 90) = 0) then sure := 0 else sure := area * LEAST_TURNED;
      if not InTime((area + BoxOf(Dst.w, Dst.h, Angle)) * SPRITE_PIXEL, sure) then Exit(False);
    end;
    if ShownSprites[i].Soft then PickDot(ShownSprites[i]);
    Stamp(Renderer, ShownSprites[i], ShownSmooth or ShownSprites[i].Soft);
  end;
  if not MapsBefore(ShownCount) then Exit(False);
  for i := 0 to Shown.Count - 1 do
    with Shown.Items[i] do
    begin
      if Opacity = 0 then Continue;
      area := Room(Shown.Items[i]);
      if Kind = ckFillCircle then sure := area * LEAST_FULL_CIRCLE else sure := 0;
      if not InTime(area * DRAWN_PIXEL, sure) then Exit(False);
      if Kind = ckPicture then
      begin
        d.Picture := Picture;
        d.Src.x := 0; d.Src.y := 0; d.Src.w := Picture.Width; d.Src.h := Picture.Height;
        d.Dst := d.Src; d.Dst.x := X; d.Dst.y := Y;
        d.Angle := 0; d.Flip := 0; d.Opacity := Opacity; d.Tint := Color;
        d.Blend := blNormal;
        Stamp(Renderer, d, ShownSmooth);
        Continue;
      end;
      Rgb(Color, cr, cg, cb);
      SDL_SetRenderDrawColor(Renderer, cr, cg, cb, Opacity);
      if Opacity < 255 then SDL_SetRenderDrawBlendMode(Renderer, SDL_BLENDMODE_BLEND)
      else SDL_SetRenderDrawBlendMode(Renderer, SDL_BLENDMODE_NONE);
      rc.x := X; rc.y := Y; rc.w := W; rc.h := H;
      case Kind of
        ckLine: SDL_RenderLine(Renderer, X, Y, W, H);
        ckRect: if Opacity < 255 then Sides(Renderer, Shown.Items[i], NoCard) else SDL_RenderRect(Renderer, @rc);
        ckFillRect: SDL_RenderFillRect(Renderer, @rc);
        ckCircle, ckFillCircle:
          if (Kind = ckCircle) and (Opacity < 255) then Ring(Renderer, Shown.Items[i], Width, Height)
          else Circle(Renderer, Shown.Items[i]);
        ckText: SDL_RenderDebugText(Renderer, X, Y, PAnsiChar(Text));
      end;
    end;
  Result := InTime(LOOK_EVERY, 0);
end;

// --- input -------------------------------------------------------------------

function MouseButton(ASdl: Integer): Integer;
begin
  case ASdl of                      // SDL counts left, middle, right
    1: Result := 1;
    2: Result := 3;
    3: Result := 2;
    4, 5: Result := ASdl;
  else Result := 0;
  end;
end;

function PadAt(AId: LongWord): Integer;
begin
  for Result := 0 to High(GPads) do
    if GPads[Result].Id = AId then Exit;
  Result := -1;
end;

procedure TGame.ReadInput;
var
  ev: TSdlEvent;
  b, i: Integer;
  p: TPad;
begin
  FillChar(GKeyHit, SizeOf(GKeyHit), 0);
  FillChar(GMouseHit, SizeOf(GMouseHit), 0);
  GWheel := 0;
  for i := 0 to High(GPads) do FillChar(GPads[i].Hit, SizeOf(GPads[i].Hit), 0);
  while SDL_PollEvent(@ev) do
    case ev.typ of
      SDL_EVENT_QUIT, SDL_EVENT_WINDOW_CLOSE_REQUESTED: Closed := True;
      SDL_EVENT_WINDOW_FOCUS_LOST:
        begin                       // what is let go elsewhere is never told here
          FillChar(GKeyDown, SizeOf(GKeyDown), 0);
          FillChar(GMouseDown, SizeOf(GMouseDown), 0);
        end;
      SDL_EVENT_KEY_DOWN, SDL_EVENT_KEY_UP:
        if ev.key.scancode < SDL_SCANCODES then
        begin
          if (ev.typ = SDL_EVENT_KEY_DOWN) and not ev.key.rep then GKeyHit[ev.key.scancode] := True;
          GKeyDown[ev.key.scancode] := ev.typ = SDL_EVENT_KEY_DOWN;
        end;
      SDL_EVENT_MOUSE_MOTION:
        begin
          SDL_ConvertEventToRenderCoordinates(Renderer, @ev);
          GMouseX := ev.motion.x;
          GMouseY := ev.motion.y;
        end;
      SDL_EVENT_MOUSE_BUTTON_DOWN, SDL_EVENT_MOUSE_BUTTON_UP:
        begin
          SDL_ConvertEventToRenderCoordinates(Renderer, @ev);
          GMouseX := ev.button.x;
          GMouseY := ev.button.y;
          b := MouseButton(ev.button.button);
          if b > 0 then
          begin
            GMouseDown[b] := ev.typ = SDL_EVENT_MOUSE_BUTTON_DOWN;
            if GMouseDown[b] then GMouseHit[b] := True;
          end;
        end;
      SDL_EVENT_MOUSE_WHEEL: GWheel := GWheel + ev.wheel.y;
      SDL_EVENT_GAMEPAD_ADDED:
        if (Length(GPads) < MOST_PADS) and (PadAt(ev.pad.which) < 0) then
        begin
          FillChar(p, SizeOf(p), 0);
          p.Id := ev.pad.which;
          p.Device := SDL_OpenGamepad(p.Id);
          if p.Device <> nil then
          begin
            SetLength(GPads, Length(GPads) + 1);
            GPads[High(GPads)] := p;
          end;
        end;
      SDL_EVENT_GAMEPAD_REMOVED:
        begin
          b := PadAt(ev.pad.which);
          if b >= 0 then
          begin
            SDL_CloseGamepad(GPads[b].Device);
            for i := b to High(GPads) - 1 do GPads[i] := GPads[i + 1];
            SetLength(GPads, Length(GPads) - 1);
          end;
        end;
      SDL_EVENT_GAMEPAD_BUTTON_DOWN, SDL_EVENT_GAMEPAD_BUTTON_UP:
        begin
          b := PadAt(ev.pad.which);
          if (b >= 0) and (ev.pad.button <= High(GPads[b].Down)) then
          begin
            GPads[b].Down[ev.pad.button] := ev.typ = SDL_EVENT_GAMEPAD_BUTTON_DOWN;
            if GPads[b].Down[ev.pad.button] then GPads[b].Hit[ev.pad.button] := True;
          end;
        end;
    end;
end;

const
  { Names a person types beside SDL's own. The second is the key on the other side. }
  KeyAlias: array[0..10, 0..2] of String = (
    ('enter', 'Return', ''), ('esc', 'Escape', ''),
    ('shift', 'Left Shift', 'Right Shift'), ('ctrl', 'Left Ctrl', 'Right Ctrl'),
    ('control', 'Left Ctrl', 'Right Ctrl'), ('alt', 'Left Alt', 'Right Alt'),
    ('pgup', 'PageUp', ''), ('pgdn', 'PageDown', ''), ('del', 'Delete', ''),
    ('ins', 'Insert', ''), ('caps', 'CapsLock', ''));

function KeyAsked(const AWhat: String; const A: TValue; AHit: Boolean;
                  out E: TPhosphorError): TValue;
var
  names: array[0..1] of String;
  i, sc: Integer;
  key: LongWord;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := ValBool(False);
  if GGame = nil then begin GameFail(GAME_ERR_HANDLE, AWhat + ': no game is open'); Exit; end;
  if not BudgetLinearOk(AWhat, Length(A.Str), BudgetMilliRewrite, E) then Exit;
  names[0] := A.Str;
  names[1] := '';
  for i := 0 to High(KeyAlias) do
    if SameText(KeyAlias[i, 0], A.Str) then
    begin
      names[0] := KeyAlias[i, 1];
      names[1] := KeyAlias[i, 2];
      Break;
    end;
  traps := SdlEnter();
  try
    for i := 0 to 1 do
    begin
      if (i > 0) and (names[i] = '') then Break;
      key := SDL_GetKeyFromName(PAnsiChar(names[i]));
      if key = 0 then begin Bad(AWhat, 'no key is called "' + A.Str + '"', E); Exit; end;
      sc := SDL_GetScancodeFromKey(key, nil);
      if (sc > 0) and (sc < SDL_SCANCODES) and
         ((AHit and GKeyHit[sc]) or (not AHit and GKeyDown[sc])) then Result := ValBool(True);
    end;
  finally
    SdlLeave(traps);
  end;
end;

function f_keydown(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := KeyAsked('key_down?', A[0], False, E);
end;

function f_keyhit(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := KeyAsked('key_hit?', A[0], True, E);
end;

function f_mousex(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValDouble(GMouseX);
end;

function f_mousey(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValDouble(GMouseY);
end;

function f_mousewheel(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValDouble(GWheel);
end;

function ButtonAsked(const AWhat: String; const A: TValue; AHit: Boolean;
                     out E: TPhosphorError): TValue;
var
  n: Integer;
begin
  E := NoError();
  Result := ValBool(False);
  n := ArgI32(A);
  if (n < 1) or (n > 5) then
    Bad(AWhat, 'a mouse button is 1 (left), 2 (right), 3 (middle), 4 or 5', E)
  else if AHit then Result := ValBool(GMouseHit[n])
  else Result := ValBool(GMouseDown[n]);
end;

function f_mousedown(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := ButtonAsked('mouse_down?', A[0], False, E);
end;

function f_mousehit(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := ButtonAsked('mouse_hit?', A[0], True, E);
end;

const
  { In SDL's own order. }
  PadButtons: array[0..14] of String = ('south', 'east', 'west', 'north', 'back', 'guide',
    'start', 'leftstick', 'rightstick', 'leftshoulder', 'rightshoulder',
    'up', 'down', 'left', 'right');
  PadAxes: array[0..5] of String = ('leftx', 'lefty', 'rightx', 'righty',
    'lefttrigger', 'righttrigger');

function NamedIn(const ANames: array of String; const AName: String): Integer;
begin
  for Result := 0 to High(ANames) do
    if SameText(ANames[Result], AName) then Exit;
  Result := -1;
end;

function Listed(const ANames: array of String): String;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(ANames) do
  begin
    if i > 0 then Result := Result + ', ';
    Result := Result + ANames[i];
  end;
end;

function f_padcount(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValInt(Length(GPads));
end;

{ A pad that is not there presses nothing: it may be plugged in later. }
function PadAsked(const AWhat: String; const A: array of TValue; AHit: Boolean;
                  out E: TPhosphorError): TValue;
var
  p: Int64;
  b: Integer;
begin
  E := NoError();
  Result := ValBool(False);
  if not BudgetLinearOk(AWhat, Length(A[1].Str), BudgetMilliRewrite, E) then Exit;
  b := NamedIn(PadButtons, A[1].Str);
  if b < 0 then
  begin
    Bad(AWhat, 'no pad button is called "' + A[1].Str + '"; they are ' + Listed(PadButtons), E);
    Exit;
  end;
  p := ArgI64(A[0]);
  if p < 1 then begin Bad(AWhat, 'the first pad is 1', E); Exit; end;
  if p > Length(GPads) then Exit;
  if AHit then Result := ValBool(GPads[p - 1].Hit[b])
  else Result := ValBool(GPads[p - 1].Down[b]);
end;

function f_paddown(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := PadAsked('pad_down?', A, False, E);
end;

function f_padhit(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := PadAsked('pad_hit?', A, True, E);
end;

function f_padaxis(const A: array of TValue; out E: TPhosphorError): TValue;
var
  p: Int64;
  x: Integer;
  v: Double;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := ValDouble(0);
  if not BudgetLinearOk('pad_axis', Length(A[1].Str), BudgetMilliRewrite, E) then Exit;
  x := NamedIn(PadAxes, A[1].Str);
  if x < 0 then
  begin
    Bad('pad_axis', 'no pad axis is called "' + A[1].Str + '"; they are ' + Listed(PadAxes), E);
    Exit;
  end;
  p := ArgI64(A[0]);
  if p < 1 then begin Bad('pad_axis', 'the first pad is 1', E); Exit; end;
  if p > Length(GPads) then Exit;
  traps := SdlEnter();
  try
    v := EnsureRange(SDL_GetGamepadAxis(GPads[p - 1].Device, x) / 32767, -1, 1);
  finally
    SdlLeave(traps);
  end;
  if (x < 4) and (Abs(v) < STICK_REST) then v := 0;
  Result := ValDouble(v);
end;

{ False when that pad is not there or has no motors. }
function f_padrumble(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'pad_rumble?';
var
  p: Int64;
  strength, seconds: Double;
  force: Word;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := ValBool(False);
  if not Num(WHAT, 'the strength', A[1], 0, 1, strength, E) or
     not Num(WHAT, 'the seconds', A[2], 0, 10, seconds, E) then Exit;
  p := ArgI64(A[0]);
  if p < 1 then begin Bad(WHAT, 'the first pad is 1', E); Exit; end;
  if p > Length(GPads) then Exit;
  force := Round(strength * 65535);
  if Round(seconds * 1000) = 0 then force := 0;      // for SDL, no time is without end
  traps := SdlEnter();
  try
    Result := ValBool(SDL_RumbleGamepad(GPads[p - 1].Device, force, force, Round(seconds * 1000)));
  finally
    SdlLeave(traps);
  end;
end;

// --- the window --------------------------------------------------------------

function f_available(const A: array of TValue; out E: TPhosphorError): TValue;
var
  why: String;
begin
  E := NoError();
  Result := ValBool(SdlLoad(why));
end;

{ A game drawn in 320 by 240 is a stamp on a screen of today. It begins at the largest whole
  multiple that leaves a tenth of the screen free, for the title and the taskbar: whole, so
  that every pixel of the game is as large as the others. One larger than the screen shrinks. }
procedure GameWindowSize(AWidth, AHeight, AScreenW, AScreenH: Integer; out AWinW, AWinH: Integer);
var
  times: Double;
begin
  AWinW := AWidth;
  AWinH := AHeight;
  if (AScreenW < 1) or (AScreenH < 1) then Exit;
  times := Min(AScreenW * 0.9 / AWidth, AScreenH * 0.9 / AHeight);
  if times >= 1 then times := Trunc(times);
  AWinW := Max(1, Trunc(AWidth * times));
  AWinH := Max(1, Trunc(AHeight * times));
end;

function f_open(const A: array of TValue; out E: TPhosphorError): TValue;
var
  g: TGame;
  w, h: Double;
  why, driver: String;
  mode: PSdlDisplayMode;
  winw, winh: Integer;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameNothing();
  if not Num('game_open@', 'the width', A[1], 1, LARGEST, w, E) then Exit;
  if not Num('game_open@', 'the height', A[2], 1, LARGEST, h, E) then Exit;
  if GGame <> nil then
  begin
    Bad('game_open@', 'a game is open already; close it with game_close@ first', E);
    Exit;
  end;
  if Assigned(GameMayOpen) and not GameMayOpen(E) then Exit;
  if not SdlLoad(why) then
  begin
    GameFail(GAME_ERR_SDL, 'game_open@: ' + why);
    if Assigned(GameCome) then GameCome(why);
    Exit;
  end;
  g := TGame.Create;
  g.Title := A[0].Str;
  g.Width := Round(w);
  g.Height := Round(h);
  traps := SdlEnter();
  try
    SDL_SetHint('SDL_NO_SIGNAL_HANDLERS', '1');     // Ctrl+C is the host's
    SDL_SetHint('SDL_APP_NAME', PAnsiChar(A[0].Str));
    if not SDL_Init(SDL_INIT_VIDEO) then
    begin
      GameFail(GAME_ERR_SCREEN, 'game_open@: this machine shows no window: ' + String(SDL_GetError()));
      FreeAndNil(g);
      Exit;
    end;
    driver := String(SDL_GetCurrentVideoDriver());
    { What SDL settles for where there is no display. A game nobody can see is not what
      was asked, unless it was asked by name. }
    if ((driver = 'offscreen') or (driver = 'dummy')) and
       not GameUnseen and (GetEnvironmentVariable('SDL_VIDEO_DRIVER') = '') then
    begin
      GameFail(GAME_ERR_SCREEN, 'game_open@: this machine has no display');
      FreeAndNil(g);
      Exit;
    end;
    SDL_Init(SDL_INIT_GAMEPAD);                     // without it there are no pads, and that is all
    winw := g.Width;
    winh := g.Height;
    mode := SDL_GetCurrentDisplayMode(SDL_GetPrimaryDisplay());
    if mode <> nil then GameWindowSize(g.Width, g.Height, mode^.w, mode^.h, winw, winh);
    g.Window := SDL_CreateWindow(PAnsiChar(A[0].Str), winw, winh, SDL_WINDOW_RESIZABLE);
    if g.Window <> nil then g.Renderer := SDL_CreateRenderer(g.Window, nil);
    if (g.Renderer = nil) or
       not SDL_SetRenderLogicalPresentation(g.Renderer, g.Width, g.Height,
                                            SDL_LOGICAL_PRESENTATION_LETTERBOX) then
    begin
      SdlFailed('game_open@');
      FreeAndNil(g);
      Exit;
    end;
    g.NoCard := String(SDL_GetRendererName(g.Renderer)) = 'software';
    { With no graphics card a step takes time by the pixel of the window. }
    if g.NoCard and (winw > g.Width) then
    begin
      SDL_SetWindowSize(g.Window, g.Width, g.Height);
      SDL_SetWindowPosition(g.Window, $2FFF0000, $2FFF0000);          // in the middle again
    end;
    SDL_SetRenderVSync(g.Renderer, 0);              // the pace is ours, on every monitor
    SDL_RaiseWindow(g.Window);
    g.Due := SDL_GetTicksNS();
  finally
    SdlLeave(traps);
  end;
  g.Delta := 1 / 60;
  GGame := g;
  if Assigned(GameCome) then GameCome('');
  g.Hnd := RegisterHandle(g);
  Result := ValHandle(g.Hnd);
end;

function f_step(const A: array of TValue; out E: TPhosphorError): TValue;
var
  g: TGame;
  now: QWord;
  i: Integer;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := ValBool(False);
  if not GameOf('game_step?', A[0], g) then Exit;
  if Assigned(GameMayStep) and not GameMayStep(E) then Exit;
  if g.Closed then Exit;
  if not BudgetLinearOk('game_step?', g.Sprites.Count + g.Drawing.Count + 1, MILLI_PER_DRAW, E) or
     not BudgetLinearOk('game_step?', g.TilesInSight(), MILLI_PER_TILE, E) or
     not BudgetLinearOk('game_step?', Int64(g.Sources.Count) + g.Particles, MILLI_PER_PARTICLE, E) then Exit;
  if g.RepeatedInSight() > MOST_REPEATED then
  begin
    Bad('game_step?', Format('the maps that repeat show more than %d tiles', [MOST_REPEATED]), E);
    Exit;
  end;
  traps := SdlEnter();
  try
    g.Sort();
    g.Compose();
    if not g.Play('game_step?', g.WindowTimes(), E) then Exit;
    if not SDL_RenderPresent(g.Renderer) then SdlFailed('game_step?');
    now := SDL_GetTicksNS();
    g.Due := g.Due + FRAME_NS;
    if g.Due > now then
    begin
      { One frame, so at most 17 ms: the budget's own slice. }
      if g.Due - now > FRAME_NS then g.Due := now + FRAME_NS;
      if BudgetActive and
         not BudgetCharge(Int64(g.Due - now) div 1000 * BudgetUnitsPerMs div 1000) then
      begin
        E := BudgetRefusal('game_step?');
        Exit;
      end;
      SDL_DelayPrecise(g.Due - now);
      now := SDL_GetTicksNS();
    end
    else
      g.Due := now;                                 // late: no hurry to catch up
    g.ReadInput();
  finally
    SdlLeave(traps);
  end;
  { Unseen, every step is a sixtieth of a second, however long this machine took. }
  if GameUnseen then g.Delta := 1 / 60
  else if g.Stepped > 0 then g.Delta := Min((now - g.Stepped) / 1e9, LONGEST_DELTA);
  g.Stepped := now;
  if Assigned(GameStepped) then
  begin
    traps := SdlEnter();
    GameStepped(g.Delta);
    SdlLeave(traps);
  end;
  if g.FpsFrom = 0 then g.FpsFrom := now
  else
  begin
    Inc(g.FpsFrames);
    if now - g.FpsFrom >= 500000000 then
    begin
      g.Fps := g.FpsFrames * 1e9 / (now - g.FpsFrom);
      g.FpsFrom := now;
      g.FpsFrames := 0;
    end;
  end;
  for i := 0 to g.Order.Count - 1 do TSprite(g.Order[i]).Animate(g.Delta);
  for i := 0 to g.Maps.Count - 1 do TTileMap(g.Maps[i]).Animate(g.Delta);
  g.MoveParticles();
  if Assigned(GameLooked) then GameLooked();
  Result := ValBool(not g.Closed);
end;

function f_close(const A: array of TValue; out E: TPhosphorError): TValue;
var
  g: TGame;
  i: Integer;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf('game_close@', A[0], g) then Exit;
  if not BudgetLinearOk('game_close@', g.Sprites.Count + g.Maps.Count + g.Sources.Count, MILLI_PER_DRAW, E) then Exit(A[0]);
  for i := g.Sprites.Count - 1 downto 0 do
    if (i < g.Sprites.Count) and (g.Sprites[i] <> nil) then FreeHandle(TSprite(g.Sprites[i]).Hnd);
  for i := g.Maps.Count - 1 downto 0 do FreeHandle(TTileMap(g.Maps[i]).Hnd);
  for i := g.Sources.Count - 1 downto 0 do FreeHandle(TParticles(g.Sources[i]).Hnd);
  for i := g.Fonts.Count - 1 downto 0 do FreeHandle(TGameFont(g.Fonts[i]).Hnd);
  if Assigned(GameClosing) then GameClosing(True);
  FreeHandle(g.Hnd);
  Result := ValHandle(0);
end;

function f_delta(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame;
begin
  E := NoError();
  if GameOf('game_delta', A[0], g) then Result := ValDouble(g.Delta) else Result := ValDouble(0);
end;

function f_fps(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame;
begin
  E := NoError();
  if GameOf('game_fps', A[0], g) then Result := ValDouble(g.Fps) else Result := ValDouble(0);
end;

function f_width(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame;
begin
  E := NoError();
  if GameOf('game_width', A[0], g) then Result := ValInt(g.Width) else Result := ValInt(0);
end;

function f_height(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame;
begin
  E := NoError();
  if GameOf('game_height', A[0], g) then Result := ValInt(g.Height) else Result := ValInt(0);
end;

function f_background(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if GameOf('game_background@', A[0], g) then g.Background := GameColor(A[1]);
end;

function f_smooth(const A: array of TValue; out E: TPhosphorError): TValue;
var g: TGame;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if GameOf('game_smooth@', A[0], g) then g.Smooth := ArgOn(A[1]);
end;

function f_fullscreen(const A: array of TValue; out E: TPhosphorError): TValue;
var
  g: TGame;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf('game_fullscreen@', A[0], g) then Exit;
  traps := SdlEnter();
  try
    if not SDL_SetWindowFullscreen(g.Window, ArgOn(A[1])) then SdlFailed('game_fullscreen@');
  finally
    SdlLeave(traps);
  end;
end;

function f_camera(const A: array of TValue; out E: TPhosphorError): TValue;
var
  g: TGame;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf('game_camera@', A[0], g) then Exit;
  if not Place('game_camera@', A[1], A[2], x, y, E) then Exit;
  g.CameraX := x;
  g.CameraY := y;
end;

// --- files -------------------------------------------------------------------

function PathOf(const AName: String): String;
var
  absolute: Boolean;
begin
  absolute := (AName <> '') and (AName[1] in AllowDirectorySeparators);
  {$IFDEF WINDOWS}
  absolute := absolute or ((Length(AName) > 1) and (AName[2] = ':'));
  {$ENDIF}
  if absolute or (AName = '') then Result := AName else Result := GameFolder + AName;
end;

function f_folder(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  E := NoError();
  Result := ValStr(GameFolder);
end;

{ The bytes of a file the program names. False is game_error() or E. }
function LoadBytes(const AWhat, AName: String; out ABytes: RawByteString;
                   var E: TPhosphorError): Boolean;
var
  path: String;
  fs: TStream;
  len: Int64;
begin
  Result := False;
  ABytes := '';
  path := PathOf(AName);
  if not BudgetLinearOk(AWhat, Length(path), BudgetMilliOs, E) then Exit;
  if not SandboxAllows(path, puRead) then
  begin
    GameFail(GAME_ERR_FILE, AWhat + ': "' + path + '" is outside what this program may read');
    Exit;
  end;
  if not FileExists(path) or (IoSpecialKind(path) <> '') then
  begin
    GameFail(GAME_ERR_FILE, AWhat + ': there is no file "' + path + '"');
    Exit;
  end;
  try
    fs := OpenToRead(path);
    try
      len := fs.Size;
      if GLedger + len > LEDGER_BYTES then
      begin
        Bad(AWhat, 'a game''s files and pictures may hold 1024 MB, and "' + path + '" does not fit in what is left', E);
        Exit;
      end;
      if not BudgetLinearOk(AWhat, len, BudgetMilliCopy, E) then Exit;
      SetLength(ABytes, len);
      if len > 0 then fs.ReadBuffer(ABytes[1], len);
      Result := True;
    finally
      fs.Free;
    end;
  except
    on EStreamError do
      GameFail(GAME_ERR_FILE, AWhat + ': "' + path + '" cannot be read');
  end;
end;

{ False with no error in E: SDL refused, and game_error says so. }
function PngOfGame(const WHAT: String; g: TGame; ATimes: Integer; out png: RawByteString;
                   out E: TPhosphorError): Boolean;
var
  target: PSdlTexture;
  got, rgba: PSdlSurface;
  pix: TPicturePixels;
  y, wide, high: Integer;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := False;
  png := '';
  wide := g.Width * ATimes;
  high := g.Height * ATimes;
  if not GamePictureFits(WHAT, wide, high, E) then Exit;
  pix := TPicturePixels.Create(wide, high);
  try
    got := nil;
    rgba := nil;
    traps := SdlEnter();
    try
      target := SDL_CreateTexture(g.Renderer, SDL_PIXELFORMAT_RGBA32,
                                  SDL_TEXTUREACCESS_TARGET, wide, high);
      if target <> nil then
      begin
        SDL_SetRenderTarget(g.Renderer, target);
        if ATimes > 1 then                             // the target's own, not the window's
          SDL_SetRenderLogicalPresentation(g.Renderer, g.Width, g.Height, SDL_LOGICAL_PRESENTATION_LETTERBOX);
        if g.Play(WHAT, ATimes, E) then got := SDL_RenderReadPixels(g.Renderer, nil);
        SDL_SetRenderTarget(g.Renderer, nil);
        SDL_DestroyTexture(target);
      end;
      if got <> nil then rgba := SDL_ConvertSurface(got, SDL_PIXELFORMAT_RGBA32);
      if E.Code <> peNone then
      else if (rgba = nil) or (rgba^.w <> wide) or (rgba^.h <> high) then
        SdlFailed(WHAT)
      else
        for y := 0 to high - 1 do
          Move((PByte(rgba^.pixels) + Int64(y) * rgba^.pitch)^, pix.Data[Int64(y) * wide * 4],
               wide * 4);
    finally
      if got <> nil then SDL_DestroySurface(got);
      SdlLeave(traps);
    end;
    if rgba = nil then Exit;
    traps := SdlEnter();
    SDL_DestroySurface(rgba);
    SdlLeave(traps);
    png := PngOf(pix);                 // whole, before the old file goes
  finally
    pix.Free;
  end;
  Result := True;
end;

function GameShows(out APng: RawByteString; out AWide, AHigh: Integer; out ATitle: String): Boolean;
var
  e: TPhosphorError;
begin
  APng := '';
  AWide := 0;
  AHigh := 0;
  ATitle := '';
  if GGame = nil then Exit(False);
  AWide := GGame.Width;
  AHigh := GGame.Height;
  ATitle := GGame.Title;
  Result := PngOfGame('phosphor look', GGame, 1, APng, e);
end;

procedure GamePress(const AName: String; ADown: Boolean);
var
  i, sc: Integer;
  name: String;
  key: LongWord;
  ev: TSdlEvent;
  traps: TSdlTraps;
begin
  if GGame = nil then Exit;
  name := AName;
  for i := 0 to High(KeyAlias) do
    if SameText(KeyAlias[i, 0], AName) then name := KeyAlias[i, 1];
  traps := SdlEnter();
  try
    key := SDL_GetKeyFromName(PAnsiChar(name));
    sc := SDL_GetScancodeFromKey(key, nil);
    if (key = 0) or (sc <= 0) then Exit;
    ev := Default(TSdlEvent);
    if ADown then ev.typ := SDL_EVENT_KEY_DOWN else ev.typ := SDL_EVENT_KEY_UP;
    ev.key.scancode := sc;
    ev.key.key := key;
    ev.key.down := ADown;
    SDL_PushEvent(@ev);
  finally
    SdlLeave(traps);
  end;
end;

{ With no window named, SDL leaves the place as it is: in pixels of the game. }
procedure GameClick(X, Y: Integer);
var
  ev: TSdlEvent;
  traps: TSdlTraps;

  procedure Push(AKind: LongWord);
  begin
    ev := Default(TSdlEvent);
    ev.typ := AKind;
    ev.button.button := 1;
    ev.button.down := AKind = SDL_EVENT_MOUSE_BUTTON_DOWN;
    ev.button.clicks := 1;
    ev.button.x := X;
    ev.button.y := Y;
    SDL_PushEvent(@ev);
  end;

begin
  if GGame = nil then Exit;
  traps := SdlEnter();
  try
    Push(SDL_EVENT_MOUSE_BUTTON_DOWN);
    Push(SDL_EVENT_MOUSE_BUTTON_UP);
  finally
    SdlLeave(traps);
  end;
end;
function GameSaveTimes(const A: array of TValue; ATimes: Integer; out E: TPhosphorError): TValue;
const
  WHAT = 'game_save@';
var
  g: TGame;
  path: String;
  png: RawByteString;
  fs: TFileStream;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf(WHAT, A[0], g) then Exit;
  path := PathOf(A[1].Str);
  if LowerCase(ExtractFileExt(path)) <> '.png' then
  begin
    Bad(WHAT, 'the name must end in .png', E);
    Exit;
  end;
  if not BudgetLinearOk(WHAT, Length(path), BudgetMilliOs, E) then Exit;
  if (not SandboxAllows(path, puWrite)) or (IoSpecialKind(path) <> '') then
  begin
    GameFail(GAME_ERR_FILE, WHAT + ': this program may not write "' + path + '"');
    Exit;
  end;
  if not PngOfGame(WHAT, g, ATimes, png, E) then Exit;
  try
    fs := TFileStream.Create(path, fmCreate);
    try
      fs.WriteBuffer(png[1], Length(png));
    finally
      fs.Free;
    end;
  except
    on EStreamError do GameFail(GAME_ERR_FILE, WHAT + ': "' + path + '" cannot be written');
  end;
end;

function f_save(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := GameSaveTimes(A, 1, E);
end;

// --- sprites -----------------------------------------------------------------

type
  TFits = class
    What: String;
    E: TPhosphorError;
    procedure Ask(AWidth, AHeight: Int64);
    procedure Work(ATens: Int64);
  end;

procedure TFits.Ask(AWidth, AHeight: Int64);
begin
  if not GamePictureFits(What, AWidth, AHeight, E) then
    raise EPictureRefused.Create(E.Message);
end;

procedure TFits.Work(ATens: Int64);
begin
  if not BudgetLinearOk(What, ATens, MILLI_PER_SVG, E) then
    raise EPictureRefused.Create(E.Message);
end;

function f_svg(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'sprite_svg@';
var
  g: TGame;
  bytes: RawByteString;
  fits: TFits;
  pix: TPicturePixels;
  w, h: Double;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf(WHAT, A[0], g) then Exit;
  if not Num(WHAT, 'the width', A[2], 0, LARGEST, w, E) or
     not Num(WHAT, 'the height', A[3], 0, LARGEST, h, E) then Exit;
  if not LoadBytes(WHAT, A[1].Str, bytes, E) then Exit;
  pix := nil;
  fits := TFits.Create;
  try
    fits.What := WHAT;
    fits.E := NoError();
    try
      pix := ReadSvg(bytes, w, h, @fits.Ask, @fits.Work);
    except
      on X: EPictureRefused do
      begin
        E := fits.E;
        if E.Code = peNone then Bad(WHAT, X.Message, E);
        Exit;
      end;
    end;
    if pix = nil then
      GameFail(GAME_ERR_CONTENT, WHAT + ': "' + PathOf(A[1].Str) + '" is not an SVG, or it is damaged')
    else
      Result := GameSpriteOf(WHAT, A[0].Hnd, pix, E);
  finally
    pix.Free;
    fits.Free;
  end;
end;

{ The pixels of a file; nil with E, or with game_error(). }
function PixelsOf(const AWhat, AName: String; var E: TPhosphorError): TPicturePixels;
var
  bytes: RawByteString;
  fits: TFits;
begin
  Result := nil;
  if not LoadBytes(AWhat, AName, bytes, E) then Exit;
  fits := TFits.Create;
  try
    fits.What := AWhat;
    fits.E := NoError();
    try
      Result := ReadPicture(bytes, @fits.Ask);
    except
      on EPictureRefused do
      begin
        E := fits.E;
        if E.Code = peNone then Bad(AWhat, 'the picture is too large', E);
        Exit;
      end;
    end;
    if Result = nil then
      GameFail(GAME_ERR_CONTENT, AWhat + ': "' + PathOf(AName) +
               '" is not a PNG, JPEG, BMP or GIF picture, or it is damaged');
  finally
    fits.Free;
  end;
end;

function f_sprite(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'sprite@';
var
  g: TGame;
  pix: TPicturePixels;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf(WHAT, A[0], g) then Exit;
  pix := PixelsOf(WHAT, A[1].Str, E);
  if pix = nil then Exit;
  try
    Result := GameSpriteOf(WHAT, A[0].Hnd, pix, E);
  finally
    pix.Free;
  end;
end;

function f_copy(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s, c: TSprite;
begin
  E := NoError();
  Result := GameNothing();
  if not SpriteOf('sprite_copy@', A[0], s) then Exit;
  if not SpriteRoom('sprite_copy@', E) then Exit;
  c := NewSprite(s.Game, s.Picture);
  c.X := s.X; c.Y := s.Y; c.Angle := s.Angle; c.Scale := s.Scale;
  c.FlipX := s.FlipX; c.FlipY := s.FlipY; c.Visible := s.Visible;
  c.Opacity := s.Opacity; c.Tint := s.Tint; c.Layer := s.Layer;
  c.ShareX := s.ShareX; c.ShareY := s.ShareY; c.Blend := s.Blend;
  c.FrameW := s.FrameW; c.FrameH := s.FrameH; c.Frame := s.Frame;
  c.Playing := s.Playing; c.Loop := s.Loop; c.First := s.First; c.Last := s.Last;
  c.Fps := s.Fps; c.Played := s.Played;
  c.Shape := s.Shape; c.HitW := s.HitW; c.HitH := s.HitH; c.Tag := s.Tag;
  Result := ValHandle(c.Hnd);
end;

function f_free(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := GameNothing();
  if SpriteOf('sprite_free@', A[0], s) then
  begin
    FreeHandle(s.Hnd);
    Result := ValHandle(0);
  end;
end;

function f_move(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_move@', A[0], s) then Exit;
  if not Place('sprite_move@', A[1], A[2], x, y, E) then Exit;
  s.X := x;
  s.Y := y;
end;

function f_moveby(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_moveby@', A[0], s) then Exit;
  if not Place('sprite_moveby@', A[1], A[2], x, y, E) then Exit;
  // One that leaves for ever stops at the edge of the world, and is no error.
  s.X := EnsureRange(s.X + x, -FARTHEST, FARTHEST);
  s.Y := EnsureRange(s.Y + y, -FARTHEST, FARTHEST);
end;

function f_x(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_x', A[0], s) then Result := ValDouble(s.X) else Result := ValDouble(0);
end;

function f_y(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_y', A[0], s) then Result := ValDouble(s.Y) else Result := ValDouble(0);
end;

function f_angle_set(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  d: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_angle@', A[0], s) and
     Num('sprite_angle@', 'the angle', A[1], -FARTHEST, FARTHEST, d, E) then s.Angle := d;
end;

function f_turn(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  d: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_turn@', A[0], s) then Exit;
  if not Num('sprite_turn@', 'the angle', A[1], -FARTHEST, FARTHEST, d, E) then Exit;
  s.Angle := s.Angle + d;
  if Abs(s.Angle) >= 360 then s.Angle := s.Angle - 360 * Int(s.Angle / 360);
end;

function f_angle(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_angle', A[0], s) then Result := ValDouble(s.Angle) else Result := ValDouble(0);
end;

function f_scale_set(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  d: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_scale@', A[0], s) and
     Num('sprite_scale@', 'the scale', A[1], 0, LARGEST / Max(s.FrameW, s.FrameH), d, E) then
    s.Scale := d;
end;

function f_scale(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_scale', A[0], s) then Result := ValDouble(s.Scale) else Result := ValDouble(0);
end;

function f_flip(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_flip@', A[0], s) then Exit;
  s.FlipX := ArgOn(A[1]);
  s.FlipY := ArgOn(A[2]);
end;

function f_opacity(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  d: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_opacity@', A[0], s) and
     Num('sprite_opacity@', 'the opacity', A[1], 0, 255, d, E) then s.Opacity := Round(d);
end;

function f_tint(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_tint@', A[0], s) then s.Tint := GameColor(A[1]);
end;

function f_layer(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  n: Int64;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_layer@', A[0], s) then Exit;
  n := ArgI64(A[1]);
  if n <> s.Layer then s.Game.Unordered := True;
  s.Layer := n;
end;

{ Share is of the camera's way: 1 with the world, 0 not at all. }
function Shares(const AWhat: String; const A: array of TValue; out AX, AY: Double;
                var E: TPhosphorError): Boolean;
begin
  AY := 1;
  Result := Num(AWhat, 'the share across', A[1], -MOST_SHARE, MOST_SHARE, AX, E) and
            Num(AWhat, 'the share down', A[2], -MOST_SHARE, MOST_SHARE, AY, E);
end;

function f_sharing(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_camera@', A[0], s) or not Shares('sprite_camera@', A, x, y, E) then Exit;
  s.ShareX := x;
  s.ShareY := y;
end;

procedure BlendOf(const AWhat, AThing, AName: String; var ABlend: TBlend; var E: TPhosphorError);
begin
  if not BudgetLinearOk(AWhat, Length(AName), BudgetMilliRewrite, E) then Exit;
  if SameText(AName, 'normal') then ABlend := blNormal
  else if SameText(AName, 'light') then ABlend := blLight
  else if SameText(AName, 'shade') then ABlend := blShade
  else Bad(AWhat, 'a ' + AThing + ' is drawn as "normal", "light" or "shade"', E);
end;

function f_blend(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_blend@', A[0], s) then BlendOf('sprite_blend@', 'sprite', A[1].Str, s.Blend, E);
end;

function f_visible_set(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_visible@', A[0], s) then s.Visible := ArgOn(A[1]);
end;

function f_visible(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := ValBool(SpriteOf('sprite_visible?', A[0], s) and s.Visible);
end;

function f_spritewidth(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_width', A[0], s) then Result := ValDouble(s.FrameW * s.Scale)
  else Result := ValDouble(0);
end;

function f_spriteheight(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_height', A[0], s) then Result := ValDouble(s.FrameH * s.Scale)
  else Result := ValDouble(0);
end;

// --- animation ---------------------------------------------------------------

function f_frames(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'sprite_frames@';
var
  s: TSprite;
  w, h: Int64;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf(WHAT, A[0], s) then Exit;
  w := ArgI64(A[1]);
  h := ArgI64(A[2]);
  if (w < 1) or (h < 1) or (w > s.Picture.Width) or (h > s.Picture.Height) then
  begin
    Bad(WHAT, Format('a frame of %d by %d is not inside a picture of %d by %d',
                     [w, h, s.Picture.Width, s.Picture.Height]), E);
    Exit;
  end;
  if s.Scale * Max(w, h) > LARGEST then s.Scale := LARGEST / Max(w, h);
  s.FrameW := w;
  s.FrameH := h;
  s.Frame := 1;
  s.Playing := False;
end;

function GoodFrame(const AWhat: String; ASprite: TSprite; const V: TValue;
                   out AFrame: Integer; var E: TPhosphorError): Boolean;
var
  n: Int64;
begin
  n := ArgI64(V);
  Result := (n >= 1) and (n <= ASprite.Frames());
  if Result then AFrame := n
  else
  begin
    AFrame := 1;
    Bad(AWhat, Format('there is no frame %d: this sprite has %d', [n, ASprite.Frames()]), E);
  end;
end;

function f_frame_set(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  n: Integer;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_frame@', A[0], s) then Exit;
  if not GoodFrame('sprite_frame@', s, A[1], n, E) then Exit;
  s.Frame := n;
  s.Playing := False;
end;

function f_frame(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_frame', A[0], s) then Result := ValInt(s.Frame) else Result := ValInt(0);
end;

{ Asked for again while it plays, it goes on: a program says "walk" at every step. }
function f_play(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'sprite_play@';
var
  s: TSprite;
  a1, a2: Integer;
  fps_: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf(WHAT, A[0], s) then Exit;
  if not GoodFrame(WHAT, s, A[1], a1, E) or not GoodFrame(WHAT, s, A[2], a2, E) then Exit;
  if not Num(WHAT, 'the frames a second', A[3], 0.001, 1000, fps_, E) then Exit;
  if s.Playing and (s.First = a1) and (s.Last = a2) and (s.Fps = fps_) and
     (s.Loop = ArgOn(A[4])) then Exit;
  s.First := a1;
  s.Last := a2;
  s.Fps := fps_;
  s.Loop := ArgOn(A[4]);
  s.Played := 0;
  s.Playing := True;
  s.Frame := a1;
end;

function f_stop(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_stop@', A[0], s) then Exit;
  s.Playing := False;
end;

function f_playing(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := ValBool(SpriteOf('sprite_playing?', A[0], s) and s.Playing);
end;

// --- collision ---------------------------------------------------------------

{ What a sprite is to another: a circle, or a box that may be turned. HW and HH are
  half its sides, or both the radius. }
type
  TBody = record
    Round: Boolean;
    X, Y, HW, HH, S, C: Double;
  end;

{ As seen by one that goes with AShareX and AShareY of the camera: with the same shares it
  is where it is, to the last bit. }
function BodyOf(ASprite: TSprite; AShareX, AShareY: Double): TBody;
var
  quarters: Double;
begin
  Result.X := ASprite.X + ASprite.Game.CameraX * (AShareX - ASprite.ShareX);
  Result.Y := ASprite.Y + ASprite.Game.CameraY * (AShareY - ASprite.ShareY);
  Result.Round := ASprite.Shape = hsCircle;
  Result.S := 0;
  Result.C := 1;
  case ASprite.Shape of
    hsPicture:
      begin
        Result.HW := ASprite.FrameW * ASprite.Scale / 2;
        Result.HH := ASprite.FrameH * ASprite.Scale / 2;
      end;
    hsBox:
      begin
        Result.HW := ASprite.HitW * ASprite.Scale / 2;
        Result.HH := ASprite.HitH * ASprite.Scale / 2;
      end;
    hsCircle:
      begin
        Result.HW := ASprite.HitW * ASprite.Scale;
        Result.HH := Result.HW;
        Exit;
      end;
  end;
  if ASprite.Angle = 0 then Exit;
  { A quarter of a turn is exact here, where the sine of pi is not 0. }
  quarters := ASprite.Angle / 90;
  if Frac(quarters) = 0 then
    case ((Trunc(quarters) mod 4) + 4) mod 4 of
      1: begin Result.S := 1; Result.C := 0; end;
      2: Result.C := -1;
      3: begin Result.S := -1; Result.C := 0; end;
    end
  else SinCos(DegToRad(ASprite.Angle), Result.S, Result.C);
end;

const
  { What overlaps by less only touches: sines and sums are not exact. }
  ROUNDING = 1e-9;

{ On the axes of A, is there a gap between them? }
function Apart(const A, B: TBody): Boolean;
var
  dx, dy, c, s: Double;
begin
  dx := B.X - A.X;
  dy := B.Y - A.Y;
  c := Abs(A.C * B.C + A.S * B.S);
  s := Abs(A.C * B.S - A.S * B.C);
  Result := (Abs(dx * A.C + dy * A.S) >= A.HW + B.HW * c + B.HH * s - ROUNDING) or
            (Abs(dy * A.C - dx * A.S) >= A.HH + B.HW * s + B.HH * c - ROUNDING);
end;

function RoundHits(const ACircle, ABox: TBody): Boolean;
var
  dx, dy, x, y: Double;
begin
  dx := ACircle.X - ABox.X;
  dy := ACircle.Y - ABox.Y;
  { 0.0 and not 0: beside an integer, Max is the one for Singles. }
  x := Max(Abs(dx * ABox.C + dy * ABox.S) - ABox.HW, 0.0);
  y := Max(Abs(dy * ABox.C - dx * ABox.S) - ABox.HH, 0.0);
  Result := Hypot(x, y) < ACircle.HW - ROUNDING;
end;

{ Edges that only touch do not hit: tiles side by side are not in each other. }
function Hits(const A, B: TBody): Boolean;
var
  dx, dy, reach: Double;
begin
  dx := A.X - B.X;
  dy := A.Y - B.Y;
  reach := A.HW + A.HH + B.HW + B.HH;
  if (Abs(dx) > reach) or (Abs(dy) > reach) then Exit(False);
  if A.Round and B.Round then Exit(Hypot(dx, dy) < A.HW + B.HW - ROUNDING);
  if A.Round then Exit(RoundHits(A, B));
  if B.Round then Exit(RoundHits(B, A));
  Result := not Apart(A, B) and not Apart(B, A);
end;

function Solid(ASprite: TSprite): Boolean;
begin
  Result := ASprite.Visible and (ASprite.Scale > 0);
end;

function f_hits(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s, t: TSprite;
begin
  E := NoError();
  Result := ValBool(False);
  if not SpriteOf('sprite_hits?', A[0], s) then Exit;
  if not SpriteOf('sprite_hits?', A[1], t) then Exit;
  if (s <> t) and Solid(s) and Solid(t) then Result := 
    ValBool(Hits(BodyOf(s, s.ShareX, s.ShareY), BodyOf(t, s.ShareX, s.ShareY)));
end;

function f_hitbox(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  w, h: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_hitbox@', A[0], s) then Exit;
  if not Num('sprite_hitbox@', 'the width', A[1], 0, LARGEST, w, E) or
     not Num('sprite_hitbox@', 'the height', A[2], 0, LARGEST, h, E) then Exit;
  s.Shape := hsBox;
  s.HitW := w;
  s.HitH := h;
end;

function f_hitcircle(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TSprite;
  r: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SpriteOf('sprite_hitcircle@', A[0], s) then Exit;
  if not Num('sprite_hitcircle@', 'the radius', A[1], 0, LARGEST, r, E) then Exit;
  s.Shape := hsCircle;
  s.HitW := r;
end;

function f_tag_set(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SpriteOf('sprite_tag@', A[0], s) then s.Tag := A[1].Str;
end;

function f_tag(const A: array of TValue; out E: TPhosphorError): TValue;
var s: TSprite;
begin
  E := NoError();
  if SpriteOf('sprite_tag$', A[0], s) then Result := ValStr(s.Tag) else Result := ValStr('');
end;

function f_firsthit(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s, t: TSprite;
  body: TBody;
  i: Integer;
begin
  E := NoError();
  Result := GameNothing();
  if not SpriteOf('sprite_firsthit@', A[0], s) then Exit;
  if not BudgetLinearOk('sprite_firsthit@', s.Game.Sprites.Count, MILLI_PER_LOOK, E) then Exit;
  Result := ValHandle(0);                         // nobody is no failure
  if not Solid(s) then Exit;
  body := BodyOf(s, s.ShareX, s.ShareY);
  for i := 0 to s.Game.Sprites.Count - 1 do
  begin
    t := TSprite(s.Game.Sprites[i]);
    if (t <> nil) and (t <> s) and Solid(t) and (t.Tag = A[1].Str) and
       Hits(body, BodyOf(t, s.ShareX, s.ShareY)) then
      Exit(ValHandle(t.Hnd));
  end;
end;

// --- maps of tiles --------------------------------------------------------------

function MapOf(const AWhat: String; const V: TValue; out AMap: TTileMap): Boolean;
var
  o: TObject;
begin
  o := HandleObj(V.Hnd);
  Result := (o is TTileMap) and (TTileMap(o).Game <> nil);
  if Result then AMap := TTileMap(o)
  else
  begin
    AMap := nil;
    GameNoSuch(V, AWhat + ': this is not a map of an open game');
  end;
end;

function EdgedTiles(APixels: TPicturePixels; ATileW, ATileH, AAcross, ADown: Integer): TPicturePixels;
var
  row, col, y, from: Integer;
  target, source: PLongWord;
begin
  Result := TPicturePixels.Create(0, 0);
  Result.SetSize(AAcross * (ATileW + 2), ADown * (ATileH + 2));
  for row := 0 to ADown - 1 do
    for y := 0 to ATileH + 1 do
    begin
      from := row * ATileH + EnsureRange(y - 1, 0, ATileH - 1);
      for col := 0 to AAcross - 1 do
      begin
        source := PLongWord(@APixels.Data[0]) + Int64(from) * APixels.Width + col * ATileW;
        target := PLongWord(@Result.Data[0]) + (Int64(row) * (ATileH + 2) + y) * Result.Width +
                  col * (ATileW + 2);
        target[0] := source[0];
        Move(source^, target[1], ATileW * 4);
        target[ATileW + 1] := source[ATileW - 1];
      end;
    end;
end;

function f_tilemap(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'tilemap@';
var
  g: TGame;
  bytes: RawByteString;
  fits: TFits;
  pix, tiles: TPicturePixels;
  picture: TGamePicture;
  m: TTileMap;
  tw, th, columns, rows, across, down: Int64;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf(WHAT, A[0], g) then Exit;
  tw := ArgI64(A[2]);
  th := ArgI64(A[3]);
  columns := ArgI64(A[4]);
  rows := ArgI64(A[5]);
  if (tw < SMALLEST_TILE) or (th < SMALLEST_TILE) or (tw > LARGEST) or (th > LARGEST) then
  begin
    Bad(WHAT, Format('the sides of a tile must be between %d and %d', [SMALLEST_TILE, LARGEST]), E);
    Exit;
  end;
  if (columns < 1) or (rows < 1) or (columns > MOST_PLACES) or (rows > MOST_PLACES div columns) then
  begin
    Bad(WHAT, Format('a map has at least one column and one row, and at most %d places', [MOST_PLACES]), E);
    Exit;
  end;
  if GLedger + columns * rows * SizeOf(LongInt) > LEDGER_BYTES then
  begin
    Bad(WHAT, 'a game''s pictures, sprites and maps may hold 1024 MB, and they do', E);
    Exit;
  end;
  if not BudgetLinearOk(WHAT, columns * rows, BudgetMilliCopy, E) or
     not LoadBytes(WHAT, A[1].Str, bytes, E) then Exit;
  pix := nil;
  tiles := nil;
  fits := TFits.Create;
  try
    fits.What := WHAT;
    fits.E := NoError();
    try
      pix := ReadPicture(bytes, @fits.Ask);
      if pix = nil then
      begin
        GameFail(GAME_ERR_CONTENT, WHAT + ': "' + PathOf(A[1].Str) +
                 '" is not a PNG, JPEG, BMP or GIF picture, or it is damaged');
        Exit;
      end;
      across := pix.Width div tw;
      down := pix.Height div th;
      if (across = 0) or (down = 0) then
      begin
        Bad(WHAT, Format('a tile of %d by %d is not inside a picture of %d by %d',
                         [tw, th, pix.Width, pix.Height]), E);
        Exit;
      end;
      fits.Ask(across * (tw + 2), down * (th + 2));
    except
      on EPictureRefused do
      begin
        E := fits.E;
        if E.Code = peNone then Bad(WHAT, 'the picture is too large', E);
        Exit;
      end;
    end;
    pix.Premultiply;
    tiles := EdgedTiles(pix, tw, th, across, down);
    picture := Upload(WHAT, g, tiles.Width, tiles.Height, @tiles.Data[0], tiles.Width * 4);
  finally
    tiles.Free;
    pix.Free;
    fits.Free;
  end;
  if picture = nil then Exit;
  m := TTileMap.Create;
  m.Game := g;
  m.Picture := picture;
  Inc(picture.Refs);
  m.TileW := tw;
  m.TileH := th;
  m.Columns := columns;
  m.Rows := rows;
  m.Across := across;
  m.Tiles := across * down;
  SetLength(m.Places, columns * rows);
  SetLength(m.Solid, m.Tiles + 1);
  GLedger := GLedger + columns * rows * SizeOf(LongInt);
  m.ShareX := 1;
  m.ShareY := 1;
  Inc(g.Serials);
  m.Serial := g.Serials;
  g.PlaceMap(m);
  m.Hnd := RegisterHandle(m);
  Result := ValHandle(m.Hnd);
end;

function f_mapfree(const A: array of TValue; out E: TPhosphorError): TValue;
var m: TTileMap;
begin
  E := NoError();
  Result := GameNothing();
  if not MapOf('tilemap_free@', A[0], m) then Exit;
  FreeHandle(m.Hnd);
  Result := ValHandle(0);
end;

function GoodTile(const AWhat: String; AMap: TTileMap; ATile: Int64; ALowest: Integer;
                  out E: TPhosphorError): Boolean;
begin
  E := NoError();
  Result := (ATile >= ALowest) and (ATile <= AMap.Tiles) or
            Bad(AWhat, Format('there is no tile %d: this picture has %d', [ATile, AMap.Tiles]), E);
end;

function f_mapset(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'tilemap_set@';
var
  m: TTileMap;
  col, row, tile: Int64;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not MapOf(WHAT, A[0], m) then Exit;
  col := ArgI64(A[1]);
  row := ArgI64(A[2]);
  tile := ArgI64(A[3]);
  if (col < 1) or (row < 1) or (col > m.Columns) or (row > m.Rows) then
    Bad(WHAT, Format('there is no place %d, %d: this map has %d columns and %d rows',
                     [col, row, m.Columns, m.Rows]), E)
  else if GoodTile(WHAT, m, tile, 0, E) then
    m.Places[(row - 1) * m.Columns + col - 1] := tile;
end;

{ Beyond the edge there is nothing, and 0 says so: a program looks at the places round
  one without asking first whether it is at the edge. }
function f_mapget(const A: array of TValue; out E: TPhosphorError): TValue;
var
  m: TTileMap;
  col, row: Int64;
begin
  E := NoError();
  Result := ValInt(0);
  if not MapOf('tilemap_get', A[0], m) then Exit;
  col := ArgI64(A[1]);
  row := ArgI64(A[2]);
  if m.Repeats then
    Exit(ValInt(m.Places[Int64(Around(row mod m.Rows - 1, m.Rows)) * m.Columns +
                         Around(col mod m.Columns - 1, m.Columns)]));
  if (col >= 1) and (row >= 1) and (col <= m.Columns) and (row <= m.Rows) then
    Result := ValInt(m.Places[(row - 1) * m.Columns + col - 1]);
end;

{ Two ways of counting are met. Inside a map file 0 is empty and tiles go from 1, as here;
  a CSV exported on its own has -1 for empty and tiles from 0. A -1 tells them apart. }
function f_mapload(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'tilemap_load@';
var
  m: TTileMap;
  places: array of LongInt;
  text: String;
  at, col, row, i: Integer;
  n: Int64;
  minus, digits, below, written: Boolean;

  procedure Wrong(const AText: String);
  begin
    GameFail(GAME_ERR_CONTENT, Format('%s: %s, in row %d', [WHAT, AText, row + 1]));
  end;

begin
  E := NoError();
  Result := GameSame(A[0]);
  if not MapOf(WHAT, A[0], m) then Exit;
  text := A[1].Str;
  if not BudgetLinearOk(WHAT, Length(text) + Length(m.Places), BudgetMilliNumber, E) then Exit;
  places := nil;
  SetLength(places, Length(m.Places));
  for i := 0 to High(places) do places[i] := -1;      // empty, until the text says more
  below := False;
  row := 0;
  col := 0;
  written := False;                                   // something in this row
  at := 1;
  while at <= Length(text) + 1 do
  begin
    if (at > Length(text)) or (text[at] in [#10, #13]) then
    begin
      if written then Inc(row);
      written := False;
      col := 0;
      Inc(at);
      Continue;
    end;
    if text[at] in [' ', #9] then begin Inc(at); Continue; end;
    if row >= m.Rows then
    begin
      Wrong(Format('there are more than %d rows', [m.Rows]));
      Exit;
    end;
    n := 0;
    minus := text[at] = '-';
    if minus then Inc(at);
    digits := False;
    while (at <= Length(text)) and (text[at] in ['0'..'9']) do
    begin
      if n < 100000000000 then n := n * 10 + Ord(text[at]) - Ord('0');
      digits := True;
      Inc(at);
    end;
    while (at <= Length(text)) and (text[at] in [' ', #9]) do Inc(at);
    if not digits and (minus or (at > Length(text)) or not (text[at] in [',', ';'])) or
       (at <= Length(text)) and not (text[at] in [',', ';', #10, #13]) then
    begin
      Wrong('there is something that is not a number');
      Exit;
    end;
    if (at <= Length(text)) and (text[at] in [',', ';']) then Inc(at);
    if col >= m.Columns then
    begin
      Wrong(Format('there are more than %d columns', [m.Columns]));
      Exit;
    end;
    if minus then
    begin
      if n <> 1 then
      begin
        Wrong(Format('there is no tile -%d', [n]));
        Exit;
      end;
      n := -1;
      below := True;
    end
    else if not digits then n := -1;
    { A turned tile has its turn in the highest bits of its number. }
    if n > m.Tiles then
    begin
      if n >= 1 shl 28 then Wrong('there is a tile that is turned or mirrored, which a map here has not')
      else Wrong(Format('there is no tile %d: this picture has %d', [n, m.Tiles]));
      Exit;
    end;
    places[row * m.Columns + col] := n;
    Inc(col);
    written := True;
  end;
  for i := 0 to High(places) do
    if places[i] < 0 then places[i] := 0
    else if below then
    begin
      if places[i] = m.Tiles then
      begin
        row := i div m.Columns;
        Wrong(Format('there is no tile %d: this picture has %d, and with -1 in the text they count from 0',
                     [m.Tiles, m.Tiles]));
        Exit;
      end;
      Inc(places[i]);
    end;
  m.Places := places;
end;

function f_mapsolid(const A: array of TValue; out E: TPhosphorError): TValue;
var
  m: TTileMap;
  tile: Int64;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not MapOf('tilemap_solid@', A[0], m) then Exit;
  tile := ArgI64(A[1]);
  if GoodTile('tilemap_solid@', m, tile, 1, E) then m.Solid[tile] := ArgOn(A[2]);
end;

function f_mapsharing(const A: array of TValue; out E: TPhosphorError): TValue;
var
  m: TTileMap;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not MapOf('tilemap_camera@', A[0], m) or not Shares('tilemap_camera@', A, x, y, E) then Exit;
  m.ShareX := x;
  m.ShareY := y;
end;

function f_maprepeat(const A: array of TValue; out E: TPhosphorError): TValue;
var m: TTileMap;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if MapOf('tilemap_repeat@', A[0], m) then m.Repeats := ArgOn(A[1]);
end;

function f_maplayer(const A: array of TValue; out E: TPhosphorError): TValue;
var m: TTileMap;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not MapOf('tilemap_layer@', A[0], m) then Exit;
  if m.Layered and (m.Layer = ArgI64(A[1])) then Exit;
  if not BudgetLinearOk('tilemap_layer@', m.Game.Maps.Count, BudgetMilliCopy, E) then Exit;
  m.Layered := True;
  m.Layer := ArgI64(A[1]);
  m.Game.PlaceMap(m);
end;

{ Asked again for what it does already it goes on, as sprite_play@ does. }
function f_mapanimate(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'tilemap_animate@';
var
  m: TTileMap;
  tile, last: Int64;
  rate: Double;
  i, n: Integer;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not MapOf(WHAT, A[0], m) then Exit;
  tile := ArgI64(A[1]);
  last := ArgI64(A[2]);
  if not GoodTile(WHAT, m, tile, 1, E) or not GoodTile(WHAT, m, last, 1, E) or
     not Num(WHAT, 'the tiles a second', A[3], 0.001, 1000, rate, E) then Exit;
  if not BudgetLinearOk(WHAT, Length(m.Moving), BudgetMilliCopy, E) then Exit;
  n := 0;
  while (n < Length(m.Moving)) and (m.Moving[n].Tile <> tile) do Inc(n);
  if last = tile then
  begin
    if n = Length(m.Moving) then Exit;
    m.Looks[tile] := tile;
    m.Moving[n] := m.Moving[High(m.Moving)];
    SetLength(m.Moving, Length(m.Moving) - 1);
    if m.Moving = nil then m.Looks := nil;
    Exit;
  end;
  if n = Length(m.Moving) then
  begin
    if m.Looks = nil then
    begin
      if not BudgetLinearOk(WHAT, m.Tiles, BudgetMilliCopy, E) then Exit;
      SetLength(m.Looks, m.Tiles + 1);
      for i := 0 to m.Tiles do m.Looks[i] := i;
    end;
    SetLength(m.Moving, n + 1);
  end
  else if (m.Moving[n].Last = last) and (m.Moving[n].Fps = rate) then Exit;
  m.Moving[n].Tile := tile;
  m.Moving[n].Last := last;
  m.Moving[n].Fps := rate;
  m.Moving[n].Played := 0;
  m.Looks[tile] := tile;
end;

function f_hitsmap(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'sprite_hitsmap?';
var
  s: TSprite;
  m: TTileMap;
  body, place: TBody;
  c1, c2, r1, r2, row, col: Integer;
  w, h: Double;
begin
  E := NoError();
  Result := ValBool(False);
  if not SpriteOf(WHAT, A[0], s) then Exit;
  if not MapOf(WHAT, A[1], m) or not Solid(s) then Exit;
  body := BodyOf(s, m.ShareX, m.ShareY);
  w := body.HW;
  h := body.HH;
  if not body.Round then
  begin
    w := body.HW * Abs(body.C) + body.HH * Abs(body.S);
    h := body.HW * Abs(body.S) + body.HH * Abs(body.C);
  end;
  if m.Repeats then
  begin
    if not PlacesOn(body.X - w, body.X + w, m.TileW, c1, c2) or
       not PlacesOn(body.Y - h, body.Y + h, m.TileH, r1, r2) then Exit;
  end
  else if not PlacesIn(body.X - w, body.X + w, m.TileW, m.Columns, c1, c2) or
          not PlacesIn(body.Y - h, body.Y + h, m.TileH, m.Rows, r1, r2) then Exit;
  if not BudgetLinearOk(WHAT, Int64(c2 - c1 + 1) * (r2 - r1 + 1), MILLI_PER_LOOK, E) then Exit;
  place.Round := False;
  place.S := 0;
  place.C := 1;
  place.HW := m.TileW / 2;
  place.HH := m.TileH / 2;
  for row := r1 to r2 do
    for col := c1 to c2 do
      if m.Solid[m.Places[Around(row, m.Rows) * m.Columns + Around(col, m.Columns)]] then
      begin
        place.X := (col + 0.5) * m.TileW;
        place.Y := (row + 0.5) * m.TileH;
        if Hits(body, place) then Exit(ValBool(True));
      end;
end;

// --- drawing over the game ---------------------------------------------------

{ A command to fill in, or nil with E. }
function NewCommand(const AWhat: String; AGame: TGame; AKind: TCommandKind;
                    const AColor: TValue; out ACommand: Integer; var E: TPhosphorError): Boolean;
begin
  with AGame.Drawing do
  begin
    if Count >= MOST_COMMANDS then
      Exit(Bad(AWhat, Format('%d things were drawn and no game_step? has shown them',
                             [MOST_COMMANDS]), E));
    if Count >= Length(Items) then SetLength(Items, Length(Items) * 2 + 64);
    Items[Count].Kind := AKind;
    Items[Count].Color := GameColor(AColor);
    Items[Count].Opacity := AGame.DrawOpacity;
    Items[Count].Text := '';
    Items[Count].Picture := nil;
    ACommand := Count;
    Inc(Count);
  end;
  Result := True;
end;

function Shape4(const AWhat: String; AKind: TCommandKind; const A: array of TValue;
                out E: TPhosphorError): TValue;
var
  g: TGame;
  x, y, w, h, low: Double;
  c: Integer;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf(AWhat, A[0], g) then Exit;
  if not Place(AWhat, A[1], A[2], x, y, E) then Exit;
  if AKind = ckLine then
  begin
    if not Place(AWhat, A[3], A[4], w, h, E) then Exit;
  end
  else
  begin
    low := 0;
    if not Num(AWhat, 'the width', A[3], low, FARTHEST, w, E) or
       not Num(AWhat, 'the height', A[4], low, FARTHEST, h, E) then Exit;
    if (w = 0) or (h = 0) then Exit;
  end;
  if not NewCommand(AWhat, g, AKind, A[5], c, E) then Exit;
  g.Drawing.Items[c].X := x;
  g.Drawing.Items[c].Y := y;
  g.Drawing.Items[c].W := w;
  g.Drawing.Items[c].H := h;
end;

{ It lasts until the next step, so that one call forgotten does not dim a whole game. }
function f_drawopacity(const A: array of TValue; out E: TPhosphorError): TValue;
var
  g: TGame;
  d: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if GameOf('draw_opacity@', A[0], g) and
     Num('draw_opacity@', 'the opacity', A[1], 0, 255, d, E) then g.DrawOpacity := Round(d);
end;

function f_line(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := Shape4('draw_line@', ckLine, A, E);
end;

function f_rect(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := Shape4('draw_rect@', ckRect, A, E);
end;

function f_fillrect(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := Shape4('draw_fillrect@', ckFillRect, A, E);
end;

function Shape3(const AWhat: String; AKind: TCommandKind; const A: array of TValue;
                out E: TPhosphorError): TValue;
var
  g: TGame;
  x, y, r: Double;
  c: Integer;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf(AWhat, A[0], g) then Exit;
  if not Place(AWhat, A[1], A[2], x, y, E) or
     not Num(AWhat, 'the radius', A[3], 0, LARGEST, r, E) then Exit;
  if (r = 0) or not NewCommand(AWhat, g, AKind, A[4], c, E) then Exit;
  g.Drawing.Items[c].X := x;
  g.Drawing.Items[c].Y := y;
  g.Drawing.Items[c].W := r;
end;

function f_circle(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := Shape3('draw_circle@', ckCircle, A, E);
end;

function f_fillcircle(const A: array of TValue; out E: TPhosphorError): TValue;
begin
  Result := Shape3('draw_fillcircle@', ckFillCircle, A, E);
end;

{ The next line of AText from AFrom on, which moves past it. }
function NextLine(const AText: String; var AFrom: Integer; out ALine: String): Boolean;
var
  p: Integer;
begin
  Result := AFrom <= Length(AText);
  if not Result then Exit;
  p := AFrom;
  while (p <= Length(AText)) and (AText[p] <> #10) do Inc(p);
  ALine := Copy(AText, AFrom, p - AFrom);
  if (ALine <> '') and (ALine[Length(ALine)] = #13) then SetLength(ALine, Length(ALine) - 1);
  AFrom := p + 1;
end;

function f_text(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'draw_text@';
var
  g: TGame;
  x, y: Double;
  from, c, n: Integer;
  line: String;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf(WHAT, A[0], g) then Exit;
  if not Place(WHAT, A[1], A[2], x, y, E) then Exit;
  if not BudgetLinearOk(WHAT, Length(A[3].Str), BudgetMilliRewrite, E) then Exit;
  from := 1;
  n := 0;
  while NextLine(A[3].Str, from, line) do
  begin
    if line <> '' then
    begin
      if Length(line) > LARGEST div 8 then SetLength(line, LARGEST div 8);   // far past any window
      if not NewCommand(WHAT, g, ckText, A[4], c, E) then Exit;
      g.Drawing.Items[c].X := x;
      g.Drawing.Items[c].Y := y + n * 10;
      g.Drawing.Items[c].Text := line;
    end;
    Inc(n);
  end;
end;

function f_font(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'font@';
var
  g: TGame;
  f: TGameFont;
  size: Double;
  why: String;
  bytes: RawByteString;
  traps: TSdlTraps;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf(WHAT, A[0], g) then Exit;
  if not Num(WHAT, 'the size', A[2], 1, 1000, size, E) then Exit;
  if not TtfLoad(why) then begin GameFail(GAME_ERR_SDL, WHAT + ': ' + why); Exit; end;
  if not LoadBytes(WHAT, A[1].Str, bytes, E) then Exit;
  f := TGameFont.Create;
  f.Bytes := bytes;
  GLedger := GLedger + Length(bytes);
  traps := SdlEnter();
  try
    if not TTF_Init() then SdlFailed(WHAT)
    else
    begin
      if bytes <> '' then
        f.Font := TTF_OpenFontIO(SDL_IOFromConstMem(@f.Bytes[1], Length(f.Bytes)), True, size);
      if f.Font = nil then
      begin
        GameFail(GAME_ERR_CONTENT, WHAT + ': "' + PathOf(A[1].Str) + '" is not a font');
        TTF_Quit();                              // it counts its Inits
      end;
    end;
  finally
    SdlLeave(traps);
  end;
  if f.Font = nil then begin f.Free; Exit; end;
  f.Game := g;
  g.Fonts.Add(f);
  f.Hnd := RegisterHandle(f);
  Result := ValHandle(f.Hnd);
end;

{ ALine in white, from the ones already drawn or a new one. nil = game_error() or E. }
function TextPicture(const AWhat: String; AGame: TGame; AFont: TGameFont; const ALine: String;
                     var E: TPhosphorError): TGamePicture;
var
  key: String;
  i: Integer;
  w, h: LongInt;
  got, rgba: PSdlSurface;
  pix: TPicturePixels;
  t: TGameText;
  p: TGamePicture;
  traps: TSdlTraps;
begin
  Result := nil;
  key := IntToStr(AFont.Hnd) + ':' + ALine;
  if AGame.Texts.Find(key, i) then
  begin
    t := TGameText(AGame.Texts.Objects[i]);
    t.Seen := AGame.Step + 1;
    Exit(t.Picture);
  end;
  pix := nil;
  traps := SdlEnter();
  try
    if not TTF_GetStringSize(AFont.Font, PAnsiChar(ALine), Length(ALine), w, h) then
    begin
      SdlFailed(AWhat);
      Exit;
    end;
    if (w = 0) or (h = 0) then Exit;             // nothing in it shows
    if not GamePictureFits(AWhat, w, h, E) then Exit;
    got := TTF_RenderText_Blended(AFont.Font, PAnsiChar(ALine), Length(ALine), $FFFFFFFF);
    if got = nil then begin SdlFailed(AWhat); Exit; end;
    rgba := SDL_ConvertSurface(got, SDL_PIXELFORMAT_RGBA32);
    SDL_DestroySurface(got);
    if rgba = nil then begin SdlFailed(AWhat); Exit; end;
    try
      pix := TPicturePixels.Create(rgba^.w, rgba^.h);
      for i := 0 to rgba^.h - 1 do
        Move((PByte(rgba^.pixels) + Int64(i) * rgba^.pitch)^, pix.Data[Int64(i) * rgba^.w * 4], rgba^.w * 4);
    finally
      SDL_DestroySurface(rgba);
    end;
    pix.Premultiply;
    p := Upload(AWhat, AGame, pix.Width, pix.Height, @pix.Data[0], pix.Width * 4);
    if p = nil then Exit;
  finally
    SdlLeave(traps);
    pix.Free;
  end;
  p.Refs := 1;                                   // the cache's
  t := TGameText.Create;
  t.Picture := p;
  t.Seen := AGame.Step + 1;
  AGame.Texts.AddObject(key, t);
  Result := p;
end;

function f_fonttext(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'draw_text@';
var
  g: TGame;
  f: TObject;
  x, y: Double;
  from, c: Integer;
  h: LongInt;
  w: LongInt;
  line: String;
  p: TGamePicture;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not GameOf(WHAT, A[0], g) then Exit;
  f := HandleObj(A[1].Hnd);
  if not (f is TGameFont) or (TGameFont(f).Game <> g) then
  begin
    GameNoSuch(A[1], WHAT + ': this is not a font of this game');
    Exit;
  end;
  if not Place(WHAT, A[2], A[3], x, y, E) then Exit;
  if not BudgetLinearOk(WHAT, Length(A[4].Str), BudgetMilliRewrite, E) then Exit;
  h := 0;
  from := 1;
  while NextLine(A[4].Str, from, line) do
  begin
    if h = 0 then TTF_GetStringSize(TGameFont(f).Font, 'X', 1, w, h);
    if line <> '' then
    begin
      p := TextPicture(WHAT, g, TGameFont(f), line, E);
      if E.Code <> peNone then Exit;
      if p <> nil then
      begin
        if not NewCommand(WHAT, g, ckPicture, A[5], c, E) then Exit;
        g.Drawing.Items[c].X := x;
        g.Drawing.Items[c].Y := y;
        g.Drawing.Items[c].Picture := p;
      end;
    end;
    y := y + h;
  end;
end;

function GameHandleOk(const AWhat: String; const V: TValue): Boolean;
var
  g: TGame;
begin
  Result := GameOf(AWhat, V, g);
end;

function GameArgOn(const V: TValue): Boolean;
begin
  Result := ArgOn(V);
end;

function GamePathOf(const AName: String): String;
begin
  Result := PathOf(AName);
end;

function GameLoadBytes(const AWhat, AName: String; out ABytes: RawByteString;
                       var E: TPhosphorError): Boolean;
begin
  Result := LoadBytes(AWhat, AName, ABytes, E);
end;

procedure GameLedgerAdd(ABytes: Int64);
begin
  GLedger := GLedger + ABytes;
end;

// --- particles, as a program sees them -----------------------------------------

function SourceOf(const AWhat: String; const V: TValue; out ASource: TParticles): Boolean;
var
  o: TObject;
begin
  o := HandleObj(V.Hnd);
  Result := (o is TParticles) and (TParticles(o).Game <> nil);
  if Result then ASource := TParticles(o)
  else
  begin
    ASource := nil;
    GameNoSuch(V, AWhat + ': this is not a source of particles of an open game');
  end;
end;

function Pair(AFirst, ALast: Double): TPair;
begin
  Result.First := AFirst;
  Result.Last := ALast;
end;

{ The dot, white, at one of its sizes: solid to half of its radius, and then ever less. }
function DotOf(AGame: TGame; ASize: Integer): TGamePicture;
var
  pix: TPicturePixels;
  x, y, r: Integer;
  far: Double;
begin
  pix := TPicturePixels.Create(ASize, ASize);
  try
    for y := 0 to ASize - 1 do
      for x := 0 to ASize - 1 do
      begin
        far := Sqrt(Sqr(x + 0.5 - ASize / 2) + Sqr(y + 0.5 - ASize / 2)) / (ASize / 2);
        r := Round(EnsureRange((1 - far) * 2, 0.0, 1.0) * 255);
        FillChar(pix.Data[(y * ASize + x) * 4], 4, r);         // multiplied by its opacity already
      end;
    Result := Upload('particles@', AGame, ASize, ASize, @pix.Data[0], ASize * 4);
    if Result <> nil then Result.Refs := 1;                    // the game's own
  finally
    pix.Free;
  end;
end;

function f_particles(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'particles@';
var
  g: TGame;
  p: TParticles;
  pic: TGamePicture;
  pix: TPicturePixels;
  i: Integer;
begin
  E := NoError();
  Result := GameNothing();
  if not GameOf(WHAT, A[0], g) then Exit;
  if GLedger + SOURCE_BYTES > LEDGER_BYTES then
  begin
    Bad(WHAT, 'a game''s pictures and sprites may hold 1024 MB, and they do', E);
    Exit;
  end;
  if not BudgetLinearOk(WHAT, g.Sources.Count + 1, BudgetMilliCopy, E) then Exit;
  pic := nil;
  if Length(A) > 1 then
  begin
    pix := PixelsOf(WHAT, A[1].Str, E);
    if pix = nil then Exit;
    try
      pix.Premultiply;
      pic := Upload(WHAT, g, pix.Width, pix.Height, @pix.Data[0], pix.Width * 4);
    finally
      pix.Free;
    end;
    if pic = nil then Exit;
    Inc(pic.Refs);
  end
  else
    for i := 0 to High(g.Dots) do
      if g.Dots[i] = nil then
      begin
        if not GamePictureFits(WHAT, 2 shl i, 2 shl i, E) then Exit;
        g.Dots[i] := DotOf(g, 2 shl i);
        if g.Dots[i] = nil then Exit;
      end;
  p := TParticles.Create;
  GLedger := GLedger + SOURCE_BYTES;
  Inc(g.Serials);
  Inc(g.SourcesMade);
  p.Game := g;
  p.Serial := g.Serials;
  p.Picture := pic;
  p.Life := Pair(0.5, 1);
  p.Speed := Pair(40, 120);
  p.Way := Pair(0, 360);
  p.Scale := Pair(1, 1);
  p.Opacity := Pair(255, 0);
  p.Tint1 := $FFFFFF;
  p.Tint2 := $FFFFFF;
  p.ShareX := 1;
  p.ShareY := 1;
  p.Seed := Trunc(Drawn(0, g.SourcesMade, 0) * 9007199254740992.0);
  g.Sources.Insert(g.SourceAt(p.Layer, p.Serial), p);
  p.Hnd := RegisterHandle(p);
  Result := ValHandle(p.Hnd);
end;

function f_partfree(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameNothing();
  if not SourceOf('particles_free@', A[0], p) then Exit;
  FreeHandle(p.Hnd);
  Result := ValHandle(0);
end;

function f_partmove(const A: array of TValue; out E: TPhosphorError): TValue;
var
  p: TParticles;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf('particles_move@', A[0], p) or not Place('particles_move@', A[1], A[2], x, y, E) then Exit;
  p.X := x;
  p.Y := y;
end;

function f_partarea(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'particles_area@';
var
  p: TParticles;
  w, h: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf(WHAT, A[0], p) or not Num(WHAT, 'the width', A[1], 0, FARTHEST, w, E) or
     not Num(WHAT, 'the height', A[2], 0, FARTHEST, h, E) then Exit;
  p.AreaW := w;
  p.AreaH := h;
end;

{ How many: 0 or more, and there is no number too large. }
function Many(const AWhat: String; const V: TValue; out AMany: Double; var E: TPhosphorError): Boolean;
begin
  AMany := AsDouble(V);
  Result := AMany >= 0;                              // NaN is not
  if Result then AMany := Min(AMany, 1e12)
  else Bad(AWhat, 'how many must be 0 or more', E);
end;

function f_partburst(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'particles_burst@';
var
  p: TParticles;
  many_: Double;
  n: Integer;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf(WHAT, A[0], p) or not Many(WHAT, A[1], many_, E) then Exit;
  n := Trunc(Min(many_, MOST_PARTICLES - p.Game.Particles));
  if BudgetLinearOk(WHAT, n, MILLI_PER_PARTICLE, E) then p.Throw(Trunc(many_), 0, 0);
end;

function f_partflow(const A: array of TValue; out E: TPhosphorError): TValue;
var
  p: TParticles;
  many_: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_flow@', A[0], p) and Many('particles_flow@', A[1], many_, E) then p.Flow := many_;
end;

{ Two numbers that say how each particle is. Of least and most either may come first. }
function TwoOf(const AWhat, AOne, ATwo: String; const A: array of TValue; ALow, AHigh: Double;
               AEither: Boolean; var APair: TPair; var E: TPhosphorError): Boolean;
var
  one, two: Double;
begin
  Result := Num(AWhat, AOne, A[1], ALow, AHigh, one, E) and Num(AWhat, ATwo, A[2], ALow, AHigh, two, E);
  if not Result then Exit;
  if AEither and (one > two) then APair := Pair(two, one) else APair := Pair(one, two);
end;

function f_partlife(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_life@', A[0], p) then
    TwoOf('particles_life@', 'the least', 'the most', A, 0.01, 60, True, p.Life, E);
end;

function f_partspeed(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_speed@', A[0], p) then
    TwoOf('particles_speed@', 'the least', 'the most', A, 0, 10000, True, p.Speed, E);
end;

function f_partspin(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_spin@', A[0], p) then
    TwoOf('particles_spin@', 'the least', 'the most', A, -FARTHEST, FARTHEST, True, p.Spin, E);
end;

function f_partangle(const A: array of TValue; out E: TPhosphorError): TValue;
const
  WHAT = 'particles_angle@';
var
  p: TParticles;
  middle, width: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf(WHAT, A[0], p) and Num(WHAT, 'the middle', A[1], -FARTHEST, FARTHEST, middle, E) and
     Num(WHAT, 'the width', A[2], 0, 360, width, E) then p.Way := Pair(middle, width);
end;

function f_partpull(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_pull@', A[0], p) then
    TwoOf('particles_pull@', 'x', 'y', A, -10000, 10000, False, p.Pull, E);
end;

function f_partscale(const A: array of TValue; out E: TPhosphorError): TValue;
var
  p: TParticles;
  side: Integer;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf('particles_scale@', A[0], p) then Exit;
  side := DOT_WIDTH;
  if p.Picture <> nil then side := Max(p.Picture.Width, p.Picture.Height);
  TwoOf('particles_scale@', 'the first', 'the last', A, 0, LARGEST / side, False, p.Scale, E);
end;

function f_partopacity(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_opacity@', A[0], p) then
    TwoOf('particles_opacity@', 'the first', 'the last', A, 0, 255, False, p.Opacity, E);
end;

function f_parttint(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf('particles_tint@', A[0], p) then Exit;
  p.Tint1 := GameColor(A[1]);
  p.Tint2 := GameColor(A[2]);
end;

function f_partblend(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_blend@', A[0], p) then
    BlendOf('particles_blend@', 'particle', A[1].Str, p.Blend, E);
end;

function f_partlayer(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf('particles_layer@', A[0], p) or (p.Layer = ArgI64(A[1])) then Exit;
  if not BudgetLinearOk('particles_layer@', p.Game.Sources.Count, BudgetMilliCopy, E) then Exit;
  p.Game.Sources.Delete(p.Game.SourceAt(p.Layer, p.Serial));
  p.Layer := ArgI64(A[1]);
  p.Game.Sources.Insert(p.Game.SourceAt(p.Layer, p.Serial), p);
end;

function f_partcamera(const A: array of TValue; out E: TPhosphorError): TValue;
var
  p: TParticles;
  x, y: Double;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf('particles_camera@', A[0], p) or not Shares('particles_camera@', A, x, y, E) then Exit;
  p.ShareX := x;
  p.ShareY := y;
end;

function f_partpause(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if SourceOf('particles_pause@', A[0], p) then p.Paused := ArgOn(A[1]);
end;

function f_partcount(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := ValDouble(0);
  if SourceOf('particles_count', A[0], p) then Result := ValDouble(p.Count);
end;

function f_partclear(const A: array of TValue; out E: TPhosphorError): TValue;
var p: TParticles;
begin
  E := NoError();
  Result := GameSame(A[0]);
  if not SourceOf('particles_clear@', A[0], p) then Exit;
  p.Game.Particles := p.Game.Particles - p.Count;
  p.Count := 0;
  p.Items := nil;
end;

procedure RegisterGameFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('game_available?:', @f_available);
  Reg.Add('game_open@:$nn', @f_open);
  Reg.Add('game_step?:@', @f_step);
  Reg.Add('game_close@:@', @f_close);
  Reg.Add('game_delta:@', @f_delta);
  Reg.Add('game_fps:@', @f_fps);
  Reg.Add('game_width:@', @f_width);
  Reg.Add('game_height:@', @f_height);
  Reg.Add('game_background@:@n', @f_background);
  Reg.Add('game_fullscreen@:@n', @f_fullscreen);
  Reg.Add('game_fullscreen@:@?', @f_fullscreen);
  Reg.Add('game_smooth@:@n', @f_smooth);
  Reg.Add('game_smooth@:@?', @f_smooth);
  Reg.Add('game_camera@:@nn', @f_camera);
  Reg.Add('game_save@:@$', @f_save);
  Reg.Add('game_folder$:', @f_folder);
  Reg.Add('game_error:', @f_error);
  Reg.Add('game_errmsg$:', @f_errmsg);
  Reg.Add('game_clearerror:', @f_clearerror);

  Reg.Add('sprite@:@$', @f_sprite);
  Reg.Add('sprite_svg@:@$nn', @f_svg);
  Reg.Add('tilemap@:@$nnnn', @f_tilemap);
  Reg.Add('tilemap_free@:@', @f_mapfree);
  Reg.Add('tilemap_camera@:@nn', @f_mapsharing);
  Reg.Add('tilemap_repeat@:@n', @f_maprepeat);
  Reg.Add('tilemap_repeat@:@?', @f_maprepeat);
  Reg.Add('tilemap_layer@:@n', @f_maplayer);
  Reg.Add('tilemap_animate@:@nnn', @f_mapanimate);
  Reg.Add('tilemap_set@:@nnn', @f_mapset);
  Reg.Add('tilemap_get:@nn', @f_mapget);
  Reg.Add('tilemap_load@:@$', @f_mapload);
  Reg.Add('tilemap_solid@:@nn', @f_mapsolid);
  Reg.Add('tilemap_solid@:@n?', @f_mapsolid);
  Reg.Add('sprite_hitsmap?:@@', @f_hitsmap);
  Reg.Add('sprite_copy@:@', @f_copy);
  Reg.Add('sprite_free@:@', @f_free);
  Reg.Add('sprite_move@:@nn', @f_move);
  Reg.Add('sprite_moveby@:@nn', @f_moveby);
  Reg.Add('sprite_x:@', @f_x);
  Reg.Add('sprite_y:@', @f_y);
  Reg.Add('sprite_angle@:@n', @f_angle_set);
  Reg.Add('sprite_turn@:@n', @f_turn);
  Reg.Add('sprite_angle:@', @f_angle);
  Reg.Add('sprite_scale@:@n', @f_scale_set);
  Reg.Add('sprite_scale:@', @f_scale);
  Reg.Add('sprite_flip@:@nn', @f_flip);
  Reg.Add('sprite_flip@:@??', @f_flip);
  Reg.Add('sprite_flip@:@n?', @f_flip);
  Reg.Add('sprite_flip@:@?n', @f_flip);
  Reg.Add('sprite_opacity@:@n', @f_opacity);
  Reg.Add('sprite_tint@:@n', @f_tint);
  Reg.Add('sprite_layer@:@n', @f_layer);
  Reg.Add('sprite_camera@:@nn', @f_sharing);
  Reg.Add('sprite_blend@:@$', @f_blend);
  Reg.Add('sprite_visible@:@n', @f_visible_set);
  Reg.Add('sprite_visible@:@?', @f_visible_set);
  Reg.Add('sprite_visible?:@', @f_visible);
  Reg.Add('sprite_width:@', @f_spritewidth);
  Reg.Add('sprite_height:@', @f_spriteheight);
  Reg.Add('sprite_frames@:@nn', @f_frames);
  Reg.Add('sprite_frame@:@n', @f_frame_set);
  Reg.Add('sprite_frame:@', @f_frame);
  Reg.Add('sprite_play@:@nnnn', @f_play);
  Reg.Add('sprite_play@:@nnn?', @f_play);
  Reg.Add('sprite_stop@:@', @f_stop);
  Reg.Add('sprite_playing?:@', @f_playing);
  Reg.Add('sprite_hits?:@@', @f_hits);
  Reg.Add('sprite_hitbox@:@nn', @f_hitbox);
  Reg.Add('sprite_hitcircle@:@n', @f_hitcircle);
  Reg.Add('sprite_tag@:@$', @f_tag_set);
  Reg.Add('sprite_tag$:@', @f_tag);
  Reg.Add('sprite_firsthit@:@$', @f_firsthit);

  Reg.Add('particles@:@', @f_particles);
  Reg.Add('particles@:@$', @f_particles);
  Reg.Add('particles_free@:@', @f_partfree);
  Reg.Add('particles_move@:@nn', @f_partmove);
  Reg.Add('particles_area@:@nn', @f_partarea);
  Reg.Add('particles_burst@:@n', @f_partburst);
  Reg.Add('particles_flow@:@n', @f_partflow);
  Reg.Add('particles_life@:@nn', @f_partlife);
  Reg.Add('particles_speed@:@nn', @f_partspeed);
  Reg.Add('particles_angle@:@nn', @f_partangle);
  Reg.Add('particles_pull@:@nn', @f_partpull);
  Reg.Add('particles_scale@:@nn', @f_partscale);
  Reg.Add('particles_opacity@:@nn', @f_partopacity);
  Reg.Add('particles_tint@:@nn', @f_parttint);
  Reg.Add('particles_spin@:@nn', @f_partspin);
  Reg.Add('particles_blend@:@$', @f_partblend);
  Reg.Add('particles_layer@:@n', @f_partlayer);
  Reg.Add('particles_camera@:@nn', @f_partcamera);
  Reg.Add('particles_pause@:@n', @f_partpause);
  Reg.Add('particles_pause@:@?', @f_partpause);
  Reg.Add('particles_count:@', @f_partcount);
  Reg.Add('particles_clear@:@', @f_partclear);

  Reg.Add('draw_opacity@:@n', @f_drawopacity);
  Reg.Add('draw_line@:@nnnnn', @f_line);
  Reg.Add('draw_rect@:@nnnnn', @f_rect);
  Reg.Add('draw_fillrect@:@nnnnn', @f_fillrect);
  Reg.Add('draw_circle@:@nnnn', @f_circle);
  Reg.Add('draw_fillcircle@:@nnnn', @f_fillcircle);
  Reg.Add('draw_text@:@nn$n', @f_text);
  Reg.Add('draw_text@:@@nn$n', @f_fonttext);
  Reg.Add('font@:@$n', @f_font);

  Reg.Add('key_down?:$', @f_keydown);
  Reg.Add('key_hit?:$', @f_keyhit);
  Reg.Add('mouse_x:', @f_mousex);
  Reg.Add('mouse_y:', @f_mousey);
  Reg.Add('mouse_wheel:', @f_mousewheel);
  Reg.Add('mouse_down?:n', @f_mousedown);
  Reg.Add('mouse_hit?:n', @f_mousehit);
  Reg.Add('pad_count:', @f_padcount);
  Reg.Add('pad_down?:n$', @f_paddown);
  Reg.Add('pad_hit?:n$', @f_padhit);
  Reg.Add('pad_axis:n$', @f_padaxis);
  Reg.Add('pad_rumble?:nnn', @f_padrumble);
end;

end.
