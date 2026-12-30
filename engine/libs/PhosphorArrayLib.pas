{******************************************************************************
  Phosphor BASIC -- array library (a function package under engine/libs)

  MIT License. Copyright (c) 2026 Andre Murta.

  Registers the array functions through the ':' registry. Arrays are handle
  objects (TPhosphorArray, minted into the core PhosphorHandles registry):
  dim@/sdim@/pdim@/idim@/bdim@ create one and return a handle; narr_*/sarr_*/parr_*/
  iarr_*/barr_* and the
  bracket-sugar arr_get/arr_set@ read and write elements. Element get/set is
  kind-agnostic (one implementation each, registered under every typed name),
  because the array already knows its own element kind. All errors are RETURNED,
  never raised (decisions.md).

  Like Plan9Basic's engine/Libs packages, this integrates with the engine only
  through the registry; the engine registers it in TPhosphorEngine.Create.
******************************************************************************}
unit PhosphorArrayLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorHandles,
  PhosphorBudget;

type
  { An N-dimensional, 1-based array of TValue whose element kind is numeric,
    string, pointer (a handle), integer or boolean. }
  TPhosphorArray = class
  public
    Kind: TArrayKind;
    Dims: array of Int64;
    { Row-major, flat. A list that grew has SPARE cells at the end, whose content
      means nothing: the count is TotalSize, never Length(Data). }
    Data: array of TValue;
    constructor Create(AKind: TArrayKind; const ADims: array of Int64);
    function TotalSize: Int64;
    function TypeName: String;
    function FlatIndex(const AIdx: array of Int64; out AFlat: Int64): TPhosphorError;
    { One-dimensional only, and the position is the caller's to check (0-based).
      RoomCost is the bytes one more element would allocate, 0 while there is a
      spare cell: what the caller asks the budget for before InsertAt. }
    function RoomCost: Int64;
    procedure InsertAt(AZero: Int64; const AVal: TValue);
    procedure DeleteAt(AZero: Int64);
    procedure Clear;
  end;

const
  { What `swap` of two elements compiles to; no program can write the name. }
  ArraySwap = '#arr_swap@';

procedure RegisterArrayFuncs(Reg: TPhosphorRegistry);

implementation

constructor TPhosphorArray.Create(AKind: TArrayKind; const ADims: array of Int64);
var
  i: Integer;
  n: SizeInt;
  total: Int64;
  def: TValue;
begin
  inherited Create();
  Kind := AKind;
  SetLength(Dims, Length(ADims));
  total := 1;
  for i := 0 to High(ADims) do
  begin
    Dims[i] := ADims[i];
    total := total * ADims[i];
  end;
  case AKind of
    akString:  def := ValStr('');
    akPointer: def := ValHandle(0);
    akInteger: def := ValInt(0);
    akBoolean: def := ValBool(False);
  else
    def := ValDouble(0);
  end;
  SetLength(Data, total);
  // SizeInt, not Integer, for the same reason ArgI32/ArgI64 exist: High(Data) is a
  // SizeInt, and an Integer counter would wrap negative past 2^31 elements and fill
  // BACKWARDS out of the block. DoDim's byte-size guard means reaching that needs an
  // allocation of 2^31 * SizeOf(TValue) = 103 GB that actually SUCCEEDED, so this is
  // not reachable on any machine here and is written as hardening, not as a fix for
  // something observed -- but a narrowed loop counter over a heap block is the same
  // defect class as the one below, and it costs nothing to not have it.
  for n := 0 to High(Data) do
    Data[n] := def;
end;

function TPhosphorArray.TotalSize: Int64;
var i: Integer;
begin
  Result := 1;
  for i := 0 to High(Dims) do
    Result := Result * Dims[i];
end;

function TPhosphorArray.TypeName: String;
begin
  case Kind of
    akString:  Result := 'string';
    akPointer: Result := 'pointer';
    akInteger: Result := 'integer';
    akBoolean: Result := 'boolean';
  else
    Result := 'numeric';
  end;
end;

function TPhosphorArray.FlatIndex(const AIdx: array of Int64; out AFlat: Int64): TPhosphorError;
var
  d: Integer;
begin
  AFlat := 0;
  if Length(AIdx) <> Length(Dims) then
    Exit(MakeError(peRuntime, Format('array has %d dimensions, got %d indices',
      [Length(Dims), Length(AIdx)])));
  for d := 0 to High(Dims) do
  begin
    if (AIdx[d] < 1) or (AIdx[d] > Dims[d]) then
      Exit(MakeError(peRuntime, Format('index %d out of bounds 1..%d on dimension %d',
        [AIdx[d], Dims[d], d + 1])));
    AFlat := AFlat * Dims[d] + (AIdx[d] - 1);
  end;
  Result := NoError();
end;

{ The cells move as raw bytes, so no string's reference count is touched: the gap an
  insertion leaves, and the cell a removal leaves at the end, are zeroed rather than
  released, because the reference that was there is now one cell away. }
procedure TPhosphorArray.InsertAt(AZero: Int64; const AVal: TValue);
var
  n: Int64;
begin
  n := Dims[0];
  SetLength(Data, Length(Data) + RoomCost() div SizeOf(TValue));
  if AZero < n then
  begin
    Finalize(Data[n]);
    Move(Data[AZero], Data[AZero + 1], (n - AZero) * SizeOf(TValue));
    FillChar(Data[AZero], SizeOf(TValue), 0);
  end;
  Data[AZero] := AVal;
  Dims[0] := n + 1;
end;

function TPhosphorArray.RoomCost: Int64;
begin
  Result := 0;
  if Dims[0] = Length(Data) then Result := (Dims[0] div 2 + 8) * SizeOf(TValue);
end;

procedure TPhosphorArray.DeleteAt(AZero: Int64);
var
  last: Int64;
begin
  last := Dims[0] - 1;
  Finalize(Data[AZero]);
  if AZero < last then
    Move(Data[AZero + 1], Data[AZero], (last - AZero) * SizeOf(TValue));
  FillChar(Data[last], SizeOf(TValue), 0);
  Dims[0] := last;
end;

procedure TPhosphorArray.Clear;
begin
  SetLength(Data, 0);
  Dims[0] := 0;
end;

// --- library functions ------------------------------------------------------
function GetArr(const V: TValue; out A: TPhosphorArray; out Err: TPhosphorError): Boolean;
begin
  A := nil;
  if (V.Kind <> vkHandle) or (not IsHandle(V.Hnd)) or (not (HandleObj(V.Hnd) is TPhosphorArray)) then
  begin
    Err := MakeError(peRuntime, 'not a valid array handle');
    Exit(False);
  end;
  A := TPhosphorArray(HandleObj(V.Hnd));
  Err := NoError();
  Result := True;
end;

function DoDim(AKind: TArrayKind; const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  dims: array of Int64;
  i: Integer;
  total, bytes: Int64;
begin
  Err := NoError();
  Result := ValHandle(0);
  if Length(Args) = 0 then
  begin
    // dim@(): a list with nothing in it yet, for arr_push@ to fill.
    SetLength(dims, 1);
    dims[0] := 0;
    Exit(ValHandle(RegisterHandle(TPhosphorArray.Create(AKind, dims))));
  end;
  SetLength(dims, Length(Args));
  total := 1;
  for i := 0 to High(Args) do
  begin
    // ArgI64, not ArgI32: a dimension is declared Int64, and silently CAPPING a
    // dimension at 2^31-1 would make ubound report a size the caller never asked
    // for. Too large is rejected below, not quietly shrunk.
    dims[i] := ArgI64(Args[i]);
    if dims[i] < 1 then
    begin
      Err := MakeError(peRuntime, 'array dimension must be >= 1');
      Exit;
    end;
    // The product decides how many slots are ALLOCATED while each dimension decides
    // what ubound REPORTS. If the product wraps, the two disagree and every index in
    // the gap writes outside the allocation -- so the multiplication is checked.
    if not TryMulI64(total, dims[i], total) then
    begin
      Err := MakeError(peIntOverflow,
        'array is too large: the dimensions multiply out beyond the integer range');
      Exit;
    end;
  end;
  // AND THE SAME CHECK ON THE BYTE SIZE, because a count that fits in an Int64 is
  // not a size that fits in memory. SetLength(Data, total) allocates total *
  // SizeOf(TValue) bytes -- 48 here, not 1 -- and FPC's dynamic-array allocator
  // computes that product WITHOUT checking it. dim@(2^30, 2^30) passed the loop
  // above (2^60 elements is a perfectly good Int64) and then asked for 2^60 * 48
  // bytes = 3 * 2^64, which is exactly ZERO modulo 2^64: SetLength returned a
  // near-empty block while the array header went on claiming 2^60 elements, and the
  // fill loop directly beneath it wrote straight off the end. The process died with
  // STATUS_HEAP_CORRUPTION (0xC0000374) and not one byte of output. Nothing upstream
  // could have saved it -- a wild write is not a Pascal exception, so neither the
  // VM's try/except around library calls nor the program's own `on error goto` ever
  // saw it; a one-line program took the host process down with it.
  //
  // The ceiling is deliberately the representable range and not a policy about how
  // much memory is reasonable: a size that passes here but cannot be had still fails
  // the honest way, with SetLength raising EOutOfMemory and the VM's net reporting
  // the catchable "Out of memory" that dim@(10^12) has always given.
  if not TryMulI64(total, SizeOf(TValue), bytes) then
  begin
    Err := MakeError(peIntOverflow, Format(
      'array is too large: %d elements of %d bytes each is past the %d-byte limit',
      [total, SizeOf(TValue), High(Int64)]));
    Exit;
  end;
  // AND THE BUDGET, for the sizes that DO fit. The two checks above are about
  // representability -- they refuse only what cannot be addressed at all. A
  // dim@(50000000) is perfectly representable, allocates 2.4 GB and spends
  // seconds filling it with the default value, inside ONE opCall that no ceiling
  // in the VM can see. RULE 1: the element count is derivable from the arguments
  // right here, so ask before allocating rather than after.
  //
  // ONE UNIT IS ONE BYTE, HERE AS EVERYWHERE. The first version charged the
  // ELEMENT count while string$ and buffer_new@ charged BYTES, so under one and
  // the same ceiling buffer_new@(1073741824) was refused and dim@(255000000) --
  // which commits 12.2 GB, forty-eight bytes an element -- was allowed. A unit
  // that means a different amount of work in each library is not a ceiling, it
  // is four ceilings; the multiplication is what makes it one.
  // (`bytes` is the CHECKED product from the guard immediately above, not a
  // fresh multiplication that could wrap on its own.)
  if not BudgetAllows(bytes) then
  begin
    Err := BudgetRefusal('dim@');
    Exit;
  end;
  Result := ValHandle(RegisterHandle(TPhosphorArray.Create(AKind, dims)));
end;

// The array of a call that changes its length: one dimension, or no answer.
function GetRow(const AName: String; const V: TValue; out A: TPhosphorArray;
                 out Err: TPhosphorError): Boolean;
begin
  Result := GetArr(V, A, Err);
  if Result and (Length(A.Dims) <> 1) then
  begin
    Err := MakeError(peRuntime, AName + ' needs an array of one dimension, and this one has ' +
      IntToStr(Length(A.Dims)));
    Result := False;
  end;
end;

// V as an element of A, by the rule an assignment uses; see t_arr_set.
function AsElement(A: TPhosphorArray; const V: TValue; out AElem: TValue): TPhosphorError;
const
  ElemType: array[TArrayKind] of TVarType = (vtNumber, vtString, vtHandle, vtInt, vtBool);
begin
  Result := StoreCheck(ElemType[A.Kind], V, AElem);
  if not IsError(Result) then Exit;
  if Result.Code = peTypeMismatch then
    Result := MakeError(peTypeMismatch, 'cannot store ' + KindName(V.Kind) +
      ' into ' + A.TypeName() + ' array')
  else if (A.Kind = akInteger) and IsFiniteD(V.Num) then
    Result := MakeError(Result.Code, ValToStr(V) + ' is out of range for an integer array');
end;

// A position in 1..ALast, answered 0-based.
function SlotOf(const V: TValue; ALast: Int64; out AZero: Int64; out Err: TPhosphorError): Boolean;
begin
  AZero := ArgI32(V) - 1;
  Result := (AZero >= 0) and (AZero < ALast);
  if Result then Err := NoError()
  else if ALast = 0 then Err := MakeError(peRuntime, 'the array is empty')
  else Err := MakeError(peRuntime, Format('index %d out of bounds 1..%d on dimension 1',
         [AZero + 1, ALast]));
end;

procedure DoInsert(const AName: String; A: TPhosphorArray; AZero: Int64; const V: TValue;
                   out Err: TPhosphorError);
var
  e: TValue;
begin
  Err := AsElement(A, V, e);
  if IsError(Err) then Exit;
  if not BudgetLinearOk(AName, A.Dims[0] - AZero, BudgetMilliBlock * SizeOf(TValue), Err) then Exit;
  if not BudgetAllows(A.RoomCost()) then
  begin
    Err := BudgetRefusal(AName);
    Exit;
  end;
  A.InsertAt(AZero, e);
end;

function t_arr_push(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
begin
  Result := Args[0];
  if GetRow('arr_push@', Args[0], a, Err) then
    DoInsert('arr_push@', a, a.Dims[0], Args[1], Err);
end;

function t_arr_insert(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
  at: Int64;
begin
  Result := Args[0];
  if not GetRow('arr_insert@', Args[0], a, Err) then Exit;
  if not SlotOf(Args[1], a.Dims[0] + 1, at, Err) then Exit;   // one past the end is the end
  DoInsert('arr_insert@', a, at, Args[2], Err);
end;

function DoRemove(const AName: String; A: TPhosphorArray; AZero: Int64): TPhosphorError;
begin
  Result := NoError();
  if BudgetLinearOk(AName, A.Dims[0] - AZero, BudgetMilliBlock * SizeOf(TValue), Result) then
    A.DeleteAt(AZero);
end;

function t_arr_remove(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
  at: Int64;
begin
  Result := Args[0];
  if not GetRow('arr_remove@', Args[0], a, Err) then Exit;
  if not SlotOf(Args[1], a.Dims[0], at, Err) then Exit;
  Err := DoRemove('arr_remove@', a, at);
end;

{ The first element equal to the value, by `=`; two handles are equal when they name
  the same thing. None is no error: "take it out if it is there" is the question. }
function t_arr_removeitem(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
  e, same: TValue;
  i: Int64;
begin
  Result := Args[0];
  if not GetRow('arr_removeitem@', Args[0], a, Err) then Exit;
  // 2.5 is stored in an integer array as 3, and it is not equal to 3.
  if (a.Kind = akInteger) and (Args[1].Kind = vkDouble) then e := Args[1]
  else
  begin
    Err := AsElement(a, Args[1], e);
    if IsError(Err) then Exit;
  end;
  if not BudgetLinearOk('arr_removeitem@', a.Dims[0], BudgetMilliItem, Err) then Exit;
  for i := 0 to a.Dims[0] - 1 do
  begin
    if a.Kind = akPointer then
      same := ValBool(a.Data[i].Hnd = e.Hnd)
    else
    begin
      Err := ValCompare(coEQ, a.Data[i], e, same);
      if IsError(Err) then Exit;
    end;
    if same.Bl then
    begin
      Err := DoRemove('arr_removeitem@', a, i);
      Exit;
    end;
  end;
end;

{ The last element, taken out. The name says which kind comes back, so an array of
  another kind is refused rather than answered in a kind the name denies. }
function DoPop(const AName: String; AKind: TArrayKind; const V: TValue; out Err: TPhosphorError): TValue;
const
  PopName: array[TArrayKind] of String = ('arr_pop', 'arr_pop$', 'arr_pop@', 'arr_pop%', 'arr_pop?');
var
  a: TPhosphorArray;
  last: Int64;
begin
  case AKind of
    akString:  Result := ValStr('');
    akPointer: Result := ValHandle(0);
    akBoolean: Result := ValBool(False);
  else
    Result := ValInt(0);
  end;
  if not GetRow(AName, V, a, Err) then Exit;
  if a.Kind <> AKind then
  begin
    Err := MakeError(peTypeMismatch, AName + ': this is a ' + a.TypeName() + ' array; use ' +
      PopName[a.Kind]);
    Exit;
  end;
  last := a.Dims[0] - 1;
  if last < 0 then
  begin
    Err := MakeError(peRuntime, AName + ': the array is empty');
    Exit;
  end;
  Result := a.Data[last];
  Err := DoRemove(AName, a, last);
end;

function t_arr_pop(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoPop('arr_pop', akNumeric, Args[0], Err); end;
function t_arr_pop_str(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoPop('arr_pop$', akString, Args[0], Err); end;
function t_arr_pop_ptr(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoPop('arr_pop@', akPointer, Args[0], Err); end;
function t_arr_pop_int(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoPop('arr_pop%', akInteger, Args[0], Err); end;
function t_arr_pop_bool(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoPop('arr_pop?', akBoolean, Args[0], Err); end;

function t_arr_clear(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
begin
  Result := Args[0];
  if GetRow('arr_clear@', Args[0], a, Err) then a.Clear();
end;

function t_dim_num(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoDim(akNumeric, Args, Err); end;
function t_dim_str(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoDim(akString, Args, Err); end;
function t_dim_ptr(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoDim(akPointer, Args, Err); end;
function t_dim_int(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoDim(akInteger, Args, Err); end;
function t_dim_bool(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Result := DoDim(akBoolean, Args, Err); end;

function t_arr_fill(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
  e: TValue;
  i, n: Int64;
begin
  Result := Args[0];
  if not GetArr(Args[0], a, Err) then Exit;
  Err := AsElement(a, Args[1], e);
  if IsError(Err) then Exit;
  n := a.TotalSize();
  if not BudgetLinearOk('arr_fill@', n, BudgetMilliItem, Err) then Exit;
  for i := 0 to n - 1 do
    a.Data[i] := e;
end;

{ Generic element write: (handle, index..., value). The value is the last arg.

  IT ANSWERS THE ARRAY, which is what every one of its names ends in `@` to say,
  and what dict_set@ has always done for the other container.

  It used to answer the VALUE WRITTEN, and that was wrong twice over. The names
  said otherwise: `h@ = narr_set@(a@, 1, 42)` aborted at run time with "cannot
  store int into handle variable", and `x = arr_set(a@, 1, "hi")` with "cannot
  store string into number variable" -- so the spelling a reader takes from the
  name was the one that could not work. And the value written is information the
  caller already has: it just passed it in. The array is the useful answer,
  because it chains.

  THE ELEMENT KIND IS ASKED BY THE STORE RULE AN ASSIGNMENT USES. This is the
  one routine that writes an element after creation -- every typed setter, the
  bracket sugar, its compound form and SWAP all call it -- so the rule lives
  here once. A numeric array holds what a suffix-less name holds (an int% or a
  Double, kept as given), a string array what a `$` name holds, a pointer
  array what an `@` name holds, an integer array what a `%` name holds (rounded,
  or refused out of range), a boolean array what a `?` name holds; anything else is refused with the type-mismatch
  code a `s$ = 5` gets, and nothing is written. Until 2026-10-12 the value was
  stored as given: `a@[1] = "hi"` put a string into a dim@ array and
  sarr_get$ could answer an int. }
function t_arr_set(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
  idx: array of Int64;
  i: Integer;
  flat: Int64;
  v: TValue;
begin
  Result := Args[0];
  if not GetArr(Args[0], a, Err) then Exit;
  SetLength(idx, Length(Args) - 2);
  for i := 1 to High(Args) - 1 do
    idx[i - 1] := ArgI32(Args[i]);
  Err := a.FlatIndex(idx, flat);
  if IsError(Err) then Exit;
  Err := AsElement(a, Args[High(Args)], v);
  if IsError(Err) then Exit;
  a.Data[flat] := v;
end;

{ `swap a@[i], b@[j]`: (handle, index..., handle, index...). Both values are tried
  before either is written: an integer array takes some of a numeric array's numbers
  and refuses others, so the second store could fail with the first one done. }
function t_arr_swap(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: array[0..1] of TPhosphorArray;
  flat: array[0..1] of Int64;
  idx: array of Int64;
  side, i: Integer;
  toA, toB: TValue;
begin
  Result := Args[0];
  i := 0;
  for side := 0 to 1 do
  begin
    if not GetArr(Args[i], a[side], Err) then Exit;
    Inc(i);
    SetLength(idx, 0);
    while (i <= High(Args)) and (Args[i].Kind <> vkHandle) do
    begin
      SetLength(idx, Length(idx) + 1);
      idx[High(idx)] := ArgI32(Args[i]);
      Inc(i);
    end;
    Err := a[side].FlatIndex(idx, flat[side]);
    if IsError(Err) then Exit;
  end;
  Err := AsElement(a[0], a[1].Data[flat[1]], toA);
  if IsError(Err) then Exit;
  Err := AsElement(a[1], a[0].Data[flat[0]], toB);
  if IsError(Err) then Exit;
  a[0].Data[flat[0]] := toA;
  a[1].Data[flat[1]] := toB;
end;

// Generic element read: (handle, index...).
function t_arr_get(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  a: TPhosphorArray;
  idx: array of Int64;
  i: Integer;
  flat: Int64;
begin
  Result := ValInt(0);
  if not GetArr(Args[0], a, Err) then Exit;
  SetLength(idx, Length(Args) - 1);
  for i := 1 to High(Args) do
    idx[i - 1] := ArgI32(Args[i]);
  Err := a.FlatIndex(idx, flat);
  if IsError(Err) then Exit;
  Result := a.Data[flat];
end;

{ THE ELEMENT CELL a@[i, ...] NAMES, WHEN EVERYTHING ABOUT IT IS PLAIN: ABase^ is a
  live array handle and the ACount cells after it are int% indices inside the
  dimensions. nil for anything else, and the ordinary function then says what was
  wrong. A dimension came through ArgI32, so an index within it fits one too. }
function PlainCell(ABase: PPhosphorValue; ACount: Integer; out A: TPhosphorArray): PPhosphorValue;
var
  o: TObject;
  d: Integer;
  i, flat: Int64;
begin
  Result := nil;
  A := nil;
  if ABase^.Kind <> vkHandle then Exit;
  o := HandleObj(ABase^.Hnd);
  if (o = nil) or (o.ClassType <> TPhosphorArray) then Exit;
  A := TPhosphorArray(o);
  if Length(A.Dims) <> ACount then Exit;
  flat := 0;
  for d := 0 to ACount - 1 do
  begin
    if ABase[d + 1].Kind <> vkInt then Exit;
    i := ABase[d + 1].Int;
    if (i < 1) or (i > A.Dims[d]) then Exit;
    flat := flat * A.Dims[d] + (i - 1);
  end;
  Result := @A.Data[flat];
end;

// t_arr_get in place: (handle, index...) -> the element.
function d_arr_get(ABase: PPhosphorValue; ACount: Integer): Boolean;
var
  a: TPhosphorArray;
  cell: PPhosphorValue;
begin
  cell := PlainCell(ABase, ACount - 1, a);
  if cell = nil then Exit(False);
  { A host that kept a pointer to the array may have put anything in it. }
  if (cell^.Kind = vkDouble) and not IsFiniteD(cell^.Num) then Exit(False);
  CopyCell(ABase, cell);
  Result := True;
end;

// t_arr_set in place: (handle, index..., value) -> the handle, already in ABase^.
function d_arr_set(ABase: PPhosphorValue; ACount: Integer): Boolean;
var
  a: TPhosphorArray;
  cell, v: PPhosphorValue;
begin
  cell := PlainCell(ABase, ACount - 2, a);
  if cell = nil then Exit(False);
  v := @ABase[ACount - 1];
  case a.Kind of
    akString:  if v^.Kind <> vkString then Exit(False);
    akPointer: if v^.Kind <> vkHandle then Exit(False);
    akInteger: if v^.Kind <> vkInt then Exit(False);
    akBoolean: if v^.Kind <> vkBool then Exit(False);
  else
    if not ((v^.Kind = vkInt) or ((v^.Kind = vkDouble) and IsFiniteD(v^.Num))) then Exit(False);
  end;
  CopyCell(cell, v);
  Result := True;
end;

{ t_arr_swap in place, for two arrays of one kind: what one holds the other takes.
  The cells change places as raw bytes, so no string's reference count is touched. }
function d_arr_swap(ABase: PPhosphorValue; ACount: Integer): Boolean;
var
  a, b: TPhosphorArray;
  one, two: PPhosphorValue;
  second: Integer;
  held: array[0..SizeOf(TValue) - 1] of Byte;
begin
  Result := False;
  second := 1;
  while (second < ACount) and (ABase[second].Kind <> vkHandle) do Inc(second);
  if second >= ACount then Exit;
  one := PlainCell(ABase, second - 1, a);
  if one = nil then Exit;
  two := PlainCell(@ABase[second], ACount - second - 1, b);
  if (two = nil) or (a.Kind <> b.Kind) then Exit;
  if (one^.Kind = vkDouble) and not IsFiniteD(one^.Num) then Exit;
  if (two^.Kind = vkDouble) and not IsFiniteD(two^.Num) then Exit;
  Move(one^, held, SizeOf(TValue));
  Move(two^, one^, SizeOf(TValue));
  Move(held, two^, SizeOf(TValue));
  Result := True;
end;

function t_ndims(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray;
begin
  Result := ValInt(0);
  if GetArr(Args[0], a, Err) then Result := ValInt(Length(a.Dims));
end;

function t_lbound(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray;
begin
  Result := ValInt(0);
  if GetArr(Args[0], a, Err) then Result := ValInt(1);   // arrays are 1-based
end;

function t_ubound(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray; d: Integer;
begin
  Result := ValInt(0);
  if not GetArr(Args[0], a, Err) then Exit;
  d := ArgI32(Args[1]);
  if (d < 1) or (d > Length(a.Dims)) then
  begin
    Err := MakeError(peRuntime, 'ubound: no such dimension');
    Exit;
  end;
  Result := ValInt(a.Dims[d - 1]);
end;

function t_arraysize(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray;
begin
  Result := ValInt(0);
  if GetArr(Args[0], a, Err) then Result := ValInt(a.TotalSize());
end;

function t_arraytype(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray;
begin
  Result := ValInt(0);
  if GetArr(Args[0], a, Err) then Result := ValInt(Ord(a.Kind));  // 0 num, 1 str, 2 ptr, 3 int, 4 bool
end;

function t_arraytypename(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray;
begin
  Result := ValStr('');
  if GetArr(Args[0], a, Err) then Result := ValStr(a.TypeName());
end;

{ Whether a handle names something that is still there: false for 0, which is what a
  record's `@` field starts with, and for what was freed. }
function t_ishandle(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValBool((Args[0].Kind = vkHandle) and IsHandle(Args[0].Hnd));
end;

// Fabricates a raw handle value from an integer id. Used to test that libraries
// validate handles: such a handle is not in the registry, so any array/dict/etc.
// function rejects it (IsHandle is false) instead of dereferencing it.
function t_pointer(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValHandle(ArgI64(Args[0]));
end;

function t_arr_free(const Args: array of TValue; out Err: TPhosphorError): TValue;
var a: TPhosphorArray;
begin
  Result := ValInt(0);
  if not GetArr(Args[0], a, Err) then Exit;   // rejects a fabricated handle
  FreeHandle(Args[0].Hnd);
  Result := ValInt(1);
end;

procedure RegisterArrayFuncs(Reg: TPhosphorRegistry);
const
  GetSigs: array[0..2] of String = ('arr_get:@n', 'arr_get:@nn', 'arr_get:@nnn');
  SetSigs: array[0..11] of String = (
    'arr_set@:@nn',   'arr_set@:@n$',   'arr_set@:@n@',
    'arr_set@:@nnn',  'arr_set@:@nn$',  'arr_set@:@nn@',
    'arr_set@:@nnnn', 'arr_set@:@nnn$', 'arr_set@:@nnn@',
    'arr_set@:@n?',   'arr_set@:@nn?',  'arr_set@:@nnn?');
  Indices: array[1..3] of String = ('n', 'nn', 'nnn');
var
  i, k: Integer;
begin
  Reg.Add('dim@:',     @t_dim_num);
  Reg.Add('sdim@:',    @t_dim_str);
  Reg.Add('pdim@:',    @t_dim_ptr);
  Reg.Add('dim@:n',    @t_dim_num);
  Reg.Add('dim@:nn',   @t_dim_num);
  Reg.Add('dim@:nnn',  @t_dim_num);
  Reg.Add('sdim@:n',   @t_dim_str);
  Reg.Add('sdim@:nn',  @t_dim_str);
  Reg.Add('sdim@:nnn', @t_dim_str);
  Reg.Add('pdim@:n',   @t_dim_ptr);
  Reg.Add('pdim@:nn',  @t_dim_ptr);
  Reg.Add('pdim@:nnn', @t_dim_ptr);
  Reg.Add('idim@:',    @t_dim_int);
  Reg.Add('idim@:n',   @t_dim_int);
  Reg.Add('idim@:nn',  @t_dim_int);
  Reg.Add('idim@:nnn', @t_dim_int);
  Reg.Add('bdim@:',    @t_dim_bool);
  Reg.Add('bdim@:n',   @t_dim_bool);
  Reg.Add('bdim@:nn',  @t_dim_bool);
  Reg.Add('bdim@:nnn', @t_dim_bool);

  Reg.Add('arr_push@:@n',        @t_arr_push);
  Reg.Add('arr_push@:@$',        @t_arr_push);
  Reg.Add('arr_push@:@@',        @t_arr_push);
  Reg.Add('arr_push@:@?',        @t_arr_push);
  Reg.Add('arr_insert@:@nn',     @t_arr_insert);
  Reg.Add('arr_insert@:@n$',     @t_arr_insert);
  Reg.Add('arr_insert@:@n@',     @t_arr_insert);
  Reg.Add('arr_insert@:@n?',     @t_arr_insert);
  Reg.Add('arr_remove@:@n',      @t_arr_remove);
  Reg.Add('arr_removeitem@:@n',  @t_arr_removeitem);
  Reg.Add('arr_removeitem@:@$',  @t_arr_removeitem);
  Reg.Add('arr_removeitem@:@@',  @t_arr_removeitem);
  Reg.Add('arr_removeitem@:@?',  @t_arr_removeitem);
  Reg.Add('arr_pop:@',           @t_arr_pop);
  Reg.Add('arr_pop$:@',          @t_arr_pop_str);
  Reg.Add('arr_pop@:@',          @t_arr_pop_ptr);
  Reg.Add('arr_pop%:@',          @t_arr_pop_int);
  Reg.Add('arr_pop?:@',          @t_arr_pop_bool);
  Reg.Add('arr_fill@:@n',        @t_arr_fill);
  Reg.Add('arr_fill@:@$',        @t_arr_fill);
  Reg.Add('arr_fill@:@@',        @t_arr_fill);
  Reg.Add('arr_fill@:@?',        @t_arr_fill);
  Reg.Add('arr_clear@:@',        @t_arr_clear);

  Reg.Add('ndims:@',            @t_ndims);
  Reg.Add('lbound:@n',          @t_lbound);
  Reg.Add('ubound:@n',          @t_ubound);
  Reg.Add('arraysize:@',        @t_arraysize);
  Reg.Add('arraytype:@',        @t_arraytype);
  Reg.Add('arraytypename$:@',   @t_arraytypename);

  Reg.Add('narr_set@:@nn',   @t_arr_set);
  Reg.Add('narr_set@:@nnn',  @t_arr_set);
  Reg.Add('narr_set@:@nnnn', @t_arr_set);
  Reg.Add('narr_get:@n',     @t_arr_get);
  Reg.Add('narr_get:@nn',    @t_arr_get);
  Reg.Add('narr_get:@nnn',   @t_arr_get);

  Reg.Add('sarr_set@:@n$',   @t_arr_set);
  Reg.Add('sarr_set@:@nn$',  @t_arr_set);
  Reg.Add('sarr_set@:@nnn$', @t_arr_set);
  Reg.Add('sarr_get$:@n',    @t_arr_get);
  Reg.Add('sarr_get$:@nn',   @t_arr_get);
  Reg.Add('sarr_get$:@nnn',  @t_arr_get);
  Reg.Add('parr_set@:@n@',   @t_arr_set);
  Reg.Add('parr_set@:@nn@',  @t_arr_set);
  Reg.Add('parr_set@:@nnn@', @t_arr_set);
  Reg.Add('parr_get@:@n',    @t_arr_get);
  Reg.Add('parr_get@:@nn',   @t_arr_get);
  Reg.Add('parr_get@:@nnn',  @t_arr_get);
  Reg.Add('iarr_set@:@nn',   @t_arr_set);
  Reg.Add('iarr_set@:@nnn',  @t_arr_set);
  Reg.Add('iarr_set@:@nnnn', @t_arr_set);
  Reg.Add('iarr_get%:@n',    @t_arr_get);
  Reg.Add('iarr_get%:@nn',   @t_arr_get);
  Reg.Add('iarr_get%:@nnn',  @t_arr_get);
  Reg.Add('barr_set@:@n?',   @t_arr_set);
  Reg.Add('barr_set@:@nn?',  @t_arr_set);
  Reg.Add('barr_set@:@nnn?', @t_arr_set);
  Reg.Add('barr_get?:@n',    @t_arr_get);
  Reg.Add('barr_get?:@nn',   @t_arr_get);
  Reg.Add('barr_get?:@nnn',  @t_arr_get);

  // Generic bracket sugar a@[i, ...]. One index (existing) plus the 2- and
  // 3-index forms the multi-dimensional bracket emits. The impls are variadic and
  // read the array's own kind, so every arity/value-kind shares t_arr_get/t_arr_set.
  Reg.Add('arr_get:@n',   @t_arr_get);   // one index
  Reg.Add('arr_get:@nn',  @t_arr_get);   // two indices
  Reg.Add('arr_get:@nnn', @t_arr_get);   // three indices

  Reg.Add('arr_set@:@nn',  @t_arr_set);   // 1 index, numeric value
  Reg.Add('arr_set@:@n$',  @t_arr_set);   // 1 index, string value
  Reg.Add('arr_set@:@n@',  @t_arr_set);   // 1 index, handle value
  Reg.Add('arr_set@:@nnn', @t_arr_set);   // 2 indices, numeric value
  Reg.Add('arr_set@:@nn$', @t_arr_set);   // 2 indices, string value
  Reg.Add('arr_set@:@nn@', @t_arr_set);   // 2 indices, handle value
  Reg.Add('arr_set@:@nnnn',@t_arr_set);   // 3 indices, numeric value
  Reg.Add('arr_set@:@nnn$',@t_arr_set);   // 3 indices, string value
  Reg.Add('arr_set@:@nnn@',@t_arr_set);   // 3 indices, handle value
  Reg.Add('arr_set@:@n?',  @t_arr_set);   // and a boolean, with 1, 2 and 3
  Reg.Add('arr_set@:@nn?', @t_arr_set);
  Reg.Add('arr_set@:@nnn?',@t_arr_set);

  for i := 1 to 3 do
    for k := 1 to 3 do
    begin
      Reg.Add(ArraySwap + ':@' + Indices[i] + '@' + Indices[k], @t_arr_swap);
      Reg.AddDirect(ArraySwap + ':@' + Indices[i] + '@' + Indices[k], @d_arr_swap);
    end;

  Reg.Add('ishandle?:@', @t_ishandle);
  Reg.Add('pointer@:n', @t_pointer);   // fabricate a handle (for negative tests)
  Reg.Add('arr_free:@', @t_arr_free);

  // The bracket sugar is the array access every program writes, so it and the swap
  // of two elements have an in-place version.
  for i := 0 to High(GetSigs) do Reg.AddDirect(GetSigs[i], @d_arr_get);
  for i := 0 to High(SetSigs) do Reg.AddDirect(SetSigs[i], @d_arr_set);
end;

end.
