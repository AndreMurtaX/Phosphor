{******************************************************************************
  Phosphor BASIC -- charts (a GUI package under host/gui/libs)

  MIT License. Copyright (c) 2026 Andre Murta.

    chart@(parent@)                    chart_title@(c@, text$)
    chart_legend@(c@, on)              chart_axistitles@(c@, x$, y$)
    chart_series@(c@, kind$, title$)   kind$: "line" "bar" "area" "scatter" "pie"
    series_add@(s@, x, y)              series_addlabel@(s@, x, y, label$)
    series_color@(s@, color)           series_clear@(s@)
    series_count(s@)                   chart_draw@(c@, bm@)

  TAChart, which ships with Lazarus under the LCL's own licence, does the drawing.
  This decides what a program should not have to: the colours, bars that stand side
  by side, a pie without axes, labels under the points that have them.
******************************************************************************}
unit PhosphorChartLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, Types, Math, Controls, Graphics, FPCanvas,
  TADrawUtils, TADrawerCanvas, TAGeometry, TATextElements, TACustomSource, TASources, TAGraph, TACustomSeries, TASeries, TARadialSeries, TAChartUtils, TAChartAxisUtils, TATypes, TALegend, TAChartAxis,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorGuiCore, PhosphorBitmapLib;

procedure RegisterChartFuncs(Reg: TPhosphorRegistry);

implementation

const
  { Told apart side by side by readers who do not see every colour, in this order
    (checked for the three common deficiencies). $00BBGGRR. }
  Palette: array[0..7] of TColor =
    ($E07D25, $3072F4, $94B800, $00A6F2, $AC7FEE, $178A00, $E24C6A, $4746EC);
  HAS_NAMES = 1;            // the Tag of a series with a point that has a name (no pie)
  BARS_WIDTH = 70;          // of the room between two values, all bars together
  { Past this an axis cannot be computed in a Double without losing its marks. Typed:
    untyped it is an 80-bit number on Linux, and the Double nearest 1e100 is above it. }
  LARGEST: Double = 1e100;
  SMALLEST: Double = 1e-100;

type
  { What the program names again is what TAChart has, and more: the names are kept, so
    that a control says it is a TChart. }

  { A bar's width comes from the chart. TAChart takes it from the distance between two
    values of the same series, so two series with different ones had bars of different
    widths, and those of the wider one covered the other's. }
  TBarSeries = class(TASeries.TBarSeries)
  private
    FReach: Double;                       // half the room between two values
    FBeside, FPlace: Integer;             // how many share the room, and which it is
  public
    constructor Create(AOwner: TComponent); override;
    procedure Draw(ADrawer: IChartDrawer); override;
    function Extent: TDoubleRect; override;
  end;

  { Of the points that fall one after the other on one column of pixels, a line and an
    area draw four: the first, the lowest, the highest and the last. The picture is the
    same. And we send the line to the system in pieces: the time Windows takes for a wide
    one grows with the square of its points, and 20,000 took half a minute. }
  TLineSeries = class(TASeries.TLineSeries)
  public
    procedure Draw(ADrawer: IChartDrawer); override;
  end;

  { A slice of nothing has no name: it would lie on another's. }
  TPieSeries = class(TASeries.TPieSeries)
  private
    procedure NameOf(ASeries: TChartSeries; APointIndex, AXIndex, AYIndex: Integer;
                     var AText: String);
    function OnTheFirst(AIndex: Integer): Boolean;
  public
    constructor Create(AOwner: TComponent); override;
  end;

  { Half transparent, by our own hand: TAChart's way turns the whole picture black under
    gtk2, axes and all. }
  TAreaSeries = class(TASeries.TAreaSeries)
  private
    procedure DrawVeiled(ADrawer: IChartDrawer; const ACorners: array of TDoublePoint);
  public
    procedure Draw(ADrawer: IChartDrawer); override;
  end;

  TChart = class(TAGraph.TChart)
  private
    FMade: Integer;                       // series, those that are gone too
    FAxes: Boolean;
    FNames: TCustomChartSource;
    procedure ArrangeBars;
    { What depends on all the series at once: the bars, the names on the bottom axis,
      whether there are axes. Asked before every drawing and not at every change, since
      control_free takes a series away without coming here. }
    procedure Arrange;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Apart(ASender: TChartTextElement; const ABox: TRect; var APolygon: TPointArray);
    procedure Paint; override;
  end;

  { The charts there are. A form that is still open when the program halts is freed
    after TAChart's units are finalized, and a chart on it would then reach for a
    registry that has gone; this unit, finalized before them, frees the charts first. }
  TLiveCharts = class(TComponent)
  private
    FList: TFPList;
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Add(AChart: TChart);
  end;

  TSeriesColor = class(TChartSeries);     // to ask for what it keeps protected

  TChartKind = (ckLine, ckBar, ckArea, ckScatter, ckPie);

const
  KindNames: array[TChartKind] of String = ('line', 'bar', 'area', 'scatter', 'pie');
  Behind: array[TChartKind] of Integer = (3, 2, 1, 4, 0);

var
  GLive: TLiveCharts = nil;

// --- bars --------------------------------------------------------------------

constructor TBarSeries.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FReach := 0.5;
  FBeside := 1;
end;

function TBarSeries.Extent: TDoubleRect;
begin
  Result := Source.BasicExtent;
  if IsEmpty() then Exit;
  { Not Min(it, 0): with an integer beside it, the one for Singles is taken, and past
    3.4e38 a Single is infinite. }
  if Result.a.Y > 0 then Result.a.Y := 0;
  if Result.b.Y < 0 then Result.b.Y := 0;
  Result.a.X := Result.a.X - FReach;
  Result.b.X := Result.b.X + FReach;
end;

procedure TBarSeries.Draw(ADrawer: IChartDrawer);
var
  view: TDoubleRect;
  bar: TRect;
  i, wide, group, dealt, shared: Integer;
  x, y, scale, origin, slackX, slackY, room, left: Double;

  function RowOf(AY: Double): Integer;
  begin
    Result := FChart.GraphToImage(DoublePoint(view.a.X,
      EnsureRange(AY, view.a.Y - slackY, view.b.Y + slackY))).Y;
  end;

begin
  if IsEmpty() or not Active then Exit;
  view := FChart.CurrentExtent;
  { A little past what is seen, so that an edge out of sight is not drawn in it; and no
    further, since a place has to fit an Integer. }
  slackY := (view.b.Y - view.a.Y) / 10;
  { The bars that stand together are placed in whole pixels, as one: each the same number
    of them, and none on another's. Of the room there are BARS_WIDTH percent for them,
    but a white pixel is kept while there is one, and so is a pixel for each. Where not
    even that is there, the columns are dealt out in turn: a series has every so many of
    them, and shows in each the bars that fall nearest to it. }
  origin := FChart.GraphToImage(view.a).X;
  scale := Abs((FChart.GraphToImage(view.b).X - origin) / (view.b.X - view.a.X));
  slackX := FChart.ClipRect.Width / 10 + 10;
  room := EnsureRange(FReach * 2 * scale, 0.0, 1e8);
  group := Max(FBeside, Min(Round(room * BARS_WIDTH / 100), Floor(room) - 1));
  wide := group div FBeside;
  dealt := FChart.ClipRect.Width div FBeside;
  if (room >= FBeside) or (FBeside = 1) then dealt := 0;
  if wide <= 3 then shared := 0 else shared := 1;           // the edge between two
  for i := 0 to Count - 1 do
  begin
    x := Source[i]^.X;
    y := Source[i]^.Y;
    if IsNan(x) or IsNan(y) or (y = 0) then Continue;
    left := origin + (x - view.a.X) * scale;
    if dealt > 0 then
    begin
      if (left < FChart.ClipRect.Left) or (left > FChart.ClipRect.Right) then Continue;
      left := FChart.ClipRect.Left + FPlace +
              Min(dealt - 1, Trunc((left - FChart.ClipRect.Left) / FBeside)) * FBeside;
    end
    else left := Int(left - wide * FBeside / 2 + 0.5) + FPlace * wide;    // rounded once
    if (left + wide < FChart.ClipRect.Left - slackX) or
       (left > FChart.ClipRect.Right + slackX) then Continue;
    bar.Left := Round(Max(left, FChart.ClipRect.Left - slackX));
    bar.Right := Round(Min(left + wide, FChart.ClipRect.Right + slackX)) + shared;
    if y > 0 then begin bar.Top := RowOf(y); bar.Bottom := RowOf(0); end
    else begin bar.Top := RowOf(0); bar.Bottom := RowOf(y); end;
    if bar.Bottom = bar.Top then Dec(bar.Top);
    ADrawer.Pen := BarPen;
    ADrawer.Brush := BarBrush;
    if (shared = 0) or (bar.Bottom - bar.Top <= 3) then
      ADrawer.SetPenParams(psSolid, SeriesColor);           // no room for an edge
    ADrawer.Rectangle(bar.Left, bar.Top, bar.Right, bar.Bottom + 1);
  end;
end;

// --- long lines --------------------------------------------------------------

type
  TPointsToDraw = array of TDoublePoint;

{ The points of APoints that are worth drawing. Each of them is a number. }
function Thinned(const APoints: array of TDoublePoint; AChart: TAGraph.TChart): TPointsToDraw;
var
  i, first, low, high_, n, column, at: Integer;

  procedure Keep(AIndex: Integer);
  begin
    if AIndex <= at then Exit;
    Result[n] := APoints[AIndex];
    Inc(n);
    at := AIndex;
  end;

  procedure KeepRun(ALast: Integer);
  begin
    Keep(first);
    Keep(Min(low, high_));
    Keep(Max(low, high_));
    Keep(ALast);
  end;

begin
  Result := nil;
  SetLength(Result, Length(APoints));
  n := 0;
  at := -1;
  first := 0;
  low := 0;
  high_ := 0;
  column := 0;
  for i := 0 to High(APoints) do
  begin
    if (i = 0) or (AChart.GraphToImage(APoints[i]).X <> column) then
    begin
      if i > 0 then KeepRun(i - 1);
      column := AChart.GraphToImage(APoints[i]).X;
      first := i;
      low := i;
      high_ := i;
    end;
    if APoints[i].Y < APoints[low].Y then low := i;
    if APoints[i].Y > APoints[high_].Y then high_ := i;
  end;
  if Length(APoints) > 0 then KeepRun(High(APoints));
  SetLength(Result, n);
end;

function AllNumbers(const APoints: array of TDoublePoint): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(APoints) do
    if IsNan(APoints[i]) then Exit(False);
  Result := True;
end;

{ A line through APoints, in pieces the system draws at once. One that is not a number
  is a gap. }
procedure DrawInPieces(ADrawer: IChartDrawer; const APoints: array of TDoublePoint;
                       APen: TFPCustomPen; AChart: TAGraph.TChart);
const
  PIECE = 100;
var
  some: array of TPoint;
  a, b: TDoublePoint;
  i, n: Integer;
  start, till: TPoint;

  procedure Send;
  begin
    if n > 1 then ADrawer.Polyline(some, 0, n);
    n := 0;
  end;

begin
  ADrawer.SetBrushParams(bsClear, clTAColor);
  ADrawer.Pen := APen;
  n := 0;
  some := nil;
  SetLength(some, PIECE + 1);
  for i := 1 to High(APoints) do
  begin
    a := APoints[i - 1];
    b := APoints[i];
    { This leaves of the two what is in sight: the rest may not even fit an Integer. }
    if IsNan(a) or IsNan(b) or not LineIntersectsRect(a, b, AChart.CurrentExtent) then Continue;
    start := AChart.GraphToImage(a);
    till := AChart.GraphToImage(b);
    if start = till then Continue;
    if (n = 0) or (start <> some[n - 1]) then
    begin
      Send();
      some[0] := start;
      n := 1;
    end;
    some[n] := till;
    Inc(n);
    if n > PIECE then
    begin
      Send();
      some[0] := till;
      n := 1;
    end;
  end;
  Send();
end;

{ What the closed line AEdge has inside, in black. The system's own way with a polygon
  takes a time that grows with the square of its corners. Here each side changes, on every
  row it crosses, what is to the right of it. }
procedure FillInside(ACanvas: TCanvas; const AEdge: array of TDoublePoint; AWidth, AHeight: Integer;
                     AChart: TAGraph.TChart);
var
  turns: array of Boolean;
  view: TDoubleRect;
  zero: TPoint;
  scaleX, scaleY, x1, y1, x2, y2, slope: Double;
  i, row, col, from: Integer;
  inside: Boolean;

  procedure Swap(var A, B: Double);
  var
    c: Double;
  begin
    c := A;
    A := B;
    B := c;
  end;

  function RowOf(AY: Double): Integer;
  begin
    Result := Round(EnsureRange(AY, 0.0, Double(AHeight)));
  end;

begin
  turns := nil;
  SetLength(turns, (AWidth + 1) * AHeight);
  view := AChart.CurrentExtent;
  zero := AChart.GraphToImage(view.a);
  scaleX := (AChart.GraphToImage(view.b).X - zero.X) / (view.b.X - view.a.X);
  scaleY := (AChart.GraphToImage(view.b).Y - zero.Y) / (view.b.Y - view.a.Y);
  for i := 0 to High(AEdge) do
  begin
    x1 := zero.X + (AEdge[i].X - view.a.X) * scaleX;
    y1 := zero.Y + (AEdge[i].Y - view.a.Y) * scaleY;
    with AEdge[(i + 1) mod Length(AEdge)] do
    begin
      x2 := zero.X + (X - view.a.X) * scaleX;
      y2 := zero.Y + (Y - view.a.Y) * scaleY;
    end;
    if y1 > y2 then begin Swap(x1, x2); Swap(y1, y2); end;
    if RowOf(y1) = RowOf(y2) then Continue;
    slope := (x2 - x1) / (y2 - y1);
    for row := RowOf(y1) to RowOf(y2) - 1 do
    begin
      col := Round(EnsureRange(EnsureRange(x1 + (row - y1) * slope, Min(x1, x2), Max(x1, x2)),
                               0.0, Double(AWidth)));
      col := row * (AWidth + 1) + col;
      turns[col] := not turns[col];
    end;
  end;
  ACanvas.Brush.Color := clBlack;
  for row := 0 to AHeight - 1 do
  begin
    inside := False;
    from := 0;
    for col := 0 to AWidth do
      if turns[row * (AWidth + 1) + col] then
      begin
        if inside then ACanvas.FillRect(from, row, col, row + 1);
        inside := not inside;
        from := col;
      end;
  end;
end;

{ ACorners, closed, is what to draw when it is too much for the system; none is as
  TAChart draws it. }
procedure TAreaSeries.DrawVeiled(ADrawer: IChartDrawer; const ACorners: array of TDoublePoint);
const
  HALF = 127;
var
  there: IChartTCanvasDrawer;
  shape: TBitmap;
  pen: IChartDrawer;
  within: TRect;
begin
  within := FChart.ClipRect;
  if not Supports(ADrawer, IChartTCanvasDrawer, there) or (within.Right < 1) or (within.Bottom < 1) then
  begin
    inherited Draw(ADrawer);
    Exit;
  end;
  shape := TBitmap.Create;
  try
    shape.SetSize(within.Right + 1, within.Bottom + 1);
    shape.Canvas.Brush.Color := clWhite;
    shape.Canvas.FillRect(0, 0, shape.Width, shape.Height);
    pen := TCanvasDrawer.Create(shape.Canvas);
    pen.SetMonochromeColor(clBlack);
    if Length(ACorners) = 0 then inherited Draw(pen)
    else
    begin
      FillInside(shape.Canvas, ACorners, shape.Width, shape.Height, FChart);
      if AreaContourPen.Style <> psClear then DrawInPieces(pen, ACorners, AreaContourPen, FChart);
    end;
    pen := nil;
    DrawVeil(there.Canvas, shape, within, AreaBrush.Color, HALF);
  finally
    shape.Free;
  end;
end;

procedure TAreaSeries.Draw(ADrawer: IChartDrawer);
var
  all: TPointsToDraw;
  i, n: Integer;
begin
  if not Active then Exit;
  all := nil;
  if (Count >= 1000) and (ConnectType = ctLine) and (Source.YCount = 1) and
     not Marks.IsMarkLabelsVisible() then
  begin
    SetLength(all, Count);
    for i := 0 to High(all) do all[i] := DoublePoint(Source[i]^.X, Source[i]^.Y);
    if AllNumbers(all) then all := Thinned(all, FChart) else all := nil;
  end;
  if all <> nil then
  begin
    n := Length(all);
    SetLength(all, n + 3);                             // down to 0 at both ends, and back
    all[n] := DoublePoint(all[n - 1].X, 0);
    all[n + 1] := DoublePoint(all[0].X, 0);
    all[n + 2] := all[0];
  end;
  DrawVeiled(ADrawer, all);
end;

{ Without its line TAChart draws the marks, if there are any, and nothing else. }
procedure TLineSeries.Draw(ADrawer: IChartDrawer);
var
  all: TPointsToDraw;
  i: Integer;
begin
  if not Active or (Count < 2) or (LineType <> ltFromPrevious) or (LinePen.Color = clDefault) then
  begin
    inherited Draw(ADrawer);
    Exit;
  end;
  all := nil;
  SetLength(all, Count);
  for i := 0 to High(all) do all[i] := DoublePoint(Source[i]^.X, Source[i]^.Y);
  if AllNumbers(all) then all := Thinned(all, FChart);
  DrawInPieces(ADrawer, all, LinePen, FChart);
  if not ShowPoints and not Marks.IsMarkLabelsVisible() then Exit;
  FChart.DisableRedrawing();
  try
    LineType := ltNone;
    inherited Draw(ADrawer);
  finally
    LineType := ltFromPrevious;
    FChart.EnableRedrawing();
  end;
end;

// --- pies --------------------------------------------------------------------

constructor TPieSeries.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  OnGetMarkText := @NameOf;
end;

procedure TPieSeries.NameOf(ASeries: TChartSeries; APointIndex, AXIndex, AYIndex: Integer;
                            var AText: String);
begin
  if OnTheFirst(APointIndex) or (Source[APointIndex]^.Y = 0) then AText := '';
end;

{ Each name is kept off the one before it by TAChart. The last is also beside the first,
  which nothing looks at: this does. }
function TPieSeries.OnTheFirst(AIndex: Integer): Boolean;
var
  i: Integer;
  share, reach: Double;
begin
  Result := False;
  for i := AIndex + 1 to Count - 1 do if Source[i]^.Y <> 0 then Exit;
  i := 0;
  while (i < AIndex) and (Source[i]^.Y = 0) do Inc(i);
  if (i = AIndex) or not (Source.ValuesTotal > 0) then Exit;
  share := (Source[i]^.Y + Source[AIndex]^.Y) / Source.ValuesTotal;
  reach := Min(ParentChart.ClipRect.Width, ParentChart.ClipRect.Height) / 2.0;
  ParentChart.Drawer.Font := Marks.LabelFont;
  Result := share * Pi * reach < ParentChart.Drawer.TextExtent('Ag').Y;
end;

// --- what depends on every series ----------------------------------------------

constructor TChart.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FAxes := True;
end;

{ What a name on the bottom axis takes up, for the one beside it: a space each side. }
procedure TChart.Apart(ASender: TChartTextElement; const ABox: TRect; var APolygon: TPointArray);
var
  box: TRect;
begin
  box := ABox;
  box.Inflate(3, 0);
  APolygon := TesselateRect(box);
end;

procedure TChart.Paint;
begin
  Arrange();
  inherited Paint();
end;

procedure SortDoubles(var A: array of Double; L, R: Integer);
var
  i, j: Integer;
  mid, swap: Double;
begin
  while L < R do
  begin
    i := L;
    j := R;
    mid := A[(L + R) div 2];
    repeat
      while A[i] < mid do Inc(i);
      while A[j] > mid do Dec(j);
      if i <= j then
      begin
        swap := A[i];
        A[i] := A[j];
        A[j] := swap;
        Inc(i);
        Dec(j);
      end;
    until i > j;
    if j - L < R - i then begin SortDoubles(A, L, j); L := i; end
    else begin SortDoubles(A, i, R); R := j; end;
  end;
end;

{ The bars share the room between two values, side by side and all of one width. The
  room is the least distance between two values of any of them; values that are the same
  but for rounding (0.1 + 0.2 and 0.3) are one. }
procedure TChart.ArrangeBars;
var
  xs: array of Double;
  i, j, n, k, count: Integer;
  room: Double;
  b: TBarSeries;
begin
  n := 0;
  count := 0;
  for i := 0 to SeriesCount - 1 do
    if Series[i] is TBarSeries then
    begin
      Inc(n);
      Inc(count, TBarSeries(Series[i]).Count);
    end;
  if n = 0 then Exit;
  xs := nil;
  SetLength(xs, count);
  count := 0;
  for i := 0 to SeriesCount - 1 do
    if Series[i] is TBarSeries then
    begin
      b := TBarSeries(Series[i]);
      for j := 0 to b.Count - 1 do
        if not IsNan(b.Source[j]^.X) then
        begin
          xs[count] := b.Source[j]^.X;
          Inc(count);
        end;
    end;
  room := 0;
  if count > 1 then
  begin
    SortDoubles(xs, 0, count - 1);
    for i := 1 to count - 1 do
      if xs[i] - xs[i - 1] > (xs[count - 1] - xs[0]) * 1e-9 then
        if (room = 0) or (xs[i] - xs[i - 1] < room) then room := xs[i] - xs[i - 1];
  end;
  if room = 0 then room := 1;
  k := 0;
  for i := 0 to SeriesCount - 1 do
    if Series[i] is TBarSeries then
    begin
      b := TBarSeries(Series[i]);
      b.FBeside := n;
      b.FPlace := k;
      b.FReach := room / 2;
      Inc(k);
    end;
end;

procedure TChart.Arrange;
var
  i: Integer;
  axes: Boolean;
  names: TCustomChartSource;
  marks: TCustomChartAxisMarks;
begin
  DisableRedrawing();
  try
    ArrangeBars();
    axes := SeriesCount = 0;
    names := nil;
    for i := 0 to SeriesCount - 1 do
      if not (Series[i] is TPieSeries) then
      begin
        axes := True;
        if (names = nil) and (Series[i].Tag = HAS_NAMES) then
          names := TChartSeries(Series[i]).ListSource;
      end;
    // Only when the answer is a new one: a program may have hidden the axes itself.
    if axes <> FAxes then
    begin
      FAxes := axes;
      AxisVisible := axes;
    end;
    marks := TChartBasicAxis(BottomAxis).Marks;
    if (names <> FNames) or (marks.Source <> names) then
    begin
      FNames := names;
      marks.Source := names;
      if names <> nil then marks.Style := smsLabel else marks.Style := smsValue;
      { Numbers are apart as they are, and room for them would only take some away. }
      if names <> nil then marks.OnGetShape := @Apart else marks.OnGetShape := nil;
    end;
  finally
    EnableRedrawing();
  end;
end;

constructor TLiveCharts.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FList := TFPList.Create;
end;

destructor TLiveCharts.Destroy;
begin
  while FList.Count > 0 do TObject(FList.Last).Free;     // Notification takes it out
  inherited Destroy;
  FList.Free;
end;

procedure TLiveCharts.Add(AChart: TChart);
begin
  FList.Add(AChart);
  AChart.FreeNotification(Self);
end;

procedure TLiveCharts.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited Notification(AComponent, Operation);
  if Operation = opRemove then FList.Remove(AComponent);
end;

function Chart(AId: Int64; out C: TChart): Boolean;
var
  o: TComponent;
begin
  Result := GuiResolve(AId, TChart, o);
  if Result then C := TChart(o) else C := nil;
end;

function Series(AId: Int64; out S: TChartSeries): Boolean;
var
  o: TComponent;
begin
  Result := GuiResolve(AId, TChartSeries, o);
  if Result then S := TChartSeries(o) else S := nil;
end;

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

// --- the chart ---------------------------------------------------------------

{ The paper is white whatever the theme is, and so the ink is black: left to TAChart it is
  the theme's, which in a dark one is white. }
procedure BlackInk(C: TChart);

  procedure Axis(A: TChartAxis);
  begin
    TChartAxisMarks(TChartBasicAxis(A).Marks).LabelFont.Color := clBlack;
    A.Title.LabelFont.Color := clBlack;
    A.TickColor := clBlack;
    A.AxisPen.Color := clBlack;
  end;

begin
  C.Font.Color := clBlack;
  C.Title.Font.Color := clBlack;
  C.Title.Brush.Color := clWhite;
  C.Legend.Font.Color := clBlack;
  C.Legend.BackgroundBrush.Color := clWhite;
  Axis(C.LeftAxis);
  Axis(C.BottomAxis);
end;

function f_chart(const A: array of TValue; out E: TPhosphorError): TValue;
var
  parent: TComponent;
  c: TChart;
begin
  E := NoError();
  Result := ValHandle(0);
  if not GuiResolve(A[0].Hnd, TWinControl, parent) then Exit;
  c := TChart.Create(parent);
  c.Parent := TWinControl(parent);
  if GLive = nil then GLive := TLiveCharts.Create(nil);
  GLive.Add(c);
  c.BackColor := clWhite;
  c.Color := clWhite;
  BlackInk(c);
  c.Frame.Visible := False;
  c.LeftAxis.Grid.Color := $E0E0E0;
  c.LeftAxis.Grid.Style := psSolid;
  c.BottomAxis.Grid.Visible := False;
  c.Legend.Frame.Visible := False;
  c.Legend.Alignment := laBottomCenter;
  c.Legend.ColumnCount := 0;              // as many as fit
  TChartAxisMarks(TChartBasicAxis(c.LeftAxis).Marks).OverlapPolicy := opHideNeighbour;
  TChartAxisMarks(TChartBasicAxis(c.BottomAxis).Marks).OverlapPolicy := opHideNeighbour;
  Result := ValHandle(GuiRegister(c, False));
end;

function f_title(const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TChart;
begin
  E := NoError();
  Result := A[0];
  if not Chart(A[0].Hnd, c) then Exit;
  c.Title.Text.Text := A[1].Str;
  c.Title.Visible := A[1].Str <> '';
end;

function f_legend(const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TChart;
begin
  E := NoError();
  Result := A[0];
  if Chart(A[0].Hnd, c) then c.Legend.Visible := ArgOn(A[1]);
end;

function f_axistitles(const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TChart;
begin
  E := NoError();
  Result := A[0];
  if not Chart(A[0].Hnd, c) then Exit;
  c.BottomAxis.Title.Caption := A[1].Str;
  c.BottomAxis.Title.Visible := A[1].Str <> '';
  c.LeftAxis.Title.Caption := A[2].Str;
  c.LeftAxis.Title.Visible := A[2].Str <> '';
end;

// --- series ------------------------------------------------------------------

{ The first colour that no series has, so that one added in place of another does not
  take the colour of a third. }
function NextColor(C: TChart): TColor;
var
  i, k: Integer;
  free_: Boolean;
begin
  for k := 0 to High(Palette) do
  begin
    free_ := True;
    for i := 0 to C.SeriesCount - 1 do
      if TSeriesColor(C.Series[i]).GetSeriesColor() = Palette[k] then free_ := False;
    if free_ then Exit(Palette[k]);
  end;
  Result := Palette[C.SeriesCount mod Length(Palette)];
end;

procedure Paint(S: TChartSeries; AColor: TColor);
begin
  if S is TBarSeries then TBarSeries(S).SeriesColor := AColor
  else if S is TAreaSeries then
  begin
    TAreaSeries(S).SeriesColor := AColor;
    TAreaSeries(S).AreaContourPen.Color := AColor;
  end
  else if S is TLineSeries then
  begin
    TLineSeries(S).SeriesColor := AColor;
    TLineSeries(S).Pointer.Brush.Color := AColor;
    TLineSeries(S).Pointer.Pen.Color := AColor;
  end;
end;

function f_series(const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TChart;
  s: TChartSeries;
  k, kind: TChartKind;
  found: Boolean;
begin
  E := NoError();
  Result := ValHandle(0);
  if not Chart(A[0].Hnd, c) then Exit;
  found := False;
  kind := ckLine;
  for k := Low(TChartKind) to High(TChartKind) do
    if LowerCase(A[1].Str) = KindNames[k] then begin kind := k; found := True; end;
  if not found then
  begin
    E := MakeError(peRuntime, 'chart_series@: the kind is "line", "bar", "area", "scatter" or "pie"');
    Exit;
  end;
  case kind of
    ckBar:
    begin
      s := TBarSeries.Create(c);
      TBarSeries(s).BarPen.Color := clWhite;
    end;
    ckArea:
    begin
      s := TAreaSeries.Create(c);
      TAreaSeries(s).AreaLinesPen.Style := psClear;
      TAreaSeries(s).AreaContourPen.Width := 2;
      TAreaSeries(s).UseZeroLevel := True;
    end;
    ckPie:
    begin
      s := TPieSeries.Create(c);
      TPieSeries(s).EdgePen.Color := clWhite;
      TPieSeries(s).Marks.Style := smsCustom;
      TPieSeries(s).Marks.OverlapPolicy := opHideNeighbour;
      TPieSeries(s).Marks.Format := '%2:s %1:.0f%%';
      TPieSeries(s).Marks.LabelBrush.Style := bsClear;
      TPieSeries(s).Marks.Frame.Visible := False;
      TPieSeries(s).Marks.LabelFont.Color := clBlack;
      TPieSeries(s).Marks.LinkPen.Color := clBlack;
      TPieSeries(s).Legend.Multiplicity := lmPoint;
      TPieSeries(s).Legend.Format := '%2:s';
    end;
  else
    s := TLineSeries.Create(c);
    TLineSeries(s).LinePen.Width := 2;
    TLineSeries(s).Pointer.Style := psCircle;
    TLineSeries(s).Pointer.HorizSize := 4;
    TLineSeries(s).Pointer.VertSize := 4;
    TLineSeries(s).ShowPoints := kind = ckScatter;
    TLineSeries(s).ShowLines := kind = ckLine;
  end;
  s.Title := A[2].Str;
  { TAChart cuts a name at a '|', to give each half to one of two values of a point. }
  s.ListSource.LabelSeparator := #1;
  Paint(s, NextColor(c));
  { What is wide goes behind what is thin: areas, bars, lines, points. Each its own
    number, because TAChart's sort does not keep equals in order. }
  s.ZPosition := Behind[kind] * 1000000 + c.FMade;
  Inc(c.FMade);
  c.AddSeries(s);
  Result := ValHandle(GuiRegister(s, False));
end;

{ A line of one point is a point. }
procedure MarkLone(S: TChartSeries);
begin
  if (S is TLineSeries) and TLineSeries(S).ShowLines and (S.Count in [1, 2]) then
    TLineSeries(S).ShowPoints := S.Count = 1;
end;

{ The slices go round the eight colours, and from the ninth on leave out the first: a
  last slice of that colour would lie beside the first one. }
function SliceColor(AIndex: Integer): TColor;
begin
  if AIndex < Length(Palette) then Result := Palette[AIndex]
  else Result := Palette[1 + (AIndex - Length(Palette)) mod High(Palette)];
end;

function f_add(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TChartSeries;
  x, y: Double;
  text, me: String;
  color: TColor;
begin
  E := NoError();
  Result := A[0];
  if not Series(A[0].Hnd, s) then Exit;
  x := AsDouble(A[1]);
  y := AsDouble(A[2]);
  text := '';
  me := 'series_add@: ';
  if Length(A) > 3 then begin text := A[3].Str; me := 'series_addlabel@: '; end;
  if (Abs(x) > LARGEST) or (Abs(y) > LARGEST) then
  begin
    E := MakeError(peRuntime, me + 'a chart takes numbers up to 1e100');
    Exit;
  end;
  { Beside anything a chart can show, this is nothing; and its inverse, which the axes
    ask for, is more than a Double holds. }
  if Abs(x) < SMALLEST then x := 0;
  if Abs(y) < SMALLEST then y := 0;
  if s is TPieSeries then
  begin
    if y < 0 then
    begin
      E := MakeError(peRuntime, me + 'a slice of a pie cannot be negative');
      Exit;
    end;
    // Tag: the colour the program chose, plus one; 0 while it has chosen none.
    if s.Tag > 0 then color := TColor(s.Tag - 1)
    else color := SliceColor(s.Count);
    s.AddXY(x, y, text, color);
    Exit;
  end;
  s.AddXY(x, y, text);
  if text <> '' then s.Tag := HAS_NAMES;
  MarkLone(s);
end;

function f_color(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TChartSeries;
  c: TColor;
begin
  E := NoError();
  Result := A[0];
  if not Series(A[0].Hnd, s) then Exit;
  c := ColorToRGB(TColor(ArgI32(A[1])));
  if s is TPieSeries then s.Tag := PtrInt(c) + 1 else Paint(s, c);
end;

function f_clear(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TChartSeries;
begin
  E := NoError();
  Result := A[0];
  if not Series(A[0].Hnd, s) then Exit;
  if not (s is TPieSeries) then s.Tag := 0;
  s.Clear;
end;

function f_count(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TChartSeries;
begin
  E := NoError();
  Result := ValInt(0);
  if Series(A[0].Hnd, s) then Result := ValInt(s.Count);
end;

procedure CleanTools(ACanvas: TCanvas);
var
  pen: TPen;
  brush: TBrush;
  font: TFont;
begin
  pen := TPen.Create;
  brush := TBrush.Create;
  font := TFont.Create;
  try
    {$IFDEF DARWIN}
    { Its LCL sets how a line ends only for a pen thicker than 1, and it stays so for the
      thin ones after it. One line nobody sees, outside, with flat ends. }
    ACanvas.Pen.Assign(pen);
    ACanvas.Pen.EndCap := pecFlat;
    ACanvas.Pen.Width := 2;
    ACanvas.Line(-20, -20, -10, -20);
    {$ENDIF}
    ACanvas.Pen.Assign(pen);
    ACanvas.Brush.Assign(brush);
    ACanvas.Font.Assign(font);
  finally
    pen.Free;
    brush.Free;
    font.Free;
  end;
end;

{ At the bitmap's size, whatever size the control has: a report saves a chart that no
  window ever showed. }
function f_draw(const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TChart;
  o: TObject;
  b: TBitmap;
  pen: TPen;
  brush: TBrush;
  font: TFont;
begin
  E := NoError();
  Result := A[0];
  if not Chart(A[0].Hnd, c) then Exit;
  if not GuiResolveObj(A[1].Hnd, TBitmap, o) then Exit;
  b := TBitmap(o);
  if not BitmapDrawable(b) then Exit;
  if (b.Width < 1) or (b.Height < 1) then Exit;
  c.Arrange();
  { The bitmap's pen, brush and font are the program's: the chart draws with new ones, and
    they are put back. TAChart does neither. }
  pen := TPen.Create;
  brush := TBrush.Create;
  font := TFont.Create;
  try
    pen.Assign(b.Canvas.Pen);
    brush.Assign(b.Canvas.Brush);
    font.Assign(b.Canvas.Font);
    CleanTools(b.Canvas);
    c.PaintOnAuxCanvas(b.Canvas, Types.Rect(0, 0, b.Width, b.Height));
  finally
    b.Canvas.Pen.Assign(pen);
    b.Canvas.Brush.Assign(brush);
    b.Canvas.Font.Assign(font);
    pen.Free;
    brush.Free;
    font.Free;
  end;
end;

procedure RegisterChartFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('chart@:@', @f_chart);
  Reg.Add('chart_title@:@$', @f_title);
  Reg.Add('chart_legend@:@n', @f_legend);
  Reg.Add('chart_legend@:@?', @f_legend);
  Reg.Add('chart_axistitles@:@$$', @f_axistitles);
  Reg.Add('chart_series@:@$$', @f_series);
  Reg.Add('chart_draw@:@@', @f_draw);
  Reg.Add('series_add@:@nn', @f_add);
  Reg.Add('series_addlabel@:@nn$', @f_add);
  Reg.Add('series_color@:@n', @f_color);
  Reg.Add('series_clear@:@', @f_clear);
  Reg.Add('series_count:@', @f_count);
end;

finalization
  FreeAndNil(GLive);

end.
