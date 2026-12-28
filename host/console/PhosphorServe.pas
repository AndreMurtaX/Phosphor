{******************************************************************************
  Phosphor BASIC -- the HTTP server under `phosphor serve`

  MIT License. Copyright (c) 2026 Andre Murta.

  ONE PROGRAM RUNS AT A TIME, on the main thread. Handles, the sandbox root and the
  budget belong to the process, so two programs cannot run side by side. A thread per
  connection reads the request and writes the response, and the main thread takes
  complete requests from a queue: a slow client delays itself and nobody else.

  EVERYTHING A CLIENT SENDS HAS A LIMIT: the header block, the body, the time to send
  them, the number of connections. HTTP/1.1, one request per connection, bodies with a
  Content-Length. It is for a tool, a small site, or a service behind a proxy; TLS is
  the proxy's.
******************************************************************************}
unit PhosphorServe;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, PhosphorWebLib;

const
  ServeMaxHead = 64 * 1024;
  ServeMaxBody = 16 * 1024 * 1024;
  ServeMaxConnections = 64;
  ServeReadMs = 30000;          // to send the whole request

type
  { Runs the program for AExchange and answers its body. Called on the main thread. }
  TServeHandler = function(AExchange: TWebExchange): String of object;
  { The server listens; APort is the real one when 0 was asked for. }
  TServeReady = procedure(APort: Integer) of object;

{ '' and an address that is not one give False. "localhost" is 127.0.0.1. }
function ServeAddress(const AText: String; out AAddress: String): Boolean;

{ Serve until the process is stopped. Raises when the address cannot be listened on. }
procedure ServeForever(const AAddress: String; APort: Integer;
  AHandler: TServeHandler; AReady: TServeReady);

implementation

uses
  {$IFDEF UNIX}BaseUnix,{$ENDIF}
  sockets, ssockets, syncobjs;

type
  TConnection = class(TThread)
  private
    FSocket: TSocketStream;
    FExchange: TWebExchange;
    FBody: String;
    FDone: TEvent;
    FDeadline: QWord;
    function Receive(var ABuffer: String): Boolean;
    function ReadRequest(out ARefusal: Integer): Boolean;
    function ParseHead(const AHead: String): Integer;
    procedure Send(const AText: String);
    procedure Respond;
    procedure Refuse(AStatus: Integer);
  protected
    procedure Execute; override;
  public
    constructor Create(ASocket: LongInt; const ARemote: String);
    destructor Destroy; override;
  end;

  TListener = class(TThread)
  private
    FServer: TInetServer;
  protected
    procedure Execute; override;
  end;

var
  GLock: TCriticalSection;
  GWaiting: TFPList;             // TConnection, complete requests, oldest first
  GArrived: TEvent;
  GConnections: LongInt = 0;

function ReasonOf(AStatus: Integer): String;
begin
  case AStatus of
    200: Result := 'OK';
    201: Result := 'Created';
    204: Result := 'No Content';
    301: Result := 'Moved Permanently';
    302: Result := 'Found';
    303: Result := 'See Other';
    304: Result := 'Not Modified';
    307: Result := 'Temporary Redirect';
    308: Result := 'Permanent Redirect';
    400: Result := 'Bad Request';
    401: Result := 'Unauthorized';
    403: Result := 'Forbidden';
    404: Result := 'Not Found';
    405: Result := 'Method Not Allowed';
    408: Result := 'Request Timeout';
    409: Result := 'Conflict';
    413: Result := 'Content Too Large';
    422: Result := 'Unprocessable Content';
    429: Result := 'Too Many Requests';
    431: Result := 'Request Header Fields Too Large';
    500: Result := 'Internal Server Error';
    501: Result := 'Not Implemented';
    503: Result := 'Service Unavailable';
    505: Result := 'HTTP Version Not Supported';
  else
    Result := 'Status';
  end;
end;

constructor TConnection.Create(ASocket: LongInt; const ARemote: String);
begin
  FSocket := TSocketStream.Create(ASocket);
  FSocket.IOTimeout := 10000;
  FExchange := TWebExchange.Create();
  FExchange.Remote := ARemote;
  FDone := TEvent.Create(nil, True, False, '');
  FreeOnTerminate := True;
  inherited Create(False);
end;

destructor TConnection.Destroy;
begin
  FSocket.Free;
  FExchange.Free;
  FDone.Free;
  InterlockedDecrement(GConnections);
  inherited Destroy();
end;

function TConnection.Receive(var ABuffer: String): Boolean;
var
  chunk: array[0..16383] of Byte;
  n, old: Integer;
begin
  if GetTickCount64 > FDeadline then Exit(False);
  n := FSocket.Read(chunk, SizeOf(chunk));
  if n <= 0 then Exit(False);
  old := Length(ABuffer);
  SetLength(ABuffer, old + n);
  Move(chunk, ABuffer[old + 1], n);
  Result := True;
end;

{ The position just past the blank line that ends the header block, or 0. AFrom moves
  so that a head arriving a byte at a time is not scanned from the start each time. }
function EndOfHead(const S: String; var AFrom: Integer): Integer;
var
  i: Integer;
begin
  for i := AFrom to Length(S) - 1 do
    if S[i] = #10 then
      if S[i + 1] = #10 then Exit(i + 2)
      else if (S[i + 1] = #13) and (i + 2 <= Length(S)) and (S[i + 2] = #10) then Exit(i + 3);
  AFrom := Length(S) - 2;
  if AFrom < 1 then AFrom := 1;
  Result := 0;
end;

function TConnection.ParseHead(const AHead: String): Integer;
var
  lines: TStringList;
  i, p, hosts: Integer;
  line, name, version: String;
begin
  lines := TStringList.Create();
  try
    lines.Text := AHead;
    if lines.Count = 0 then Exit(400);
    line := lines[0];
    p := Pos(' ', line);
    if p < 2 then Exit(400);
    FExchange.Method := Copy(line, 1, p - 1);
    Delete(line, 1, p);
    p := Pos(' ', line);
    if p < 2 then Exit(400);
    FExchange.Target := Copy(line, 1, p - 1);
    version := Copy(line, p + 1, Length(line));
    if (version <> 'HTTP/1.1') and (version <> 'HTTP/1.0') then
    begin
      if Pos('HTTP/', version) = 1 then Exit(505);
      Exit(400);
    end;
    for i := 1 to Length(FExchange.Method) do
      if not (FExchange.Method[i] in ['A'..'Z']) then Exit(400);
    if FExchange.Target[1] <> '/' then Exit(400);
    for i := 1 to Length(FExchange.Target) do
      if (FExchange.Target[i] <= ' ') or (FExchange.Target[i] >= #127) then Exit(400);

    hosts := 0;
    for i := 1 to lines.Count - 1 do
    begin
      line := lines[i];
      p := Pos(':', line);
      if p < 2 then Exit(400);
      name := LowerCase(Copy(line, 1, p - 1));
      { A space before the colon, or a folded line, is how two servers come to read
        one request differently. }
      if (Pos(' ', name) > 0) or (Pos(#9, name) > 0) or (Pos('=', name) > 0) then Exit(400);
      line := Trim(Copy(line, p + 1, Length(line)));
      if name = 'host' then Inc(hosts);
      if (name = 'content-length') and (FExchange.Headers.IndexOfName(name) >= 0) then Exit(400);
      if name = 'transfer-encoding' then Exit(501);
      FExchange.Headers.Add(name + '=' + line);
    end;
    if (hosts > 1) or ((hosts = 0) and (version = 'HTTP/1.1')) then Exit(400);
  finally
    lines.Free;
  end;

  p := Pos('?', FExchange.Target);
  if p = 0 then p := Length(FExchange.Target) + 1;
  FExchange.Query := Copy(FExchange.Target, p + 1, Length(FExchange.Target));
  FExchange.Path := WebDecode(Copy(FExchange.Target, 1, p - 1), False);
  { A program will join this to a directory. The sandbox is the wall; these are the
    spellings no honest client sends. }
  if (Pos(#0, FExchange.Path) > 0) or (Pos('\', FExchange.Path) > 0) or
     (Pos('/../', FExchange.Path + '/') > 0) then Exit(400);
  Result := 0;
end;

function TConnection.ReadRequest(out ARefusal: Integer): Boolean;
var
  buffer, text: String;
  scan, stop, want, i: Integer;
begin
  Result := False;
  ARefusal := 0;
  buffer := '';
  scan := 1;
  repeat
    if not Receive(buffer) then
    begin
      if buffer <> '' then ARefusal := 408;     // nothing at all: just hang up
      Exit;
    end;
    stop := EndOfHead(buffer, scan);
    if (stop > ServeMaxHead) or ((stop = 0) and (Length(buffer) > ServeMaxHead)) then
    begin
      ARefusal := 431;
      Exit;
    end;
  until stop > 0;
  ARefusal := ParseHead(TrimRight(Copy(buffer, 1, stop - 1)));
  if ARefusal <> 0 then Exit;
  Delete(buffer, 1, stop - 1);

  text := FExchange.Header('content-length');
  want := 0;
  if FExchange.Headers.IndexOfName('content-length') >= 0 then
  begin
    if text = '' then ARefusal := 400;
    for i := 1 to Length(text) do
      if not (text[i] in ['0'..'9']) then ARefusal := 400;
    if ARefusal <> 0 then Exit;
    if (Length(text) > 9) or (StrToInt(text) > ServeMaxBody) then
    begin
      ARefusal := 413;
      Exit;
    end;
    want := StrToInt(text);
  end;
  if (Length(buffer) < want) and
     (LowerCase(FExchange.Header('expect')) = '100-continue') then
    Send('HTTP/1.1 100 Continue'#13#10#13#10);
  { Read into place: appending would copy the body once per chunk. }
  i := Length(buffer);
  if i > want then i := want;
  SetLength(FExchange.Body, want);
  if i > 0 then Move(buffer[1], FExchange.Body[1], i);
  while i < want do
  begin
    if GetTickCount64 > FDeadline then begin ARefusal := 408; Exit; end;
    stop := FSocket.Read(FExchange.Body[i + 1], want - i);
    if stop <= 0 then begin ARefusal := 408; Exit; end;
    Inc(i, stop);
  end;
  Result := True;
end;

procedure TConnection.Send(const AText: String);
var
  sent, n: Integer;
begin
  sent := 0;
  while sent < Length(AText) do
  begin
    n := FSocket.Write(AText[sent + 1], Length(AText) - sent);
    if n <= 0 then Exit;               // the client left
    Inc(sent, n);
  end;
end;

procedure TConnection.Respond;
var
  head: String;
  i: Integer;
begin
  head := Format('HTTP/1.1 %d %s'#13#10, [FExchange.Status, ReasonOf(FExchange.Status)]);
  for i := 0 to FExchange.RespHeaders.Count - 1 do
    head := head + FExchange.RespHeaders.Names[i] + ': ' +
            FExchange.RespHeaders.ValueFromIndex[i] + #13#10;
  if (FExchange.Status = 204) or (FExchange.Status = 304) then FBody := ''
  else head := head + 'Content-Length: ' + IntToStr(Length(FBody)) + #13#10;
  Send(head + 'Connection: close'#13#10#13#10);
  if FExchange.Method <> 'HEAD' then Send(FBody);
end;

procedure TConnection.Refuse(AStatus: Integer);
begin
  FExchange.Status := AStatus;
  FExchange.RespHeaders.Clear();
  FExchange.SetHeader('Content-Type', 'text/plain; charset=utf-8');
  FBody := IntToStr(AStatus) + ' ' + ReasonOf(AStatus) + #10;
  Respond();
end;

procedure TConnection.Execute;
var
  refusal, left: Integer;
  rest: array[0..16383] of Byte;
begin
  try
    FDeadline := GetTickCount64 + ServeReadMs;
    if ReadRequest(refusal) then
    begin
      GLock.Enter();
      try
        GWaiting.Add(Self);
      finally
        GLock.Leave();
      end;
      GArrived.SetEvent();
      FDone.WaitFor(INFINITE);
      Respond();
    end
    else if refusal <> 0 then
    begin
      Refuse(refusal);
      { Closing with bytes unread resets the connection, and the client may lose the
        answer it was sent. Read a little of what it is still sending first. }
      fpShutdown(FSocket.Handle, 1);
      FSocket.IOTimeout := 1000;
      left := 256;
      while (left > 0) and (FSocket.Read(rest, SizeOf(rest)) > 0) do Dec(left);
    end;
  except
    on E: Exception do ;               // one connection's trouble is only its own
  end;
end;

procedure TListener.Execute;
var
  addr: TSockAddr;
  len: TSockLen;
  s: LongInt;
begin
  while True do
  begin
    len := SizeOf(addr);
    s := fpAccept(FServer.Socket, @addr, @len);
    if s < 0 then
    begin
      Sleep(50);                       // out of descriptors, or a client already gone
      Continue;
    end;
    if InterlockedIncrement(GConnections) > ServeMaxConnections then
    begin
      InterlockedDecrement(GConnections);
      CloseSocket(s);
      Continue;
    end;
    try
      TConnection.Create(s, NetAddrToStr(addr.sin_addr));
    except
      on E: Exception do ;             // its destructor has closed and uncounted it
    end;
  end;
end;

function ServeAddress(const AText: String; out AAddress: String): Boolean;
var
  a: in_addr;
begin
  AAddress := AText;
  if LowerCase(AText) = 'localhost' then AAddress := '127.0.0.1';
  { Checked here because TInetServer reads what it cannot parse as 0.0.0.0: a
    misspelt address would have been open to the whole network. }
  Result := TryStrToHostAddr(AAddress, a);
end;

procedure ServeForever(const AAddress: String; APort: Integer;
  AHandler: TServeHandler; AReady: TServeReady);
var
  server: TInetServer;
  listener: TListener;
  next: TConnection;
  addr: TInetSockAddr;
  len: TSockLen;
begin
  {$IFDEF UNIX}
  fpSignal(SIGPIPE, SignalHandler(SIG_IGN));    // a client that left is not our end
  {$ENDIF}
  GLock := TCriticalSection.Create();
  GWaiting := TFPList.Create();
  GArrived := TEvent.Create(nil, False, False, '');
  server := TInetServer.Create(AAddress, APort);
  {$IFDEF UNIX}
  { So a restart does not wait out the last run's connections. Not on Windows, where
    it means that two servers may share one port. }
  server.ReuseAddress := True;
  {$ENDIF}
  server.QueueSize := 64;
  server.Bind();
  server.Listen();
  len := SizeOf(addr);
  if fpGetSockName(server.Socket, @addr, @len) = 0 then APort := NToHs(addr.sin_port);
  listener := TListener.Create(True);
  listener.FServer := server;
  listener.Start;
  AReady(APort);
  while True do
  begin
    next := nil;
    GLock.Enter();
    try
      if GWaiting.Count > 0 then
      begin
        next := TConnection(GWaiting[0]);
        GWaiting.Delete(0);
      end;
    finally
      GLock.Leave();
    end;
    if next = nil then
    begin
      GArrived.WaitFor(INFINITE);
      Continue;
    end;
    try
      next.FBody := AHandler(next.FExchange);
    finally
      next.FDone.SetEvent();           // its thread owns the exchange again
    end;
  end;
end;

end.
