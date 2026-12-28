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
  SysUtils, Classes, Types, Math, Controls, Graphics,
  TAGraph, TACustomSeries, TASeries, TARadialSeries, TAChartUtils, TAChartAxisUtils, TATypes, TALegend,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorGuiCore, PhosphorBitmapLib;

procedure RegisterChartFuncs(Reg: TPhosphorRegistry);

implementation

const
  { Told apart side by side by readers who do not see every colour, in this order
    (checked for the three common deficiencies). $00BBGGRR. }
  Palette: array[0..7] of TColor =
    ($E07D25, $3072F4, $94B800, $00A6F2, $AC7FEE, $178A00, $E24C6A, $4746EC);
  BARS_WIDTH = 70;          // of the room between two values, all bars together
  { Past this an axis cannot be computed in a Double without losing its marks. Typed:
    untyped it is an 80-bit number on Linux, and the Double nearest 1e100 is above it. }
  LARGEST: Double = 1e100;

type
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

  TChartKind = (ckLine, ckBar, ckArea, ckScatter, ckPie);

const
  KindNames: array[TChartKind] of String = ('line', 'bar', 'area', 'scatter', 'pie');
  Behind: array[TChartKind] of Integer = (3, 2, 1, 4, 0);

var
  GLive: TLiveCharts = nil;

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
  c.Frame.Visible := False;
  c.LeftAxis.Grid.Color := $E0E0E0;
  c.LeftAxis.Grid.Style := psSolid;
  c.BottomAxis.Grid.Visible := False;
  c.Legend.Frame.Visible := False;
  c.Legend.Alignment := laBottomCenter;
  c.Legend.ColumnCount := 4;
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

// The bars of one chart share the room between two values, side by side.
procedure ArrangeBars(C: TChart);
var
  i, n, k: Integer;
begin
  n := 0;
  for i := 0 to C.SeriesCount - 1 do
    if C.Series[i] is TBarSeries then Inc(n);
  k := 0;
  for i := 0 to C.SeriesCount - 1 do
    if C.Series[i] is TBarSeries then
    begin
      TBarSeries(C.Series[i]).BarWidthPercent := Max(1, BARS_WIDTH div n);
      TBarSeries(C.Series[i]).BarOffsetPercent := Round((k - (n - 1) / 2) * BARS_WIDTH / n);
      Inc(k);
    end;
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
  i: Integer;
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
      TAreaSeries(s).Transparency := 128;
    end;
    ckPie:
    begin
      s := TPieSeries.Create(c);
      TPieSeries(s).EdgePen.Color := clWhite;
      TPieSeries(s).Marks.Style := smsCustom;
      TPieSeries(s).Marks.Format := '%2:s %1:.0f%%';
      TPieSeries(s).Marks.LabelBrush.Style := bsClear;
      TPieSeries(s).Marks.Frame.Visible := False;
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
  Paint(s, Palette[c.SeriesCount mod Length(Palette)]);
  { What is wide goes behind what is thin: areas, bars, lines, points. Each its own
    number, because TAChart's sort does not keep equals in order. }
  s.ZPosition := Behind[kind] * 1000000 + c.SeriesCount;
  c.AddSeries(s);
  ArrangeBars(c);
  // Axes mean nothing to a pie on its own.
  found := False;
  for i := 0 to c.SeriesCount - 1 do
    if not (c.Series[i] is TPieSeries) then found := True;
  c.AxisVisible := found;
  Result := ValHandle(GuiRegister(s, False));
end;

{ The bottom axis shows the labels of the points when there are any, and numbers when
  there are none. One series names them: the first that has a label. }
procedure LabelAxis(S: TChartSeries; AHas: Boolean);
var
  c: TChart;
  marks: TCustomChartAxisMarks;
begin
  c := S.ParentChart as TChart;
  if (c = nil) or (S is TPieSeries) then Exit;
  marks := TChartBasicAxis(c.BottomAxis).Marks;
  if AHas and (marks.Source = nil) then
  begin
    marks.Source := S.ListSource;
    marks.Style := smsLabel;
  end
  else if (not AHas) and (marks.Source = S.ListSource) then
  begin
    marks.Source := nil;
    marks.Style := smsValue;
  end;
end;

function f_add(const A: array of TValue; out E: TPhosphorError): TValue;
var
  s: TChartSeries;
  x, y: Double;
  text: String;
  color: TColor;
begin
  E := NoError();
  Result := A[0];
  if not Series(A[0].Hnd, s) then Exit;
  x := AsDouble(A[1]);
  y := AsDouble(A[2]);
  text := '';
  if Length(A) > 3 then text := A[3].Str;
  if (Abs(x) > LARGEST) or (Abs(y) > LARGEST) then
  begin
    E := MakeError(peRuntime, 'series_add@: a chart takes numbers up to 1e100');
    Exit;
  end;
  if s is TPieSeries then
  begin
    if y < 0 then
    begin
      E := MakeError(peRuntime, 'series_add@: a slice of a pie cannot be negative');
      Exit;
    end;
    // Tag: the colour the program chose, plus one; 0 while it has chosen none.
    if s.Tag > 0 then color := TColor(s.Tag - 1)
    else color := Palette[s.Count mod Length(Palette)];
    s.AddXY(x, y, text, color);
    Exit;
  end;
  s.AddXY(x, y, text);
  if text <> '' then LabelAxis(s, True);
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
  LabelAxis(s, False);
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

{ At the bitmap's size, whatever size the control has: a report saves a chart that no
  window ever showed. }
function f_draw(const A: array of TValue; out E: TPhosphorError): TValue;
var
  c: TChart;
  o: TObject;
  b: TBitmap;
begin
  E := NoError();
  Result := A[0];
  if not Chart(A[0].Hnd, c) then Exit;
  if not GuiResolveObj(A[1].Hnd, TBitmap, o) then Exit;
  b := TBitmap(o);
  if not BitmapDrawable(b) then Exit;
  if (b.Width < 1) or (b.Height < 1) then Exit;
  c.PaintOnAuxCanvas(b.Canvas, Types.Rect(0, 0, b.Width, b.Height));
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
