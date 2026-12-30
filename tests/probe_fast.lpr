{******************************************************************************
  probe_fast -- the in-place arms answer exactly what the ordinary arms answer

  The VM has two ways to run a plain instruction (2026-12-28): the ordinary arm,
  which is the definition, and an in-place one that is about ten times faster. The
  second is only right if nobody can tell which ran. `FastPaths := False` runs the
  first alone, so every question here is asked twice and the answers compared.
  Nothing below states what an answer should BE -- the suite does that.

    1. THE KERNEL GRID. Every operator over every pair of operand values: the
       edges of Int64 and of 32 bits, both zeroes, a subnormal, 2^53, the largest
       Double, infinities, a NaN, and the kinds that are not numbers. An answer
       must be the ordinary one BIT FOR BIT; a refusal must leave both cells
       alone. An operator that never accepted anything would pass that, so each
       must accept some.
    2. PROGRAMS, generated: the same operators through variables, locals and array
       elements, and bracket access with every kind of bad index and bad value.
       Output, return code, message and line are compared.
    3. THE WHOLE SUITE AND THE NEGATIVES, run both ways.
    4. A STEP BUDGET stops both at the same instruction.
    5. THE CACHE forgets: a function registered over arr_get wins, and a REPL line
       that defines a function changes what an earlier call site means.
    6. THE BENCHMARKS print what benchmarks/manifest.txt says they must.

  Run from the repository root. Prints "ok: N" / "fail: M"; exit 1 on a failure.
  --fail corrupts one comparison, to see that it can fail.
******************************************************************************}
program probe_fast;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

uses
  SysUtils, Classes, Math,
  PhosphorValue, PhosphorErrors, PhosphorOpcodes, PhosphorFast, PhosphorRegistry,
  PhosphorEngine, PhosphorTestLib;

type
  TSink = class
    Text: String;
    procedure Emit(const S: String);
  end;

  TAnswer = record
    Rc, Line, Passed, Failed: Integer;
    Msg, Output: String;
  end;

var
  Ok: Integer = 0;
  Bad: Integer = 0;
  Sink: TSink;

procedure TSink.Emit(const S: String);
begin
  Text := Text + S;
end;

procedure Check(ACond: Boolean; const AWhat: String);
begin
  if ACond then Inc(Ok)
  else
  begin
    Inc(Bad);
    if Bad <= 40 then Writeln(StdErr, 'FAIL ', AWhat);
  end;
end;

{ --- 1. the kernel grid ------------------------------------------------------ }

function Bits(const D: Double): QWord;
begin
  Result := PQWord(@D)^;
end;

function FromBits(Q: QWord): Double;
begin
  Result := PDouble(@Q)^;
end;

function SameCell(const A, B: TValue): Boolean;
begin
  if A.Kind <> B.Kind then Exit(False);
  case A.Kind of
    vkInt:    Result := A.Int = B.Int;
    vkDouble: Result := Bits(A.Num) = Bits(B.Num);
    vkString: Result := A.Str = B.Str;
    vkHandle: Result := A.Hnd = B.Hnd;
    vkBool:   Result := A.Bl = B.Bl;
  else
    Result := False;
  end;
end;

function Show(const V: TValue): String;
begin
  if (V.Kind = vkDouble) and not IsFiniteD(V.Num) then
    Result := 'double bits ' + IntToHex(Bits(V.Num), 16)
  else
    Result := KindName(V.Kind) + ' ' + ValToStr(V);
end;

function Slow(Op: TOpcode; const A, B: TValue; out R: TValue): TPhosphorError;
begin
  case Op of
    opAdd:     Result := ValAdd(A, B, R);
    opSub:     Result := ValSub(A, B, R);
    opMul:     Result := ValMul(A, B, R);
    opDivReal: Result := ValDivReal(A, B, R);
    opDivInt:  Result := ValDivInt(A, B, R);
    opMod:     Result := ValMod(A, B, R);
    opEQ:      Result := ValCompare(coEQ, A, B, R);
    opNE:      Result := ValCompare(coNE, A, B, R);
    opLT:      Result := ValCompare(coLT, A, B, R);
    opLE:      Result := ValCompare(coLE, A, B, R);
    opGT:      Result := ValCompare(coGT, A, B, R);
    opGE:      Result := ValCompare(coGE, A, B, R);
    opAnd:     Result := ValAnd(A, B, R);
    opOr:      Result := ValOr(A, B, R);
    opNeg:     Result := Negate(A, R);
    opNot:     Result := ValNot(A, R);
  else
    R := Default(TValue);
    Result := MakeError(peRuntime, 'not an operator');
  end;
end;

procedure KernelGrid(AProveFailure: Boolean);
const
  Ints: array[0..18] of Int64 = (0, 1, -1, 2, -2, 7, -7, 10,
    2147483647, -2147483648, 2147483648, -2147483649, 4294967296,
    9007199254740992, 9007199254740993, High(Int64), High(Int64) - 1,
    Low(Int64), Low(Int64) + 1);
var
  vals: array of TValue;
  accepted: Integer;
  op: TOpcode;
  i, j: Integer;
  a, b, r: TValue;
  e: TPhosphorError;
  what: String;
  saved: TFPUExceptionMask;

  procedure Add(const V: TValue);
  begin
    SetLength(vals, Length(vals) + 1);
    vals[High(vals)] := V;
  end;

begin
  vals := nil;
  for i := 0 to High(Ints) do Add(ValInt(Ints[i]));
  Add(ValDouble(0.0));
  Add(ValDouble(FromBits(QWord($8000000000000000))));   // -0
  Add(ValDouble(1.0));
  Add(ValDouble(-1.0));
  Add(ValDouble(0.1));
  Add(ValDouble(-2.5));
  Add(ValDouble(3.0));
  Add(ValDouble(9007199254740992.0));
  Add(ValDouble(FromBits(1)));                          // the smallest subnormal
  Add(ValDouble(FromBits(QWord($0010000000000000))));   // the smallest normal
  Add(ValDouble(FromBits(QWord($7FEFFFFFFFFFFFFF))));   // the largest
  Add(ValDouble(FromBits(QWord($FFEFFFFFFFFFFFFF))));
  Add(ValDouble(1e200));
  Add(ValDouble(1e-200));
  Add(ValDouble(FromBits(QWord($7FF0000000000000))));   // +Inf
  Add(ValDouble(FromBits(QWord($FFF0000000000000))));   // -Inf
  Add(ValDouble(FromBits(QWord($7FF8000000000000))));   // NaN
  Add(ValStr(''));
  Add(ValStr('ab'));
  Add(ValBool(True));
  Add(ValBool(False));
  Add(ValHandle(0));
  Add(ValHandle(7));

  // The mask the VM installs while a program runs (TPhosphorVM.EnterFPU).
  saved := GetExceptionMask();
  SetExceptionMask(saved + [exOverflow, exUnderflow, exPrecision, exDenormalized]);
  try
    for op in FastBinaryOps do
    begin
      accepted := 0;
      for i := 0 to High(vals) do
        for j := 0 to High(vals) do
        begin
          a := vals[i];
          b := vals[j];
          what := 'op ' + IntToStr(Ord(op)) + ': ' + Show(vals[i]) + ' , ' + Show(vals[j]);
          if FastBinary(op, @a, @b) then
          begin
            Inc(accepted);
            e := Slow(op, vals[i], vals[j], r);
            if AProveFailure and (accepted = 1) then r := ValStr('corrupted');
            Check(not IsError(e), what + ' was answered; the ordinary arm refuses it: ' + e.Message);
            Check(SameCell(a, r), what + ' = ' + Show(a) + ', ordinarily ' + Show(r));
            Check(SameCell(b, vals[j]), what + ' changed its right operand');
          end
          else
            Check(SameCell(a, vals[i]) and SameCell(b, vals[j]),
                  what + ' was declined but changed');
        end;
      Check(accepted > 0, 'op ' + IntToStr(Ord(op)) + ' accepted nothing at all');
    end;

    for i := 0 to High(vals) do
      for j := 0 to 1 do
      begin
        if j = 0 then op := opNeg else op := opNot;
        a := vals[i];
        what := 'unary op ' + IntToStr(Ord(op)) + ': ' + Show(vals[i]);
        if FastUnary(op, @a) then
        begin
          e := Slow(op, vals[i], vals[i], r);
          Check((not IsError(e)) and SameCell(a, r), what + ' = ' + Show(a));
        end
        else
          Check(SameCell(a, vals[i]), what + ' was declined but changed');
      end;
  finally
    SetExceptionMask(saved);
  end;

  { CopyCell names every field. One added to TValue changes this size. }
  Check(SizeOf(TValue) = 48, 'TValue is ' + IntToStr(SizeOf(TValue)) +
        ' bytes, not 48: does CopyCell (PhosphorValue) copy every field?');
end;

{ --- running a program both ways ---------------------------------------------- }

{ A printed handle, `@` and its id, without the generation in the id's high half:
  each run in a process starts a new epoch (PhosphorHandles), so the same program
  prints a different one every time. The slot, which is the low half, stays. }
function WithoutEpochs(const S: String): String;
var
  i, j: Integer;
  id: Int64;
begin
  Result := '';
  i := 1;
  while i <= Length(S) do
  begin
    Result := Result + S[i];
    Inc(i);
    if S[i - 1] <> '@' then Continue;
    j := i;
    while (j <= Length(S)) and (S[j] in ['0'..'9']) do Inc(j);
    if TryStrToInt64(Copy(S, i, j - i), id) then
      Result := Result + IntToStr(id and $FFFFFFFF);
    i := j;
  end;
end;

function RunOnce(const ASource, APath: String; AFast: Boolean; AMaxSteps: Int64): TAnswer;
var
  eng: TPhosphorEngine;
begin
  Sink.Text := '';
  eng := TPhosphorEngine.Create();
  try
    eng.SandboxRoot := GetCurrentDir;
    eng.ProgramPath := APath;
    eng.OnOutput := @Sink.Emit;
    eng.FastPaths := AFast;
    eng.MaxSteps := AMaxSteps;
    RegisterTestFuncs(eng.Registry);
    ResetTestState();
    Result.Rc := eng.Run(ASource);
    Result.Line := eng.ErrorLine;
    Result.Msg := eng.ErrorMessage;
    Result.Output := WithoutEpochs(Sink.Text);
    Result.Passed := AssertsPassed;
    Result.Failed := AssertsFailed;
  finally
    eng.Free;
  end;
end;

function Describe(const A: TAnswer): String;
begin
  Result := Format('rc %d line %d asserts %d/%d "%s" output "%s"',
    [A.Rc, A.Line, A.Passed, A.Failed, A.Msg, Copy(A.Output, 1, 120)]);
end;

procedure Both(const ASource, APath, AWhat: String; AMaxSteps: Int64);
var
  f, s: TAnswer;
begin
  s := RunOnce(ASource, APath, False, AMaxSteps);
  f := RunOnce(ASource, APath, True, AMaxSteps);
  Check((f.Rc = s.Rc) and (f.Line = s.Line) and (f.Msg = s.Msg) and
        (f.Output = s.Output) and (f.Passed = s.Passed) and (f.Failed = s.Failed),
        AWhat + LineEnding + '    in place: ' + Describe(f) +
        LineEnding + '    ordinary: ' + Describe(s));
end;

{ --- 2. generated programs ----------------------------------------------------- }

procedure Programs;
const
  LF = #10;
  Ops: array[0..12] of String = ('+', '-', '*', '/', '\', 'mod', '^',
                                 '=', '<>', '<', '<=', '>', '>=');
  Vals: array[0..11] of String = ('0', '3', '-4', '2.5', '-0.5', '1e300',
    '9223372036854775807', '3000000000', '0.0', '"7"', '"ab"', '(1 = 1)');
  Names: array[0..11] of String = ('', '', '', '', '', '', '', '', '', '$', '$', '?');
  Indexes: array[0..8] of String = ('1', '3', '0', '4', '-1', '2.0', '2.5',
                                    '4294967297', '"1"');
  Values: array[0..6] of String = ('5', '2.5', '"s"', '(1 = 1)', 'other@',
                                   'x%', '1e300 * 1e300');
  Makers: array[0..6] of String = ('dim@(3)', 'sdim@(3)', 'pdim@(3)', 'idim@(3)',
                                   'bdim@(3)', 'dict@()', 'dim@(3, 3)');
  Kept: array[0..5] of String = ('5', '2.5', '1e300', '"s"', '(1 = 1)', 'other@');
var
  i, j, k: Integer;
  x, y, body: String;
begin
  for i := 0 to High(Vals) do
    for j := 0 to High(Vals) do
      for k := 0 to High(Ops) do
      begin
        x := 'x' + Names[i];
        y := 'y' + Names[j];
        Both(x + ' = ' + Vals[i] + LF + y + ' = ' + Vals[j] + LF +
             'println ' + x + ' ' + Ops[k] + ' ' + y + LF, 'gen',
             'globals: ' + Vals[i] + ' ' + Ops[k] + ' ' + Vals[j], 0);
        Both('function f(' + x + ', ' + y + ') local z' + LF +
             '  z = 1' + LF +
             '  println ' + x + ' ' + Ops[k] + ' ' + y + LF +
             '  return z' + LF + 'endfunction' + LF +
             'println f(' + Vals[i] + ', ' + Vals[j] + ')' + LF, 'gen',
             'locals: ' + Vals[i] + ' ' + Ops[k] + ' ' + Vals[j], 0);
      end;

  // Storing each kind of value into each kind of name, global and local.
  for i := 0 to High(Vals) do
    for j := 0 to 4 do
    begin
      if j = 0 then x := 'v' else x := 'v' + Copy('$%@?', j, 1);
      Both(x + ' = ' + Vals[i] + LF + 'println ' + x + LF, 'gen',
           'store ' + Vals[i] + ' into ' + x, 0);
      Both('function f() local ' + x + LF + '  ' + x + ' = ' + Vals[i] + LF +
           '  println ' + x + LF + '  return 1' + LF + 'endfunction' + LF +
           'println f()' + LF, 'gen', 'store ' + Vals[i] + ' into local ' + x, 0);
    end;

  // Bracket access: maker x index x value, then the same after a free.
  for i := 0 to High(Makers) do
    for j := 0 to High(Indexes) do
      for k := 0 to High(Values) do
      begin
        body := 'x% = 9' + LF + 'other@ = dim@(1)' + LF +
                'a@ = ' + Makers[i] + LF +
                // Twice through one call site: the second pass is the cached one.
                'for n = 1 to 2' + LF +
                '  a@[' + Indexes[j] + '] = ' + Values[k] + LF +
                '  println a@[' + Indexes[j] + ']' + LF +
                '  a@[' + Indexes[j] + '] += 1' + LF +
                '  println a@[' + Indexes[j] + ']' + LF +
                'next' + LF;
        Both(body, 'gen', Makers[i] + ' [' + Indexes[j] + '] = ' + Values[k], 0);
        Both('on error goto h' + LF + body + 'end' + LF +
             'h:' + LF + 'println err(); " "; errmsg$()' + LF + 'resume next' + LF,
             'gen', 'trapped: ' + Makers[i] + ' [' + Indexes[j] + '] = ' + Values[k], 0);
      end;
  // SWAP of two elements: maker x maker x what the second holds. The first pass finds
  // the call, the second takes it from the cache, and both arrays are printed after.
  for i := 0 to 4 do
    for j := 0 to 4 do
      for k := 0 to High(Kept) do
        Both('on error goto h' + LF + 'other@ = dim@(1)' + LF +
             'a@ = ' + Makers[i] + LF + 'b@ = ' + Makers[j] + LF +
             'b@[3] = ' + Kept[k] + LF +
             'for n = 1 to 2' + LF +
             '  swap a@[2], b@[3]' + LF +
             '  println a@[2]; " "; b@[3]' + LF +
             '  swap b@[1], a@[n + 2]' + LF +
             '  println b@[1]; " "; a@[3]' + LF +
             'next' + LF + 'end' + LF +
             'h:' + LF + 'println err(); " "; errmsg$()' + LF + 'resume next' + LF, 'gen',
             'swap: ' + Makers[i] + ' with ' + Makers[j] + ' holding ' + Kept[k], 0);
  Both('g@ = dim@(2, 3)' + LF + 'c@ = dim@(2, 3, 2)' + LF +
       'for i = 1 to 2' + LF + ' for j = 1 to 3' + LF +
       '  g@[i, j] = i * 10 + j' + LF + '  c@[i, j, 2] = g@[i, j] / 2' + LF +
       '  println g@[i, j]; " "; c@[i, j, 2]; " "; c@[i, j, 1]' + LF +
       ' next' + LF + 'next' + LF + 'println g@[3, 1]' + LF, 'gen', 'grids', 0);
  Both('a@ = dim@(2)' + LF + 'for i = 1 to 3' + LF + ' println a@[1]' + LF +
       ' if i = 2 then' + LF + '  arr_free(a@)' + LF + ' endif' + LF + 'next' + LF,
       'gen', 'an array freed under a warm call site', 0);

  // One call site, a different kind each time round: the cache must not answer
  // for kinds it was not asked about.
  Both('function s$(v)' + LF + ' return str$(v)' + LF + 'endfunction' + LF +
       'd@ = dict@()' + LF +
       'for i = 1 to 6' + LF + ' x = i' + LF +
       ' if i mod 2 = 0 then' + LF + '  x = i + 0.5' + LF + ' endif' + LF +
       ' println abs(x); " "; max(x, 2); " "; min(2, x); " "; s$(x)' + LF +
       'next' + LF, 'gen', 'one site, alternating kinds', 0);

  // Recursion, resume into a call, and a function that shadows a library name.
  Both('function f(n) local a, b$' + LF + ' b$ = b$ + "x"' + LF + ' a = a + n' + LF +
       ' if n < 1 then return len(b$) + a' + LF +
       ' return f(n - 1) + len(b$) * 100 + a' + LF + 'endfunction' + LF +
       'println f(9)' + LF, 'gen', 'locals start fresh in a reused frame', 0);
  Both('function abs(x)' + LF + ' return x * 1000' + LF + 'endfunction' + LF +
       'for i = 1 to 3' + LF + ' println abs(i)' + LF + 'next' + LF,
       'gen', 'a user function shadows a library one', 0);
  Both('function risky(n) local q' + LF + ' q = n' + LF + ' q = q / 0' + LF +
       ' return q + 5' + LF + 'endfunction' + LF + 'on error goto h' + LF +
       'for i = 1 to 3' + LF + ' println 1000 + risky(i)' + LF + 'next' + LF +
       'end' + LF + 'h:' + LF + 'zz = 7 + abs(-3)' + LF + 'resume next' + LF,
       'gen', 'resume into a pending expression', 0);
end;

{ --- 3. the corpora ------------------------------------------------------------- }

function ReadFile(const APath: String): String;
var
  fs: TFileStream;
begin
  Result := '';
  fs := TFileStream.Create(APath, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, fs.Size);
    if fs.Size > 0 then fs.ReadBuffer(Result[1], fs.Size);
  finally
    fs.Free;
  end;
end;

procedure Corpus(const ADir: String; AAtLeast: Integer);
var
  sr: TSearchRec;
  n: Integer;
begin
  n := 0;
  if FindFirst(ADir + '/*.bas', faAnyFile, sr) = 0 then
  begin
    repeat
      Both(ReadFile(ADir + '/' + sr.Name), ADir + '/' + sr.Name, sr.Name, 0);
      Inc(n);
    until FindNext(sr) <> 0;
    FindClose(sr);
  end;
  // A corpus that was not found would pass every comparison it did not make.
  Check(n >= AAtLeast, ADir + ' holds ' + IntToStr(n) + ' programs; run from the repository root');
end;

{ --- 4. budgets ------------------------------------------------------------------ }

procedure Steps;
const
  Prog = 'function f(n)' + #10 + ' if n < 1 then return 0' + #10 +
         ' return f(n - 1) + 1' + #10 + 'endfunction' + #10 +
         'a@ = dim@(4)' + #10 + 'for i = 1 to 4' + #10 +
         ' a@[i] = f(i) * 1.5' + #10 + ' println a@[i]; "-"; len("abc")' + #10 +
         'next' + #10;
var
  n: Integer;
begin
  // Every budget from one instruction to past the end of the program: a single
  // arm that charged a step more or less would move one of these.
  for n := 1 to 400 do
    Both(Prog, 'gen', 'MaxSteps = ' + IntToStr(n), n);
end;

{ --- 5. the cache ------------------------------------------------------------------ }

function MyGet(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  Result := ValStr('mine');
  if Length(Args) = 0 then Result := ValInt(0);
end;

var
  Live: TPhosphorEngine;

{ What a host may do from inside a call: replace a function mid-run. }
function SwapGet(const Args: array of TValue; out Err: TPhosphorError): TValue;
begin
  Err := NoError();
  if Length(Args) > 0 then Live.Registry.Add('arr_get:@n', @MyGet);
  Result := ValInt(0);
end;

procedure Cache;
const
  Prog = 'a@ = dim@(2)' + #10 + 'for i = 1 to 2' + #10 + ' println a@[i]' + #10 + 'next' + #10;
var
  eng: TPhosphorEngine;
begin
  eng := TPhosphorEngine.Create();
  try
    eng.OnOutput := @Sink.Emit;
    Sink.Text := '';
    eng.Run(Prog);
    Check(Sink.Text = '0' + #10 + '0' + #10, 'the library''s own arr_get: ' + Sink.Text);
    eng.Registry.Add('arr_get:@n', @MyGet);
    Sink.Text := '';
    eng.Run(Prog);
    Check(Sink.Text = 'mine' + #10 + 'mine' + #10,
          'a host''s arr_get replaces the in-place one too: ' + Sink.Text);
  finally
    eng.Free;
  end;

  // `arr_get:@%` is a closer match for an int% index than `:@n`.
  eng := TPhosphorEngine.Create();
  try
    eng.OnOutput := @Sink.Emit;
    eng.Registry.Add('arr_get:@%', @MyGet);
    Sink.Text := '';
    eng.Run(Prog);
    Check(Sink.Text = 'mine' + #10 + 'mine' + #10,
          'a closer overload wins over the in-place one: ' + Sink.Text);
  finally
    eng.Free;
  end;

  Live := TPhosphorEngine.Create();
  try
    Live.OnOutput := @Sink.Emit;
    Live.Registry.Add('swapget:n', @SwapGet);
    Sink.Text := '';
    Live.Run('a@ = dim@(2)' + #10 + 'for i = 1 to 4' + #10 + ' println a@[1]' + #10 +
             ' if i = 2 then swapget(1)' + #10 + 'next' + #10);
    Check(Sink.Text = '0' + #10 + '0' + #10 + 'mine' + #10 + 'mine' + #10,
          'a registration made during a run reaches a warm site: ' + Sink.Text + Live.ErrorMessage);
  finally
    Live.Free;
  end;

  { ...and at a site the in-place one has already answered, for another kind. }
  eng := TPhosphorEngine.Create();
  try
    eng.OnOutput := @Sink.Emit;
    eng.Registry.Add('arr_get:@%', @MyGet);
    Sink.Text := '';
    eng.Run('a@ = dim@(2)' + #10 + 'x = 1.0' + #10 + 'for i = 1 to 3' + #10 +
            ' println a@[x]' + #10 + ' if i = 2 then x = 1' + #10 + 'next' + #10);
    Check(Sink.Text = '0' + #10 + '0' + #10 + 'mine' + #10,
          'a warm site asks again when the kind changes: ' + Sink.Text + eng.ErrorMessage);
  finally
    eng.Free;
  end;

  eng := TPhosphorEngine.Create();
  try
    eng.OnOutput := @Sink.Emit;
    eng.ReplReset();
    Sink.Text := '';
    eng.ReplRun('function g(n) : return abs(n) : endfunction');
    eng.ReplRun('println g(-2)');
    eng.ReplRun('println g(-3)');
    eng.ReplRun('function abs(n) : return 77 : endfunction');
    eng.ReplRun('println g(-2)');
    Check(Sink.Text = '2' + #10 + '3' + #10 + '77' + #10,
          'a REPL line that shadows a library function is seen by an older call site: ' + Sink.Text);
  finally
    eng.Free;
  end;
end;

{ --- 6. the benchmarks --------------------------------------------------------------- }

procedure Benchmarks;
var
  list: TStringList;
  i, bar, ran: Integer;
  name: String;
  a: TAnswer;
begin
  ran := 0;
  list := TStringList.Create();
  try
    list.LoadFromFile('benchmarks/manifest.txt');
    for i := 0 to list.Count - 1 do
    begin
      bar := Pos('|', list[i]);
      if (bar = 0) or (list[i][1] = '#') then Continue;
      name := 'benchmarks/' + Copy(list[i], 1, bar - 1) + '.bas';
      a := RunOnce(ReadFile(name), name, True, 0);
      Check((a.Rc = 0) and (Trim(a.Output) = Trim(Copy(list[i], bar + 1, MaxInt))),
            name + ': ' + Describe(a));
      Inc(ran);
    end;
  finally
    list.Free;
  end;
  Check(ran >= 5, 'the benchmark manifest names ' + IntToStr(ran) + ' programs');
end;

begin
  Sink := TSink.Create();
  try
    KernelGrid(ParamStr(1) = '--fail');
    Programs();
    Corpus('tests/suite', 90);
    Corpus('tests/negative', 30);
    Steps();
    Cache();
    Benchmarks();
  finally
    Sink.Free;
  end;
  if Bad > 40 then Writeln(StdErr, '... and ', Bad - 40, ' more');
  Writeln('ok: ', Ok);
  Writeln('fail: ', Bad);
  if Bad > 0 then Halt(1);
end.
