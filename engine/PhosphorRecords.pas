{******************************************************************************
  Phosphor BASIC -- records: what TYPE declares and what its constructor makes

  MIT License. Copyright (c) 2026 Andre Murta.

  A record is an object in the handle table, as an array is. Its fields sit in the
  order the TYPE wrote them, and an instruction names a field by its number in the
  PROGRAM's list of field names, because the same name may be the first field of one
  type and the third of another. SlotOf turns one into the other in one step.

  A record can outlive the program that made it: the REPL compiles the whole session
  again at each line. So a definition is counted by its records, and it says which
  program its numbers belong to; under any other, a field is found by its name.
******************************************************************************}
unit PhosphorRecords;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  PhosphorValue, PhosphorErrors;

type
  TRecordDef = class
  private
    FRefs: LongInt;
  public
    Name: String;                  // as the TYPE line spells it
    Fields: array of String;       // identities, lower case
    Types: array of TVarType;
    Owner: Int64;                  // the TProgram.Serial that SlotOf is about
    { Field number - FirstField -> position, -1 when it has none. A type whose fields'
      numbers are spread too widely has no table, and its fields are found by name. }
    FirstField: Integer;
    SlotOf: array of Integer;
    constructor Create(const AName: String; const AFields: array of String;
                       const ATypes: array of TVarType);
    procedure AddRef;
    procedure Release;             // frees it when nobody is left
    function Find(const AField: String): Integer;   // its position, or -1
  end;

  TPhosphorRecord = class
  public
    Def: TRecordDef;
    Vals: array of TValue;
    constructor Create(ADef: TRecordDef);           // every field at its kind's zero
    destructor Destroy; override;
  end;

{ The record a handle names, or nil with the sentence. AField is for the sentence. }
function RecordOf(const V: TValue; const AField: String; out AErr: TPhosphorError): TPhosphorRecord;
function NoSuchField(ARec: TPhosphorRecord; const AField: String): TPhosphorError;

implementation

uses
  PhosphorHandles;

constructor TRecordDef.Create(const AName: String; const AFields: array of String;
                              const ATypes: array of TVarType);
var
  i: Integer;
begin
  inherited Create();
  FRefs := 1;
  Name := AName;
  SetLength(Fields, Length(AFields));
  SetLength(Types, Length(AFields));
  for i := 0 to High(AFields) do
  begin
    Fields[i] := AFields[i];
    Types[i] := ATypes[i];
  end;
end;

procedure TRecordDef.AddRef;
begin
  Inc(FRefs);
end;

procedure TRecordDef.Release;
begin
  Dec(FRefs);
  if FRefs = 0 then Free;
end;

function TRecordDef.Find(const AField: String): Integer;
begin
  for Result := 0 to High(Fields) do
    if Fields[Result] = AField then Exit;
  Result := -1;
end;

constructor TPhosphorRecord.Create(ADef: TRecordDef);
var
  i: Integer;
begin
  inherited Create();
  Def := ADef;
  Def.AddRef();
  SetLength(Vals, Length(Def.Types));
  for i := 0 to High(Vals) do
    Vals[i] := DefaultValue(Def.Types[i]);
end;

destructor TPhosphorRecord.Destroy;
begin
  Def.Release();
  inherited Destroy();
end;

function RecordOf(const V: TValue; const AField: String; out AErr: TPhosphorError): TPhosphorRecord;
var
  o: TObject;
begin
  Result := nil;
  AErr := NoError();
  if V.Kind <> vkHandle then
  begin
    AErr := MakeError(peTypeMismatch, '''.' + AField + ''' needs a record, and this is ' +
      KindName(V.Kind));
    Exit;
  end;
  o := HandleObj(V.Hnd);
  if o is TPhosphorRecord then Exit(TPhosphorRecord(o));
  if V.Hnd = 0 then
    AErr := MakeError(peRuntime, '''.' + AField + ''' needs a record, and this handle is 0: nothing was put in it')
  else if o = nil then
    AErr := MakeError(peRuntime, '''.' + AField + ''' needs a record, and this handle names nothing: it was freed')
  else
    AErr := MakeError(peRuntime, '''.' + AField + ''' needs a record, and this handle names something else');
end;

function NoSuchField(ARec: TPhosphorRecord; const AField: String): TPhosphorError;
begin
  Result := MakeError(peRuntime, 'record ''' + ARec.Def.Name + ''' has no field ''' + AField + '''');
end;

end.
