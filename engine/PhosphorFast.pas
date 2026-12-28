{******************************************************************************
  Phosphor BASIC -- the arithmetic fast path

  MIT License. Copyright (c) 2026 Andre Murta.

  A TValue is 48 bytes with a managed string in it, and the dispatch loop copied
  one several times per instruction: two pops, a cleared result, a push, each of
  them a reference-counting call -- for `i + 1`. Measured on 2026-12-28, that was
  about 90 ns an instruction and eleven times CPython on a counting loop.

  The routines here work on the two stack cells BY ADDRESS and leave the answer
  in the lower one. They handle the plain cases and DECLINE the rest by answering
  False, having changed nothing. The caller then runs the ordinary arm, which
  owns every error message and every rare case.

  PhosphorValue IS THE DEFINITION. A case is handled here only where the answer
  is the one ValAdd, ValCompare and the others give, bit for bit. Whatever would
  be an error there -- an overflow, a division by zero, a non-finite operand, a
  string -- is declined, so this unit never has an opinion about an error.
  tests/probe_fast.lpr crosses the two over a grid of operands.
******************************************************************************}
unit PhosphorFast;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  PhosphorValue, PhosphorOpcodes;

const
  { The opcodes FastBinary may be asked about. }
  FastBinaryOps = [opAdd, opSub, opMul, opDivReal, opDivInt, opMod,
                   opEQ, opNE, opLT, opLE, opGT, opGE, opAnd, opOr];

{ A := A Op B. True when done; False when declined, with A and B untouched. }
function FastBinary(Op: TOpcode; A, B: PPhosphorValue): Boolean;
{ A := Op A, for opNeg and opNot. The same contract. }
function FastUnary(Op: TOpcode; A: PPhosphorValue): Boolean;

implementation

const
  ExpMask = QWord($7FF0000000000000);

{ The bit test, not a comparison: an ordered compare against a NaN signals. }
function Finite(const D: Double): Boolean; inline;
begin
  Result := (PQWord(@D)^ and ExpMask) <> ExpMask;
end;

procedure PutBool(A: PPhosphorValue; AValue: Boolean); inline;
begin
  A^.Kind := vkBool;
  A^.Num := 0;
  A^.Int := 0;
  A^.Bl := AValue;
end;

{$push}{$Q-}{$R-}
function IntInt(Op: TOpcode; A, B: PPhosphorValue): Boolean;
var
  x, y, r: Int64;
begin
  Result := True;
  x := A^.Int;
  y := B^.Int;
  case Op of
    opAdd:
      begin
        r := x + y;
        // Overflow exactly when both operands differ in sign from the result.
        if ((x xor r) and (y xor r)) < 0 then Exit(False);
        A^.Int := r;
      end;
    opSub:
      begin
        r := x - y;
        if ((x xor y) and (x xor r)) < 0 then Exit(False);
        A^.Int := r;
      end;
    opMul:
      begin
        // Two factors inside 32 bits cannot leave 64. Low(Int64) is why this is a
        // range and not Abs(): Abs(Low(Int64)) is negative and passes an upper bound.
        if (x < Low(LongInt)) or (x > High(LongInt)) or
           (y < Low(LongInt)) or (y > High(LongInt)) then Exit(False);
        A^.Int := x * y;
      end;
    opDivInt:
      begin
        // -1 with 0: Low(Int64) \ -1 traps in the instruction itself.
        if (y = 0) or (y = -1) then Exit(False);
        A^.Int := x div y;
      end;
    opMod:
      begin
        if (y = 0) or (y = -1) then Exit(False);
        A^.Int := x mod y;
      end;
    opEQ: PutBool(A, x = y);
    opNE: PutBool(A, x <> y);
    opLT: PutBool(A, x < y);
    opLE: PutBool(A, x <= y);
    opGT: PutBool(A, x > y);
    opGE: PutBool(A, x >= y);
  else
    Result := False;
  end;
end;
{$pop}

function FastBinary(Op: TOpcode; A, B: PPhosphorValue): Boolean;
var
  x, y, r: Double;
begin
  if (A^.Kind = vkInt) and (B^.Kind = vkInt) and (Op <> opDivReal) then
    Exit(IntInt(Op, A, B));

  if (A^.Kind = vkBool) and (B^.Kind = vkBool) then
  begin
    case Op of
      opAnd: A^.Bl := A^.Bl and B^.Bl;
      opOr:  A^.Bl := A^.Bl or B^.Bl;
    else
      Exit(False);
    end;
    Exit(True);
  end;

  // An int beside a Double widens, as AsDouble does.
  case A^.Kind of
    vkDouble: x := A^.Num;
    vkInt:    x := A^.Int;
  else
    Exit(False);
  end;
  case B^.Kind of
    vkDouble: y := B^.Num;
    vkInt:    y := B^.Int;
  else
    Exit(False);
  end;
  if not (Finite(x) and Finite(y)) then Exit(False);

  Result := True;
  case Op of
    opEQ: PutBool(A, x = y);
    opNE: PutBool(A, x <> y);
    opLT: PutBool(A, x < y);
    opLE: PutBool(A, x <= y);
    opGT: PutBool(A, x > y);
    opGE: PutBool(A, x >= y);
    opAdd, opSub, opMul, opDivReal:
      begin
        case Op of
          opAdd: r := x + y;
          opSub: r := x - y;
          opMul: r := x * y;
        else
          if y = 0 then Exit(False);
          r := x / y;
        end;
        // The VM masks overflow while a program runs, so it arrives as an
        // infinity here and the ordinary arm words the error.
        if not Finite(r) then Exit(False);
        A^.Kind := vkDouble;
        A^.Num := r;
        A^.Int := 0;
      end;
  else
    Result := False;   // \ and mod over a Double have rules of their own
  end;
end;

function FastUnary(Op: TOpcode; A: PPhosphorValue): Boolean;
begin
  Result := False;
  case Op of
    opNot:
      if A^.Kind = vkBool then
      begin
        A^.Bl := not A^.Bl;
        Result := True;
      end;
    opNeg:
      if A^.Kind = vkInt then
      begin
        if A^.Int = Low(Int64) then Exit;
        A^.Int := -A^.Int;
        Result := True;
      end
      else if (A^.Kind = vkDouble) and Finite(A^.Num) then
      begin
        A^.Num := -A^.Num;
        Result := True;
      end;
  end;
end;

end.
