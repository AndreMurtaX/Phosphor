{******************************************************************************
  Phosphor BASIC -- web_* : the request a program is answering, and its answer

  MIT License. Copyright (c) 2026 Andre Murta.

  `phosphor serve` runs a program once per HTTP request; these functions read the
  request and shape the response, whose body is what the program prints. Nothing
  here opens a socket: the server fills a TWebExchange, puts it in WebExchange, and
  reads the response from it when the program ends.

  OUTSIDE A SERVER THEY STILL WORK. There is always an exchange, and its request is
  empty: web_method$() answers "", and a response is set and never sent. So one file
  can be a page and a program tried from the command line.
******************************************************************************}
unit PhosphorWebLib;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes,
  PhosphorValue, PhosphorErrors, PhosphorRegistry, PhosphorSandbox, PhosphorBudget;

type
  TWebExchange = class
  public
    // the request
    Method: String;
    Target: String;          // as sent: /path?query
    Path: String;            // decoded, without the query
    Query: String;           // as sent, without the '?'
    Remote: String;          // the client's address
    Headers: TStringList;    // name=value, names in lower case, in order
    Body: String;
    // the response
    Status: Integer;
    RespHeaders: TStringList;    // name=value, as they will be sent
    HasFile: Boolean;            // web_file: FileBody replaces what was printed
    FileBody: String;
    constructor Create;
    destructor Destroy; override;
    function Header(const AName: String): String;
    procedure SetHeader(const AName, AValue: String);
  end;

var
  { The exchange the running program answers; the server puts its own here. }
  WebExchange: TWebExchange;

{ Percent-decoding; APlus also turns '+' into a space, as in a query or a form. }
function WebDecode(const S: String; APlus: Boolean): String;

procedure RegisterWebFuncs(Reg: TPhosphorRegistry);

implementation

constructor TWebExchange.Create;
begin
  inherited Create();
  Headers := TStringList.Create();
  RespHeaders := TStringList.Create();
  Status := 200;
  SetHeader('Content-Type', 'text/html; charset=utf-8');
end;

destructor TWebExchange.Destroy;
begin
  Headers.Free;
  RespHeaders.Free;
  inherited Destroy();
end;

function TWebExchange.Header(const AName: String): String;
begin
  Result := Headers.Values[AName];      // TStringList compares names without case
end;

procedure TWebExchange.SetHeader(const AName, AValue: String);
var
  i: Integer;
begin
  { One value per name, except the header that exists to be repeated. }
  i := RespHeaders.IndexOfName(AName);
  if (i >= 0) and not SameText(AName, 'Set-Cookie') then
    RespHeaders[i] := AName + '=' + AValue
  else
    RespHeaders.Add(AName + '=' + AValue);
end;

function HexDigit(C: Char): Integer;
begin
  case C of
    '0'..'9': Result := Ord(C) - Ord('0');
    'a'..'f': Result := Ord(C) - Ord('a') + 10;
    'A'..'F': Result := Ord(C) - Ord('A') + 10;
  else
    Result := -1;
  end;
end;

function WebDecode(const S: String; APlus: Boolean): String;
var
  r: RawByteString;
  i, n, len: Integer;
begin
  len := Length(S);
  SetLength(r, len);
  n := 0;
  i := 1;
  while i <= len do
  begin
    Inc(n);
    if (S[i] = '%') and (i + 2 <= len) and (HexDigit(S[i + 1]) >= 0) and
       (HexDigit(S[i + 2]) >= 0) then
    begin
      r[n] := Chr(HexDigit(S[i + 1]) * 16 + HexDigit(S[i + 2]));
      Inc(i, 3);
    end
    else
    begin
      if APlus and (S[i] = '+') then r[n] := ' ' else r[n] := S[i];
      Inc(i);
    end;
  end;
  SetLength(r, n);
  Result := r;
end;

{ The first AName in `a=1&b=2`, decoded; '' when it is not there. }
function FieldOf(const AText, AName: String): String;
var
  i, start, eq, len: Integer;
begin
  len := Length(AText);
  start := 1;
  while start <= len do
  begin
    eq := 0;
    i := start;
    while (i <= len) and (AText[i] <> '&') do
    begin
      if (AText[i] = '=') and (eq = 0) then eq := i;
      Inc(i);
    end;
    if eq = 0 then eq := i;
    if WebDecode(Copy(AText, start, eq - start), True) = AName then
      Exit(WebDecode(Copy(AText, eq + 1, i - eq - 1), True));
    start := i + 1;
  end;
  Result := '';
end;

function f_method(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(WebExchange.Method); end;

function f_path(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(WebExchange.Path); end;

function f_remote(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(WebExchange.Remote); end;

function f_body(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(WebExchange.Body); end;

function f_querystring(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin Err := NoError(); Result := ValStr(WebExchange.Query); end;

function f_query(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not BudgetLinearOk('web_query$', Length(WebExchange.Query), BudgetMilliText, Err) then
    Exit(ValStr(''));
  Result := ValStr(FieldOf(WebExchange.Query, Args[0].Str));
end;

function f_form(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  { Only the encoding this reads. A JSON body is not a form with odd names. }
  if Pos('application/x-www-form-urlencoded',
         LowerCase(WebExchange.Header('content-type'))) <> 1 then Exit(ValStr(''));
  if not BudgetLinearOk('web_form$', Length(WebExchange.Body), BudgetMilliText, Err) then
    Exit(ValStr(''));
  Result := ValStr(FieldOf(WebExchange.Body, Args[0].Str));
end;

function f_header(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if not BudgetCharge(WebExchange.Headers.Count) then
  begin
    Err := BudgetRefusal('web_header$');
    Exit(ValStr(''));
  end;
  Result := ValStr(WebExchange.Header(Args[0].Str));
end;

function f_cookie(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  all, one: String;
  start, stop, eq: Integer;
begin
  Err := NoError();
  Result := ValStr('');
  all := WebExchange.Header('cookie');
  if not BudgetLinearOk('web_cookie$', Length(all), BudgetMilliText, Err) then Exit;
  start := 1;
  while start <= Length(all) do
  begin
    stop := start;
    while (stop <= Length(all)) and (all[stop] <> ';') do Inc(stop);
    one := Trim(Copy(all, start, stop - start));
    start := stop + 1;
    eq := Pos('=', one);
    if (eq > 0) and (Copy(one, 1, eq - 1) = Args[0].Str) then
      Exit(ValStr(Copy(one, eq + 1, Length(one))));
  end;
end;

function f_status(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  n: Double;
begin
  Err := NoError();
  Result := ValDouble(WebExchange.Status);
  n := AsDouble(Args[0]);
  if (n < 200) or (n > 599) or (n <> Trunc(n)) then
  begin
    Err := MakeError(peRuntime, 'web_status: a status is a whole number from 200 to 599');
    Exit;
  end;
  WebExchange.Status := Trunc(n);
end;

function IsToken(const S: String): Boolean;
var
  i: Integer;
begin
  for i := 1 to Length(S) do
    if not (S[i] in ['a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.', '!', '#', '$', '%',
                     '&', '''', '*', '+', '^', '`', '|', '~']) then Exit(False);
  Result := S <> '';
end;

{ No control character: a line end inside a value would start a header the program
  did not write. }
function IsHeaderValue(const S: String): Boolean;
var
  i: Integer;
begin
  for i := 1 to Length(S) do
    if (S[i] < ' ') or (S[i] = #127) then Exit(False);
  Result := True;
end;

function f_setheader(const Args: array of TValue; out Err: TPhosphorError): TValue;
const
  MaxHeaders = 200;
begin
  Err := NoError();
  Result := ValDouble(WebExchange.RespHeaders.Count);
  if not BudgetLinearOk('web_setheader', Length(Args[0].Str) + Length(Args[1].Str),
                        BudgetMilliText, Err) then Exit;
  if not (IsToken(Args[0].Str) and IsHeaderValue(Args[1].Str)) then
    Err := MakeError(peRuntime, 'web_setheader: not a header name, or a control character in its value')
  else if SameText(Args[0].Str, 'Content-Length') or SameText(Args[0].Str, 'Connection') or
          SameText(Args[0].Str, 'Transfer-Encoding') then
    Err := MakeError(peRuntime, 'web_setheader: ' + Args[0].Str + ' is the server''s to set')
  else if WebExchange.RespHeaders.Count >= MaxHeaders then
    Err := MakeError(peRuntime, 'web_setheader: too many headers')
  else
    WebExchange.SetHeader(Args[0].Str, Args[1].Str);
  Result := ValDouble(WebExchange.RespHeaders.Count);
end;

function f_redirect(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValDouble(WebExchange.Status);
  if not BudgetLinearOk('web_redirect', Length(Args[0].Str), BudgetMilliText, Err) then Exit;
  if (Args[0].Str = '') or not IsHeaderValue(Args[0].Str) then
  begin
    Err := MakeError(peRuntime, 'web_redirect: not a url');
    Exit;
  end;
  WebExchange.SetHeader('Location', Args[0].Str);
  WebExchange.Status := 303;      // "see other": a form's answer is fetched with GET
  Result := ValDouble(303);
end;

function TypeOfFile(const APath: String): String;
const
  Known: array[0..19] of array[0..1] of String = (
    ('.html', 'text/html; charset=utf-8'), ('.htm', 'text/html; charset=utf-8'),
    ('.css', 'text/css; charset=utf-8'), ('.js', 'text/javascript; charset=utf-8'),
    ('.json', 'application/json'), ('.txt', 'text/plain; charset=utf-8'),
    ('.csv', 'text/csv; charset=utf-8'), ('.xml', 'application/xml'),
    ('.svg', 'image/svg+xml'), ('.png', 'image/png'), ('.jpg', 'image/jpeg'),
    ('.jpeg', 'image/jpeg'), ('.gif', 'image/gif'), ('.webp', 'image/webp'),
    ('.ico', 'image/x-icon'), ('.pdf', 'application/pdf'), ('.zip', 'application/zip'),
    ('.woff2', 'font/woff2'), ('.mp3', 'audio/mpeg'), ('.mp4', 'video/mp4'));
var
  i: Integer;
  ext: String;
begin
  ext := LowerCase(ExtractFileExt(APath));
  for i := 0 to High(Known) do
    if Known[i][0] = ext then Exit(Known[i][1]);
  Result := 'application/octet-stream';
end;

function f_file(const Args: array of TValue; out Err: TPhosphorError): TValue;
var
  fs: TFileStream;
  data: String;
begin
  Err := NoError();
  Result := ValDouble(-1);
  if (Pos(#0, Args[0].Str) > 0) or not SandboxAllows(Args[0].Str, puRead) then Exit;
  if not FileExists(Args[0].Str) then Exit;
  data := '';
  try
    fs := TFileStream.Create(Args[0].Str, fmOpenRead or fmShareDenyNone);
    try
      if not BudgetLinearOk('web_file', fs.Size, BudgetMilliOs, Err) then Exit;
      SetLength(data, fs.Size);
      if data <> '' then fs.ReadBuffer(data[1], Length(data));
    finally
      fs.Free;
    end;
  except
    on E: Exception do Exit;       // there and unreadable: -1, as when it is absent
  end;
  WebExchange.FileBody := data;
  WebExchange.HasFile := True;
  WebExchange.SetHeader('Content-Type', TypeOfFile(Args[0].Str));
  Result := ValDouble(Length(data));
end;

procedure RegisterWebFuncs(Reg: TPhosphorRegistry);
begin
  Reg.Add('web_method$:',       @f_method);
  Reg.Add('web_path$:',         @f_path);
  Reg.Add('web_query$:',        @f_querystring);
  Reg.Add('web_query$:$',       @f_query);
  Reg.Add('web_form$:$',        @f_form);
  Reg.Add('web_header$:$',      @f_header);
  Reg.Add('web_cookie$:$',      @f_cookie);
  Reg.Add('web_body$:',         @f_body);
  Reg.Add('web_remote$:',       @f_remote);
  Reg.Add('web_status:n',       @f_status);
  Reg.Add('web_setheader:$$',   @f_setheader);
  Reg.Add('web_redirect:$',     @f_redirect);
  Reg.Add('web_file:$',         @f_file);
end;

initialization
  WebExchange := TWebExchange.Create();
finalization
  FreeAndNil(WebExchange);
end.
