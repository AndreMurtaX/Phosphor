{******************************************************************************
  Phosphor BASIC -- record library (a function package under engine/libs)

  MIT License. Copyright (c) 2026 Andre Murta.

  What can be done with a whole record. Making one and reaching its fields are
  instructions of the VM (TYPE, `enemy@()`, `e@.x`); see engine/PhosphorRecords.pas.
******************************************************************************}
unit PhosphorRecordLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorHandles, PhosphorBudget,
  PhosphorRecords;

procedure RegisterRecordFuncs(Reg: TPhosphorRegistry);

implementation

function GetRec(const V: TValue; out R: TPhosphorRecord; out Err: TPhosphorError): Boolean;
var
  o: TObject;
begin
  R := nil;
  Err := NoError();
  if V.Kind = vkHandle then
  begin
    o := HandleObj(V.Hnd);
    if o is TPhosphorRecord then R := TPhosphorRecord(o);
  end;
  Result := R <> nil;
  if not Result then Err := MakeError(peRuntime, 'not a valid record handle');
end;

{ The fields as they are: a handle in one still names the same thing. }
function t_record_copy(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  r, c: TPhosphorRecord;
  i: Integer;
begin
  Result := ValHandle(0);
  if not GetRec(Args[0], r, Err) then Exit;
  if not BudgetAllows(Int64(Length(r.Vals)) * SizeOf(TValue)) then
  begin
    Err := BudgetRefusal('record_copy@');
    Exit;
  end;
  c := TPhosphorRecord.Create(r.Def);
  for i := 0 to High(r.Vals) do
    c.Vals[i] := r.Vals[i];
  Result := ValHandle(RegisterHandle(c));
end;

function t_record_free(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  r: TPhosphorRecord;
begin
  Result := ValInt(0);
  if not GetRec(Args[0], r, Err) then Exit;
  FreeHandle(Args[0].Hnd);
  Result := ValInt(1);
end;

function t_record_type(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  r: TPhosphorRecord;
begin
  Result := ValStr('');
  if GetRec(Args[0], r, Err) then Result := ValStr(r.Def.Name);
end;

procedure RegisterRecordFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('record_copy@:@', @t_record_copy);
  Reg.Add('record_free:@',  @t_record_free);
  Reg.Add('record_type$:@', @t_record_type);
end;

end.
