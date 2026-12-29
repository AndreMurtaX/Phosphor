{******************************************************************************
  Phosphor BASIC -- an SVG drawing as pixels, without a library

  MIT License. Copyright (c) 2026 Andre Murta.

  ReadSvg draws a file once, at the size asked for, into the same four bytes a pixel
  PhosphorPicture gives for a PNG. sprite_svg@ makes a sprite of them.

  WHAT IS DRAWN: path, rect, circle, ellipse, line, polyline, polygon, g, use, symbol
  and nested svg; fill and stroke with colours, linear and radial gradients, opacity,
  dashes, joins and caps; transforms; viewBox; clip paths and masks; and a style sheet of plain
  selectors (tag, .class, #id). WHAT IS NOT: text, pictures inside, filters,
  patterns, markers, animation, scripts. Those are passed over, and the rest is drawn.
  docs/libraries/game.md has the whole list.

  NOTHING IS FETCHED. A drawing comes from anywhere: only a reference inside the same
  file (#name) is followed, an entity is what the file itself says, and a file may not make
  more work than AMay lets it: ten lines of <use> of <use> can ask for a billion shapes.

  HOW: every shape becomes straight edges in pixels, a stroke included, and the edges
  are counted on eight lines to a row, with the exact width of what is covered on each.
******************************************************************************}
unit PhosphorSvg;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, StrUtils, Math, PhosphorPicture;

type
  { Asked again and again while a drawing is made, with the work since the last time, in
    pieces of about ten nanoseconds. Refuses by raising EPictureRefused. }
  TSvgMay = procedure(AWork: Int64) of object;

{ A width or a height of 0 is what the file's own shape makes of the other. AAsk is asked
  first, with the size it comes to. nil when the bytes are no SVG, or a damaged one. }
function ReadSvg(const ABytes: RawByteString; AWidth, AHeight: Double; AAsk: TPictureMay;
                 AMay: TSvgMay): TPicturePixels;

var
  { About ten seconds, budget or no budget. A test lowers it, to wait for less. }
  SvgMostWork: Int64 = 1000000000;

implementation

const
  SUBROWS = 8;
  MOST_BYTES = 768 * 1024 * 1024;   // held at once by layers and masks
  MOST_POINTS = 5000000;            // of one shape
  MOST_ATTRS = 1000;                // of one element
  DEEPEST = 256;                    // elements within elements
  DEEPEST_DRAWN = 320;              // and with what <use> goes into
  LARGEST = 1e12;                   // a number in a file, either way
  FAR_AWAY = 1e12;                  // a place in pixels, either way
  TOLERANCE = 0.1;                  // of a pixel, between a curve and its edges

type
  ESvgDamaged = class(Exception);

  TPt = record X, Y: Double; end;
  TPts = array of TPt;
  { x' = A x + C y + E, y' = B x + D y + F }
  TMatrix = record A, B, C, D, E, F: Double; end;
  TBox = record X1, Y1, X2, Y2: Double; Any: Boolean; end;

  TAttr = record Name, Value: String; end;
  TNode = class
    Name: String;
    Above: TNode;
    Attrs: array of TAttr;
    Kids: array of TNode;
    KidCount: Integer;
    Text: String;
    Busy: Boolean;                  // being drawn: a <use> of it now would have no end
    Names: Boolean;                 // it says some --name
    Asked: array of record At: Integer; Value: String; end;  // attributes with a var(), as written
    destructor Destroy; override;
    function Has(const AName: String): Boolean;
    function Get(const AName: String; const ADefault: String = ''): String;
    procedure Put(const AName, AValue: String);
  end;

  TDeclaration = record
    Name, Value: String;
    Important: Boolean;
  end;
  TDeclarations = array of TDeclaration;

  TRule = record
    Tag, Id: String;
    Cls: array of String;           // each between blanks; it must have them all
    Root: Boolean;                  // :root, the outermost element
    Weight: Integer;
    Says: TDeclarations;
  end;

  TPaintKind = (pkNone, pkColor, pkGradient);
  TColor4 = record R, G, B, A: Double; end;
  TPaint = record
    Kind: TPaintKind;
    Color: TColor4;
    Ref: String;
  end;

  TMask = array of Byte;            // a byte a pixel; nil is all of them
  TNumbers = array of Double;
  TVars = array of TAttr;           // each --name with its value, worked out where it is said
  TCap = (cpButt, cpRound, cpSquare);
  TJoin = (jnMiter, jnRound, jnBevel);

  TState = record
    M: TMatrix;
    Fill, Stroke: TPaint;
    FillOpacity, StrokeOpacity: Double;
    Width, Miter, DashOffset, FontSize: Double;
    Dashes: TNumbers;
    EvenOdd, ClipEvenOdd, Visible, StrokeFirst: Boolean;
    Cap: TCap;
    Join: TJoin;
    Color: TColor4;
    Clip: TMask;
    ViewW, ViewH: Double;           // what a percentage is of
    Vars: TVars;
  end;

  TSubPath = record
    Pts: TPts;
    Smooth: array of Boolean;       // a point inside a curve
    Count: Integer;
    Closed: Boolean;
    Drawn: Boolean;                 // more than the moveto it begins with
  end;

  TPath = class
    Subs: array of TSubPath;
    Count: Integer;
    Total: Integer;                 // points of them all, and some for each
    Scale: Double;                  // pixels to a unit: how fine a curve is cut
    function Shown(AIndex: Integer): Boolean;
    procedure Start(AX, AY: Double);
    procedure Add(AX, AY: Double; ASmooth: Boolean);
    procedure Close;
    function Here: TPt;
    procedure Cubic(X1, Y1, X2, Y2, X, Y: Double);
    procedure Arc(RX, RY, ATurn: Double; ALarge, ASweep: Boolean; X, Y: Double);
    procedure Ellipse(CX, CY, RX, RY: Double);
    function Box: TBox;
  end;

  TEdge = record X1, Y1, X2, Y2: Double; Way: ShortInt; end;
  TCrossing = record X: Single; Way: ShortInt; end;

  TGradient = record
    Radial, Ready: Boolean;
    Back: TMatrix;                  // from pixels to the gradient's own space
    X1, Y1, X2, Y2, R, R0: Double;  // of a radial one: the middle, the focus, the radii
    Spread: (spPad, spReflect, spRepeat);
    Table: array[0..255] of TColor4;
    Before: TColor4;                // the first stop's, which another may cover at once
  end;

  TSvg = class
  private
    FText: RawByteString;
    FAt: Integer;
    FRoot: TNode;
    FIds: TStringList;
    FEntities: TStringList;         // name=value
    FSheets: array of record Media, Text: String; end;     // each ends what it leaves open
    FRules: array of TRule;
    FRuleCount: Integer;
    FImportant: Boolean;            // some rule says so
    FMay: TSvgMay;
    FWork, FDone, FHeld: Int64;
    FW, FH: Integer;
    FClips: Integer;                // clip paths within clip paths, now
    FWide, FHigh: Double;           // the size the file gives itself
    FPixels: array of Word;         // R G B A, each colour times its opacity
    FTouched: TRect;                // what of FPixels is not empty: Right and Bottom beyond it
    FEdges: array of TEdge;
    FEdgeCount: Integer;
    FCross: array of TCrossing;
    FCover: array of Double;
    FSteps: array of Double;
    procedure Spend(AWork: Int64);
    procedure Hold(ABytes: Int64);
    // the file
    function Peek(const AText: String): Boolean;
    procedure SkipPast(const AText: String);
    function NameHere: String;
    procedure Blank;
    procedure DocumentType;
    function Decoded(const AText: String; ADepth: Integer = 0): String;
    function Element(ADepth: Integer): TNode;
    procedure ReadSheet;
    procedure ReadRules(const S: String; ADepth: Integer);
    function OnScreen(const AMedia: String): Boolean;
    function Declarations(const S: String; ADepth: Integer = 0): TDeclarations;
    function Filled(const S: String; ANode: TNode; const AVars: TVars; ADepth: Integer;
                    out AGood: Boolean): String;
    procedure Answer(ANode: TNode; const AVars: TVars);
    function Known(ANode: TNode; const AVars: TVars): TVars;
    procedure Dress(ANode: TNode; const AVars: TVars);
    function ById(const ARef: String): TNode;
    // the shapes
    procedure AddEdge(const AFrom, ATo: TPt);
    procedure AddPolygon(const M: TMatrix; const APts: array of TPt; ACount: Integer; AOneWay: Boolean);
    procedure FillEdges(APath: TPath; const M: TMatrix);
    procedure StrokeEdges(APath: TPath; const S: TState);
    procedure StrokeLine(const APts: TPts; const ASmooth: array of Boolean; ACount: Integer;
                         AClosed: Boolean; const S: TState; AScale: Double);
    procedure Scan(AEvenOdd: Boolean; const APaint: TPaint; AOpacity: Double;
                   const S: TState; const ABox: TBox; var AMask: TMask; AToMask: Boolean);
    procedure Row(Y, AFrom, ATo: Integer; const APaint: TPaint; const AGradient: TGradient;
                  AOpacity: Double; const AClip: TMask; var AMask: TMask; AToMask: Boolean);
    function GradientOf(const ARef: String; const M: TMatrix; const ABox: TBox;
                        const S: TState; const ABehind: TColor4; out AGradient: TGradient;
                        out AFlat: TPaint): Boolean;
    function PathOf(ANode: TNode; const S: TState): TPath;
    // the drawing
    procedure Inherit(ANode: TNode; var S: TState);
    function ClipOf(const ARef: String; const S: TState; const ABox: TBox): TMask;
    function MaskOf(const ARef: String; const S: TState; const ABox: TBox; ADepth: Integer): TMask;
    procedure Outset(ANode: TNode; var S: TState);
    procedure Narrow(ANode: TNode; var S: TState; const ABox: TBox; ADepth: Integer);
    procedure ClipPart(ANode: TNode; S: TState; var AMask: TMask; ADepth: Integer);
    procedure Draw(ANode: TNode; const S: TState; ADepth: Integer; AUser: TNode = nil);
    procedure DrawSolid(ANode: TNode; S: TState; AShare: Double; ADepth: Integer; AUser: TNode);
    procedure Viewport(ANode, AUser: TNode; const S: TState; out X, Y, W, H: Double);
    procedure Cut(ANode, AUser: TNode; const AOuter: TState; var S: TState; X, Y, W, H: Double; ADepth: Integer);
    function UsedBy(ANode: TNode): TNode;
    procedure BoxOf(ANode, AUser: TNode; S: TState; const ABack: TMatrix; AInk: Boolean;
                    ADepth: Integer; var ABox: TBox);
    procedure BoxInside(ANode, AUser: TNode; const S: TState; const ABack: TMatrix; AInk: Boolean;
                        ADepth: Integer; var ABox: TBox);
    procedure DrawKids(ANode: TNode; const S: TState; ADepth: Integer);
    procedure IntoBox(ANode: TNode; var S: TState; AX, AY, AW, AH: Double);
  public
    constructor Create(const ABytes: RawByteString; AMay: TSvgMay);
    destructor Destroy; override;
    procedure Size(out AWidth, AHeight: Double);
    function Paint(AWidth, AHeight: Integer): TPicturePixels;
  end;

const
  Unmoved: TMatrix = (A: 1; B: 0; C: 0; D: 1; E: 0; F: 0);
  Black: TColor4 = (R: 0; G: 0; B: 0; A: 1);

procedure TooMuch;
begin
  raise EPictureRefused.Create('the drawing asks for too much work');
end;

procedure Damaged;
begin
  raise ESvgDamaged.Create('damaged');
end;

// --- places --------------------------------------------------------------------

{ NaN is the lower of the two. }
function Within(X, ALow, AHigh: Double): Double; inline;
begin
  if not (X >= ALow) then Result := ALow
  else if X > AHigh then Result := AHigh
  else Result := X;
end;

function Pt(X, Y: Double): TPt; inline;
begin
  Result.X := X;
  Result.Y := Y;
end;

{ Q first, then P. Kept from growing: a scale within a scale within a scale has no end. }
function Times(const P, Q: TMatrix): TMatrix;

  function Held(X: Double): Double; inline;
  begin
    Result := Within(X, -1e15, 1e15);
  end;

begin
  Result.A := Held(P.A * Q.A + P.C * Q.B);
  Result.B := Held(P.B * Q.A + P.D * Q.B);
  Result.C := Held(P.A * Q.C + P.C * Q.D);
  Result.D := Held(P.B * Q.C + P.D * Q.D);
  Result.E := Held(P.A * Q.E + P.C * Q.F + P.E);
  Result.F := Held(P.B * Q.E + P.D * Q.F + P.F);
end;

function Matrix(A, B, C, D, E, F: Double): TMatrix;
begin
  Result.A := A;
  Result.B := B;
  Result.C := C;
  Result.D := D;
  Result.E := E;
  Result.F := F;
end;

function Through(const M: TMatrix; X, Y: Double): TPt;
begin
  Result.X := M.A * X + M.C * Y + M.E;
  Result.Y := M.B * X + M.D * Y + M.F;
end;

function Undo(const M: TMatrix; out ABack: TMatrix): Boolean;
var
  det: Double;
begin
  det := M.A * M.D - M.B * M.C;
  ABack := Unmoved;
  Result := (Abs(det) > 1e-30) and (Abs(det) < 1e30);
  if not Result then Exit;
  ABack.A := M.D / det;
  ABack.B := -M.B / det;
  ABack.C := -M.C / det;
  ABack.D := M.A / det;
  ABack.E := (M.C * M.F - M.D * M.E) / det;
  ABack.F := (M.B * M.E - M.A * M.F) / det;
end;

function ScaleOf(const M: TMatrix): Double;
begin
  Result := Sqrt(Abs(M.A * M.D - M.B * M.C));
  if not (Result > 1e-9) then Result := 1e-9;
end;

{ NaN and what is too far for anything end up at the border of what is allowed. }
function Kept(X: Double): Double;
begin
  if IsNan(X) then Result := 0
  else if X > FAR_AWAY then Result := FAR_AWAY
  else if X < -FAR_AWAY then Result := -FAR_AWAY
  else Result := X;
end;

procedure Stretch(var ABox: TBox; X, Y: Double);
begin
  if not ABox.Any then
  begin
    ABox.X1 := X;
    ABox.X2 := X;
    ABox.Y1 := Y;
    ABox.Y2 := Y;
    ABox.Any := True;
    Exit;
  end;
  if X < ABox.X1 then ABox.X1 := X;
  if X > ABox.X2 then ABox.X2 := X;
  if Y < ABox.Y1 then ABox.Y1 := Y;
  if Y > ABox.Y2 then ABox.Y2 := Y;
end;

// --- numbers -------------------------------------------------------------------

{ The number at AAt, which moves past it and past the comma or blanks behind it. SVG
  lets numbers touch: "1.5.5-3" is three. }
function NextNumber(const S: String; var AAt: Integer; out ANumber: Double): Boolean;
var
  i, from: Integer;
  minus, digits: Boolean;
  tens, e: Integer;
  eMinus: Boolean;

  function Digit(K: Integer): Boolean;
  begin
    Result := (K <= Length(S)) and (S[K] in ['0'..'9']);
  end;

begin
  ANumber := 0;
  Result := False;
  while (AAt <= Length(S)) and (S[AAt] in [' ', #9, #10, #13, ',']) do Inc(AAt);
  i := AAt;
  minus := False;
  if (i <= Length(S)) and (S[i] in ['+', '-']) then begin minus := S[i] = '-'; Inc(i); end;
  digits := False;
  tens := 0;
  while Digit(i) do
  begin
    if ANumber < 1e17 then ANumber := ANumber * 10 + Ord(S[i]) - Ord('0') else Inc(tens);
    digits := True;
    Inc(i);
  end;
  if (i <= Length(S)) and (S[i] = '.') then
  begin
    Inc(i);
    while Digit(i) do
    begin
      if ANumber < 1e17 then
      begin
        ANumber := ANumber * 10 + Ord(S[i]) - Ord('0');
        Dec(tens);
      end;
      digits := True;
      Inc(i);
    end;
  end;
  if not digits then begin ANumber := 0; Exit; end;
  if (i <= Length(S)) and (S[i] in ['e', 'E']) then
  begin
    from := i + 1;
    eMinus := (from <= Length(S)) and (S[from] = '-');
    if (from <= Length(S)) and (S[from] in ['+', '-']) then Inc(from);
    if Digit(from) then                               // or it is the unit "em"
    begin
      e := 0;
      while Digit(from) do
      begin
        if e < 1000 then e := e * 10 + Ord(S[from]) - Ord('0');
        Inc(from);
      end;
      if eMinus then e := -e;
      tens := tens + e;
      i := from;
    end;
  end;
  if tens < -300 then ANumber := 0
  else if tens > 30 then ANumber := LARGEST * Ord(ANumber > 0)
  else ANumber := ANumber * Power(10, tens);
  if ANumber > LARGEST then ANumber := LARGEST;
  if ANumber < 1 / LARGEST then ANumber := 0;
  if minus then ANumber := -ANumber;
  AAt := i;
  Result := True;
end;

function NumbersOf(const S: String): TNumbers;
var
  at, n: Integer;
  x: Double;
begin
  Result := nil;
  at := 1;
  n := 0;
  while NextNumber(S, at, x) do
  begin
    if n > High(Result) then SetLength(Result, n * 2 + 8);
    Result[n] := x;
    Inc(n);
    if (at <= Length(S)) and (S[at] in ['a'..'z', 'A'..'Z', '%']) then
      while (at <= Length(S)) and (S[at] in ['a'..'z', 'A'..'Z', '%']) do Inc(at);
  end;
  SetLength(Result, n);
end;

{ How many units one of AUnit is; AOf is what 100% is. }
function UnitOf(const AUnit: String; AOf, AFont: Double): Double;
begin
  Result := 1;
  case LowerCase(AUnit) of
    '%': Result := AOf / 100;
    'pt': Result := 4 / 3;
    'pc': Result := 16;
    'mm': Result := 96 / 25.4;
    'cm': Result := 96 / 2.54;
    'in': Result := 96;
    'q': Result := 96 / 101.6;
    'em': Result := AFont;
    'rem': Result := 16;
    'ex', 'ch': Result := AFont / 2;
    { Angles, in degrees. }
    'rad': Result := 180 / Pi;
    'grad': Result := 0.9;
    'turn': Result := 360;
  end;
end;

{ A length in units. }
function LengthOf(const S: String; AOf, AFont, ADefault: Double): Double;
var
  at: Integer;
begin
  at := 1;
  if not NextNumber(S, at, Result) then Exit(ADefault);
  Result := Result * UnitOf(Trim(Copy(S, at, 4)), AOf, AFont);
end;

{ A list of them. }
function LengthsOf(const S: String; AOf, AFont: Double): TNumbers;
var
  at, from, n: Integer;
  x: Double;
begin
  Result := nil;
  at := 1;
  n := 0;
  while NextNumber(S, at, x) do
  begin
    from := at;
    while (at <= Length(S)) and (S[at] in ['a'..'z', 'A'..'Z', '%']) do Inc(at);
    if n > High(Result) then SetLength(Result, n * 2 + 8);
    Result[n] := x * UnitOf(Copy(S, from, at - from), AOf, AFont);
    Inc(n);
  end;
  SetLength(Result, n);
end;

function Fraction(const S: String; ADefault: Double): Double;
var
  at: Integer;
begin
  at := 1;
  if not NextNumber(S, at, Result) then Exit(ADefault);
  if (at <= Length(S)) and (S[at] = '%') then Result := Result / 100;
  if Result < 0 then Result := 0;
  if Result > 1 then Result := 1;
end;

// --- colours -------------------------------------------------------------------

const
  Named: array[0..147] of record Name: String; Rgb: LongWord; end = (
    (Name: 'aliceblue'; Rgb: $F0F8FF), (Name: 'antiquewhite'; Rgb: $FAEBD7),
    (Name: 'aqua'; Rgb: $00FFFF), (Name: 'aquamarine'; Rgb: $7FFFD4),
    (Name: 'azure'; Rgb: $F0FFFF), (Name: 'beige'; Rgb: $F5F5DC),
    (Name: 'bisque'; Rgb: $FFE4C4), (Name: 'black'; Rgb: $000000),
    (Name: 'blanchedalmond'; Rgb: $FFEBCD), (Name: 'blue'; Rgb: $0000FF),
    (Name: 'blueviolet'; Rgb: $8A2BE2), (Name: 'brown'; Rgb: $A52A2A),
    (Name: 'burlywood'; Rgb: $DEB887), (Name: 'cadetblue'; Rgb: $5F9EA0),
    (Name: 'chartreuse'; Rgb: $7FFF00), (Name: 'chocolate'; Rgb: $D2691E),
    (Name: 'coral'; Rgb: $FF7F50), (Name: 'cornflowerblue'; Rgb: $6495ED),
    (Name: 'cornsilk'; Rgb: $FFF8DC), (Name: 'crimson'; Rgb: $DC143C),
    (Name: 'cyan'; Rgb: $00FFFF), (Name: 'darkblue'; Rgb: $00008B),
    (Name: 'darkcyan'; Rgb: $008B8B), (Name: 'darkgoldenrod'; Rgb: $B8860B),
    (Name: 'darkgray'; Rgb: $A9A9A9), (Name: 'darkgreen'; Rgb: $006400),
    (Name: 'darkgrey'; Rgb: $A9A9A9), (Name: 'darkkhaki'; Rgb: $BDB76B),
    (Name: 'darkmagenta'; Rgb: $8B008B), (Name: 'darkolivegreen'; Rgb: $556B2F),
    (Name: 'darkorange'; Rgb: $FF8C00), (Name: 'darkorchid'; Rgb: $9932CC),
    (Name: 'darkred'; Rgb: $8B0000), (Name: 'darksalmon'; Rgb: $E9967A),
    (Name: 'darkseagreen'; Rgb: $8FBC8F), (Name: 'darkslateblue'; Rgb: $483D8B),
    (Name: 'darkslategray'; Rgb: $2F4F4F), (Name: 'darkslategrey'; Rgb: $2F4F4F),
    (Name: 'darkturquoise'; Rgb: $00CED1), (Name: 'darkviolet'; Rgb: $9400D3),
    (Name: 'deeppink'; Rgb: $FF1493), (Name: 'deepskyblue'; Rgb: $00BFFF),
    (Name: 'dimgray'; Rgb: $696969), (Name: 'dimgrey'; Rgb: $696969),
    (Name: 'dodgerblue'; Rgb: $1E90FF), (Name: 'firebrick'; Rgb: $B22222),
    (Name: 'floralwhite'; Rgb: $FFFAF0), (Name: 'forestgreen'; Rgb: $228B22),
    (Name: 'fuchsia'; Rgb: $FF00FF), (Name: 'gainsboro'; Rgb: $DCDCDC),
    (Name: 'ghostwhite'; Rgb: $F8F8FF), (Name: 'gold'; Rgb: $FFD700),
    (Name: 'goldenrod'; Rgb: $DAA520), (Name: 'gray'; Rgb: $808080),
    (Name: 'green'; Rgb: $008000), (Name: 'greenyellow'; Rgb: $ADFF2F),
    (Name: 'grey'; Rgb: $808080), (Name: 'honeydew'; Rgb: $F0FFF0),
    (Name: 'hotpink'; Rgb: $FF69B4), (Name: 'indianred'; Rgb: $CD5C5C),
    (Name: 'indigo'; Rgb: $4B0082), (Name: 'ivory'; Rgb: $FFFFF0),
    (Name: 'khaki'; Rgb: $F0E68C), (Name: 'lavender'; Rgb: $E6E6FA),
    (Name: 'lavenderblush'; Rgb: $FFF0F5), (Name: 'lawngreen'; Rgb: $7CFC00),
    (Name: 'lemonchiffon'; Rgb: $FFFACD), (Name: 'lightblue'; Rgb: $ADD8E6),
    (Name: 'lightcoral'; Rgb: $F08080), (Name: 'lightcyan'; Rgb: $E0FFFF),
    (Name: 'lightgoldenrodyellow'; Rgb: $FAFAD2), (Name: 'lightgray'; Rgb: $D3D3D3),
    (Name: 'lightgreen'; Rgb: $90EE90), (Name: 'lightgrey'; Rgb: $D3D3D3),
    (Name: 'lightpink'; Rgb: $FFB6C1), (Name: 'lightsalmon'; Rgb: $FFA07A),
    (Name: 'lightseagreen'; Rgb: $20B2AA), (Name: 'lightskyblue'; Rgb: $87CEFA),
    (Name: 'lightslategray'; Rgb: $778899), (Name: 'lightslategrey'; Rgb: $778899),
    (Name: 'lightsteelblue'; Rgb: $B0C4DE), (Name: 'lightyellow'; Rgb: $FFFFE0),
    (Name: 'lime'; Rgb: $00FF00), (Name: 'limegreen'; Rgb: $32CD32),
    (Name: 'linen'; Rgb: $FAF0E6), (Name: 'magenta'; Rgb: $FF00FF),
    (Name: 'maroon'; Rgb: $800000), (Name: 'mediumaquamarine'; Rgb: $66CDAA),
    (Name: 'mediumblue'; Rgb: $0000CD), (Name: 'mediumorchid'; Rgb: $BA55D3),
    (Name: 'mediumpurple'; Rgb: $9370DB), (Name: 'mediumseagreen'; Rgb: $3CB371),
    (Name: 'mediumslateblue'; Rgb: $7B68EE), (Name: 'mediumspringgreen'; Rgb: $00FA9A),
    (Name: 'mediumturquoise'; Rgb: $48D1CC), (Name: 'mediumvioletred'; Rgb: $C71585),
    (Name: 'midnightblue'; Rgb: $191970), (Name: 'mintcream'; Rgb: $F5FFFA),
    (Name: 'mistyrose'; Rgb: $FFE4E1), (Name: 'moccasin'; Rgb: $FFE4B5),
    (Name: 'navajowhite'; Rgb: $FFDEAD), (Name: 'navy'; Rgb: $000080),
    (Name: 'oldlace'; Rgb: $FDF5E6), (Name: 'olive'; Rgb: $808000),
    (Name: 'olivedrab'; Rgb: $6B8E23), (Name: 'orange'; Rgb: $FFA500),
    (Name: 'orangered'; Rgb: $FF4500), (Name: 'orchid'; Rgb: $DA70D6),
    (Name: 'palegoldenrod'; Rgb: $EEE8AA), (Name: 'palegreen'; Rgb: $98FB98),
    (Name: 'paleturquoise'; Rgb: $AFEEEE), (Name: 'palevioletred'; Rgb: $DB7093),
    (Name: 'papayawhip'; Rgb: $FFEFD5), (Name: 'peachpuff'; Rgb: $FFDAB9),
    (Name: 'peru'; Rgb: $CD853F), (Name: 'pink'; Rgb: $FFC0CB),
    (Name: 'plum'; Rgb: $DDA0DD), (Name: 'powderblue'; Rgb: $B0E0E6),
    (Name: 'purple'; Rgb: $800080), (Name: 'rebeccapurple'; Rgb: $663399),
    (Name: 'red'; Rgb: $FF0000), (Name: 'rosybrown'; Rgb: $BC8F8F),
    (Name: 'royalblue'; Rgb: $4169E1), (Name: 'saddlebrown'; Rgb: $8B4513),
    (Name: 'salmon'; Rgb: $FA8072), (Name: 'sandybrown'; Rgb: $F4A460),
    (Name: 'seagreen'; Rgb: $2E8B57), (Name: 'seashell'; Rgb: $FFF5EE),
    (Name: 'sienna'; Rgb: $A0522D), (Name: 'silver'; Rgb: $C0C0C0),
    (Name: 'skyblue'; Rgb: $87CEEB), (Name: 'slateblue'; Rgb: $6A5ACD),
    (Name: 'slategray'; Rgb: $708090), (Name: 'slategrey'; Rgb: $708090),
    (Name: 'snow'; Rgb: $FFFAFA), (Name: 'springgreen'; Rgb: $00FF7F),
    (Name: 'steelblue'; Rgb: $4682B4), (Name: 'tan'; Rgb: $D2B48C),
    (Name: 'teal'; Rgb: $008080), (Name: 'thistle'; Rgb: $D8BFD8),
    (Name: 'tomato'; Rgb: $FF6347), (Name: 'turquoise'; Rgb: $40E0D0),
    (Name: 'violet'; Rgb: $EE82EE), (Name: 'wheat'; Rgb: $F5DEB3),
    (Name: 'white'; Rgb: $FFFFFF), (Name: 'whitesmoke'; Rgb: $F5F5F5),
    (Name: 'yellow'; Rgb: $FFFF00), (Name: 'yellowgreen'; Rgb: $9ACD32));

function Rgba(R, G, B: Integer; A: Double): TColor4;
begin
  Result.R := EnsureRange(R, 0, 255) / 255;
  Result.G := EnsureRange(G, 0, 255) / 255;
  Result.B := EnsureRange(B, 0, 255) / 255;
  Result.A := A;
end;

function Hue(AHue, ASat, ALight, AAlpha: Double): TColor4;

  function Part(N: Double): Double;
  var
    k: Double;
  begin
    k := N + AHue / 30;
    k := k - Floor64(k / 12) * 12;
    Result := ALight - ASat * Min(ALight, 1.0 - ALight) * Max(-1.0, Min(Min(k - 3.0, 9.0 - k), 1.0));
  end;

begin
  AHue := AHue - Floor64(AHue / 360) * 360;
  Result.R := Part(0);
  Result.G := Part(8);
  Result.B := Part(4);
  Result.A := AAlpha;
end;

function ColorOf(const S: String; const ACurrent: TColor4; out AColor: TColor4): Boolean;
var
  t, inner: String;
  i, at, n: Integer;
  v: array[0..3] of Double;
  x: Double;

  function Hex(AFrom, ALen: Integer): Integer;
  begin
    if not TryStrToInt('$' + Copy(t, AFrom, ALen), Result) then Result := -1;
    if ALen = 1 then Result := Result * 17;
  end;

begin
  Result := True;
  AColor := Black;
  t := LowerCase(Trim(S));
  if t = '' then Exit(False);
  if t = 'currentcolor' then begin AColor := ACurrent; Exit; end;
  if t = 'transparent' then begin AColor := Rgba(0, 0, 0, 0); Exit; end;
  if t[1] = '#' then
  begin
    for i := 2 to Length(t) do if not (t[i] in ['0'..'9', 'a'..'f']) then Exit(False);
    case Length(t) of
      4: AColor := Rgba(Hex(2, 1), Hex(3, 1), Hex(4, 1), 1);
      5: AColor := Rgba(Hex(2, 1), Hex(3, 1), Hex(4, 1), Hex(5, 1) / 255);
      7: AColor := Rgba(Hex(2, 2), Hex(4, 2), Hex(6, 2), 1);
      9: AColor := Rgba(Hex(2, 2), Hex(4, 2), Hex(6, 2), Hex(8, 2) / 255);
    else
      Result := False;
    end;
    Exit;
  end;
  if (Copy(t, 1, 3) = 'rgb') or (Copy(t, 1, 3) = 'hsl') then
  begin
    i := Pos('(', t);
    if i = 0 then Exit(False);
    inner := StringReplace(Copy(t, i + 1, Pos(')', t + ')') - i - 1), '/', ' ', []);
    inner := StringReplace(inner, 'none', '0', [rfReplaceAll]);
    at := 1;
    n := 0;
    v[3] := 1;
    while (n < 4) and NextNumber(inner, at, x) do
    begin
      i := at;
      while (at <= Length(inner)) and (inner[at] in ['a'..'z', '%']) do Inc(at);
      if (t[1] = 'h') and (n = 0) then x := x * UnitOf(Copy(inner, i, at - i), 1, 1)
      else if (t[1] = 'h') and (n < 3) then x := x / 100
      else if Copy(inner, i, 1) = '%' then
      begin
        if n < 3 then x := x * 2.55 else x := x / 100;
      end;
      v[n] := x;
      Inc(n);
    end;
    if n < 3 then Exit(False);
    v[3] := Within(v[3], 0.0, 1.0);
    if t[1] = 'r' then
      AColor := Rgba(Round(Within(v[0], 0.0, 255.0)), Round(Within(v[1], 0.0, 255.0)),
                     Round(Within(v[2], 0.0, 255.0)), v[3])
    else
      AColor := Hue(Within(v[0], -1e6, 1e6), Within(v[1], 0.0, 1.0),
                    Within(v[2], 0.0, 1.0), v[3]);
    Exit;
  end;
  for i := 0 to High(Named) do
    if Named[i].Name = t then
    begin
      AColor := Rgba(Named[i].Rgb shr 16, (Named[i].Rgb shr 8) and 255, Named[i].Rgb and 255, 1);
      Exit;
    end;
  Result := False;
end;

{ url(#name) as "name", and what comes behind it. }
function RefOf(const S: String; out ARest: String): String;
var
  i, j: Integer;
begin
  Result := '';
  ARest := '';
  i := Pos('url(', LowerCase(S));
  if i = 0 then Exit;
  j := i + 4;
  while (j <= Length(S)) and (S[j] <> ')') do Inc(j);
  Result := Trim(Copy(S, i + 4, j - i - 4));
  ARest := Trim(Copy(S, j + 1, MaxInt));
  Result := StringReplace(StringReplace(Result, '"', '', [rfReplaceAll]), '''', '', [rfReplaceAll]);
  if (Result <> '') and (Result[1] = '#') then Delete(Result, 1, 1) else Result := '';
end;

procedure PaintFrom(const S: String; const ACurrent: TColor4; var APaint: TPaint);
var
  rest: String;
  c: TColor4;
begin
  if Pos('url(', LowerCase(S)) > 0 then
  begin
    APaint.Ref := RefOf(S, rest);
    APaint.Kind := pkGradient;
    { What to take when there is no such gradient. }
    if not ColorOf(rest, ACurrent, APaint.Color) then APaint.Color := Rgba(0, 0, 0, 0);
    if APaint.Ref = '' then APaint.Kind := pkColor;
  end
  else if LowerCase(Trim(S)) = 'none' then APaint.Kind := pkNone
  else if ColorOf(S, ACurrent, c) then
  begin
    APaint.Kind := pkColor;
    APaint.Color := c;
  end;
end;

{ A list of transforms, the first of them the last to act. AWide and AHigh are what a
  percentage is of. AGood: all of it was understood. }
function TransformOf(const S: String; AWide, AHigh, AFont: Double; out AGood: Boolean): TMatrix;
var
  i, j, k: Integer;
  word_, inner: String;
  n, up: TNumbers;
  m: TMatrix;
  a, c, w, x, y, z: Double;

  function N_(AIndex: Integer; ADefault: Double): Double;
  begin
    if AIndex <= High(n) then Result := n[AIndex] else Result := ADefault;
  end;

  function Slope(AAngle: Double): Double;
  begin
    Result := Within(Tan(DegToRad(FMod(AAngle, 180.0))), -1e6, 1e6);
  end;

  function Turned(AAngle: Double): Double;
  begin
    Result := DegToRad(FMod(AAngle, 360.0));
  end;

begin
  Result := Unmoved;
  AGood := False;
  i := 1;
  while i <= Length(S) do
  begin
    j := i;
    while (j <= Length(S)) and (S[j] <> '(') do Inc(j);
    word_ := LowerCase(Trim(StringReplace(Copy(S, i, j - i), ',', ' ', [rfReplaceAll])));
    if j > Length(S) then
    begin
      AGood := (word_ = '') or (word_ = 'none');
      Exit;
    end;
    k := j;
    while (k <= Length(S)) and (S[k] <> ')') do Inc(k);
    inner := Copy(S, j + 1, k - j - 1);
    if Copy(word_, 1, 5) = 'scale' then n := LengthsOf(inner, 1, AFont)
    else n := LengthsOf(inner, AWide, AFont);
    i := k + 1;
    m := Unmoved;
    if n = nil then Exit;
    case word_ of
      'translate', 'translate3d', 'translatey':
      begin
        up := LengthsOf(inner, AHigh, AFont);
        if word_ = 'translatey' then m.F := up[0]
        else
        begin
          m.E := n[0];
          if Length(up) > 1 then m.F := up[1];
        end;
      end;
      'translatex': m.E := n[0];
      'scale', 'scale3d': m := Matrix(n[0], 0, 0, N_(1, n[0]), 0, 0);
      'scalex': m.A := n[0];
      'scaley': m.D := n[0];
      'matrix': if Length(n) = 6 then m := Matrix(n[0], n[1], n[2], n[3], n[4], n[5]) else Exit;
      { Seen from the front, with no perspective: what is said of the depth alone does
        nothing, and a turn round a line of the page makes things narrow. }
      'translatez', 'scalez', 'perspective': ;
      'rotatex': m.D := Cos(Turned(n[0]));
      'rotatey': m.A := Cos(Turned(n[0]));
      'matrix3d':
        if Length(n) = 16 then m := Matrix(n[0], n[1], n[4], n[5], n[12], n[13]) else Exit;
      'rotate3d':
      begin
        if Length(n) <> 4 then Exit;
        x := n[0];
        y := n[1];
        z := n[2];
        w := Sqrt(x * x + y * y + z * z);
        if w > 0 then
        begin
          x := x / w;
          y := y / w;
          z := z / w;
          a := Sin(Turned(n[3]));
          c := Cos(Turned(n[3]));
          m := Matrix(c + x * x * (1 - c), x * y * (1 - c) + z * a,
                      x * y * (1 - c) - z * a, c + y * y * (1 - c), 0, 0);
        end;
      end;
      'rotate', 'rotatez':
      begin
        w := Turned(n[0]);
        a := Sin(w);
        c := Cos(w);
        m := Times(Matrix(1, 0, 0, 1, N_(1, 0), N_(2, 0)),
                   Times(Matrix(c, a, -a, c, 0, 0), Matrix(1, 0, 0, 1, -N_(1, 0), -N_(2, 0))));
      end;
      'skewx': m.C := Slope(n[0]);
      'skewy': m.B := Slope(n[0]);
      'skew': m := Matrix(1, Slope(N_(1, 0)), Slope(n[0]), 1, 0, 0);
    else
      Exit;
    end;
    Result := Times(Result, m);
  end;
  AGood := True;
end;

{ The transform of ANode, round the place its transform-origin names; the outermost element
  turns round its middle if it names none. }
function TransformAt(ANode: TNode; const S: TState): TMatrix;
var
  origin, one: String;
  place: array[0..1] of Double;
  i, k: Integer;
  good: Boolean;
begin
  Result := TransformOf(ANode.Get('transform'), S.ViewW, S.ViewH, S.FontSize, good);
  origin := Trim(LowerCase(ANode.Get('transform-origin')));
  if (origin = '') and (ANode.Above <> nil) then Exit;
  place[0] := S.ViewW / 2;
  place[1] := S.ViewH / 2;
  k := 0;
  for i := 1 to Min(2, WordCount(origin, [' ', #9, #10, #13, ','])) do
  begin
    one := ExtractWord(i, origin, [' ', #9, #10, #13, ',']);
    case one of
      'left': place[0] := 0;
      'right': place[0] := S.ViewW;
      'top': place[1] := 0;
      'bottom': place[1] := S.ViewH;
      'center': ;
    else
      if k = 0 then place[0] := LengthOf(one, S.ViewW, S.FontSize, 0)
      else if k = 1 then place[1] := LengthOf(one, S.ViewH, S.FontSize, 0);
    end;
    Inc(k);
  end;
  Result := Times(Matrix(1, 0, 0, 1, place[0], place[1]),
                  Times(Result, Matrix(1, 0, 0, 1, -place[0], -place[1])));
end;

// --- a path ----------------------------------------------------------------------

procedure TPath.Start(AX, AY: Double);
begin
  { A moveto right after another takes its place. }
  if (Count > 0) and not Shown(Count - 1) then Dec(Count);
  if Count > High(Subs) then SetLength(Subs, Count * 2 + 4);
  Subs[Count] := Default(TSubPath);
  Inc(Count);
  Inc(Total, 4);
  Add(AX, AY, False);
  Subs[Count - 1].Drawn := False;
end;

{ A moveto alone draws nothing, not even the round end of a line. }
function TPath.Shown(AIndex: Integer): Boolean;
begin
  Result := Subs[AIndex].Drawn or Subs[AIndex].Closed;
end;

procedure TPath.Add(AX, AY: Double; ASmooth: Boolean);
begin
  if Total >= MOST_POINTS then TooMuch();
  Inc(Total);
  with Subs[Count - 1] do
  begin
    if Count > High(Pts) then
    begin
      SetLength(Pts, Count * 2 + 4);
      SetLength(Smooth, Length(Pts));
    end;
    Pts[Count] := Pt(AX, AY);
    Smooth[Count] := ASmooth;
    Inc(Count);
    Drawn := True;
  end;
end;

procedure TPath.Close;
begin
  if Count > 0 then Subs[Count - 1].Closed := True;
end;

function TPath.Here: TPt;
begin
  with Subs[Count - 1] do Result := Pts[Count - 1];
end;

function Steps(AWork: Double): Integer;
begin
  if not (AWork < 4e4) then Result := 200 else Result := Max(1, Ceil(Sqrt(AWork)));
end;

procedure TPath.Cubic(X1, Y1, X2, Y2, X, Y: Double);
var
  p: TPt;
  n, i: Integer;
  t, u, d: Double;
begin
  p := Here();
  d := Max(Hypot(p.X - 2 * X1 + X2, p.Y - 2 * Y1 + Y2), Hypot(X1 - 2 * X2 + X, Y1 - 2 * Y2 + Y));
  n := Steps(0.75 * d * Scale / TOLERANCE);         // how far n straight pieces are off
  for i := 1 to n - 1 do
  begin
    t := i / n;
    u := 1 - t;
    Add(u * u * u * p.X + 3 * u * u * t * X1 + 3 * u * t * t * X2 + t * t * t * X,
        u * u * u * p.Y + 3 * u * u * t * Y1 + 3 * u * t * t * Y2 + t * t * t * Y, True);
  end;
  Add(X, Y, False);
end;

{ From here to (X, Y) on an ellipse, as SVG's appendix on arcs has it. }
procedure TPath.Arc(RX, RY, ATurn: Double; ALarge, ASweep: Boolean; X, Y: Double);
var
  p: TPt;
  c, s, dx, dy, px, py, k, cx, cy, mx, my, a1, a2, t: Double;
  n, i: Integer;
begin
  p := Here();
  RX := Abs(RX);
  RY := Abs(RY);
  if (p.X = X) and (p.Y = Y) then Exit;
  if not (RX > 1e-12) or not (RY > 1e-12) then begin Add(X, Y, False); Exit; end;
  ATurn := DegToRad(FMod(ATurn, 360.0));
  c := Cos(ATurn);
  s := Sin(ATurn);
  dx := (p.X - X) / 2;
  dy := (p.Y - Y) / 2;
  px := c * dx + s * dy;
  py := c * dy - s * dx;
  k := Sqr(px / RX) + Sqr(py / RY);
  if not (k < 1e20) then begin Add(X, Y, False); Exit; end;
  if k > 1 then begin RX := RX * Sqrt(k); RY := RY * Sqrt(k); k := 1; end;
  k := Sqrt(Max(0.0, 1.0 / k - 1.0));
  if ALarge = ASweep then k := -k;
  cx := k * RX * py / RY;
  cy := -k * RY * px / RX;
  mx := c * cx - s * cy + (p.X + X) / 2;
  my := s * cx + c * cy + (p.Y + Y) / 2;
  a1 := ArcTan2((py - cy) / RY, (px - cx) / RX);
  a2 := ArcTan2((-py - cy) / RY, (-px - cx) / RX) - a1;
  if ASweep and (a2 < 0) then a2 := a2 + 2 * Pi;
  if not ASweep and (a2 > 0) then a2 := a2 - 2 * Pi;
  n := Steps(Sqr(a2) * Max(RX, RY) * Scale / 8 / TOLERANCE);
  n := Max(n, Ceil(Abs(a2)));
  for i := 1 to n - 1 do
  begin
    t := a1 + a2 * i / n;
    Add(mx + c * RX * Cos(t) - s * RY * Sin(t), my + s * RX * Cos(t) + c * RY * Sin(t), True);
  end;
  Add(X, Y, False);
end;

procedure TPath.Ellipse(CX, CY, RX, RY: Double);
begin
  Start(CX + RX, CY);
  Arc(RX, RY, 0, False, True, CX, CY + RY);
  Arc(RX, RY, 0, False, True, CX - RX, CY);
  Arc(RX, RY, 0, False, True, CX, CY - RY);
  Arc(RX, RY, 0, False, True, CX + RX, CY);
  with Subs[Count - 1] do FillChar(Smooth[0], Length(Smooth), 1);
  Close();
end;

function TPath.Box: TBox;
var
  i, j: Integer;
begin
  Result := Default(TBox);
  for i := 0 to Count - 1 do
    if Shown(i) then
      for j := 0 to Subs[i].Count - 1 do Stretch(Result, Subs[i].Pts[j].X, Subs[i].Pts[j].Y);
end;

{ The "d" of a path. What it means ends at the first mistake, and that much is drawn. }
procedure PathData(const S: String; APath: TPath);
var
  at: Integer;
  command, last: Char;
  v: array[0..6] of Double;
  p, first, bend: TPt;
  open_: Boolean;

  function Numbers(ACount: Integer): Boolean;
  var
    i: Integer;
  begin
    for i := 0 to ACount - 1 do
      if not NextNumber(S, at, v[i]) then Exit(False);
    Result := True;
  end;

  function Flag(out AValue: Double): Boolean;           // one digit, and nothing need follow
  begin
    AValue := 0;
    while (at <= Length(S)) and (S[at] in [' ', #9, #10, #13, ',']) do Inc(at);
    Result := (at <= Length(S)) and (S[at] in ['0', '1']);
    if Result then begin AValue := Ord(S[at]) - Ord('0'); Inc(at); end;
  end;

  procedure Relative(AX, AY: Integer);
  begin
    if command in ['a'..'z'] then begin v[AX] := v[AX] + p.X; v[AY] := v[AY] + p.Y; end;
  end;

  procedure Ready;                                       // after a z, a line starts anew
  begin
    if not open_ then APath.Start(p.X, p.Y);
    open_ := True;
  end;

begin
  at := 1;
  command := #0;
  last := #0;
  p := Pt(0, 0);
  first := p;
  bend := p;
  open_ := False;
  while True do
  begin
    while (at <= Length(S)) and (S[at] in [' ', #9, #10, #13, ',']) do Inc(at);
    if at > Length(S) then Exit;
    if S[at] in ['A'..'Z', 'a'..'z'] then begin command := S[at]; Inc(at); end
    else if command in [#0, 'Z', 'z'] then Exit
    else if command = 'M' then command := 'L'
    else if command = 'm' then command := 'l';
    if (command <> 'M') and (command <> 'm') and (last = #0) then Exit;
    case UpCase(command) of
      'M':
      begin
        if not Numbers(2) then Exit;
        Relative(0, 1);
        p := Pt(v[0], v[1]);
        first := p;
        APath.Start(p.X, p.Y);
        open_ := True;
      end;
      'Z':
      begin
        if open_ then APath.Close();
        open_ := False;
        p := first;
      end;
      'L':
      begin
        if not Numbers(2) then Exit;
        Relative(0, 1);
        Ready();
        p := Pt(v[0], v[1]);
        APath.Add(p.X, p.Y, False);
      end;
      'H':
      begin
        if not Numbers(1) then Exit;
        if command = 'h' then v[0] := v[0] + p.X;
        Ready();
        p.X := v[0];
        APath.Add(p.X, p.Y, False);
      end;
      'V':
      begin
        if not Numbers(1) then Exit;
        if command = 'v' then v[0] := v[0] + p.Y;
        Ready();
        p.Y := v[0];
        APath.Add(p.X, p.Y, False);
      end;
      'C', 'S':
      begin
        if UpCase(command) = 'C' then
        begin
          if not Numbers(6) then Exit;
          Relative(0, 1);
          Relative(2, 3);
          Relative(4, 5);
        end
        else
        begin
          if not Numbers(4) then Exit;
          Relative(0, 1);
          Relative(2, 3);
          v[4] := v[2];
          v[5] := v[3];
          v[2] := v[0];
          v[3] := v[1];
          if UpCase(last) in ['C', 'S'] then
          begin
            v[0] := 2 * p.X - bend.X;
            v[1] := 2 * p.Y - bend.Y;
          end
          else begin v[0] := p.X; v[1] := p.Y; end;
        end;
        Ready();
        APath.Cubic(v[0], v[1], v[2], v[3], v[4], v[5]);
        bend := Pt(v[2], v[3]);
        p := Pt(v[4], v[5]);
      end;
      'Q', 'T':
      begin
        if UpCase(command) = 'Q' then
        begin
          if not Numbers(4) then Exit;
          Relative(0, 1);
          Relative(2, 3);
          bend := Pt(v[0], v[1]);
        end
        else
        begin
          if not Numbers(2) then Exit;
          Relative(0, 1);
          v[2] := v[0];
          v[3] := v[1];
          if UpCase(last) in ['Q', 'T'] then bend := Pt(2 * p.X - bend.X, 2 * p.Y - bend.Y)
          else bend := p;
        end;
        Ready();
        APath.Cubic(p.X + (bend.X - p.X) * 2 / 3, p.Y + (bend.Y - p.Y) * 2 / 3,
                    v[2] + (bend.X - v[2]) * 2 / 3, v[3] + (bend.Y - v[3]) * 2 / 3, v[2], v[3]);
        p := Pt(v[2], v[3]);
      end;
      'A':
      begin
        if not Numbers(3) or not Flag(v[3]) or not Flag(v[4]) then Exit;
        if not NextNumber(S, at, v[5]) or not NextNumber(S, at, v[6]) then Exit;
        Relative(5, 6);
        Ready();
        APath.Arc(v[0], v[1], v[2], v[3] <> 0, v[4] <> 0, v[5], v[6]);
        p := Pt(v[5], v[6]);
      end;
    else
      Exit;
    end;
    last := command;
  end;
end;

// --- the file --------------------------------------------------------------------

destructor TNode.Destroy;
var
  i: Integer;
begin
  for i := 0 to KidCount - 1 do Kids[i].Free;
  inherited Destroy;
end;

function TNode.Has(const AName: String): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Attrs) do if Attrs[i].Name = AName then Exit(True);
  Result := False;
end;

function TNode.Get(const AName: String; const ADefault: String): String;
var
  i: Integer;
begin
  for i := 0 to High(Attrs) do if Attrs[i].Name = AName then Exit(Attrs[i].Value);
  Result := ADefault;
end;

procedure TNode.Put(const AName, AValue: String);
var
  i: Integer;
begin
  for i := 0 to High(Attrs) do
    if Attrs[i].Name = AName then begin Attrs[i].Value := AValue; Exit; end;
  SetLength(Attrs, Length(Attrs) + 1);
  Attrs[High(Attrs)].Name := AName;
  Attrs[High(Attrs)].Value := AValue;
end;

constructor TSvg.Create(const ABytes: RawByteString; AMay: TSvgMay);
begin
  inherited Create;
  FText := ABytes;
  FMay := AMay;
  Spend(Length(ABytes) div 4);
  FIds := TStringList.Create;
  FIds.CaseSensitive := True;
  FIds.Duplicates := dupIgnore;
  FIds.Sorted := True;
  FEntities := TStringList.Create;
  FEntities.CaseSensitive := True;
  FAt := 1;
  if (Length(FText) > 3) and (Ord(FText[1]) = $EF) and (Ord(FText[2]) = $BB) and
     (Ord(FText[3]) = $BF) then FAt := 4;                     // a UTF-8 mark
  Blank();
  while True do
  begin
    if Peek('<?') then SkipPast('?>')
    else if Peek('<!--') then SkipPast('-->')
    else if Peek('<!') then DocumentType()
    else Break;
    Blank();
  end;
  if (FAt > Length(FText)) or (FText[FAt] <> '<') then Damaged();
  FRoot := Element(1);
  if FRoot.Name <> 'svg' then Damaged();
  ReadSheet();
  Dress(FRoot, nil);
end;

destructor TSvg.Destroy;
begin
  FRoot.Free;
  FIds.Free;
  FEntities.Free;
  inherited Destroy;
end;

procedure TSvg.Spend(AWork: Int64);
begin
  FWork := FWork + AWork;
  if FWork < 10000 then Exit;
  FDone := FDone + FWork;
  if FDone > SvgMostWork then TooMuch();
  FMay(FWork);
  FWork := 0;
end;

procedure TSvg.Hold(ABytes: Int64);
begin
  FHeld := FHeld + ABytes;
  if FHeld > MOST_BYTES then
    raise EPictureRefused.Create('the drawing asks for too much memory');
end;

function TSvg.Peek(const AText: String): Boolean;
begin
  Result := (FAt + Length(AText) - 1 <= Length(FText)) and
            CompareMem(@FText[FAt], @AText[1], Length(AText));
end;

procedure TSvg.SkipPast(const AText: String);
begin
  while FAt <= Length(FText) do
  begin
    if (FText[FAt] = AText[1]) and Peek(AText) then begin Inc(FAt, Length(AText)); Exit; end;
    Inc(FAt);
  end;
  Damaged();
end;

procedure TSvg.Blank;
begin
  while (FAt <= Length(FText)) and (FText[FAt] in [' ', #9, #10, #13]) do Inc(FAt);
end;

function TSvg.NameHere: String;
var
  from: Integer;
begin
  from := FAt;
  while (FAt <= Length(FText)) and
        not (FText[FAt] in [' ', #9, #10, #13, '=', '>', '/', '<', '"', '''']) do Inc(FAt);
  Result := Copy(FText, from, FAt - from);
  if Result = '' then Damaged();
end;

{ A document type, up to its end. Between its brackets a file may give names to pieces of
  text, as Illustrator did with its styles. One that is another file is not read. }
procedure TSvg.DocumentType;
var
  name_: String;
  from: Integer;
  q: Char;
begin
  while (FAt <= Length(FText)) and not (FText[FAt] in ['[', '>']) do Inc(FAt);
  if (FAt <= Length(FText)) and (FText[FAt] = '[') then
  begin
    Inc(FAt);
    while True do
    begin
      Blank();
      if FAt > Length(FText) then Damaged();
      if FText[FAt] = ']' then Break;
      if Peek('<!--') then begin SkipPast('-->'); Continue; end;
      name_ := '';
      if Peek('<!ENTITY') then
      begin
        Inc(FAt, 8);
        Blank();
        name_ := NameHere();
        Blank();
      end;
      { The rest of it, whatever it is: text between quotes may hold a '>'. }
      while (FAt <= Length(FText)) and (FText[FAt] <> '>') do
      begin
        q := FText[FAt];
        Inc(FAt);
        if not (q in ['"', '''']) then
        begin
          if q > ' ' then name_ := '';                      // SYSTEM, PUBLIC or %
          Continue;
        end;
        from := FAt;
        while (FAt <= Length(FText)) and (FText[FAt] <> q) do Inc(FAt);
        if name_ <> '' then Spend(100 + FEntities.Count * 20);
        if (name_ <> '') and (FEntities.IndexOfName(name_) < 0) then
        begin
          if FEntities.Count >= 1000 then TooMuch();
          FEntities.Values[name_] := Copy(FText, from, FAt - from);
        end;
        name_ := '';
        Inc(FAt);
      end;
      if FAt > Length(FText) then Damaged();
      Inc(FAt);
    end;
    Inc(FAt);
  end;
  SkipPast('>');
end;

{ The five names XML has of its own, a character by its number, and the names the file
  gives. Any other stays as it is written. One may be made of others, and what they come to
  is counted: ten lines can say a billion. }
function TSvg.Decoded(const AText: String; ADepth: Integer): String;
var
  i, j, n: Integer;
  w: String;
begin
  Result := AText;
  if Pos('&', AText) = 0 then Exit;
  Result := '';
  i := 1;
  while i <= Length(AText) do
  begin
    j := i + 1;
    if AText[i] = '&' then
    begin
      while (j <= Length(AText)) and (j < i + 64) and (AText[j] <> ';') do Inc(j);
      if (j <= Length(AText)) and (AText[j] = ';') then
      begin
        w := Copy(AText, i + 1, j - i - 1);
        n := -1;
        if w = 'amp' then n := Ord('&')
        else if w = 'lt' then n := Ord('<')
        else if w = 'gt' then n := Ord('>')
        else if w = 'quot' then n := Ord('"')
        else if w = 'apos' then n := Ord('''')
        else if (Copy(w, 1, 2) = '#x') and TryStrToInt('$' + Copy(w, 3, 8), n) then
        else if (Copy(w, 1, 1) = '#') and TryStrToInt(Copy(w, 2, 8), n) then
        else n := -1;
        if (n >= 1) and (n < 128) then
        begin
          Result := Result + AnsiString(Chr(n));
          i := j + 1;
          Continue;
        end;
        if (n < 0) and (FEntities.Count > 0) then
        begin
          Spend(FEntities.Count * 20);
          n := FEntities.IndexOfName(w);
          if n >= 0 then
          begin
            if ADepth > 8 then TooMuch();
            w := Decoded(FEntities.ValueFromIndex[n], ADepth + 1);
            Spend(Length(w) div 4);
            Hold(Length(w));
            Result := Result + w;
            i := j + 1;
            Continue;
          end;
        end;
      end;
    end;
    Result := Result + Copy(AText, i, 1);
    Inc(i);
  end;
end;

function TSvg.Element(ADepth: Integer): TNode;
var
  n, close_: String;
  q: Char;
  from, used, link: Integer;
  attrs: array of TAttr;
  kid: TNode;
  media: String;

  procedure Put(const AName, AValue: String);
  begin
    if used >= MOST_ATTRS then TooMuch();
    if used > High(attrs) then SetLength(attrs, used * 2 + 8);
    attrs[used].Name := AName;
    attrs[used].Value := AValue;
    Inc(used);
  end;

  function Bare(const AName: String): String;
  begin
    Result := Copy(AName, Pos(':', AName) + 1, MaxInt);
  end;

begin
  if ADepth > DEEPEST then Damaged();
  Result := TNode.Create;
  try
    Spend(150);
    Inc(FAt);
    close_ := NameHere();
    Result.Name := Bare(close_);
    attrs := nil;
    used := 0;
    link := -1;
    while True do
    begin
      Blank();
      if FAt > Length(FText) then Damaged();
      if FText[FAt] in ['>', '/'] then Break;
      n := NameHere();
      Blank();
      if not Peek('=') then Damaged();
      Inc(FAt);
      Blank();
      if (FAt > Length(FText)) or not (FText[FAt] in ['"', '''']) then Damaged();
      q := FText[FAt];
      Inc(FAt);
      from := FAt;
      while (FAt <= Length(FText)) and (FText[FAt] <> q) do Inc(FAt);
      if FAt > Length(FText) then Damaged();
      if Pos(':', n) = 0 then
      begin
        { It wins over the older xlink:href, wherever each is written. }
        if (n = 'href') and (link >= 0) then attrs[link].Name := '';
        Put(n, Decoded(Copy(FText, from, FAt - from)));
      end
      else if (Bare(n) = 'href') and (Copy(n, 1, 6) <> 'xmlns:') then
      begin
        link := used;
        Put('href', Decoded(Copy(FText, from, FAt - from)));
      end;
      Inc(FAt);
    end;
    SetLength(attrs, used);
    Result.Attrs := attrs;
    Hold(200);
    for used := 0 to used - 1 do
      Hold(80 + Length(attrs[used].Name) + Length(attrs[used].Value));
    { Of two with one name, the first. }
    if Result.Has('id') and not FIds.Find(Result.Get('id'), from) then
    begin
      Spend(FIds.Count div 12);
      FIds.AddObject(Result.Get('id'), Result);
    end;
    if Peek('/>') then begin Inc(FAt, 2); Exit; end;
    if not Peek('>') then Damaged();
    Inc(FAt);
    while True do
    begin
      from := FAt;
      while (FAt <= Length(FText)) and (FText[FAt] <> '<') do Inc(FAt);
      if FAt > Length(FText) then Damaged();
      if Result.Name = 'style' then Result.Text := Result.Text + Decoded(Copy(FText, from, FAt - from));
      if Peek('</') then
      begin
        Inc(FAt, 2);
        if NameHere() <> close_ then Damaged();
        Blank();
        if not Peek('>') then Damaged();
        Inc(FAt);
        Break;
      end;
      if Peek('<!--') then SkipPast('-->')
      else if Peek('<![CDATA[') then
      begin
        from := FAt + 9;
        SkipPast(']]>');
        if Result.Name = 'style' then
          Result.Text := Result.Text + Copy(FText, from, FAt - 3 - from);
      end
      else if Peek('<?') then SkipPast('?>')
      else if Peek('<!') then Damaged()
      else
      begin
        kid := Element(ADepth + 1);
        kid.Above := Result;
        if Result.KidCount > High(Result.Kids) then
          SetLength(Result.Kids, Result.KidCount * 2 + 4);
        Result.Kids[Result.KidCount] := kid;
        Inc(Result.KidCount);
      end;
    end;
    media := Trim(LowerCase(Result.Get('type')));
    if (Result.Name = 'style') and ((media = '') or (media = 'text/css')) then
    begin
      SetLength(FSheets, Length(FSheets) + 1);
      Spend(Length(FSheets) * 2);
      FSheets[High(FSheets)].Media := Result.Get('media');
      FSheets[High(FSheets)].Text := Result.Text;
    end;
  except
    Result.Free;
    raise;
  end;
end;

// --- the style sheet --------------------------------------------------------------

{ Past what begins at AAt: a text between quotes, what stands between brackets, or one
  character. In them a semicolon or a brace ends nothing: url(https://x?a;b). }
procedure Past(const S: String; var AAt: Integer);
var
  q: Char;
  open_: Integer;
begin
  open_ := 0;
  repeat
    q := S[AAt];
    Inc(AAt);
    case q of
      '\': Inc(AAt);
      '(': Inc(open_);
      ')': if open_ > 0 then Dec(open_);
      '"', '''':
      begin
        { One that is left open ends with its line. }
        while (AAt <= Length(S)) and (S[AAt] <> q) and (S[AAt] <> #10) do
        begin
          if S[AAt] = '\' then Inc(AAt);
          Inc(AAt);
        end;
        if (AAt <= Length(S)) and (S[AAt] = q) then Inc(AAt);
      end;
    end;
  until (open_ = 0) or (AAt > Length(S));
end;

{ And past a block, AAt at what follows the brace that opens it. }
procedure PastBlock(const S: String; var AAt: Integer);
var
  open_: Integer;
begin
  open_ := 1;
  while (AAt <= Length(S)) and (open_ > 0) do
  begin
    if S[AAt] = '{' then Inc(open_) else if S[AAt] = '}' then Dec(open_);
    Past(S, AAt);
  end;
end;

{ Without its comments. What looks like one between quotes is text. }
function Uncommented(const S: String): String;
var
  i, from, n: Integer;
  q: Char;
begin
  if Pos('/*', S) = 0 then Exit(S);
  Result := '';
  SetLength(Result, Length(S));
  n := 0;
  i := 1;
  while i <= Length(S) do
  begin
    if (S[i] = '/') and (i < Length(S)) and (S[i + 1] = '*') then
    begin
      i := Pos('*/', S, i + 2);
      if i = 0 then Break;
      i := i + 2;
      Inc(n);
      Result[n] := ' ';
      Continue;
    end;
    from := i;
    q := S[i];
    Inc(i);
    { In an address without quotes it is no comment either: url(https://x/*.css). }
    if (q = '(') and (LowerCase(Copy(S, i - 4, 3)) = 'url') then q := ')';
    if q in ['"', '''', ')'] then
    begin
      if (q <> ')') or (S[i - 1] = '(') then
      begin
        while (i <= Length(S)) and (S[i] <> q) and (S[i] <> #10) do Inc(i);
        if i <= Length(S) then Inc(i);
      end;
    end;
    Move(S[from], Result[n + 1], i - from);
    n := n + i - from;
  end;
  SetLength(Result, n);
end;

{ The commas that stand outside brackets and quotes part it. }
procedure Parted(const S: String; AList: TStringList);
var
  i, from: Integer;
begin
  AList.Clear;
  from := 1;
  i := 1;
  while i <= Length(S) do
    if S[i] = ',' then
    begin
      AList.Add(Trim(Copy(S, from, i - from)));
      Inc(i);
      from := i;
    end
    else Past(S, i);
  AList.Add(Trim(Copy(S, from, MaxInt)));
end;

{ Across and down, or down and across if both are words; and a depth behind them. }
function IsOrigin(const S: String): Boolean;
var
  i, n: Integer;
  one: array[1..3] of String;
begin
  n := WordCount(S, [' ', #9, #10, #13]);
  if (n < 1) or (n > 3) then Exit(False);
  for i := 1 to 3 do
  begin
    one[i] := ExtractWord(i, S, [' ', #9, #10, #13]);
    if (one[i] <> '') and IsNan(LengthOf(one[i], 1, 1, NaN)) and (one[i] <> 'left') and
       (one[i] <> 'right') and (one[i] <> 'top') and (one[i] <> 'bottom') and
       (one[i] <> 'center') then Exit(False);
  end;
  if n = 1 then Exit(True);
  if (one[1] = 'top') or (one[1] = 'bottom') then
    Result := (one[2] = 'left') or (one[2] = 'right') or (one[2] = 'center')
  else if (one[2] = 'left') or (one[2] = 'right') then Result := one[1] = 'center'
  else Result := True;
end;

{ A size of text that has a name. 0: it is none. }
function SizeNamed(const S: String; ANow: Double): Double;
begin
  case S of
    'xx-small': Result := 9;
    'x-small': Result := 10;
    'small': Result := 13;
    'medium': Result := 16;
    'large': Result := 18;
    'x-large': Result := 24;
    'xx-large': Result := 32;
    'smaller': Result := ANow / 1.2;
    'larger': Result := ANow * 1.2;
  else
    Result := 0;
  end;
end;

{ One of a few words, which may be written in capitals. }
function IsWord(const AName: String): Boolean;
begin
  case AName of
    'display', 'visibility', 'overflow', 'fill-rule', 'clip-rule', 'stroke-linecap',
    'stroke-linejoin', 'paint-order', 'vector-effect', 'mask-type': Result := True;
  else
    Result := False;
  end;
end;

{ Is the value one that ANamed can have, and one that is known here? One that is not leaves
  what was said before: that is why a program writes a plain colour, and then a rare one. }
function Meant(const AName, AValue: String): Boolean;
var
  v: String;
  c: TColor4;
  x: Double;
  at: Integer;
begin
  if Copy(AName, 1, 2) = '--' then Exit(True);
  v := LowerCase(AValue);
  if v = '' then Exit(False);
  if (v = 'inherit') or (Pos('var(', v) > 0) then Exit(True);
  case AName of
    'fill', 'stroke':
      Result := (v = 'none') or (Copy(v, 1, 4) = 'url(') or ColorOf(v, Black, c);
    'color', 'stop-color': Result := ColorOf(v, Black, c);
    'fill-rule', 'clip-rule': Result := (v = 'nonzero') or (v = 'evenodd');
    'stroke-linecap': Result := (v = 'butt') or (v = 'round') or (v = 'square');
    'stroke-linejoin': Result := (v = 'miter') or (v = 'round') or (v = 'bevel');
    'visibility': Result := (v = 'visible') or (v = 'hidden') or (v = 'collapse');
    'clip-path', 'mask': Result := (v = 'none') or (Copy(v, 1, 4) = 'url(');
    'transform': TransformOf(v, 1, 1, 16, Result);
    'transform-origin': Result := IsOrigin(v);
    'display', 'overflow', 'paint-order', 'vector-effect', 'mask-type':
      Result := True;
    'opacity', 'fill-opacity', 'stroke-opacity', 'stop-opacity', 'stroke-miterlimit',
    'stroke-dashoffset', 'stroke-width', 'stroke-dasharray', 'font-size',
    'x', 'y', 'width', 'height', 'cx', 'cy', 'r', 'rx', 'ry':
    begin
      if (v = 'none') and (AName = 'stroke-dasharray') then Exit(True);
      if (AName = 'font-size') and (SizeNamed(v, 1) > 0) then Exit(True);
      if (v = 'auto') and ((AName = 'rx') or (AName = 'ry') or (AName = 'width') or
         (AName = 'height')) then Exit(True);
      at := 1;
      Result := NextNumber(v, at, x);
      if not Result or (AName = 'stroke-dasharray') then Exit;
      v := Trim(Copy(v, at, 8));
      Result := (v = '') or (v = 'px') or (UnitOf(v, 50, 10) <> 1) and (v <> 'rad') and
                (v <> 'grad') and (v <> 'turn');
      if (x < 0) and (AName <> 'stroke-dashoffset') and (AName <> 'x') and (AName <> 'y') and
         (AName <> 'cx') and (AName <> 'cy') and (Pos('opacity', AName) = 0) then Result := False;
    end;
  else
    Result := False;
  end;
end;

{ What a property is when nothing was said of it. }
function Initially(const AName: String): String;
begin
  case AName of
    'fill', 'color', 'stop-color': Result := 'black';
    'stroke', 'clip-path', 'mask', 'transform', 'stroke-dasharray': Result := 'none';
    'fill-rule', 'clip-rule': Result := 'nonzero';
    'stroke-linecap': Result := 'butt';
    'stroke-linejoin': Result := 'miter';
    'visibility', 'overflow': Result := 'visible';
    'display': Result := 'inline';
    'stroke-dashoffset': Result := '0';
    'stroke-miterlimit': Result := '4';
    'font-size': Result := '16px';
    'opacity', 'fill-opacity', 'stroke-opacity', 'stop-opacity', 'stroke-width': Result := '1';
  else
    Result := '';
  end;
end;

{ name: value; name: value !important; ... }
function TSvg.Declarations(const S: String; ADepth: Integer): TDeclarations;
var
  i, from, colon, n, mark, k: Integer;
  one: TDeclaration;
  more: TDeclarations;
begin
  Result := nil;
  Spend(Length(S));
  n := 0;
  i := 1;
  while i <= Length(S) do
  begin
    from := i;
    colon := 0;
    while (i <= Length(S)) and (S[i] <> ';') and (S[i] <> '{') do
    begin
      if (S[i] = ':') and (colon = 0) then colon := i;
      Past(S, i);
    end;
    if (i <= Length(S)) and (S[i] = '{') then                // a rule within a rule
    begin
      mark := i;
      Inc(i);
      PastBlock(S, i);
      while (from < mark) and (S[from] <= ' ') do Inc(from);
      if (ADepth < 8) and (LowerCase(Copy(S, from, 6)) = '@media') and
         OnScreen(Copy(S, from + 6, mark - from - 6)) then
      begin
        more := Declarations(Copy(S, mark + 1, i - mark - 1 - Ord(S[Min(i - 1, Length(S))] = '}')),
                             ADepth + 1);
        SetLength(Result, n + Length(more));
        for k := 0 to High(more) do Result[n + k] := more[k];
        n := Length(Result);
      end;
      Continue;
    end;
    Inc(i);
    if colon = 0 then Continue;
    one.Name := Trim(Copy(S, from, colon - from));
    if Copy(one.Name, 1, 2) <> '--' then one.Name := LowerCase(one.Name);
    one.Value := Trim(Copy(S, colon + 1, i - colon - 2));
    one.Important := False;
    mark := RPos('!', one.Value);
    if (mark > 0) and (LowerCase(Trim(Copy(one.Value, mark + 1, 12))) = 'important') then
    begin
      one.Important := True;
      one.Value := TrimRight(Copy(one.Value, 1, mark - 1));
    end;
    case LowerCase(one.Value) of
      'initial': one.Value := Initially(one.Name);
      'inherit', 'unset', 'revert', 'revert-layer': one.Value := 'inherit';
    end;
    if IsWord(one.Name) then one.Value := LowerCase(one.Value);
    Spend(40);
    if (one.Name = 'd') and (LowerCase(Copy(one.Value, 1, 5)) = 'path(') then
      one.Value := ExtractWord(2, one.Value, ['"', ''''])
    else if not Meant(one.Name, one.Value) then Continue;
    if n > High(Result) then SetLength(Result, n * 2 + 4);
    Result[n] := one;
    Inc(n);
  end;
  SetLength(Result, n);
end;

{ Is it for a screen, a light one, as large as the drawing? What is not known here is
  neither so nor not so, and "not" of it is no more so. }
function TSvg.OnScreen(const AMedia: String): Boolean;
type
  TSay = (syNo, syMaybe, syYes);
var
  one: String;
  list: TStringList;
  i: Integer;
  w, h: Double;

  function Told(AYes: Boolean): TSay;
  begin
    if AYes then Result := syYes else Result := syNo;
  end;

  { A width, a height, their ratio, or a length. NaN: none of these. }
  function Worth(const S: String): Double;
  var
    k: Integer;
  begin
    case S of
      'width': Exit(w);
      'height': Exit(h);
      'aspect-ratio': Exit(w / h);
    end;
    k := Pos('/', S);
    Result := LengthOf(S, 1, 16, NaN);
    if k > 0 then Result := Result / LengthOf(Copy(S, k + 1, MaxInt), 1, 16, NaN);
  end;

  function Held(const A, AHow, B: String): TSay;
  var
    x, y: Double;
  begin
    x := Worth(Trim(A));
    y := Worth(Trim(B));
    if IsNan(x) or IsNan(y) then Exit(syMaybe);
    case AHow of
      '<': Result := Told(x < y);
      '<=': Result := Told(x <= y);
      '>': Result := Told(x > y);
      '>=': Result := Told(x >= y);
    else
      Result := Told(Abs(x - y) < 1e-6);
    end;
  end;

  function Feature(const S: String): TSay;
  var
    part, how: array[0..2] of String;
    k, n: Integer;
    name_, value: String;
  begin
    if LastDelimiter('<>=', S) > 0 then
    begin
      n := 0;
      for k := 0 to 2 do begin part[k] := ''; how[k] := ''; end;
      for k := 1 to Length(S) do
        if S[k] in ['<', '>', '='] then
        begin
          if (how[n] = '') and (n = 2) then Exit(syMaybe);
          how[n] := how[n] + Copy(S, k, 1);
          if (k = Length(S)) or not (S[k + 1] in ['<', '>', '=']) then Inc(n);
          if n > 2 then Exit(syMaybe);
        end
        else part[n] := part[n] + Copy(S, k, 1);
      Result := Held(part[0], how[0], part[1]);
      if n = 2 then Result := TSay(Min(Ord(Result), Ord(Held(part[1], how[1], part[2]))));
      Exit;
    end;
    k := Pos(':', S);
    if k = 0 then
      case Trim(S) of
        'width', 'height', 'aspect-ratio', 'orientation', 'hover', 'any-hover',
        'pointer', 'any-pointer', 'prefers-color-scheme': Exit(syYes);
        'grid', 'monochrome', 'prefers-reduced-motion', 'prefers-contrast', 'forced-colors',
        'prefers-reduced-transparency', 'prefers-reduced-data': Exit(syNo);
      else
        Exit(syMaybe);
      end;
    name_ := Trim(Copy(S, 1, k - 1));
    value := Trim(Copy(S, k + 1, MaxInt));
    case name_ of
      'width', 'height', 'aspect-ratio': Result := Held(name_, '=', value);
      'min-width', 'min-height', 'min-aspect-ratio': Result := Held(Copy(name_, 5, 20), '>=', value);
      'max-width', 'max-height', 'max-aspect-ratio': Result := Held(Copy(name_, 5, 20), '<=', value);
      'orientation': Result := Told(value = BoolToStr(h >= w, 'portrait', 'landscape'));
      'prefers-color-scheme': Result := Told(value = 'light');
      'prefers-reduced-motion', 'prefers-contrast', 'prefers-reduced-transparency',
      'prefers-reduced-data': Result := Told(value = 'no-preference');
      'hover', 'any-hover': Result := Told(value = 'hover');
      'pointer', 'any-pointer': Result := Told(value = 'fine');
      'forced-colors': Result := Told(value = 'none');
    else
      Result := syMaybe;
    end;
  end;

  { (this) and (that), (this) or (that), not (this). }
  function Holds(const S: String): TSay;
  var
    at, from: Integer;
    not_: Boolean;
    word_, inner: String;
    now_: TSay;
  begin
    Result := syYes;
    word_ := 'and';
    at := 1;
    repeat
      while (at <= Length(S)) and (S[at] = ' ') do Inc(at);
      not_ := Copy(S, at, 3) = 'not';
      if not_ then at := at + 3;
      while (at <= Length(S)) and (S[at] = ' ') do Inc(at);
      if (at > Length(S)) or (S[at] <> '(') then Exit(syMaybe);
      from := at;
      Past(S, at);
      inner := Trim(Copy(S, from + 1, at - from - 2));
      if (Copy(inner, 1, 1) = '(') or (Copy(inner, 1, 4) = 'not ') then now_ := Holds(inner)
      else now_ := Feature(inner);
      if not_ then now_ := TSay(2 - Ord(now_));
      if word_ = 'and' then Result := TSay(Min(Ord(Result), Ord(now_)))
      else Result := TSay(Max(Ord(Result), Ord(now_)));
      while (at <= Length(S)) and (S[at] = ' ') do Inc(at);
      if at > Length(S) then Exit;
      from := at;
      while (at <= Length(S)) and (S[at] in ['a'..'z']) do Inc(at);
      word_ := Copy(S, from, at - from);
      if (word_ <> 'and') and (word_ <> 'or') then Exit(syMaybe);
    until False;
  end;

  function Asked(S: String): TSay;
  var
    not_: Boolean;
    k: Integer;
  begin
    k := 1;
    if Copy(S, 1, 4) = 'not ' then k := 4;
    if Copy(TrimLeft(Copy(S, k, MaxInt)), 1, 1) = '(' then Exit(Holds(S));
    not_ := k = 4;
    S := TrimLeft(Copy(S, k, MaxInt));
    if Copy(S, 1, 5) = 'only ' then S := TrimLeft(Copy(S, 6, MaxInt));
    k := Pos(' ', S + ' ');
    Result := Told((Copy(S, 1, k - 1) = 'screen') or (Copy(S, 1, k - 1) = 'all'));
    S := TrimLeft(Copy(S, k, MaxInt));
    if S <> '' then
    begin
      if Copy(S, 1, 3) <> 'and' then Exit(syNo);
      Result := TSay(Min(Ord(Result), Ord(Holds(Copy(S, 4, MaxInt)))));
    end;
    if not_ then Result := TSay(2 - Ord(Result));
  end;

begin
  Size(w, h);
  one := LowerCase(AMedia);
  for i := 1 to Length(one) do if one[i] < ' ' then one[i] := ' ';
  if Trim(one) = '' then Exit(True);
  Result := False;
  if Length(one) > 1000 then Exit;
  list := TStringList.Create;
  try
    Parted(one, list);
    for i := 0 to list.Count - 1 do
      if Asked(list[i]) = syYes then Exit(True);
  finally
    list.Free;
  end;
end;

{ The sheet without its comments, and then its rules. }
procedure TSvg.ReadSheet;
var
  i: Integer;
begin
  for i := 0 to High(FSheets) do
    if OnScreen(FSheets[i].Media) then ReadRules(Uncommented(FSheets[i].Text), 0);
end;

const
  { The 9th, 10th and 13th are letters nobody escapes: those three codes are blanks. }
  MARKS = '.#:/[]()zz%&z,>+~{}!@$*=;"|?<' + #92;

{ A name with escapes: a sign that was escaped stands as a letter no file has, so that
  nothing is parted there, and Bared gives it back. }
function Unescaped(const S: String): String;
var
  i, k, code: Integer;
  one: String;
begin
  Result := '';
  i := 1;
  while i <= Length(S) do
  begin
    one := Copy(S, i, 1);
    if (S[i] = #92) and (i < Length(S)) then
    begin
      Inc(i);
      one := Copy(S, i, 1);
      code := 0;
      k := 0;
      while (k < 6) and (i <= Length(S)) and (S[i] in ['0'..'9', 'a'..'f', 'A'..'F']) do
      begin
        code := code * 16 + StrToInt('$' + Copy(S, i, 1));
        Inc(i);
        Inc(k);
      end;
      if k > 0 then
      begin
        if (code > 0) and (code < $D800) then one := UTF8Encode(UnicodeString(WideChar(code))) else one := '?';
        if (i > Length(S)) or (S[i] <> ' ') then Dec(i);
      end;
      k := Pos(one, MARKS);
      if (k > 0) and (one <> '') and (one <> 'z') then one := Chr(k);
    end;
    Result := Result + one;
    Inc(i);
  end;
end;

function Bared(const S: String): String;
var
  i: Integer;
begin
  Result := S;
  for i := 1 to Length(Result) do
    if (Result[i] < ' ') and (Ord(Result[i]) <= Length(MARKS)) then Result[i] := MARKS[Ord(Result[i])];
end;

{ A rule for each plain selector. One with a space, a '>' or a ':' asks for more than is
  looked at here, and is left out; so is what is behind an '@', but for the rules of the
  screen. }
procedure TSvg.ReadRules(const S: String; ADepth: Integer);
var
  one: String;
  says: TDeclarations;
  i, j, k: Integer;
  list: TStringList;
  r: TRule;
begin
  i := 1;
  list := TStringList.Create;
  try
    while i <= Length(S) do
    begin
      while (i <= Length(S)) and (S[i] <= ' ') do Inc(i);
      { What the oldest programs hid a sheet with. }
      if Copy(S, i, 4) = '<!--' then begin i := i + 4; Continue; end;
      if Copy(S, i, 3) = '-->' then begin i := i + 3; Continue; end;
      if i > Length(S) then Exit;
      j := i;
      while (j <= Length(S)) and (S[j] <> '{') and ((S[i] <> '@') or (S[j] <> ';')) do Past(S, j);
      if j > Length(S) then Exit;
      if S[j] = ';' then begin i := j + 1; Continue; end;
      k := j + 1;
      PastBlock(S, k);
      if S[i] = '@' then
      begin
        one := LowerCase(Copy(S, i, 6));
        if (one = '@media') and (ADepth < 8) and OnScreen(Copy(S, i + 6, j - i - 6)) then
        begin
          Spend(k - j);
          ReadRules(Copy(S, j + 1, k - j - 2), ADepth + 1);
        end;
        i := k;
        Continue;
      end;
      says := Declarations(Copy(S, j + 1, k - j - 1 - Ord(S[Min(k - 1, Length(S))] = '}')));
      Parted(Copy(S, i, j - i), list);
      i := k;
      if says = nil then Continue;
      for one in list do
      begin
        r := Default(TRule);
        r.Says := says;
        r.Tag := one;
        if Pos('\', one) > 0 then r.Tag := Unescaped(one);
        r.Root := RightStr(r.Tag, 5) = ':root';
        if r.Root then SetLength(r.Tag, Length(r.Tag) - 5);
        if (one = '') or (LastDelimiter(' >+~:[()&}' + #9#10#13, r.Tag) > 0) then Continue;
        { From its end: each '.' begins a class and the '#' the name. }
        k := LastDelimiter('.#', r.Tag);
        while k > 0 do
        begin
          if r.Tag[k] = '#' then r.Id := Bared(Copy(r.Tag, k + 1, MaxInt))
          else
          begin
            SetLength(r.Cls, Length(r.Cls) + 1);
            r.Cls[High(r.Cls)] := ' ' + Bared(Copy(r.Tag, k + 1, MaxInt)) + ' ';
          end;
          SetLength(r.Tag, k - 1);
          k := LastDelimiter('.#', r.Tag);
        end;
        if r.Tag = '*' then r.Tag := '';
        r.Weight := Ord(r.Tag <> '') + 100 * Min(99, Length(r.Cls) + Ord(r.Root)) +
                    10000 * Ord(r.Id <> '');
        for k := 0 to High(says) do FImportant := FImportant or says[k].Important;
        if FRuleCount > High(FRules) then SetLength(FRules, FRuleCount * 2 + 8);
        Hold(SizeOf(TRule));
        { Kept in the order they win in: the weightier, and of two the later, last. }
        k := FRuleCount;
        while (k > 0) and (FRules[k - 1].Weight > r.Weight) do
        begin
          Spend(8);
          FRules[k] := FRules[k - 1];
          Dec(k);
        end;
        FRules[k] := r;
        Inc(FRuleCount);
        Spend(100 + Length(says));
      end;
    end;
  finally
    list.Free;
  end;
end;

{ S with what its var(--name) stand for: what ANode says of the name, and else AVars, what
  is said round it. A name that comes to itself is nothing. }
function TSvg.Filled(const S: String; ANode: TNode; const AVars: TVars; ADepth: Integer;
                     out AGood: Boolean): String;
var
  at, till, comma, k: Integer;
  name_, value, behind: String;
  good: Boolean;
begin
  Result := S;
  AGood := False;
  repeat
    at := Pos('var(', LowerCase(Result));
    if at = 0 then begin AGood := True; Exit; end;
    if (ADepth > 8) or (Length(Result) > 100000) then Exit;
    Spend(20 + Length(Result));
    till := at + 3;
    Past(Result, till);
    name_ := Copy(Result, at + 4, till - at - 5);
    comma := Pos(',', name_);
    behind := '';
    if comma > 0 then
    begin
      behind := Trim(Copy(name_, comma + 1, MaxInt));
      name_ := Copy(name_, 1, comma - 1);
    end;
    name_ := Trim(name_);
    value := '';
    if ANode.Names and ANode.Has(name_) and (ANode.Get(name_) <> 'inherit') then
    begin
      value := Filled(ANode.Get(name_), ANode, AVars, ADepth + 1, good);
      if not good then value := '';
    end
    else
      for k := High(AVars) downto 0 do
        if AVars[k].Name = name_ then begin value := AVars[k].Value; Break; end;
    Spend(Length(ANode.Attrs) + Length(AVars));
    if value = '' then
    begin
      if behind = '' then Exit;
      value := Filled(behind, ANode, AVars, ADepth + 1, good);
      if not good then Exit;
    end;
    Spend(Length(value) * 6);
    Result := Copy(Result, 1, at - 1) + value + Copy(Result, till, MaxInt);
  until False;
end;

{ The attributes of ANode that ask for a name, with what the names are where it is drawn. }
procedure TSvg.Answer(ANode: TNode; const AVars: TVars);
var
  i: Integer;
  said: String;
  good: Boolean;
begin
  for i := 0 to High(ANode.Asked) do
  begin
    said := Trim(Filled(ANode.Asked[i].Value, ANode, AVars, 0, good));
    Spend(1000 + Length(said) * 6);
    with ANode.Attrs[ANode.Asked[i].At] do
    begin
      if IsWord(Name) then said := LowerCase(said);
      if not good or not Meant(Name, said) then said := 'inherit';
      Value := said;
    end;
  end;
end;

{ The names as they are for what ANode holds. }
function TSvg.Known(ANode: TNode; const AVars: TVars): TVars;
var
  i, k: Integer;
  one: TAttr;
  good: Boolean;
begin
  Result := AVars;
  if not ANode.Names then Exit;
  Result := Copy(AVars);
  Spend(400 + Length(Result) * 4);
  for i := 0 to High(ANode.Attrs) do
  begin
    one := ANode.Attrs[i];
    if (Copy(one.Name, 1, 2) <> '--') or (one.Value = 'inherit') then Continue;
    Spend(100 + Length(one.Value) * 4);
    one.Value := Filled(one.Value, ANode, AVars, 0, good);
    if not good then one.Value := '';
    k := High(Result);
    while (k >= 0) and (Result[k].Name <> one.Name) do Dec(k);
    Spend(20 + Length(Result));
    if k < 0 then
    begin
      SetLength(Result, Length(Result) + 1);
      k := High(Result);
    end;
    Result[k] := one;
  end;
end;

{ What the sheet and the style attribute say, written over the attributes. }
procedure TSvg.Dress(ANode: TNode; const AVars: TVars);
var
  classes: String;
  mine: TDeclarations;
  rules: array of Integer;
  i, count: Integer;
  inner: TVars;

  function InAll(const AList: array of String): Boolean;
  var
    one: String;
  begin
    for one in AList do
    begin
      Spend(3 + Length(classes) div 8);
      if Pos(one, classes) = 0 then Exit(False);
    end;
    Result := True;
  end;

  procedure Say(const ASaid: TDeclarations; AImportant: Boolean);
  var
    k: Integer;
  begin
    for k := 0 to High(ASaid) do
      if ASaid[k].Important = AImportant then
      begin
        Spend(30 + Length(ANode.Attrs));
        if (ASaid[k].Name = 'transform') and (RightStr(ANode.Name, 8) = 'Gradient') then
          ANode.Put('gradientTransform', ASaid[k].Value)
        else ANode.Put(ASaid[k].Name, ASaid[k].Value);
      end;
  end;

begin
  for i := 0 to High(ANode.Attrs) do
    with ANode.Attrs[i] do
      if IsWord(Name) then
      begin
        Value := LowerCase(Trim(Value));
        if not Meant(Name, Value) then Name := '';
      end;
  mine := nil;
  if ANode.Has('style') then mine := Declarations(Uncommented(ANode.Get('style')));
  rules := nil;
  count := 0;
  if FRuleCount > 0 then
  begin
    classes := ' ' + ANode.Get('class') + ' ';
    for i := 1 to Length(classes) do if classes[i] < ' ' then classes[i] := ' ';
    Spend(FRuleCount * 3);
    for i := 0 to FRuleCount - 1 do
      with FRules[i] do
        if ((Tag = '') or (Tag = ANode.Name)) and
           ((Id = '') or (Id = ANode.Get('id'))) and
           (not Root or (ANode = FRoot)) and InAll(Cls) then
        begin
          if count > High(rules) then SetLength(rules, count * 2 + 4);
          rules[count] := i;
          Inc(count);
        end;
  end;
  for i := 0 to count - 1 do Say(FRules[rules[i]].Says, False);
  Say(mine, False);
  if FImportant then
    for i := 0 to count - 1 do Say(FRules[rules[i]].Says, True);
  Say(mine, True);
  for i := 0 to High(ANode.Attrs) do
    if Copy(ANode.Attrs[i].Name, 1, 2) = '--' then ANode.Names := True
    else if (ANode.Attrs[i].Name <> 'style') and (Pos('(', ANode.Attrs[i].Value) > 0) and
            (Pos('var(', LowerCase(ANode.Attrs[i].Value)) > 0) then
    begin
      count := Length(ANode.Asked);
      SetLength(ANode.Asked, count + 1);
      ANode.Asked[count].At := i;
      ANode.Asked[count].Value := ANode.Attrs[i].Value;
      Hold(24);
    end;
  Answer(ANode, AVars);
  inner := Known(ANode, AVars);
  for i := 0 to ANode.KidCount - 1 do Dress(ANode.Kids[i], inner);
end;

function TSvg.ById(const ARef: String): TNode;
var
  i: Integer;
begin
  Result := nil;
  if (ARef <> '') and FIds.Find(ARef, i) then Result := TNode(FIds.Objects[i]);
end;

// --- from shapes to edges -----------------------------------------------------------

procedure TSvg.AddEdge(const AFrom, ATo: TPt);
begin
  if AFrom.Y = ATo.Y then Exit;
  if FEdgeCount >= MOST_POINTS then TooMuch();
  if FEdgeCount > High(FEdges) then SetLength(FEdges, FEdgeCount * 2 + 64);
  with FEdges[FEdgeCount] do
    if AFrom.Y < ATo.Y then
    begin
      X1 := AFrom.X;
      Y1 := AFrom.Y;
      X2 := ATo.X;
      Y2 := ATo.Y;
      Way := 1;
    end
    else
    begin
      X1 := ATo.X;
      Y1 := ATo.Y;
      X2 := AFrom.X;
      Y2 := AFrom.Y;
      Way := -1;
    end;
  Inc(FEdgeCount);
end;

{ AOneWay turns it so that it goes round as all the others do: two that lie on each other
  are then their union, and not a hole. }
procedure TSvg.AddPolygon(const M: TMatrix; const APts: array of TPt; ACount: Integer;
                          AOneWay: Boolean);
var
  p: TPts;
  i, j: Integer;
  area: Double;
begin
  if ACount < 2 then Exit;
  Spend(10 + ACount * 2);
  p := nil;
  SetLength(p, ACount);
  area := 0;
  for i := 0 to ACount - 1 do
  begin
    p[i] := Through(M, APts[i].X, APts[i].Y);
    p[i].X := Kept(p[i].X);
    p[i].Y := Kept(p[i].Y);
  end;
  if AOneWay then
    for i := 0 to ACount - 1 do
    begin
      j := (i + 1) mod ACount;
      area := area + (p[i].X - p[0].X) * (p[j].Y - p[0].Y) - (p[j].X - p[0].X) * (p[i].Y - p[0].Y);
    end;
  for i := 0 to ACount - 1 do
  begin
    j := (i + 1) mod ACount;
    if area < 0 then AddEdge(p[j], p[i]) else AddEdge(p[i], p[j]);
  end;
end;

procedure TSvg.FillEdges(APath: TPath; const M: TMatrix);
var
  i: Integer;
begin
  FEdgeCount := 0;
  for i := 0 to APath.Count - 1 do
    AddPolygon(M, APath.Subs[i].Pts, APath.Subs[i].Count, False);
end;

procedure TSvg.StrokeLine(const APts: TPts; const ASmooth: array of Boolean; ACount: Integer;
                          AClosed: Boolean; const S: TState; AScale: Double);
var
  p, way: TPts;
  smooth: array of Boolean;
  half, len: Double;
  n, i, last: Integer;

  procedure Dot(const AAt: TPt);
  var
    c: TPts;
    k, sides: Integer;
  begin
    sides := Ceil(Within(Pi / Sqrt(2 * TOLERANCE / Max(half * AScale, 0.05)), 8.0, 180.0));
    c := nil;
    SetLength(c, sides);
    for k := 0 to sides - 1 do
      c[k] := Pt(AAt.X + half * Cos(2 * Pi * k / sides), AAt.Y + half * Sin(2 * Pi * k / sides));
    AddPolygon(S.M, c, sides, True);
  end;

  { A slice of it, from A round AAt by ATurn, for where a curve is cut: a whole one would
    stand out beyond the flat end of a curve cut near its end. }
  procedure Slice(const AAt, A: TPt; ATurn: Double);
  var
    c: TPts;
    k, n: Integer;
    x, y: Double;
  begin
    n := Ceil(Within(Pi / Sqrt(2 * TOLERANCE / Max(half * AScale, 0.05)), 8.0, 180.0) *
              Within(Abs(ATurn) / (2 * Pi), 0.0, 1.0)) + 1;
    c := nil;
    SetLength(c, n + 2);
    c[0] := AAt;
    x := A.X - AAt.X;
    y := A.Y - AAt.Y;
    for k := 0 to n do
      c[k + 1] := Pt(AAt.X + x * Cos(ATurn * k / n) - y * Sin(ATurn * k / n),
                     AAt.Y + x * Sin(ATurn * k / n) + y * Cos(ATurn * k / n));
    AddPolygon(S.M, c, n + 2, True);
  end;

  procedure Corner(AIndex: Integer; const AIn, AOut: TPt; ASmoothOne: Boolean);
  var
    cross, dot_, side, k: Double;
    a, b, at: TPt;
  begin
    at := p[AIndex];
    cross := AIn.X * AOut.Y - AIn.Y * AOut.X;
    dot_ := AIn.X * AOut.X + AIn.Y * AOut.Y;
    if (Abs(cross) < 1e-9) and (dot_ > 0) then Exit;
    if (S.Join = jnRound) and not ASmoothOne or ASmoothOne and (dot_ < 0) then
    begin
      Dot(at);
      Exit;
    end;
    if cross > 0 then side := -half else side := half;           // the outer side
    a := Pt(at.X - AIn.Y * side, at.Y + AIn.X * side);
    if ASmoothOne and ((S.Join = jnRound) or (dot_ < 0.95)) then
    begin
      Slice(at, a, ArcTan2(cross, dot_));
      Exit;
    end;
    b := Pt(at.X - AOut.Y * side, at.Y + AOut.X * side);
    if not ASmoothOne and (S.Join = jnMiter) and (dot_ > -0.999999) and
       (Sqrt(2 / (1 + dot_)) <= S.Miter) then
    begin
      k := side / (1 + dot_);
      AddPolygon(S.M, [at, a, Pt(at.X - (AIn.Y + AOut.Y) * k, at.Y + (AIn.X + AOut.X) * k), b], 4, True);
    end
    else AddPolygon(S.M, [at, a, b], 3, True);
  end;

  procedure Finish(const AAt, AWay: TPt);                         // AWay points outwards
  begin
    if S.Cap = cpRound then Dot(AAt)
    else if S.Cap = cpSquare then
      AddPolygon(S.M, [Pt(AAt.X - AWay.Y * half, AAt.Y + AWay.X * half),
        Pt(AAt.X + (AWay.X - AWay.Y) * half, AAt.Y + (AWay.Y + AWay.X) * half),
        Pt(AAt.X + (AWay.X + AWay.Y) * half, AAt.Y + (AWay.Y - AWay.X) * half),
        Pt(AAt.X + AWay.Y * half, AAt.Y - AWay.X * half)], 4, True);
  end;

begin
  half := S.Width / 2;
  p := nil;
  way := nil;
  smooth := nil;
  SetLength(p, ACount + 1);
  SetLength(smooth, ACount + 1);
  n := 0;
  for i := 0 to ACount - 1 do
    if (n = 0) or (APts[i].X <> p[n - 1].X) or (APts[i].Y <> p[n - 1].Y) then
    begin
      p[n] := APts[i];
      smooth[n] := ASmooth[i];
      Inc(n);
    end;
  if AClosed and (n > 1) and (p[0].X = p[n - 1].X) and (p[0].Y = p[n - 1].Y) then Dec(n);
  Spend(n * 10);
  if n = 0 then Exit;
  if n = 1 then
  begin
    { A line of no length shows its ends. }
    if S.Cap = cpRound then Dot(p[0])
    else if S.Cap = cpSquare then begin Finish(p[0], Pt(1, 0)); Finish(p[0], Pt(-1, 0)); end;
    Exit;
  end;
  if AClosed then last := n - 1 else last := n - 2;
  SetLength(way, last + 1);
  for i := 0 to last do
  begin
    way[i] := Pt(p[(i + 1) mod n].X - p[i].X, p[(i + 1) mod n].Y - p[i].Y);
    len := Hypot(way[i].X, way[i].Y);
    if not (len > 0) then len := 1;
    way[i].X := way[i].X / len;
    way[i].Y := way[i].Y / len;
    AddPolygon(S.M, [Pt(p[i].X - way[i].Y * half, p[i].Y + way[i].X * half),
      Pt(p[(i + 1) mod n].X - way[i].Y * half, p[(i + 1) mod n].Y + way[i].X * half),
      Pt(p[(i + 1) mod n].X + way[i].Y * half, p[(i + 1) mod n].Y - way[i].X * half),
      Pt(p[i].X + way[i].Y * half, p[i].Y - way[i].X * half)], 4, True);
    if i > 0 then Corner(i, way[i - 1], way[i], smooth[i]);
  end;
  if AClosed then Corner(0, way[last], way[0], smooth[0])
  else
  begin
    Finish(p[0], Pt(-way[0].X, -way[0].Y));
    Finish(p[n - 1], way[last]);
  end;
end;

procedure TSvg.StrokeEdges(APath: TPath; const S: TState);
var
  i, j, k, n, kept_: Integer;
  whole, left, step, len, t, long: Double;
  scale: Double;
  on_: Boolean;
  piece, first: TPts;
  smooth, firstSmooth: array of Boolean;
  a, b: TPt;
  round_: Boolean;                    // it is closed, and a dash begins where it does

  procedure Take(const AAt: TPt; ASmooth: Boolean);
  begin
    if kept_ > High(piece) then
    begin
      SetLength(piece, kept_ * 2 + 8);
      SetLength(smooth, Length(piece));
    end;
    piece[kept_] := AAt;
    smooth[kept_] := ASmooth;
    Inc(kept_);
  end;

  procedure Send;
  begin
    if round_ and (first = nil) and (kept_ > 0) then
    begin
      { Kept: the last may end where it begins, and then they are one. }
      first := Copy(piece, 0, kept_);
      firstSmooth := Copy(smooth, 0, kept_);
    end
    else if kept_ > 0 then StrokeLine(piece, smooth, kept_, False, S, scale);
    kept_ := 0;
    Spend(20);
  end;

begin
  FEdgeCount := 0;
  scale := ScaleOf(S.M);
  whole := 0;
  for i := 0 to High(S.Dashes) do whole := whole + S.Dashes[i];
  piece := nil;
  smooth := nil;
  for i := 0 to APath.Count - 1 do
    if APath.Shown(i) then with APath.Subs[i] do
    begin
      { Dashes finer than the eye are a line, and so are more of them than any eye saw. }
      long := 0;
      if whole > 0 then
        for j := 1 to Count - 1 do long := long + Hypot(Pts[j].X - Pts[j - 1].X, Pts[j].Y - Pts[j - 1].Y);
      if (whole * scale < 0.1) or (long > whole * 50000) then
      begin
        StrokeLine(Pts, Smooth, Count, Closed, S, scale);
        Continue;
      end;
      k := 0;
      on_ := True;
      left := S.DashOffset - Floor64(S.DashOffset / (whole * 2)) * whole * 2;
      { A first dash of no length is a dot. }
      while (left >= S.Dashes[k]) and ((left > 0) or not on_) do
      begin
        left := left - S.Dashes[k];
        k := (k + 1) mod Length(S.Dashes);
        on_ := not on_;
      end;
      left := S.Dashes[k] - left;
      kept_ := 0;
      n := Count;
      if Closed then Inc(n);
      round_ := Closed and on_;
      first := nil;
      if on_ then Take(Pts[0], False);
      for j := 1 to n - 1 do
      begin
        a := Pts[j - 1];
        b := Pts[j mod Count];
        len := Hypot(b.X - a.X, b.Y - a.Y);
        t := 0;
        while len - t > left do
        begin
          t := t + left;
          step := t / len;
          a := Pt(Pts[j - 1].X + (b.X - Pts[j - 1].X) * step, Pts[j - 1].Y + (b.Y - Pts[j - 1].Y) * step);
          if on_ then begin Take(a, False); Send(); end;
          on_ := not on_;
          if on_ then Take(a, False);
          k := (k + 1) mod Length(S.Dashes);
          left := S.Dashes[k];
        end;
        left := left - (len - t);
        if on_ then Take(b, Smooth[j mod Count]);
      end;
      if round_ and (first = nil) then
      begin
        { One dash all the way round. }
        StrokeLine(piece, smooth, kept_, True, S, scale);
        Continue;
      end;
      if round_ then
      begin
        round_ := False;
        if not on_ then Send();
        for j := Ord(on_) to High(first) do Take(first[j], firstSmooth[j]);
      end;
      Send();
    end;
end;

// --- from edges to pixels --------------------------------------------------------------

function TableAt(const G: TGradient; X, Y: Double): TColor4;
var
  p: TPt;
  t, dx, dy, a, b, c, d: Double;
begin
  p := Through(G.Back, X, Y);
  if G.Radial then
  begin
    { From the focus through the point to the circle: how much of that way it is. }
    dx := p.X - G.X2;
    dy := p.Y - G.Y2;
    a := G.X2 - G.X1;
    b := G.Y2 - G.Y1;
    c := G.R * G.R - a * a - b * b;                  // > 0: the focus is inside
    d := dx * dx + dy * dy;
    if G.R0 > 0 then
    begin
      { From one circle to the other. }
      c := Sqr(G.R - G.R0) - a * a - b * b;
      a := G.R0 * (G.R - G.R0) - a * dx - b * dy;
      t := (Sqrt(Max(0.0, a * a + c * (d - G.R0 * G.R0))) - a) / c;
    end
    else
      t := (a * dx + b * dy + Sqrt(Max(0.0, Sqr(a * dx + b * dy) + d * c))) / c;
  end
  else
  begin
    dx := G.X2 - G.X1;
    dy := G.Y2 - G.Y1;
    t := ((p.X - G.X1) * dx + (p.Y - G.Y1) * dy) / (dx * dx + dy * dy);
  end;
  t := Within(t, -1e6, 1e6);
  if (t < 0) and (G.Spread = spPad) then Exit(G.Before);
  case G.Spread of
    spRepeat:
      begin
        t := Frac(t);
        if t < 0 then t := t + 1;
      end;
    spReflect:
    begin
      t := 2 * Frac(Abs(t) / 2);
      if t > 1 then t := 2 - t;
    end;
  end;
  Result := G.Table[Round(Within(t, 0.0, 1.0) * 255)];
end;

procedure TSvg.Row(Y, AFrom, ATo: Integer; const APaint: TPaint; const AGradient: TGradient;
                   AOpacity: Double; const AClip: TMask; var AMask: TMask; AToMask: Boolean);
var
  x: Integer;
  run, cover, a: Double;
  c: TColor4;
  p: PWord;
begin
  run := 0;
  c := APaint.Color;
  if not AToMask then
    with FTouched do
    begin
      if AFrom < Left then Left := AFrom;
      if ATo >= Right then Right := ATo + 1;
      if Y < Top then Top := Y;
      if Y >= Bottom then Bottom := Y + 1;
    end;
  for x := AFrom to ATo do
  begin
    run := run + FSteps[x];
    cover := run + FCover[x];
    FSteps[x] := 0;
    FCover[x] := 0;
    if cover < 0.002 then Continue;
    if cover > 1 then cover := 1;
    if AClip <> nil then cover := cover * AClip[Y * FW + x] / 255;
    if AToMask then
    begin
      AMask[Y * FW + x] := 255 - Round((255 - AMask[Y * FW + x]) * (1 - cover));
      Continue;
    end;
    if AGradient.Ready then c := TableAt(AGradient, x + 0.5, Y + 0.5);
    a := cover * AOpacity * c.A;
    p := @FPixels[(Int64(Y) * FW + x) * 4];
    p[0] := Round(p[0] * (1 - a) + 65535 * a * c.R);
    p[1] := Round(p[1] * (1 - a) + 65535 * a * c.G);
    p[2] := Round(p[2] * (1 - a) + 65535 * a * c.B);
    p[3] := Round(p[3] * (1 - a) + 65535 * a);
  end;
  FSteps[ATo + 1] := 0;
  FCover[ATo + 1] := 0;
end;

procedure SortCrossings(var A: array of TCrossing; L, R: Integer);
var
  i, j: Integer;
  mid: Single;
  t: TCrossing;
begin
  while R - L > 12 do
  begin
    i := L;
    j := R;
    mid := A[(L + R) div 2].X;
    repeat
      while A[i].X < mid do Inc(i);
      while A[j].X > mid do Dec(j);
      if i <= j then
      begin
        t := A[i];
        A[i] := A[j];
        A[j] := t;
        Inc(i);
        Dec(j);
      end;
    until i > j;
    if j - L < R - i then begin SortCrossings(A, L, j); L := i; end
    else begin SortCrossings(A, i, R); R := j; end;
  end;
  for i := L + 1 to R do
  begin
    t := A[i];
    j := i - 1;
    while (j >= L) and (A[j].X > t.X) do begin A[j + 1] := A[j]; Dec(j); end;
    A[j + 1] := t;
  end;
end;

procedure TSvg.Scan(AEvenOdd: Boolean; const APaint: TPaint; AOpacity: Double;
                    const S: TState; const ABox: TBox; var AMask: TMask; AToMask: Boolean);
var
  starts: array of Integer;
  top, bottom: Double;
  first, last, band, bandEnd, lines, i, k, r, a, b, wind, left, right, xi, xj: Integer;
  slope, x, from, till, share: Double;
  g: TGradient;
  paint_: TPaint;
  total: Int64;
  inside: Boolean;

  { The first of the eight lines of a row at or below Y, counted from the band's top. }
  function LineOf(Y: Double): Integer;
  begin
    Result := EnsureRange(Ceil(Within((Y - band) * SUBROWS - 0.5, -1.0, lines + 1.0)), 0, lines);
  end;

begin
  if FEdgeCount = 0 then Exit;
  paint_ := APaint;
  g := Default(TGradient);
  if not AToMask then
  begin
    if AOpacity <= 0 then Exit;
    if paint_.Kind = pkGradient then
      if GradientOf(APaint.Ref, S.M, ABox, S, APaint.Color, g, paint_) then g.Ready := True;
    if paint_.Kind = pkNone then Exit;
  end;
  top := FEdges[0].Y1;
  bottom := FEdges[0].Y2;
  for i := 1 to FEdgeCount - 1 do
  begin
    if FEdges[i].Y1 < top then top := FEdges[i].Y1;
    if FEdges[i].Y2 > bottom then bottom := FEdges[i].Y2;
  end;
  first := Floor(Within(top, 0.0, Double(FH)));
  last := Ceil(Within(bottom, 0.0, Double(FH))) - 1;
  share := 1 / SUBROWS;
  starts := nil;
  band := first;
  while band <= last do
  begin
    { As many rows at a time as leave the list of crossings small. }
    lines := EnsureRange(4000000 div FEdgeCount, SUBROWS, 64 * SUBROWS) div SUBROWS;
    bandEnd := Min(last, band + lines - 1);
    lines := (bandEnd - band + 1) * SUBROWS;
    SetLength(starts, 0);
    SetLength(starts, lines + 2);
    total := 0;
    for i := 0 to FEdgeCount - 1 do
      for k := LineOf(FEdges[i].Y1) to LineOf(FEdges[i].Y2) - 1 do
      begin
        Inc(starts[k + 2]);
        Inc(total);
      end;
    { And they are sorted, line by line. }
    Spend(FEdgeCount * 2 + total * (3 + Round(Log2(1 + total / lines) / 3)));
    if total > Length(FCross) then SetLength(FCross, total + total div 2);
    for k := 2 to lines + 1 do starts[k] := starts[k] + starts[k - 1];
    for i := 0 to FEdgeCount - 1 do
      with FEdges[i] do
      begin
        a := LineOf(Y1);
        b := LineOf(Y2);
        if a >= b then Continue;
        slope := (X2 - X1) / (Y2 - Y1);
        for k := a to b - 1 do
        begin
          x := X1 + (band + (k + 0.5) * share - Y1) * slope;
          FCross[starts[k + 1]].X := Within(x, 0.0, Double(FW));
          FCross[starts[k + 1]].Way := Way;
          Inc(starts[k + 1]);
        end;
      end;
    for r := band to bandEnd do
    begin
      left := FW;
      right := -1;
      for k := (r - band) * SUBROWS to (r - band + 1) * SUBROWS - 1 do
      begin
        a := starts[k];
        b := starts[k + 1] - 1;
        if a >= b then Continue;
        SortCrossings(FCross, a, b);
        wind := 0;
        from := 0;
        for i := a to b do
        begin
          if AEvenOdd then inside := Odd(wind) else inside := wind <> 0;
          till := FCross[i].X;
          if inside and (till > from) then
          begin
            xi := Trunc(from);
            xj := Trunc(till);
            if xi < left then left := xi;
            if xj > right then right := xj;
            if xi = xj then FCover[xi] := FCover[xi] + (till - from) * share
            else
            begin
              FCover[xi] := FCover[xi] + (xi + 1 - from) * share;
              FSteps[xi + 1] := FSteps[xi + 1] + share;
              FSteps[xj] := FSteps[xj] - share;
              FCover[xj] := FCover[xj] + (till - xj) * share;
            end;
          end;
          from := till;
          if AEvenOdd then Inc(wind) else wind := wind + FCross[i].Way;
        end;
      end;
      if right >= FW then right := FW - 1;
      if left <= right then
      begin
        Row(r, left, right, paint_, g, AOpacity, S.Clip, AMask, AToMask);
        if AToMask then Spend((right - left) div 2 + 20)
        else Spend((right - left) * (2 + 4 * Ord(g.Ready)) + 20);
      end
      else
      begin
        FCover[FW] := 0;
        FSteps[FW] := 0;
      end;
    end;
    band := bandEnd + 1;
  end;
end;

{ False, with AFlat what to paint in its place, when there is no such gradient or it comes
  to one colour. }
function TSvg.GradientOf(const ARef: String; const M: TMatrix; const ABox: TBox;
                         const S: TState; const ABehind: TColor4; out AGradient: TGradient;
                         out AFlat: TPaint): Boolean;
var
  n, m_: TNode;
  chain: array[0..7] of TNode;
  used, i, k, count: Integer;
  units, kind, spread: String;
  at: array of Double;
  colors: array of TColor4;
  own, box: TMatrix;
  w, h, d, f: Double;
  c: TColor4;
  good: Boolean;

  { "currentColor" of a stop is of where the stop is written. }
  function ColorAt(ANode: TNode): TColor4;
  begin
    Result := Black;
    while ANode <> nil do
    begin
      Spend(10 + Length(ANode.Attrs));
      if ColorOf(ANode.Get('color'), Black, Result) and
         (LowerCase(ANode.Get('color')) <> 'currentcolor') then Exit;
      Result := Black;
      ANode := ANode.Above;
    end;
  end;

  function Attr(const AName, ADefault: String): String;
  var
    j: Integer;
  begin
    for j := 0 to used - 1 do
      if chain[j].Has(AName) then Exit(chain[j].Get(AName));
    Result := ADefault;
  end;

  function Coord(const AName, ADefault: String; AOf: Double): Double;
  var
    v: String;
  begin
    v := Attr(AName, ADefault);
    if units = 'userSpaceOnUse' then Result := LengthOf(v, AOf, S.FontSize, 0)
    else Result := LengthOf(v, 1, S.FontSize, 0);
    Result := Within(Result, -1e12, 1e12);
  end;

begin
  Result := False;
  AGradient := Default(TGradient);
  AFlat := Default(TPaint);
  n := ById(ARef);
  if (n = nil) or ((n.Name <> 'linearGradient') and (n.Name <> 'radialGradient')) then
  begin
    { A pattern, or nothing: the colour written behind the reference, if any. }
    AFlat.Kind := pkColor;
    AFlat.Color := ABehind;
    Exit;
  end;
  kind := n.Name;
  used := 0;
  m_ := n;
  while (m_ <> nil) and (used <= High(chain)) do
  begin
    chain[used] := m_;
    Inc(used);
    if Copy(m_.Get('href'), 1, 1) = '#' then m_ := ById(Copy(m_.Get('href'), 2, MaxInt)) else m_ := nil;
  end;
  m_ := nil;
  for i := 0 to used - 1 do
  begin
    for k := 0 to chain[i].KidCount - 1 do
      if chain[i].Kids[k].Name = 'stop' then m_ := chain[i];
    if m_ <> nil then Break;
  end;
  if m_ = nil then Exit;                                  // no stops: nothing is painted
  at := nil;
  colors := nil;
  SetLength(at, m_.KidCount);
  SetLength(colors, m_.KidCount);
  count := 0;
  for k := 0 to m_.KidCount - 1 do
    if m_.Kids[k].Name = 'stop' then
    begin
      at[count] := Fraction(m_.Kids[k].Get('offset', '0'), 0);
      if (count > 0) and (at[count] < at[count - 1]) then at[count] := at[count - 1];
      if LowerCase(m_.Kids[k].Get('stop-color')) = 'currentcolor' then
        colors[count] := ColorAt(m_.Kids[k])
      else if not ColorOf(m_.Kids[k].Get('stop-color', 'black'), Black, colors[count]) then
        colors[count] := Black;
      colors[count].A := colors[count].A * Fraction(m_.Kids[k].Get('stop-opacity', '1'), 1);
      Inc(count);
    end;
  Spend(Int64(m_.KidCount) * 120 + 1000);
  AFlat.Kind := pkColor;
  AFlat.Color := colors[count - 1];
  if count = 1 then Exit;
  units := Attr('gradientUnits', 'objectBoundingBox');
  w := ABox.X2 - ABox.X1;
  h := ABox.Y2 - ABox.Y1;
  own := TransformOf(Attr('gradientTransform', ''), S.ViewW, S.ViewH, S.FontSize, good);
  box := M;
  if units <> 'userSpaceOnUse' then
  begin
    if not (w > 0) or not (h > 0) then begin AFlat.Color := ABehind; Exit; end;
    box := Times(M, Matrix(w, 0, 0, h, ABox.X1, ABox.Y1));
  end;
  if not Undo(Times(box, own), AGradient.Back) then Exit;
  spread := Attr('spreadMethod', 'pad');
  if spread = 'reflect' then AGradient.Spread := spReflect
  else if spread = 'repeat' then AGradient.Spread := spRepeat;
  if kind = 'radialGradient' then
  begin
    AGradient.Radial := True;
    AGradient.X1 := Coord('cx', '50%', S.ViewW);
    AGradient.Y1 := Coord('cy', '50%', S.ViewH);
    AGradient.R := Coord('r', '50%', Sqrt((Sqr(S.ViewW) + Sqr(S.ViewH)) / 2));
    AGradient.X2 := Coord('fx', Attr('cx', '50%'), S.ViewW);
    AGradient.Y2 := Coord('fy', Attr('cy', '50%'), S.ViewH);
    if not (AGradient.R > 1e-9) then Exit;
    AGradient.R0 := Coord('fr', '0%', Sqrt((Sqr(S.ViewW) + Sqr(S.ViewH)) / 2));
    if AGradient.R0 >= AGradient.R * 0.999 then Exit;
    { A focus outside the circle is brought to just inside it. }
    d := Hypot(AGradient.X2 - AGradient.X1, AGradient.Y2 - AGradient.Y1);
    if d > AGradient.R * 0.99 then
    begin
      f := AGradient.R * 0.99 / d;
      AGradient.X2 := AGradient.X1 + (AGradient.X2 - AGradient.X1) * f;
      AGradient.Y2 := AGradient.Y1 + (AGradient.Y2 - AGradient.Y1) * f;
      d := AGradient.R * 0.99;
    end;
    if d + AGradient.R0 > AGradient.R * 0.995 then AGradient.R0 := Max(0.0, AGradient.R * 0.995 - d);
  end
  else
  begin
    AGradient.X1 := Coord('x1', '0%', S.ViewW);
    AGradient.Y1 := Coord('y1', '0%', S.ViewH);
    AGradient.X2 := Coord('x2', '100%', S.ViewW);
    AGradient.Y2 := Coord('y2', '0%', S.ViewH);
    if not (Hypot(AGradient.X2 - AGradient.X1, AGradient.Y2 - AGradient.Y1) > 1e-9) then Exit;
  end;
  k := 0;
  for i := 0 to 255 do
  begin
    d := i / 255;
    while (k < count) and (at[k] <= d) do Inc(k);          // the first stop beyond
    if k = 0 then c := colors[0]
    else if k = count then c := colors[count - 1]
    else
    begin
      f := (d - at[k - 1]) / (at[k] - at[k - 1]);
      c.R := colors[k - 1].R + (colors[k].R - colors[k - 1].R) * f;
      c.G := colors[k - 1].G + (colors[k].G - colors[k - 1].G) * f;
      c.B := colors[k - 1].B + (colors[k].B - colors[k - 1].B) * f;
      c.A := colors[k - 1].A + (colors[k].A - colors[k - 1].A) * f;
    end;
    AGradient.Table[i] := c;
  end;
  AGradient.Before := colors[0];
  Result := True;
end;

// --- the drawing --------------------------------------------------------------------------

{ What everything is before a file says otherwise, in the place of S. }
function Plain(const S: TState): TState;
begin
  Result := Default(TState);
  Result.M := S.M;
  Result.ViewW := S.ViewW;
  Result.ViewH := S.ViewH;
  Result.Fill.Kind := pkColor;
  Result.Fill.Color := Black;
  Result.FillOpacity := 1;
  Result.StrokeOpacity := 1;
  Result.Width := 1;
  Result.Miter := 4;
  Result.FontSize := 16;
  Result.Visible := True;
  Result.Color := Black;
end;

procedure TSvg.Inherit(ANode: TNode; var S: TState);
var
  i, k: Integer;
  v: String;
  c: TColor4;
  sum: Double;
  d: TNumbers;
  t: TState;
begin
  Answer(ANode, S.Vars);
  S.Vars := Known(ANode, S.Vars);
  { The colour first: the paints may be "currentColor". And the font: a length may be in its
    size. }
  v := ANode.Get('color');
  if (v <> '') and ColorOf(v, S.Color, c) then S.Color := c;
  v := ANode.Get('font-size');
  if v <> '' then
  begin
    sum := SizeNamed(LowerCase(v), S.FontSize);
    if sum = 0 then sum := LengthOf(v, S.FontSize, S.FontSize, S.FontSize);
    S.FontSize := Within(sum, 0.0, 1e6);
  end;
  for i := 0 to High(ANode.Attrs) do
  begin
    v := ANode.Attrs[i].Value;
    if v = 'inherit' then Continue;
    { A style can give one long text to every element. The two of a shape are charged there. }
    if (ANode.Attrs[i].Name <> 'd') and (ANode.Attrs[i].Name <> 'points') then Spend(Length(v) * 8);
    case ANode.Attrs[i].Name of
      'fill': PaintFrom(v, S.Color, S.Fill);
      'stroke': PaintFrom(v, S.Color, S.Stroke);
      'fill-opacity': S.FillOpacity := Fraction(v, S.FillOpacity);
      'stroke-opacity': S.StrokeOpacity := Fraction(v, S.StrokeOpacity);
      'stroke-width':
      begin
        sum := LengthOf(v, Sqrt((Sqr(S.ViewW) + Sqr(S.ViewH)) / 2), S.FontSize, S.Width);
        if sum >= 0 then S.Width := sum;
      end;
      'stroke-miterlimit': S.Miter := Max(1.0, LengthOf(v, 1, 1, S.Miter));
      'stroke-dashoffset': S.DashOffset := Within(LengthOf(v, S.ViewW, S.FontSize, 0), -1e9, 1e9);
      'fill-rule': S.EvenOdd := v = 'evenodd';
      'clip-rule': S.ClipEvenOdd := v = 'evenodd';
      'visibility': S.Visible := v = 'visible';
      'paint-order': S.StrokeFirst := (Pos('stroke', v) > 0) and
                       ((Pos('fill', v) = 0) or (Pos('fill', v) > Pos('stroke', v)));
      'stroke-linecap':
        if v = 'round' then S.Cap := cpRound
        else if v = 'square' then S.Cap := cpSquare
        else S.Cap := cpButt;
      'stroke-linejoin':
        if v = 'round' then S.Join := jnRound
        else if v = 'bevel' then S.Join := jnBevel
        else S.Join := jnMiter;
      'stroke-dasharray':
      begin
        S.Dashes := nil;
        d := LengthsOf(v, Sqrt((Sqr(S.ViewW) + Sqr(S.ViewH)) / 2), S.FontSize);
        sum := 0;
        for k := 0 to High(d) do
        begin
          if d[k] < 0 then sum := NaN else sum := sum + d[k];
          d[k] := Within(d[k], 0.0, 1e9);
        end;
        if not IsNan(sum) and (sum > 0) then
        begin
          { An odd number of them is gone through twice. }
          k := Length(d);
          if Odd(k) then
          begin
            SetLength(d, k * 2);
            Move(d[0], d[k], k * SizeOf(Double));
          end;
          S.Dashes := d;
        end;
      end;
      'transform':
        if ANode <> FRoot then S.M := Times(S.M, TransformAt(ANode, S))
        else
        begin
          { Said in the size the file has, and done in the one that is asked for. }
          t := S;
          t.ViewW := FWide;
          t.ViewH := FHigh;
          S.M := Times(S.M, Times(Matrix(FW / FWide, 0, 0, FH / FHigh, 0, 0),
            Times(TransformAt(ANode, t), Matrix(FWide / FW, 0, 0, FHigh / FH, 0, 0))));
        end;
    end;
  end;
  { Its place is the last of its transforms: what cuts it is in that place too. }
  if ANode.Name = 'use' then
    S.M := Times(S.M, Matrix(1, 0, 0, 1, LengthOf(ANode.Get('x'), S.ViewW, S.FontSize, 0),
                             LengthOf(ANode.Get('y'), S.ViewH, S.FontSize, 0)));
end;

function TSvg.PathOf(ANode: TNode; const S: TState): TPath;
var
  x, y, w, h, rx, ry, diag: Double;
  n: TNumbers;
  i: Integer;

  function Len(const AName: String; AOf: Double): Double;
  begin
    Result := Within(LengthOf(ANode.Get(AName), AOf, S.FontSize, 0), -1e12, 1e12);
  end;

begin
  Result := TPath.Create;
  Result.Scale := ScaleOf(S.M);
  diag := Sqrt((Sqr(S.ViewW) + Sqr(S.ViewH)) / 2);
  case ANode.Name of
    'path':
    begin
      Spend(Length(ANode.Get('d')) div 8);
      PathData(ANode.Get('d'), Result);
    end;
    'rect':
    begin
      x := Len('x', S.ViewW);
      y := Len('y', S.ViewH);
      w := Len('width', S.ViewW);
      h := Len('height', S.ViewH);
      if not (w > 0) or not (h > 0) then Exit;
      rx := Len('rx', S.ViewW);
      ry := Len('ry', S.ViewH);
      if ANode.Get('rx', 'auto') = 'auto' then rx := ry;
      if ANode.Get('ry', 'auto') = 'auto' then ry := rx;
      rx := Min(rx, w / 2);
      ry := Min(ry, h / 2);
      if (rx > 0) and (ry > 0) then
      begin
        Result.Start(x + rx, y);
        Result.Add(x + w - rx, y, True);
        Result.Arc(rx, ry, 0, False, True, x + w, y + ry);
        Result.Add(x + w, y + h - ry, True);
        Result.Arc(rx, ry, 0, False, True, x + w - rx, y + h);
        Result.Add(x + rx, y + h, True);
        Result.Arc(rx, ry, 0, False, True, x, y + h - ry);
        Result.Add(x, y + ry, True);
        Result.Arc(rx, ry, 0, False, True, x + rx, y);
      end
      else
      begin
        Result.Start(x, y);
        Result.Add(x + w, y, False);
        Result.Add(x + w, y + h, False);
        Result.Add(x, y + h, False);
      end;
      Result.Close();
    end;
    'circle', 'ellipse':
    begin
      if ANode.Name = 'circle' then
      begin
        rx := Len('r', diag);
        ry := rx;
      end
      else
      begin
        rx := Len('rx', S.ViewW);
        ry := Len('ry', S.ViewH);
        if ANode.Get('rx', 'auto') = 'auto' then rx := ry;
        if ANode.Get('ry', 'auto') = 'auto' then ry := rx;
      end;
      if (rx > 0) and (ry > 0) then Result.Ellipse(Len('cx', S.ViewW), Len('cy', S.ViewH), rx, ry);
    end;
    'line':
    begin
      Result.Start(Len('x1', S.ViewW), Len('y1', S.ViewH));
      Result.Add(Len('x2', S.ViewW), Len('y2', S.ViewH), False);
    end;
    'polyline', 'polygon':
    begin
      Spend(Length(ANode.Get('points')) div 8);
      n := NumbersOf(ANode.Get('points'));
      for i := 0 to Length(n) div 2 - 1 do
        if i = 0 then Result.Start(n[0], n[1]) else Result.Add(n[i * 2], n[i * 2 + 1], False);
      if ANode.Name = 'polygon' then Result.Close();
    end;
  end;
end;

procedure TSvg.ClipPart(ANode: TNode; S: TState; var AMask: TMask; ADepth: Integer);
var
  p: TPath;
  target: TNode;
  b: TBox;
  held_: Int64;
begin
  if ADepth > DEEPEST_DRAWN then TooMuch();
  if ANode.Busy then Exit;
  Spend(500 + Length(ANode.Attrs) * 4);
  Inherit(ANode, S);
  if (ANode.Get('display') = 'none') or not S.Visible then Exit;
  held_ := FHeld;
  p := nil;
  ANode.Busy := True;
  try
    { S.Clip is what a clip path of its own, or of the <use> round it, leaves of it. }
    if ANode.Name = 'use' then
    begin
      if ANode.Has('clip-path') then Narrow(ANode, S, Default(TBox), ADepth);
      target := UsedBy(ANode);
      if target <> nil then ClipPart(target, S, AMask, ADepth + 1);
      Exit;
    end;
    p := PathOf(ANode, S);
    b := p.Box();
    if ANode.Has('clip-path') then S.Clip := ClipOf(ANode.Get('clip-path'), S, b);
    FillEdges(p, S.M);
    Scan(S.ClipEvenOdd, S.Fill, 1, S, b, AMask, True);
  finally
    ANode.Busy := False;
    p.Free;
    FHeld := held_;
  end;
end;

{ Every property as it is where ANode is written, and not where it is used: what a clip
  path or a mask starts from. The place stays S's. }
procedure TSvg.Outset(ANode: TNode; var S: TState);
var
  m: TMatrix;
begin
  m := S.M;
  if ANode.Above <> nil then
  begin
    Outset(ANode.Above, S);
    Inherit(ANode.Above, S);
  end
  else S := Plain(S);
  S.M := m;
end;

{ The pixels a clip path leaves, those S leaves already taken in. }
function TSvg.ClipOf(const ARef: String; const S: TState; const ABox: TBox): TMask;
var
  n: TNode;
  t: TState;
  i: Integer;
  rest: String;
  other: TMask;
begin
  Result := S.Clip;
  n := ById(RefOf(ARef, rest));
  if (n = nil) or (n.Name <> 'clipPath') or n.Busy then Exit;
  if FClips >= DEEPEST then TooMuch();
  Spend(1000 + Int64(FW) * FH div 32);
  Hold(Int64(FW) * FH);
  Result := nil;
  SetLength(Result, Int64(FW) * FH);
  t := S;
  Outset(n, t);
  Inherit(n, t);
  if (n.Get('clippathunits', n.Get('clipPathUnits')) = 'objectBoundingBox') and ABox.Any then
    t.M := Times(t.M, Matrix(ABox.X2 - ABox.X1, 0, 0, ABox.Y2 - ABox.Y1, ABox.X1, ABox.Y1));
  t.Clip := nil;
  other := S.Clip;
  n.Busy := True;
  Inc(FClips);
  try
    for i := 0 to n.KidCount - 1 do ClipPart(n.Kids[i], t, Result, 1);
    { It may be cut by another in its turn. }
    if n.Has('clip-path') then
    begin
      t := S;
      other := ClipOf(n.Get('clip-path'), t, ABox);
    end;
  finally
    Dec(FClips);
    n.Busy := False;
  end;
  if other = nil then Exit;
  Spend(Int64(FW) * FH div 4);
  for i := 0 to High(Result) do
    if Result[i] > 0 then Result[i] := (Result[i] * other[i] + 127) div 255;
end;

{ The same of a mask: it is drawn by itself, and where it is light and solid the rest
  shows. It has a box of its own, a tenth larger each way than what it is of if the file
  says nothing. }
function TSvg.MaskOf(const ARef: String; const S: TState; const ABox: TBox; ADepth: Integer): TMask;
var
  n: TNode;
  t: TState;
  i: Int64;
  r, c: Integer;
  rest: String;
  mine, none: TMask;
  touched: TRect;
  outside: array of Word;
  p: PWord;
  x, y, w, h, bw, bh: Double;
  alpha: Boolean;
  box: TPath;
begin
  Result := S.Clip;
  n := ById(RefOf(ARef, rest));
  if (n = nil) or (n.Name <> 'mask') or n.Busy then Exit;
  Spend(1000 + Int64(FW) * FH div 2);
  Hold(Int64(FW) * FH * 10);
  t := S;
  Outset(n, t);
  bw := ABox.X2 - ABox.X1;
  bh := ABox.Y2 - ABox.Y1;
  mine := nil;
  if (n.Get('maskUnits') = 'userSpaceOnUse') or (ABox.Any and (bw > 0) and (bh > 0)) then
  begin
    if n.Get('maskUnits') = 'userSpaceOnUse' then
    begin
      x := LengthOf(n.Get('x'), S.ViewW, S.FontSize, -S.ViewW / 10);
      y := LengthOf(n.Get('y'), S.ViewH, S.FontSize, -S.ViewH / 10);
      w := LengthOf(n.Get('width'), S.ViewW, S.FontSize, S.ViewW * 1.2);
      h := LengthOf(n.Get('height'), S.ViewH, S.FontSize, S.ViewH * 1.2);
    end
    else
    begin
      x := ABox.X1 + bw * LengthOf(n.Get('x'), 1, 1, -0.1);
      y := ABox.Y1 + bh * LengthOf(n.Get('y'), 1, 1, -0.1);
      w := bw * LengthOf(n.Get('width'), 1, 1, 1.2);
      h := bh * LengthOf(n.Get('height'), 1, 1, 1.2);
    end;
    SetLength(mine, Int64(FW) * FH);
    box := TPath.Create;
    try
      box.Start(x, y);
      box.Add(x + w, y, False);
      box.Add(x + w, y + h, False);
      box.Add(x, y + h, False);
      FillEdges(box, S.M);
      Scan(False, t.Fill, 1, t, ABox, mine, True);
    finally
      box.Free;
    end;
    t.Clip := mine;
  end;
  if (n.Get('maskContentUnits') = 'objectBoundingBox') and ABox.Any then
    t.M := Times(t.M, Matrix(ABox.X2 - ABox.X1, 0, 0, ABox.Y2 - ABox.Y1, ABox.X1, ABox.Y1));
  outside := FPixels;
  FPixels := nil;
  touched := FTouched;
  FTouched := Rect(FW, FH, 0, 0);
  n.Busy := True;
  try
    SetLength(FPixels, Int64(FW) * FH * 4);
    Inherit(n, t);
    DrawKids(n, t, ADepth + 1);
    none := S.Clip;
    Result := nil;
    SetLength(Result, Int64(FW) * FH);
    alpha := n.Get('mask-type') = 'alpha';
    for r := FTouched.Top to FTouched.Bottom - 1 do
    begin
      i := Int64(r) * FW + FTouched.Left;
      p := @FPixels[i * 4];
      for c := FTouched.Left to FTouched.Right - 1 do
      begin
        if alpha then Result[i] := p[3] div 257
        else Result[i] := (Int64(p[0]) * 2126 + Int64(p[1]) * 7152 + Int64(p[2]) * 722) div 2570000;
        if none <> nil then Result[i] := (Result[i] * none[i] + 127) div 255;
        Inc(p, 4);
        Inc(i);
      end;
      Spend((FTouched.Right - FTouched.Left) * 2);
    end;
  finally
    n.Busy := False;
    FPixels := outside;
    FTouched := touched;
    Hold(-Int64(FW) * FH * 9);
  end;
end;

{ An element may ask for a program's own ways, or for a reader of another language. }
function Allowed(ANode: TNode): Boolean;
var
  said: String;
begin
  if ANode.Get('requiredExtensions') <> '' then Exit(False);
  if not ANode.Has('systemLanguage') then Exit(True);
  { Of a list of them, one is English: en, en-US. }
  said := ',' + StringReplace(LowerCase(ANode.Get('systemLanguage')), ' ', '', [rfReplaceAll]) + ',';
  Result := (Pos(',en,', said) > 0) or (Pos(',en-', said) > 0);
end;

{ Of a <switch> the first that may be shown. }
function Chosen(ASwitch: TNode): TNode;
var
  i: Integer;
begin
  for i := 0 to ASwitch.KidCount - 1 do
  begin
    Result := ASwitch.Kids[i];
    if (Result.Name <> 'foreignObject') and Allowed(Result) then Exit;
  end;
  Result := nil;
end;

{ S is ANode's own already. ABox is a shape's; a group's is looked for only if it is asked
  for. }
procedure TSvg.Narrow(ANode: TNode; var S: TState; const ABox: TBox; ADepth: Integer);
var
  b: TBox;
  back: TMatrix;
  n: TNode;
  rest: String;
  wanted: Boolean;
begin
  b := ABox;
  if not b.Any then
  begin
    wanted := False;
    n := ById(RefOf(ANode.Get('clip-path'), rest));
    if n <> nil then wanted := n.Get('clipPathUnits') = 'objectBoundingBox';
    n := ById(RefOf(ANode.Get('mask'), rest));
    if n <> nil then
      wanted := wanted or (n.Get('maskUnits') <> 'userSpaceOnUse') or
                (n.Get('maskContentUnits') = 'objectBoundingBox');
    if wanted and Undo(S.M, back) then BoxInside(ANode, nil, S, back, False, ADepth, b);
  end;
  if ANode.Has('clip-path') then S.Clip := ClipOf(ANode.Get('clip-path'), S, b);
  if ANode.Has('mask') then S.Clip := MaskOf(ANode.Get('mask'), S, b, ADepth + 1);
end;

{ The box round ANode in the space ABack leads to from pixels. AInk: with its strokes, and
  rather too large than too small. }
procedure TSvg.BoxOf(ANode, AUser: TNode; S: TState; const ABack: TMatrix; AInk: Boolean;
                     ADepth: Integer; var ABox: TBox);
begin
  if ADepth > DEEPEST_DRAWN then TooMuch();
  if ANode.Busy then Exit;
  Answer(ANode, S.Vars);
  if (ANode.Get('display') = 'none') or not Allowed(ANode) then Exit;
  Spend(500 + Length(ANode.Attrs) * 4);
  Inherit(ANode, S);
  ANode.Busy := True;
  try
    BoxInside(ANode, AUser, S, ABack, AInk, ADepth, ABox);
  finally
    ANode.Busy := False;
  end;
end;

procedure TSvg.BoxInside(ANode, AUser: TNode; const S: TState; const ABack: TMatrix;
                         AInk: Boolean; ADepth: Integer; var ABox: TBox);
var
  p: TPath;
  t: TState;
  m: TMatrix;
  i, j: Integer;
  target: TNode;
  x, y, w, h, more: Double;
  at: TPt;
begin
  case ANode.Name of
    'g', 'a':
      for i := 0 to ANode.KidCount - 1 do
        BoxOf(ANode.Kids[i], nil, S, ABack, AInk, ADepth + 1, ABox);
    'switch':
    begin
      target := Chosen(ANode);
      if target <> nil then BoxOf(target, nil, S, ABack, AInk, ADepth + 1, ABox);
    end;
    'use':
    begin
      target := UsedBy(ANode);
      if target <> nil then BoxOf(target, ANode, S, ABack, AInk, ADepth + 1, ABox);
    end;
    'svg', 'symbol':
    begin
      if (ANode.Name = 'symbol') and (AUser = nil) then Exit;
      t := S;
      Viewport(ANode, AUser, S, x, y, w, h);
      IntoBox(ANode, t, x, y, w, h);
      for i := 0 to ANode.KidCount - 1 do
        BoxOf(ANode.Kids[i], nil, t, ABack, AInk, ADepth + 1, ABox);
    end;
    'path', 'rect', 'circle', 'ellipse', 'line', 'polyline', 'polygon':
    begin
      p := PathOf(ANode, S);
      try
        m := Times(ABack, S.M);
        more := 0;
        if AInk and (S.Stroke.Kind <> pkNone) then
          more := S.Width / 2 * Max(1.5, S.Miter) * Max(Hypot(m.A, m.B), Hypot(m.C, m.D));
        for i := 0 to p.Count - 1 do
        begin
          if not p.Shown(i) then Continue;
          Spend(p.Subs[i].Count);
          for j := 0 to p.Subs[i].Count - 1 do
          begin
            at := Through(m, p.Subs[i].Pts[j].X, p.Subs[i].Pts[j].Y);
            Stretch(ABox, at.X - more, at.Y - more);
            Stretch(ABox, at.X + more, at.Y + more);
          end;
        end;
      finally
        p.Free;
      end;
    end;
  end;
end;

{ Where a <svg> or a <symbol> is to be. AUser: the <use> that brings it, whose size wins. }
procedure TSvg.Viewport(ANode, AUser: TNode; const S: TState; out X, Y, W, H: Double);
var
  wide, high: String;
begin
  X := 0;
  Y := 0;
  W := FW;
  H := FH;
  if ANode = FRoot then Exit;
  wide := ANode.Get('width', '100%');
  high := ANode.Get('height', '100%');
  if AUser <> nil then
  begin
    wide := AUser.Get('width', wide);
    high := AUser.Get('height', high);
  end;
  X := LengthOf(ANode.Get('x'), S.ViewW, S.FontSize, 0);
  Y := LengthOf(ANode.Get('y'), S.ViewH, S.FontSize, 0);
  W := LengthOf(wide, S.ViewW, S.FontSize, S.ViewW);
  H := LengthOf(high, S.ViewH, S.FontSize, S.ViewH);
end;

{ What a <svg> or a <symbol> holds ends at its border, unless it says otherwise. AOuter is
  the space the border is in. That most hold nothing beyond it is worth a look: a mask
  costs as much as the whole picture. }
procedure TSvg.Cut(ANode, AUser: TNode; const AOuter: TState; var S: TState; X, Y, W, H: Double;
                   ADepth: Integer);
var
  ink, border: TBox;
  a, b: TPt;
  box: TPath;
  mine: TMask;
begin
  if (ANode = FRoot) or (ANode.Get('overflow') = 'visible') or (ANode.Get('overflow') = 'auto') then Exit;
  if (AOuter.M.B = 0) and (AOuter.M.C = 0) then
  begin
    ink := Default(TBox);
    BoxInside(ANode, AUser, AOuter, Unmoved, True, ADepth, ink);
    if not ink.Any then Exit;
    border := Default(TBox);
    a := Through(AOuter.M, X, Y);
    b := Through(AOuter.M, X + W, Y + H);
    Stretch(border, a.X, a.Y);
    Stretch(border, b.X, b.Y);
    if (Max(ink.X1, 0.0) >= border.X1 - 0.001) and (Max(ink.Y1, 0.0) >= border.Y1 - 0.001) and
       (Min(ink.X2, 1.0 * FW) <= border.X2 + 0.001) and
       (Min(ink.Y2, 1.0 * FH) <= border.Y2 + 0.001) then Exit;
  end;
  Spend(1000 + Int64(FW) * FH div 32);
  Hold(Int64(FW) * FH);
  mine := nil;
  SetLength(mine, Int64(FW) * FH);
  box := TPath.Create;
  try
    box.Start(X, Y);
    box.Add(X + W, Y, False);
    box.Add(X + W, Y + H, False);
    box.Add(X, Y + H, False);
    FillEdges(box, AOuter.M);
    Scan(False, S.Fill, 1, S, Default(TBox), mine, True);
  finally
    box.Free;
  end;
  S.Clip := mine;
end;

{ The viewBox of ANode in the box it is given. }
procedure TSvg.IntoBox(ANode: TNode; var S: TState; AX, AY, AW, AH: Double);
var
  v: TNumbers;
  fit, align: String;
  sx, sy, tx, ty: Double;
begin
  v := NumbersOf(ANode.Get('viewBox'));
  if (Length(v) <> 4) or not (v[2] > 0) or not (v[3] > 0) then
  begin
    S.M := Times(S.M, Matrix(1, 0, 0, 1, AX, AY));
    S.ViewW := AW;
    S.ViewH := AH;
    Exit;
  end;
  sx := AW / v[2];
  sy := AH / v[3];
  fit := ANode.Get('preserveAspectRatio', 'xMidYMid meet');
  tx := 0;
  ty := 0;
  if Pos('none', fit) = 0 then
  begin
    if Pos('slice', fit) > 0 then sx := Max(sx, sy) else sx := Min(sx, sy);
    sy := sx;
    align := LowerCase(fit);
    if Pos('xmin', align) = 0 then tx := AW - v[2] * sx;
    if Pos('xmax', align) = 0 then tx := tx / 2;
    if Pos('ymin', align) = 0 then ty := AH - v[3] * sy;
    if Pos('ymax', align) = 0 then ty := ty / 2;
  end;
  S.M := Times(S.M, Matrix(sx, 0, 0, sy, AX + tx - v[0] * sx, AY + ty - v[1] * sy));
  S.ViewW := v[2];
  S.ViewH := v[3];
end;

procedure TSvg.DrawKids(ANode: TNode; const S: TState; ADepth: Integer);
var
  i: Integer;
begin
  for i := 0 to ANode.KidCount - 1 do Draw(ANode.Kids[i], S, ADepth + 1);
end;

{ What a <use> repeats. nil: nothing; nothing outside is fetched. }
function TSvg.UsedBy(ANode: TNode): TNode;
begin
  Result := nil;
  if Copy(ANode.Get('href'), 1, 1) = '#' then Result := ById(Copy(ANode.Get('href'), 2, MaxInt));
end;

{ Opacity is of the whole: what overlaps inside does not show through itself. So it is
  drawn apart, solid, and laid on what is there. }
procedure TSvg.Draw(ANode: TNode; const S: TState; ADepth: Integer; AUser: TNode);
var
  under, over: array of Word;
  share: Double;
  t: TState;
  held_: Int64;
  k, r, c: Integer;
  p, q: PWord;
  touched: TRect;
begin
  if ANode.Busy then Exit;
  Answer(ANode, S.Vars);
  share := Fraction(ANode.Get('opacity', '1'), 1);
  if ANode.Busy or (share <= 0) or (ANode.Get('display') = 'none') or not Allowed(ANode) then Exit;
  if ADepth > DEEPEST_DRAWN then TooMuch();
  if share = 1 then begin DrawSolid(ANode, S, 1, ADepth, AUser); Exit; end;
  if (ANode.Name <> 'g') and (ANode.Name <> 'use') and (ANode.KidCount = 0) then
  begin
    { A shape with nothing over itself needs no layer. }
    t := S;
    Inherit(ANode, t);
    if (t.Fill.Kind = pkNone) or (t.Stroke.Kind = pkNone) then
    begin
      DrawSolid(ANode, S, share, ADepth, AUser);
      Exit;
    end;
  end;
  Spend(1000 + Int64(FW) * FH div 4);
  held_ := FHeld;
  Hold(Int64(FW) * FH * 8);
  under := FPixels;
  over := nil;
  FPixels := nil;
  touched := FTouched;
  FTouched := Rect(FW, FH, 0, 0);
  try
    SetLength(FPixels, Int64(FW) * FH * 4);
    DrawSolid(ANode, S, 1, ADepth, AUser);
    over := FPixels;
  finally
    FPixels := under;
  end;
  for r := FTouched.Top to FTouched.Bottom - 1 do
  begin
    p := @FPixels[(Int64(r) * FW + FTouched.Left) * 4];
    q := @over[(Int64(r) * FW + FTouched.Left) * 4];
    for c := FTouched.Left to FTouched.Right - 1 do
    begin
      if q[3] > 0 then
        for k := 0 to 3 do p[k] := Round(p[k] * (1 - share * q[3] / 65535) + share * q[k]);
      Inc(p, 4);
      Inc(q, 4);
    end;
    Spend(FTouched.Right - FTouched.Left);
  end;
  FTouched.Left := Min(FTouched.Left, touched.Left);
  FTouched.Top := Min(FTouched.Top, touched.Top);
  FTouched.Right := Max(FTouched.Right, touched.Right);
  FTouched.Bottom := Max(FTouched.Bottom, touched.Bottom);
  FHeld := held_;
end;

{ A path with a pathLength is that long, whatever it measures, and so its dashes. }
procedure Measured(ANode: TNode; APath: TPath; var S: TState);
var
  long, says: Double;
  i, j: Integer;
  d: TNumbers;
begin
  if (S.Dashes = nil) or not ANode.Has('pathLength') then Exit;
  says := LengthOf(ANode.Get('pathLength'), 1, 1, 0);
  if not (says > 0) then Exit;
  long := 0;                          // of points AddPolygon will charge, and StrokeEdges
  for i := 0 to APath.Count - 1 do
    with APath.Subs[i] do
    begin
      for j := 1 to Count - 1 do long := long + Hypot(Pts[j].X - Pts[j - 1].X, Pts[j].Y - Pts[j - 1].Y);
      if Closed then long := long + Hypot(Pts[0].X - Pts[Count - 1].X, Pts[0].Y - Pts[Count - 1].Y);
    end;
  if not (long > 0) then Exit;
  d := Copy(S.Dashes);
  for i := 0 to High(d) do d[i] := Within(d[i] * long / says, 0.0, 1e9);
  S.Dashes := d;
  S.DashOffset := Within(S.DashOffset * long / says, -1e9, 1e9);
end;

procedure TSvg.DrawSolid(ANode: TNode; S: TState; AShare: Double; ADepth: Integer; AUser: TNode);
var
  held_: Int64;
  p: TPath;
  b: TBox;
  outer: TState;
  target: TNode;
  x, y, w, h: Double;
  i: Integer;

  procedure Fill;
  var
    none: TMask;
  begin
    if S.Fill.Kind = pkNone then Exit;
    none := nil;
    FillEdges(p, S.M);
    Scan(S.EvenOdd, S.Fill, AShare * S.FillOpacity, S, b, none, False);
  end;

  procedure Stroke;
  var
    none: TMask;
    t: TState;
    k, j: Integer;
  begin
    if (S.Stroke.Kind = pkNone) or not (S.Width > 0) or not (S.Width < 1e9) then Exit;
    none := nil;
    t := S;
    if ANode.Get('vector-effect') = 'non-scaling-stroke' then
    begin
      { As wide as it says in pixels. }
      for k := 0 to p.Count - 1 do
        for j := 0 to p.Subs[k].Count - 1 do
          p.Subs[k].Pts[j] := Through(S.M, p.Subs[k].Pts[j].X, p.Subs[k].Pts[j].Y);
      t.M := Unmoved;
    end;
    Measured(ANode, p, t);
    StrokeEdges(p, t);
    Scan(False, S.Stroke, AShare * S.StrokeOpacity, S, b, none, False);
    if S.StrokeFirst and (ANode.Get('vector-effect') = 'non-scaling-stroke') then
    begin
      FreeAndNil(p);
      p := PathOf(ANode, S);
    end;
  end;

begin
  held_ := FHeld;
  Spend(500 + Length(ANode.Attrs) * 4);
  ANode.Busy := True;
  try
    case ANode.Name of
      'g', 'a', 'switch', 'use':
      begin
        Inherit(ANode, S);
        Narrow(ANode, S, Default(TBox), ADepth);
        if ANode.Name = 'use' then
        begin
          target := UsedBy(ANode);
          if target <> nil then Draw(target, S, ADepth + 1, ANode);
        end
        else if ANode.Name = 'switch' then
        begin
          target := Chosen(ANode);
          if target <> nil then Draw(target, S, ADepth + 1);
        end
        else
          DrawKids(ANode, S, ADepth);
      end;
      'svg', 'symbol':
        if (ANode.Name = 'svg') or (AUser <> nil) then
        begin
          Inherit(ANode, S);
          outer := S;
          Viewport(ANode, AUser, S, x, y, w, h);
          IntoBox(ANode, S, x, y, w, h);
          Cut(ANode, AUser, outer, S, x, y, w, h, ADepth);
          if ANode.Has('clip-path') or ANode.Has('mask') then
          begin
            b := Default(TBox);
            if Undo(S.M, outer.M) then
              for i := 0 to ANode.KidCount - 1 do
                BoxOf(ANode.Kids[i], nil, S, outer.M, False, ADepth + 1, b);
            Narrow(ANode, S, b, ADepth);
          end;
          DrawKids(ANode, S, ADepth);
        end;
      'path', 'rect', 'circle', 'ellipse', 'line', 'polyline', 'polygon':
      begin
        Inherit(ANode, S);
        if not S.Visible then Exit;
        p := PathOf(ANode, S);
        try
          if p.Count = 0 then Exit;
          b := p.Box();
          Narrow(ANode, S, b, ADepth);
          if S.StrokeFirst then
          begin
            Stroke();
            Fill();
          end
          else
          begin
            Fill();
            Stroke();
          end;
        finally
          p.Free;
        end;
      end;
    end;
  finally
    ANode.Busy := False;
    FHeld := held_;                   // the masks go with S
  end;
end;

procedure TSvg.Size(out AWidth, AHeight: Double);
var
  v: TNumbers;
begin
  v := NumbersOf(FRoot.Get('viewBox'));
  if (Length(v) <> 4) or not (v[2] > 0) or not (v[3] > 0) then
  begin
    v := nil;
    SetLength(v, 4);
    v[2] := 300;                         // what a browser takes when nothing is said
    v[3] := 150;
  end;
  AWidth := LengthOf(FRoot.Get('width', '100%'), v[2], 16, v[2]);
  AHeight := LengthOf(FRoot.Get('height', '100%'), v[3], 16, v[3]);
  if FRoot.Has('width') and not FRoot.Has('height') then AHeight := AWidth * v[3] / v[2];
  if FRoot.Has('height') and not FRoot.Has('width') then AWidth := AHeight * v[2] / v[3];
  if not (AWidth > 0) or not (AHeight > 0) then begin AWidth := v[2]; AHeight := v[3]; end;
end;

function TSvg.Paint(AWidth, AHeight: Integer): TPicturePixels;
var
  s: TState;
  w, h: Double;
  i: Int64;
  p: PWord;
  q: PByte;
  a: Integer;
  plainly: TFormatSettings;
begin
  FW := AWidth;
  FH := AHeight;
  Hold(Int64(FW) * FH * 8);
  SetLength(FPixels, Int64(FW) * FH * 4);
  SetLength(FCover, FW + 2);
  SetLength(FSteps, FW + 2);
  s := Default(TState);
  s.M := Unmoved;
  s := Plain(s);
  FTouched := Rect(FW, FH, 0, 0);
  Size(w, h);
  FWide := w;
  FHigh := h;
  { Without a viewBox, the file's own size is what fills the picture. With a point, whatever
    this machine writes between a number and its fraction. }
  if Length(NumbersOf(FRoot.Get('viewBox'))) <> 4 then
  begin
    plainly := DefaultFormatSettings;
    plainly.DecimalSeparator := '.';
    FRoot.Put('viewBox', Format('0 0 %.15g %.15g', [w, h], plainly));
  end;
  s.ViewW := AWidth;
  s.ViewH := AHeight;
  Draw(FRoot, s, 1);
  FMay(FWork);
  FWork := 0;
  Result := TPicturePixels.Create(0, 0);
  try
    Result.SetSize(FW, FH);
    p := @FPixels[0];
    q := @Result.Data[0];
    for i := 1 to Int64(FW) * FH do
    begin
      a := p[3];
      if a > 0 then
      begin
        q[0] := Min(255, (Int64(p[0]) * 255 + a div 2) div a);
        q[1] := Min(255, (Int64(p[1]) * 255 + a div 2) div a);
        q[2] := Min(255, (Int64(p[2]) * 255 + a div 2) div a);
      end;
      q[3] := (a + 128) div 257;
      Inc(p, 4);
      Inc(q, 4);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function ReadSvg(const ABytes: RawByteString; AWidth, AHeight: Double; AAsk: TPictureMay;
                 AMay: TSvgMay): TPicturePixels;
var
  s: TSvg;
  w, h: Double;
begin
  Result := nil;
  try
    s := TSvg.Create(ABytes, AMay);
    try
      s.Size(w, h);
      if AWidth <= 0 then
      begin
        if AHeight <= 0 then AHeight := h;
        AWidth := AHeight * w / h;
      end
      else if AHeight <= 0 then AHeight := AWidth * h / w;
      AWidth := Within(Int(AWidth + 0.5), 1, 1e9);
      AHeight := Within(Int(AHeight + 0.5), 1, 1e9);
      AAsk(Trunc(AWidth), Trunc(AHeight));
      Result := s.Paint(Trunc(AWidth), Trunc(AHeight));
    finally
      s.Free;
    end;
  except
    on ESvgDamaged do ;
  end;
end;

end.
