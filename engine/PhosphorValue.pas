{******************************************************************************
  Phosphor BASIC -- the five-kind value cell and the arithmetic/comparison kernel

  MIT License. Copyright (c) 2026 Andre Murta.

  The founding divergence from Plan9Basic's three-type VM. A value is one of five
  kinds (decisions.md, "Types"):

    vkDouble  numeric        -- Double (not Extended)
    vkString  string$
    vkInt     integer%       -- Int64
    vkHandle  handle@        -- an id into the handle registry (a later step)
    vkBool    boolean?

  The kernel implements the promotion matrix exactly (decisions.md, "Arithmetic
  and promotion"):

    int + - * int -> int        (checked; overflow is a CATCHABLE ERROR here,
                                 never a silent promotion to double)
    int / int     -> double     (the slash is real division: 7 / 2 = 3.5)
    int \ int     -> int        (backslash is integer division: 7 \ 2 = 3)
    ^             -> always double
    any numeric with a double operand -> double
    comparison    -> bool VALUE (usable everywhere; a bare value is still not a
                                 condition -- that rule lives in the parser)

  Errors are RETURNED (PhosphorErrors), never raised.
******************************************************************************}
unit PhosphorValue;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Math, Types, PhosphorErrors;

type
  { The engine's one output seam. Declared here (a low-level unit) so the VM and
    the engine facade share it without a circular dependency. PRINTLN puts the
    trailing LF into the text; PRINT does not. }
  TPhosphorOutputProc = procedure(const AText: String) of object;

  { The engine's one INPUT seam -- the dual of OnOutput. The VM asks the host for
    the next line of console input (INPUT / LINE INPUT / INPUT$); the host fills
    ALine (UTF-8, newline stripped) and returns True, or returns False at end of
    input. Nil by default: a headless host installs none, and INPUT then reads as
    empty (each field takes its type's default). Declared here (a low-level unit)
    so the VM and the engine facade share it without a circular dependency. }
  TPhosphorInputProc = function(out ALine: String): Boolean of object;

  TValueKind = (vkDouble, vkString, vkInt, vkHandle, vkBool);

  { The element/value kind of a handle-based collection (array, dict). Shared by
    the library packages under engine/libs. }
  TArrayKind = (akNumeric, akString, akPointer, akInteger, akBoolean);

  TValue = record
    Kind: TValueKind;
    Num: Double;    // vkDouble
    Int: Int64;     // vkInt
    Str: String;    // vkString
    Hnd: Int64;     // vkHandle (registry id)
    Bl: Boolean;    // vkBool
  end;
  PPhosphorValue = ^TValue;

  { The BREAKPOINT seam, declared alongside OnOutput for the same reason (the VM
    and the engine facade share it without a circular dependency). A host that
    wants to pause installs one; the VM calls it (message, source line, and the
    operand values the breakpoint carried) ONLY when tracing is on. It is nil by
    default -- a headless host installs none -- so BREAKPOINT then reports nothing
    and simply continues. The seam MUST NOT block: the engine treats it as a
    report, never a wait, so no confirm-answer is returned. }
  TPhosphorBreakpointProc = procedure(const AMessage: String; ALine: Integer;
                                      const AOperands: array of TValue) of object;

  { WHY A DEBUGGER STOPPED, AND WHAT IT WANTS NEXT. Declared here beside the other
    seam types for the same reason they are: the VM and the engine facade share
    them without a circular dependency, and the playbook records that a type
    naming TValue has to come after TValue in the same type block.

      srEntry       the first boundary of a run armed with stop-at-entry
      srBreakpoint  this boundary's line is one the host armed
      srStep        the step the host last asked for has completed
      srPause       the host called InterruptDebug from somewhere else

      daRun         resume, and consult only the armed lines from here on
      daStepInto    stop at the next boundary, whatever its depth
      daStepOver    stop at the next boundary at this depth or shallower
      daStepOut     stop at the next boundary strictly shallower than this one
      daStop        end the run now

    daStop ENDS THE RUN THE WAY `end` DOES, AND DELIBERATELY NOT WITH AN ERROR
    CODE OF ITS OWN. The work order that asked for this seam specified a
    `peHalted`. There is no such code: TPhosphorErrorCode is peNone..peFatal,
    its own comment says it is "assigned by append only, never reordered -- these
    codes are part of the engine's surface the way opcodes are", and a ninth code
    would have to start meaning something to every host that reads one. What a
    host asking to stop actually wants is the clean stop the engine already has --
    opHalt sets FHalted, the run reports success, and Halted answers True
    afterwards, which is exactly what END does. A host that wants the run to look
    like a FAILURE is the one deciding that, and says so itself. }
  TPhosphorStopReason = (srEntry, srBreakpoint, srStep, srPause);
  TPhosphorDebugAction = (daRun, daStepInto, daStepOver, daStepOut, daStop,
                          daKeep);

  { THE DEBUG SEAM, AND THE ONE THING THAT SEPARATES IT FROM EVERY OTHER SEAM IN
    THIS ENGINE: IT MAY BLOCK.

    This engine is single-threaded, so "stop at a breakpoint" cannot mean park the
    thread and let someone else drive -- there is nobody else. It means CALL BACK.
    The VM invokes this from a statement boundary, runs no further instruction
    until it returns, and does what the returned action says. A host that wants to
    wait for a person does its waiting INSIDE this call. That is why
    TPhosphorBreakpointProc above says it must NOT block and this one may: the
    breakpoint seam is a report with no answer, and this one is a question.

    ALine is the source line of the boundary. AFrameDepth is how many activation
    frames are live under it -- 0 at the top level, and the same number
    TPhosphorVM.DbgFrameDepth answers.

    THOSE TWO INTEGERS ARE ALL THIS SEAM CARRIES, AND `Self` IS THE HOST'S OWN
    OBJECT, NOT THE ENGINE'S. It is declared `of object` so a host can hold its
    session state in the method's own class; nothing about that hands back a VM.
    The read-only state window -- the call stack, every global by name, every
    local of every live frame -- is on TPhosphorVM, and the way to it from in here
    is TPhosphorEngine.DebugVM, which answers the VM that is executing at every
    door and nil at every other moment. This paragraph used to claim the window
    was reachable without saying through what, and through TPhosphorEngine.Run it
    was not reachable at all.

    The pair is deliberate: the engine hands the seam the two numbers a host
    always needs, and the host asks for the rest only when it wants it. A host
    that never reads state pays nothing for the state window.

    WHAT PARKING IN HERE COSTS THE SCRIPT is not nothing, and the VM gives back
    what it can measure; TPhosphorVM.DebugPoll enumerates all four ceilings and
    says which one it cannot reach. Read that before you allocate in here. }
  TPhosphorDebugProc = function(AReason: TPhosphorStopReason; ALine: Integer;
                                AFrameDepth: Integer): TPhosphorDebugAction of object;

  { THE INCLUDE SEAM (2026-12-28). The compiler met `include "AName"` in the file
    shown as AFrom ('' is the program itself) and asks the host for the text; the
    engine opens no file of its own. True fills three things: AKey, the same string
    for the same file however it was spelled, because a file is included once;
    AShown, the name error messages use; and AText. False puts the reason in
    AError. A REPL compiles its session again at every line, so the answer for one
    file must not change while a session is open. }
  TPhosphorIncludeFunc = function(const AFrom, AName: String;
    out AKey, AShown, AText, AError: String): Boolean of object;

  { The host-services seam: platform facilities the ENGINE asks the HOST for,
    instead of reaching into a windowing framework for them. Declared here (beside
    OnOutput/OnBreakpoint) so the VM and the engine facade share it without a
    circular dependency. Each field is a method a host installs; all are nil by
    default, so a headless runner leaves them empty and every function that
    consults them returns its EMPTY answer -- empty is a real answer, not a fault.
    The guard is always `if Assigned(seam) then seam(...) else <empty>`, so asking
    an absent service can never be an access violation on a nil call.

      ProcessMessages / HandleMessage  pump a host's event loop; each returns 1
                                       when a host actually pumped, 0 where there
                                       is no loop to pump.
      ClipboardCopy    stores AText on the host clipboard, returning whether it
                       could (False => no clipboard service).
      ClipboardPaste   reads the host clipboard back into AText, returning whether
                       a service answered (False => none). }
  TPhosphorPumpFunc = function: Integer of object;
  TPhosphorClipboardCopyFunc = function(const AText: String): Boolean of object;
  TPhosphorClipboardPasteFunc = function(out AText: String): Boolean of object;

  THostServices = record
    ProcessMessages: TPhosphorPumpFunc;
    HandleMessage: TPhosphorPumpFunc;
    ClipboardCopy: TPhosphorClipboardCopyFunc;
    ClipboardPaste: TPhosphorClipboardPasteFunc;
  end;

  TCmpOp = (coEQ, coNE, coLT, coLE, coGT, coGE);

  { A variable's declared type, fixed by its name suffix (the suffix is part of
    the name). vtNumber (no suffix) holds the numeric family: an int% or a
    Double. vtAny is internal only (compiler-generated hidden temporaries, e.g.
    a SELECT subject) -- no source suffix maps to it. }
  TVarType = (vtNumber, vtString, vtInt, vtHandle, vtBool, vtAny);

// Constructors ---------------------------------------------------------------
// ValDouble is the RAW cell constructor: it stores what it is given and checks
// NOTHING, because FiniteD is built on it and something has to be able to make
// the cell before the gate can judge it. Anything that computes or reads a
// Double from outside the engine -- a deserialiser, a host API, a library that
// returns a computed number -- must go through FiniteD (below) instead, or the
// value space stops meeting the invariant the whole unit rests on.
function ValDouble(const X: Double): TValue;
function ValInt(const X: Int64): TValue;
function ValStr(const S: String): TValue;
function ValBool(const B: Boolean): TValue;
function ValHandle(const H: Int64): TValue;

{ ADst^ := ASrc^, without the RTL's record copy.

  Assigning a TValue calls fpc_copy_proc, which walks the record's type
  information to reference-count one string that is nil for four of the five
  kinds. This asks the string first and moves the plain fields as fields. A
  field ADDED to TValue has to be added here: tests/probe_fast.lpr compares the
  record's size with the one this was written against. }
procedure CopyCell(ADst, ASrc: PPhosphorValue); inline;

// Predicates / coercions -----------------------------------------------------
function IsNumeric(const V: TValue): Boolean; inline;      // vkInt or vkDouble
function AsDouble(const V: TValue): Double;                // widen int -> double
function KindName(K: TValueKind): String;
{ A DOUBLE AS TEXT THE ENGINE READS BACK AS THE SAME DOUBLE. Three callers share
  it -- ValToStr (print, println, print #, concatenation, error text), str$/stri$
  and the config writer -- so those three agree on every number's spelling.

  TWO PLACES WRITE A NUMBER WITHOUT IT, and only one of them is fine. PRINT
  USING (PhosphorVM.FormatNumericField) is a rounding formatter whose whole
  contract is the picture the program gave it, so it is deliberately left alone.
  json_stringify$ inherits fpjson's own spelling, which carries the digits but
  NOT the sign of a negative zero: measured through the engine, json writes
  a v of 0 for -0.0 and json_parse then answers +0.0, where str$/val, the config
  file, print #/input # and buffer_setdbl all keep it. That is the same class of
  defect one library further out, it predates this ladder, and moving json onto
  this formatter would rewrite every float in a stored document -- so it is
  recorded here rather than fixed here.

  So this is the engine's one ROUND-TRIP formatter, not its only number-to-text
  call.

  Non-finite is answered exactly as FloatToStr answers it, so ValToStr stays
  total. See the body for the measurement and for the limit. }
function NumToInv(const V: Double): String;
function ValToStr(const V: TValue): String;                // locale-independent

// Number text -> number ------------------------------------------------------
{ THE ENGINE'S ONE READER OF DECIMAL TEXT, and every door that turns script text
  into a number goes through it: a numeric literal (PhosphorLexer), val() and
  isnumeric() (PhosphorStrLib), an `input` / `input #` field (PhosphorVM's
  CoerceField) and the round-trip check str$ makes on its own output
  (ReadsBackAs, below). docs/language-reference.md#number-text states the grammar
  and the rounding; this is that statement.

  CORRECTLY ROUNDED, like Python's float() and every libc strtod: the Double
  nearest the decimal value, a tie to the even one -- IEEE 754 round-half-even.
  Until 2026-10-09 every door used FPC 3.2.2's Val, which is not: it scales the
  digits by a cached power of ten that is itself inexact and rounds once with no
  correction (rtl/inc/flt_core.inc val_real; FLOAT_ASCII_FALLBACK is off), so
  `1e126` read as 5A17A2ECC414A040 where the nearest Double is ...03F, about 7
  random literals in 20000 came back one ulp off, and Linux, where ValReal is
  Extended, could read the same text differently from Windows. Val also goes
  through a ShortString, so number text past 255 bytes was refused outright and
  TryStrToFloat stopped reading at an embedded NUL.

  THE GRAMMAR, all of it, byte for byte (no whitespace -- a caller that trims
  says so, see TrimNumberSpace):
      [sign] ( digits [ "." [digits] ] | "." digits ) [ (e|E) [sign] digits ]
  so "5.", ".5", "+5" and "1E+05" are numbers and ".", "e5", "1e", "inf", "nan",
  "0x10" and anything holding a NUL are not. Any number of digits, in the
  mantissa and in the exponent.

  THE ANSWER is a record rather than a Boolean because the doors ask different
  questions of one parse:
    Ok      the whole text is number text.
    Stop    0 when Ok; otherwise the 1-based position of the first byte that does
            not fit, or one past the end when the text ends too soon ("1e" stops
            at 3). This is what valcode() reports.
    Value   the correctly rounded Double, sign included (so "-0" is -0.0). A
            magnitude past the largest Double -- at or beyond its upper midpoint,
            1.797693134862315807...e308 -- is +-Inf, and each door refuses that in
            its own documented words; one below half the smallest subnormal is a
            signed zero, and everything between lands on a subnormal correctly.
    IsInt   the text is a plain integer -- no ".", no exponent -- whose value fits
            an Int64, and is not a negative zero; Int is then that value EXACTLY,
            which a Double past 2^53 cannot hold. The lexer makes such a literal
            an int%, and `input` stores such a field as one. "-0" is not IsInt:
            its sign is real, and an Int64 has nowhere to keep it.

  HOW. Up to 15 significant digits with a power of ten up to 10^22 is exact in
  one IEEE operation (Clinger's fast path: both operands are exact Doubles, so the
  one rounding the hardware does is the right one). Everything else is decided in
  exact integer arithmetic: the decimal becomes N / D with N, D big integers, the
  quotient is taken to 56 bits with the remainder kept, and the rounding is read
  off the bits below the 53rd and the remainder -- no step of it is a guess. A
  digit string longer than 800 significant digits is cut there with a sticky 1
  after the cut, which cannot move the answer: a midpoint between two Doubles has
  at most 768 significant digits, so nothing longer can sit between the cut text
  and the real one. Dependency-free and identical on every OS: no Extended, no
  library strtod. }
type
  TNumberText = record
    Ok: Boolean;
    Stop: Integer;
    Value: Double;
    IsInt: Boolean;
    Int: Int64;
  end;

function ReadNumberText(const S: String): TNumberText;
{ S without the whitespace val(), isnumeric() and the trimming doors drop: space,
  tab, CR, LF, VT and FF, at both ends -- the set isspace() calls whitespace. Not
  SysUtils.Trim, which drops EVERY byte below 33 and so turned "5" + NUL into 5:
  a NUL is not whitespace, and text holding one is not a number. }
function TrimNumberSpace(const S: String): String;

// The UTF-8 codepoint layer --------------------------------------------------
{ ONE PLACE THAT KNOWS WHERE A CHARACTER STARTS, AND WHY IT LIVES HERE.

  docs/language-reference.md#strings -- "Strings are 1-based and Unicode-aware
  (character operations count codepoints)" -- is a promise made by the whole
  engine, not by one library. Three units have to keep it:

    PhosphorStrLib   len/left$/right$/mid$/reverse$/insert$/delete$/...
    PhosphorValue    the `string - n` operator, three lines below
    PhosphorVM       PRINT USING's '!' and '\...\' string fields

  Each of them used to measure and cut with Length() and Copy(), which are BYTE
  operations, and each produced a string that was not valid UTF-8: `"cafe"-1`
  with an accented e dropped one byte of a two-byte character and left the lead
  byte behind, so len() did not fall at all; PRINT USING's '!' wrote half a
  character to stdout. Only StrLib had a codepoint family, and it was private.

  So the family moves to the unit all three already depend on and nothing is
  duplicated. This is the ONLY place in the engine that decides where a
  character begins; a fourth caller reuses it rather than writing a fourth way
  to walk UTF-8. }

{ Byte index (1-based) of the start of each codepoint, plus a sentinel at
  Length(S)+1, so codepoint k spans Result[k] .. Result[k+1]-1. Every byte of S
  belongs to exactly one span, which is the invariant the slicers rely on:
  Utf8Left(S,k) + Utf8Right(S, Utf8Len(S)-k) is S for every k. The slicers
  WALK those same boundaries rather than build the table (one Int64 per byte):
  Utf8Advance answers the byte position ACount codepoints on from AFrom (a
  boundary), or Length(S)+1 if the string ends first; Utf8SuffixStart the byte
  position at which the last ACount codepoints begin, or 1. Counts are Int64 and
  positions SizeInt, so a string past 2 GiB is measured and cut whole. }
function Utf8Starts(const S: String): TInt64DynArray;
function Utf8Advance(const S: String; AFrom: SizeInt; ACount: Int64): SizeInt;
function Utf8SuffixStart(const S: String; ACount: Int64): SizeInt;
function Utf8Len(const S: String): Int64;
function Utf8Left(const S: String; ACount: Int64): String;
function Utf8Right(const S: String; ACount: Int64): String;
{ The UTF-8 encoding of one codepoint, CLAMPED TO THE ENCODABLE RANGE at both
  ends, and a surrogate (U+D800..U+DFFF, which UTF-8 may not encode) answered as
  U+FFFD. Used by chr$, string$ and the pad family, so a character above U+007F
  is emitted as its real multi-byte sequence and no argument can make it emit a
  sequence that UTF-8 does not have. }
function Utf8Char(ACode: Integer): String;

// Finiteness: the invariant, its tests, and its gate --------------------------
{ THE TESTS ARE BIT TESTS, AND THAT IS THE WHOLE POINT.

  A Double's exponent field is all ones for exactly two things: Infinity (zero
  fraction) and NaN (any other). Reading those bits is an integer operation, so
  it cannot signal. Asking the same question with a COMPARISON can, and did --
  see InI64Range below for the crash that taught it.

  IsFiniteD says "an ordinary number": neither NaN nor +/-Infinity. IsNanD
  separates the two cases when a caller needs different words for them. Neither
  ever raises, for any of the 2^64 bit patterns a Double can hold. }
{ IS THIS "ACCESS VIOLATION" REALLY AN ARITHMETIC FAULT? Only ever True on Apple
  silicon. There an unmasked floating-point trap arrives as SIGILL, not SIGFPE,
  and FPC (rtl/darwin/aarch64/sighnd.inc) turns SIGILL into run-time error 216,
  which SysUtils raises as EAccessViolation. Everything here that tells a value
  error from damaged memory by the exception's class would read it backwards: a
  catchable error on Windows and Linux would end the program on a Mac.

  The INSTRUCTION settles it. Bits 27..25 of an A64 instruction are 111 for
  "data processing, scalar floating point and SIMD", and nothing in that group
  touches memory; every load and store is in another. So a fault at one of those
  is arithmetic, whatever the class says. Ask from inside the except block that
  caught E: it reads ExceptAddr. }
function IsFpuTrap(E: Exception): Boolean;
{ E's message, or the one Intel gives when E is such a trap. }
function FaultText(E: Exception): String;
function IsFiniteD(const D: Double): Boolean;
function IsNanD(const D: Double): Boolean;
{ True unless V is a vkDouble holding a non-finite Double. Every other kind --
  int, string, handle, bool -- is finite by construction and answers True. }
function IsFiniteVal(const V: TValue): Boolean;
{ THE FINITENESS GATE, and the ONE supported way to put a computed or a read
  Double into a TValue. On a finite X it fills R and answers NoError; on Inf or
  NaN it leaves R empty and answers the catchable error the engine reports for
  that condition. Public so that every producer outside this unit -- the
  deserialiser, a host API, a library returning a computed Double -- can be one
  call away from meeting the invariant. }
function FiniteD(const AOp: String; const X: Double; out R: TValue): TPhosphorError;

// Arithmetic kernel (each returns an error; on success Result = NoError) ------
{ R MUST NOT ALIAS A OR B. `const` passes a TValue by reference and every
  operator begins by clearing R, so `ValAdd(x, y, x)` zeroes the operand it is
  about to read and answers for 0 instead. The VM never does this (it pops into
  separate locals), and this is written down because a probe written while
  reviewing these functions did, and quietly reported half its cases as safe. }
function Negate(const A: TValue; out R: TValue): TPhosphorError;
function ValAdd(const A, B: TValue; out R: TValue): TPhosphorError;
function ValSub(const A, B: TValue; out R: TValue): TPhosphorError;
function ValMul(const A, B: TValue; out R: TValue): TPhosphorError;
function ValDivReal(const A, B: TValue; out R: TValue): TPhosphorError;  // /
function ValDivInt(const A, B: TValue; out R: TValue): TPhosphorError;   // \
function ValMod(const A, B: TValue; out R: TValue): TPhosphorError;
function ValPow(const A, B: TValue; out R: TValue): TPhosphorError;      // ^ -> double
function ValCompare(Op: TCmpOp; const A, B: TValue; out R: TValue): TPhosphorError; // -> bool
function ValAnd(const A, B: TValue; out R: TValue): TPhosphorError;   // bool operands
function ValOr(const A, B: TValue; out R: TValue): TPhosphorError;
function ValNot(const A: TValue; out R: TValue): TPhosphorError;

// Variable typing (from the name suffix) and its storage rules ---------------
function VarTypeOf(const AName: String): TVarType;
function VarTypeName(T: TVarType): String;
function DefaultValue(T: TVarType): TValue;
// NoError if V may be stored into a variable of type T; Coerced is what to store
// (e.g. a Double rounded into an int% slot). It returns the ERROR rather than a
// bare False because the two ways a store can fail need different words: a wrong
// kind is a type mismatch, and a Double too large for an int% is an overflow.
function StoreCheck(T: TVarType; const V: TValue; out Coerced: TValue): TPhosphorError;

// True if D can be rounded/truncated into an Int64 without FPC's Round/Trunc/Floor
// raising EInvalidOp. NaN and +/-Inf answer False -- BY THE BIT TEST, which is
// checked first and cannot signal, NOT by "their comparisons are all False". That
// reasoning was written here, is wrong, and is what this whole guard layer exists
// to correct: the comparison's VALUE would indeed be False, but on a NaN the
// INSTRUCTION signals invalid-operation before there is a value, and that trap is
// unmasked while a program runs. A caller guards a Double->Int64 conversion with
// this and reports overflow as a catchable error instead of crashing the process.
function InI64Range(const D: Double): Boolean;
// Round D into an Int64, answering False instead of raising when it does not fit.
// USE THIS, never a bare Round/Trunc, on any Double that came from a program: an
// out-of-range Round raises EInvalidOp, which is a hardware trap and not an error
// value, and it killed the interpreter from five separate sites before this existed.
function TryD2I(const D: Double; out I: Int64): Boolean;

// Narrow a value that came FROM A PROGRAM into an index, a count or a size.
// SATURATING, never wrapping and never raising: an argument too large clamps to the
// type's limit, so the bounds check that follows rejects it instead of being handed
// a wrapped-around value that looks valid. NaN answers 0.
// Use these, never `ArgI32(v)`, on anything a program supplied.
//
// NaN STILL ANSWERS 0, AND THAT IS WHY THESE ALSO RAISE A FLAG. The saturation
// above is justified by "the bounds check that follows rejects it", and nobody had
// ever checked that such a check exists. For +/-Inf it does and the justification
// holds: High/Low sit outside every domain a library accepts, and a sweep of 81
// single-numeric-argument library functions with +/-Inf, one process per case
// through the documented host door, found not one silent answer. For a NaN the
// justification is FALSE. 0 is an ordinary in-range count, and the same sweep
// measured eight functions taking it and answering:
//
//   chr$ -> a byte 0 (a NUL spliced into a string)   bytestr$ -> a byte 0
//   hex$ / bin$ / oct$ -> "0"                        colortostr$ -> "Black"
//   pointer@ -> a live handle                        space$ -> ""
//
// where every one of them used to report a catchable error. NONE of the eight has
// a domain to bound -- every Int64 is a legal argument to them -- so no return
// value of this function can ever carry the fault. It has to be reported OUT OF
// BAND, and that is what NanNarrowed below is for.
//
// A FLAG AND NOT AN EXCEPTION, deliberately. Making these raise would report at
// every library call, because opCall wraps those in a net -- but the VM also calls
// ArgI64 directly at opSeekFile, outside any net. Measured: `seek #1, x` with a
// NaN x reports "seek: position must be 1 or more" catchably today (it was exit
// 217 before this unit's bit test replaced `d <> d`), and a raise would put it
// straight back to exit 217. A flag costs that site nothing.
function ArgI32(const V: TValue): Integer;
function ArgI64(const V: TValue): Int64;

// THE FLAG ArgI32/ArgI64 RAISE, and its contract: it means "an Arg* narrowing has
// met a NaN since this was last cleared", nothing more. It is per-thread, it is
// never cleared by the narrowers themselves, and reading it does not clear it.
// The consumer is TPhosphorRegistry's dispatch, which clears it before every
// library call and turns a raised flag into a catchable error naming that
// function -- so the report lands on the call that narrowed, and a narrowing with
// no consumer (opSeekFile) simply keeps its old, total behaviour.
function NanNarrowed: Boolean;
procedure SetNanNarrowed(AValue: Boolean);

// Checked Int64 primitives (exposed so libraries can test overflow-as-error) -
function TryAddI64(const A, B: Int64; out R: Int64): Boolean;
function TrySubI64(const A, B: Int64; out R: Int64): Boolean;
function TryMulI64(const A, B: Int64; out R: Int64): Boolean;
function TryNegI64(const A: Int64; out R: Int64): Boolean;

implementation

type
  { The same eight bytes seen as a number and as bits. Assigning a Double into
    it is a MOVE, not an arithmetic operation, so it never signals -- which is
    what lets the tests below look at a NaN without touching it. }
  TDoubleBits = packed record
    case Boolean of
      False: (D: Double);
      True:  (Q: QWord);
  end;

const
  ExpMask   = QWord($7FF0000000000000);   // the exponent field, all ones
  FracMask  = QWord($000FFFFFFFFFFFFF);   // the fraction field

var
  InvariantFS: TFormatSettings;

threadvar
  { See NanNarrowed in the interface. Per-thread because two engines on two
    threads must not read each other's narrowings, and because this unit was
    thread-safe before this flag existed (its only other global, InvariantFS, is
    written once at initialization and read-only afterwards) and has to stay so. }
  FNanNarrowed: Boolean;

function NanNarrowed: Boolean;
begin
  Result := FNanNarrowed;
end;

procedure SetNanNarrowed(AValue: Boolean);
begin
  FNanNarrowed := AValue;
end;

function IsFpuTrap(E: Exception): Boolean;
{$IF defined(DARWIN) and defined(CPUAARCH64)}
var
  at: PtrUInt;
begin
  Result := False;
  if not (E is EAccessViolation) then Exit;
  at := PtrUInt(ExceptAddr);
  if (at = 0) or ((at and 3) <> 0) then Exit;
  try
    Result := ((PLongWord(at)^ shr 25) and 7) = 7;
  except
    Result := False;     // the program jumped to an address that is not code
  end;
end;
{$ELSE}
begin
  Result := False;
end;
{$ENDIF}

function FaultText(E: Exception): String;
begin
  if IsFpuTrap(E) then Result := 'Invalid floating point operation'
  else Result := E.Message;
end;

function IsFiniteD(const D: Double): Boolean;
var b: TDoubleBits;
begin
  b.D := D;
  Result := (b.Q and ExpMask) <> ExpMask;
end;

function IsNanD(const D: Double): Boolean;
var b: TDoubleBits;
begin
  b.D := D;
  Result := ((b.Q and ExpMask) = ExpMask) and ((b.Q and FracMask) <> 0);
end;

function IsFiniteVal(const V: TValue): Boolean;
begin
  Result := (V.Kind <> vkDouble) or IsFiniteD(V.Num);
end;

function ValDouble(const X: Double): TValue;
begin
  Result := Default(TValue);
  Result.Kind := vkDouble;
  Result.Num := X;
end;

function TryD2I(const D: Double; out I: Int64): Boolean;
begin
  I := 0;
  Result := InI64Range(D);
  if Result then I := Round(D);
end;

function ArgI64(const V: TValue): Int64;
var d: Double;
begin
  if V.Kind = vkInt then Exit(V.Int);     // exact: no trip through Double
  d := AsDouble(V);
  { `d <> d` WAS THE NaN TEST HERE, and it is the bug this whole guard layer is
    about: the VALUE compares unequal to itself, but the INSTRUCTION that asks
    signals invalid-operation first, and that trap is unmasked while a program
    runs. So the line documented as "NaN answers 0" killed the process instead.
    The bit test cannot signal, and answers the same 0.

    AND THE 0 IS RECORDED, because it is a value the caller's bounds check
    accepts. Removing the trap removed the only report eight library functions
    ever had; the flag is that report, and it costs this function one store on a
    path a correct program never takes. See NanNarrowed in the interface. }
  if IsNanD(d) then
  begin
    FNanNarrowed := True;
    Exit(0);
  end;
  // Past the NaN, ordered comparison is safe again: an infinity compares
  // cleanly, and saturates to the limit it is on the far side of.
  if d >= 9223372036854775808.0 then Result := High(Int64)
  else if d <= -9223372036854775808.0 then Result := Low(Int64)
  else Result := Round(d);
end;

function ArgI32(const V: TValue): Integer;
var i: Int64;
begin
  i := ArgI64(V);
  if i > High(Integer) then Result := High(Integer)
  else if i < Low(Integer) then Result := Low(Integer)
  else Result := Integer(i);
end;

{ THE FINITENESS GATE. Every double-producing operator returns through here.

  IEEE-754 answers an overflow with Infinity and an undefined form with NaN.
  Phosphor answers with a CATCHABLE ERROR instead, for the same reason integer
  overflow is an error rather than a silent promotion (decisions.md): a value the
  program cannot represent should stop the program, not travel through it. The
  consequence is an invariant the rest of the engine can rely on --

      no TValue ever holds a non-finite Double.

  which is what makes it safe to leave the invalid-operation trap unmasked while
  a program runs: Inf and NaN cannot enter the value space, so they cannot reach
  a later operation and raise there.

  THAT INVARIANT IS A CLAIM ABOUT PRODUCERS, AND IT WAS BEING MADE ON TRUST. It
  holds only if every route into the value space passes through here, and the
  routes are not all in this file: the lexer (a literal), the .pbc reader (eight
  bytes from a file), INPUT (text from a user), a library's computed result, and
  a host calling into the engine with arguments of its own. Each has to gate its
  own door -- and one of them, the constant pool, was not gating it, so a single
  flipped bit in a shipped .pbc put a NaN into a program and the first `if x < 1`
  killed the process.

  A door left open must therefore not be fatal. The invariant is defended from
  BOTH ends: this gate keeps a non-finite Double out of every result, and
  FiniteOperand (below) keeps one out of every operand, so a value that gets in
  anyway is reported by the next OPERATOR that meets it instead of trapping in
  it. The unmasked trap stays unmasked, and stays unreachable.

  AN OPERATOR IS NOT THE ONLY THING A NaN CAN MEET, AND SAYING OTHERWISE WAS
  THIS UNIT'S OWN WORST CLAIM. What it usually meets first is a LIBRARY
  ARGUMENT -- ArgI32/ArgI64 -- and those are total by contract: they saturate and
  report nothing. Measured 2026-09-07 through the documented host door, one
  process per case: of 81 single-numeric-argument library functions given a NaN,
  eight answered a wrong value with no error at all, because the NaN reached a
  narrower and not an operator. That third defence is now written down where it
  belongs (see ArgI32/ArgI64 and NanNarrowed), and this paragraph exists so the
  claim above is never again read as covering doors it does not cover. }
function FiniteD(const AOp: String; const X: Double; out R: TValue): TPhosphorError;
begin
  if IsFiniteD(X) then
  begin
    R := ValDouble(X);
    Exit(NoError());
  end;
  R := Default(TValue);
  if IsNanD(X) then
    Result := MakeError(peRuntime, AOp + ' has no numeric result')
  else
    Result := MakeError(peIntOverflow, 'floating point overflow in ' + AOp);
end;

{ THE OPERAND GATE -- the other half of the invariant, and the half that was
  missing.

  FiniteD keeps a non-finite Double out of the RESULT of an operation. Nothing
  kept one out of an OPERAND, and the gate is worthless without it: a value that
  entered the space some other way -- a .pbc constant pool, a host handing the
  engine an argument -- reaches an operator that then executes `Inf - Inf` or
  `NaN < 1` and takes the whole process down before FiniteD is ever called. The
  crash is not in the arithmetic; it is in the COMPARISON, and no result check
  can be reached from behind one.

  So every operator below asks this first, and answers a catchable error with
  the same code FiniteD would have used for the same condition: peRuntime for a
  NaN, peIntOverflow for an infinity. `on error goto` sees one vocabulary either
  way.

  THE GATE IS THE PRIMARY DEFENCE AND THE NET BELOW IS THE SECOND ONE, and they
  are not alternatives. The gate is what gives a good message -- "^ was given a
  value that is not a number" instead of "invalid floating point operation" --
  and it is what removes the poison instead of postponing it. The net exists for
  the case the gate cannot see: an FPU trap raised by an operation on two
  perfectly finite operands. See TrappedInOperator. }
function FiniteOperand(const AOp: String; const V: TValue): TPhosphorError;
begin
  Result := NoError();
  if V.Kind <> vkDouble then Exit;
  if IsFiniteD(V.Num) then Exit;
  if IsNanD(V.Num) then
    Result := MakeError(peRuntime, AOp + ' was given a value that is not a number')
  else
    Result := MakeError(peIntOverflow, AOp + ' was given an infinite value');
end;

function FiniteOperands(const AOp: String; const A, B: TValue): TPhosphorError;
begin
  Result := FiniteOperand(AOp, A);
  if IsError(Result) then Exit;
  Result := FiniteOperand(AOp, B);
end;

{ THE NET, AND WHY THIS UNIT NEEDS ONE EVEN THOUGH ITS OPERATORS ARE TOTAL.

  The unit header promises that errors are RETURNED, never raised. Until this
  function existed that promise was CONDITIONAL on an FPU mask installed by a
  different unit: TPhosphorVM.Run and RunFrom add exOverflow to the mask, which
  is what turns `1e308 * 10` into +Inf for FiniteD to report. TPhosphorVM's
  callback entry point does not install it, so the DOCUMENTED EMBEDDING PATTERN
  (docs/embedding.md: Prepare, then CallFunction) runs the very same operators
  with overflow UNMASKED. Measured on 2026-09-07, one case per process:

    x * 10        EOverflow, exit 217, unhandled
    x ^ 400       EOverflow, exit 217, unhandled
    x + x         EOverflow, exit 217, unhandled
    x / 1e-10     EOverflow, exit 217, unhandled

  all with x = 1e308 and every operand finite -- so the operand gate is not
  even reached, and there is no NaN anywhere in the story. The same expressions
  inside Run report `floating point overflow in *` catchably. One engine, two
  behaviours, decided by which door the host came in.

  A unit cannot promise "never raises" and then rely on a mask its caller
  happened to install. So the arithmetic operators carry a net, and the net
  answers the SAME error the masked path answers -- peIntOverflow with FiniteD's
  own wording -- so the two doors agree instead of differing.

  WHAT IT DOES NOT DO. It does not replace the operand gate: a net cannot say
  which operand was bad, and it would leave the poison in the value space for
  the next operator to trap on. Every message a program actually sees still
  comes from the gate; this only ever fires where the gate has nothing to look
  at. Nor does it recover the VALUE an unmasked underflow or inexact would have
  produced -- the trap fires before the result exists, so there is nothing to
  return but an error.

  ITS SCOPE IS exOverflow, and that is a deliberate limit rather than an
  oversight. Overflow is the one FPU trap FPC leaves unmasked by default, so it
  is the one a host actually meets. UNDERFLOW, DENORMAL and INEXACT are masked
  both by FPC's startup default and by Run, and a host that unmasks them has a
  process in which FPC's own FloatToStr cannot format a Double -- measured
  2026-09-07: with exPrecision unmasked, a bare `AsDouble(ValInt(High(Int64)))`
  exits 217, before any operator is entered. The net turns the operators' share
  of that into a catchable error (with EInvalidOp's wording, which is what FPC
  reports an inexact trap as); it does not and cannot make the configuration
  work. ValCompare, AsDouble and TryD2I stay outside the net for the same
  reason -- see the comment on ValCompare.

  COST, MEASURED RATHER THAN ASSUMED. 3,000,000 iterations of a loop that does
  nothing but arithmetic (`x = x * c`, `s = s + x`, `n = n + 1`), best of eleven
  runs of bin\phosphor.exe:

    no net                                     4.771 s
    net in a wrapper around each operator      5.139 s   (+7.7%)
    net inside each operator's own body        4.892 s   (+2.5%)

  Which is why it is written the third way. The first way is the tidier diff and
  costs three times as much: the extra CALL is most of the price, not the try
  block -- FPC 3.2.2 on x86_64-win64 uses table-driven SEH, so entering a try
  emits no instructions. 2.5% on a loop that is 100% arithmetic is the ceiling,
  not the typical cost; a program that also touches strings, files or the
  registry pays proportionally less. }
{ IT CATCHES ARITHMETIC FAULTS AND NOTHING ELSE. Each operator's handler names
  EMathError (EInvalidOp, EZeroDivide, EOverflow, EUnderflow) and EIntError
  (EDivByZero, ERangeError, EIntOverflow) -- sysutilh.inc:143-153 -- and not
  their common ancestor and not Exception.

  A net that caught Exception would also swallow EOutOfMemory from a string
  concatenation, EAccessViolation, and EStackOverflow, and report each of them
  as "+ could not be computed". Those are not arithmetic faults, they are not
  this unit's to answer for, and turning them into a catchable BASIC error would
  let a program carry on inside a process that is already broken. They propagate
  exactly as they did before the net existed: to opCall's net if a library call
  is on the stack, and to the host otherwise. }
function TrappedInOperator(const AOp: String; E: Exception;
                           out R: TValue): TPhosphorError;
begin
  R := Default(TValue);
  if E is EOverflow then
    // FiniteD's exact wording for the same condition, so `on error goto` reads
    // one vocabulary whether the mask was installed or not.
    Result := MakeError(peIntOverflow, 'floating point overflow in ' + AOp)
  else if E is EZeroDivide then
    Result := MakeError(peDivByZero, 'division by zero in ' + AOp)
  else if E is EInvalidOp then
    Result := MakeError(peRuntime, AOp + ' has no numeric result')
  else if E is EAccessViolation then
  begin
    { An IsFpuTrap, which does not say which kind it was. The operators refuse a
      non-finite operand and a zero divisor before they compute, so what is left
      is an overflow -- except for mod, whose result is never larger than its
      operands. }
    if AOp = 'mod' then
      Result := MakeError(peRuntime, AOp + ' has no numeric result')
    else
      Result := MakeError(peIntOverflow, 'floating point overflow in ' + AOp);
  end
  else
    Result := MakeError(peRuntime, AOp + ' could not be computed: ' + E.Message);
end;

function ValInt(const X: Int64): TValue;
begin
  Result := Default(TValue);
  Result.Kind := vkInt;
  Result.Int := X;
end;

function ValStr(const S: String): TValue;
begin
  Result := Default(TValue);
  Result.Kind := vkString;
  Result.Str := S;
end;

function ValBool(const B: Boolean): TValue;
begin
  Result := Default(TValue);
  Result.Kind := vkBool;
  Result.Bl := B;
end;

function ValHandle(const H: Int64): TValue;
begin
  Result := Default(TValue);
  Result.Kind := vkHandle;
  Result.Hnd := H;
end;

function IsNumeric(const V: TValue): Boolean; inline;
begin
  Result := (V.Kind = vkInt) or (V.Kind = vkDouble);
end;

procedure CopyCell(ADst, ASrc: PPhosphorValue); inline;
begin
  if (Pointer(ASrc^.Str) <> nil) or (Pointer(ADst^.Str) <> nil) then
    ADst^.Str := ASrc^.Str;
  ADst^.Kind := ASrc^.Kind;
  ADst^.Num := ASrc^.Num;
  ADst^.Int := ASrc^.Int;
  ADst^.Hnd := ASrc^.Hnd;
  ADst^.Bl := ASrc^.Bl;
end;

function AsDouble(const V: TValue): Double;
begin
  if V.Kind = vkInt then
    Result := V.Int
  else
    Result := V.Num;
end;

function KindName(K: TValueKind): String;
begin
  case K of
    vkDouble: Result := 'number';
    vkString: Result := 'string';
    vkInt:    Result := 'int';
    vkHandle: Result := 'handle';
    vkBool:   Result := 'bool';
  else
    Result := '?';
  end;
end;

{ What FloatToStrF(V, ffGeneral, APrecision, 0) would answer if Win64 did not
  clamp APrecision to 15 -- see NumToInv below for why that clamp is the whole
  defect. The digits come from Str(V:APrecision+7), which is the spelling
  FloatToStrFIntl itself uses (sysstr.inc:1447, one line under the clamp at
  :1442) and the one door the clamp does not stand in; the rest is the RTL's own
  shape rule, restated: a plain decimal while the decimal exponent is above -6
  and below the digit count, an exponent form otherwise, trailing zeros and a
  trailing point dropped. Restating the rule rather than inventing one is what
  keeps the answer readable -- 0.1 + 0.2 reads 0.30000000000000004 and not
  3.0000000000000004E-001.

  KEEPING THE SHAPE RULE IS NOT KEEPING THE SHAPE, and an earlier version of
  this comment claimed it was: it said the ladder differs from FloatToStr in
  DIGITS and never in FORM, three lines under the rule that makes that
  impossible. The rule's upper bound IS the digit count, and this ladder raised
  it from 15 to 17, so the notation moves in three places and nowhere else.
  Measured against the pristine FloatToStr call this replaced:

    decimal exponent 15 or 16, falling to rung 2 -- exponent form becomes a
    plain decimal. 93.96% of 500000 Doubles drawn uniformly from that band;
    -9.74341031869614E16 is now -97434103186961376. config.md documents this
    one by example, because a plain integer is the form a person can edit.

    the 8 Doubles just under 1e15 that FloatToStr still spells 1E15 (4 of each
    sign; this set was walked to exhaustion, not sampled) -- also exponent to
    plain: 1E15 becomes 999999999999999.5, .62, .75 or .88.

    the 6 just under 1e-5 that it still spells 0.00001 (3 of each sign,
    likewise exhaustive) -- these go the OTHER way, plain to exponent, because
    their true decimal exponent is -6: 0.00001 becomes 9.9999999999999957E-6,
    9.9999999999999974E-6 or 9.9999999999999991E-6.

  Both boundary sets move because rounding to 15 digits carried the value across
  a threshold the value itself is not across. Outside the three, nothing moves:
  400000 random bit patterns produced 1237 form changes and all 1237 were inside
  them.

  WHAT IS STRUCTURAL is the clause that sentence was reaching for. A value whose
  15-digit text already reads back does not change at all -- rung 1 IS
  FloatToStr and the ladder exits on it -- so every form change above belongs to
  a value that did not round-trip, which is why no existing golden moved.

  APrecision is a parameter because the shape rule is stated in terms of it, but
  17 is the only precision the ladder asks for; a 16-digit rung was measured and
  removed, and NumToInv says why. Only ever called for a finite V, and only
  after FloatToStr has been tried. }
function GeneralAt(const V: Double; APrecision: Integer): String;
var
  raw, digits, frac: String;
  neg: Boolean;
  e, esign, p, i: Integer;
begin
  Str(V:APrecision + 7, raw);
  raw := Trim(raw);
  p := Pos('E', raw);
  if p = 0 then Exit(raw);              // a special; nothing to reshape
  neg := raw[1] = '-';
  if neg then
  begin
    Delete(raw, 1, 1);
    Dec(p);
  end;
  // the exponent, read digit by digit: Str always writes a sign and three
  // digits there, and reading it with StrToInt would be the one line in this
  // function able to raise
  esign := 1;
  i := p + 1;
  if raw[i] = '-' then begin esign := -1; Inc(i); end
  else if raw[i] = '+' then Inc(i);
  e := 0;
  while i <= Length(raw) do
  begin
    e := e * 10 + (Ord(raw[i]) - Ord('0'));
    Inc(i);
  end;
  e := e * esign;
  digits := Copy(raw, 1, p - 1);
  i := Pos('.', digits);
  if i > 0 then Delete(digits, i, 1);
  while (Length(digits) > 1) and (digits[Length(digits)] = '0') do
    SetLength(digits, Length(digits) - 1);
  if digits = '0' then
    e := 0                              // every zero digit: the value IS zero
  else
    while (Length(digits) > 1) and (digits[1] = '0') do
    begin
      Delete(digits, 1, 1);
      Dec(e);
    end;
  if (e > -6) and (e < APrecision) then
  begin
    if e >= Length(digits) - 1 then
      Result := digits + StringOfChar('0', e - Length(digits) + 1)
    else if e >= 0 then
      Result := Copy(digits, 1, e + 1) + '.' + Copy(digits, e + 2, MaxInt)
    else
      Result := '0.' + StringOfChar('0', -e - 1) + digits;
  end
  else
  begin
    frac := Copy(digits, 2, MaxInt);
    if frac <> '' then frac := '.' + frac;
    Result := Copy(digits, 1, 1) + frac + 'E' + IntToStr(e);
  end;
  if neg then Result := '-' + Result;
end;

{ --- the exact half of ReadNumberText ----------------------------------------
  A big natural number as little-endian 32-bit limbs with no zero limb on top;
  the empty array is zero. Only what the reader needs: multiply-add by a small
  number, a power of five, shifts, compare and subtract. }
type
  TBigNat = array of DWord;

const
  { 5^0 .. 5^13 and 10^0 .. 10^9: the largest powers that fit one limb. }
  Pow5Limb: array[0..13] of DWord = (1, 5, 25, 125, 625, 3125, 15625, 78125,
    390625, 1953125, 9765625, 48828125, 244140625, 1220703125);
  Pow10Limb: array[0..9] of DWord = (1, 10, 100, 1000, 10000, 100000, 1000000,
    10000000, 100000000, 1000000000);
  { Significant digits kept before the sticky digit. A midpoint between two
    Doubles needs at most 768 (an odd 54-bit number times 5^1075 at the bottom
    of the subnormals); see the header of ReadNumberText. }
  NumTextMaxSig = 800;

var
  { 10^0 .. 10^22, each EXACT: built by multiplying by ten at initialization, not
    written as literals, because a literal would be read by the compiler's own
    text-to-float -- the routine this unit exists to stop trusting. Every power up
    to 10^22 is exactly representable and each product of two exact values that
    is itself representable is exact, so no step rounds. }
  Pow10Exact: array[0..22] of Double;

procedure InitPow10Exact;
var i: Integer;
begin
  Pow10Exact[0] := 1;                    // integers, not real literals: see above
  for i := 1 to High(Pow10Exact) do Pow10Exact[i] := Pow10Exact[i - 1] * 10;
end;

procedure BigTrim(var A: TBigNat);
var n: Integer;
begin
  n := Length(A);
  while (n > 0) and (A[n - 1] = 0) do Dec(n);
  if n <> Length(A) then SetLength(A, n);
end;

procedure BigMulAdd(var A: TBigNat; AMul, AAdd: DWord);
var
  i: Integer;
  carry: QWord;
begin
  carry := AAdd;
  for i := 0 to High(A) do
  begin
    carry := QWord(A[i]) * AMul + carry;
    A[i] := DWord(carry and $FFFFFFFF);
    carry := carry shr 32;
  end;
  if carry <> 0 then
  begin
    SetLength(A, Length(A) + 1);
    A[High(A)] := DWord(carry);
  end;
end;

procedure BigMulPow5(var A: TBigNat; AExp: Integer);
begin
  while AExp >= 13 do
  begin
    BigMulAdd(A, Pow5Limb[13], 0);
    Dec(AExp, 13);
  end;
  if AExp > 0 then BigMulAdd(A, Pow5Limb[AExp], 0);
end;

function BigBitLen(const A: TBigNat): Integer;
var top: DWord;
begin
  if Length(A) = 0 then Exit(0);
  top := A[High(A)];
  Result := High(A) * 32;
  while top <> 0 do
  begin
    Inc(Result);
    top := top shr 1;
  end;
end;

procedure BigShl(var A: TBigNat; ABits: Integer);
var
  w, b, i, old: Integer;
begin
  if (Length(A) = 0) or (ABits <= 0) then Exit;
  w := ABits div 32;
  b := ABits mod 32;
  old := Length(A);
  SetLength(A, old + w + 1);
  if b = 0 then
  begin
    A[old + w] := 0;
    for i := old - 1 downto 0 do A[i + w] := A[i];
  end
  else
  begin
    // top down, so every limb is read before anything is written over it
    A[old + w] := A[old - 1] shr (32 - b);
    for i := old - 1 downto 1 do
      A[i + w] := DWord((QWord(A[i]) shl b) and $FFFFFFFF) or (A[i - 1] shr (32 - b));
    A[w] := DWord((QWord(A[0]) shl b) and $FFFFFFFF);
  end;
  for i := 0 to w - 1 do A[i] := 0;
  BigTrim(A);
end;

procedure BigShr1(var A: TBigNat);
var i: Integer;
begin
  for i := 0 to High(A) - 1 do
    A[i] := (A[i] shr 1) or DWord((QWord(A[i + 1]) and 1) shl 31);
  if Length(A) > 0 then A[High(A)] := A[High(A)] shr 1;
  BigTrim(A);
end;

function BigCmp(const A, B: TBigNat): Integer;
var i: Integer;
begin
  if Length(A) <> Length(B) then
  begin
    if Length(A) > Length(B) then Exit(1) else Exit(-1);
  end;
  for i := High(A) downto 0 do
    if A[i] <> B[i] then
    begin
      if A[i] > B[i] then Exit(1) else Exit(-1);
    end;
  Result := 0;
end;

{ A := A - B, for A >= B. }
procedure BigSub(var A: TBigNat; const B: TBigNat);
var
  i: Integer;
  d, borrow: Int64;
begin
  borrow := 0;
  for i := 0 to High(A) do
  begin
    d := Int64(A[i]) - borrow;
    if i <= High(B) then d := d - Int64(B[i]);
    if d < 0 then
    begin
      d := d + Int64($100000000);
      borrow := 1;
    end
    else
      borrow := 0;
    A[i] := DWord(d);
  end;
  BigTrim(A);
end;

function TrimNumberSpace(const S: String): String;
var
  a, b: Integer;
begin
  a := 1;
  b := Length(S);
  while (a <= b) and (S[a] in [' ', #9, #10, #11, #12, #13]) do Inc(a);
  while (b >= a) and (S[b] in [' ', #9, #10, #11, #12, #13]) do Dec(b);
  if (a = 1) and (b = Length(S)) then Result := S
  else Result := Copy(S, a, b - a + 1);
end;

function ReadNumberText(const S: String): TNumberText;
const
  SignBit = QWord($8000000000000000);
var
  n, p, intStart, nInt, fracStart, nFrac, total, first, last, sigLen, keep,
    k, cnt, i, L, sh: Integer;
  neg, hasDot, hasExp, eneg, sticky: Boolean;
  expv, E, top, e2, biased: Int64;
  acc, lim, q, m, rb, t: QWord;
  chunk: DWord;
  num, den: TBigNat;
  dv: Double;
  bits: TDoubleBits;

  { Digit K (0-based) of the run the integer and fraction parts make together. }
  function DigitAt(K: Integer): Integer;
  begin
    if K < nInt then Result := Ord(S[intStart + K]) - Ord('0')
    else Result := Ord(S[fracStart + K - nInt]) - Ord('0');
  end;

  function IsDig(P: Integer): Boolean;
  begin
    Result := (P <= n) and (S[P] >= '0') and (S[P] <= '9');
  end;

begin
  Result := Default(TNumberText);
  n := Length(S);
  p := 1;
  neg := False;
  if (p <= n) and ((S[p] = '+') or (S[p] = '-')) then
  begin
    neg := S[p] = '-';
    Inc(p);
  end;
  intStart := p;
  while IsDig(p) do Inc(p);
  nInt := p - intStart;
  fracStart := p;
  nFrac := 0;
  hasDot := False;
  if (p <= n) and (S[p] = '.') then
  begin
    hasDot := True;
    Inc(p);
    fracStart := p;
    while IsDig(p) do Inc(p);
    nFrac := p - fracStart;
  end;
  if nInt + nFrac = 0 then
  begin
    Result.Stop := p;                      // no digit at all: "", "-", ".", "e5"
    Exit;
  end;
  expv := 0;
  hasExp := False;
  if (p <= n) and ((S[p] = 'e') or (S[p] = 'E')) then
  begin
    Inc(p);
    eneg := False;
    if (p <= n) and ((S[p] = '+') or (S[p] = '-')) then
    begin
      eneg := S[p] = '-';
      Inc(p);
    end;
    if not IsDig(p) then
    begin
      Result.Stop := p;                    // "1e", "1e+", "1ex"
      Exit;
    end;
    { SATURATED, not overflowed: past 10^11 the exponent's own digits cannot
      change the answer (a text is at most 2^31 bytes, so no run of zeros can
      bring an exponent that size back into range), and they are still READ, so
      a stray byte after them is still refused. }
    while IsDig(p) do
    begin
      if expv < 100000000000 then expv := expv * 10 + (Ord(S[p]) - Ord('0'));
      Inc(p);
    end;
    if eneg then expv := -expv;
    hasExp := True;
  end;
  if p <= n then
  begin
    Result.Stop := p;                      // a byte the grammar has no place for
    Exit;
  end;
  Result.Ok := True;

  // A plain integer that fits an Int64 is also answered exactly as one.
  if not (hasDot or hasExp) then
  begin
    lim := QWord(High(Int64)) + QWord(Ord(neg));
    acc := 0;
    Result.IsInt := True;
    for i := intStart to intStart + nInt - 1 do
    begin
      k := Ord(S[i]) - Ord('0');
      if acc > (lim - QWord(k)) div 10 then
      begin
        Result.IsInt := False;
        Break;
      end;
      acc := acc * 10 + QWord(k);
    end;
    if Result.IsInt then
    begin
      if not neg then Result.Int := Int64(acc)
      else if acc = 0 then Result.IsInt := False     // "-0": a Double, signed
      else Result.Int := -Int64(acc - 1) - 1;        // reaches Low(Int64) safely
    end;
  end;

  // The significant digits: the run without its leading and trailing zeros.
  total := nInt + nFrac;
  first := 0;
  while (first < total) and (DigitAt(first) = 0) do Inc(first);
  bits.Q := 0;
  if first = total then
  begin
    if neg then bits.Q := SignBit;         // a zero, with its sign
    Result.Value := bits.D;
    Exit;
  end;
  last := total - 1;
  while DigitAt(last) = 0 do Dec(last);
  sigLen := last - first + 1;
  // value = (those digits as an integer) * 10^E, and lies in [10^(top-1), 10^top)
  E := expv - nFrac + (total - 1 - last);
  top := E + sigLen;
  if top >= 310 then                       // >= 10^309, past every Double
  begin
    bits.Q := ExpMask;
    if neg then bits.Q := bits.Q or SignBit;
    Result.Value := bits.D;
    Exit;
  end;
  if top <= -324 then                      // < 10^-324, under half the least subnormal
  begin
    if neg then bits.Q := SignBit;
    Result.Value := bits.D;
    Exit;
  end;

  // Clinger's fast path: an exact integer and an exact power of ten, one rounding.
  if (sigLen <= 15) and (E >= -22) and (E <= 22) then
  begin
    acc := 0;
    for k := first to last do acc := acc * 10 + QWord(DigitAt(k));
    dv := Int64(acc);                      // < 10^15 < 2^53: exact
    if E >= 0 then dv := dv * Pow10Exact[E]
    else dv := dv / Pow10Exact[-E];
    if neg then dv := -dv;
    Result.Value := dv;
    Exit;
  end;

  // The exact path. The digits, cut with a sticky 1 if there are too many.
  keep := sigLen;
  sticky := sigLen > NumTextMaxSig;
  if sticky then keep := NumTextMaxSig;
  num := nil;
  k := first;
  while k < first + keep do
  begin
    chunk := 0;
    cnt := 0;
    while (cnt < 9) and (k < first + keep) do
    begin
      chunk := chunk * 10 + DWord(DigitAt(k));
      Inc(k);
      Inc(cnt);
    end;
    BigMulAdd(num, Pow10Limb[cnt], chunk);
  end;
  if sticky then
  begin
    BigMulAdd(num, 10, 1);
    E := E + (sigLen - keep) - 1;
  end;
  { value = num * 10^E = num * 5^E * 2^E. The power of five goes into num or den;
    the power of two only moves the binary exponent. }
  SetLength(den, 1);
  den[0] := 1;
  if E >= 0 then BigMulPow5(num, Integer(E)) else BigMulPow5(den, Integer(-E));
  { Scale so the quotient has 55 or 56 bits: num/den lies strictly between
    2^(bn-bd-1) and 2^(bn-bd+1), so after 2^-s it lies in (2^54, 2^56). }
  e2 := BigBitLen(num) - BigBitLen(den) - 55;
  if e2 < 0 then BigShl(num, Integer(-e2)) else BigShl(den, Integer(e2));
  e2 := e2 + E;                            // value = (q + rem/den) * 2^e2
  // Long division, one quotient bit at a time: q < 2^56, so 57 steps.
  BigShl(den, 56);
  q := 0;
  for i := 56 downto 0 do
  begin
    if BigCmp(num, den) >= 0 then
    begin
      BigSub(num, den);
      q := q or (QWord(1) shl i);
    end;
    if i > 0 then BigShr1(den);
  end;
  sticky := Length(num) > 0;               // a non-zero remainder
  // Keep 53 bits -- fewer at the bottom of the subnormals -- and round.
  L := 0;
  t := q;
  while t <> 0 do
  begin
    Inc(L);
    t := t shr 1;
  end;
  sh := L - 53;
  if e2 + sh < -1074 then sh := Integer(-1074 - e2);
  if sh >= 58 then                         // under 2^-1076: rounds to zero
  begin
    if neg then bits.Q := SignBit;
    Result.Value := bits.D;
    Exit;
  end;
  e2 := e2 + sh;                           // the exponent of the kept lowest bit
  m := q shr sh;
  rb := (q shr (sh - 1)) and 1;
  if (q and ((QWord(1) shl (sh - 1)) - 1)) <> 0 then sticky := True;
  if (rb = 1) and (sticky or ((m and 1) = 1)) then Inc(m);    // half-even
  if m = QWord(1) shl 53 then
  begin
    m := QWord(1) shl 52;
    Inc(e2);
  end;
  if m >= QWord(1) shl 52 then
  begin
    biased := e2 + 1075;
    if biased >= 2047 then bits.Q := ExpMask
    else bits.Q := (QWord(biased) shl 52) or (m and FracMask);
  end
  else
    bits.Q := m;                           // a subnormal: e2 is -1074
  if neg then bits.Q := bits.Q or SignBit;
  Result.Value := bits.D;
end;

{ THE READ THAT DECIDES IS THE ONE THE CALLERS USE. ReadNumberText is what a
  literal, val(), isnumeric() and `input #` all read number text with, so the
  ladder below asks it whether a spelling comes back. Verifying a round trip with
  a reader no caller uses is how a check passes while the thing it checks is
  wrong.

  AND THAT READER IS CORRECTLY ROUNDED, which is what makes the promise bigger
  than this build. Until 2026-10-09 the check was TryStrToFloat -- FPC's Val,
  which can answer a Double one ulp from the nearest -- so a spelling it accepted
  was text PHOSPHOR read back, not text every reader in the world resolves the
  same way. Measured then against a correctly-rounded oracle over 474393 Doubles:
  9 of the ladder's answers named the neighbouring Double, all 9 off the
  FloatToStr rung, and the Linux build (where ValReal is Extended and Val narrows
  an 80-bit intermediate) read 14 of 746198 Windows spellings as the value next
  door. Asked of a correctly-rounded reader, a rung-1 spelling is kept only when
  it names V for EVERY such reader -- Python's float(), C's strtod, and this
  engine on either OS -- and those few now fall through to rung 2.
  tests/number_text_sweep.py reads str$ of 102740 Doubles back through float()
  and through val() on every run.

  WHAT IS STILL PLATFORM-DEPENDENT IS THE SPELLING, NOT THE VALUE. ValReal is the
  WRITER's parameter too: str_real takes d: ValReal and rounds in valReal locals
  (real2str.inc:27), so the digits FloatToStr and Str(V:24) produce can differ
  between Win64 and Linux x86-64 -- measured before this reader, 670 of 578913
  rung-2 values and 4 of 167271 rung-1 values were spelled differently, every
  pair naming the same Double. Each spelling is still verified by the same
  correctly-rounded reader on its own machine, so both read back everywhere; a
  text file carried between the two is not guaranteed byte-identical. A 17-digit
  spelling is the fragile thing to pin: a new text pin belongs on a value spelled
  by both builds and compared, the way 3.1415926535897931, 0.33333333333333331,
  0.30000000000000004 and every short form tests/suite/67_number_text_roundtrip.bas
  and tests/probe_value.lpr pin were.

  A text that does not parse at all is not a round trip either: Ok is asked
  before Value is read. }
function ReadsBackAs(const S: String; const V: Double): Boolean;
var
  back: TNumberText;
begin
  back := ReadNumberText(S);
  Result := back.Ok and (CompareByte(back.Value, V, SizeOf(Double)) = 0);
end;

{ A NUMBER MUST COME BACK AS THE NUMBER THAT WENT IN, and FloatToStr alone
  cannot promise that. It formats a Double with 15 significant digits where an
  IEEE double needs 17, so the engine printed text that read back as a DIFFERENT
  number: x = x * 1.0000001 + 0.000000123 over 200 iterations changed 196 of
  them through val(str$(x)) and 196 through val("" + x), and the two values
  print identically, so no amount of reading output finds it. Worse than a lost
  digit, str$(MaxDouble) emitted 1.79769313486232E308 -- rounded UP past the
  largest Double there is -- and the engine's own val() then refused its own
  output as not finite. All three text paths shared the one fault: str$/stri$,
  print / println / print # / concatenation, and the config writer.

  THE OBVIOUS REPAIR DOES NOT WORK, AND THE MEASUREMENT SAYS SO. FloatToStrF
  with ffGeneral and Precision 17 is capped: sysstr.inc declares maxdigits = 17
  only under FPC_HAS_TYPE_EXTENDED and 15 otherwise, and Win64 has no 80-bit
  Extended, so ffGeneral at 15, 16 and 17 return the IDENTICAL string here while
  the same source line behaves differently on Linux -- the worst shape a fix can
  have in a project that ships on both.

  SO THE READABLE FORM IS TRIED AND VERIFIED, AND 17 DIGITS ARE THE FALLBACK.
  Two rungs, which is the ladder the config writer had carried since 2026-09-05
  and had already been measured over 299832 values on both operating systems.
  Keeping rung 1 is the churn guarantee, and it is structural rather than
  measured: rung 1 IS FloatToStr, and the ladder EXITS on it, so a value whose
  15-digit text the engine reads back comes out of here byte for byte as it
  always did. 1024, 0.75, 1.5, 1E200, 1E-6 -- every number a person types -- does
  not move. What changes is only what was wrong: 0.1 + 0.2 prints as
  0.30000000000000004 rather than 0.3, and pi as 3.1415926535897931.

  THERE WAS A THIRD RUNG AT 16 DIGITS AND MEASUREMENT KILLED IT. It made pi read
  3.141592653589793 instead, which is both shorter and prettier, and it was
  wrong: judged against a correctly-rounded oracle outside this toolchain over
  474393 Doubles, it emitted 71 spellings that name the NEIGHBOURING Double, and
  exact arithmetic on the decimal confirmed the neighbour rather than the oracle.
  Str at 16 significant digits is not correctly rounded here -- for the Double
  $800C671E07461F30 it prints the same 16 digits as its neighbour -- and Val
  resolves that tie in the writer's favour, so the rung's own check could never
  see it. This is the project's first-named failure mode, checking a different
  copy of the value than the one that acts, and the only defence against it is
  not to offer a rung whose correctness rests on the checker. Removing it took
  the oracle's count from 80 to 9, those 9 being FloatToStr's own answers that
  the old Val accepted -- and since 2026-10-09 the checker is correctly rounded
  (ReadNumberText), so those 9 fall through to rung 2 and the count is 0. (With
  a correct checker a 16-digit rung would now be SAFE; it is not offered because
  it would change the spelling of every value whose 17-digit form is printed
  today, and nothing was measured to justify that churn.) The price is ~38% of
  spellings carrying a 17th digit that a correctly-rounded shortest form would
  not need; a wrong number is worse than a long one.

  THE COMPARISON IS ON THE BYTES of the two Doubles, not with `=`. FloatToStr
  writes -0.0 as "0", which reads back as +0.0; `=` calls that a successful
  round trip and the sign is gone. The ladder answers "-0" instead, and that is
  the one place it disagrees with the RTL on purpose.

  NON-FINITE IS ANSWERED BY FloatToStr AND NOTHING ELSE, so ValToStr below stays
  total: 'Nan' / '+Inf' / '-Inf' are text no round trip can confirm, and the
  rungs would only mangle them. }
function NumToInv(const V: Double): String;
begin
  Result := FloatToStr(V, InvariantFS);
  if not IsFiniteD(V) then Exit;
  if ReadsBackAs(Result, V) then Exit;
  Result := GeneralAt(V, 17);
end;

{ TOTAL BY DESIGN, INCLUDING ON A VALUE THE INVARIANT FORBIDS. NumToInv hands a
  non-finite Double straight to FloatToStr, which reads the exponent bits rather
  than comparing, so it answers 'Nan' / '+Inf' / '-Inf' instead of signalling,
  and this is the ONE operation deliberately left able to see a non-finite
  Double: reporting a poisoned value is how a program and an error message name
  it. Every arithmetic operator refuses it instead. }
function ValToStr(const V: TValue): String;
begin
  case V.Kind of
    vkInt:    Result := IntToStr(V.Int);
    vkDouble: Result := NumToInv(V.Num);
    vkString: Result := V.Str;
    vkBool:   if V.Bl then Result := 'true' else Result := 'false';
    vkHandle: Result := '@' + IntToStr(V.Hnd);
  else
    Result := '';
  end;
end;

// --- the UTF-8 codepoint layer ----------------------------------------------
{ BYTE 1 ALWAYS BEGINS THE FIRST CHARACTER, and that single line is the whole
  fix for a family of wrong answers.

  This table used to record a start only for a byte that is NOT a continuation
  byte ($80..$BF). An INTERIOR continuation byte therefore attaches to the
  character in front of it, which is right -- but a string that BEGINS with one
  has no character in front, so its leading bytes fell outside every span. The
  invariant "every byte belongs to exactly one codepoint" quietly failed, and
  with it everything built on this table:

    s$ = bytemid$("cafe", 5, 1) + "a"   ' a lone 0xA9, then 'a'
    left$(s$, 0)      -> 0xA9           ' left$(x,0) must be "" for EVERY x
    insert$(s$,"Z",1) -> A9 5A A9 61    ' 2 bytes in, 4 out: 0xA9 INVENTED
    reverse$(s$)      -> 61             ' 0xA9 silently dropped

  because Utf8Left(S,0) sliced up to Result[0], which was 2 rather than 1, while
  Utf8Right returned the whole string -- so the orphan was emitted twice by one
  and never by the other.

  A string like that is malformed UTF-8, and the language HANDS IT TO YOU: it is
  what bytemid$ or buffer_slice$ on a chunk boundary returns, and what
  docs/libraries/regex.md says regex_find$(".", ...) returns for one byte of a
  multi-byte character. The slicers must stay total on it.

  THE MIRROR. A valid UTF-8 string never starts with a continuation byte, so for
  every such string byte 1 was already recorded and this produces the identical
  table it always did. The change is reachable ONLY from a string whose first
  byte is $80..$BF. }
function Utf8Starts(const S: String): TInt64DynArray;
var i, n: SizeInt;
begin
  Result := nil;
  SetLength(Result, Length(S) + 2);
  n := 0;
  if Length(S) > 0 then
  begin
    Result[0] := 1;     // whatever byte 1 is, it starts the first character
    n := 1;
  end;
  for i := 2 to Length(S) do
    if (Ord(S[i]) < $80) or (Ord(S[i]) >= $C0) then   // not a continuation byte
    begin
      Result[n] := i;
      Inc(n);
    end;
  Result[n] := Length(S) + 1;   // sentinel
  SetLength(Result, n + 1);
end;

{ COUNTS IN PLACE. This was `Length(Utf8Starts(S)) - 1`, which built a table of
  one Int64 per input BYTE only to ask how many entries it had -- eight bytes of
  heap for every byte of string, transiently, on every len(), asc(), left$(),
  right$(), mid$() and pad.

  Under all four documented ceilings including a 32 MB memory one, three lines --
  `s$ = string$(200000000, 65)`, `n% = len(s$)`, `println n%` -- reached a peak of
  1716 MB and answered rc 0, and it scaled linearly: 500 MB of string reached
  4291 MB. Counting instead of tabulating is the same rule, one byte at a time,
  and the same measurement is 190 MB and three times faster. Verified byte for
  byte across all 138 .bas files under tests/.

  EVERY COUNT AND CURSOR IN THIS LAYER IS 64-BIT (2026-10-09, round 4). A
  String's length is a SizeInt, and an Integer loop variable TRUNCATES the
  bound: `for i := 2 to Length(S)` over a string of 2^31 bytes ran from 2 to
  -2^31, not at all, and len() answered 1. Utf8Left and Utf8Right stored
  `Length(st) - 1` in an Integer, which wrapped, so `ACount >= n` held and
  left$(s$, 4) handed back all two gigabytes; and Utf8Right cut "to the end"
  with Copy(S, p, MaxInt), which is a COUNT of 2^31 - 1 bytes, not the end.
  Counts are Int64 and byte positions SizeInt now, here and in every caller
  (PhosphorStrLib's codepoint family); no string a program can hold makes one
  of them wrap. }
function Utf8Len(const S: String): Int64;
var
  i: SizeInt;
begin
  Result := 0;
  if Length(S) = 0 then Exit;
  Result := 1;                  // whatever byte 1 is, it starts the first character
  for i := 2 to Length(S) do
    if (Ord(S[i]) < $80) or (Ord(S[i]) >= $C0) then   // not a continuation byte
      Inc(Result);
end;

{ THE SLICERS WALK; THEY NO LONGER TABULATE (2026-10-09, round 4). Utf8Left and
  Utf8Right built Utf8Starts -- one Int64 per input BYTE -- to read one offset out
  of it, so left$(s$, 4) on a two-gigabyte string asked for sixteen more
  gigabytes. A walk reads the same boundaries the table records (byte 1, then
  every byte that is not a continuation byte), as far as the count reaches and
  no further, and allocates nothing. Both loops are bounded by the string; the
  count only cuts them shorter (see CpWalk in PhosphorStrLib for why that is
  written inside the loop). }
function Utf8Advance(const S: String; AFrom: SizeInt; ACount: Int64): SizeInt;
var n: Int64; len: SizeInt;
begin
  Result := AFrom;
  len := Length(S);
  n := 0;
  while Result <= len do
  begin
    if n >= ACount then Break;
    Inc(Result);
    while (Result <= len) and ((Ord(S[Result]) and $C0) = $80) do Inc(Result);
    Inc(n);
  end;
end;

function Utf8SuffixStart(const S: String; ACount: Int64): SizeInt;
var n: Int64;
begin
  Result := Length(S) + 1;
  n := 0;
  while Result > 1 do
  begin
    if n >= ACount then Break;
    Dec(Result);
    while (Result > 1) and ((Ord(S[Result]) and $C0) = $80) do Dec(Result);
    Inc(n);
  end;
end;

function Utf8Left(const S: String; ACount: Int64): String;
begin
  if ACount <= 0 then Exit('');
  Result := Copy(S, 1, Utf8Advance(S, 1, ACount) - 1);
end;

function Utf8Right(const S: String; ACount: Int64): String;
var p: SizeInt;
begin
  if ACount <= 0 then Exit('');
  p := Utf8SuffixStart(S, ACount);
  Result := Copy(S, p, Length(S) - p + 1);
end;

{ THE TOP GUARD IS THE MIRROR OF THE BOTTOM ONE, and it was missing.

  `Chr($F0 or (c shr 18))` overflows a byte once c reaches 2^21, and Chr takes
  the low 8 bits of the result: chr$(2147483647) emitted FF BF BF BF. 0xFF
  CANNOT OCCUR IN UTF-8 at all, at any position, so that is not a wrong
  character -- it is a string no reader can decode, produced with no error and
  no round trip (asc() answered 2097151 for the 2147483647 that went in).

  U+10FFFF is the last encodable codepoint, so the range clamps there exactly as
  it already clamped at 0 below. string$, lfill$, rfill$ and center$ all build
  runs of padding through this, so an unclamped code produced whole runs of
  impossible bytes.

  AND THE MIDDLE OF THE RANGE HAD THE SAME GAP (2026-10-09). U+D800..U+DFFF are
  UTF-16's surrogate halves, not characters, and RFC 3629 section 3 forbids
  encoding them: the bit pattern gave ED A0 80 for U+D800, which no strict
  reader accepts -- through chr$, string$ and every pad. A surrogate becomes
  U+FFFD (EF BF BD), the replacement character, which is also what the JSON
  decoder writes for an unpaired \u escape. Clamping to a neighbour instead
  would have invented a real character the script never asked for. }
function Utf8Char(ACode: Integer): String;
begin
  if ACode < 0 then ACode := 0;
  if ACode > $10FFFF then ACode := $10FFFF;
  if (ACode >= $D800) and (ACode <= $DFFF) then ACode := $FFFD;
  if ACode < $80 then Result := Chr(ACode and $FF)
  else if ACode < $800 then
    Result := Chr($C0 or (ACode shr 6)) + Chr($80 or (ACode and $3F))
  else if ACode < $10000 then
    Result := Chr($E0 or (ACode shr 12)) + Chr($80 or ((ACode shr 6) and $3F)) +
              Chr($80 or (ACode and $3F))
  else
    Result := Chr($F0 or (ACode shr 18)) + Chr($80 or ((ACode shr 12) and $3F)) +
              Chr($80 or ((ACode shr 6) and $3F)) + Chr($80 or (ACode and $3F));
end;

{ THE GUARD THAT WAS NOT A GUARD.

  The comment here used to say NaN answers False "because their comparisons are
  all False". That is true of the VALUE and false of the INSTRUCTION. An ordered
  compare against a NaN raises INVALID-OPERATION, and the VM leaves that trap
  unmasked precisely BECAUSE this function is supposed to be safe -- so the one
  routine every Double->Int64 conversion in the engine is guarded by was itself
  the crash: InI64Range(NaN) exited 217 with an unhandled EInvalidOp, and every
  caller written to be safe because it calls TryD2I inherited it.

  The fix is to answer the non-finite cases from the BITS, before any comparison
  runs. The answer is unchanged -- NaN and both infinities are still False, and
  every finite Double still gets exactly the comparison it got before. }
function InI64Range(const D: Double): Boolean;
begin
  if not IsFiniteD(D) then Exit(False);
  // 2^63 (= 9223372036854775808) and -2^63 are both exactly representable as a
  // Double; a value strictly inside [-2^63, 2^63) rounds to an Int64 safely.
  Result := (D >= -9223372036854775808.0) and (D < 9223372036854775808.0);
end;

// --- checked Int64 primitives ----------------------------------------------
function TryAddI64(const A, B: Int64; out R: Int64): Boolean;
begin
  if ((B > 0) and (A > High(Int64) - B)) or ((B < 0) and (A < Low(Int64) - B)) then
    Exit(False);
  R := A + B;
  Result := True;
end;

function TrySubI64(const A, B: Int64; out R: Int64): Boolean;
begin
  // A - B overflows when B is the value that A + (-B) would overflow on, but
  // -Low(Int64) is itself unrepresentable, so test directly against the bounds.
  if ((B < 0) and (A > High(Int64) + B)) or
     ((B > 0) and (A < Low(Int64) + B)) then
    Exit(False);
  R := A - B;
  Result := True;
end;

function TryMulI64(const A, B: Int64; out R: Int64): Boolean;
begin
  if (A = 0) or (B = 0) then
  begin
    R := 0;
    Exit(True);
  end;
  R := A * B;
  { THE MinInt EDGES ARE TESTED FIRST, and the order is the whole fix.

    Pascal short-circuits `or` left to right, so these two tests written AFTER
    `R div B` never ran when it mattered: for A = Low(Int64), B = -1 the wrapped
    product is Low(Int64) again, so `R div B` is `Low(Int64) div -1` -- the x86
    idiv whose quotient does not fit -- and it TRAPPED, killing the process with
    an uncatchable EIntOverflow.

    The proof it was an ordering bug and not a policy is that the SAME
    multiplication survived with the operands swapped: for A = -1, B = Low(Int64),
    `R div B` is 1 <> -1, so the first term answered False cleanly. No rule about
    multiplication depends on which factor is written first. }
  if ((A = Low(Int64)) and (B = -1)) or ((B = Low(Int64)) and (A = -1)) then
    Exit(False);
  // Recover the operand; a mismatch means the product did not fit.
  if R div B <> A then
    Exit(False);
  Result := True;
end;

function TryNegI64(const A: Int64; out R: Int64): Boolean;
begin
  if A = Low(Int64) then
    Exit(False);
  R := -A;
  Result := True;
end;

// --- helpers ----------------------------------------------------------------
function BothInt(const A, B: TValue): Boolean; inline;
begin
  Result := (A.Kind = vkInt) and (B.Kind = vkInt);
end;

function NumericPair(const A, B: TValue; const Op: String): TPhosphorError; inline;
begin
  if IsNumeric(A) and IsNumeric(B) then
    Result := NoError()
  else
    Result := MakeError(peTypeMismatch,
      Op + ' needs numbers, got ' + KindName(A.Kind) + ' and ' + KindName(B.Kind));
end;

// --- arithmetic -------------------------------------------------------------
{ EVERY ARITHMETIC OPERATOR FROM HERE TO ValPow HAS THE SAME SHAPE: its whole
  body sits inside `try ... except on E: EMathError ... on E: EIntError ... end`,
  each arm calling TrappedInOperator. Those two classes and NOT their common
  ancestor and NOT Exception -- an earlier draft of this sentence said
  `on E: Exception`, which would have told a reader that an EAccessViolation
  raised under an operator is swallowed and reported as "+ could not be computed".
  It is not; see TrappedInOperator's second comment for why that matters.
  The frame is around the WHOLE body on purpose -- that is what makes the claim
  checkable by reading rather than by enumerating: there is no instruction in
  the operator that is outside it, so no future edit can add an FP operation
  that escapes the net. Each `Exit(...)` inside still returns exactly the error
  it returned before; Exit from a try block is ordinary control flow, not an
  exception. See TrappedInOperator for why the net exists and what it costs. }
function Negate(const A: TValue; out R: TValue): TPhosphorError;
var
  n: Int64;
begin
  try
    R := Default(TValue);
    Result := FiniteOperand('unary minus', A);
    if IsError(Result) then Exit;
    case A.Kind of
      vkInt:
        if TryNegI64(A.Int, n) then
          R := ValInt(n)
        else
          Exit(MakeError(peIntOverflow, 'integer overflow negating ' + IntToStr(A.Int)));
      vkDouble:
        Exit(FiniteD('unary minus', -A.Num, R));
    else
      Exit(MakeError(peTypeMismatch, 'unary minus needs a number, got ' + KindName(A.Kind)));
    end;
    Result := NoError();
  except
    on E: EMathError do Result := TrappedInOperator('unary minus', E, R);
    on E: EIntError  do Result := TrappedInOperator('unary minus', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('unary minus', E, R) else raise;{$ENDIF}
  end;
end;

function ValAdd(const A, B: TValue; out R: TValue): TPhosphorError;
var
  n: Int64;
begin
  try
    R := Default(TValue);
    // The kind of a '+' is decided by its LEFT operand -- the same rule the parser
    // uses for the first token of an expression. A string on the left makes '+'
    // concatenation: the right side is coerced to its text (a number via its str$
    // form) and the two are joined. A number on the left makes '+' arithmetic, so
    // a string on the RIGHT is a type mismatch, not a silent concatenation -- the
    // reverse of a working `"text" + n` (see tests/suite/41_syntax_string_plus_number).
    if A.Kind = vkString then
    begin
      R := ValStr(ValToStr(A) + ValToStr(B));
      Exit(NoError());
    end;
    if B.Kind = vkString then
      Exit(MakeError(peTypeMismatch,
        'cannot add text to a number; a ''+'' that begins with a number is ' +
        'arithmetic -- put the text first, or convert with str$'));
    Result := NumericPair(A, B, '+');
    if IsError(Result) then Exit;
    Result := FiniteOperands('+', A, B);
    if IsError(Result) then Exit;
    if BothInt(A, B) then
    begin
      if TryAddI64(A.Int, B.Int, n) then
        R := ValInt(n)
      else
        Exit(MakeError(peIntOverflow,
          'integer overflow: ' + IntToStr(A.Int) + ' + ' + IntToStr(B.Int)));
    end
    else
      Exit(FiniteD('+', AsDouble(A) + AsDouble(B), R));
  except
    on E: EMathError do Result := TrappedInOperator('+', E, R);
    on E: EIntError  do Result := TrappedInOperator('+', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('+', E, R) else raise;{$ENDIF}
  end;
end;

function ValSub(const A, B: TValue; out R: TValue): TPhosphorError;
var
  n: Int64;
  k, cn: Int64;
  d: Double;
begin
  try
    R := Default(TValue);
    // 'string - n' truncates the last n characters (the string keeps the rest).
    if A.Kind = vkString then
    begin
      if not IsNumeric(B) then
        Exit(MakeError(peTypeMismatch, 'cannot subtract ' + KindName(B.Kind) + ' from a string'));
      // The right operand is a COUNT, so it is arithmetic and gets the same gate
      // as any other: the comparisons two lines down are ordered, and an ordered
      // comparison against a NaN signals before it can answer.
      Result := FiniteOperand('-', B);
      if IsError(Result) then Exit;
      // Compare BEFORE narrowing. Round(1e30) raises EInvalidOp, and "remove more
      // characters than the string has" is a clamp, not an error.
      { AND THE COUNT IS IN CHARACTERS, which is what the line above has always
        claimed and what the operator did not do. Length() and Copy() are BYTE
        operations: `"cafe" - 1` with an accented e cut one byte off a two-byte
        character, so the result ended in a lone $C3 -- invalid UTF-8, len()
        unchanged at 4, and `t$ = "caf"` false while left$(s$,3) = "caf" was
        true. Two characters off the same string gave "caf", not "ca".
        Counting codepoints makes `s$ - n` agree with left$(s$, len(s$) - n),
        which is the only thing it can honestly mean. }
      d := AsDouble(B);
      cn := Utf8Len(A.Str);
      if d >= cn then k := 0
      else if d <= 0 then k := cn
      else k := cn - Round(d);
      R := ValStr(Utf8Left(A.Str, k));
      Exit(NoError());
    end;
    Result := NumericPair(A, B, '-');
    if IsError(Result) then Exit;
    Result := FiniteOperands('-', A, B);
    if IsError(Result) then Exit;
    if BothInt(A, B) then
    begin
      if TrySubI64(A.Int, B.Int, n) then
        R := ValInt(n)
      else
        Exit(MakeError(peIntOverflow,
          'integer overflow: ' + IntToStr(A.Int) + ' - ' + IntToStr(B.Int)));
    end
    else
      Exit(FiniteD('-', AsDouble(A) - AsDouble(B), R));
  except
    on E: EMathError do Result := TrappedInOperator('-', E, R);
    on E: EIntError  do Result := TrappedInOperator('-', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('-', E, R) else raise;{$ENDIF}
  end;
end;

function ValMul(const A, B: TValue; out R: TValue): TPhosphorError;
var
  n: Int64;
begin
  try
    R := Default(TValue);
    Result := NumericPair(A, B, '*');
    if IsError(Result) then Exit;
    Result := FiniteOperands('*', A, B);
    if IsError(Result) then Exit;
    if BothInt(A, B) then
    begin
      if TryMulI64(A.Int, B.Int, n) then
        R := ValInt(n)
      else
        Exit(MakeError(peIntOverflow,
          'integer overflow: ' + IntToStr(A.Int) + ' * ' + IntToStr(B.Int)));
    end
    else
      Exit(FiniteD('*', AsDouble(A) * AsDouble(B), R));
  except
    on E: EMathError do Result := TrappedInOperator('*', E, R);
    on E: EIntError  do Result := TrappedInOperator('*', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('*', E, R) else raise;{$ENDIF}
  end;
end;

function ValDivReal(const A, B: TValue; out R: TValue): TPhosphorError;
begin
  try
    R := Default(TValue);
    Result := NumericPair(A, B, '/');
    if IsError(Result) then Exit;
    // Before the `= 0` below: that is an ordered compare too, and a NaN divisor
    // signalled there rather than reaching the division at all.
    Result := FiniteOperands('/', A, B);
    if IsError(Result) then Exit;
    if AsDouble(B) = 0 then
      Exit(MakeError(peDivByZero, 'division by zero'));
    // The slash is ALWAYS real division: int / int is a double.
    Exit(FiniteD('/', AsDouble(A) / AsDouble(B), R));
  except
    on E: EMathError do Result := TrappedInOperator('/', E, R);
    on E: EIntError  do Result := TrappedInOperator('/', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('/', E, R) else raise;{$ENDIF}
  end;
end;

function ValDivInt(const A, B: TValue; out R: TValue): TPhosphorError;
var
  ai, bi, q: Int64;
begin
  try
    R := Default(TValue);
    Result := NumericPair(A, B, '\');
    if IsError(Result) then Exit;
    Result := FiniteOperands('\', A, B);
    if IsError(Result) then Exit;
    if A.Kind = vkInt then ai := A.Int
    else if not TryD2I(A.Num, ai) then
      Exit(MakeError(peIntOverflow, ValToStr(A) + ' is out of integer range'));
    if B.Kind = vkInt then bi := B.Int
    else if not TryD2I(B.Num, bi) then
      Exit(MakeError(peIntOverflow, ValToStr(B) + ' is out of integer range'));
    if bi = 0 then
      Exit(MakeError(peDivByZero, 'integer division by zero'));
    if (ai = Low(Int64)) and (bi = -1) then
      Exit(MakeError(peIntOverflow, 'integer overflow in \'));
    q := ai div bi;
    R := ValInt(q);
  except
    on E: EMathError do Result := TrappedInOperator('\', E, R);
    on E: EIntError  do Result := TrappedInOperator('\', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('\', E, R) else raise;{$ENDIF}
  end;
end;

{ AN EXACT FLOATING REMAINDER, COMPUTED WITHOUT EVER FORMING THE QUOTIENT.

  `a - b*Int(a/b)` is the textbook spelling of a float remainder and it is wrong
  in three independent ways. Each was measured against C/Python fmod before this
  was written, not argued:

    1e16 mod 3        answered 0, where the remainder is 1. 1e16/3 ROUNDS to
                      3333333333333333.5, Int truncates that to ...333, and
                      ...333*3 = 9999999999999999 is not representable at that
                      magnitude (the gap there is 2) so it rounds back up to
                      1e16 exactly -- and the subtraction cancels to nothing.
                      Above 2^53 that is the normal outcome, not an edge case.
    1.5 mod 1e-300    answered -2.22E-16: NEGATIVE, for two positive operands,
                      and 10^284 times LARGER than the divisor. 1.5/1e-300 is
                      exactly 1.5e300, but 1.5e300*1e-300 rounds to
                      1.5000000000000002, so the subtraction answers the
                      rounding error instead of the remainder. `0 <= |r| < |b|`
                      is not approximated there; it is broken.
    1e200 mod 1e-200  raised a catchable overflow. Only the QUOTIENT overflows
                      (1e400 is +Inf); the remainder is an ordinary
                      4.18199169208316e-201. FiniteD was right to refuse -Inf --
                      the value it was handed should never have been computed.

  FPC's Math.FMod is THE SAME FORMULA (C:\lazarus\fpc\3.2.2\source\rtl\objpas\
  math.pp: `Result := X - Int(X/Y)*Y`), so "call the RTL" is not a fix. It was
  read before it was rejected, as the rule about this RTL requires.

  What replaces it is binary long division that keeps only the remainder. Two
  IEEE-754 facts make every step exact, so there is no rounding left to
  accumulate:

    * scaling by a power of two changes only the exponent;
    * (Sterbenz) if y <= x <= 2y then x - y is exact.

  Scale the divisor up to within a factor of two below the dividend, then walk
  it back down halving, subtracting wherever it fits. Every subtraction meets
  Sterbenz by construction, the running value only shrinks, and no intermediate
  can overflow -- which is what removes the spurious overflow above.

  THE LOOP IS BOUNDED BY THE FORMAT, NOT BY THE OPERANDS: its length is the
  exponent spread of two finite doubles, at most 2098 iterations for any input
  whatsoever (MaxDouble against the smallest denormal), so no script can make it
  long. That is why it consults no budget.

  Measured 2026-09-10: bit-identical to C fmod on 400 random finite pairs
  spanning the whole exponent range, on every case above, and on MaxDouble
  against the smallest denormal. The answer is fmod's: sign(r) = sign(a),
  0 <= |r| < |b|, and a = n*b + r exactly for some whole n. }
function DoubleRemainder(const A, B: Double): Double;
var
  x, y, sc: Double;
  k, j: Integer;
begin
  x := Abs(A);
  y := Abs(B);
  if x < y then Exit(A);              // already the remainder, sign and all

  { Up to the largest y*2^k that still fits under x. The test is `sc <= x - sc`
    rather than `sc + sc <= x` because it is the DOUBLING that must not
    overflow: when 2*sc would pass x, then x - sc is below sc, Sterbenz makes
    that subtraction exact, and the comparison refuses the step -- so the test
    is exact at the one place where being wrong would matter. }
  sc := y;
  k := 0;
  while sc <= x - sc do
  begin
    sc := sc + sc;
    Inc(k);
  end;

  for j := k downto 0 do
  begin
    if sc <= x then x := x - sc;      // exact: sc <= x < 2*sc
    if j > 0 then sc := sc * 0.5;     // exact, and never steps below y
  end;

  if A < 0 then Result := -x else Result := x;
end;

function ValMod(const A, B: TValue; out R: TValue): TPhosphorError;
begin
  try
    R := Default(TValue);
    Result := NumericPair(A, B, 'mod');
    if IsError(Result) then Exit;
    Result := FiniteOperands('mod', A, B);
    if IsError(Result) then Exit;
    if BothInt(A, B) then
    begin
      if B.Int = 0 then
        Exit(MakeError(peDivByZero, 'mod by zero'));
      // Low(Int64) mod -1 is mathematically 0, but x86 computes the remainder with
      // the same idiv as the quotient -- and THAT overflows and traps. ValDivInt has
      // guarded this since it was written; mod never did, so it killed the process.
      if (A.Int = Low(Int64)) and (B.Int = -1) then
        R := ValInt(0)
      else
        R := ValInt(A.Int mod B.Int);
    end
    else
    begin
      if AsDouble(B) = 0 then
        Exit(MakeError(peDivByZero, 'mod by zero'));
      { No quotient is formed at all -- see DoubleRemainder above for why the
        obvious `a - b*Int(a/b)` cannot be repaired. FiniteD stays because the
        invariant is stated at the RESULT and every producer answers for it;
        this one cannot break it (|r| <= |a|, and a is finite by the gate above),
        which is a reason to keep the check cheap, not a reason to drop it. }
      Exit(FiniteD('mod', DoubleRemainder(AsDouble(A), AsDouble(B)), R));
    end;
  except
    on E: EMathError do Result := TrappedInOperator('mod', E, R);
    on E: EIntError  do Result := TrappedInOperator('mod', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('mod', E, R) else raise;{$ENDIF}
  end;
end;

{ THE DOMAIN IS CHECKED BEFORE Power IS CALLED, because Power does not check it
  and the traps it raises are not the ones the VM masks.

  The VM masks overflow, underflow, precision and denormal, and deliberately
  leaves INVALID-OPERATION and DIVIDE-BY-ZERO unmasked, on the premise that
  neither can arise from a finite value space. Power breaks that premise from
  inside, and WHERE it breaks it was read out of the RTL rather than guessed --
  C:\lazarus\fpc\3.2.2\source\rtl\objpas\math.pp, `power` at line 1044 and
  `intpower` at 1057:

      power:    if (abs(exponent)<=maxint) and (frac(exponent)=0.0) then
                  result:=intpower(base,trunc(exponent))
                else
                  result:=exp(exponent * ln (base));
      intpower: if exponent<0 then
                  base:=1.0/base;          // the BASE, not the result

  So a whole negative exponent divides by the BASE, once, up front: `0 ^ -1` is
  literally 1.0/0.0 and raises EZeroDivide. Any non-whole exponent goes to
  exp(e*ln(b)), and ln of a negative base raises EInvalidOp. Neither result ever
  reaches FiniteD, so the finiteness gate downstream cannot help -- the process
  was already dead. `0 ^ -1` and `(-8) ^ 0.5` each killed it, and the two guards
  below are what stop them.

  THERE IS NO `1.0/result` IN THIS RTL, and an earlier revision of this function
  was rejected for assuming there was: it replaced Power(base, negative) with
  1.0/Power(base, positive), which is a DIFFERENT computation -- the positive
  power overflows to +Inf where the reciprocated base does not, and 1.0/+Inf is
  0. It silently answered 0 for the entire subnormal result band, 8964 swept
  values including `2 ^ -1074` and `10 ^ -310`. The branch is gone; a negative
  whole exponent is handed to Power exactly as it always was. If this ever needs
  revisiting, OPEN math.pp FIRST -- the comment above quotes what is there.

  The third case is subtler and was found by probing rather than reported: Power
  takes its intpower path only for an exponent that fits an Integer, so a NEGATIVE
  base with a whole exponent past MaxInt fell into the ln path too. The magnitude
  there is the same as for the positive base; only the sign has to be decided, and
  above 2^53 every representable Double is even. }
function ValPow(const A, B: TValue; out R: TValue): TPhosphorError;
var
  { base/expo, not b/e: Pascal is case-insensitive and the parameters are
    named A and B, so a local `b` collides with the operand it is read from. }
  base, expo, mag: Double;
  negative: Boolean;
begin
  try
    R := Default(TValue);
    Result := NumericPair(A, B, '^');
    if IsError(Result) then Exit;
    // Every domain test below is an ordered comparison, so the operands have to be
    // finite before the FIRST of them runs -- the checks that make this operator
    // safe were themselves the unsafe part on a non-finite input.
    Result := FiniteOperands('^', A, B);
    if IsError(Result) then Exit;
    base := AsDouble(A);
    expo := AsDouble(B);

    if (base = 0) and (expo < 0) then
      Exit(MakeError(peDivByZero,
        'division by zero: ' + ValToStr(A) + ' ^ ' + ValToStr(B)));

    if (base < 0) and (expo <> Int(expo)) then
      Exit(MakeError(peRuntime,
        '^ has no numeric result: ' + ValToStr(A) + ' ^ ' + ValToStr(B) +
        ' (a negative base needs a whole-number exponent)'));

    if (base < 0) and (Abs(expo) > MaxInt) then
    begin
      mag := Power(-base, expo);
      // Above 2^53 consecutive integers are no longer representable, so every
      // Double that large is even and the result is positive.
      negative := (Abs(expo) <= 9007199254740992.0) and Odd(Trunc(expo));
      if negative then mag := -mag;
      Exit(FiniteD('^', mag, R));
    end;

    // '^' is always a double (2 ^ 0.5 is meaningful).
    // A NEGATIVE EXPONENT IS PASSED STRAIGHT THROUGH -- see the header comment:
    // intpower reciprocates the base before it multiplies, which is the ordering
    // that keeps `2 ^ -1074` at the smallest subnormal instead of underflowing an
    // intermediate to zero. Rewriting this as a reciprocal of the positive power
    // is the one change this function must never take again.
    Exit(FiniteD('^', Power(base, expo), R));
  except
    on E: EMathError do Result := TrappedInOperator('^', E, R);
    on E: EIntError  do Result := TrappedInOperator('^', E, R);
    {$IFDEF DARWIN}on E: EAccessViolation do
      if IsFpuTrap(E) then Result := TrappedInOperator('^', E, R) else raise;{$ENDIF}
  end;
end;

{ ValCompare is deliberately left WITHOUT a net, and the reason is narrower than
  "a comparison cannot signal" -- which is true of the compare instruction and
  not of this function.

  With both operands finite (the gate below sees to that), the FP instructions
  this function can execute are an ordered compare of two Doubles, which signals
  nothing, and -- on the mixed int/double path -- an Int64-to-Double widening,
  whose only possible exception is INEXACT. Inexact is masked by FPC's own
  startup default and again by TPhosphorVM.Run, so under every mask this engine
  or its compiler installs, ValCompare cannot raise.

  MEASURED, not assumed: with exPrecision deliberately UNMASKED,
  `ValCompare(coLT, ValInt(High(Int64)), ValDouble(1.5))` exits 217 with
  EInvalidOp (FPC reports the inexact trap under that class). So does a bare
  `AsDouble(ValInt(High(Int64)))`, and so does `TryD2I(3.7)`. That configuration
  is out of scope on purpose: in it, FPC's own FloatToStr cannot format a
  Double, so nothing in this unit -- netted or not -- would be usable anyway.
  The net exists for exOVERFLOW, which FPC leaves UNMASKED by default and which
  a host reaches through TPhosphorVM.CallUserFunc; see TrappedInOperator. }
function ValCompare(Op: TCmpOp; const A, B: TValue; out R: TValue): TPhosphorError;
var
  c: Integer;
  eq: Boolean;
begin
  R := Default(TValue);
  if (A.Kind = vkInt) and (B.Kind = vkInt) then
  begin
    // Compare Int64s AS Int64s. Widening both to Double loses the low bits above
    // 2^53, which made two distinct int% values compare EQUAL while their
    // difference still correctly came out as 1.
    if A.Int < B.Int then c := -1
    else if A.Int > B.Int then c := 1
    else c := 0;
  end
  else if IsNumeric(A) and IsNumeric(B) then
  begin
    { A COMPARISON IS WHERE THIS CLASS ACTUALLY KILLED THE PROCESS -- not the
      arithmetic, the compare. `if x < 1`, on a variable holding a NaN that
      arrived in a .pbc constant pool, was exit 217 with an unhandled EInvalidOp,
      past `on error goto`, in the two lines below.

      A comparison also has no honest answer to give here: the -1/0/1 collapse
      cannot express "unordered", so quietly answering False for every operator
      would leave a poisoned value inside a program that believes it tested it.
      The refusal IS the report. The gate sits in this branch only, so comparing
      a number with a string still says what it always said -- that is a type
      error whatever the number is. }
    Result := FiniteOperands('comparison', A, B);
    if IsError(Result) then Exit;
    if AsDouble(A) < AsDouble(B) then c := -1
    else if AsDouble(A) > AsDouble(B) then c := 1
    else c := 0;
  end
  else if (A.Kind = vkString) and (B.Kind = vkString) then
    c := CompareStr(A.Str, B.Str)
  else if (A.Kind = vkBool) and (B.Kind = vkBool) then
  begin
    if (Op <> coEQ) and (Op <> coNE) then
      Exit(MakeError(peTypeMismatch, 'booleans compare only with = or <>'));
    c := Ord(A.Bl) - Ord(B.Bl);
  end
  else if (A.Kind = vkHandle) and (B.Kind = vkHandle) then
  begin
    // The same thing or not; an id is never issued twice, and has no order.
    if (Op <> coEQ) and (Op <> coNE) then
      Exit(MakeError(peTypeMismatch, 'handles compare only with = or <>'));
    c := Ord(A.Hnd <> B.Hnd);
  end
  else
    Exit(MakeError(peTypeMismatch,
      'cannot compare ' + KindName(A.Kind) + ' with ' + KindName(B.Kind)));

  if c < 0 then c := -1 else if c > 0 then c := 1;
  case Op of
    coEQ: eq := c = 0;
    coNE: eq := c <> 0;
    coLT: eq := c < 0;
    coLE: eq := c <= 0;
    coGT: eq := c > 0;
    coGE: eq := c >= 0;
  else
    eq := False;
  end;
  R := ValBool(eq);
  Result := NoError();
end;

function BothBool(const A, B: TValue): Boolean; inline;
begin
  Result := (A.Kind = vkBool) and (B.Kind = vkBool);
end;

function ValAnd(const A, B: TValue; out R: TValue): TPhosphorError;
begin
  R := Default(TValue);
  if not BothBool(A, B) then
    Exit(MakeError(peTypeMismatch, '''and'' needs booleans'));
  R := ValBool(A.Bl and B.Bl);
  Result := NoError();
end;

function ValOr(const A, B: TValue; out R: TValue): TPhosphorError;
begin
  R := Default(TValue);
  if not BothBool(A, B) then
    Exit(MakeError(peTypeMismatch, '''or'' needs booleans'));
  R := ValBool(A.Bl or B.Bl);
  Result := NoError();
end;

function ValNot(const A: TValue; out R: TValue): TPhosphorError;
begin
  R := Default(TValue);
  if A.Kind <> vkBool then
    Exit(MakeError(peTypeMismatch, '''not'' needs a boolean'));
  R := ValBool(not A.Bl);
  Result := NoError();
end;

function VarTypeOf(const AName: String): TVarType;
var
  last: Char;
begin
  Result := vtNumber;
  if AName = '' then Exit;
  last := AName[Length(AName)];
  case last of
    '$': Result := vtString;
    '%': Result := vtInt;
    '@': Result := vtHandle;
    '?': Result := vtBool;
  end;
end;

function VarTypeName(T: TVarType): String;
begin
  case T of
    vtNumber: Result := 'number';
    vtString: Result := 'string';
    vtInt:    Result := 'int';
    vtHandle: Result := 'handle';
    vtBool:   Result := 'bool';
    vtAny:    Result := 'any';
  else
    Result := '?';
  end;
end;

function DefaultValue(T: TVarType): TValue;
begin
  case T of
    vtString: Result := ValStr('');
    vtInt:    Result := ValInt(0);
    vtHandle: Result := ValHandle(0);
    vtBool:   Result := ValBool(False);
  else
    Result := ValInt(0);   // vtNumber and vtAny default to int% 0
  end;
end;

function StoreCheck(T: TVarType; const V: TValue; out Coerced: TValue): TPhosphorError;
var
  i: Int64;
  ok: Boolean;
begin
  Coerced := V;
  Result := NoError();
  { THE STORE IS THE OTHER DOOR INTO THE VALUE SPACE. A variable is where a value
    OUTLIVES the operation that made it, so a non-finite Double stored into one is
    a poisoned cell any later expression can pick up -- and the fault would then
    be reported at some unrelated line that merely reads the variable. Rejecting
    it here names the value at the assignment that tried it.

    Only the three types that CAN hold a Double are asked. Storing one into a
    string$, a bool? or a handle@ is a type error whatever the number is, and
    that message says more than this one would. }
  if (V.Kind = vkDouble) and (T in [vtNumber, vtInt, vtAny]) and
     (not IsFiniteD(V.Num)) then
  begin
    // The same two codes FiniteOperand and FiniteD use for the same two
    // conditions, so a handler reads one vocabulary wherever the fault surfaces.
    if IsNanD(V.Num) then
      Exit(MakeError(peRuntime,
        ValToStr(V) + ' is not a number and cannot be stored'));
    Exit(MakeError(peIntOverflow,
      ValToStr(V) + ' is not a finite number and cannot be stored'));
  end;
  case T of
    vtNumber: ok := (V.Kind = vkInt) or (V.Kind = vkDouble);
    vtInt:
      begin
        ok := True;
        if V.Kind = vkDouble then
        begin
          // A bare Round here raised EInvalidOp and killed the process for every
          // Double outside Int64 range: `n% = 10 ^ 300` was a hard abort, exit 217.
          if TryD2I(V.Num, i) then
            Coerced := ValInt(i)
          else
            Exit(MakeError(peIntOverflow,
              ValToStr(V) + ' is out of range for an int% variable'));
        end
        else
          ok := V.Kind = vkInt;
      end;
    vtString: ok := V.Kind = vkString;
    vtHandle: ok := V.Kind = vkHandle;
    vtBool:   ok := V.Kind = vkBool;
    vtAny:    ok := True;
  else
    ok := False;
  end;
  if not ok then
    Result := MakeError(peTypeMismatch, 'kind mismatch');   // the caller words it
end;

initialization
  InvariantFS := DefaultFormatSettings;
  InvariantFS.DecimalSeparator := '.';
  InvariantFS.ThousandSeparator := #0;
  InitPow10Exact();

end.
