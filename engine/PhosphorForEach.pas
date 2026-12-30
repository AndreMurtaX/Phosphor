{******************************************************************************
  Phosphor BASIC -- what FOR EACH walks

  MIT License. Copyright (c) 2026 Andre Murta.

  `for each x in c@` walks the items there were when it began. The compiler calls
  ForEachItems once, then ForEachCount and ForEachItem.

  THREE FUNCTIONS OF THE REGISTRY WHOSE NAMES NO PROGRAM CAN WRITE. They were
  each_items$, each_count and each_item for a day, and a program with an each_count
  of its own got a loop that made one pass, or none, and said nothing: a program's
  function is found before the library's.

  THE ITEMS ARE COPIED INTO A STRING, not into an array with a handle. A handle
  lives until something frees it, and a loop is left in ways no code after it sees:
  `return`, `goto`, an error with a handler elsewhere. A string is counted, so the
  copy goes when the variable that holds it does, whichever way the loop ended.

  The string: a count, then one 16-byte entry per item, then the text of the items
  that are strings. A .pbc can hand ForEachItem any string at all, so every number
  read out of one is checked against its length.
******************************************************************************}
unit PhosphorForEach;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorHandles,
  PhosphorBudget, PhosphorArrayLib, PhosphorDictLib, PhosphorStrListLib;

const
  ForEachItems = '#each_items$';
  ForEachCount = '#each_count';
  ForEachItem  = '#each_item';

procedure RegisterForEach(Reg: TPhosphorRegistry);

implementation

type
  { What: 0 a Double, 1 an int, 2 a handle, 3 a handle of 0 with what the call that
    failed left in Int (PhosphorGameLib, Nothing), 4 a boolean, 0 or 1; -1 - length for a string, whose Bits is
    then where its text starts, counted from the string's first byte. }
  TEntry = record
    What: Int64;
    Bits: Int64;
  end;

const
  HeadSize = SizeOf(Int64);
  EntrySize = SizeOf(TEntry);

function EntryOf(const V: TValue): TEntry;
begin
  Result.Bits := 0;
  case V.Kind of
    vkInt:    begin Result.What := 1; Result.Bits := V.Int; end;
    vkHandle:
      if (V.Hnd = 0) and (V.Int <> 0) then begin Result.What := 3; Result.Bits := V.Int; end
      else begin Result.What := 2; Result.Bits := V.Hnd; end;
    vkString: Result.What := -1 - Int64(Length(V.Str));
    vkBool:   begin Result.What := 4; Result.Bits := Ord(V.Bl); end;
  else
    Result.What := 0;
    Move(V.Num, Result.Bits, SizeOf(V.Num));
  end;
end;

function t_each_items(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  o: TObject;
  n, i, size, at: Int64;
  s, text: String;
  e: TEntry;

  function Item(AIndex: Int64): TValue;
  begin
    if o is TPhosphorArray then Result := TPhosphorArray(o).Data[AIndex]
    else if o is TPhosphorDict then Result := ValStr(TPhosphorDict(o).Keys[AIndex])
    else Result := ValStr(TPhosphorStringList(o).Items[AIndex]);
  end;

begin
  Result := ValStr('');
  o := nil;
  if (Args[0].Kind = vkHandle) and IsHandle(Args[0].Hnd) then o := HandleObj(Args[0].Hnd);
  if o is TPhosphorArray then n := TPhosphorArray(o).TotalSize()
  else if o is TPhosphorDict then n := TPhosphorDict(o).Count
  else if o is TPhosphorStringList then n := TPhosphorStringList(o).Count
  else
  begin
    if (Args[0].Kind = vkHandle) and (o = nil) then
      Err := MakeError(peRuntime, '''for each'' has nothing to walk: this handle was freed, or never set')
    else
      Err := MakeError(peRuntime, '''for each'' walks an array, a string list or a dictionary');
    Exit;
  end;
  Err := NoError();
  if not BudgetLinearOk('for each', n, BudgetMilliItem, Err) then Exit;
  size := HeadSize + n * EntrySize;
  for i := 0 to n - 1 do
    size := size + Length(Item(i).Str);
  if not BudgetAllows(size) then
  begin
    Err := BudgetRefusal('for each');
    Exit;
  end;
  s := '';
  SetLength(s, size);
  Move(n, s[1], HeadSize);
  at := HeadSize + n * EntrySize;
  for i := 0 to n - 1 do
  begin
    e := EntryOf(Item(i));
    if e.What < 0 then
    begin
      e.Bits := at;
      text := Item(i).Str;
      if text <> '' then Move(text[1], s[at + 1], Length(text));
      at := at + Length(text);
    end;
    Move(e, s[HeadSize + i * EntrySize + 1], EntrySize);
  end;
  Result := ValStr(s);
end;

// How many items S holds; -1 when it is not something ForEachItems made.
function CountIn(const S: String): Int64;
begin
  Result := -1;
  if Length(S) < HeadSize then Exit;
  Move(S[1], Result, HeadSize);
  if (Result < 0) or (Result > (Length(S) - HeadSize) div EntrySize) then Result := -1;
end;

function NotItems: TPhosphorError;
begin
  Result := MakeError(peRuntime, 'corrupt bytecode: ''for each'' was given something else to walk');
end;

function t_each_count(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  n: Int64;
begin
  Err := NoError();
  n := CountIn(Args[0].Str);
  if n < 0 then
  begin
    Err := NotItems();
    n := 0;
  end;
  Result := ValInt(n);
end;

function t_each_item(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  n, i, len: Int64;
  e: TEntry;
  d: Double;
begin
  Result := ValInt(0);
  Err := NoError();
  n := CountIn(Args[0].Str);
  i := ArgI64(Args[1]);
  if (i < 1) or (i > n) then begin Err := NotItems(); Exit; end;
  Move(Args[0].Str[HeadSize + (i - 1) * EntrySize + 1], e, EntrySize);
  case e.What of
    0:
    begin
      Move(e.Bits, d, SizeOf(d));
      if IsFiniteD(d) then Result := ValDouble(d) else Err := NotItems();
    end;
    1: Result := ValInt(e.Bits);
    2: Result := ValHandle(e.Bits);
    3: begin Result := ValHandle(0); Result.Int := e.Bits; end;
    4: if (e.Bits = 0) or (e.Bits = 1) then Result := ValBool(e.Bits = 1) else Err := NotItems();
  else
    // Compared by subtraction: a forged length near the end of the range cannot wrap.
    if e.What > 4 then begin Err := NotItems(); Exit; end;
    len := -1 - e.What;
    if (e.Bits < 0) or (e.Bits > Length(Args[0].Str)) or (len > Length(Args[0].Str) - e.Bits) then
    begin
      Err := NotItems();
      Exit;
    end;
    if BudgetLinearOk('for each', len, BudgetMilliBlock, Err) then
      Result := ValStr(Copy(Args[0].Str, e.Bits + 1, len));
  end;
end;

// t_each_item in place, for all but a string: (items, index) -> the item.
function d_each_item(ABase: PPhosphorValue; ACount: Integer): Boolean;
var
  n, i: Int64;
  e: TEntry;
  d: Double;
begin
  Result := False;
  if (ABase^.Kind <> vkString) or (ABase[ACount - 1].Kind <> vkInt) then Exit;
  n := CountIn(ABase^.Str);
  i := ABase[1].Int;
  if (i < 1) or (i > n) then Exit;
  Move(ABase^.Str[HeadSize + (i - 1) * EntrySize + 1], e, EntrySize);
  case e.What of
    0:
    begin
      Move(e.Bits, d, SizeOf(d));
      if not IsFiniteD(d) then Exit;
      ABase^.Str := '';
      ABase^.Kind := vkDouble;
      ABase^.Num := d;
    end;
    1: begin ABase^.Str := ''; ABase^.Kind := vkInt; ABase^.Int := e.Bits; end;
    2: begin ABase^.Str := ''; ABase^.Kind := vkHandle; ABase^.Hnd := e.Bits; end;
    4:
    begin
      if (e.Bits <> 0) and (e.Bits <> 1) then Exit;
      ABase^.Str := '';
      ABase^.Kind := vkBool;
      ABase^.Bl := e.Bits = 1;
    end;
  else
    Exit;
  end;
  Result := True;
end;

procedure RegisterForEach(Reg: TPhosphorRegistry);
begin
  Reg.Add(ForEachItems + ':@', @t_each_items);
  // What is not a handle gets the sentence that says what FOR EACH walks.
  Reg.Add(ForEachItems + ':n', @t_each_items);
  Reg.Add(ForEachItems + ':$', @t_each_items);
  Reg.Add(ForEachItems + ':?', @t_each_items);
  Reg.Add(ForEachCount + ':$', @t_each_count);
  Reg.Add(ForEachItem + ':$n', @t_each_item);
  Reg.AddDirect(ForEachItem + ':$n', @d_each_item);
end;

end.
