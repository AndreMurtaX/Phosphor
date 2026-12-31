{******************************************************************************
  Phosphor BASIC -- compiler (source -> TInstr stream)

  MIT License. Copyright (c) 2026 Andre Murta.

  Recursive-descent parser emitting a TProgram. Calls resolve on the actual
  runtime kinds of their arguments (dispatch is the type assertion). Variables
  are typed by their name suffix; the store is type-checked at run time.

  Strict boolean (decisions.md): a comparison is a value everywhere, but a bare
  number or string is NOT a condition. Enforced structurally via FBool: did the last
  expression's top come from a comparison, a logical operator, or a name or call that
  is a boolean by its suffix. An element of an array passes, since only its array knows
  its kind, and opJumpIfFalse refuses one that is not a boolean.

  Control flow (increment 4) is compiled to jumps and backpatched:
    * block and inline IF / ELSE / ENDIF
    * WHILE/ENDWHILE, DO WHILE/LOOP, REPEAT/UNTIL, FOR/NEXT (+STEP)
    * BREAK / CONTINUE (per innermost loop)
    * SELECT CASE / CASE / CASE ELSE / ENDSELECT
    * GOTO / GOSUB / RETURN / END with numeric line labels (forward references
      resolved after the whole program is parsed).
******************************************************************************}
unit PhosphorCompiler;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, PhosphorErrors, PhosphorValue, PhosphorOpcodes, PhosphorLexer, PhosphorNameIndex,
  PhosphorRecords, PhosphorForEach, PhosphorArrayLib;

type
  { WHERE A STATEMENT'S HIDDEN TEMPORARY LIVES, and it is not a property of the
    statement -- it is a property of what the statement is INSIDE.

    Six constructs need a scratch cell the program cannot name: the FOR bound,
    the SELECT subject, the ON <expr> GOTO selector, the channel of INPUT #n and
    PRINT #n, and SWAP's two. Every one of them was a hidden GLOBAL, one per
    statement in the whole program, and every one of them can be re-entered:
    each holds its value across an expression the program supplies, and that
    expression may call a function that reaches the same statement again. The
    inner activation then overwrote the outer one's cell, and the outer one
    carried on with the inner value -- silently, and only ever wrongly.

    Commit 8d42099 found this at the FOR bound ("a FOR loop's upper bound
    belongs to the activation, not the program") and fixed FOR by hand. The
    other five were the same defect and kept it: `select case n / case g(n)`
    where g re-enters f took the WRONG branch, because the tests for the
    remaining labels compared the inner subject against the outer labels.

    So the rule is stated once, here, where the cell is allocated: a temporary
    belongs to the ACTIVATION. Inside a function it is a frame slot, which
    recursion gives a fresh copy of; at top level there is no activation to
    belong to and nothing that can re-enter, so it stays a hidden global. A
    caller cannot get this wrong by accident any more, because NewHidden is the
    only way to make one and EmitStoreHidden/EmitLoadHidden are the only way to
    reach it. }
  THiddenSlot = record
    Idx: Integer;
    IsLocal: Boolean;
  end;

  { `is this a function of the library?` -- the host's answer, for a TYPE whose
    constructor would hide one. See OnIsLibraryName. }
  TPhosphorNameQuery = function(const AName: String): Boolean of object;

  { What a TYPE leaves for the checks at the end of the program. }
  TTypeInfo = record
    Line: Integer;
    FirstFunc: Integer;                // its constructors in UserFuncs, one per count of values
    { The instructions of each field's default, First > Last where it has none. }
    DefFirst, DefLast, DefLine: array of Integer;
  end;

  { What a FUNCTION or SUB leaves for the same checks. One routine is as many entries
    in UserFuncs as counts of arguments it takes, side by side from FirstFunc. }
  TRoutineInfo = record
    Spelled: String;
    Line: Integer;
    FirstFunc, Least, Most: Integer;
    { The value of each parameter, then of each local. First > Last where none. }
    Values: TTypeInfo;
    Names: array of String;
  end;

  TRoutineConst = record
    Name, Spelled, Routine: String;
    Line, FirstFunc: Integer;          // FirstFunc: whose it is, as in TRoutineInfo
    Val: TValue;
  end;

  { One side of a SWAP, as EmitReadTarget leaves it: a scalar's name; an @-array
    element whose handle and indices were evaluated ONCE into Slots (the handle
    first), so the write stores to the element that was read; or a record's Field,
    with only the handle in Slots. }
  TSwapTarget = record
    Field: String;
    Name: String;
    Line: Integer;
    IsElem: Boolean;
    Slots: array of THiddenSlot;
  end;

  TPhosphorCompiler = class
  private
    FLex: TLexer;
    FProg: TProgram;
    FFailed: Boolean;
    FErr: String;
    FErrLine: Integer;
    FErrAtEof: Boolean;
    FErrUnterminated: Boolean;
    { False while the parser is reading tokens, True once it has finished with
      the input and only the whole-program checks are left. Fail reads it -- see
      the comment there -- because "the lexer is sitting at the end" and "the
      parser asked for a token and there was none" are two different facts and
      only the second one means "read another line". }
    FParseDone: Boolean;
    FExprDepth: Integer;
    FInlineLine: Integer;  // the innermost one-line IF's line, 0 outside one; see AtStatementEnd
    FStmtTarget: String;   // the name the current statement assigns, '' for none; see SpellingFor
    FStmtTargetRaw: String;//   and that name as the statement writes it
    FStmtDepth: Integer;   // block nesting; see THE PARSER'S DEPTH BUDGET
    FBool: Boolean;
    FVarNames: array of String;
    FVarSpellings: array of String;   // as written, parallel to FVarNames (r3)
    FVarTypes: array of TVarType;
    FVarCount: Integer;
    FHidden: Integer;
    // compile-time named constants (const NAME = literal), case-insensitive
    FConstNames: array of String;
    FConstVals: array of TValue;
    { The constants of the routine being compiled stand after those of the program, and
      go with it: FConstGlobal is where they begin. }
    FConstSpelled: array of String;
    FConstLines: array of Integer;
    FConstCount, FConstGlobal: Integer;
    FRoutineConsts: array of TRoutineConst;
    FRoutines: array of TRoutineInfo;
    { How many slots of the header have their value; the rest are declared and may not
      be read yet. MaxInt outside a header. }
    FReadySlots: Integer;
    FVarLines: array of Integer;      // where each global was first named
    FEntryLine: Integer;              // see EntryLine
    FEntryFiles: Integer;             // how many files the earlier entries included
    FWatchName: String;               // see WatchFrom
    FWatchFunc: Integer;
    FWatching: Boolean;
    // current-function scope (params + locals live in a frame, not the globals)
    FInFunction: Boolean;
    FInSub: Boolean;
    FSubIdx: TNameIndex;              // name/arity of every `sub`
    FMakerIdx: TNameIndex;            // each type's constructor -> its place in FTypes
    FTypes: array of TTypeInfo;            // parallel to FProg.Records
    FFieldLine: array of Integer;          // first use of each field number, 0 = declared only
    FOnIsLibraryName: TPhosphorNameQuery;
    FLocalNames: array of String;
    FLocalSpellings: array of String; // as written, parallel to FLocalNames (r3)
    FLocalTypes: array of TVarType;
    FLocalCount: Integer;
    FRetType: TVarType;
    { The opStmt of every `return` in the function being compiled. Each is
      re-patched to the body's END once that is known (ParseFunction): had the
      return succeeded, control would have left the function, so that is where
      "past this statement" is for `resume next` -- not the next line of text. }
    FRetStmts: array of Integer;
    // loop context stack (for BREAK / CONTINUE)
    FLoopBreaks: array of array of Integer;
    FLoopConts: array of array of Integer;
    FLoopDepth: Integer;
    // labels and the GOTO/GOSUB sites that reference them. Keyed by name:
    // a numeric line label is stored as its digits (IntToStr), a named label
    // as its (lowercased) identifier -- the two can never collide because an
    // identifier cannot begin with a digit.
    FLabelName: array of String;
    FLabelPos: array of Integer;
    FLabelCount: Integer;
    { The three name tables above, indexed (docs/decisions.md, "No fixed
      global-variable cap"): each was a front-to-back scan per name, so N globals
      compiled in N^2/2 compares. Cleared with the table each one indexes. }
    FVarIdx, FLocalIdx, FLabelIdx: TNameIndex;
    FGotoInstr: array of Integer;
    FGotoName: array of String;
    { THE LINE OF THE JUMP, remembered because the only place that can report on
      it runs after the whole body has been parsed and the lexer is gone.

      ResolveGotos and RecordLabel each passed a literal 0, and 0 is not even an
      obviously-invalid marker downstream: PhosphorEngine clamps it to 1, so
      `goto nowhere` on line 400 of a file sent the reader to line 1 -- a
      plausible-looking line, which is worse than none. Every other diagnostic in
      this file carries FLex.Cur().Line or t.Line; these two are the exceptions
      because the fact was thrown away at the site that had it. }
    FGotoLine: array of Integer;
    FGotoCount: Integer;
    FOnInclude: TPhosphorIncludeFunc;
    FFiles: TPhosphorFiles;        // as shown in messages
    FFileKeys: array of String;    // parallel: which file it really is
    procedure Fail(const AMsg: String; ALine: Integer);
    procedure FailUnclosed(const AOpener: TToken);
    function  CloserMissing(AKind: TTokenKind): Boolean;
    function  RanIntoCloser(AAnything: Boolean): Boolean;
    procedure FailUnterminated(const AOpener: String;
      const ATerminators: array of String; AOpenLine: Integer);
    procedure Expect(AKind: TTokenKind; const AWhat: String);
    function IsKeyword(const AKw: String): Boolean;
    function AtStatementEnd: Boolean;
    function CurIsTerm(const ATerms: array of String): Boolean;
    function SpellingFor(const AName: String): String;
    function VarIndex(const AName: String; ALine: Integer): Integer;
    function OfThisEntry(ALine: Integer): Boolean;
    procedure AddConst(const AName, ASpelled: String; ALine: Integer; const AVal: TValue);
    procedure BeginWatch;
    function WatchedLocal(const AName: String): Boolean;
    function NewHiddenVar(AType: TVarType): Integer;
    function NewHidden(AType: TVarType): THiddenSlot;         // see THiddenSlot
    procedure EmitStoreHidden(const ASlot: THiddenSlot; ALine: Integer);
    procedure EmitLoadHidden(const ASlot: THiddenSlot; ALine: Integer);
    function LocalIndex(const AName: String): Integer;
    function ConstIndex(const AName: String): Integer;
    procedure ParseConsts(const ARoutine: String);
    function ConstAhead: Boolean;
    function LocalAhead: Boolean;
    procedure DeclareHeader(const ARoutine: String; out AParams: Integer);
    procedure CheckRoutineConsts;
    procedure CheckEndless;
    procedure AddLocal(const AName: String);
    procedure EmitLoadVar(const AName: String; ALine: Integer);
    procedure EmitStoreVar(const AName: String; ALine: Integer);
    function CompoundOp(K: TTokenKind): TOpcode;
    function IsReservedWord(const S: String): Boolean;
    procedure ParseFunction(AIsSub: Boolean);   // `sub`: a function that answers nothing
    procedure CheckSubsAnswerNothing;
    procedure PushLoop;
    procedure PopLoop;
    procedure AddBreak(AInstr: Integer);
    procedure AddCont(AInstr: Integer);
    procedure PatchBreaks(ATarget: Integer);
    procedure PatchConts(ATarget: Integer);
    function EmitLoopBoundary(ALine: Integer): Integer;
    procedure RecordLabel(const AName: String; APos, ALine: Integer);
    procedure AddGoto(AInstr: Integer; const AName: String; AReturns: Boolean;
      ALine: Integer);
    procedure ResolveGotos;
    procedure ParseExpr;
    procedure ParseOr;
    procedure ParseAnd;
    procedure ParseNot;
    procedure ParseComparison;
    procedure ParseAdditive;
    procedure ParseMultiplicative;
    procedure ParsePower;
    procedure ParseUnary;
    procedure ParsePrimary;
    procedure ParseJsonLiteral;   // [ ... ] / { ... } assigned to a handle
    procedure ParseOnGoto;        // on <expr> goto/gosub label1, label2, ...
    procedure ParseOnError;       // on error goto <label> | on error goto 0
    procedure ParseCall(const AName: String; ALine: Integer);
    procedure ParseCondition;
    procedure ParseBlockUntil(const ATerms: array of String);
    procedure ParseIf;
    procedure ParseSignedPrimary;
    procedure ParseInlineStatements;
    procedure ParseWhile;
    procedure ParseDo;
    procedure ParseRepeat;
    procedure ParseFor;
    function  ForEachAhead: Boolean;      // `for each x`, and not a variable called each
    procedure ParseForEach;
    // records
    function  TypeAhead: Boolean;
    function  TypeCloses: Boolean;
    procedure ParseType;
    procedure CheckTypes;
    procedure EmitField(AOp: TOpcode; const AName: String; ALine: Integer);
    procedure ParseFieldName(out AName: String);
    procedure ParseFields(AType: TVarType; ALine: Integer);     // .x.y[..] after a value
    procedure ParseFieldStatement(ALine: Integer);              // the same, where it may be assigned
    function  FieldAfterParens(AAt: Integer): Boolean;
    function  ParseIndices(ALine: Integer): Integer;
    procedure EndFor(ALine: Integer);     // the `next` of either
    procedure ParseSelect;
    procedure ParseTrace;         // trace <expr>
    procedure ParseBreakpoint;    // breakpoint <msg> [, <expr>]*
    procedure ParseInput(AIsLine: Boolean);  // input / line input (console or #file)
    procedure ParseOpen;          // open <path> for input|output|append as #n
    procedure ParseClose;         // close [#n [, #n]...]  (bare = close all)
    procedure ParseSeek;          // seek #n, <1-based position>
    procedure ParseSwap;          // swap <lvalue>, <lvalue>
    procedure ParsePrintFile(AAddNewline: Boolean);   // print #n [, item[; item...]]
    procedure ParsePrintUsing(AAddNewline: Boolean);  // print using fmt$; args
    procedure EmitReadTarget(APos: Integer; out ATarget: TSwapTarget);   // SWAP: emit code that reads an lvalue
    procedure EmitWriteTarget(const ATarget: TSwapTarget; const ATemp: THiddenSlot); // SWAP: assign a temp into an lvalue
    procedure SkipTarget;         // SWAP: advance the lexer past one lvalue
    function  NeedsSwapCheck(const ATo, AFrom: TSwapTarget): Boolean;  // SWAP: can ATo's store fail?
    function  SwapCheckSlot(const ATo: TSwapTarget): THiddenSlot;     // SWAP: the check temporary
    function  InputTypeCode(const AName: String): Integer;
    procedure ParseInclude;        // include "file", at the top level of a program
    procedure ParseStatement;      // the depth-guarded door; calls the body below
    procedure ParseStatementBody;
  public
    destructor Destroy; override;
    function Compile(const ASource: String; out AProg: TProgram): Boolean;
    property ErrorMessage: String read FErr;
    { See FileOfLine for a line in an included file. }
    property ErrorLine: Integer read FErrLine;
    { nil refuses every `include`. See TPhosphorIncludeFunc. }
    property OnInclude: TPhosphorIncludeFunc read FOnInclude write FOnInclude;
    { For a REPL, whose source is every entry so far: the line the new one begins on. A
      name an earlier entry read as a variable may still be declared a constant. }
    property EntryLine: Integer read FEntryLine write FEntryLine;
    { For a debugger, which compiles the source again with `AName = (expression)` as its
      last line. From there on a name means what it means in the routine AFunc, an index
      of UserFuncs: its constants are known, and a constant of the program that a parameter
      or a local of it hides is not. -1, and '', for the program itself. }
    procedure WatchFrom(const AName: String; AFunc: Integer);
    { Asked for the constructor of each TYPE; unset, a type may take any name. }
    property OnIsLibraryName: TPhosphorNameQuery read FOnIsLibraryName write FOnIsLibraryName;
    { The files included so far, on a failed compile too. }
    property IncludeFiles: TPhosphorFiles read FFiles;
    { True when the PARSER ran out of input -- it asked for the next token and the
      file had ended -- rather than failing on a token it could read. Only then can
      reading another line help. A check that runs after the parse answers False
      even though the lexer is sitting at the end by then: `goto nowhere` is not a
      program that needs another line, it is a program that is wrong. }
    property ErrorAtEndOfInput: Boolean read FErrAtEof;
    { True when the failure is A BLOCK THAT WAS NEVER CLOSED, as opposed to any
      other syntax error that happens to sit at the end of the input. This is the
      fact a line-at-a-time host needs, and it is recorded rather than spelled,
      because the host used to recover it by comparing ErrorMessage with nine
      string literals of its own -- see FailUnterminated. }
    property ErrorUnterminatedBlock: Boolean read FErrUnterminated;
  end;

implementation

const
  ONLY_A_VARIABLE = ' takes a variable, not a field or an element: use one, then assign it';

{ THE PARSER'S DEPTH BUDGET -- and it is spent by every kind of nesting, not one.

  This is a recursive-descent parser, so nesting in the SOURCE is a run of stack
  frames in the parser: a '(' or a call argument re-enters ParseExpr, a prefix
  operator re-enters ParseUnary / ParseSignedPrimary / ParseNot, and the body of
  an if/while/do/repeat/for/select re-enters ParseStatement through
  ParseBlockUntil. Enough of any one of them exhausts the process stack, and a
  stack overflow is not an exception a handler can catch: the process DIES --
  0xC0000005 on Windows, exit 139 on Linux with not one byte on stdout or stderr
  -- so the crash guard the host installs never sees it, and an embedding host
  goes down with the script it was running.

  A ceiling was added for parentheses first, in the stated belief that ParseExpr
  is "THE ONE PLACE a nested expression passes through". It is not, and the
  belief is what made the guard look finished. `print ----...1` (a run of unary
  minus), `print 2 ^ ---...1` (the exponent's own signed-primary rule), the
  one-line `if c then if c then if c then ...`, and 20000 nested block IFs -- one
  loop of a code generator -- each recurse on a path that never passes through
  ParseExpr, and each still killed the process AFTER that guard existed. So the
  count now lives at each place the recursion actually is:

    MaxExprDepth   spent by ParseExpr (a parenthesis, an argument, an index) and
                   by each prefix operator ACTUALLY CONSUMED, since a chain of
                   them nests exactly the way a chain of parentheses does. It is
                   deliberately not spent by ParseUnary/ParseNot on entry: those
                   are called once per operand in `a * b * c` without recursing
                   at all, and charging them there would make a flat expression
                   pay for depth it never uses -- and would quietly cut the
                   parenthesis ceiling this constant names to a third of it.
    MaxBlockDepth  spent by ParseStatement, the single door every nested block
                   goes through, whichever statement opened it.

  256 of each is far past anything a person writes and far short of a crash --
  the measured cliff was between 10000 and 20000 nested statements. Only NESTING
  is counted, never length: `a + b + c + ...` is a loop in ParseAdditive and one
  statement after another is a loop in ParseBlockUntil, so long expressions and
  long programs are unaffected however long they get. }
const
  MaxExprDepth  = 256;
  MaxBlockDepth = 256;

{ Built from the constants rather than written out, so the number in the message
  cannot drift from the number that is enforced. tests/negative/23 reads it. }
function TooDeepExpr: String;
begin
  Result := 'expression nests more than ' + IntToStr(MaxExprDepth) + ' levels deep';
end;

function TooDeepBlock: String;
begin
  Result := 'blocks nest more than ' + IntToStr(MaxBlockDepth) + ' levels deep';
end;

{ Every failure also records WHETHER THE INPUT HAD RUN OUT, which is a different
  fact from what the message says and cannot be recovered from the text.

  A file does not care: either way it is a syntax error. The REPL cares completely
  -- the first means "read another line", the second means "this can never be fixed
  by reading more". Without the distinction a typo in a case label made the prompt
  swallow every line that followed it, for ever, because no continuation can satisfy
  an error that has already been typed.

  WHAT MADE THE FLAG NECESSARY HAS SINCE MOVED, so read this as the reason it is
  still here rather than as a description of today's messages. It used to be that
  "expected 'endselect'" was produced both when the file simply ended mid-block and
  when a wrong token turned up where the terminator belonged, and nothing in the
  text told the two apart. Those end-of-input shapes now go through
  FailUnterminated, which names the line the block opened on and records the fact
  as FErrUnterminated, so every message Fail still produces for a block describes a
  REAL token -- "expected 'case' or 'endselect'" now means a label this parser could
  not read, never a file that ran out.

  So FErrUnterminated alone would answer the host today. FErrAtEof is kept beside it
  as the belt: it is inferred here, for every failure the PARSER raises, from the
  token the parser is actually looking at, so a FailUnterminated site added later
  WITHOUT its tkEOF guard sets FErrUnterminated at a real token and this flag is
  what stops the prompt waiting for a continuation that can never arrive.

  AND "THE PARSER RAISES" IS THE LOAD-BEARING HALF OF THAT SENTENCE, because the
  lexer outlives the parse. `goto nowhere` fails in ResolveGotos, which runs after
  the statement loop has consumed the whole file, so the token this routine sees is
  tkEOF for a failure that has nothing to do with the input running out -- and this
  flag said so, for 2046 of the 4886 refusals in the corpus sweep. It read as a
  different copy of the value than the one that decides: the question is whether
  the PARSER wanted a token and found none, not where the lexer happens to be
  parked. FParseDone answers it, and Compile's lexical branch below is the mirror
  case at the other end -- the parser has not started yet there.

  The narrowing costs the host nothing (it asks for both facts, and a failure that
  sets FErrUnterminated is always one the parser raised) and buys the invariant
  that makes the flag half gateable: over every truncation of the project's whole
  corpus, THESE TWO FLAGS NOW AGREE, which tests/probe_limits.lpr asserts on every
  run. A construct added later that runs out of input, reports the right line and
  forgets to record the fact turns that assertion red. }
procedure TPhosphorCompiler.Fail(const AMsg: String; ALine: Integer);
var opener: TToken;
begin
  if FFailed then Exit;
  { THE INPUT ENDED INSIDE A BRACKET, whatever it was that was wanted next: another
    line may bring it, so the prompt reads on. A brace is ParseJsonLiteral's. }
  if (not FParseDone) and (FLex <> nil) and FLex.Ok() and FLex.AtLastEnd() and
     FLex.UnclosedBehind(opener) and (opener.Kind <> tkLBrace) then
  begin
    FailUnclosed(opener);
    Exit;
  end;
  FFailed := True;
  FErr := AMsg;
  FErrLine := ALine;
  FErrAtEof := (not FParseDone) and (FLex <> nil) and (FLex.Cur().Kind = tkEOF) and
    FLex.AtEnd();        // an included file that ended early is not mended by another line
  FErrUnterminated := False;
end;

procedure TPhosphorCompiler.FailUnclosed(const AOpener: TToken);
var
  o, c: String;
begin
  case AOpener.Kind of
    tkLParen:   begin o := '('; c := ')'; end;
    tkLBracket: begin o := '['; c := ']'; end;
  else
    o := '{'; c := '}';
  end;
  FFailed := True;
  FErr := '''' + o + ''' on line ' + FProg.LineText(AOpener.Line) +
          ' without a matching ''' + c + '''';
  FErrLine := AOpener.Line;
  FErrUnterminated := FLex.AtLastEnd();
  FErrAtEof := FErrUnterminated;
end;

{ AKind, a closer, is wanted and is not at the cursor. When the bracket it would close
  opened on an EARLIER line and its closer never comes, the token at the cursor is an
  innocent one the bracket ran into, and the bracket is the thing to name. Any other
  failure, on whatever line, is about the token it says: a bracket the author has yet
  to close must not hide it. A closer that closes nothing is one of those: the mistake
  is the closer, on its own line. }
function TPhosphorCompiler.CloserMissing(AKind: TTokenKind): Boolean;
var opener: TToken;
begin
  Result := FLex.UnclosedBehind(opener) and not FLex.Cur().Stray and
            ((opener.Line <> FLex.Cur().Line) or FLex.AtFileEnd());
  if not Result then Exit;
  case AKind of
    tkRParen:   Result := opener.Kind = tkLParen;
    tkRBracket: Result := opener.Kind = tkLBracket;
    tkRBrace:   Result := opener.Kind = tkLBrace;
  else
    Result := False;
  end;
  if Result then FailUnclosed(opener);
end;

{ The same, where what is wanted is a value or a name and not the closer: after
  `max(1,` a `]` that closes something further out says the '(' never was, and so does
  the end of an included file, and whatever a parameter list runs into (AAnything) but
  another opener, which is its own mistake. In a brace a line may end anywhere, so there
  the end of one says nothing of the brace: `"b": 2 +` is about its own `+`. }
function TPhosphorCompiler.RanIntoCloser(AAnything: Boolean): Boolean;
var opener: TToken;
begin
  Result := FLex.UnclosedBehind(opener) and not FLex.Cur().Stray;
  if not Result then Exit;
  if FLex.AtFileEnd() then
    Result := opener.Kind <> tkLBrace
  else
    Result := (AAnything or (FLex.Cur().Kind in [tkRParen, tkRBracket, tkRBrace])) and
              not (FLex.Cur().Kind in [tkLParen, tkLBracket, tkLBrace]) and
              (opener.Line <> FLex.Cur().Line);
  if Result then FailUnclosed(opener);
end;

{ ANYTHING THAT WAS OPENED AND NEVER CLOSED IS REPORTED WHERE IT OPENED, and it is
  recorded as that KIND of failure rather than left to be recognised by its wording.

  WHO HAS TO CALL THIS IS A CHECKABLE FACT, not a list to remember. A diagnostic
  can only name the end of the input if the parser is LOOKING at the end of the
  input, and the only way to get there is to skip line breaks until they run out.
  There are exactly three such loops in this file -- grep `while FLex.Cur().Kind =
  tkEOL` -- and every one of them is guarded: ParseBlockUntil exits at tkEOF and
  leaves its caller to call this; ParseSelect tests tkEOF and calls this;
  ParseJsonLiteral's SkipEolsOk tests tkEOF and calls this. Everywhere else the
  parser stops at a real token on a real line, which is why `b = a +` at the end of
  a file has always reported correctly and an unclosed literal did not.

  A fourth such loop added later is the way this comes back, so it is swept rather
  than promised: tests/probe_limits.lpr truncates the project's whole .bas corpus
  at every line and fails if any diagnostic names a line past the end of its file.

  Two separate defects meet here.

  The line. Every one of these failures used to pass FLex.Cur().Line, which at
  this point is the end of the input -- and because the lexer synthesises a final
  tkEOL before tkEOF, a file that ends with a newline reported a line ONE PAST ITS
  LAST. A 3-line file answered "b.bas:4", a location that cannot be opened, cannot
  be fixed, and looks plausible enough that an editor will try to scroll to it
  (PhosphorIDE clamps it before scrolling, which is a workaround for a diagnostic
  that should not need one). The end of a file is the one place in it where the
  user can change nothing. The opening line is the only actionable location, every
  one of these parsers is already holding it, and every one of them threw it away.

  The wording. The engine already had this diagnostic in the mirror direction --
  OrphanKeyword says "'endif' without a matching 'if'" for a terminator with no
  opener -- so an unclosed opener says "'if' on line 3 without a matching 'endif'"
  and the two halves of the same mistake read as one family.

  The flag. host/console/phosphor.lpr decided whether the REPL should keep reading
  by comparing ErrorMessage against NINE STRING LITERALS copied into the host. The
  wording above could not have been changed without silently breaking multi-line
  block entry at the prompt: no compiler error, no gate, no golden -- exactly the
  defect that cost `for` at the prompt on 2026-09-06, arriving from the other side.
  The host needs a FACT, not a sentence, so the fact is written down here and the
  literals are gone.

  WHICH CLEAR IS LOAD-BEARING, since three of them look alike and only one is:
  TPhosphorCompiler.Compile clears the flag on the way in, and that is the one that
  makes a reused compiler safe. Fail's clear can never be the only thing standing
  between a stale True and a host, because every call site below is guarded by an
  `if FFailed then Exit` -- it is belt, and worth keeping as belt, because the cost
  is one assignment and the failure it would prevent is a wedged prompt. One level
  up, TPhosphorEngine.ClearErrorState is what keeps the ENGINE's copy honest, and
  that one IS load-bearing: it is called by all six entry points, including the two
  that never compile anything. }
procedure TPhosphorCompiler.FailUnterminated(const AOpener: String;
  const ATerminators: array of String; AOpenLine: Integer);
var
  i: Integer;
  wanted: String;
begin
  if FFailed then Exit;
  { THE QUOTING BELONGS TO THIS ROUTINE, which is why the terminators arrive as a
    LIST rather than as a phrase. `while` is the one block with two spellings of
    its terminator, and the first version of this was handed the pre-quoted
    alternation `endwhile'' or ''wend` at that call site so the wrapper's own
    quotes would land around the whole thing. It produced the right sentence and
    left the parameter meaning two different things -- a terminator at six sites
    and a fragment of the message at the seventh -- with nothing but a comment
    keeping the next caller's quotes balanced. }
  wanted := '';
  for i := Low(ATerminators) to High(ATerminators) do
  begin
    if i > Low(ATerminators) then wanted := wanted + ' or ';
    wanted := wanted + '''' + ATerminators[i] + '''';
  end;
  Fail('''' + AOpener + ''' on line ' + FProg.LineText(AOpenLine) +
       ' without a matching ' + wanted, AOpenLine);
  FErrUnterminated := True;
end;

procedure TPhosphorCompiler.Expect(AKind: TTokenKind; const AWhat: String);
begin
  if FFailed then Exit;
  if FLex.Cur().Kind <> AKind then
  begin
    if CloserMissing(AKind) then Exit;
    Fail('expected ' + AWhat, FLex.Cur().Line);
  end
  else
    FLex.Advance();
end;

function TPhosphorCompiler.IsKeyword(const AKw: String): Boolean;
begin
  Result := (FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = AKw);
end;

{ WHERE A STATEMENT ENDS, in one place (ledger n27). The end of the line, the
  end of the input, a ':' separator -- and, inside a one-line IF, the `else`
  that ends its THEN branch. A statement whose operand is optional (a bare
  print/println, close, return) asks this before it reads one; each used to
  carry its own copy of the first three, so `if c then println else ...`
  took `else` for an expression and failed. An expression already stops at
  `else` (it is an identifier no operator follows), which is why only the
  optional-operand statements needed it.
  ON THE IF'S OWN LINE, not while one is being parsed. A then-branch can open
  a block -- `if c then for ...`, `if c then if d then`, even a function -- whose
  body runs on to later lines, and there `else` is an ordinary name again. A
  depth counter held for the whole parse made `println else` end at the `else`
  on every one of those lines: a refused program, or one that silently ran its
  next statement as an else arm (2026-10-07). }
function TPhosphorCompiler.AtStatementEnd: Boolean;
begin
  Result := (FLex.Cur().Kind in [tkEOL, tkEOF, tkColon]) or
            ((FInlineLine > 0) and (FLex.Cur().Row = FInlineLine) and IsKeyword('else'));
end;

function TPhosphorCompiler.CurIsTerm(const ATerms: array of String): Boolean;
var i: Integer;
begin
  Result := False;
  if FLex.Cur().Kind <> tkIdent then Exit;
  for i := 0 to High(ATerms) do
    if FLex.Cur().StrVal = ATerms[i] then Exit(True);
end;

{ The spelling a new table entry is shown under (ledger r3): as it is FIRST
  WRITTEN. The name the statement assigns, when that is the name being created,
  is spelled as the statement's target writes it; any other name as the nearest
  token behind the parser, which is the token being read when it is created. A
  compiler temporary has none.
  The nearest token alone, which is what this was, is wrong for the most common
  statement there is: an assignment creates its global only after the right-hand
  side, so `Total = TOTAL + 1` showed TOTAL, `total = Total(3)` the FUNCTION's
  spelling and `lEN = Len(s$)` the builtin's (2026-10-07). A first draft took the
  earliest token of the whole statement instead and made a line declaring N names
  cost N squared: m4's probe caught it. This costs one comparison. (A second draft
  also skipped call tokens in the nearest-token scan; a mutation sweep found that
  no program can tell -- a name is only ever created later than its own token by
  an assignment, which the target already answers -- so it was taken out.) }
function TPhosphorCompiler.SpellingFor(const AName: String): String;
begin
  if IsTemporaryName(AName) then Exit('');
  if (FStmtTarget <> '') and (AName = FStmtTarget) then Exit(FStmtTargetRaw);
  Result := FLex.SpellingNear(AName);
end;

{ Does ALine belong to what is being compiled now, and not to an earlier entry of a REPL?
  The line of an included file is a number above every line of the source (FileOfLine),
  so it is asked which entry included that file. }
function TPhosphorCompiler.OfThisEntry(ALine: Integer): Boolean;
begin
  if Length(FFiles) = 0 then Result := ALine >= FEntryLine
  else if ALine < LinesPerFile then Result := ALine >= FEntryLine
  else Result := ALine div LinesPerFile > FEntryFiles;
end;

{ ALine: where the name is written, which is not where the parser is when an assignment
  comes to its target. }
function TPhosphorCompiler.VarIndex(const AName: String; ALine: Integer): Integer;
begin
  Result := FVarIdx.Find(AName);
  if Result >= 0 then Exit;
  if FVarCount = Length(FVarNames) then
  begin
    SetLength(FVarNames, (FVarCount + 1) * 2);
    SetLength(FVarSpellings, (FVarCount + 1) * 2);
    SetLength(FVarTypes, (FVarCount + 1) * 2);
    SetLength(FVarLines, (FVarCount + 1) * 2);
  end;
  FVarNames[FVarCount] := AName;
  FVarLines[FVarCount] := ALine;
  FVarSpellings[FVarCount] := SpellingFor(AName);
  FVarTypes[FVarCount] := VarTypeOf(AName);
  FVarIdx.Put(AName, FVarCount);
  Result := FVarCount;
  Inc(FVarCount);
end;

function TPhosphorCompiler.NewHiddenVar(AType: TVarType): Integer;
var name: String;
begin
  name := TemporaryNamePrefix + IntToStr(FHidden);
  Inc(FHidden);
  Result := VarIndex(name, 0);
  FVarTypes[Result] := AType;   // override the suffix-derived type
end;

{ A temporary for the activation, or for the program when there is no activation.
  See THiddenSlot for what this exists to prevent.

  The name is generated from the same FHidden counter either way, so it can
  collide with no other temporary, and it begins with TemporaryNamePrefix, which
  is what keeps it from colliding with anything a program can write. The sentence
  that stood here said an identifier cannot begin with '_' -- PhosphorLexer's
  IsIdentStart accepts '_', so it can, and the old '__h' names were forgeable. A
  program that wrote `__h0` and then used SELECT at the top level had the SELECT
  subject handed its variable: VarIndex matched the name that was already there.
  Measured 2026-09-11; see TemporaryNamePrefix. Inside a function it becomes a
  frame slot:
  ParseFunction rewrites the local-type table from FLocalCount AFTER the body is
  parsed, precisely so slots the body adds are sized in, and the FOR bound
  already relied on that. The type is set outright, exactly as NewHiddenVar sets
  it for a global, because a generated name has no suffix to derive one from and
  a SELECT subject or a SWAP temporary is vtAny. }
function TPhosphorCompiler.NewHidden(AType: TVarType): THiddenSlot;
var name: String;
begin
  if FInFunction then
  begin
    name := TemporaryNamePrefix + IntToStr(FHidden);
    Inc(FHidden);
    AddLocal(name);
    Result.Idx := FLocalCount - 1;
    Result.IsLocal := True;
    FLocalTypes[Result.Idx] := AType;   // override the suffix-derived type
  end
  else
  begin
    Result.Idx := NewHiddenVar(AType);
    Result.IsLocal := False;
  end;
end;

procedure TPhosphorCompiler.EmitStoreHidden(const ASlot: THiddenSlot; ALine: Integer);
begin
  if ASlot.IsLocal then FProg.Emit(opStoreLocal, ASlot.Idx, 0, ALine)
  else FProg.Emit(opStoreVar, ASlot.Idx, 0, ALine);
end;

procedure TPhosphorCompiler.EmitLoadHidden(const ASlot: THiddenSlot; ALine: Integer);
begin
  if ASlot.IsLocal then FProg.Emit(opLoadLocal, ASlot.Idx, 0, ALine)
  else FProg.Emit(opLoadVar, ASlot.Idx, 0, ALine);
end;

function TPhosphorCompiler.LocalIndex(const AName: String): Integer;
begin
  Result := -1;
  if not FInFunction then Exit;
  Result := FLocalIdx.Find(AName);
end;

{ Is it a parameter or a local where the watch stands? The expression is compiled outside
  the routine, so there such a name looks like a global of the program. }
function TPhosphorCompiler.WatchedLocal(const AName: String): Boolean;
var i: Integer;
begin
  Result := False;
  if FWatching and (FWatchFunc >= 0) then
    for i := 0 to FProg.LocalCount(FWatchFunc) - 1 do
      if FProg.LocalName(FWatchFunc, i) = AName then Exit(True);
end;

function TPhosphorCompiler.ConstIndex(const AName: String): Integer;
var i: Integer;
begin
  Result := -1;
  if FWatching and WatchedLocal(AName) then Exit;
  // From the end: a routine's own constant hides the program's.
  for i := FConstCount - 1 downto 0 do
    if FConstNames[i] = AName then Exit(i);
end;

procedure TPhosphorCompiler.AddLocal(const AName: String);
begin
  if FLocalCount = Length(FLocalNames) then
  begin
    SetLength(FLocalNames, (FLocalCount + 1) * 2);
    SetLength(FLocalSpellings, (FLocalCount + 1) * 2);
    SetLength(FLocalTypes, (FLocalCount + 1) * 2);
  end;
  FLocalNames[FLocalCount] := AName;
  FLocalSpellings[FLocalCount] := SpellingFor(AName);
  FLocalTypes[FLocalCount] := VarTypeOf(AName);
  FLocalIdx.Put(AName, FLocalCount);
  Inc(FLocalCount);
end;

{ A name that is a parameter/local of the current function refers to a frame
  slot; any other name is a global. }
procedure TPhosphorCompiler.EmitLoadVar(const AName: String; ALine: Integer);
var li: Integer;
begin
  li := LocalIndex(AName);
  if li >= FReadySlots then
    Fail('''' + FLex.Cur().Raw + ''' has no value yet here: values are given from left to right', ALine)
  else if li >= 0 then FProg.Emit(opLoadLocal, li, 0, ALine)
  else FProg.Emit(opLoadVar, VarIndex(AName, ALine), 0, ALine);
end;

procedure TPhosphorCompiler.EmitStoreVar(const AName: String; ALine: Integer);
var li: Integer;
begin
  // THE INNER BINDING IS ASKED FIRST, and that order is the whole point: a
  // parameter or a `local` of the CURRENT function is a frame slot and shadows
  // anything of the same name outside it. See EmitLoadVar.
  li := LocalIndex(AName);
  if li >= 0 then
  begin
    FProg.Emit(opStoreLocal, li, 0, ALine);
    Exit;
  end;
  // A name declared `const' is a fixed value, not a slot -- writing to it (by
  // '=', a compound op, READ, or a FOR variable) is a compile error, so a const
  // and a like-named GLOBAL can never quietly coexist. Asked second, so
  // `size = size + 1` inside `function area(size)` is an ordinary parameter
  // update and no longer reports `cannot assign to constant size` at a line the
  // author wrote as one.
  if ConstIndex(AName) >= 0 then
  begin
    Fail('cannot assign to constant ' + FConstSpelled[ConstIndex(AName)], ALine);
    Exit;
  end;
  FProg.Emit(opStoreVar, VarIndex(AName, ALine), 0, ALine);
end;

function TPhosphorCompiler.CompoundOp(K: TTokenKind): TOpcode;
begin
  case K of
    tkMinusEq: Result := opSub;
    tkStarEq:  Result := opMul;
    tkSlashEq: Result := opDivReal;
  else
    Result := opAdd;   // tkPlusEq
  end;
end;

{ True for the words that begin (or are) a statement or block token. A `name:'
  is a named label only when name is NOT one of these -- so a keyword statement
  followed by a ':' separator (`return :', `break :') is never read as a label.
  `const'/`elseif' stay here too: they work as variables via assignment, not as
  label names. }
function TPhosphorCompiler.IsReservedWord(const S: String): Boolean;
begin
  case S of
    'if', 'then', 'else', 'elseif', 'endif',
    'while', 'endwhile', 'wend', 'do', 'loop', 'repeat', 'until',
    'for', 'to', 'step', 'next',
    'select', 'case', 'endselect',
    'function', 'endfunction', 'return', 'local',
    'gosub', 'goto', 'break', 'continue', 'end',
    'let', 'const', 'data', 'read', 'restore',
    'print', 'println', 'dim',
    'trace', 'breakpoint',
    // The classic I/O and standard-BASIC statements, added with them and never
    // added HERE -- which is why `close : rem done` became a label named "close"
    // and the file was never closed. Only words that can BEGIN a statement belong
    // in this list: `as`, `output` and `using` appear inside one and can still be
    // used as label names without ambiguity.
    'input', 'open', 'close', 'seek', 'swap', 'line', 'on', 'resume',
    'and', 'or', 'not', 'mod', 'true', 'false':
      Result := True;
  else
    Result := False;
  end;
end;

{ A `sub` compiles as a function, and answers nothing BY THIS CHECK: its call is
  a statement exactly when the value is popped at once, which only the expression
  statement emits. After the whole parse, because a call may come before the sub. }
procedure TPhosphorCompiler.CheckSubsAnswerNothing;
var i: Integer; called: String;
begin
  if FSubIdx.Count = 0 then Exit;
  for i := 0 to FProg.Count - 2 do
    if (FProg.Instr(i).Op = opCall) and (FProg.Instr(i + 1).Op <> opPop) then
    begin
      called := FProg.Consts.Get(FProg.Instr(i).A).Str;
      if FSubIdx.Find(called + '/' + IntToStr(FProg.Instr(i).B)) >= 0 then
      begin
        Fail('''' + called + ''' is a sub and answers nothing, so its call ' +
             'cannot be used as a value', FProg.Instr(i).Line);
        Exit;
      end;
    end;
end;

{ `const NAME`, and not a variable called const. }
function TPhosphorCompiler.ConstAhead: Boolean;
begin
  Result := IsKeyword('const') and (FLex.Peek().Kind = tkIdent);
end;

function TPhosphorCompiler.LocalAhead: Boolean;
begin
  Result := IsKeyword('local') and (FLex.Peek().Kind = tkIdent);
end;

procedure TPhosphorCompiler.AddConst(const AName, ASpelled: String; ALine: Integer; const AVal: TValue);
begin
  if FConstCount = Length(FConstNames) then
  begin
    SetLength(FConstNames, (FConstCount + 1) * 2);
    SetLength(FConstVals, (FConstCount + 1) * 2);
    SetLength(FConstSpelled, (FConstCount + 1) * 2);
    SetLength(FConstLines, (FConstCount + 1) * 2);
  end;
  FConstNames[FConstCount] := AName;
  FConstVals[FConstCount] := AVal;
  FConstSpelled[FConstCount] := ASpelled;
  FConstLines[FConstCount] := ALine;
  Inc(FConstCount);
end;

procedure TPhosphorCompiler.WatchFrom(const AName: String; AFunc: Integer);
begin
  FWatchName := LowerCase(AName);
  FWatchFunc := AFunc;
end;

procedure TPhosphorCompiler.BeginWatch;
var i, k: Integer;
begin
  FWatching := True;
  if (FWatchFunc < 0) or (FWatchFunc >= FProg.UserFuncCount) then
  begin
    FWatchFunc := -1;
    Exit;
  end;
  for i := 0 to High(FRoutines) do
    if (FWatchFunc >= FRoutines[i].FirstFunc) and
       (FWatchFunc <= FRoutines[i].FirstFunc + FRoutines[i].Most - FRoutines[i].Least) then
      for k := 0 to High(FRoutineConsts) do
        if FRoutineConsts[k].FirstFunc = FRoutines[i].FirstFunc then
          AddConst(FRoutineConsts[k].Name, FRoutineConsts[k].Spelled, FRoutineConsts[k].Line, FRoutineConsts[k].Val);
end;

{ CONST NAME = literal [, NAME = literal ...], for the program or for ARoutine. }
procedure TPhosphorCompiler.ParseConsts(const ARoutine: String);
var
  name: TToken;
  neg, signed: Boolean;
  val, fit: TValue;
  err: TPhosphorError;
  i: Integer;
begin
  repeat
    FLex.Advance();   // 'const', or the comma
    name := FLex.Cur();
    if name.Kind <> tkIdent then begin Fail('expected the name of a constant', name.Line); Exit; end;
    FLex.Advance();
    if FLex.Cur().Kind <> tkEQ then
    begin
      Fail('constant ' + name.Raw + ' needs a value: ''='' and a number or a string literal', name.Line);
      Exit;
    end;
    FLex.Advance();
    neg := FLex.Cur().Kind = tkMinus;
    signed := neg or (FLex.Cur().Kind = tkPlus);
    if signed then FLex.Advance();
    if signed and (FLex.Cur().Kind = tkString) then     // the sign used to be dropped
    begin
      Fail('const value: a sign goes before a number, and this is a text', FLex.Cur().Line);
      Exit;
    end;
    case FLex.Cur().Kind of
      tkInt:    if neg then val := ValInt(-FLex.Cur().IntVal) else val := ValInt(FLex.Cur().IntVal);
      tkDouble: if neg then val := ValDouble(-FLex.Cur().DblVal) else val := ValDouble(FLex.Cur().DblVal);
      tkString: val := ValStr(FLex.Cur().StrVal);
    else
      Fail('const value must be a number or a string literal', FLex.Cur().Line); Exit;
    end;
    FLex.Advance();
    // One literal and no expression: `const N = 2 + 3` is refused for its own reason
    // and not with a bare "expected end of line".
    if (not AtStatementEnd()) and (FLex.Cur().Kind <> tkComma) then
    begin
      Fail('const value must be a single number or string literal, not an expression', FLex.Cur().Line); Exit;
    end;
    { A CONST IS A BINDING, and is stored by the rule of an assignment: the suffix
      coerces (`const i% = 1.5` is 2) or refuses, here and not at the first line that
      uses it. Until 2026-09 the name was never asked, and `const s$ = 5` was reported
      far from its declaration. }
    err := StoreCheck(VarTypeOf(name.StrVal), val, fit);
    if IsError(err) then
    begin
      if err.Code = peTypeMismatch then
        Fail('cannot store ' + KindName(val.Kind) + ' into ' +
             VarTypeName(VarTypeOf(name.StrVal)) + ' constant ' + name.Raw, name.Line)
      else
        Fail('constant ' + name.Raw + ': ' + err.Message, name.Line);
      Exit;
    end;
    { ONE NAME, ONE CONSTANT, whatever the value (the owner's rule, 2026-12-29). The
      second used to be taken and never looked at: two functions with a `const K` each
      both saw the first one's value. }
    i := FConstCount - 1;
    if ARoutine = '' then
    begin
      while (i >= 0) and (FConstNames[i] <> name.StrVal) do Dec(i);
      if i >= 0 then
      begin
        Fail('''' + name.Raw + ''' is already a constant, declared on line ' +
             FProg.LineSeenFrom(FConstLines[i], name.Line), name.Line);
        Exit;
      end;
      { A name read above its `const` was a variable up to there, holding 0. }
      i := FVarIdx.Find(name.StrVal);
      if (i >= 0) and OfThisEntry(FVarLines[i]) then
      begin
        Fail('''' + name.Raw + ''' is used on line ' + FProg.LineSeenFrom(FVarLines[i], name.Line) +
             ', before this ''const'' declares it', name.Line);
        Exit;
      end;
    end
    else
    begin
      while (i >= FConstGlobal) and (FConstNames[i] <> name.StrVal) do Dec(i);
      if (i >= FConstGlobal) or (FLocalIdx.Find(name.StrVal) >= 0) then
      begin
        Fail('''' + name.Raw + ''' is declared twice in the header of ''' + ARoutine + '''', name.Line);
        Exit;
      end;
      SetLength(FRoutineConsts, Length(FRoutineConsts) + 1);
      FRoutineConsts[High(FRoutineConsts)].Name := name.StrVal;
      FRoutineConsts[High(FRoutineConsts)].Spelled := name.Raw;
      FRoutineConsts[High(FRoutineConsts)].Routine := ARoutine;
      FRoutineConsts[High(FRoutineConsts)].Line := name.Line;
      FRoutineConsts[High(FRoutineConsts)].FirstFunc := FProg.UserFuncCount;   // it is added after its header
      FRoutineConsts[High(FRoutineConsts)].Val := fit;
    end;
    AddConst(name.StrVal, name.Raw, name.Line, fit);
  until FLex.Cur().Kind <> tkComma;
end;

{ THE NAMES A HEADER DECLARES, before any of its values is compiled:

      function f(a, b = value) [local c, d = value] [const E = literal]
      [local ...] [const ...]          on lines of their own, up to the first statement

  The parser goes through a header twice. This is the first time: it gives every
  parameter and local its slot, takes the constants, and steps over the values. So a
  value may use a constant written below it, and one that uses a name declared later is
  refused; compiled in one pass, that name was a global nobody had written, and 0.

  WHAT IS WRONG IN A HEADER'S FORM IS THE SECOND READING'S TO SAY. This one stops where
  it no longer understands; ParseFunction then meets the same place. }
procedure TPhosphorCompiler.DeclareHeader(const ARoutine: String; out AParams: Integer);

  procedure Declare;
  begin
    if FLocalIdx.Find(FLex.Cur().StrVal) >= 0 then
      Fail('''' + FLex.Cur().Raw + ''' is declared twice in the header of ''' + ARoutine + '''',
           FLex.Cur().Line)
    else
      AddLocal(FLex.Cur().StrVal);
    FLex.Advance();
  end;

  { To where ParseExpr will end. Outside brackets a value is operands with an operator
    between them, so an operand right after an operand is no part of it: it is the `const`
    that may follow, or a statement with no ':' before it, whose own commas would be read
    as more locals. The other way round, `const` after an operator is a variable. }
  procedure SkipValue;
  var
    depth: Integer;
    k: TTokenKind;
    ended, called, joins: Boolean;       // an operand has just ended; it is a name; `and`, `or`
  begin
    if FLex.Cur().Kind <> tkEQ then Exit;
    FLex.Advance();
    depth := 0;
    ended := False;
    called := False;
    while FLex.Cur().Kind <> tkEOF do
    begin
      k := FLex.Cur().Kind;
      if depth = 0 then
      begin
        joins := IsKeyword('and') or IsKeyword('or');
        if k in [tkComma, tkEOL, tkColon, tkRParen, tkRBracket, tkRBrace] then Exit;
        if ended and (k in [tkInt, tkDouble, tkString, tkLBrace]) then Exit;
        if ended and (k = tkIdent) and not joins then Exit;
        if ended and (k = tkLParen) and not called then Exit;
        called := k = tkIdent;
        ended := (k in [tkInt, tkDouble, tkString]) or
                 (called and not (ended and joins) and not IsKeyword('not'));
      end;
      if k in [tkLParen, tkLBracket, tkLBrace] then Inc(depth)
      else if k in [tkRParen, tkRBracket, tkRBrace] then
      begin
        Dec(depth);
        ended := True;
        called := False;
      end;
      FLex.Advance();
    end;
  end;

begin
  AParams := 0;
  while (not FFailed) and (FLex.Cur().Kind = tkIdent) do
  begin
    Declare();
    Inc(AParams);
    SkipValue();
    if FLex.Cur().Kind <> tkComma then Break;
    FLex.Advance();
  end;
  if FLex.Cur().Kind <> tkRParen then Exit;
  FLex.Advance();
  while not FFailed do
  begin
    if LocalAhead() then
      repeat
        FLex.Advance();
        if FLex.Cur().Kind <> tkIdent then Exit;
        Declare();
        SkipValue();
      until FFailed or (FLex.Cur().Kind <> tkComma)
    else if ConstAhead() then ParseConsts(ARoutine)
    else if FLex.Cur().Kind in [tkEOL, tkColon] then FLex.Advance()
    else Break;
  end;
end;

procedure TPhosphorCompiler.ParseFunction(AIsSub: Boolean);
var
  opener, closer: String;
  ln, jOver, paramCount, least, i, k, m, ufIdx, savedLoopDepth: Integer;
  funcName, funcSpelling: String;
  retType: TVarType;
  ltypes: array of TVarType;
  lnames, lspell: array of String;
  savedBreaks, savedConts: array of array of Integer;
  starts, jumps: array of Integer;       // where the call with k arguments goes on
  info: TRoutineInfo;
  sawConst: Boolean;

  function CountOf(ACount: Integer): String;
  begin
    Result := IntToStr(ACount) + ' argument';
    if ACount <> 1 then Result := Result + 's';
  end;

  procedure NeedSlot(ASlot: Integer);
  begin
    // The two readings of a header must see the same names; a difference is a form this
    // one takes and the first did not, and would be a slot of another name.
    if (ASlot >= FLocalCount) or (FLocalNames[ASlot] <> FLex.Cur().StrVal) then
      Fail('expected end of line', FLex.Cur().Line);
  end;

  { `= value` for a slot of the header, stored as an assignment stores it. The 2 at the
    store tells the machine that it is a parameter's, for its message. }
  procedure ParseValue(ASlot: Integer; const AWhat: String);
  var
    line, bound, first, last: Integer;
    v, fit: TValue;
    err: TPhosphorError;
    onHeader: Boolean;
  begin
    line := FLex.Cur().Line;
    onHeader := (AWhat = 'parameter') or (line = ln);
    first := FProg.Count;
    { Its own boundary, so that `resume next` goes on with the next value. On the line of
      the `function` it is not one the debugger stops at, as in EmitLoopBoundary: that
      line is no place in the body. A `local` line below is, like any statement. }
    bound := FProg.Emit(opStmt, 0, Ord(onHeader), line);
    FLex.Advance();   // '='
    ParseExpr();
    if FFailed then Exit;
    last := FProg.Count - 1;
    // `s$ = 5`: a literal that can never be stored is refused now, and not at each call.
    if (last - bound in [1, 2]) and (FProg.Instr(bound + 1).Op = opPushConst) and
       ((last - bound = 1) or (FProg.Instr(last).Op = opNeg)) then
    begin
      v := FProg.Consts.Get(FProg.Instr(bound + 1).A);
      // With its sign: -9223372036854775808 fits an int% and 9223372036854775808 does not.
      if last - bound = 2 then
        case v.Kind of
          vkInt:    v := ValInt(-v.Int);
          vkDouble: v := ValDouble(-v.Num);
        end;
      err := StoreCheck(FLocalTypes[ASlot], v, fit);
      if IsError(err) then
      begin
        if err.Code = peTypeMismatch then
          Fail('cannot store ' + KindName(v.Kind) + ' into ' + VarTypeName(FLocalTypes[ASlot]) +
               ' ' + AWhat + ' ' + FLocalSpellings[ASlot], line)
        else
          Fail(AWhat + ' ' + FLocalSpellings[ASlot] + ': ' + err.Message, line);
        Exit;
      end;
    end;
    FProg.Emit(opStoreLocal, ASlot, 2 * Ord(AWhat = 'parameter'), line);
    FProg.Patch(bound, FProg.Count);
    info.Values.DefFirst[ASlot] := first;
    info.Values.DefLast[ASlot] := FProg.Count - 1;
    info.Values.DefLine[ASlot] := line;
  end;

  { LOCAL name [= value], ... from the slot after the parameters. }
  procedure ParseLocals;
  var valued: Boolean;                   // the last name has one
  begin
    repeat
      FLex.Advance();
      if FLex.Cur().Kind <> tkIdent then
      begin
        Fail('expected a local variable name', FLex.Cur().Line);
        Exit;
      end;
      NeedSlot(FReadySlots);
      if FFailed then Exit;
      FLex.Advance();
      valued := FLex.Cur().Kind = tkEQ;
      if valued then ParseValue(FReadySlots, 'local');
      Inc(FReadySlots);
    until FFailed or (FLex.Cur().Kind <> tkComma);
    { `local a, b x = 1` was always taken, a statement with no ':' before it. After a
      value that would be a guess. }
    if valued and (not FFailed) and (not (FLex.Cur().Kind in [tkEOL, tkEOF, tkColon])) and
       (not ConstAhead()) then
      Fail('expected a comma or the end of the line after the value of a local', FLex.Cur().Line);
  end;

begin
  ltypes := nil;
  lnames := nil;
  lspell := nil;
  if AIsSub then begin opener := 'sub'; closer := 'endsub'; end
  else begin opener := 'function'; closer := 'endfunction'; end;
  if FInFunction then begin Fail('nested functions are not supported', FLex.Cur().Line); Exit; end;
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'function'
  if FLex.Cur().Kind <> tkIdent then begin Fail('expected a function name', FLex.Cur().Line); Exit; end;
  funcName := FLex.Cur().StrVal;
  funcSpelling := FLex.Cur().Raw;   // the header's spelling, not a call's (r3)
  // eof/lof/loc/input$ are parsed as special forms because they take a #channel.
  // A function with one of those names used to compile cleanly and then never be
  // called: every call site was rewritten into the file opcode instead. Silently
  // unreachable code is worse than a rejected name.
  if (funcName = 'eof') or (funcName = 'lof') or (funcName = 'loc') or
     (funcName = 'input$') then
  begin
    Fail('"' + funcName + '" is a file function built into the language and ' +
         'cannot be redefined', FLex.Cur().Line);
    Exit;
  end;
  retType := VarTypeOf(funcName);
  if AIsSub and (retType <> vtNumber) then
  begin
    Fail('a sub answers nothing, so its name takes no suffix: ' +
         Copy(funcSpelling, 1, Length(funcSpelling) - 1), FLex.Cur().Line);
    Exit;
  end;
  FLex.Advance();
  Expect(tkLParen, '''(''');
  if FFailed then Exit;
  FLocalCount := 0;
  FLocalIdx.Clear();   // this function's names only: the index is the table's, and the table starts here
  FConstGlobal := FConstCount;
  i := FLex.Mark();
  DeclareHeader(funcSpelling, paramCount);
  if FFailed then Exit;
  FLex.Reset(i);
  m := FLocalCount;

  info := Default(TRoutineInfo);
  info.Spelled := funcSpelling;
  info.Line := ln;
  SetLength(info.Values.DefFirst, m);
  SetLength(info.Values.DefLast, m);
  SetLength(info.Values.DefLine, m);
  SetLength(info.Names, m);
  for i := 0 to m - 1 do
  begin
    info.Values.DefLast[i] := -1;
    info.Names[i] := FLocalSpellings[i];
  end;
  starts := nil;
  jumps := nil;
  SetLength(starts, paramCount + 1);

  FInFunction := True;
  FInSub := AIsSub;
  FRetType := retType;
  FRetStmts := nil;
  // Skip the body in normal flow. This jump is ALSO the body's end marker: it sits
  // immediately before the entry point and its target is the first instruction that
  // is not part of the body, which is how the VM knows where a body stops when
  // `resume next` looks for the statement after a fault (PhosphorVM,
  // ResumeAtNextStmt). Moving it away from here needs that read moved with it.
  jOver := FProg.Emit(opJump, 0, 0, ln);

  { THE SECOND READING. A routine with default values is one body with an entry for each
    count of arguments, as a TYPE's constructor is:

        the values of the parameters that may be left out, in order
        the values of the locals
        the body

    and a call with k arguments enters at the value of parameter k + 1. The entry of the
    FEWEST arguments is the instruction after the jump above, where the only entry of
    any other routine is; the others are jumps, laid out behind the body. }
  FReadySlots := 0;
  least := -1;
  if FLex.Cur().Kind <> tkRParen then
    while not FFailed do
    begin
      if FLex.Cur().Kind <> tkIdent then
      begin
        if not RanIntoCloser(True) then Fail('expected a parameter name', FLex.Cur().Line);
        Exit;
      end;
      NeedSlot(FReadySlots);
      if FFailed then Exit;
      starts[FReadySlots] := FProg.Count;
      FLex.Advance();
      if FLex.Cur().Kind = tkEQ then
      begin
        if least < 0 then least := FReadySlots;
        ParseValue(FReadySlots, 'parameter');
      end
      else if least >= 0 then
      begin
        Fail('parameter ' + FLocalSpellings[FReadySlots] + ' needs a default value too: ' +
             FLocalSpellings[least] + ', before it, has one', FLex.Cur().Line);
        Exit;
      end;
      Inc(FReadySlots);
      if FLex.Cur().Kind = tkComma then FLex.Advance() else Break;
    end;
  if FFailed then Exit;
  Expect(tkRParen, ''')''');
  if FFailed then Exit;
  if least < 0 then least := paramCount;
  starts[paramCount] := FProg.Count;
  sawConst := False;
  while not FFailed do
  begin
    if LocalAhead() then
    begin
      if sawConst then
      begin
        Fail('in the header of a ''' + opener + ''', every ''local'' comes before the first ''const''',
             FLex.Cur().Line);
        Exit;
      end;
      ParseLocals();
    end
    else if ConstAhead() then
    begin
      // Taken in the first reading. A header the first one left early has none to skip.
      sawConst := True;
      while not (FLex.Cur().Kind in [tkEOL, tkEOF, tkColon]) do FLex.Advance();
    end
    else if FLex.Cur().Kind in [tkEOL, tkColon] then FLex.Advance()
    else if IsKeyword('local') and
            not (FLex.Peek().Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq, tkLParen]) then
      Fail('expected a local variable name', FLex.Cur().Line)      // else a variable, or a function
    else Break;
  end;
  if FFailed then Exit;
  if FReadySlots <> m then begin Fail('expected end of line', FLex.Cur().Line); Exit; end;
  FReadySlots := MaxInt;

  { NO TWO ROUTINES FOR ONE CALL. `f(a)` and `f(a, b)` are two, and always were; `f(a, b = 2)`
    also answers f(1), and which of them ran would be a matter of order. }
  for k := least to paramCount do
  begin
    ufIdx := FProg.FindUserFunc(funcName, k);
    if ufIdx < 0 then Continue;
    for i := 0 to High(FRoutines) do
      if (ufIdx >= FRoutines[i].FirstFunc) and
         (ufIdx <= FRoutines[i].FirstFunc + FRoutines[i].Most - FRoutines[i].Least) and
         ((least < paramCount) or (FRoutines[i].Least < FRoutines[i].Most)) then
      begin
        Fail('''' + FRoutines[i].Spelled + ''' on line ' + FProg.LineSeenFrom(FRoutines[i].Line, ln) +
             ' can be called with ' + CountOf(k) + ' already, and so could this one', ln);
        FErrAtEof := False;    // the header is whole, and no further line would mend it
        Exit;
      end;
  end;

  SetLength(ltypes, FLocalCount);
  SetLength(lnames, FLocalCount);
  for i := 0 to FLocalCount - 1 do
  begin
    ltypes[i] := FLocalTypes[i];
    lnames[i] := FLocalNames[i];
  end;
  ufIdx := FProg.UserFuncCount;
  for k := least to paramCount do
  begin
    i := FProg.AddUserFunc(funcName, jOver + 1, k, ltypes, lnames, retType);
    FProg.SetUserFuncSpelling(i, funcSpelling);
    if AIsSub then FSubIdx.Put(funcName + '/' + IntToStr(k), ln);
  end;
  info.FirstFunc := ufIdx;
  info.Least := least;
  info.Most := paramCount;
  SetLength(FRoutines, Length(FRoutines) + 1);
  FRoutines[High(FRoutines)] := info;

  { A LOOP OUTSIDE THE FUNCTION IS NOT THIS FUNCTION'S LOOP.

    ParseStatement accepts a `function` anywhere a statement may appear, and
    ParseBlockUntil calls ParseStatement -- so a function can be DEFINED inside a
    loop body. Its own body is then compiled with FLoopDepth still counting the
    enclosing loop, and a `break` in it went to AddBreak on that loop's fixup
    list. PatchBreaks later pointed the jump at the instruction after `endwhile`.

    Calling the function then jumped there with the function's activation frame
    still pushed, and the statements after the loop ran again -- and again. The
    reported program printed its tail 262,146 times in six seconds and never
    stopped: no error, no exit, nothing to read.

    This is the GOTO defect of 2026-09-09 wearing different syntax, and the same
    sentence closes both: THE COMPILER MUST SCOPE CONTROL-FLOW TARGETS TO THE
    FUNCTION BEING COMPILED. A body compiled at depth zero has no loop to bind
    to, so `break` and `continue` in one are refused by the check that already
    exists -- "'break' outside a loop" -- rather than silently retargeted.

    Restored afterwards, because the enclosing loop is still being compiled and
    its own `break` must keep working.

    THE DEPTH IS NOT THE STATE. Saving FLoopDepth alone closed the case above and
    left a worse one open, because the pending fixup lists are INDEXED BY that
    depth: a loop inside the function body pushes at depth 0, and PushLoop clears
    the slot it is about to use -- which is the enclosing loop's slot. Its
    recorded `break` sites were erased, so PatchBreaks patched nothing and the
    jump kept its placeholder operand of 0: a `break` in the outer loop jumped to
    INSTRUCTION ZERO and restarted the whole program, for ever, with no error and
    no exit. PopLoop only decrements, so the slot then held the FUNCTION's own
    already-patched sites, which the enclosing loop re-patched to its own exit --
    the 262,146-line symptom above, back again by another road.

    So the lists are saved and NILLED, not just saved: nil makes PushLoop
    allocate fresh storage for the body, and the enclosing loop's lists cannot be
    reached from inside the function at all. }
  savedLoopDepth := FLoopDepth;
  savedBreaks := FLoopBreaks;
  savedConts := FLoopConts;
  FLoopBreaks := nil;
  FLoopConts := nil;
  FLoopDepth := 0;
  ParseBlockUntil([closer]);
  FLoopDepth := savedLoopDepth;
  FLoopBreaks := savedBreaks;
  FLoopConts := savedConts;
  if FFailed then Exit;
  // The body can ADD locals -- a FOR bound is one -- and the type table was taken
  // before the body was parsed, so those slots were missing from it. The frame is
  // sized from this table, so an index past its end read a garbage type ("cannot
  // store int into ? local") and then walked off the frame. Rewritten with what the
  // body actually needs. The NAMES are rewritten in the same breath, for the same
  // reason and at the same site: a table filled only above would be short by every
  // slot the body added, and nothing in the tree asserts the two are parallel.
  SetLength(ltypes, FLocalCount);
  SetLength(lnames, FLocalCount);
  SetLength(lspell, FLocalCount);
  for i := 0 to FLocalCount - 1 do
  begin
    ltypes[i] := FLocalTypes[i];
    lnames[i] := FLocalNames[i];
    lspell[i] := FLocalSpellings[i];
  end;
  for k := least to paramCount do
    FProg.SetUserFuncLocals(ufIdx + k - least, ltypes, lnames, lspell);
  // fall-through default return
  FProg.Emit(opPushConst, FProg.Consts.Add(DefaultValue(retType)), 0, ln);
  FProg.Emit(opRetFunc, 0, 0, ln);
  // The other entries, each behind a jump that is its end marker as jOver is the first's.
  SetLength(jumps, paramCount + 1);
  for k := least + 1 to paramCount do
  begin
    jumps[k] := FProg.Emit(opJump, 0, 0, ln);
    FProg.UserFuncs[ufIdx + k - least].Entry := FProg.Emit(opJump, starts[k], 0, ln);
  end;
  for k := least + 1 to paramCount do FProg.Patch(jumps[k], FProg.Count);
  FProg.Patch(jOver, FProg.Count);
  // A return statement ends where the body ends: the VM's ResumeAtNextStmt then
  // takes its "function ends, hands back the default" path. See FRetStmts.
  for i := 0 to High(FRetStmts) do
    FProg.Patch(FRetStmts[i], FProg.Count);
  FRetStmts := nil;
  if not IsKeyword(closer) then begin FailUnterminated(opener, [closer], ln); Exit; end;
  FLex.Advance();
  FInFunction := False;
  FLocalCount := 0;
  FConstCount := FConstGlobal;
end;

procedure TPhosphorCompiler.PushLoop;
begin
  if FLoopDepth = Length(FLoopBreaks) then
  begin
    SetLength(FLoopBreaks, (FLoopDepth + 1) * 2);
    SetLength(FLoopConts, (FLoopDepth + 1) * 2);
  end;
  FLoopBreaks[FLoopDepth] := nil;
  FLoopConts[FLoopDepth] := nil;
  Inc(FLoopDepth);
end;

procedure TPhosphorCompiler.PopLoop;
begin
  if FLoopDepth > 0 then Dec(FLoopDepth);
end;

procedure TPhosphorCompiler.AddBreak(AInstr: Integer);
var n: Integer;
begin
  n := Length(FLoopBreaks[FLoopDepth - 1]);
  SetLength(FLoopBreaks[FLoopDepth - 1], n + 1);
  FLoopBreaks[FLoopDepth - 1][n] := AInstr;
end;

procedure TPhosphorCompiler.AddCont(AInstr: Integer);
var n: Integer;
begin
  n := Length(FLoopConts[FLoopDepth - 1]);
  SetLength(FLoopConts[FLoopDepth - 1], n + 1);
  FLoopConts[FLoopDepth - 1][n] := AInstr;
end;

procedure TPhosphorCompiler.PatchBreaks(ATarget: Integer);
var i: Integer;
begin
  for i := 0 to High(FLoopBreaks[FLoopDepth - 1]) do
    FProg.Patch(FLoopBreaks[FLoopDepth - 1][i], ATarget);
end;

procedure TPhosphorCompiler.PatchConts(ATarget: Integer);
var i: Integer;
begin
  for i := 0 to High(FLoopConts[FLoopDepth - 1]) do
    FProg.Patch(FLoopConts[FLoopDepth - 1][i], ATarget);
end;

{ A LOOP'S OWN CODE IS A STATEMENT FOR ERROR PURPOSES (2026-10-09).

  The while / do while test, the repeat-until test, the for limit check and the
  for increment are code the LOOP emits for itself, outside every statement in
  its body, and until this boundary existed none of them carried one. A fault
  there was blamed on whichever statement had last opened a boundary -- the
  body's last statement, or a `continue` -- and both resumes went wrong:
  `resume next` jumped to where that statement ends, which IS the loop tail, and
  faulted again; the handler's second `resume next` then continued past the
  handler, so a top-level program ENDED at exit 0 with the rest of the file
  unrun, and a function returned its default. `resume` re-ran the body's last
  statement instead of the test. tests/suite/80_resume_loop_tail.bas.

  So each of those four pieces opens a boundary of its own, and the rule is the
  one the boundary already carries: A is where "next" is. For a test that is
  AFTER THE LOOP -- a test that could not say yes cannot say "go round again",
  and the alternative to leaving is retrying the same fault for ever. For the
  increment it is after the loop too, for the same reason: the step that would
  have reached the next pass did not happen. `resume` retries exactly the test
  or the increment, which is what pc = the boundary means.

  B = 1 MARKS IT AS THE LOOP'S, NOT THE SCRIPT'S. It records the resume point
  and nothing else: the debugger's hook in the VM's opStmt arm runs only for
  B = 0, so stepping and breakpoints see exactly the boundaries they saw before
  (a `for` header still fires once, a body line every pass), and the line it
  carries is the loop's own header line, which already had a boundary -- so
  TProgram.StoppableLines answers the same set. A VM that predates B = 1
  treats one as an ordinary boundary; the only thing that changes there is
  that a debugger would also stop on the header line each pass.

  The caller patches A once the loop's end is known. }
function TPhosphorCompiler.EmitLoopBoundary(ALine: Integer): Integer;
begin
  Result := FProg.Emit(opStmt, 0, 1, ALine);
end;

{ ALine is the line the label is WRITTEN on, and it is a parameter rather than a
  field because that is the only line this routine can report: the duplicate is
  found here, at the second spelling, which is the one the author has to delete.
  Both callers -- the two arms of Compile's top-level loop -- hold it. }
procedure TPhosphorCompiler.RecordLabel(const AName: String; APos, ALine: Integer);
begin
  if FLabelIdx.Find(AName) >= 0 then
  begin
    Fail('duplicate label ' + AName, ALine);
    Exit;
  end;
  if FLabelCount = Length(FLabelName) then
  begin
    SetLength(FLabelName, (FLabelCount + 1) * 2);
    SetLength(FLabelPos, (FLabelCount + 1) * 2);
  end;
  FLabelName[FLabelCount] := AName;
  FLabelPos[FLabelCount] := APos;
  FLabelIdx.Put(AName, FLabelCount);
  Inc(FLabelCount);
end;

{ EVERY JUMP TO A LABEL IS REGISTERED HERE, so the one thing that is true of all
  of them is checked here once rather than at each of the eight sites that jump.

  A LABEL IS ALWAYS PROGRAM-LEVEL. RecordLabel is reached from exactly one place
  -- the top-level loop in Compile -- and a function body never passes through
  it: ParseFunction consumes the body with ParseBlockUntil. So there is no such
  thing as a label inside a function, and a `goto` written in a function body can
  only ever name a label OUTSIDE it. The jump is not "surprising"; it is
  meaningless, and the compiler emitted it anyway.

  WHAT IT DID INSTEAD. The activation was simply abandoned. `c = a + esc()` with
  a `goto` in esc's body left the assignment half-done -- c kept its old value,
  the operand `a` stayed on the stack and the frame was never popped -- and the
  program exited 0 with no diagnostic. Through `callfunc` it was worse: the
  escape happens inside the frame-bounded ExecFrom of CallUserFunc, so the rest
  of the program ran INSIDE the call and then a SECOND time after it returned.
  Every side effect after the label -- a written row, a sent line -- happened
  twice, silently. And repeating it leaks a frame per call.

  So: refused, the way `break` outside a loop and an orphan `next` already are.
  It costs nothing legitimate. `on error goto 0` does not come through here (it
  names no label, and disabling a handler inside a function stays legal), nor
  does `on error call`, which docs/libraries/err.md already names as THE form to
  use inside a function -- in those words, and for this exact reason. The prose
  was right; nothing enforced it. }
procedure TPhosphorCompiler.AddGoto(AInstr: Integer; const AName: String;
  AReturns: Boolean; ALine: Integer);
begin
  { REFUSED ONLY IF THE JUMP DOES NOT COME BACK, and AReturns is what says so.

    There is no such thing as a label inside a function -- labels are recorded in
    one place, Compile's top-level loop, which a function body never passes
    through -- so every jump from inside one names a label outside it. That much
    is true of all eight call sites. What is NOT true of all eight is that
    leaving is a defect.

    A `goto` leaves and never returns: the operand stays on the stack, the frame
    is never popped, and through callfunc the tail of the program runs twice.
    That is the defect this check was added for.

    `gosub`, `on <expr> gosub` and `on error goto <label>` RETURN INTO THE
    ACTIVATION, and on the tree before this check they worked. The first version
    refused them too, and its reviewer measured twelve programs that answer
    correctly without the check and were refused with it -- gosub to a shared
    sub, from a recursive function, across 501 live frames; `on k gosub`; a
    handler with `resume next`, with `resume`, with an error raised in a nested
    call, one handler per function, `erl()` inside a `for`. Two of those are
    byte-identical to the same program with the handler installed at TOP level,
    which is the documented pattern: the in-function form is not a quirk, it is
    the same handler in a different place.

    So the discriminator is the opcode, and it is the sharpest one this site can
    have -- but it is a BOUND, NOT AN EQUIVALENCE, and saying otherwise would be
    a promise the code does not keep. opJump PROVABLY never returns: plain `goto`
    and `on <expr> goto`, refused. opGosub and opSetErrHandler return WHEN THEIR
    TARGET DOES, and the target is a top-level label whose body this site cannot
    see. A subroutine that ends in `goto` instead of `return`, and a handler that
    never reaches `resume`, both abandon the activation exactly as `goto` does --
    `on error goto h` inside a function whose handler falls through to the end of
    the program still runs the tail TWICE under callfunc, which is byte for byte
    the wrong answer of this defect's own repro. Measured on both OSes.

    That is not a regression: the tree before this check behaves identically, and
    refusing it here is exactly what cost the first version of this guard its
    twelve correct programs. But it is the same defect through another door, and
    closing it belongs to the VM, which can see at fault time what this site
    cannot -- that a handler jump crossed a frame boundary. Refuse only what is
    provably wrong; record the rest rather than imply it is gone.

    A label written inside a function stays unreachable either way, but the two
    forms say so differently: `on error goto h` with `h:` in the body is allowed
    through and gets `undefined label h` from ResolveGotos, while `goto skip`
    with `skip:` in the body is refused here first and gets the message below. }
  if FInFunction and (not AReturns) then
  begin
    Fail('a jump to label ' + AName + ' would leave the function body and never ' +
         'come back; every label belongs to the program, not to a function -- ' +
         'use ''return'', or ''gosub'' if you meant to come back', FLex.Cur().Line);
    Exit;
  end;
  if FGotoCount = Length(FGotoInstr) then
  begin
    SetLength(FGotoInstr, (FGotoCount + 1) * 2);
    SetLength(FGotoName, (FGotoCount + 1) * 2);
    SetLength(FGotoLine, (FGotoCount + 1) * 2);
  end;
  FGotoInstr[FGotoCount] := AInstr;
  FGotoName[FGotoCount] := AName;
  FGotoLine[FGotoCount] := ALine;
  Inc(FGotoCount);
end;

procedure TPhosphorCompiler.ResolveGotos;
var g, l, pos: Integer;
begin
  for g := 0 to FGotoCount - 1 do
  begin
    pos := -1;
    l := FLabelIdx.Find(FGotoName[g]);
    if l >= 0 then pos := FLabelPos[l];
    if pos < 0 then
    begin
      Fail('undefined label ' + FGotoName[g], FGotoLine[g]);
      Exit;
    end;
    FProg.Patch(FGotoInstr[g], pos);
  end;
end;

// --- expressions ------------------------------------------------------------
procedure TPhosphorCompiler.ParseCall(const AName: String; ALine: Integer);
var argc: Integer;
begin
  FLex.Advance(); // '('
  argc := 0;
  if FLex.Cur().Kind <> tkRParen then
  begin
    ParseExpr();
    Inc(argc);
    while (not FFailed) and (FLex.Cur().Kind = tkComma) do
    begin
      FLex.Advance();
      ParseExpr();
      Inc(argc);
    end;
  end;
  Expect(tkRParen, '")"');
  if FFailed then Exit;
  FProg.Emit(opCall, FProg.Consts.Add(ValStr(AName)), argc, ALine);
  FBool := VarTypeOf(AName) = vtBool;    // the suffix is the kind it answers
end;

procedure TPhosphorCompiler.ParsePrimary;
var t: TToken; nidx: Integer;
begin
  if FFailed then Exit;
  FBool := False;
  t := FLex.Cur();
  case t.Kind of
    // A leading '[' or '{' at a value position opens a JSON literal. (A '[' that
    // follows an operand -- a@[i] -- is handled as a postfix in the tkIdent case,
    // so it never reaches here.)
    tkLBracket, tkLBrace: ParseJsonLiteral();
    tkInt:    begin FProg.Emit(opPushConst, FProg.Consts.Add(ValInt(t.IntVal)), 0, t.Line); FLex.Advance(); end;
    tkDouble: begin FProg.Emit(opPushConst, FProg.Consts.Add(ValDouble(t.DblVal)), 0, t.Line); FLex.Advance(); end;
    tkString: begin FProg.Emit(opPushConst, FProg.Consts.Add(ValStr(t.StrVal)), 0, t.Line); FLex.Advance(); end;
    tkLParen:
      begin
        FLex.Advance();
        ParseExpr();
        Expect(tkRParen, '")"');
        if FLex.Cur().Kind = tkDot then ParseFields(vtAny, t.Line);
      end;
    tkIdent:
      begin
        if t.StrVal = 'true' then begin FProg.Emit(opPushConst, FProg.Consts.Add(ValBool(True)), 0, t.Line); FLex.Advance(); FBool := True; end
        else if t.StrVal = 'false' then begin FProg.Emit(opPushConst, FProg.Consts.Add(ValBool(False)), 0, t.Line); FLex.Advance(); FBool := True; end
        // INPUT$(n) reads n console chars; INPUT$(n, #f) reads them from a file --
        // both need VM-side I/O state, so they are opcodes, not registry calls.
        else if (t.StrVal = 'input$') and (FLex.Peek().Kind = tkLParen) then
        begin
          FLex.Advance(); FLex.Advance();   // 'input$' '('
          ParseExpr();                    // the character count
          if FLex.Cur().Kind = tkComma then
          begin
            FLex.Advance();
            if FLex.Cur().Kind = tkHash then FLex.Advance();   // optional '#'
            ParseExpr();                  // the file number  -> stack [count, chan]
            Expect(tkRParen, '")"');
            FProg.Emit(opFileChars, 0, 0, t.Line);
          end
          else
          begin
            Expect(tkRParen, '")"');
            FProg.Emit(opInputChars, 0, 0, t.Line);
          end;
          FBool := False;
        end
        // EOF(#f)/LOF(#f)/LOC(#f): file-channel state, so opcodes over the VM table.
        else if ((t.StrVal = 'eof') or (t.StrVal = 'lof') or (t.StrVal = 'loc')) and
                (FLex.Peek().Kind = tkLParen) then
        begin
          FLex.Advance(); FLex.Advance();   // name '('
          if FLex.Cur().Kind = tkHash then FLex.Advance();   // optional '#'
          ParseExpr();                    // the file number
          Expect(tkRParen, '")"');
          if t.StrVal = 'eof' then FProg.Emit(opEofFile, 0, 0, t.Line)
          else if t.StrVal = 'lof' then FProg.Emit(opLofFile, 0, 0, t.Line)
          else FProg.Emit(opLocFile, 0, 0, t.Line);
          FBool := False;
        end
        else if FLex.Peek().Kind = tkLParen then
        begin
          FLex.Advance();
          ParseCall(t.StrVal, t.Line);
          if FLex.Cur().Kind = tkDot then ParseFields(VarTypeOf(t.StrVal), t.Line);
        end
        // A CONST IS AN OUTER BINDING AND A LOCAL SHADOWS IT. This test used to
        // stand alone, ahead of the only branch that consults LocalIndex, so a
        // global `const size = 10` was substituted for the parameter of
        // `function area(size)`: the argument was thrown away, `area(3)`
        // answered 100 instead of 9, and the parameter was dead code with
        // nothing reported. Globals never behaved that way -- EmitLoadVar has
        // always asked LocalIndex first -- so a const was the one outer name a
        // parameter could not shadow. The guard makes it behave like the global
        // it resembles; the two orders differ only where the name IS a
        // parameter or `local` of the function being compiled, which is exactly
        // the broken case. A const and a like-named local in DIFFERENT
        // functions never met here at all (LocalIndex answers -1 outside the
        // current function, and -1 outright at top level), and still do not.
        else if (LocalIndex(t.StrVal) < 0) and (ConstIndex(t.StrVal) >= 0) then
        begin
          FProg.Emit(opPushConst, FProg.Consts.Add(FConstVals[ConstIndex(t.StrVal)]), 0, t.Line);
          FLex.Advance();
        end
        else
        begin
          EmitLoadVar(t.StrVal, t.Line);
          FLex.Advance();
          FBool := VarTypeOf(t.StrVal) = vtBool;
          // bracket sugar: a@[i] -> array element; s$[n] -> line n; s$[[n]] -> char n
          if FLex.Cur().Kind = tkLBracket then
          begin
            if VarTypeOf(t.StrVal) = vtHandle then
            begin
              // a@[i]  or  a@[i, j, ...] -- N comma-separated indices, one call.
              FLex.Advance();
              ParseExpr();
              nidx := 1;
              while (not FFailed) and (FLex.Cur().Kind = tkComma) do
              begin
                FLex.Advance();
                ParseExpr();
                Inc(nidx);
              end;
              Expect(tkRBracket, ''']''');
              FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + nidx, t.Line);
            end
            else if VarTypeOf(t.StrVal) = vtString then
            begin
              if FLex.Peek().Kind = tkLBracket then
              begin
                // s$[[n]] -> strchar$(s$, n)  (character, base-1 by codepoint)
                FLex.Advance(); FLex.Advance();   // '[' '['
                ParseExpr();
                Expect(tkRBracket, ''']''');
                Expect(tkRBracket, ''']''');
                FProg.Emit(opCall, FProg.Consts.Add(ValStr('strchar$')), 2, t.Line);
              end
              else
              begin
                // s$[n] -> strline$(s$, n)  (line, base-1)
                FLex.Advance();
                ParseExpr();
                Expect(tkRBracket, ''']''');
                FProg.Emit(opCall, FProg.Consts.Add(ValStr('strline$')), 2, t.Line);
              end;
            end
            else
            begin
              Fail('[] indexing needs a handle (@) or string ($) variable', t.Line);
              Exit;
            end;
            // An element's kind is the array's, so only running it can tell: it may be a
            // condition, and opJumpIfFalse refuses one that is not a boolean.
            FBool := VarTypeOf(t.StrVal) = vtHandle;
            if FLex.Cur().Kind = tkDot then ParseFields(vtAny, t.Line);
          end
          else if FLex.Cur().Kind = tkDot then
            ParseFields(VarTypeOf(t.StrVal), t.Line);
        end;
      end;
  else
    if not RanIntoCloser(False) then Fail('unexpected token in expression', t.Line);
  end;
end;

// --- records ----------------------------------------------------------------
procedure TPhosphorCompiler.EmitField(AOp: TOpcode; const AName: String; ALine: Integer);
var
  id: Integer;
begin
  id := FProg.FieldId(AName);
  if id > High(FFieldLine) then SetLength(FFieldLine, id * 2 + 8);
  if FFieldLine[id] = 0 then FFieldLine[id] := ALine;
  FProg.Emit(AOp, id, 0, ALine);
end;

// At a '.'; past it and the name. The lexer lets no dot through without a name.
procedure TPhosphorCompiler.ParseFieldName(out AName: String);
begin
  FLex.Advance();
  AName := FLex.Cur().StrVal;
  if FLex.Cur().Kind <> tkIdent then begin Fail('expected a field name after ''.''', FLex.Cur().Line); Exit; end;
  FLex.Advance();
end;

// At a '['; past the ']', with the indices on the stack. Answers how many.
function TPhosphorCompiler.ParseIndices(ALine: Integer): Integer;
begin
  Result := 0;
  repeat
    FLex.Advance();                      // '[' or ','
    ParseExpr();
    Inc(Result);
  until FFailed or (FLex.Cur().Kind <> tkComma);
  Expect(tkRBracket, ''']''');
end;

{ What follows a value that is on the stack: `.x`, `.pos@.x`, `.shots@[1].x`. AType is
  the value's kind as its name says it, vtAny when no name does. }
procedure TPhosphorCompiler.ParseFields(AType: TVarType; ALine: Integer);
var
  f: String;
  n: Integer;
  dbl: Boolean;
begin
  while (not FFailed) and (FLex.Cur().Kind = tkDot) do
  begin
    if not (AType in [vtHandle, vtAny]) then
    begin
      Fail('only a record has fields, and a record''s name ends in ''@''', ALine);
      Exit;
    end;
    ParseFieldName(f);
    if FFailed then Exit;
    EmitField(opLoadField, f, ALine);
    AType := VarTypeOf(f);
    FBool := AType = vtBool;
    if FLex.Cur().Kind <> tkLBracket then Continue;
    FBool := False;
    if AType = vtHandle then
    begin
      n := ParseIndices(ALine);
      FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + n, ALine);
      AType := vtAny;
      FBool := True;                       // see the element in ParsePrimary
    end
    else if AType = vtString then
    begin
      dbl := FLex.Peek().Kind = tkLBracket;
      if dbl then FLex.Advance();
      FLex.Advance();
      ParseExpr();
      Expect(tkRBracket, ''']''');
      if dbl then Expect(tkRBracket, ''']''');
      if dbl then FProg.Emit(opCall, FProg.Consts.Add(ValStr('strchar$')), 2, ALine)
      else FProg.Emit(opCall, FProg.Consts.Add(ValStr('strline$')), 2, ALine);
    end
    else
      Fail('[] indexing needs a handle (@) or string ($) field', ALine);
  end;
end;

{ A statement that begins with a handle and a '.': the handle is on the stack. The
  last field, or the element of the last one, is assigned with `=` or `op=`; with
  neither it is read and dropped, as `a@[i]` alone is. }
procedure TPhosphorCompiler.ParseFieldStatement(ALine: Integer);
var
  f: String;
  k: TTokenKind;
  n: Integer;
  dbl: Boolean;
begin
  repeat
    ParseFieldName(f);
    if FFailed then Exit;
    k := FLex.Cur().Kind;
    if (k in [tkDot, tkLBracket]) and (VarTypeOf(f) = vtHandle) then
    begin
      EmitField(opLoadField, f, ALine);
      if k = tkDot then Continue;
      n := ParseIndices(ALine);
      if FFailed then Exit;
      k := FLex.Cur().Kind;
      if k = tkDot then
      begin
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + n, ALine);
        Continue;
      end;
      if k = tkEQ then
      begin
        FLex.Advance();
        ParseExpr();
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_set@')), 2 + n, ALine);
      end
      else if k in [tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq] then
      begin
        FLex.Advance();
        FProg.Emit(opDupN, 1 + n, 0, ALine);
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + n, ALine);
        ParseExpr();
        FProg.Emit(CompoundOp(k), 0, 0, ALine);
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_set@')), 2 + n, ALine);
      end
      else
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + n, ALine);
      FProg.Emit(opPop, 0, 0, ALine);
      Exit;
    end;
    if k = tkDot then
    begin
      Fail('only a record has fields, and ''' + f + ''' does not hold one: a record''s name ends in ''@''', ALine);
      Exit;
    end;
    if k = tkLBracket then
    begin
      if VarTypeOf(f) <> vtString then
      begin
        Fail('[] indexing needs a handle (@) or string ($) field', ALine);
        Exit;
      end;
      // A string is a value: change a copy of it and store that back in the field.
      FProg.Emit(opDupN, 1, 0, ALine);
      EmitField(opLoadField, f, ALine);
      dbl := FLex.Peek().Kind = tkLBracket;
      if dbl then FLex.Advance();
      FLex.Advance();
      ParseExpr();
      Expect(tkRBracket, ''']''');
      if dbl then Expect(tkRBracket, ''']''');
      if FFailed then Exit;
      if FLex.Cur().Kind <> tkEQ then
      begin
        Fail('a string index takes ''='' only', FLex.Cur().Line);
        Exit;
      end;
      FLex.Advance();
      ParseExpr();
      if dbl then FProg.Emit(opCall, FProg.Consts.Add(ValStr('strsetchar$')), 3, ALine)
      else FProg.Emit(opCall, FProg.Consts.Add(ValStr('strsetline$')), 3, ALine);
      EmitField(opStoreField, f, ALine);
      Exit;
    end;
    if k = tkEQ then
    begin
      FLex.Advance();
      ParseExpr();
      EmitField(opStoreField, f, ALine);
    end
    else if k in [tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq] then
    begin
      // The handle once for the read and once for the write, and evaluated once.
      FLex.Advance();
      FProg.Emit(opDupN, 1, 0, ALine);
      EmitField(opLoadField, f, ALine);
      ParseExpr();
      FProg.Emit(CompoundOp(k), 0, 0, ALine);
      EmitField(opStoreField, f, ALine);
    end
    else
    begin
      EmitField(opLoadField, f, ALine);
      FProg.Emit(opPop, 0, 0, ALine);
    end;
    Exit;
  until FFailed;
end;

{ Whether the '(' AAt tokens ahead closes right before a '.': `boss@().x = 1` and
  `(e@).x = 1` begin like expressions, and as one they would COMPARE x with 1 and
  drop the answer. }
function TPhosphorCompiler.FieldAfterParens(AAt: Integer): Boolean;
var
  m, depth: Integer;
begin
  m := FLex.Mark();
  while AAt > 0 do begin FLex.Advance(); Dec(AAt); end;
  depth := 0;
  repeat
    case FLex.Cur().Kind of
      tkLParen: Inc(depth);
      tkRParen: Dec(depth);
      tkEOF: Break;
    end;
    FLex.Advance();
  until depth = 0;
  Result := (depth = 0) and (FLex.Cur().Kind = tkDot);
  FLex.Reset(m);
end;

{ TYPE name ... ENDTYPE. What is emitted is the constructor, `name@`, as a user function
  for every count of values from none to all of them. They share one body:

      default 1, stored in slot 1
      default 2, stored in slot 2
      ...
      load every slot; opNewRecord; return

  and the function that takes k values enters at default k + 1. A frame slot starts at
  its kind's zero, so a field with no default needs no instruction. The slots have a
  temporary's names: a default is an ordinary expression of the program, and `x` in one
  is the variable, not the field. }
{ `type name`, and not a variable called type: `type and f?()` was an expression before
  there were types, and is one still. }
function TPhosphorCompiler.TypeAhead: Boolean;
var next: TToken;
begin
  Result := False;
  if (FLex.Cur().Kind <> tkIdent) or (FLex.Cur().StrVal <> 'type') then Exit;
  next := FLex.Peek();
  Result := (next.Kind = tkIdent) and (next.StrVal <> 'and') and (next.StrVal <> 'or');
end;

{ Whether an `endtype` comes before the next `type`. Asked before the fields are read:
  `e@ = enemy@()` reads as a field with a default, so without it a forgotten endtype
  was reported at whatever later line did not. When the answer is no because the input
  ended, the cursor stays there: that is how the REPL knows to ask for another line. }
function TPhosphorCompiler.TypeCloses: Boolean;
var
  m: Integer;
  first: Boolean;        // at the start of a statement
begin
  m := FLex.Mark();
  first := False;
  Result := True;
  while not IsKeyword('endtype') do
  begin
    if FLex.Cur().Kind = tkEOF then Exit(False);
    if first and TypeAhead() then begin Result := False; Break; end;
    first := FLex.Cur().Kind in [tkEOL, tkColon];
    FLex.Advance();
  end;
  FLex.Reset(m);
end;

procedure TPhosphorCompiler.ParseType;
var
  ln, jOver, i, k, n, bound, fline: Integer;
  opener: TToken;
  spelled, maker, f: String;
  fields: array of String;
  types: array of TVarType;
  starts, jumps: array of Integer;
  lnames: array of String;
  info: TTypeInfo;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'type'
  spelled := FLex.Cur().Raw;
  maker := FLex.Cur().StrVal + '@';
  if VarTypeOf(FLex.Cur().StrVal) <> vtNumber then
  begin
    Fail('a type''s name takes no suffix; its records are made by name@()', FLex.Cur().Line);
    Exit;
  end;
  FLex.Advance();
  if not TypeCloses() then
  begin
    if FLex.AtFileEnd() and FLex.UnclosedBehind(opener) then FailUnclosed(opener)
    else FailUnterminated('type', ['endtype'], ln);
    Exit;
  end;
  i := FMakerIdx.Find(maker);
  if i >= 0 then
  begin
    Fail('type ''' + spelled + ''' is already declared on line ' + FProg.LineSeenFrom(FTypes[i].Line, ln), ln);
    Exit;
  end;
  fields := nil;
  types := nil;
  starts := nil;
  info := Default(TTypeInfo);
  info.Line := ln;
  FLocalCount := 0;
  FLocalIdx.Clear();
  FInFunction := True;
  FInSub := False;
  jOver := FProg.Emit(opJump, 0, 0, ln);
  while not FFailed do
  begin
    while FLex.Cur().Kind in [tkEOL, tkColon] do FLex.Advance();
    if FLex.Cur().Kind = tkEOF then begin FailUnterminated('type', ['endtype'], ln); Exit; end;
    if IsKeyword('endtype') then Break;
    if FLex.Cur().Kind <> tkIdent then
    begin
      Fail('expected a field name, or ''endtype''', FLex.Cur().Line);
      Exit;
    end;
    f := FLex.Cur().StrVal;
    fline := FLex.Cur().Line;
    for i := 0 to High(fields) do
      if fields[i] = f then begin Fail('field ''' + f + ''' is already in this type', fline); Exit; end;
    n := Length(fields);
    if n = MaxRecordFields then
    begin
      Fail('a type holds at most ' + IntToStr(MaxRecordFields) + ' fields', fline);
      Exit;
    end;
    SetLength(fields, n + 1);
    SetLength(types, n + 1);
    SetLength(starts, n + 1);
    SetLength(info.DefFirst, n + 1);
    SetLength(info.DefLast, n + 1);
    SetLength(info.DefLine, n + 1);
    fields[n] := f;
    types[n] := VarTypeOf(f);
    starts[n] := FProg.Count;
    info.DefFirst[n] := FProg.Count;
    info.DefLast[n] := -1;
    info.DefLine[n] := fline;
    AddLocal(TemporaryNamePrefix + IntToStr(FHidden));
    Inc(FHidden);
    FLocalTypes[n] := types[n];
    FProg.FieldId(f);
    FLex.Advance();
    if FLex.Cur().Kind = tkEQ then
    begin
      FLex.Advance();
      bound := EmitLoopBoundary(fline);   // `resume next` goes on with the next field
      ParseExpr();
      if FFailed then Exit;
      FProg.Emit(opStoreLocal, n, 1, fline);         // 1: the machine calls it a field
      FProg.Patch(bound, FProg.Count);
      info.DefLast[n] := FProg.Count - 1;
    end;
    if FLex.Cur().Kind = tkComma then FLex.Advance()
    else if (not (FLex.Cur().Kind in [tkEOL, tkColon, tkEOF])) and (not IsKeyword('endtype')) then
      Fail('expected a comma, the end of the line, or ''='' and a default', FLex.Cur().Line);
  end;
  if FFailed then Exit;
  n := Length(fields);
  if n = 0 then begin Fail('a type needs at least one field', ln); Exit; end;
  FLex.Advance();   // 'endtype'
  SetLength(starts, n + 1);
  starts[n] := FProg.Count;
  for i := 0 to n - 1 do FProg.Emit(opLoadLocal, i, 0, ln);
  FProg.Emit(opNewRecord, FProg.AddRecord(spelled, fields, types), 0, ln);
  FProg.Emit(opRetFunc, 0, 0, ln);
  // The jump before each entry is the body's end marker, as in ParseFunction.
  SetLength(jumps, n + 1);
  SetLength(lnames, FLocalCount);
  for i := 0 to FLocalCount - 1 do lnames[i] := FLocalNames[i];
  for i := 0 to n - 1 do lnames[i] := fields[i];      // what an error and a debugger call them
  SetLength(types, FLocalCount);
  for i := n to FLocalCount - 1 do types[i] := FLocalTypes[i];
  for k := 0 to n do
  begin
    jumps[k] := FProg.Emit(opJump, 0, 0, ln);
    i := FProg.AddUserFunc(maker, FProg.Emit(opJump, starts[k], 0, ln), k, types, lnames, vtHandle);
    FProg.SetUserFuncSpelling(i, spelled + '@');
    if k = 0 then info.FirstFunc := i;
  end;
  for k := 0 to n do FProg.Patch(jumps[k], FProg.Count);
  FProg.Patch(jOver, FProg.Count);
  SetLength(FTypes, Length(FTypes) + 1);
  FTypes[High(FTypes)] := info;
  FMakerIdx.Put(maker, High(FTypes));
  FInFunction := False;
  FLocalCount := 0;
end;

{ What only the whole program can answer: every field used is in some type; no type's
  constructor is also something else; and no type's defaults make one of itself, which
  would never end. }
procedure TPhosphorCompiler.CheckTypes;
var
  t, i: Integer;
  declared: array of Boolean;
  name: String;

begin
  declared := nil;
  SetLength(declared, Length(FProg.FieldNames));
  for t := 0 to High(FProg.Records) do
    for i := 0 to High(FProg.Records[t].Fields) do
      declared[FProg.FieldId(FProg.Records[t].Fields[i])] := True;
  for i := 0 to High(FProg.FieldNames) do
  begin
    if declared[i] then Continue;
    Fail('no type declares a field ''' + FProg.FieldNames[i] + '''', FFieldLine[i]);
    Exit;
  end;
  if Length(FTypes) = 0 then Exit;
  for t := 0 to High(FTypes) do
  begin
    name := FProg.UserFuncs[FTypes[t].FirstFunc].Name;
    if Assigned(FOnIsLibraryName) and FOnIsLibraryName(name) then
    begin
      Fail('type ''' + FProg.Records[t].Name + ''' would hide ''' + name +
           ''', a function of the library; give it another name', FTypes[t].Line);
      Exit;
    end;
  end;
  for i := 0 to FProg.UserFuncCount - 1 do
  begin
    t := FMakerIdx.Find(FProg.UserFuncs[i].Name);
    if (t < 0) or ((i >= FTypes[t].FirstFunc) and (i <= FTypes[t].FirstFunc + Length(FProg.Records[t].Fields))) then Continue;
    Fail('type ''' + FProg.Records[t].Name + ''' makes its records with ''' + FProg.UserFuncs[i].Name +
         ''', and the program has a function of that name', FTypes[t].Line);
    Exit;
  end;
  for i := 0 to FProg.Count - 1 do
  begin
    if FProg.Instr(i).Op <> opCall then Continue;
    t := FMakerIdx.Find(FProg.Consts.Get(FProg.Instr(i).A).Str);
    if (t >= 0) and (FProg.Instr(i).B > High(FProg.Records[t].Fields) + 1) then
    begin
      Fail(Format('''%s@'' takes at most %d values, one for each field, and gets %d',
           [FProg.Records[t].Name, Length(FProg.Records[t].Fields), FProg.Instr(i).B]),
           FProg.Instr(i).Line);
      Exit;
    end;
  end;
end;

{ A VALUE THAT CALLS ITS WAY BACK TO ITSELF never ends: the default of a type's field, of
  a parameter, or the value of a local, all worked out before any statement that could
  stop. Here they are one graph, of an entry in UserFuncs each -- one for each count of
  arguments, because an argument that is given is not worked out -- and a call in such a
  value is an edge. A call in a body is none: an `if` may stop it. }
procedure TPhosphorCompiler.CheckEndless;
var
  auto: array of TRoutineInfo;
  owner: array of Integer;           // UserFuncs -> auto, -1 for one with no values
  state: array of Byte;              // 0 not looked at, 1 being looked at, 2 fine
  i, k, n: Integer;

  { On a path of our own: a chain can be as long as the program, and the machine's stack
    is not. }
  procedure Visit(AFunc: Integer);
  var
    path: array of record Func, Step, At: Integer; end;
    depth, u: Integer;
    ins: TInstr;
    what: String;

    procedure Enter(F: Integer);
    begin
      if depth = Length(path) then SetLength(path, depth * 2 + 8);
      path[depth].Func := F;
      path[depth].Step := FProg.UserFuncs[F].ParamCount - 1;   // the first step goes to the first value
      path[depth].At := MaxInt;
      Inc(depth);
      state[F] := 1;
    end;

  begin
    path := nil;
    depth := 0;
    Enter(AFunc);
    while depth > 0 do
      with path[depth - 1], auto[owner[path[depth - 1].Func]] do
      begin
        if (Step < FProg.UserFuncs[Func].ParamCount) or (At > Values.DefLast[Step]) then
        begin
          Inc(Step);
          if Step > High(Values.DefLast) then
          begin
            state[Func] := 2;
            Dec(depth);
          end
          else
            At := Values.DefFirst[Step];
          Continue;
        end;
        ins := FProg.Instr(At);
        Inc(At);
        if ins.Op <> opCall then Continue;
        u := FProg.FindUserFunc(FProg.Consts.Get(ins.A).Str, ins.B);
        if (u < 0) or (owner[u] < 0) then Continue;
        if state[u] = 1 then
        begin
          if (Most < 0) or (Step < Most) then what := 'the default of ''' else what := 'the value of local ''';
          if auto[owner[u]].Most < 0 then
            Fail('making one ''' + auto[owner[u]].Spelled + ''' would make another, without end: ' +
                 what + Names[Step] + '''', Values.DefLine[Step])
          else
            Fail('calling ''' + auto[owner[u]].Spelled + ''' would call it again, without end: ' +
                 what + Names[Step] + '''', Values.DefLine[Step]);
          Exit;
        end;
        if state[u] = 0 then Enter(u);
      end;
  end;

  procedure Take(const AInfo: TRoutineInfo; ACount: Integer);
  var f: Integer;
  begin
    for f := AInfo.FirstFunc to AInfo.FirstFunc + ACount - 1 do owner[f] := n;
    auto[n] := AInfo;
    Inc(n);
  end;

var
  made: TRoutineInfo;
  valued: Boolean;
begin
  auto := nil; owner := nil; state := nil;
  SetLength(auto, Length(FTypes) + Length(FRoutines));
  SetLength(owner, FProg.UserFuncCount);
  SetLength(state, FProg.UserFuncCount);
  for i := 0 to High(owner) do begin owner[i] := -1; state[i] := 0; end;
  n := 0;
  for i := 0 to High(FTypes) do
  begin
    made := Default(TRoutineInfo);
    made.Spelled := FProg.Records[i].Name;
    made.FirstFunc := FTypes[i].FirstFunc;
    made.Most := -1;                                    // a type
    made.Values := FTypes[i];
    SetLength(made.Names, Length(FProg.Records[i].Fields));
    for k := 0 to High(made.Names) do made.Names[k] := FProg.Records[i].Fields[k];
    Take(made, Length(made.Names) + 1);
  end;
  for i := 0 to High(FRoutines) do
  begin
    valued := False;
    for k := 0 to High(FRoutines[i].Values.DefLast) do
      valued := valued or (FRoutines[i].Values.DefLast[k] >= 0);
    if valued then Take(FRoutines[i], FRoutines[i].Most - FRoutines[i].Least + 1);
  end;
  for i := 0 to High(owner) do
    if (owner[i] >= 0) and (state[i] = 0) and (not FFailed) then Visit(i);
end;

{ A routine's constant read outside it is a global nobody wrote: 0, and no word about it.
  Until 2026-12-29 such a constant was of the whole program, so a program may count on it. }
procedure TPhosphorCompiler.CheckRoutineConsts;
var
  i, g: Integer;
  read: array of Integer;             // the first line that reads it, 0 for none
  written: array of Boolean;
  ins: TInstr;

begin
  if Length(FRoutineConsts) = 0 then Exit;
  read := nil; written := nil;
  SetLength(read, FVarCount);
  SetLength(written, FVarCount);
  for i := 0 to FVarCount - 1 do begin read[i] := 0; written[i] := False; end;
  for i := 0 to FProg.Count - 1 do
  begin
    ins := FProg.Instr(i);
    if ins.Op = opStoreVar then written[ins.A] := True
    else if (ins.Op = opLoadVar) and (read[ins.A] = 0) and OfThisEntry(ins.Line) then read[ins.A] := ins.Line;
  end;
  for i := 0 to High(FRoutineConsts) do
  begin
    g := FVarIdx.Find(FRoutineConsts[i].Name);
    if (g < 0) or written[g] or (read[g] = 0) or WatchedLocal(FRoutineConsts[i].Name) then Continue;
    Fail('''' + FRoutineConsts[i].Spelled + ''' is a constant of ''' + FRoutineConsts[i].Routine +
         ''', and is not known outside it', read[g]);
    Exit;
  end;
end;

{ A JSON literal builds its tree at run time through the JSON library, so element
  values can be any expression (a variable, a call), not just constants. The
  container handle stays on the stack: json_array@/json_object@ leave it there and
  every json_pushval@/json_setval@ returns it, so the literal's value is the handle
  once the closing bracket is reached. Newlines are ignored INSIDE a literal.

  THAT LAST SENTENCE IS THE SECOND HALF OF THE UNTERMINATED-BLOCK DEFECT, and it is
  the half a generated sweep of malformed BLOCKS could never have found.

  Ignoring newlines means SkipEols, and SkipEols is the only read in this procedure
  that can walk past the last real line of the file onto the tkEOF the lexer
  synthesises after it. Everywhere else the parser stops at a real token on a real
  line. So an unterminated literal reported the end of the input in exactly the way
  the seven block parsers used to -- and, because the lexer emits a final tkEOL
  before tkEOF, a file ending in a newline named a line ONE PAST ITS LAST. Two
  lines of source, `a = 1` then an assignment opening a brace, answered line 3.

  Four different messages carried it out -- the key test, the two Expects, and
  `unexpected token in expression` from ParseExpr -- which is why enumerating
  messages was the wrong way to look for it and asking which READ walks off the end
  was the right one. Every one of the four is downstream of a SkipEols, so the
  answer is that SkipEols reports rather than walks: it now says whether the input
  survived, and an open literal is named at the line it opened on, in the same
  words as an open block. The three checks that follow it are left exactly as they
  were, because none of them can see tkEOF any more, and each is still the right
  message for the real token it does see. }
procedure TPhosphorCompiler.ParseJsonLiteral;
var
  ln: Integer;
  key: String;
  opener, closer: String;

  { False means the input ran out inside the literal, with the failure already
    recorded against the opening bracket's line. }
  function SkipEolsOk: Boolean;
  begin
    while FLex.Cur().Kind = tkEOL do FLex.Advance();
    Result := FLex.Cur().Kind <> tkEOF;
    if not Result then FailUnterminated(opener, [closer], ln);
  end;

begin
  ln := FLex.Cur().Line;
  if FLex.Cur().Kind = tkLBracket then
  begin
    opener := '[';
    closer := ']';
    FLex.Advance();   // '['
    FProg.Emit(opCall, FProg.Consts.Add(ValStr('json_array@')), 0, ln);
    if not SkipEolsOk() then Exit;
    if FLex.Cur().Kind <> tkRBracket then
      repeat
        if not SkipEolsOk() then Exit;
        if (FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'null') then
        begin
          FLex.Advance();
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('json_pushnull@')), 1, ln);
        end
        else
        begin
          ParseExpr();
          if FFailed then Exit;
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('json_pushval@')), 2, ln);
        end;
        if not SkipEolsOk() then Exit;
        if FLex.Cur().Kind = tkComma then
        begin
          FLex.Advance();
          if not SkipEolsOk() then Exit;
        end
        else Break;
      until FFailed;
    if not SkipEolsOk() then Exit;
    Expect(tkRBracket, ''']''');
  end
  else
  begin
    opener := '{';
    closer := '}';
    FLex.Advance();   // the opening brace
    FProg.Emit(opCall, FProg.Consts.Add(ValStr('json_object@')), 0, ln);
    if not SkipEolsOk() then Exit;
    if FLex.Cur().Kind <> tkRBrace then
      repeat
        if not SkipEolsOk() then Exit;
        if FLex.Cur().Kind <> tkString then
        begin Fail('a JSON object key must be a string', FLex.Cur().Line); Exit; end;
        key := FLex.Cur().StrVal;
        FLex.Advance();
        if not SkipEolsOk() then Exit;
        Expect(tkColon, ''':''');
        if FFailed then Exit;
        if not SkipEolsOk() then Exit;
        FProg.Emit(opPushConst, FProg.Consts.Add(ValStr(key)), 0, ln);   // the key
        if (FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'null') then
        begin
          FLex.Advance();
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('json_setnull@')), 2, ln);
        end
        else
        begin
          ParseExpr();
          if FFailed then Exit;
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('json_setval@')), 3, ln);
        end;
        if not SkipEolsOk() then Exit;
        if FLex.Cur().Kind = tkComma then
        begin
          FLex.Advance();
          if not SkipEolsOk() then Exit;
        end
        else Break;
      until FFailed;
    if not SkipEolsOk() then Exit;
    Expect(tkRBrace, '''}''');
  end;
  FBool := False;
end;

{ Computed jump: the 1-based selector picks the Nth label. Compiled as a chain of
  equality tests -- if the selector equals i, take label i; an out-of-range value
  matches nothing and falls through. GOSUB branches return here and then skip to
  the end so the following labels are not re-tested. }
procedure TPhosphorCompiler.ParseOnGoto;
var
  ln, idx, jNext, j: Integer;
  tmp: THiddenSlot;
  isGosub: Boolean;
  labelName: String;
  endJumps: array of Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();                       // 'on'
  tmp := NewHidden(vtNumber);           // the activation's, not the program's
  ParseExpr();                          // the selector
  if FFailed then Exit;
  EmitStoreHidden(tmp, ln);
  if IsKeyword('gosub') then isGosub := True
  else if IsKeyword('goto') then isGosub := False
  else begin Fail('expected ''goto'' or ''gosub'' after ''on <expr>''', FLex.Cur().Line); Exit; end;
  FLex.Advance();                       // 'goto' / 'gosub'
  endJumps := nil;
  idx := 1;
  repeat
    if FLex.Cur().Kind = tkInt then labelName := IntToStr(FLex.Cur().IntVal)
    else if FLex.Cur().Kind = tkIdent then labelName := FLex.Cur().StrVal
    else begin Fail('''on'' needs a list of labels', FLex.Cur().Line); Exit; end;
    FLex.Advance();
    EmitLoadHidden(tmp, ln);
    FProg.Emit(opPushConst, FProg.Consts.Add(ValInt(idx)), 0, ln);
    FProg.Emit(opEQ, 0, 0, ln);
    jNext := FProg.Emit(opJumpIfFalse, 0, 0, ln);   // selector <> idx: next test
    if isGosub then
    begin
      j := FProg.Emit(opGosub, 0, 0, ln); AddGoto(j, labelName, True, ln);
      SetLength(endJumps, Length(endJumps) + 1);
      endJumps[High(endJumps)] := FProg.Emit(opJump, 0, 0, ln);   // after return, jump to end
    end
    else
    begin
      j := FProg.Emit(opJump, 0, 0, ln); AddGoto(j, labelName, False, ln);
    end;
    FProg.Patch(jNext, FProg.Count);
    Inc(idx);
    if FLex.Cur().Kind = tkComma then FLex.Advance() else Break;
  until FFailed;
  for j := 0 to High(endJumps) do FProg.Patch(endJumps[j], FProg.Count);
end;

procedure TPhosphorCompiler.ParseOnError;
var ln, j: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'on'
  FLex.Advance();   // 'error'
  if IsKeyword('call') then
  begin
    FLex.Advance();   // 'call'
    if FLex.Cur().Kind <> tkIdent then begin Fail('''on error call'' needs a function name', FLex.Cur().Line); Exit; end;
    // B = 1 marks the call form; A = the const index of the function name. The VM
    // runs func(code%, msg$) on a fault and continues (return 0) or aborts (else).
    FProg.Emit(opSetErrHandler, FProg.Consts.Add(ValStr(FLex.Cur().StrVal)), 1, ln);
    FLex.Advance();   // the function name
    Exit;
  end;
  if not IsKeyword('goto') then begin Fail('expected ''goto'' or ''call'' after ''on error''', FLex.Cur().Line); Exit; end;
  FLex.Advance();   // 'goto'
  if (FLex.Cur().Kind = tkInt) and (FLex.Cur().IntVal = 0) then
  begin
    FProg.Emit(opSetErrHandler, -1, 0, ln);   // on error goto 0 -- disable the handler
    FLex.Advance();
  end
  else if FLex.Cur().Kind = tkInt then
    begin j := FProg.Emit(opSetErrHandler, 0, 0, ln); AddGoto(j, IntToStr(FLex.Cur().IntVal), True, ln); FLex.Advance(); end
  else if FLex.Cur().Kind = tkIdent then
    begin j := FProg.Emit(opSetErrHandler, 0, 0, ln); AddGoto(j, FLex.Cur().StrVal, True, ln); FLex.Advance(); end
  else
    Fail('''on error goto'' needs a label or 0', FLex.Cur().Line);
end;

{ A leading '-' or '+' recurses into ParseUnary again, so a RUN of them is a run
  of stack frames -- and this path never passes through ParseExpr, so the
  parenthesis guard did not see it: `print` followed by 300000 minus signs killed
  the process with a stack overflow long after that guard was in place. Each sign
  consumed spends one level of the same budget a '(' spends. }
procedure TPhosphorCompiler.ParseUnary;
var ln: Integer;
begin
  if FFailed then Exit;
  if (FLex.Cur().Kind = tkMinus) or (FLex.Cur().Kind = tkPlus) then
  begin
    Inc(FExprDepth);
    try
      if FExprDepth > MaxExprDepth then
      begin
        Fail(TooDeepExpr(), FLex.Cur().Line);
        Exit;
      end;
      if FLex.Cur().Kind = tkMinus then
      begin
        ln := FLex.Cur().Line; FLex.Advance(); ParseUnary();
        FProg.Emit(opNeg, 0, 0, ln); FBool := False;
      end
      else begin FLex.Advance(); ParseUnary(); end;
    finally
      Dec(FExprDepth);
    end;
  end
  else ParsePower();
end;

{ An exponent: any number of leading signs, then a primary. Deliberately NOT the
  full unary rule -- see ParsePower. "Any number of" is a recursion on the input
  exactly as ParseUnary's is, and it dies exactly the same way (`print 2 ^` and
  200000 minus signs), so it is charged to the same budget. }
procedure TPhosphorCompiler.ParseSignedPrimary;
var ln: Integer;
begin
  if FFailed then Exit;
  if (FLex.Cur().Kind = tkMinus) or (FLex.Cur().Kind = tkPlus) then
  begin
    Inc(FExprDepth);
    try
      if FExprDepth > MaxExprDepth then
      begin
        Fail(TooDeepExpr(), FLex.Cur().Line);
        Exit;
      end;
      if FLex.Cur().Kind = tkMinus then
      begin
        ln := FLex.Cur().Line; FLex.Advance(); ParseSignedPrimary();
        FProg.Emit(opNeg, 0, 0, ln); FBool := False;
      end
      else begin FLex.Advance(); ParseSignedPrimary(); end;
    finally
      Dec(FExprDepth);
    end;
  end
  else ParsePrimary();
end;

procedure TPhosphorCompiler.ParsePower;
var ln: Integer;
begin
  // The BASE is a primary, not a unary: that is what puts '-' OUTSIDE the power, so
  // -2 ^ 2 is -(2 ^ 2) = -4 rather than (-2) ^ 2 = 4.
  //
  // The EXPONENT is a SIGNED PRIMARY, not a full unary. `2 ^ -1` must parse, but
  // recursing all the way back into the unary rule would also make '^' right-
  // associative and quietly turn 2 ^ 3 ^ 2 from 64 into 512. BASIC reads a power
  // chain left to right; this change is about the minus sign and nothing else.
  ParsePrimary();
  while (not FFailed) and (FLex.Cur().Kind = tkCaret) do
  begin
    ln := FLex.Cur().Line; FLex.Advance(); ParseSignedPrimary();
    FProg.Emit(opPow, 0, 0, ln); FBool := False;
  end;
end;

procedure TPhosphorCompiler.ParseMultiplicative;
var k: TTokenKind; ln: Integer;
begin
  ParseUnary();
  while (not FFailed) and (FLex.Cur().Kind in [tkStar, tkSlash, tkBackslash, tkMod]) do
  begin
    k := FLex.Cur().Kind; ln := FLex.Cur().Line; FLex.Advance(); ParseUnary();
    case k of
      tkStar:      FProg.Emit(opMul, 0, 0, ln);
      tkSlash:     FProg.Emit(opDivReal, 0, 0, ln);
      tkBackslash: FProg.Emit(opDivInt, 0, 0, ln);
      tkMod:       FProg.Emit(opMod, 0, 0, ln);
    end;
    FBool := False;
  end;
end;

procedure TPhosphorCompiler.ParseAdditive;
var k: TTokenKind; ln: Integer;
begin
  ParseMultiplicative();
  while (not FFailed) and (FLex.Cur().Kind in [tkPlus, tkMinus]) do
  begin
    k := FLex.Cur().Kind; ln := FLex.Cur().Line; FLex.Advance(); ParseMultiplicative();
    if k = tkPlus then FProg.Emit(opAdd, 0, 0, ln) else FProg.Emit(opSub, 0, 0, ln);
    FBool := False;
  end;
end;

procedure TPhosphorCompiler.ParseComparison;
var k: TTokenKind; ln: Integer;
begin
  ParseAdditive();
  if (not FFailed) and (FLex.Cur().Kind in [tkEQ, tkNE, tkLT, tkLE, tkGT, tkGE]) then
  begin
    k := FLex.Cur().Kind; ln := FLex.Cur().Line; FLex.Advance(); ParseAdditive();
    case k of
      tkEQ: FProg.Emit(opEQ, 0, 0, ln);
      tkNE: FProg.Emit(opNE, 0, 0, ln);
      tkLT: FProg.Emit(opLT, 0, 0, ln);
      tkLE: FProg.Emit(opLE, 0, 0, ln);
      tkGT: FProg.Emit(opGT, 0, 0, ln);
      tkGE: FProg.Emit(opGE, 0, 0, ln);
    end;
    FBool := True;
  end;
end;

{ `not` chains the same way the sign operators do, on its own path around
  ParseExpr: a million of them overflowed the stack and killed the process.
  Charged to the same budget, for the same reason. }
procedure TPhosphorCompiler.ParseNot;
var ln: Integer;
begin
  if FFailed then Exit;
  if IsKeyword('not') then
  begin
    Inc(FExprDepth);
    try
      if FExprDepth > MaxExprDepth then
      begin
        Fail(TooDeepExpr(), FLex.Cur().Line);
        Exit;
      end;
      ln := FLex.Cur().Line; FLex.Advance(); ParseNot();
      FProg.Emit(opNot, 0, 0, ln); FBool := True;
    finally
      Dec(FExprDepth);
    end;
  end
  else ParseComparison();
end;

procedure TPhosphorCompiler.ParseAnd;
var ln: Integer;
begin
  ParseNot();
  while (not FFailed) and IsKeyword('and') do
  begin
    ln := FLex.Cur().Line; FLex.Advance(); ParseNot();
    FProg.Emit(opAnd, 0, 0, ln); FBool := True;
  end;
end;

procedure TPhosphorCompiler.ParseOr;
var ln: Integer;
begin
  ParseAnd();
  while (not FFailed) and IsKeyword('or') do
  begin
    ln := FLex.Cur().Line; FLex.Advance(); ParseAnd();
    FProg.Emit(opOr, 0, 0, ln); FBool := True;
  end;
end;

{ Where a parenthesis, a call argument or an index spends a level of the depth
  budget. Each '(' re-enters here through ParsePrimary, several stack frames
  deeper each time; fifty thousand of them -- a few seconds of typing, or one
  line of a generator gone wrong -- exhausted the process stack and killed the
  process outright. See THE PARSER'S DEPTH BUDGET at the top of the
  implementation for the whole rule, and for the three other paths that recurse
  on nesting and had to be counted too. }
procedure TPhosphorCompiler.ParseExpr;
begin
  if FFailed then Exit;
  Inc(FExprDepth);
  try
    if FExprDepth > MaxExprDepth then
    begin
      Fail(TooDeepExpr(), FLex.Cur().Line);
      Exit;
    end;
    ParseOr();
  finally
    Dec(FExprDepth);
  end;
end;

procedure TPhosphorCompiler.ParseCondition;
var ln: Integer;
begin
  ln := FLex.Cur().Line;
  ParseExpr();
  if (not FFailed) and (not FBool) then
    Fail('a bare value is not a condition; use a comparison, a logical ' +
         'expression (and/or/not) or a boolean', ln);
end;

// --- statement blocks -------------------------------------------------------
procedure TPhosphorCompiler.ParseBlockUntil(const ATerms: array of String);
begin
  while not FFailed do
  begin
    // an EMPTY statement -- a ':' where a statement may begin -- is skipped (n14)
    while FLex.Cur().Kind in [tkEOL, tkColon] do FLex.Advance();
    if FLex.Cur().Kind = tkEOF then Exit;
    if CurIsTerm(ATerms) then Exit;
    ParseStatement();
    if FFailed then Exit;
    if (FLex.Cur().Kind = tkEOL) or (FLex.Cur().Kind = tkColon) then FLex.Advance()  // ':' separates statements
    else if (FLex.Cur().Kind <> tkEOF) and not CurIsTerm(ATerms) then
      Fail('expected end of line', FLex.Cur().Line);
  end;
end;

procedure TPhosphorCompiler.ParseIf;
var
  ln, jFalse, jEnd, i: Integer;
  endJumps: array of Integer;
begin
  endJumps := nil;
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'if'
  ParseCondition();
  if FFailed then Exit;
  if not IsKeyword('then') then begin Fail('expected ''then''', FLex.Cur().Line); Exit; end;
  FLex.Advance(); // 'then'
  if (FLex.Cur().Kind = tkEOL) or (FLex.Cur().Kind = tkEOF) then
  begin
    // block IF [ELSEIF ...] [ELSE] ENDIF
    jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
    ParseBlockUntil(['else', 'elseif', 'endif']);
    if FFailed then Exit;
    while IsKeyword('elseif') do
    begin
      FLex.Advance();
      SetLength(endJumps, Length(endJumps) + 1);          // taken branch -> jump to end
      endJumps[High(endJumps)] := FProg.Emit(opJump, 0, 0, ln);
      FProg.Patch(jFalse, FProg.Count);                    // prev cond false lands here
      ParseCondition();
      if FFailed then Exit;
      if not IsKeyword('then') then begin Fail('expected ''then''', FLex.Cur().Line); Exit; end;
      FLex.Advance();
      jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
      ParseBlockUntil(['else', 'elseif', 'endif']);
      if FFailed then Exit;
    end;
    if IsKeyword('else') then
    begin
      FLex.Advance();
      SetLength(endJumps, Length(endJumps) + 1);
      endJumps[High(endJumps)] := FProg.Emit(opJump, 0, 0, ln);
      FProg.Patch(jFalse, FProg.Count);
      ParseBlockUntil(['endif']);
      if FFailed then Exit;
    end
    else
      FProg.Patch(jFalse, FProg.Count);
    if not IsKeyword('endif') then begin FailUnterminated('if', ['endif'], ln); Exit; end;
    FLex.Advance();
    for i := 0 to High(endJumps) do
      FProg.Patch(endJumps[i], FProg.Count);
  end
  else
  begin
    // inline IF [ELSE]. THE WHOLE REST OF THE LINE is guarded, not just the first
    // statement: `if c then a : b` runs neither when c is false. Parsing one
    // statement left b outside the jump, so it ran every time.
    jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
    ParseInlineStatements();
    if FFailed then Exit;
    if IsKeyword('else') then
    begin
      FLex.Advance();
      jEnd := FProg.Emit(opJump, 0, 0, ln);
      FProg.Patch(jFalse, FProg.Count);
      ParseInlineStatements();
      if not FFailed then FProg.Patch(jEnd, FProg.Count);
    end
    else
      FProg.Patch(jFalse, FProg.Count);
  end;
end;

{ The statements an inline IF (or its ELSE) governs: everything up to the end of
  the line, or up to an ELSE, with ':' between them. A run of ':' is empty
  statements (n14), before the first statement as between two; what is not
  accepted is NOTHING AT ALL -- `then else` and `else` at the end of a line
  still need a statement, or a ':' standing for an empty one, because a
  branch with no text is far more often a line cut short than a choice.
  FInlineLine tells AtStatementEnd that `else` ends a statement on THIS line
  (n27); it is saved and restored, so a nested block's own inline IF on a
  later line answers for that line only. }
procedure TPhosphorCompiler.ParseInlineStatements;
var any: Boolean;
    outerLine: Integer;
begin
  outerLine := FInlineLine;
  FInlineLine := FLex.Cur().Row;
  try
    any := False;
    while not FFailed do
    begin
      while FLex.Cur().Kind = tkColon do begin FLex.Advance(); any := True; end;
      if any and ((FLex.Cur().Kind in [tkEOL, tkEOF]) or IsKeyword('else')) then Break;
      ParseStatement();
      any := True;
      if FLex.Cur().Kind <> tkColon then Break;
    end;
  finally
    FInlineLine := outerLine;
  end;
end;

procedure TPhosphorCompiler.ParseWhile;
var ln, condStart, jFalse, afterLoop: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'while'
  PushLoop();
  condStart := EmitLoopBoundary(ln);   // the test is a statement; see EmitLoopBoundary
  ParseCondition();
  if FFailed then Exit;
  jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
  ParseBlockUntil(['endwhile', 'wend']);   // `wend` is the classic terminator
  if FFailed then Exit;
  FProg.Emit(opJump, condStart, 0, ln);
  afterLoop := FProg.Count;
  FProg.Patch(condStart, afterLoop);
  FProg.Patch(jFalse, afterLoop);
  PatchBreaks(afterLoop);
  PatchConts(condStart);
  PopLoop();
  if not (IsKeyword('endwhile') or IsKeyword('wend')) then
  begin
    // WHILE is the one block with two spellings of its terminator, and both are
    // named: FailUnterminated joins the list with `or` and owns the quoting.
    FailUnterminated('while', ['endwhile', 'wend'], ln);
    Exit;
  end;
  FLex.Advance();
end;

procedure TPhosphorCompiler.ParseDo;
var ln, condStart, jFalse, afterLoop: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'do'
  if not IsKeyword('while') then begin Fail('only ''do while <cond> ... loop'' is supported', FLex.Cur().Line); Exit; end;
  FLex.Advance(); // 'while'
  PushLoop();
  condStart := EmitLoopBoundary(ln);   // the test is a statement; see EmitLoopBoundary
  ParseCondition();
  if FFailed then Exit;
  jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
  ParseBlockUntil(['loop']);
  if FFailed then Exit;
  FProg.Emit(opJump, condStart, 0, ln);
  afterLoop := FProg.Count;
  FProg.Patch(condStart, afterLoop);
  FProg.Patch(jFalse, afterLoop);
  PatchBreaks(afterLoop);
  PatchConts(condStart);
  PopLoop();
  if not IsKeyword('loop') then begin FailUnterminated('do while', ['loop'], ln); Exit; end;
  FLex.Advance();
end;

procedure TPhosphorCompiler.ParseRepeat;
var ln, bodyStart, contTarget, afterLoop: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'repeat'
  PushLoop();
  bodyStart := FProg.Count;
  ParseBlockUntil(['until']);
  if FFailed then Exit;
  if not IsKeyword('until') then begin FailUnterminated('repeat', ['until'], ln); Exit; end;
  FLex.Advance();
  // continue re-checks the until condition, and the check is a statement: see
  // EmitLoopBoundary. Its line is the `repeat` line, which already has one.
  contTarget := EmitLoopBoundary(ln);
  ParseCondition();
  if FFailed then Exit;
  FProg.Emit(opJumpIfFalse, bodyStart, 0, ln);  // loop back while condition is false
  afterLoop := FProg.Count;
  FProg.Patch(contTarget, afterLoop);
  PatchBreaks(afterLoop);
  PatchConts(contTarget);
  PopLoop();
end;

function TPhosphorCompiler.ForEachAhead: Boolean;
var
  m: Integer;
begin
  m := FLex.Mark();
  FLex.Advance();   // 'for'
  Result := IsKeyword('each');
  if Result then
  begin
    FLex.Advance();
    Result := FLex.Cur().Kind = tkIdent;
  end;
  FLex.Reset(m);
end;

// The `next` that closes a loop opened on ALine, FOR and FOR EACH alike.
procedure TPhosphorCompiler.EndFor(ALine: Integer);
begin
  if not IsKeyword('next') then begin FailUnterminated('for', ['next'], ALine); Exit; end;
  FLex.Advance();
  { `next i` IS THE HABIT OF EVERY OTHER BASIC, and it is the one Phosphor does
    not take: the loop variable is named once, on the `for` line. The answer used
    to be "expected end of line", produced far from here by the statement
    terminator check, which names the rule that was broken and not the word to
    delete -- and a person who has written `next i` for thirty years reads it as a
    complaint about the newline. Say what is wrong with the line that is there.

    IT SAYS "VARIABLE" FOR EVERY IDENTIFIER, INCLUDING ONES THAT SPELL A KEYWORD,
    and that was checked rather than assumed: this dialect has no reserved words,
    so `endif = 5` / `println endif` compiles and prints 5 (measured). `next endif`
    therefore IS a `next` followed by a variable named endif, and calling it one is
    accurate, not a wrong guess about what the author meant. A comment, a statement
    separator and a bare `next` are all still fine -- `rem` is eaten by the lexer
    and a colon is not a tkIdent -- so this only ever fires on a real name. }
  if FLex.Cur().Kind = tkIdent then
  begin
    Fail('''next'' takes no variable -- remove the ''' + FLex.Cur().StrVal +
         '''; the ''for'' on line ' + FProg.LineText(ALine) + ' already names it',
         FLex.Cur().Line);
    Exit;
  end;
end;

{ FOR EACH x IN c@. The items are taken once, before the first pass, so a body that
  adds to or removes from c@ still sees the ones there were (PhosphorForEach says how
  they are kept). The rest is FOR over their positions, `continue` and the two
  boundaries included; the item is stored in the check's statement. }
procedure TPhosphorCompiler.ParseForEach;
var
  ln, condStart, jFalse, incPoint, afterLoop: Integer;
  items, count, at: THiddenSlot;
  vname: String;
begin
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'for'
  FLex.Advance(); // 'each'
  vname := FLex.Cur().StrVal;
  FLex.Advance();
  if not IsKeyword('in') then
  begin
    if vname = 'in' then Fail('expected a loop variable after ''for each''', FLex.Cur().Line)
    else if FLex.Cur().Kind in [tkDot, tkLBracket] then Fail('FOR EACH' + ONLY_A_VARIABLE, ln)
    else Fail('expected ''in'' after ''for each ' + vname + '''', FLex.Cur().Line);
    Exit;
  end;
  FLex.Advance();
  ParseExpr();
  if FFailed then Exit;
  items := NewHidden(vtString);
  count := NewHidden(vtNumber);
  at := NewHidden(vtNumber);
  FProg.Emit(opCall, FProg.Consts.Add(ValStr(ForEachItems)), 1, ln);
  EmitStoreHidden(items, ln);
  EmitLoadHidden(items, ln);
  FProg.Emit(opCall, FProg.Consts.Add(ValStr(ForEachCount)), 1, ln);
  EmitStoreHidden(count, ln);
  FProg.Emit(opPushConst, FProg.Consts.Add(ValInt(1)), 0, ln);
  EmitStoreHidden(at, ln);

  PushLoop();
  condStart := EmitLoopBoundary(ln);
  EmitLoadHidden(at, ln);
  EmitLoadHidden(count, ln);
  FProg.Emit(opLE, 0, 0, ln);
  jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
  EmitLoadHidden(items, ln);
  EmitLoadHidden(at, ln);
  FProg.Emit(opCall, FProg.Consts.Add(ValStr(ForEachItem)), 2, ln);
  EmitStoreVar(vname, ln);
  ParseBlockUntil(['next']);
  if FFailed then Exit;
  incPoint := EmitLoopBoundary(ln);
  EmitLoadHidden(at, ln);
  FProg.Emit(opPushConst, FProg.Consts.Add(ValInt(1)), 0, ln);
  FProg.Emit(opAdd, 0, 0, ln);
  EmitStoreHidden(at, ln);
  FProg.Emit(opJump, condStart, 0, ln);
  afterLoop := FProg.Count;
  FProg.Patch(condStart, afterLoop);
  FProg.Patch(incPoint, afterLoop);
  FProg.Patch(jFalse, afterLoop);
  PatchBreaks(afterLoop);
  PatchConts(incPoint);
  PopLoop();
  EndFor(ln);
end;

procedure TPhosphorCompiler.ParseFor;
var
  ln, condStart, jFalse, incPoint, afterLoop: Integer;
  endVar: THiddenSlot;
  stepVar: THiddenSlot;     // where a step that is not a literal is kept
  step: TValue;
  down: Boolean;
  neg: Boolean;
  literal: Boolean;
  stepStart, jUp, jTest: Integer;
  vname: String;
begin
  if ForEachAhead() then begin ParseForEach(); Exit; end;
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'for'
  if FLex.Cur().Kind <> tkIdent then begin Fail('expected a loop variable after ''for''', FLex.Cur().Line); Exit; end;
  vname := FLex.Cur().StrVal;   // resolved through the scope (local inside a function, else global)
  FLex.Advance();
  if FLex.Cur().Kind in [tkDot, tkLBracket] then begin Fail('FOR' + ONLY_A_VARIABLE, ln); Exit; end;
  Expect(tkEQ, '''=''');
  if FFailed then Exit;
  ParseExpr();                                    // start value
  EmitStoreVar(vname, ln);
  if not IsKeyword('to') then begin Fail('expected ''to''', FLex.Cur().Line); Exit; end;
  FLex.Advance();
  // The bound lives where the loop lives: a LOCAL slot inside a function, so a
  // recursive call gets its own, and a hidden global at top level, where nothing
  // can re-enter to overwrite it. See the note above this procedure -- and
  // THiddenSlot, which is now where that rule is stated and applied, for the
  // five other temporaries that needed it and did not have it. This site kept
  // its own copy of the decision until then; it emits what it always did.
  endVar := NewHidden(vtNumber);
  ParseExpr();                                     // end value
  EmitStoreHidden(endVar, ln);

  { STEP: a signed literal, or any expression; default +1. The literal keeps a form
    of its own because its sign is known here, so the loop tests one direction. An
    expression is evaluated ONCE, after the bound and like it, and the loop asks its
    sign each time round. }
  step := ValInt(1);
  down := False;
  literal := True;
  stepVar := endVar;       // unused unless the step is an expression
  if IsKeyword('step') then
  begin
    FLex.Advance();
    stepStart := FLex.Mark();
    neg := False;
    if FLex.Cur().Kind = tkMinus then begin neg := True; FLex.Advance(); end
    else if FLex.Cur().Kind = tkPlus then FLex.Advance();
    if FLex.Cur().Kind = tkInt then
    begin
      if neg then step := ValInt(-FLex.Cur().IntVal) else step := ValInt(FLex.Cur().IntVal);
      FLex.Advance();
    end
    else if FLex.Cur().Kind = tkDouble then
    begin
      if neg then step := ValDouble(-FLex.Cur().DblVal) else step := ValDouble(FLex.Cur().DblVal);
      FLex.Advance();
    end
    else literal := False;
    // `step 2` is a literal; `step 2 * k` only begins with one.
    if not (FLex.Cur().Kind in [tkEOL, tkColon, tkEOF]) then literal := False;
    if literal then
      down := AsDouble(step) < 0
    else
    begin
      FLex.Reset(stepStart);
      ParseExpr();
      if FFailed then Exit;
      stepVar := NewHidden(vtNumber);
      EmitStoreHidden(stepVar, ln);
    end;
  end;

  PushLoop();
  { The limit check and the increment are each a statement of their own for
    error purposes -- see EmitLoopBoundary. Two boundaries, not one: `resume`
    after a fault in the check must not run the increment a second time. }
  condStart := EmitLoopBoundary(ln);
  if literal then
  begin
    EmitLoadVar(vname, ln);
    EmitLoadHidden(endVar, ln);
    if down then FProg.Emit(opGE, 0, 0, ln) else FProg.Emit(opLE, 0, 0, ln);
  end
  else
  begin
    // if step < 0 then v >= bound else v <= bound
    EmitLoadHidden(stepVar, ln);
    FProg.Emit(opPushConst, FProg.Consts.Add(ValInt(0)), 0, ln);
    FProg.Emit(opLT, 0, 0, ln);
    jUp := FProg.Emit(opJumpIfFalse, 0, 0, ln);
    EmitLoadVar(vname, ln);
    EmitLoadHidden(endVar, ln);
    FProg.Emit(opGE, 0, 0, ln);
    jTest := FProg.Emit(opJump, 0, 0, ln);
    FProg.Patch(jUp, FProg.Count);
    EmitLoadVar(vname, ln);
    EmitLoadHidden(endVar, ln);
    FProg.Emit(opLE, 0, 0, ln);
    FProg.Patch(jTest, FProg.Count);
  end;
  jFalse := FProg.Emit(opJumpIfFalse, 0, 0, ln);
  ParseBlockUntil(['next']);
  if FFailed then Exit;
  incPoint := EmitLoopBoundary(ln);              // continue jumps to the increment
  EmitLoadVar(vname, ln);
  if literal then FProg.Emit(opPushConst, FProg.Consts.Add(step), 0, ln)
  else EmitLoadHidden(stepVar, ln);
  FProg.Emit(opAdd, 0, 0, ln);
  EmitStoreVar(vname, ln);
  FProg.Emit(opJump, condStart, 0, ln);
  afterLoop := FProg.Count;
  FProg.Patch(condStart, afterLoop);
  FProg.Patch(incPoint, afterLoop);
  FProg.Patch(jFalse, afterLoop);
  PatchBreaks(afterLoop);
  PatchConts(incPoint);
  PopLoop();
  EndFor(ln);
end;

{ THE SUBJECT IS EVALUATED ONCE AND RELOADED BEFORE EVERY CASE TEST, so it has to
  survive the case EXPRESSIONS -- and a case expression is an arbitrary
  expression, which may call a function that re-enters this same SELECT. While
  the subject was a hidden global that re-entry overwrote it, and the outer
  SELECT then tested the INNER subject against its own remaining labels:

    function f(n)
      select case n
      case g(n)      <- g(2) calls f(1), whose SELECT overwrites the subject
        return 1
      case 2         <- this compared 1 against 2 and missed
    ...

  f(2) answered -1 where the same logic as an if/elseif chain, and the same
  SELECT with the call hoisted out of the label, both answer 2. Now the subject
  is a THiddenSlot, so inside a function it is a frame slot the inner activation
  cannot reach. }
procedure TPhosphorCompiler.ParseSelect;
var
  ln, jNext, endTarget, i: Integer;
  selVar: THiddenSlot;
  endFixups: array of Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance(); // 'select'
  { NOT an unterminated block, and deliberately left as it is: a `select` whose
    header is missing its `case` is a malformed LINE, and the current token is the
    end of that line -- so FLex.Cur().Line already points at the select itself,
    which is where the word has to be added. The lexer always emits a tkEOL before
    tkEOF, so this can never fire at the end of the input, which is why it never
    meant "keep reading" at the prompt either, even while the host was listing its
    text among the terminators that did. }
  if not IsKeyword('case') then begin Fail('expected ''case'' after ''select''', FLex.Cur().Line); Exit; end;
  FLex.Advance(); // 'case'
  selVar := NewHidden(vtAny);
  ParseExpr();                                 // the subject
  EmitStoreHidden(selVar, ln);
  endFixups := nil;

  while not FFailed do
  begin
    while FLex.Cur().Kind = tkEOL do FLex.Advance();
    if IsKeyword('endselect') then Break;
    { THE ONE TERMINATOR CHECK IN THE COMPILER THAT IS NOT END-OF-INPUT ONLY, and
      the reason this is a branch rather than a rewrite. Two different mistakes
      arrive here. If the input has run out, the select was never closed and the
      useful line is the one it opened on. If a TOKEN is sitting here instead --
      `csae 2` for `case 2` -- the useful line is THIS one, the typo's own, and
      nothing about the select is unfinished. Redirecting both to the opening line
      would blame a correct `select case` for a misspelling three lines below it,
      and would undo the distinction tests/classic/15_repl_bad_case.repl exists to
      pin: the REPL waits for more input on the first and must not on the second. }
    if not IsKeyword('case') then
    begin
      if FLex.Cur().Kind = tkEOF then FailUnterminated('select case', ['endselect'], ln)
      else Fail('expected ''case'' or ''endselect''', FLex.Cur().Line);
      Exit;
    end;
    FLex.Advance(); // 'case'
    if IsKeyword('else') then
    begin
      FLex.Advance();
      ParseBlockUntil(['endselect']);
      Break;
    end;
    // case <value>
    EmitLoadHidden(selVar, ln);
    ParseExpr();
    FProg.Emit(opEQ, 0, 0, ln);
    jNext := FProg.Emit(opJumpIfFalse, 0, 0, ln);
    ParseBlockUntil(['case', 'endselect']);
    if FFailed then Exit;
    SetLength(endFixups, Length(endFixups) + 1);
    endFixups[High(endFixups)] := FProg.Emit(opJump, 0, 0, ln);
    FProg.Patch(jNext, FProg.Count);
  end;
  if FFailed then Exit;
  if not IsKeyword('endselect') then begin FailUnterminated('select case', ['endselect'], ln); Exit; end;
  FLex.Advance();
  endTarget := FProg.Count;
  for i := 0 to High(endFixups) do
    FProg.Patch(endFixups[i], endTarget);
end;

{ trace <expr> -- turn tracing on (a non-zero value) or off (0). The value is any
  expression; the VM sets its trace flag from it (opTrace pops one value). }
procedure TPhosphorCompiler.ParseTrace;
var ln: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'trace'
  if AtStatementEnd() then
  begin Fail('''trace'' needs a value (0 turns tracing off)', ln); Exit; end;
  ParseExpr();
  if FFailed then Exit;
  FProg.Emit(opTrace, 0, 0, ln);
end;

{ breakpoint <msg-expr> [, <expr>]* -- a debug breakpoint carrying a message and
  zero or more operand VALUES. The message is pushed first, then each operand
  expression (its value, not a reference), and opBreakpoint(N) records the operand
  count. At run time it pops them all and continues: with tracing off it is a pure
  no-op, and with tracing on but no host confirm-callback (a headless host) it
  reports the frame and carries on. It never parks the VM. Because operands are
  passed by value, the source variables are left untouched. }
procedure TPhosphorCompiler.ParseBreakpoint;
var ln, nops: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'breakpoint'
  if AtStatementEnd() then
  begin Fail('''breakpoint'' needs a message', ln); Exit; end;
  ParseExpr();      // the message
  if FFailed then Exit;
  nops := 0;
  while (not FFailed) and (FLex.Cur().Kind = tkComma) do
  begin
    FLex.Advance();
    ParseExpr();    // an operand: its value is pushed
    Inc(nops);
  end;
  if FFailed then Exit;
  FProg.Emit(opBreakpoint, nops, 0, ln);
end;

{ The type code an INPUT field is coerced to: 0 number, 1 string, 2 int, 3 bool;
  -1 for a handle (which INPUT cannot fill). Read from the name suffix. }
function TPhosphorCompiler.InputTypeCode(const AName: String): Integer;
begin
  case VarTypeOf(AName) of
    vtString: Result := 1;
    vtInt:    Result := 2;
    vtBool:   Result := 3;
    vtHandle: Result := -1;
  else
    Result := 0;   // vtNumber
  end;
end;

{ INPUT / LINE INPUT, from the console or from a #file. Console INPUT prompts with
  "? " (a leading string prompt with ';' keeps it, ',' drops it); LINE INPUT does
  not prompt. File forms (`input #f, ...`) read the channel's buffer. }
procedure TPhosphorCompiler.ParseInput(AIsLine: Boolean);
var
  ln, tc: Integer;
  chTmp: THiddenSlot;
  vname: String;
  isFile, hasPrompt: Boolean;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // past 'input'
  isFile := FLex.Cur().Kind = tkHash;
  if isFile then
  begin
    FLex.Advance();                       // '#'
    ParseExpr();                          // the file number
    if FFailed then Exit;
    // The channel is held across the variable list, and an INPUT # inside a
    // function is reachable again from anything that list touches; see
    // THiddenSlot.
    chTmp := NewHidden(vtNumber);
    EmitStoreHidden(chTmp, ln);
    Expect(tkComma, '","');
    if FFailed then Exit;
  end
  else
  begin
    chTmp.Idx := 0; chTmp.IsLocal := False;   // unused: the console path reads no channel
    hasPrompt := (FLex.Cur().Kind = tkString) and (FLex.Peek().Kind in [tkSemicolon, tkComma]);
    if hasPrompt then
    begin
      FProg.Emit(opPushConst, FProg.Consts.Add(ValStr(FLex.Cur().StrVal)), 0, ln);
      FProg.Emit(opPrint, 0, 0, ln);
      FLex.Advance();                     // the prompt string
      // A ';' after the prompt adds the "? " of a classic INPUT; LINE INPUT never
      // adds it. Either way ',' suppresses it.
      if (FLex.Cur().Kind = tkSemicolon) and (not AIsLine) then
      begin
        FProg.Emit(opPushConst, FProg.Consts.Add(ValStr('? ')), 0, ln);
        FProg.Emit(opPrint, 0, 0, ln);
      end;
      FLex.Advance();                     // the ';' or ','
    end
    else if not AIsLine then
    begin
      FProg.Emit(opPushConst, FProg.Consts.Add(ValStr('? ')), 0, ln);
      FProg.Emit(opPrint, 0, 0, ln);
    end;
    FProg.Emit(opInputLine, 0, 0, ln);
  end;

  repeat
    if FLex.Cur().Kind <> tkIdent then begin Fail('INPUT needs a variable', FLex.Cur().Line); Exit; end;
    vname := FLex.Cur().StrVal;
    tc := InputTypeCode(vname);
    if (tc < 0) and (FLex.Peek().Kind in [tkDot, tkLBracket]) then
    begin Fail('INPUT' + ONLY_A_VARIABLE, FLex.Cur().Line); Exit; end;
    if tc < 0 then begin Fail('cannot INPUT into a handle variable', FLex.Cur().Line); Exit; end;
    if AIsLine and (VarTypeOf(vname) <> vtString) then
    begin Fail('LINE INPUT needs a string ($) variable', FLex.Cur().Line); Exit; end;
    FLex.Advance();
    if FLex.Cur().Kind in [tkDot, tkLBracket] then begin Fail('INPUT' + ONLY_A_VARIABLE, FLex.Cur().Line); Exit; end;
    if isFile then
    begin
      EmitLoadHidden(chTmp, ln);
      if AIsLine then FProg.Emit(opFileLine, 0, 0, ln)
      else FProg.Emit(opFileField, tc, 0, ln);
    end
    else
    begin
      if AIsLine then FProg.Emit(opInputAll, 0, 0, ln)
      else FProg.Emit(opInputField, tc, 0, ln);
    end;
    EmitStoreVar(vname, ln);
    if FFailed then Exit;
    if AIsLine then Break;              // LINE INPUT fills exactly one variable
    if FLex.Cur().Kind = tkComma then FLex.Advance() else Break;
  until FFailed;
end;

{ OPEN <path> FOR input|output|append AS #n -- opens a classic file channel. }
procedure TPhosphorCompiler.ParseOpen;
var ln, modeCode: Integer; modeStr: String;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'open'
  ParseExpr();      // the path (pushed first)
  if FFailed then Exit;
  if not ((FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'for')) then
  begin Fail('OPEN needs ''for''', FLex.Cur().Line); Exit; end;
  FLex.Advance();
  if FLex.Cur().Kind <> tkIdent then begin Fail('OPEN mode must be input, output, append or binary', FLex.Cur().Line); Exit; end;
  modeStr := FLex.Cur().StrVal;
  if modeStr = 'input' then modeCode := 0
  else if modeStr = 'output' then modeCode := 1
  else if modeStr = 'append' then modeCode := 2
  else if modeStr = 'binary' then modeCode := 3   // read/write, positionable
  else begin Fail('OPEN mode must be input, output, append or binary', FLex.Cur().Line); Exit; end;
  FLex.Advance();   // the mode
  if not ((FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'as')) then
  begin Fail('OPEN needs ''as''', FLex.Cur().Line); Exit; end;
  FLex.Advance();
  if FLex.Cur().Kind = tkHash then FLex.Advance();   // optional '#'
  ParseExpr();      // the file number (pushed second) -> [path, chan]
  if FFailed then Exit;
  FProg.Emit(opOpenFile, modeCode, 0, ln);
end;

{ CLOSE [#n [, #n]...] -- closes the named channels; bare CLOSE closes them all. }
procedure TPhosphorCompiler.ParseClose;
var ln: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'close'
  if AtStatementEnd() then
  begin FProg.Emit(opCloseFile, 1, 0, ln); Exit; end;   // close every channel
  repeat
    if FLex.Cur().Kind = tkHash then FLex.Advance();
    ParseExpr();
    if FFailed then Exit;
    FProg.Emit(opCloseFile, 0, 0, ln);
    if FLex.Cur().Kind = tkComma then FLex.Advance() else Break;
  until FFailed;
end;

{ SEEK #n, p -- move a channel's read/write cursor to the 1-based byte position p.
  Pairs with loc(n), which reports it, so `seek #n, loc(n)` changes nothing. }
procedure TPhosphorCompiler.ParseSeek;
var ln: Integer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();   // 'seek'
  if FLex.Cur().Kind = tkHash then FLex.Advance();   // optional '#'
  ParseExpr();      // the file number (pushed first)
  if FFailed then Exit;
  Expect(tkComma, '","');
  if FFailed then Exit;
  ParseExpr();      // the position (pushed second)
  if FFailed then Exit;
  FProg.Emit(opSeekFile, 0, 0, ln);
end;

{ PRINT #n [, item[(;|,) item]...] -- writes items to a file channel (';' adjacent,
  ',' a tab). PRINTLN #n adds a trailing newline; PRINT #n does not. }
procedure TPhosphorCompiler.ParsePrintFile(AAddNewline: Boolean);
var ln: Integer; chTmp: THiddenSlot;
begin
  ln := FLex.Cur().Line;   // Cur = '#'
  FLex.Advance();          // '#'
  ParseExpr();             // the file number
  if FFailed then Exit;
  // Held across every item printed, and an item is an arbitrary expression that
  // can re-enter this same statement; see THiddenSlot.
  chTmp := NewHidden(vtNumber);
  EmitStoreHidden(chTmp, ln);
  if FLex.Cur().Kind = tkComma then FLex.Advance();   // the comma after #n
  while (not FFailed) and not AtStatementEnd() do
  begin
    EmitLoadHidden(chTmp, ln);
    ParseExpr();
    if FFailed then Exit;
    FProg.Emit(opPrintFile, 0, 0, ln);
    if FLex.Cur().Kind = tkComma then
    begin
      EmitLoadHidden(chTmp, ln);
      FProg.Emit(opPushConst, FProg.Consts.Add(ValStr(#9)), 0, ln);
      FProg.Emit(opPrintFile, 0, 0, ln);
      FLex.Advance();
    end
    else if FLex.Cur().Kind = tkSemicolon then
      FLex.Advance()
    else
      Break;
  end;
  if AAddNewline then
  begin
    EmitLoadHidden(chTmp, ln);
    FProg.Emit(opPushConst, FProg.Consts.Add(ValStr(#10)), 0, ln);
    FProg.Emit(opPrintFile, 0, 0, ln);
  end;
end;

{ PRINT USING fmt$; a[; b...] -- emits the values through the format string. }
procedure TPhosphorCompiler.ParsePrintUsing(AAddNewline: Boolean);
var ln, argc: Integer;
begin
  ln := FLex.Cur().Line;
  ParseExpr();      // the format string (pushed first)
  if FFailed then Exit;
  if FLex.Cur().Kind in [tkSemicolon, tkComma] then FLex.Advance()
  else begin Fail('PRINT USING needs '';'' after the format', FLex.Cur().Line); Exit; end;
  argc := 0;
  if not AtStatementEnd() then
  begin
    ParseExpr(); Inc(argc);
    while (not FFailed) and (FLex.Cur().Kind in [tkSemicolon, tkComma]) do
    begin
      FLex.Advance();
      if AtStatementEnd() then Break;
      ParseExpr(); Inc(argc);
    end;
  end;
  if FFailed then Exit;
  FProg.Emit(opPrintUsing, argc, 0, ln);
  if AAddNewline then
  begin
    FProg.Emit(opPushConst, FProg.Consts.Add(ValStr('')), 0, ln);
    FProg.Emit(opPrintLn, 0, 0, ln);
  end;
end;

{ SWAP support. A target is a scalar variable or an @-array element. The two are
  read into hidden temporaries first, then cross-written, so aliasing is safe.
  An element's handle and indices are evaluated ONCE, at the read, and the write
  reuses them -- so the element written is the element read, and an index
  expression runs once. See ParseSwap for why the exchange is all-or-nothing. }
procedure TPhosphorCompiler.SkipTarget;
var depth: Integer;
begin
  if FLex.Cur().Kind <> tkIdent then begin Fail('SWAP needs a variable', FLex.Cur().Line); Exit; end;
  FLex.Advance();   // the name
  while (not FFailed) and (FLex.Cur().Kind in [tkLBracket, tkDot]) do
  begin
    if FLex.Cur().Kind = tkDot then begin FLex.Advance(); FLex.Advance(); Continue; end;
    depth := 0;
    repeat
      if FLex.Cur().Kind = tkLBracket then Inc(depth)
      else if FLex.Cur().Kind = tkRBracket then Dec(depth);
      if FLex.Cur().Kind in [tkEOL, tkEOF] then begin Fail('unterminated index in SWAP', FLex.Cur().Line); Exit; end;
      FLex.Advance();
    until depth = 0;
  end;
end;

procedure TPhosphorCompiler.EmitReadTarget(APos: Integer; out ATarget: TSwapTarget);
var
  nidx, i: Integer;
  kind: TVarType;      // of what the name read so far holds
begin
  FLex.Reset(APos);
  ATarget.Name := FLex.Cur().StrVal;
  ATarget.Field := '';
  ATarget.Line := FLex.Cur().Line;
  ATarget.IsElem := FLex.Peek().Kind in [tkLBracket, tkDot];
  SetLength(ATarget.Slots, 0);
  if ATarget.IsElem then
  begin
    SetLength(ATarget.Slots, 1);
    ATarget.Slots[0] := NewHidden(vtAny);
  end;
  EmitLoadVar(ATarget.Name, ATarget.Line);
  kind := VarTypeOf(ATarget.Name);
  if ATarget.IsElem and (kind <> vtHandle) then
  begin
    Fail('SWAP can index only a handle (@) variable', ATarget.Line);
    Exit;
  end;
  FLex.Advance();                 // the name
  // Each step leaves a value on the stack; when another follows, that value is its handle.
  while (not FFailed) and (FLex.Cur().Kind in [tkLBracket, tkDot]) do
  begin
    if not (kind in [vtHandle, vtAny]) then
    begin
      Fail('SWAP can go only through a handle (@) field', ATarget.Line);
      Exit;
    end;
    // The handle, then each index, into a temporary of its own (see THiddenSlot:
    // an index expression can re-enter this same SWAP).
    SetLength(ATarget.Slots, 1);
    EmitStoreHidden(ATarget.Slots[0], ATarget.Line);
    if FLex.Cur().Kind = tkDot then
    begin
      ParseFieldName(ATarget.Field);
      if FFailed then Exit;
      EmitLoadHidden(ATarget.Slots[0], ATarget.Line);
      EmitField(opLoadField, ATarget.Field, ATarget.Line);
      kind := VarTypeOf(ATarget.Field);
      Continue;
    end;
    ATarget.Field := '';
    kind := vtAny;
    FLex.Advance();               // '['
    nidx := 0;
    repeat
      if nidx > 0 then FLex.Advance();   // the ','
      ParseExpr();
      if FFailed then Exit;
      Inc(nidx);
      SetLength(ATarget.Slots, nidx + 1);
      ATarget.Slots[nidx] := NewHidden(vtAny);
      EmitStoreHidden(ATarget.Slots[nidx], ATarget.Line);
    until FLex.Cur().Kind <> tkComma;
    Expect(tkRBracket, ''']''');
    if FFailed then Exit;
    for i := 0 to nidx do
      EmitLoadHidden(ATarget.Slots[i], ATarget.Line);
    FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + nidx, ATarget.Line);
  end;
end;

procedure TPhosphorCompiler.EmitWriteTarget(const ATarget: TSwapTarget; const ATemp: THiddenSlot);
var i: Integer;
begin
  if ATarget.IsElem then
  begin
    for i := 0 to High(ATarget.Slots) do
      EmitLoadHidden(ATarget.Slots[i], ATarget.Line);   // the handle, the indices
    EmitLoadHidden(ATemp, ATarget.Line);                 // the value to store
    if ATarget.Field <> '' then
    begin
      EmitField(opStoreField, ATarget.Field, ATarget.Line);
      Exit;
    end;
    FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_set@')), Length(ATarget.Slots) + 1, ATarget.Line);
    FProg.Emit(opPop, 0, 0, ATarget.Line);               // discard arr_set's returned handle
  end
  else
  begin
    EmitLoadHidden(ATemp, ATarget.Line);
    EmitStoreVar(ATarget.Name, ATarget.Line);
  end;
end;

{ SWAP IS ALL-OR-NOTHING: every store that can fail is tried before any
  target is written. Until 2026-10-12 the two writes were simply emitted in
  order, so `swap x, n%` with x = 1e300 stored 5 into x and then failed to
  store 1e300 into n% -- and under `resume next` the 1e300 was gone.

  A SCALAR target is checked by storing its new value first into a temporary of
  the TARGET'S OWN type, which runs the very store rule the variable's store
  does (coerced, or refused with the same code). The real store then copies a
  value already of that type, which cannot fail.

  AN ELEMENT target is written next, before any scalar, and the reads checked its
  handle and its indices. What is left is its kind. Of two elements the first to be
  written tries itself, and when it is refused nothing was written. The second takes
  what the first gave whenever the first took what it had -- except in an integer
  array (2026-12-30), which gives 2 to a numeric array that holds 1e300 and cannot
  take that back. So ArrayTry asks it before anything is written. It refuses nothing
  else, and a handle that is no array is not its business: a program may have an
  arr_set@ of its own. The scalar writes come last.

  NO CHECK WHERE THE SUFFIXES ALREADY DECIDE IT (NeedsSwapCheck): a scalar
  receiving another scalar of its own type, or a plain name receiving an int%,
  is stored unchanged by the rule, so `swap x, y` emits what it emitted before
  the check existed -- the check made 2M of them 26% slower. The one value the
  suffixes cannot see is a non-finite Double in a plain-named PARAMETER, which
  only a host can bind (CallFunction; see SuffixCheck) and which no store
  accepts: such a swap can still fail on its second store. }
// The kind a target's own name says it holds; vtAny for an element, whose array decides.
function TargetType(const ATarget: TSwapTarget): TVarType;
begin
  if ATarget.Field <> '' then Result := VarTypeOf(ATarget.Field)
  else if ATarget.IsElem then Result := vtAny
  else Result := VarTypeOf(ATarget.Name);
end;

{ A FIELD is checked as a scalar is: its name says its kind, int% and bool included. }
function TPhosphorCompiler.NeedsSwapCheck(const ATo, AFrom: TSwapTarget): Boolean;
var tt, tf: TVarType;
begin
  tt := TargetType(ATo);
  tf := TargetType(AFrom);
  if tt = vtAny then Exit(False);     // see above: an element is tried by its own array
  if tf = vtAny then Exit(True);      // an element's kind is known only at run time
  Result := not ((tt = tf) or ((tt = vtNumber) and (tf = vtInt)));
end;

{ The check temporary lives where the TARGET lives, so a refusal is worded as
  the target's own store would word it ("variable" for a global, "local" for a
  frame slot). A global target inside a function gets a hidden GLOBAL, which
  THiddenSlot otherwise forbids there because a recursive call could clobber
  it -- but no user code runs between this temporary's store and its load:
  only the other check, arr_set@ (a library call) and the stores themselves. }
function TPhosphorCompiler.SwapCheckSlot(const ATo: TSwapTarget): THiddenSlot;
begin
  if FInFunction and ((ATo.Field <> '') or (LocalIndex(ATo.Name) < 0)) then
  begin
    Result.Idx := NewHiddenVar(TargetType(ATo));
    Result.IsLocal := False;
  end
  else
    Result := NewHidden(TargetType(ATo));
end;

procedure TPhosphorCompiler.ParseSwap;
var m1, m2, mEnd: Integer; t1, t2, c1, c2: THiddenSlot; a1, a2: TSwapTarget;
begin
  FLex.Advance();   // 'swap'
  m1 := FLex.Mark();
  SkipTarget();
  if FFailed then Exit;
  Expect(tkComma, '","');
  if FFailed then Exit;
  m2 := FLex.Mark();
  SkipTarget();
  if FFailed then Exit;
  mEnd := FLex.Mark();
  // Both temporaries live across the two index expressions and the two writes;
  // an index expression can re-enter this same SWAP. See THiddenSlot.
  t1 := NewHidden(vtAny);
  t2 := NewHidden(vtAny);
  EmitReadTarget(m1, a1);  if FFailed then Exit;
  EmitStoreHidden(t1, a1.Line);
  EmitReadTarget(m2, a2);  if FFailed then Exit;
  EmitStoreHidden(t2, a2.Line);
  // Check each scalar's store into a temporary of its own type, before any write.
  c1 := t2;
  c2 := t1;
  if NeedsSwapCheck(a1, a2) then
  begin
    c1 := SwapCheckSlot(a1);
    EmitLoadHidden(t2, a1.Line);
    EmitStoreHidden(c1, a1.Line);
  end;
  if NeedsSwapCheck(a2, a1) then
  begin
    c2 := SwapCheckSlot(a2);
    EmitLoadHidden(t1, a2.Line);
    EmitStoreHidden(c2, a2.Line);
  end;
  // The second element to be written, when it is an array's.
  if a1.IsElem and (TargetType(a2) = vtAny) then
  begin
    EmitLoadHidden(a2.Slots[0], a2.Line);
    EmitLoadHidden(t1, a2.Line);
    FProg.Emit(opCall, FProg.Consts.Add(ValStr(ArrayTry)), 2, a2.Line);
    FProg.Emit(opPop, 0, 0, a2.Line);
  end;
  // The elements, then the scalars.
  if a1.IsElem then begin EmitWriteTarget(a1, c1); if FFailed then Exit; end;
  if a2.IsElem then begin EmitWriteTarget(a2, c2); if FFailed then Exit; end;
  if not a1.IsElem then begin EmitWriteTarget(a1, c1); if FFailed then Exit; end;
  if not a2.IsElem then begin EmitWriteTarget(a2, c2); if FFailed then Exit; end;
  FLex.Reset(mEnd);
end;

{ A word that can only ever appear INSIDE a construct, met where a statement
  belongs -- and the sentence that says so.

  ParseBlockUntil consumes the terminator it is waiting for and returns, so a
  terminator that reaches ParseStatement is orphaned BY DEFINITION: there is no
  open block it could be closing. Until now they fell through to the expression
  path, where a lone identifier compiles to a variable read and an opPop, so a
  stray `next` -- or `endif`, or `wend` -- was a silent no-op. A typo that deleted
  the `for` line left a program that still ran, once, with the loop gone.

  `then`, `to`, `step` and `local` are here for the same reason from the other
  end: they belong to the middle of an `if`, `for` or `function` line, so one
  standing alone as a statement is a line that lost the rest of itself.

  ELEVEN OF THE FIFTEEN ALSO END A STATEMENT, and ATerminator says which. The
  eleven block words are exactly the ones ParseBlockUntil accepts with no
  separator in front of them, so a statement can finish where one of them begins.
  The other four cannot end anything: a statement whose next token is `then`,
  `to`, `step` or `local` is a statement that has NOT finished. The
  expression-statement check further down needs that distinction to decide
  whether a statement ended at its expression, and it must not keep its own copy
  of the list to have it -- when it took all fifteen, `local step` inside a
  function lost `expected end of line` and was answered with "a call needs
  parentheses: local()", which names a function that does not exist. A sixteenth
  word added here has to say which kind it is, in the same place the word itself
  is written down.

  ONLY WHEN THE WORD STANDS ALONE, and that restriction is the whole subtlety.
  None of these is a lexer keyword -- they are CONTEXTUAL, decided by the parser,
  which is what lets a program keep a variable called `elseif` or `next`
  (tests/suite/42_syntax_elseif pins exactly that, and a first version of this
  check broke all 18 of its assertions). `elseif = 5` is an assignment and stays
  one. What cannot be anything but a mistake is the word with NOTHING after it:
  read as a variable it compiles to a load and a discard, which is why the typo
  was silent. So the next token decides, and only end-of-line, end-of-file or `:`
  makes it an orphan. }
function OrphanKeyword(const S: String; out AMsg: String;
                       out ATerminator: Boolean): Boolean;
begin
  Result := True;
  { The eleven block words below close something, so a statement can end where
    one starts; the four line-interior words at the bottom say otherwise. }
  ATerminator := True;
  case S of
    'next':        AMsg := '''next'' without a matching ''for''';
    'endif':       AMsg := '''endif'' without a matching ''if''';
    'else':        AMsg := '''else'' without a matching ''if''';
    'elseif':      AMsg := '''elseif'' without a matching ''if''';
    'endwhile':    AMsg := '''endwhile'' without a matching ''while''';
    'wend':        AMsg := '''wend'' without a matching ''while''';
    'loop':        AMsg := '''loop'' without a matching ''do''';
    'until':       AMsg := '''until'' without a matching ''repeat''';
    'case':        AMsg := '''case'' without a matching ''select case''';
    'endselect':   AMsg := '''endselect'' without a matching ''select case''';
    'endfunction': AMsg := '''endfunction'' without a matching ''function''';
    'endsub':      AMsg := '''endsub'' without a matching ''sub''';
    'endtype':     AMsg := '''endtype'' without a matching ''type''';
    'then':        begin
                     AMsg := '''then'' belongs on an ''if'' line, not on one of its own';
                     ATerminator := False;
                   end;
    'to':          begin
                     AMsg := '''to'' belongs on a ''for'' line, not on one of its own';
                     ATerminator := False;
                   end;
    'step':        begin
                     AMsg := '''step'' belongs on a ''for'' line, not on one of its own';
                     ATerminator := False;
                   end;
    'local':       begin
                     AMsg := '''local'' belongs in the header of a function or a sub, before its first statement';
                     ATerminator := False;
                   end;
  else
    Result := False;
    AMsg := '';
    ATerminator := False;
  end;
end;

{ EVERY NESTED BLOCK COMES THROUGH HERE, whichever statement opened it:
  ParseIf / ParseWhile / ParseDo / ParseRepeat / ParseFor / ParseSelect /
  ParseFunction all recurse ParseBlockUntil -> ParseStatement, and the one-line
  `if c then if c then ...` form recurses through ParseInlineStatements. None of
  them touches ParseExpr, so none of them was counted, and 20000 nested IFs --
  one loop of a code generator -- killed the process with a stack overflow: no
  message, no catchable error, and an embedding host taken down with it. This
  wrapper is the whole guard; the statement grammar itself is ParseStatementBody,
  left exactly as it was so the counting is visibly the only change. }
{ THE STATEMENT BOUNDARY, AND WHERE THIS STATEMENT ENDS.

  opStmt used to be emitted with an empty A and the VM found "the next statement"
  by scanning forward for the next opStmt. That is a TEXTUAL successor, not a
  control-flow one, and only this procedure emits opStmt -- the code a block
  generates for ITSELF carries none. So the first opStmt after the last statement
  of a `then` block is the first statement of the `else` block; after the last
  statement of a `case` arm it is the next arm; and after the last statement of a
  loop body it is the first statement PAST the loop, because the increment and the
  back-jump are stepped over. `resume next` therefore ran the branch that was not
  taken, ran the arm that did not match, and abandoned a loop after one pass --
  silently, exit 0.

  The compiler knows the answer and now writes it down: A is the pc where this
  statement's code ENDS, patched when the statement has been parsed. Resuming
  there is resuming in control-flow order, by construction. At the end of a
  `then` block that pc is the jump over the `else`; at the end of a case arm it is
  the jump to `endselect`; at the end of a loop body it is the loop's own tail.
  Each of those does the right thing when executed, which is the point.

  And that tail is no longer anonymous: the loop's own test and increment open a
  boundary of their own (EmitLoopBoundary, opStmt with B = 1), so a fault THERE
  is not blamed on the statement that resumed into it. This procedure is no
  longer the only one that emits opStmt -- it is the only one that emits B = 0.

  A stays 0 for a statement whose parse failed, and for any .pbc written before
  this; the VM keeps the old scan for exactly that case and says so. }
{ `include "file.bas"`: the file's statements, here.

  Only the main loop of Compile calls this, so an include is at the top level by
  construction: a file is text the program is made of, not something an IF chooses.
  A file already included is skipped, which is also what ends a cycle. }
procedure TPhosphorCompiler.ParseInclude;
var
  ln, i: Integer;
  name, key, shown, text, why: String;
  sub: TLexer;
begin
  ln := FLex.Cur().Line;
  FLex.Advance();                      // include
  name := FLex.Cur().StrVal;
  FLex.Advance();
  if not (FLex.Cur().Kind in [tkEOL, tkEOF, tkColon]) then
  begin
    Fail('expected end of line', FLex.Cur().Line);
    Exit;
  end;
  if not Assigned(FOnInclude) then
  begin
    Fail('this host does not support include', ln);
    Exit;
  end;
  key := ''; shown := ''; text := ''; why := '';
  if not FOnInclude(FileOfLine(FFiles, ln), name, key, shown, text, why) then
  begin
    Fail('cannot include "' + name + '": ' + why, ln);
    Exit;
  end;
  for i := 0 to High(FFileKeys) do
    if FFileKeys[i] = key then Exit;
  if Length(FFiles) = MaxIncludes then
  begin
    Fail('a program may include ' + IntToStr(MaxIncludes) + ' files', ln);
    Exit;
  end;
  sub := TLexer.Create(text);
  try
    { The first include is what makes a line past LinesPerFile mean another file. }
    if (sub.LastLine() >= LinesPerFile) or
       ((Length(FFiles) = 0) and (FLex.LastLine() >= LinesPerFile)) then
    begin
      Fail('a file in a program that uses include may have ' +
           IntToStr(LinesPerFile - 1) + ' lines', ln);
      Exit;
    end;
    SetLength(FFiles, Length(FFiles) + 1);
    FFiles[High(FFiles)] := shown;
    SetLength(FFileKeys, Length(FFiles));
    FFileKeys[High(FFileKeys)] := key;
    FProg.IncludeFiles := Copy(FFiles);
    if not OfThisEntry(ln) then FEntryFiles := Length(FFiles);
    if not sub.Ok() then
      Fail(sub.ErrorMessage, Length(FFiles) * LinesPerFile + sub.ErrorLine)
    else
      FLex.Insert(sub, Length(FFiles) * LinesPerFile);
  finally
    sub.Free;
  end;
end;

procedure TPhosphorCompiler.ParseStatement;
var
  stmtIdx: Integer;
  outerTarget, outerRaw: String;
  t, nx: TToken;
begin
  if FFailed then Exit;
  Inc(FStmtDepth);
  outerTarget := FStmtTarget;
  outerRaw := FStmtTargetRaw;
  { THE NAME THIS STATEMENT ASSIGNS, read before anything is parsed: `x = ...`,
    `x += ...`, `let x = ...`, `for x = ...`. See SpellingFor. }
  FStmtTarget := '';
  FStmtTargetRaw := '';
  t := FLex.Cur();
  nx := FLex.Peek();
  if t.Kind = tkIdent then
  begin
    if ((t.StrVal = 'let') or (t.StrVal = 'for')) and (nx.Kind = tkIdent) then
    begin
      FStmtTarget := nx.StrVal;
      FStmtTargetRaw := nx.Raw;
    end
    else if nx.Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq] then
    begin
      FStmtTarget := t.StrVal;
      FStmtTargetRaw := t.Raw;
    end;
  end;
  try
    if FStmtDepth > MaxBlockDepth then
    begin
      Fail(TooDeepBlock(), FLex.Cur().Line);
      Exit;
    end;
    stmtIdx := FProg.Emit(opStmt, 0, 0, FLex.Cur().Line);
    ParseStatementBody();
    if not FFailed then FProg.Patch(stmtIdx, FProg.Count);
  finally
    FStmtTarget := outerTarget;
    FStmtTargetRaw := outerRaw;
    Dec(FStmtDepth);
  end;
end;

procedure TPhosphorCompiler.ParseStatementBody;
var
  t: TToken;
  i: Integer;
  cname: String;
  k: TTokenKind;
  nidx: Integer;
  exprStart: Integer;
  acts, cterm: Boolean;
  dblIdx: Boolean;      // s$[[n]] rather than s$[n]
begin
  { The opStmt marking this boundary is emitted by ParseStatement, which patches
    it with the pc this statement ends at once the body below has been parsed. }
  t := FLex.Cur();
  if t.Kind = tkIdent then
  begin
    { Before anything else: a block terminator with nothing after it. Reaching
      here means no open block is waiting for it, and standing alone it cannot be
      a variable being used for anything -- see OrphanKeyword above. }
    { ...and `else`, which ends a statement as surely as a newline does. On the
      one-line form `if c then next else ...` the orphan sits complete before the
      `else`, so the newline test alone let it through and it went back to being a
      silent no-op in exactly one place. `else` cannot follow a variable being
      read for anything either, so the word is still doing nothing. }
    k := FLex.Peek().Kind;
    { All fifteen answer here -- this is the word itself standing alone, and a
      line-interior word alone is as much a lost line as a stranded terminator
      is. cterm is what the word can FOLLOW, which only the expression statement
      at the bottom of this routine asks about. }
    if ((k = tkEOL) or (k = tkEOF) or (k = tkColon) or
        ((k = tkIdent) and (LowerCase(FLex.Peek().StrVal) = 'else'))) and
       OrphanKeyword(t.StrVal, cname, cterm) then
    begin
      Fail(cname, t.Line);
      Exit;
    end;
    if t.StrVal = 'function' then begin ParseFunction(False); Exit; end;
    // Words only here: `sub` before a name. `sub:` is a label, `sub = 1` a variable.
    if (t.StrVal = 'sub') and (FLex.Peek().Kind = tkIdent) then
    begin ParseFunction(True); Exit; end;
    // Compile takes the ones at the top level; what arrives here is inside a block.
    if (t.StrVal = 'include') and (FLex.Peek().Kind = tkString) then
    begin
      Fail('include belongs at the top level, outside any block or function', t.Line);
      Exit;
    end;
    if t.StrVal = 'if' then begin ParseIf(); Exit; end;
    if t.StrVal = 'while' then begin ParseWhile(); Exit; end;
    if t.StrVal = 'do' then begin ParseDo(); Exit; end;
    if t.StrVal = 'repeat' then begin ParseRepeat(); Exit; end;
    if t.StrVal = 'for' then begin ParseFor(); Exit; end;
    if t.StrVal = 'select' then begin ParseSelect(); Exit; end;
    if t.StrVal = 'trace' then begin ParseTrace(); Exit; end;
    if t.StrVal = 'breakpoint' then begin ParseBreakpoint(); Exit; end;
    if t.StrVal = 'break' then
    begin
      FLex.Advance();
      if FLoopDepth = 0 then Fail('''break'' outside a loop', t.Line)
      else AddBreak(FProg.Emit(opJump, 0, 0, t.Line));
      Exit;
    end;
    if t.StrVal = 'continue' then
    begin
      FLex.Advance();
      if FLoopDepth = 0 then Fail('''continue'' outside a loop', t.Line)
      else AddCont(FProg.Emit(opJump, 0, 0, t.Line));
      Exit;
    end;
    // `on error goto ...` installs a runtime-error handler (a distinct form of
    // the contextual `on`; `error` here is the keyword, not a variable).
    if (t.StrVal = 'on') and (FLex.Peek().Kind = tkIdent) and (FLex.Peek().StrVal = 'error') then
    begin
      ParseOnError();
      Exit;
    end;
    // `on <expr> goto/gosub ...` -- but `on` is contextual: `on = 5` is still a
    // variable, so only a non-assignment follower opens the computed jump.
    if (t.StrVal = 'on') and
       not (FLex.Peek().Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq, tkLBracket]) then
    begin
      ParseOnGoto();
      Exit;
    end;
    // `resume` / `resume next` -- continue from a caught error; contextual, so
    // `resume = 5` stays a variable assignment.
    if (t.StrVal = 'resume') and
       not (FLex.Peek().Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq, tkLBracket]) then
    begin
      FLex.Advance();
      if (FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'next') then
        begin FLex.Advance(); FProg.Emit(opResume, 1, 0, t.Line); end
      else
        FProg.Emit(opResume, 0, 0, t.Line);
      Exit;
    end;
    if t.StrVal = 'goto' then
    begin
      FLex.Advance();
      if FLex.Cur().Kind = tkInt then
        begin i := FProg.Emit(opJump, 0, 0, t.Line); AddGoto(i, IntToStr(FLex.Cur().IntVal), False, t.Line); FLex.Advance(); end
      else if FLex.Cur().Kind = tkIdent then
        begin i := FProg.Emit(opJump, 0, 0, t.Line); AddGoto(i, FLex.Cur().StrVal, False, t.Line); FLex.Advance(); end
      else Fail('''goto'' needs a line number or a label', FLex.Cur().Line);
      Exit;
    end;
    if t.StrVal = 'gosub' then
    begin
      FLex.Advance();
      if FLex.Cur().Kind = tkInt then
        begin i := FProg.Emit(opGosub, 0, 0, t.Line); AddGoto(i, IntToStr(FLex.Cur().IntVal), True, t.Line); FLex.Advance(); end
      else if FLex.Cur().Kind = tkIdent then
        begin i := FProg.Emit(opGosub, 0, 0, t.Line); AddGoto(i, FLex.Cur().StrVal, True, t.Line); FLex.Advance(); end
      else Fail('''gosub'' needs a line number or a label', FLex.Cur().Line);
      Exit;
    end;
    if t.StrVal = 'return' then
    begin
      FLex.Advance();
      if FInFunction then
      begin
        // This statement's opStmt is the instruction just before: ParseStatement
        // emits it and calls straight into this body. See FRetStmts.
        SetLength(FRetStmts, Length(FRetStmts) + 1);
        FRetStmts[High(FRetStmts)] := FProg.Count - 1;
        // a function return carries a value (default of the return type if bare:
        // at end of line, before a ':' separator, or at end of input)
        if AtStatementEnd() then
          FProg.Emit(opPushConst, FProg.Consts.Add(DefaultValue(FRetType)), 0, t.Line)
        else if FInSub then
        begin
          Fail('a sub answers nothing: ''return'' takes no value in one', t.Line);
          Exit;
        end
        else
          ParseExpr();
        FProg.Emit(opRetFunc, 0, 0, t.Line);
      end
      else
        FProg.Emit(opReturn, 0, 0, t.Line);   // GOSUB return
      Exit;
    end;
    if t.StrVal = 'end' then begin FLex.Advance(); FProg.Emit(opHalt, 0, 0, t.Line); Exit; end;
    if t.StrVal = 'data' then
    begin
      FLex.Advance();
      while not FFailed do
      begin
        // one DATA constant: optional sign, then a number or a string
        if FLex.Cur().Kind = tkMinus then
        begin
          FLex.Advance();
          if FLex.Cur().Kind = tkInt then FProg.AddData(ValInt(-FLex.Cur().IntVal))
          else if FLex.Cur().Kind = tkDouble then FProg.AddData(ValDouble(-FLex.Cur().DblVal))
          else begin Fail('DATA expects a number after ''-''', FLex.Cur().Line); Exit; end;
          FLex.Advance();
        end
        else
        begin
          if FLex.Cur().Kind = tkPlus then FLex.Advance();
          case FLex.Cur().Kind of
            tkInt:    begin FProg.AddData(ValInt(FLex.Cur().IntVal)); FLex.Advance(); end;
            tkDouble: begin FProg.AddData(ValDouble(FLex.Cur().DblVal)); FLex.Advance(); end;
            tkString: begin FProg.AddData(ValStr(FLex.Cur().StrVal)); FLex.Advance(); end;
          else
            Fail('DATA item must be a number or a string', FLex.Cur().Line); Exit;
          end;
        end;
        if FLex.Cur().Kind = tkComma then FLex.Advance() else Break;
      end;
      Exit;
    end;
    if t.StrVal = 'read' then
    begin
      FLex.Advance();
      while not FFailed do
      begin
        if FLex.Cur().Kind <> tkIdent then begin Fail('READ needs a variable', FLex.Cur().Line); Exit; end;
        t := FLex.Cur();
        FLex.Advance();
        if FLex.Cur().Kind in [tkDot, tkLBracket] then begin Fail('READ' + ONLY_A_VARIABLE, t.Line); Exit; end;
        FProg.Emit(opReadData, 0, 0, t.Line);
        EmitStoreVar(t.StrVal, t.Line);
        if FLex.Cur().Kind = tkComma then FLex.Advance() else Break;
      end;
      Exit;
    end;
    if t.StrVal = 'restore' then begin FLex.Advance(); FProg.Emit(opRestore, 0, 0, t.Line); Exit; end;
    // Classic console/file INPUT. `input` is contextual: a statement only when a
    // variable, string prompt or '#' follows (so `input = 5` stays an assignment).
    if (t.StrVal = 'input') and (FLex.Peek().Kind in [tkIdent, tkString, tkHash]) then
    begin ParseInput(False); Exit; end;
    // `line input ...` -- the two-word form; `line` alone stays an ordinary name.
    if (t.StrVal = 'line') and (FLex.Peek().Kind = tkIdent) and (FLex.Peek().StrVal = 'input') then
    begin FLex.Advance(); ParseInput(True); Exit; end;
    // `open <path> for input|output|append as #n` -- contextual like `on`.
    if (t.StrVal = 'open') and
       not (FLex.Peek().Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq, tkLBracket, tkEOL, tkEOF, tkColon]) then
    begin ParseOpen(); Exit; end;
    // `close [#n[, #n]...]` or bare `close` (every channel).
    if (t.StrVal = 'close') and
       not (FLex.Peek().Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq, tkLBracket]) then
    begin ParseClose(); Exit; end;
    // `seek #n, p` -- move a channel cursor; contextual, so `seek = 5` is a variable.
    if (t.StrVal = 'seek') and (FLex.Peek().Kind in [tkHash, tkInt, tkIdent, tkLParen]) then
    begin ParseSeek(); Exit; end;
    // `swap <var>, <var>` (scalars or @-array elements).
    if (t.StrVal = 'swap') and
       not (FLex.Peek().Kind in [tkEQ, tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq, tkLBracket]) then
    begin ParseSwap(); Exit; end;
    { INDEXED STRING: s$[[n]] = <expr> (character), s$[n] = <expr> (line), or
      either one alone as an expression statement.

      UNTIL 2026-09-18 THERE WAS NO BRANCH HERE AT ALL, and the consequence was
      the worst shape a gap can take: `s$[[1]] = "z"` compiled, exited 0 and did
      nothing. Both sugars are parsed in the EXPRESSION grammar and emitted as
      `strchar$`/`strline$` calls, so neither had an lvalue form; the statement
      became the comparison `strchar$(s$,1) = "z"` and its result was discarded as
      an unused expression. A grep said the feature was there, the exit code
      agreed, and only the output disagreed -- and no test in any corpus wrote
      through one, so nothing would have failed had it never existed.

      The engine's own diagnostic advertised it, too: index a NUMBER and
      ParsePrimary answers "[] indexing needs a handle (@) or string ($)
      variable", which tells a reader string indexing is supported without saying
      that only reading was meant.

      A STRING IS A VALUE, so this does not mutate in place: the setter answers
      the new string and it is stored straight back into the variable. Same shape
      Plan9Basic uses, and it keeps `s$` a value rather than a container. }
    if (VarTypeOf(t.StrVal) = vtString) and (FLex.Peek().Kind = tkLBracket) then
    begin
      EmitLoadVar(t.StrVal, t.Line);   // the string
      FLex.Advance();                    // the name
      FLex.Advance();                    // '['
      dblIdx := FLex.Cur().Kind = tkLBracket;
      if dblIdx then FLex.Advance();     // the second '['
      ParseExpr();                       // the index
      Expect(tkRBracket, ''']''');
      if dblIdx then Expect(tkRBracket, ''']''');
      if FFailed then Exit;
      if FLex.Cur().Kind = tkEQ then
      begin
        FLex.Advance();
        ParseExpr();                     // the value
        if dblIdx then
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('strsetchar$')), 3, t.Line)
        else
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('strsetline$')), 3, t.Line);
        EmitStoreVar(t.StrVal, t.Line);
      end
      else if FLex.Cur().Kind in [tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq] then
      begin
        { REFUSED RATHER THAN GUESSED AT. The handle form supports `a@[i] += x`
          because an element is a slot that can be read back. A string index is
          not a slot -- the character form SPLICES, so `s$[[n]] += x` would have
          to mean "read one codepoint, append, put the result where the one
          codepoint was", which is a third meaning nobody has asked for. Saying so
          is the whole lesson of the defect this branch closes. }
        Fail('a string index takes ''='' only -- write s$[[n]] = s$[[n]] + x',
             FLex.Cur().Line);
        Exit;
      end
      else
      begin
        // the sugar alone, as a statement: read it and discard, like a@[i].
        if dblIdx then
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('strchar$')), 2, t.Line)
        else
          FProg.Emit(opCall, FProg.Consts.Add(ValStr('strline$')), 2, t.Line);
        FProg.Emit(opPop, 0, 0, t.Line);
      end;
      Exit;
    end;
    // indexed handle: a@[i,...] = <expr> (set), a@[i,...] op= <expr> (compound),
    // or a@[i,...] alone (expression stmt). N comma-separated indices are allowed.
    if (VarTypeOf(t.StrVal) = vtHandle) and (FLex.Peek().Kind = tkLBracket) then
    begin
      EmitLoadVar(t.StrVal, t.Line);   // the handle
      FLex.Advance();                    // the name
      FLex.Advance();                    // '['
      ParseExpr();                       // the first index
      nidx := 1;
      while (not FFailed) and (FLex.Cur().Kind = tkComma) do
      begin
        FLex.Advance();
        ParseExpr();                     // a further index
        Inc(nidx);
      end;
      Expect(tkRBracket, ''']''');
      if FFailed then Exit;
      if FLex.Cur().Kind = tkDot then    // a@[i].x: the element is a record
      begin
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + nidx, t.Line);
        ParseFieldStatement(t.Line);
        Exit;
      end;
      if FLex.Cur().Kind = tkEQ then
      begin
        FLex.Advance();
        ParseExpr();                     // the value
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_set@')), 1 + nidx + 1, t.Line);
      end
      else if FLex.Cur().Kind in [tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq] then
      begin
        // a@[i,...] op= x  ==  a@[i,...] = a@[i,...] op x, indices evaluated once.
        // opDupN copies the handle and all N indices so arr_get (read) and arr_set
        // (write) both see them without re-emitting the index expressions.
        k := FLex.Cur().Kind;
        FLex.Advance();
        FProg.Emit(opDupN, 1 + nidx, 0, t.Line);                                     // [h,i..,h,i..]
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + nidx, t.Line);   // [h,i..,elem]
        ParseExpr();                                                                    // [h,i..,elem,rhs]
        FProg.Emit(CompoundOp(k), 0, 0, t.Line);                                     // [h,i..,newval]
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_set@')), 1 + nidx + 1, t.Line);
      end
      else
        FProg.Emit(opCall, FProg.Consts.Add(ValStr('arr_get')), 1 + nidx, t.Line);
      FProg.Emit(opPop, 0, 0, t.Line);  // statement: discard the call result
      Exit;
    end;
    if (VarTypeOf(t.StrVal) = vtHandle) and (FLex.Peek().Kind = tkDot) then
    begin
      EmitLoadVar(t.StrVal, t.Line);
      FLex.Advance();
      ParseFieldStatement(t.Line);
      Exit;
    end;
    if (FLex.Peek().Kind = tkLParen) and (VarTypeOf(t.StrVal) = vtHandle) and FieldAfterParens(1) then
    begin
      FLex.Advance();
      ParseCall(t.StrVal, t.Line);
      if not FFailed then ParseFieldStatement(t.Line);
      Exit;
    end;
    if TypeAhead() then
    begin
      Fail('a type is declared at the top level of the program, not inside a block, ' +
           'a function or a one-line ''if''', t.Line);
      Exit;
    end;
    if (t.StrVal = 'print') or (t.StrVal = 'println') then
    begin
      FLex.Advance();
      // `print #n, ...` writes to a file channel; `print using fmt$; ...` formats.
      if FLex.Cur().Kind = tkHash then
      begin ParsePrintFile(t.StrVal = 'println'); Exit; end;
      if (FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'using') then
      begin FLex.Advance(); ParsePrintUsing(t.StrVal = 'println'); Exit; end;
      // Items separated by `;` (adjacent, no separator) or `,` (a tab to the
      // next zone). PRINTLN adds a trailing newline, PRINT does not.
      //
      // A ':' ENDS THE ITEM LIST, as it ends every other statement (ledger
      // d65). These two checks -- here, and after a trailing separator below --
      // stopped only at the end of the line, so `println : x = 1` and
      // `print "a"; : ...` took ':' for the start of an expression and failed
      // to compile; the other eight statement parsers already stop at it.
      // tests/classic/17_print_colon.bas pins the BYTES, not just that it
      // compiles: a bare println still writes exactly one line break. Both
      // now ask AtStatementEnd, which adds a one-line IF's `else` (n27).
      if not AtStatementEnd() then
      begin
        ParseExpr();
        FProg.Emit(opPrint, 0, 0, t.Line);
        while (not FFailed) and ((FLex.Cur().Kind = tkSemicolon) or (FLex.Cur().Kind = tkComma)) do
        begin
          if FLex.Cur().Kind = tkComma then
          begin
            FProg.Emit(opPushConst, FProg.Consts.Add(ValStr(#9)), 0, t.Line);
            FProg.Emit(opPrint, 0, 0, t.Line);
          end;
          FLex.Advance();
          if AtStatementEnd() then Break;
          ParseExpr();
          FProg.Emit(opPrint, 0, 0, t.Line);
        end;
      end;
      if (not FFailed) and (t.StrVal = 'println') then
      begin
        FProg.Emit(opPushConst, FProg.Consts.Add(ValStr('')), 0, t.Line);
        FProg.Emit(opPrintLn, 0, 0, t.Line);
      end;
      Exit;
    end;
    // `const` is contextual: `const NAME = literal` declares a constant, but
    // `const = ...` (or `const` alone) is an ordinary variable named "const".
    if ConstAhead() then
    begin
      if FInFunction then
        Fail('in a function or a sub, ''const'' belongs in the header, before the first statement', t.Line)
      else
        ParseConsts('');
      Exit;
    end;
    if LocalAhead() then
    begin
      Fail('''local'' belongs in the header of a function or a sub, before its first statement', t.Line);
      Exit;
    end;
    if t.StrVal = 'let' then
    begin
      FLex.Advance();
      if FLex.Cur().Kind <> tkIdent then begin Fail('expected a variable name after ''let''', FLex.Cur().Line); Exit; end;
      t := FLex.Cur();
      FLex.Advance();
      if FLex.Cur().Kind = tkEQ then
      begin
        FLex.Advance();
        ParseExpr();
        if not FFailed then EmitStoreVar(t.StrVal, t.Line);
      end
      else
      begin
        // let <var>[, <var>...] -- declare only; the VM default-initializes them
        VarIndex(t.StrVal, t.Line);
        while (not FFailed) and (FLex.Cur().Kind = tkComma) do
        begin
          FLex.Advance();
          if FLex.Cur().Kind <> tkIdent then begin Fail('expected a variable name', FLex.Cur().Line); Exit; end;
          VarIndex(FLex.Cur().StrVal, FLex.Cur().Line);
          FLex.Advance();
        end;
        // `let a, b` declares names only; a value at the end (`let a, b = 5`) is
        // ambiguous (which name gets it?) and rejected for its own reason.
        if (not FFailed) and (FLex.Cur().Kind = tkEQ) then
        begin
          Fail('a ''let'' list declares names only; assign to one name at a time', t.Line); Exit;
        end;
      end;
      Exit;
    end;
    if (t.StrVal <> 'true') and (t.StrVal <> 'false') and (FLex.Peek().Kind = tkEQ) then
    begin
      FLex.Advance();  // name
      FLex.Advance();  // '='
      ParseExpr();
      if not FFailed then EmitStoreVar(t.StrVal, t.Line);
      Exit;
    end;
    // compound assignment: <var> op= <expr>  ==  <var> = <var> op <expr>
    if (t.StrVal <> 'true') and (t.StrVal <> 'false') and
       (FLex.Peek().Kind in [tkPlusEq, tkMinusEq, tkStarEq, tkSlashEq]) then
    begin
      k := FLex.Peek().Kind;
      FLex.Advance();  // name
      FLex.Advance();  // compound op
      EmitLoadVar(t.StrVal, t.Line);
      ParseExpr();
      if not FFailed then
      begin
        FProg.Emit(CompoundOp(k), 0, 0, t.Line);
        EmitStoreVar(t.StrVal, t.Line);
      end;
      Exit;
    end;
  end;
  { EXPRESSION STATEMENT -- AND IT MUST DO SOMETHING, which until now none had to.

    `err_clear` -- the registered name with the parentheses left off -- was a
    complete, legal statement: ParseExpr read the word as a variable, opLoadVar
    pushed the global's default value, the opPop below threw it away, and the
    program ran to exit 0 having called nothing and reported nothing. The error
    library's own clear was the measured instance; every one of the 1141
    script-reachable registered names behaves the same way written bare, and the
    124 zero-arity ones are the subset where the bare word looks exactly like a
    correct call. This is not a hypothetical beginner's mistake: this project's
    own tests/suite/53_bounds.bas wrote `randomize`, and the generator went
    unseeded for five days while the test it was guarding reported success.

    The compiler cannot answer this by NAME. It never sees the registry -- opCall
    carries the name as a constant and the lookup happens in the VM -- and that
    absence is the whole reason a bare name compiled. So it answers the question
    it can: did the code this expression just emitted contain anything that
    reaches past the expression stack? opCall is the opcode that matters.
    opInputChars and opFileChars stand with it because INPUT$ advances a console
    or file cursor, which is an effect even when its characters are discarded.
    Everything else ParseExpr can emit -- loads, constants, arithmetic,
    comparisons, and/or/not, eof/lof/loc -- is a pure read, so a statement built
    only from those computes a value and drops it.

    That is the judgement OrphanKeyword makes one screen up, applied to the class
    a stranded block word is one instance of: a statement that cannot have an
    effect is a line that lost the rest of itself. It is a REFUSAL, so its cost
    was measured the other way round -- no .bas file in this tree and no basic
    block in the documentation holds an expression statement that is not this
    defect.

    AND ONLY WHEN THE STATEMENT ENDS HERE, which is OrphanKeyword's restriction
    for OrphanKeyword's reason. When something else follows, the expression is
    not the whole mistake and the caller already refuses the line: `local v` on a
    line of its own is `expected end of line`, and answering it with "a call needs
    parentheses: local()" would send the author to a worse place than silence did.
    So the follower decides -- end of line, end of input, a ':' separator, or one
    of the ELEVEN BLOCK TERMINATORS, which ParseBlockUntil accepts with no
    separator in front of them and which therefore end a statement as surely as a
    newline does. Not all fifteen of OrphanKeyword's words: `then`, `to`, `step`
    and `local` end nothing, and taking them cost `local step` the very message
    the restriction exists to protect, which is why ATerminator is a fact carried
    by the word list rather than a second list kept here.

    FIVE SENTENCES, because one of them cannot be true of five mistakes, and two
    of these replaced advice that was WRONG rather than merely absent.
      - the word is one of OrphanKeyword's fifteen: its own sentence, which is
        already written. `local` is not a function parentheses would rescue.
      - `name:` is the LABEL syntax written where labels are not read. The label
        reader in Compile is at program level only, so one inside a block was
        never recorded, and what the compiler used to say came from the far end
        of the program -- `undefined label name`, which was TRUE. Answering that
        with "a call needs parentheses" names a function that does not exist.
      - a bare name: the call missing its parentheses, the defect this is for.
        The name MAY genuinely be a variable -- `x next`, a read stranded before
        a terminator, is told "a call needs parentheses: x()" for an `x()` that
        need not exist. The compiler cannot tell: it has no registry, and for a
        global it has no "was this ever assigned" either. It is left saying the
        likelier thing because the cost of being wrong was measured and is one
        step: following the advice answers `no function x:` naming that same
        line, not a program that runs wrong. The one sub-case where the compiler
        DOES know -- opLoadLocal, a declared local or a parameter, which can
        never be a call -- is deliberately not split out, because the note's own
        shape is a GLOBAL and a branch that fixed only locals would leave the
        class it belongs to reading exactly as covered.
      - a bare integer: the classic-BASIC `if x = 1 then 42`, in a language that
        really does label lines with numbers, so say how a jump is spelled here.
      - anything else: it computes a value and drops it. The sentence names the
        test that was actually run -- "no call in it" -- because an indexed read
        and a JSON literal drop a value too and are ACCEPTED, having called
        something on the way, and a wider claim would be a rule the code does
        not enforce. A bare CONST name lands here rather than in the name arm
        above, because `const K = 5` folds K to opPushConst and the name arms all
        test for a single LOAD. That is the right answer and not an oversight:
        widening them to opPushConst would tell the author to write `K()`, and a
        const is not a function either.

    WHAT THIS DOES NOT REACH, said out loud so the next reader does not have to
    re-derive it, and WIDER THAN A LINE'S START: at PROGRAM LEVEL, `name :` is
    consumed by that same label reader before any statement is parsed -- and
    Compile's loop re-runs that reader wherever a statement may begin, not only
    after a newline: after a ':' separator, after a numeric label, and after
    another label as well, so `randomize : x = rnd(10)`,
    `y = 1 : randomize : z = 2`, `10 randomize : x = 1` and
    `head: randomize : x = 1` all compile with nothing called. A generated sweep of
    the twelve program-level prefixes -- a numeric label or not, times a named
    label or not, times nought, one or two statements already closed by a ':' --
    found all twelve silent, and every block body refused, the eight block forms
    swept the same way. That is the label syntax working, not this check
    leaking, and closing it would mean refusing a label nothing jumps to. See the
    note over the label reader in Compile, and docs/language-reference.md.

    AND IT DOES NOT REACH THE SAME MISTAKE ONE TOKEN TO THE RIGHT, which is the
    larger half of what survives and is easy to read past, because everything
    above is about a STATEMENT. `v = err_clear` and `p$ = date$` are assignments,
    so they are not this check's business at all: p$ is quietly set to the empty
    string a global nobody assigned carries, where `date$()` answers the date.
    Measured over the whole registry rather than argued -- all 109 zero-arity
    registered names in this tree are refused written bare as a statement, and
    all 109 compile silently on an assignment's right-hand side, which for a
    value-returning name like `date$`, `time$`, `rnd` or `keypressed` is the
    likelier place to write it in the first place.

    That half is not closable the way this one was. Here the question had an
    answer -- a statement that emits no call cannot do anything, whatever the
    name means -- and there it does not: the value IS used, the statement DOES
    something, and `v = date$` and `v = mycounter` are the same two tokens to a
    compiler that never sees the registry. The one signal that would separate
    them is a global that is READ and never WRITTEN anywhere in the program.
    VarIndex cannot answer that -- it creates the slot for either use and records
    which nowhere -- but Compile could, since it sees the whole program before it
    returns. It is not done here because it is a DIFFERENT diagnostic: it fires on
    a mistyped variable name just as loudly, it says nothing about parentheses,
    and its false-positive surface has not been measured. Naming it is the point;
    choosing it is another piece of work. Pinned in tests/probe_limits.lpr and
    asserted at runtime in tests/suite/19_language_contract.bas, so the limit is
    measured rather than promised. }
  if (t.Kind = tkLParen) and FieldAfterParens(0) then
  begin
    FLex.Advance();
    ParseExpr();
    Expect(tkRParen, '")"');
    if not FFailed then ParseFieldStatement(t.Line);
    Exit;
  end;
  exprStart := FProg.Count;
  ParseExpr();
  if FFailed then Exit;
  acts := False;
  for i := exprStart to FProg.Count - 1 do
    if FProg.Instr(i).Op in [opCall, opInputChars, opFileChars] then
    begin
      acts := True;
      Break;
    end;
  k := FLex.Cur().Kind;
  cterm := False;
  if (not acts) and
     ((k = tkEOL) or (k = tkEOF) or (k = tkColon) or
      ((k = tkIdent) and OrphanKeyword(FLex.Cur().StrVal, cname, cterm) and
       cterm)) then
  begin
    { WHICH MISTAKE IT IS, most specific first. The three shapes with a remedy
      worth spelling out are each exactly ONE instruction -- a single load, or a
      single constant -- because anything longer is a computation to rethink
      rather than to punctuate, and the last arm says the true thing about those. }
    if (t.Kind = tkIdent) and (FProg.Count - exprStart = 1) and
       (FProg.Instr(exprStart).Op in [opLoadVar, opLoadLocal]) and
       OrphanKeyword(t.StrVal, cname, cterm) then
      { THE WORD ITSELF IS ONE OF THE FIFTEEN. It reached here rather than the
        check at the top of this routine by exactly one route -- a block
        terminator followed it with no separator, as in `local next` -- and its
        own sentence is the true one either way: `local` is not a function that
        parentheses would rescue. (cterm is scratch here; the follower question
        it answers was settled by the test above.) }
      Fail(cname, t.Line)
    else if (t.Kind = tkIdent) and (k = tkColon) and (FProg.Count - exprStart = 1) and
       (FProg.Instr(exprStart).Op in [opLoadVar, opLoadLocal]) and
       (not IsReservedWord(t.StrVal)) and
       ((FLex.Peek().Kind = tkEOL) or (FLex.Peek().Kind = tkEOF)) then
      { `name:` with nothing after the colon is the label syntax -- the exact
        shape Compile reads as a label at program level. Reaching here means it
        was written somewhere Compile never looks, so it was never recorded. }
      Fail('''' + t.StrVal + ':'' is a label, and a label belongs to the ' +
           'program -- one written inside a block is never recorded, so no ' +
           '''goto'' can reach it', t.Line)
    else if (t.Kind = tkIdent) and (FProg.Count - exprStart = 1) and
       (FProg.Instr(exprStart).Op in [opLoadVar, opLoadLocal]) then
      Fail('''' + t.StrVal + ''' on its own does nothing -- a call needs ' +
           'parentheses: ' + t.StrVal + '()', t.Line)
    else if (t.Kind = tkInt) and (FProg.Count - exprStart = 1) then
      { `if x = 1 then 42` in the dialects that had it. Here a number is a label
        only at program level, and the jump is spelled out. }
      Fail('''' + IntToStr(t.IntVal) + ''' on its own is not a statement -- a ' +
           'number labels a line only at program level, and a jump is written ' +
           'out: goto ' + IntToStr(t.IntVal), t.Line)
    else
      { Not "it does nothing": an indexed read and a JSON literal discard a value
        too and are ACCEPTED, because they call something on the way. Say what
        was actually looked for. }
      Fail('this statement has no call in it, so it computes a value and ' +
           'discards it', t.Line);
    Exit;
  end;
  FProg.Emit(opPop, 0, 0, t.Line);
end;

destructor TPhosphorCompiler.Destroy;
begin
  FVarIdx.Free;
  FLocalIdx.Free;
  FSubIdx.Free;
  FMakerIdx.Free;
  FLabelIdx.Free;
  inherited Destroy();
end;

function TPhosphorCompiler.Compile(const ASource: String; out AProg: TProgram): Boolean;
begin
  FFailed := False; FErr := ''; FErrLine := 0;
  { The two facts ABOUT the failure are cleared with it, for the reason the line
    below gives about depth: a reused compiler must not inherit them either. They
    were not, and a second Compile that SUCCEEDED left both standing -- so a host
    holding one compiler and asking ErrorUnterminatedBlock after a clean compile
    was answered about whatever failed before it. TPhosphorEngine makes a fresh
    compiler per call and never saw it; the class is public and the next embedder
    might not. }
  FErrAtEof := False; FErrUnterminated := False;
  FParseDone := False;
  FVarCount := 0; FHidden := 0; FLoopDepth := 0;
  // The two nesting counters are balanced by try/finally on every path, failures
  // included, so they are already 0 here -- set outright anyway, because a reused
  // compiler must not inherit a depth from the program before it.
  FExprDepth := 0; FStmtDepth := 0; FStmtTarget := ''; FStmtTargetRaw := ''; FInlineLine := 0;
  FLabelCount := 0; FGotoCount := 0; FBool := False;
  FInFunction := False; FInSub := False; FLocalCount := 0; FRetType := vtNumber;
  FConstCount := 0; FConstGlobal := 0; FReadySlots := MaxInt;
  FRoutineConsts := nil; FRoutines := nil;
  FEntryFiles := 0; FWatching := False;
  FFiles := nil; FFileKeys := nil;
  FTypes := nil; FFieldLine := nil;
  // Created on the first Compile and cleared on every one: a reused compiler
  // must not find the last program's names, which the counts above reset.
  if FVarIdx = nil then FVarIdx := TNameIndex.Create();
  if FLocalIdx = nil then FLocalIdx := TNameIndex.Create();
  if FSubIdx = nil then FSubIdx := TNameIndex.Create();
  if FMakerIdx = nil then FMakerIdx := TNameIndex.Create();
  if FLabelIdx = nil then FLabelIdx := TNameIndex.Create();
  FVarIdx.Clear(); FLocalIdx.Clear(); FLabelIdx.Clear(); FSubIdx.Clear(); FMakerIdx.Clear();
  FProg := TProgram.Create();
  FLex := TLexer.Create(ASource);
  try
    if not FLex.Ok() then
    begin
      Fail(FLex.ErrorMessage, FLex.ErrorLine);
      { A LEXICAL error is never "the input has not finished yet". A character
        that cannot start a token, an unknown escape, an unterminated string --
        no continuation line repairs any of them (a newline is what ENDS a string
        literal, so more of them cannot close one). Fail infers the flag from the
        current token, and for a failure at the very first character there is no
        token at all: the lexer answers a synthesised tkEOF, which reads as "the
        input ran out" and would have made the REPL sit waiting for a
        continuation that can never come. Say it outright instead of inferring
        it. For every other lexical error the inference already produced False,
        so this only settles the case it could not see. }
      FErrAtEof := False;
    end;
    while not FFailed do
    begin
      if FLex.Cur().Kind = tkEOF then
      begin
        if FLex.AtEnd() then Break;
        FLex.Advance();                // the end of an included file
        Continue;
      end;
      // a line break, or an EMPTY statement -- a ':' where a statement may
      // begin, as in `x = 1 : : y = 2` or a line that opens with ':' (n14)
      if FLex.Cur().Kind in [tkEOL, tkColon] then begin FLex.Advance(); Continue; end;
      // a leading line number is a label
      if FLex.Cur().Kind = tkInt then
      begin
        RecordLabel(IntToStr(FLex.Cur().IntVal), FProg.Count, FLex.Cur().Line);
        FLex.Advance();
        // `10 : println` -- the ':' is left for the top of the loop, which
        // reads it as the empty statement it is (n14)
        if FLex.Cur().Kind in [tkEOL, tkEOF, tkColon] then Continue;
      end;
      // a leading `name:` is a named label. An identifier alone is never a
      // statement, so `ident :' at the start of one can only be a label --
      // except a keyword, which may be a statement with a ':' separator after.
      //
      // THE LABEL READING WINS, AND IT COSTS SOMETHING. Since the expression
      // statement began refusing a bare name, "an identifier alone is never a
      // statement" is enforced rather than merely asserted -- but it also means
      // this test is where a call with its parentheses left off still goes
      // quiet: `randomize : x = rnd(10)` is a label called `randomize` followed
      // by a statement, and it compiles, exactly as `retry : println "x"` must.
      // The two are the same three tokens and the compiler has no registry to
      // tell them apart by name.
      //
      // AND THIS LOOP RUNS THE TEST IN MORE PLACES THAN A LINE'S START, which
      // is the thing to carry away from here, because the obvious reading of
      // "a LEADING `name:`" above is narrower than the code. `Continue` after a
      // label, and the ':' advance at the foot of the loop, both come back to
      // this line -- so the reader fires wherever a statement may begin at
      // program level: a line's start, after a ':' separator, after a numeric
      // label, after another label. `y = 1 : randomize : z = 2`,
      // `10 randomize : x = 1` and `head: randomize : x = 1` are labels for the
      // same reason the first example is, and are silent in the same way. All
      // four positions are asserted at RUNTIME in 19_language_contract, each
      // with its own function, since a label name is defined once.
      // Twelve generated program-level
      // prefixes were measured by RUNNING them and reading err(), not by
      // compiling them: twelve silent, while every one of the eight block forms
      // refused. If that sentence is ever narrowed again, the runtime pins in
      // tests/suite/19_language_contract.bas are what will catch it.
      //
      // THE SAME CLASS WAS MET ONCE BEFORE AND CLOSED THE ONLY WAY IT CAN BE:
      // `close : rem done` became a label called close and the file was never
      // closed, and the fix was to put `close` in IsReservedWord above -- a word
      // that can BEGIN a statement is not a label name. That door is shut for
      // every keyword. It cannot be shut for a registered function, because the
      // compiler never sees the registry; `randomize` is not a word this unit
      // knows.
      //
      // The one signal that would separate them is a label no `goto` ever names,
      // and it was measured rather than guessed: 284 label definitions across
      // the 147 .bas files here, and the only ones nothing jumps to are the six
      // lines 19_language_contract adds to demonstrate this very limit -- so
      // such a rule would break no program already written here. It is still the wrong
      // rule, and that is a judgement, not a measurement shortfall. A label
      // whose jump has not been written yet is a legitimate program, and the
      // message it would produce -- "nothing jumps here" -- describes the label,
      // not the missing parentheses, so it would answer the wrong question for
      // the mistake it was meant to catch. The label wins, deliberately; the
      // limit is written down in docs/language-reference.md and pinned by
      // tests/suite/19_language_contract.bas rather than left to be re-derived.
      if (FLex.Cur().Kind = tkIdent) and (FLex.Peek().Kind = tkColon) and
         (not IsReservedWord(FLex.Cur().StrVal)) then
      begin
        RecordLabel(FLex.Cur().StrVal, FProg.Count, FLex.Cur().Line);
        FLex.Advance();   // name
        FLex.Advance();   // ':'
        Continue;
      end;
      if (FLex.Cur().Kind = tkIdent) and (FLex.Cur().StrVal = 'include') and
         (FLex.Peek().Kind = tkString) then
      begin
        ParseInclude();
        Continue;
      end;
      if (FWatchName <> '') and (not FWatching) and IsKeyword(FWatchName) then BeginWatch();
      if TypeAhead() then ParseType()
      else
      ParseStatement();
      if FFailed then Break;
      if FLex.Cur().Kind = tkColon then
        FLex.Advance()                                     // ':' separates statements on a line
      else if (FLex.Cur().Kind <> tkEOL) and (FLex.Cur().Kind <> tkEOF) then
        Fail('expected end of line', FLex.Cur().Line)
      else if FLex.Cur().Kind = tkEOL then
        FLex.Advance();
    end;
    { THE PARSER IS DONE WITH THE INPUT HERE, and what follows are the checks that
      need the whole program. They run with the lexer parked on the tkEOF the loop
      above stopped at, so without this line every one of them would be recorded as
      a failure at the end of the input -- which is what "read another line" is
      inferred from. ResolveGotos is the only one today; the flag is set here, once,
      rather than inside it, so a second whole-program check added beside it is
      covered by having been written in the right place. }
    FParseDone := True;
    if not FFailed then ResolveGotos();
    if not FFailed then CheckSubsAnswerNothing();
    if not FFailed then CheckTypes();
    if not FFailed then CheckEndless();
    if not FFailed then CheckRoutineConsts();
    if not FFailed then FProg.SealRecords();
  finally
    FLex.Free;
  end;
  if FFailed then
  begin
    FProg.Free; AProg := nil; Result := False;
  end
  else
  begin
    { The names go with the types through ONE door, so the two tables and the count
      cannot be filled to different lengths and a later writer cannot fill one and
      forget the other: TProgram's name table is private and SetGlobalTable is the
      only way into it. The compiler had these names all along and dropped them
      here; an embedder dumping globals after a run, and every `variables` request a
      debugger will ever make, need exactly this. They are NOT serialized -- see
      PhosphorBytecode -- so nothing about the .pbc format changes.

      Both arrays are trimmed first: they grow by doubling (VarIndex), so their
      length is a capacity and the tail past FVarCount is unwritten. Compile is
      finished with them at this point. }
    SetLength(FVarTypes, FVarCount);
    SetLength(FVarNames, FVarCount);
    SetLength(FVarSpellings, FVarCount);
    FProg.SetGlobalTable(FVarTypes, FVarNames, FVarSpellings);
    AProg := FProg; Result := True;
  end;
end;

end.
