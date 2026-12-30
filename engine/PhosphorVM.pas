{******************************************************************************
  Phosphor BASIC -- the stack VM

  MIT License. Copyright (c) 2026 Andre Murta.

  Executes a TProgram over a stack of TValue. Calls are resolved from the actual
  runtime kinds of their arguments through the registry (int% widens to an 'n'
  slot, an exact '%' slot is preferred). Arithmetic and call errors are RETURNED
  as engine error state, never raised. All output leaves through OnOutput.
******************************************************************************}
unit PhosphorVM;

{$mode objfpc}{$H+}{$J-}
{$codepage UTF8}

interface

uses
  SysUtils, Classes, Math, PhosphorValue, PhosphorErrors, PhosphorOpcodes, PhosphorRegistry,
  PhosphorFast, PhosphorNameIndex, PhosphorFiles, PhosphorRecords,
  { FOR ONE CALL, AND IT IS THE SECOND WALL CLOCK. The VM does not ask the budget
    for anything -- RULE 1 is asked at the library seam, two units away, which is
    why this unit is not otherwise here. What it does need is BudgetParked: the
    debug seam may block, and giving the parked time back to FStartTick alone
    leaves the budget's own clock running. See DebugPoll. }
  PhosphorBudget,
  PhosphorSandbox,
  PhosphorHandles;   // OwnedHandleCount, for the MaxHandles ceiling (ledger m3)

{ IS THIS EXCEPTION EVIDENCE THAT MEMORY IS ALREADY DAMAGED?

  Read from the RTL rather than assumed, because the hierarchy is a trap. FPC
  3.2.2 makes EExternal the root of the OS/hardware family in
  rtl/objpas/sysutils/sysutilh.inc:130 -- and EIntError and EMathError
  DESCEND FROM IT (:142, :149). So "is EExternal" alone calls a division by zero
  a state fault. The two math families are subtracted for that reason.

  What remains under EExternal is the real list: EAccessViolation (and EBusError
  under it), EStackOverflow, EPrivilege, EControlC, EExternalException. Added by
  name from the other side of the tree: EInvalidPointer, a corrupt heap, which is
  EHeapMemoryError and not EExternal at all.

  EOutOfMemory is DELIBERATELY NOT HERE, though it is its sibling under
  EHeapMemoryError: an allocation that fails has failed cleanly and nothing was
  written. A script that catches it and asks for less is behaving correctly, so
  it stays an ordinary catchable error. }
function IsStateFault(E: Exception): Boolean;

const
  { Classic file-I/O channel numbers run 1..MaxChannel (#0 is not used). The cap
    keeps the channel table a fixed, cheap array; classic BASICs cap far lower. }
  MaxChannel = 255;
  { Bytes pulled from disk per window refill on a streamed read. }
  ChanChunk = 65536;
  { How deeply a callback may re-enter the interpreter. CallUserFunc (callfunc, a
    GUI event, an `on error call` handler) re-enters ExecFrom with a NATIVE call, so
    each level costs process stack rather than heap. Ordinary BASIC recursion is a
    jump inside one interpreter loop and is NOT bounded by this. }
  MaxCallDepth = 256;
  { How many TValue slots the expression stack may ever hold. The stack doubles on
    demand and nothing shrank it, so how big it got was a value the PROGRAM chose:
    a .pbc that runs `DUPN n` in a loop adds n slots a pass, for ever.

    AND THE END OF THAT IS NOT AN EXCEPTION. The obvious assumption is that
    SetLength eventually raises EOutOfMemory and the only complaint is that it
    raises it in the dispatch loop, outside every try/except the VM has, so it
    reaches the host as "unhandled". Measured on 2026-09-06, it does not: asked for
    96 GB, SetLength COMMITTED it -- the process was watched holding 101,573,304 KB
    -- and the machine paged itself to a standstill until it was killed by hand. A
    script cannot be allowed to do that to the box its host runs on.

    The ceiling is deliberately far above anything a program can mean. A TValue is
    48 bytes, so this is 48 MB of pure operand stack; the deepest expression the
    parser will accept costs a few dozen slots, and the widest thing the compiler
    emits -- `a@[i,i,...] += 1`, which pushes the handle and every subscript and
    then DUPNs the lot -- needs two slots per subscript, so it takes a source line
    with more than half a million commas to reach it. THAT IS WRITEABLE, and it
    was written: a generated line of 1 200 000 subscripts crosses the ceiling and
    is refused cleanly at a 199 MB peak (measured 2026-09-06). The claim this
    comment used to make -- that such a line was beyond reach -- was wrong, and
    the ceiling is load-bearing rather than theoretical. Crossing it is a FATAL
    peLimit, like the step and output budgets and for the same reason: a ceiling a
    script could catch is a ceiling a script can sit on top of. }
  MaxStackDepth = 1048576;
  { How deeply GOSUB may nest. THE SAME UNBOUNDED DOUBLING AS THE VALUE STACK, and
    a far shorter program reaches it -- `1000 gosub 1000` is three lines of plain
    BASIC with no crafted bytecode, no operand and no arithmetic. Measured against
    the build that bounded only the value stack: 260 MB at 0,5 s, 516 MB at 1,0 s,
    1543 MB at 1,3 s and still doubling when the harness killed it, while the same
    loop written with `goto` sits at 2,7 MB for ever. FCallStack holds one Integer
    per level, so this ceiling is 4 MB; the deepest GOSUB nest the suite pins is
    20 000, and this is fifty times that. }
  MaxGosubDepth = 1048576;
  { How deeply BASIC RECURSION may nest, and how many local slots those activation
    frames may hold between them.

    opCall is a jump inside one interpreter loop -- that is exactly why MaxCallDepth
    does NOT bound it (see the note there) -- so an ordinary recursive function that
    never returns grows FFrames with the same unbounded doubling GOSUB had:

        function f(n)
          return f(n + 1)
        endfunction
        println f(1)

    measured at 1020 MB in 3,3 s and still climbing.

    TWO CEILINGS, BECAUSE ONE NUMBER CANNOT PRICE A FRAME. A frame costs a fixed
    ~157 bytes plus 48 bytes per local slot (measured: 100 000 frames of a
    one-parameter function peak at 15,7 MB, of a 200-local function at 937,7 MB).
    Bounding the DEPTH alone would let a wide function buy gigabytes at a depth the
    ceiling calls acceptable; bounding the SLOTS alone would let a one-slot function
    run to millions of frames. So BOTH are bounded, independently, at the push:
    MaxFrameDepth frames, and MaxFrameSlots local slots held by them together
    (TPhosphorVM.FFrameSlots). Neither ceiling is derived from the program.

    A DERIVED CEILING WAS TRIED FIRST AND REFUSED ORDINARY CODE. Round two enforced
    `min(MaxFrameDepth, MaxFrameSlots div <widest local table in the PROGRAM>)`, a
    product that is only tight when the widest function is the one on the stack.
    When it is not, it is too strict by widest/actual -- 10 000x on the programs
    below -- and the memory it declines to spend is zero. Three things compounded:
    the widest table is a property of the whole program, it counts a function that
    NEED NEVER BE CALLED, and the width can arise silently, because every `for`
    loop inside a function allocates a hidden local slot (__forN, see
    PhosphorCompiler's ParseFor). Measured (2026-09-07): 5 242 slots anywhere in
    the file put the ceiling at exactly 200, the depth this suite pins as
    legitimate, so an UNCALLED function with 6 000 `for` loops refused an unrelated
    depth-200 recursion at 174 frames, and 20 000 `for` loops refused a plain
    NON-RECURSIVE chain f1->f2->...->f60 of sixty distinct one-parameter functions.
    Counting the slots costs one subtraction and one add per call and answers the
    question the ceiling is actually asking.

    THE COUNT IS OVER THE FRAMES THE ARRAY HOLDS, NOT THE LIVE PREFIX, and that
    difference is the whole reason it is a memory bound. A returned frame keeps its
    Locals array until some later call lands on the same index, so a wide call made
    one level SHALLOWER each time strands a wide array at every index it used and
    is never charged for one of them:

        for i = 300 to 1 step -1 : x = down(i) : next   ' down(i) recurses i deep,
                                                       ' calls wide(), returns

    with 100 000 locals in wide() never has more than ~100 300 slots LIVE -- a
    tenth of the budget -- and holds 1 378,7 MB when it finishes (measured on the
    build with no ceiling at all). Charging what is held refuses it after ten
    iterations; charging only the live prefix would let it run.

    Crossing either ceiling is a FATAL peLimit, for the reason given at
    MaxStackDepth. }
  { HOW MANY BYTES MAY BE ADDED BEFORE THE HEAP IS ASKED ABOUT AGAIN.
    GetFPCHeapStatus is about 39 ns and a short concatenation about 3, so an
    unconditional query would be a tax on every string-building script to catch a
    ceiling only large allocations can cross. But a THRESHOLD alone was not
    enough: 700 concatenations of 64000 bytes each -- every one under the
    threshold -- reached 43 MB under a 4 MB ceiling and finished before the
    step-loop check ever looked, because that fires only every 4096 steps.

    So the growth ACCUMULATES: one add and one compare per concatenation, and the
    heap is asked once per 64 KB added rather than once per concatenation. The
    overshoot is then bounded by 64 KB plus whatever single allocation is in
    flight, instead of by 4095 times the threshold. }
  MemCheckFrom = 65536;
  MaxFrameDepth = 262144;
  MaxFrameSlots = 1048576;

type
  { One activation of a user function: its local frame (parameters first, then
    declared locals), the function it belongs to, and where to resume.

    CallerStmt* is the CALLER's statement boundary, put here by the call and taken
    back by the return. Without it the "current statement" kept pointing into a
    function that had already returned: `x = f(1) / 0` faults in the CALLER, but
    the last boundary passed was the one inside f, so ON ERROR remembered a resume
    point in a frame that no longer existed and `resume next` continued inside the
    dead body -- silently running nothing at all in the caller. (2026-09-06.) }
  TCallFrame = record
    Locals: array of TValue;
    FuncIndex: Integer;
    ReturnAddr: Integer;
    CallerStmtPC, CallerStmtSP, CallerStmtFrameSP: Integer;
  end;

  { WHAT ONE opCall INSTRUCTION RESOLVED TO, so that a call in a loop looks its
    callee up once. Indexed by pc. Good while Stamp equals the VM's FSiteStamp,
    which moves when the program or the registry changes: see UseProgram and Site. }
  TCallSite = record
    Stamp: LongWord;
    UserFunc: Integer;       // a UserFuncs index, or -1 for a library function
    KindsKnown: Boolean;     // Kinds and Res below are filled
    Kinds: QWord;            // the argument kinds Res was resolved for, packed
    Res: TResolvedFunc;
  end;
  PCallSite = ^TCallSite;

  { An open file channel for classic I/O (OPEN ... AS #n).

    Every mode keeps its TFileStream open, so a channel is a live view of the file,
    not a snapshot, and a file far larger than RAM can be read. INPUT and BINARY
    read through a sliding WINDOW: Buf holds only the bytes read ahead and not yet
    consumed (Pos is the 1-based cursor into it, BufStart the file offset of Buf[1]),
    so the logical file cursor is BufStart + Pos - 1 and memory is bounded by the
    read chunk and about twice the longest line (the window grows geometrically,
    see ChanMore) -- never by the file size.

    BINARY is read/write and positionable: SEEK moves the cursor, INPUT$ reads at it
    and PRINT # overwrites at it. OUTPUT/APPEND stay write-only and append-only. }
  TChannelMode = (cmInput, cmOutput, cmAppend, cmBinary);
  TFileChannel = record
    Open: Boolean;
    Mode: TChannelMode;
    Stream: TStream;
    Buf: RawByteString;    // INPUT/BINARY: the read-ahead window, byte-exact
    Pos: Integer;          // 1-based cursor into Buf
    BufStart: Int64;       // file offset of Buf[1]
  end;

  { WHAT THE STEPPER IS WAITING FOR. Private to this unit deliberately: a host
    speaks in TPhosphorDebugAction, which is what it ASKS for, and this is what
    the VM is doing about it. The two are not the same list -- daStop is an
    action with no mode, and dmRun is the mode three different actions can leave
    behind -- so mapping one onto the other and calling it a saving would make
    the arrival of a fifth action a change to the state machine.

      dmRun       nothing pending; only the armed lines and the interrupt stop.
      dmStepInto  stop at the next boundary that is not where the step began.
      dmStepOver  the same, but never inside a call the step began outside of.
      dmStepOut   stop only once the frame stack is strictly shallower.

    All three step modes are answered by comparisons against a captured (depth,
    line) pair rather than by an equality against a depth that has to be hit
    exactly. That is on purpose and it is what makes them survive an ON ERROR
    unwind: the frame pointer can drop three levels between two boundaries with
    no boundary in between, and a `<` still fires at the next one where an `=`
    would have been stepped straight over. }
  TDbgStepMode = (dmRun, dmStepInto, dmStepOver, dmStepOut);

  TPhosphorVM = class
  private
    FStack: array of TValue;
    FSP: Integer;    // points one past the top
    // Set by Push when the value stack would have to grow past MaxStackDepth. Push
    // has no way to report -- it is a procedure called from twenty places, several
    // of them inside the error machinery itself -- so it refuses the growth, drops
    // the value, and raises the flag; the dispatch loop turns it into a fatal
    // peLimit at the very next instruction boundary, before anything else runs.
    FStackLimit: Boolean;
    { THE ONE TEST AN INSTRUCTION PAYS for the stack ceiling and the profiler both:
      set while either has something to do. A test of its own for the profiler made
      every ordinary run 4% slower (2026-12-28). }
    FEveryStep: Boolean;
    FSites: array of TCallSite;
    FSiteStamp: LongWord;
    FSiteRegRev: LongWord;
    FVars: array of TValue;
    FCallStack: array of Integer;   // GOSUB return addresses
    FCSP: Integer;
    FFrames: array of TCallFrame;   // user-function activation frames
    FFrameSP: Integer;
    // Sum of Length(FFrames[i].Locals) over the WHOLE array, live frames and
    // returned ones alike -- the local slots this VM is actually holding, which is
    // what MaxFrameSlots bounds. It is maintained at the three places that change
    // one of those lengths (the two frame pushes and RestoreOverlap) and nowhere
    // else: it does not depend on FFrameSP, so the paths that move the frame
    // POINTER wholesale -- a fault dropping to the handler's level, a resume
    // climbing back, CallUserFunc restoring the level it borrowed -- cannot put it
    // out of step with the array. See MaxFrameDepth.
    FFrameSlots: Integer;
    FDataPtr: Integer;              // READ position in the DATA pool
    FProg: TProgram;                // the running program (reachable during a call)
    // ON ERROR state. FErrHandler is the handler pc, or -1 when none is installed.
    // opStmt keeps FStmt* pointing at the current clean statement boundary; on a
    // caught error those are copied to FErrStmt* (the resume point) before the
    // handler runs and moves FStmt* on. FInHandler blocks re-entry until a resume.
    FErrHandler: Integer;
    FErrHandlerSP, FErrHandlerFrameSP: Integer;
    FErrHandlerMode: Integer;    // 0 = goto a label, 1 = call a function
    FErrHandlerFuncIdx: Integer; // const-pool index of the function name (call mode)
    // The source line of the `on error` statement that INSTALLED the handler --
    // the only line a diagnostic can name when the handler pc has no instruction
    // to read a line from, which is what `h:` as the last line of the file
    // produces (a pc of exactly FProg.Count; the install accepts it at :2509).
    // See the abandoned-activation diagnostic at the end of ExecFrom.
    FErrHandlerLine: Integer;
    FInHandler: Boolean;
    FErrCode: Integer;              // last caught error: code / message / line
    FErrMsg: String;
    FErrLine: Integer;
    FErrStmtPC, FErrStmtSP, FErrStmtFrameSP: Integer; // the failing statement, for resume
    { WHICH FAULT THE FErrStmt*/FErrSave* FIELDS ARE CURRENTLY ABOUT. One number,
      bumped every time a handler takes a fault. The fields above are a SINGLE
      slot: a second fault overwrites them, so "is this resume putting back the
      frames that fault took aside" is not a question any of their VALUES can
      answer -- two different faults can carry the same depths. The counter can.
      It is what the abandoned-activation check at the end of ExecFrom compares
      to decide whether a resume settles the abandonment it recorded. }
    FFaultSeq: Int64;
    // THE OVERLAP. A handler runs at the level it was INSTALLED at, but `resume`
    // returns to the level the failing STATEMENT ran at, and the second is deeper
    // whenever the fault happened inside a call made mid-expression. Everything
    // between the two -- the caller's half-evaluated operands, and every activation
    // frame down to the faulting one -- is still needed by the pending resume and
    // was sitting in exactly the slots the handler then wrote into. It is copied
    // aside on the fault and put back on the resume.
    FErrSaveStack: array of TValue;
    FErrSaveFrames: array of TCallFrame;
    FErrSaveValid: Boolean;
    // END must end the PROGRAM. Inside a re-entrant call (callfunc, a GUI event, an
    // `on error call` handler) opHalt only left that activation, and its caller read
    // the exit as an ordinary return.
    FHalted: Boolean;
    { AND WHO SAID SO, because two different things set the flag above and only
      one of them is a top level that finished. `end` on the last line of a
      prepared script is the documented idiom and EndOfTopLevel clears it; a
      debugger's daStop is a host saying TERMINATE in the middle of the run, and
      clearing that would hand the host a session it can call into whose top
      level never ran. Cleared beside FHalted at both per-run resets. }
    FHaltedByDebug: Boolean;
    // Re-entrant depth. Ordinary recursion is a jump within one interpreter loop and
    // costs heap; CallUserFunc re-enters ExecFrom with a NATIVE call, so recursion
    // through callfunc costs process stack and used to end in a segfault.
    FCallDepth: Integer;
    { HOW MANY ExecFrom ACTIVATIONS ARE LIVE ON THE PASCAL STACK, and how many
      have ever been entered. Exactly three routines enter one -- Run, RunFrom and
      CallUserFunc -- and all three already hold a try/finally around the call, so
      both cost one increment per ENTRY and nothing at all per instruction or per
      ordinary BASIC call (opCall pushes a frame INSIDE the dispatch loop and does
      not re-enter). Measured: a bench that enters once and retires eight million
      statement boundaries cannot tell the two builds apart.

      FExecDepth answers the one question the frame pointer cannot -- whether the
      activation being stepped out of has more BASIC above it or the HOST. See the
      clamp in DebugPoll; a rule written on AStopFrameSP alone detached the
      debugger for the rest of the run on `on error call`, which is an idiom the
      language reference teaches.

      FExecEntries is monotone and exists so DebugPoll can ask, AFTER the fact,
      whether a parked host re-entered the engine -- which it must know before it
      credits the memory the park added. A count that is READ either side of the
      window is the value that acts; a flag set at one door would have to be
      cleared correctly at every other one, and would answer only for the door it
      was written on. }
    FExecDepth: Integer;
    FExecEntries: QWord;
    { WHERE A peLimit CAME FROM, WHICH DECIDES WHETHER IT IS FATAL.

      A ceiling crossed by the VM is fatal: a script must not be able to catch
      the limit it is sitting on. A LIBRARY that refuses a job up front because
      its size is too big is a different event with the same code -- nothing has
      been spent, nothing has been crossed, and a program that catches it and
      does something smaller is behaving correctly.

      Both arrive at opCall's library branch as `e.Code = peLimit`, so the code
      alone cannot tell them apart. This flag can: it is cleared immediately
      before every library dispatch and set only where a NESTED ACTIVATION of
      this VM hit a ceiling (CallUserFunc's own two, and a peLimit carried out of
      the inner ExecFrom). Set means the ceiling was crossed inside; clear means
      a library said no before starting.

      The rule this replaces read `if e.Code = peLimit then fatal`, justified by
      a grep -- "peLimit has nine producers and none is in any library" -- that
      was TRUE WHEN IT WAS RUN and false one patch later, when the budget lane
      gave the libraries their own refusals. Both patches were verified in
      isolation and only their integration could show it: probe_budget went to
      205/2, on the two cases that catch a refusal and continue. }
    FLimitFromInner: Boolean;
    FInnerLimitErr: TPhosphorError;   // the ceiling FLimitFromInner reports
    { CONTAINMENT: does a fault end the RUN, or the PROCESS? See ContainFaults. }
    FContainFaults: Boolean;
    { Set once a state fault has been contained. This VM is not reusable after
      one: the fault unwound Pascal frames the interpreter still believed in, so
      FSP, FFrameSP and every handle the run owned are in whatever state the
      unwinding left them. Running again would be building on that, which is the
      very thing containment exists to avoid -- so a later Run refuses in one
      line instead. The host keeps its process; it does not keep this engine. }
    FFaulted: Boolean;
    // Execution limits (set from the engine before Run; 0 = unlimited). Counters
    // are reset per Run. A limit is FATAL -- it aborts with peLimit and cannot be
    // caught by ON ERROR, so a script cannot escape its own ceiling.
    FSteps: Int64;
    { Profiling, by instruction; empty unless Profiling was set for this run. }
    FProfSteps: array of Int64;
    FProfTicks: array of Int64;
    FProfPC, FProfLine: Integer;     // where the clock was last read
    FProfTick: QWord;
    FOutputBytes: Int64;
    FHeapBase: PtrUInt;     // heap in use when this run began; see MaxMemoryBytes
    FUncharged: Int64;      // bytes added since the heap was last consulted
    FHeapBased: Boolean;    // FHeapBase has been sampled for this session
    { THE HEAP WHEN THE HOST LAST GOT CONTROL BACK. Set when an outermost
      execution (FExecDepth back to 0) ends; read when the next one begins, by
      HostGapCredit, which moves FHeapBase up by whatever grew in between --
      bytes the HOST allocated while no script code ran. FHeapIdle says the mark
      is live. See HostGapCredit for why this is a credit and not a re-base. }
    FHeapIdleMark: PtrUInt;
    FHeapIdle: Boolean;
    FStartTick: QWord;
    // Debug tracing, set by the TRACE statement (opTrace). BREAKPOINT reports the
    // frame through OnBreakpoint only while this is on; off, it is a pure no-op.
    FTrace: Boolean;
    { THE STEPPER. Every field here is off by default and costs a program that
      never attaches exactly one Boolean test per statement boundary -- see the
      hook in the opStmt arm, and the numbers in DebugPoll's header.

      FDbgArmed is the ONE field the hot path reads. Everything else is behind it,
      so a detached VM never touches a second cache line for any of this. It is
      written by ArmDebug/DisarmDebug only, from the thread that runs the VM.

      FDbgMode is what the host last asked for, and FDbgDepth/FDbgGosub/FDbgLine/
      FDbgPC are WHERE it was asked -- a frame depth, a GOSUB depth, a source line
      and the pc of the boundary. Those four are ONE value in four fields: a step
      is "get me somewhere that is not where I was", and any of them alone
      describes somewhere else. Saving one without the others is the shape the
      playbook records as "saving a scope counter is not saving the scope", so the
      only thing that writes them is DebugCapture and the only thing that
      invalidates them is DebugRebase.

      FDbgGosub IS THERE BECAUSE GOSUB IS A CALL AND FFrameSP DOES NOT KNOW IT.
      `gosub` pushes a return address on FCallStack and moves FCSP; it pushes no
      activation frame, so a rule written on FFrameSP alone reads the whole
      subroutine body as "the same level as the line that called it". Step over on
      a `gosub` line walked every statement of the subroutine, and step out from
      inside one was measured against a depth the subroutine shares with its
      caller and went silent. The pair (FFrameSP, FCSP) compared lexicographically
      is how deep we are, and it is the pair the three rules use.

      THE PC IS THERE BECAUSE OF LOOPS, and leaving it out is a wrong answer, not
      an economy. On line alone, a loop whose body is one line -- the commonest
      shape there is -- is stepped ONCE: the second iteration's boundary carries
      the same line at the same depth, so "somewhere else" says no and the step
      swallows every remaining iteration. Arriving back at the boundary the step
      was asked AT is a loop, and it stops. It is also what keeps `a = 1 : b = 2`
      one step and not two: those are two boundaries with two different pcs on one
      line, and neither is the one the step began at.

      FDbgLines is the armed line set, ascending and de-duplicated, consulted by
      binary search. The VM is handed the SET rather than asked per boundary, so
      `continue` inside a long session stays a comparison and never a callback;
      the engine still knows nothing about breakpoints -- to it these are only
      lines to consult on.

      FDbgInterrupt is the one field another thread may write, which is why it is
      an Integer and not a Boolean: it is read-and-cleared with
      InterlockedExchange, so the read that consumes it cannot be hoisted out of
      the dispatch loop by an optimiser and cannot race a second setter. FPC 3.2.2
      has no `volatile` and the engine is built -O2, so a plain Boolean field read
      once per statement was a codegen question nobody had measured; one
      interlocked read on the ATTACHED path only removes the question. A detached
      VM never reaches it at all.

      WHAT IT COSTS, since "nothing a host can see" used to stand here unmeasured:
      a build that reads the field plainly first and pays for the lock only when it
      is non-zero comes out 0.00% and -0.37% faster on Windows and -0.60% on both
      shapes on Linux, over the armed-and-never-stopping loop. Refused on that
      number, and the argument is at the read in DebugPoll.

      FDbgInSeam is re-entrancy. A host is entitled to call back INTO the engine
      from the seam -- CallFunction on a stopped frame is the obvious thing to
      want -- and those statements have boundaries of their own. Without this the
      first one would stop again, from inside the stop.

      AND IT HAS EXACTLY ONE WRITER PAIR, WHICH IS THE RULE AND NOT AN
      OBSERVATION. It describes the PASCAL STACK -- "a seam call is live above
      me" -- so the only routine entitled to write it is the one that owns that
      stack frame, and that is DebugPoll: True on the line before the call, False
      in the finally. Two other routines used to clear it "in case", and one of
      them was a live defect: DisarmDebug clears the ARMING, a host re-syncs its
      breakpoint set from inside a stop by disarming and arming, and the guard
      went with the set. Measured on both machines: 11 stops at seam depth 2
      against a control of 1 stop at depth 1, and unbounded without the host's own
      depth guard. DebugBeginRun's clearer was the same shape one door over and
      went with it; the argument is written there.

      FDbgSeamDepth is what the window uses to tell the HOST calling back in from
      the script doing it. See DebugCreditPark. }
    FDbgArmed: Boolean;
    FDbgMode: TDbgStepMode;
    FDbgDepth: Integer;
    FDbgGosub: Integer;
    FDbgLine: Integer;
    FDbgPC: Integer;
    FDbgLines: array of Integer;
    FDbgEntryPending: Boolean;
    FDbgInterrupt: LongInt;
    FDbgInSeam: Boolean;
    FDbgSeamDepth: Integer;
    FDbgParkMark: QWord;
    // Classic-I/O state, all per-Run. FChannels[n] is the file on #n. The console
    // INPUT buffer holds the last line read for INPUT/LINE INPUT; the console char
    // buffer feeds INPUT$(n) from a line-based host, keeping any unread remainder.
    FChannels: array[1..MaxChannel] of TFileChannel;
    FInBuf: String;         // console INPUT: the current line
    FInPos: Integer;        // console INPUT: 1-based cursor into FInBuf
    FCharBuf: String;       // console INPUT$: buffered characters not yet consumed
    FCharPos: Integer;      // console INPUT$: 1-based cursor into FCharBuf
    procedure ProfileStep(APC, ALine: Integer);
    procedure Push(const V: TValue);
    function Pop: TValue;
    { POINT THE VM AT A PROGRAM. The only place FProg is assigned, so that
      anything derived from the program is derived exactly when the program
      changes and can never describe a previous one. Nothing is derived here any
      more -- the frame ceilings used to be, and MaxFrameDepth records what that
      cost -- but the seam stays, because the next thing that wants a per-program
      value has one honest place to go and no reason to reach for a cache keyed on
      the program POINTER, which is wrong for a reason that is easy to miss: a
      TProgram can be freed and the next one allocated at the same address. }
    procedure UseProgram(AProg: TProgram);
    { The call-site cache; see TCallSite. Site answers pc's entry, looking the user
      function up when the entry is stale. }
    function Site(APC, AConst, AArgc: Integer): PCallSite;
    { ENTERING THE VM INSTALLS THE FPU MASK, LEAVING IT PUTS THE HOST'S BACK.
      Every arithmetic guarantee this engine makes rests on overflow producing
      +Inf for FiniteD to report rather than raising EOverflow at the instruction
      -- and it was installed by Run and RunFrom only, so the OTHER two ways into
      execution ran the same instructions under the host's mask. Through the
      embedding pattern docs/embedding.md documents (Prepare, then CallFunction)
      an ordinary `x * 10` on 1e308 died with an unhandled EOverflow at exit 217,
      while the identical expression inside Run reported "floating point overflow
      in *" catchably (measured 2026-09-07). Making it a property of ENTERING --
      four call sites, one rule -- is the point: a fifth entry point added later
      is wrong in a way a reader can see. Nesting is safe: the mask is a set, the
      inner install is a no-op, and the inner leave restores the outer's set. }
    { Turn a caught state fault into a failed Run. Sets FFaulted, so this VM is
      done, and answers False for the caller to return. }
    function ContainFault(E: Exception): Boolean;
    function EnterFPU: TFPUExceptionMask;
    procedure LeaveFPU(const ASaved: TFPUExceptionMask);
    procedure CloseAllChannels;
    function ValidChannel(ANum: Integer): Boolean;
    // Classic-I/O primitives. Each returns an engine error (NoError on success) so
    // the opcode handlers can route a failure through Fault (ON ERROR-catchable).
    function ChanOpen(ANum, AMode: Integer; const APath: String): TPhosphorError;
    function ChanClose(ANum: Integer): TPhosphorError;
    // Window management for the streaming readers. ChanMore pulls more bytes
    // from disk -- at least AWant when the caller knows its need, else a chunk or
    // as much as the window already holds, so a long run grows geometrically
    // (False at end of file); ChanEnsure guarantees ANeed unconsumed bytes if the
    // file has them; ChanCursor is the logical file offset.
    function ChanMore(ANum: Integer; AWant: Int64): Boolean;
    function ChanEnsure(ANum, ANeed: Integer): Boolean;
    function ChanCursor(ANum: Integer): Int64;
    function ChanSeek(ANum: Integer; APos: Int64): TPhosphorError;
    function ChanWrite(ANum: Integer; const S: String): TPhosphorError;
    function ChanField(ANum, ATypeCode: Integer; out V: TValue): TPhosphorError;
    function ChanLine(ANum: Integer; out S: String): TPhosphorError;
    function ChanChars(ANum, ACount: Integer; out S: String): TPhosphorError;
    function ChanEof(ANum: Integer; out B: Boolean): TPhosphorError;
    function ChanLof(ANum: Integer; out N: Int64): TPhosphorError;
    function ChanLoc(ANum: Integer; out N: Int64): TPhosphorError;
    // Console INPUT primitives (over the OnInput seam). INPUT / LINE INPUT and
    // INPUT$ share one console buffer (FCharBuf/FCharPos), so char reads and line
    // reads consume the same stream in order, as a classic BASIC console does.
    function PullLine: Boolean;                       // append one host line; False at EOF
    function ReadInputLine: Boolean;                  // fill FInBuf; False at EOF
    function InputField(ATypeCode: Integer; out V: TValue): TPhosphorError;
    function InputChars(ACount: Integer): String;
    { The fetch-decode-execute loop. Runs from AStartPC until the program halts
      (or its instructions run out) OR a user-function return brings the frame
      stack back down to AStopFrameSP -- the bound that lets CallUserFunc invoke
      one BASIC routine re-entrantly and hand control back. The top-level Run uses
      AStopFrameSP = -1, a level the frame stack never reaches, so it runs to end. }
    function ExecFrom(AStartPC, AStopFrameSP: Integer): Boolean;
    { THE STEP STATE MACHINE. DebugPoll is the whole of it; everything else here
      exists so that the four places that can invalidate its state say so in one
      word each. See the implementations -- each carries the reason it is separate.

      DebugPoll takes AStopFrameSP as a PARAMETER because it is a parameter of
      ExecFrom and not a field: a re-entrant activation has its own floor, and
      stepOut has to be clamped at it. It takes ALine for the same reason -- the
      instruction is a local of the loop. Those two are the whole of what it needs
      from its caller, which is why it is a method and not, like RestoreOverlap
      and Fault, nested inside ExecFrom. }
    function DebugPoll(ALine, APC, AStopFrameSP: Integer): Boolean;
    { Remember WHERE a step was asked, as the one value it is: frame depth, gosub
      depth, line, pc. }
    procedure DebugCapture(ALine, APC: Integer);
    { -1 / 0 / +1: shallower than, at, or deeper than where the step was asked.
      Both kinds of call count; see FDbgGosub. }
    function DebugRelDepth: Integer;
    { THE FRAME POINTER MOVED WHOLESALE, so a pending step is no longer about the
      stack it was captured on. Five lines in this unit assign FFrameSP outright;
      two of them are per-run resets that DebugBeginRun covers, and the other
      three call this. }
    procedure DebugRebase(ANewFrameSP: Integer);
    { A run is starting: forget the transient step state, keep the arming. }
    procedure DebugBeginRun;
    { Give the two wall clocks back every millisecond of the stopped window that
      has gone by since the last mark, and re-mark at now. See its body. }
    procedure DebugCreditPark;
    { The memory ceiling's two marks around a HOST-initiated execution: Credit
      at entry, Mark at exit. Both act only at the outermost level. See bodies. }
    procedure HostGapCredit;
    procedure HostGapMark;
    { True when ALine is one of the armed lines. Binary search: a session with a
      hundred breakpoints must not make `continue` linear in them. }
    function DebugLineArmed(ALine: Integer): Boolean;
  public
    OnOutput: TPhosphorOutputProc;
    { The INPUT seam, nil by default (a headless host installs none). The VM asks
      the host for the next console line through it; with none installed, INPUT
      reads as empty. Wired like OnOutput -- the engine only offers the seam. }
    OnInput: TPhosphorInputProc;
    { The BREAKPOINT seam, nil by default (a headless host installs none). The VM
      calls it -- and only while tracing is on -- to REPORT a breakpoint's frame,
      then continues unconditionally. It must never block; see the opBreakpoint
      handler. }
    OnBreakpoint: TPhosphorBreakpointProc;
    { THE DEBUG SEAM, nil by default. The one seam in this engine that MAY BLOCK:
      the VM calls it at a statement boundary, runs nothing until it returns, and
      does what the returned action says. See TPhosphorDebugProc for the contract
      and DebugPoll for what a parked host costs the script.

      It is consulted only while the VM is ARMED (ArmDebug), so installing it and
      never arming costs a detached program one Boolean test per statement
      boundary and nothing else. }
    OnDebug: TPhosphorDebugProc;
    { The host-services seam, all-nil by default (a headless host installs none).
      Library functions ask the host for an event pump or the clipboard through
      it; with a field unset they get the empty answer, never a fault. Wired like
      OnOutput/OnBreakpoint -- the engine only ever offers the seam, the platform
      work belongs to a host. }
    HostServices: THostServices;
    Registry: TPhosphorRegistry;
    { Use the in-place arms. See TPhosphorEngine.FastPaths; a VM built by hand
      starts with it False, which is only slower. }
    FastPaths: Boolean;
    { Count the instructions each line runs. See ProfileLines. }
    Profiling: Boolean;
    LastError: TPhosphorError;
    ErrorLine: Integer;
    // Host-set execution ceilings; 0 = unlimited (the default, zero cost).
    MaxSteps: Int64;        // instruction budget (the answer to an infinite loop)
    { Total bytes the SCRIPT pushes through a host seam: PRINT/PRINTLN text
      through OnOutput, and the payload a BREAKPOINT hands to OnBreakpoint. The
      second half is new and the reason is at opBreakpoint -- the debug stream
      used to be outside all four ceilings, and one breakpoint in a loop wrote
      37.8 MB at exit 0. What a HOST writes on its own account is its own. }
    MaxOutputBytes: Int64;
    TimeoutMs: Int64;       // wall-clock ceiling in milliseconds
    { HOW MUCH HEAP THIS RUN MAY ADD, and the fourth ceiling because the other
      three do not bound memory at all -- which the budget unit says in its own
      header and no ceiling acted on.

      MaxSteps counts INSTRUCTIONS, and one instruction whose cost is O(n) makes
      it a poor proxy: measured under the ceilings docs/embedding.md prescribes,
      `s$ = string$(200000000, 97)` is allowed and then three `s$ = s$ + s$` reach
      1.6 GB of string and 14.7 GB of peak, in three instructions out of a
      million, rc 0. TimeoutMs does stop such a run -- after the allocation. And
      the budget's RULE 1 is asked at the opCall seam by a LIBRARY about its own
      arguments, so `+` was never in front of it: it is opAdd, a VM instruction.

      Measured from the heap as this run STARTS, so it bounds what the SCRIPT
      adds and does not depend on how much the host was already holding. }
    MaxMemoryBytes: Int64;
    { THE FIFTH CEILING: how many handles may be LIVE at once (ledger m3); 0 is
      unlimited. Asked after every library call -- the only place a handle is
      minted -- so it overshoots by at most what one call creates. See the
      engine property of the same name. }
    MaxHandles: Int64;
    { THE PROGRAM'S OWN COMMAND LINE, which paramstr$/paramcount answer: the
      program's path (paramstr$(0)) and its arguments (1..n). Copied from the
      engine's properties of the same name; empty when the host set none. }
    ProgramPath: String;
    ProgramArgs: TStringArray;
    constructor Create;
    destructor Destroy; override;   // closes any file channels left open
    function Run(AProg: TProgram): Boolean;  // False on error (LastError/ErrorLine set)
    { Run AProg from AStartPC over the CURRENT globals, handles and open channels,
      instead of a clean slate -- the REPL session path. FVars grows to AProg.VarCount
      keeping every existing value, so a variable set by an earlier line survives, and
      user functions defined earlier stay callable because AProg still carries them. }
    function RunFrom(AProg: TProgram; AStartPC: Integer): Boolean;
    { Call a BASIC user function by name, re-entrantly, over the SAME globals and
      handles as the running program. This is the host callback seam: an event
      dispatcher (or the callfunc primitive) runs a BASIC routine and gets its
      return value back. Err is set (and the result is a default value) if the
      function is unknown or the routine fails. }
    function CallUserFunc(const AName: String; const Args: array of TValue;
                          out Err: TPhosphorError): TValue;
    { Same, but falling through to the LIBRARY when the program defines no such
      routine -- the order opCall uses, so an indirect call means what a direct
      one means. This is what callfunc calls. }
    function CallByName(const AName: String; const Args: array of TValue;
                        out Err: TPhosphorError): TValue;
    { Is anything callable under this name -- a routine of the running program or
      a library function -- without calling it? The same two places CallByName
      looks. About the NAME only: the arity and kinds of a call that has not
      happened yet are not knowable, and guessing is not a predicate. }
    function KnowsName(const AName: String): Boolean;
    { The last error caught by an ON ERROR handler -- what err()/errmsg$()/erl()
      read. Set on each fault; persists until the next fault. }
    { True once the program has run END. A host that re-enters the VM (a GUI event
      bridge, a callback) must check this after the call and stop: END means the
      PROGRAM is over, not just the routine that said it. }
    { WHAT HAPPENS WHEN THE INTERPRETER ITSELF TAKES A FAULT.

      False (the default, and what every version before this did): the Pascal
      exception travels out of Run into the host, which is where a Lazarus
      application meets the LCL's default handler and its modal dialog -- on a
      machine with nobody in front of it, a dialog is a HANG, which is worse than
      a crash because it gives no message and no exit code.

      True: the fault is caught at the edge of execution and turned into an
      ordinary failed Run -- Result False, LastError carrying peFatal and the
      exception's class and message. Nothing is raised at the host. ON ERROR is
      NOT offered it and never will be; see peFatal for why resuming a script on
      damaged memory is the worse of the two outcomes. The host gets what it
      actually needs: a chance to tell the user, save their work, and shut down
      on its own terms.

      This engine instance is finished either way -- FFaulted makes the next Run
      refuse. Containment buys the PROCESS, not the interpreter. }
    property ContainFaults: Boolean read FContainFaults write FContainFaults;
    { True once the program has run END. Read it after a callback: END means the
      PROGRAM is over, not just the routine that said it, and CallUserFunc refuses
      every later call rather than running one and discarding its answer. }
    property Halted: Boolean read FHalted;
    { The top level finishing is NOT the program being over.

      `end` before a block of subroutines is the idiom the language reference
      teaches, and Prepare runs the top level once and keeps the VM alive for the
      host to call into -- so the two documented halves met at a flag that made
      every later call answer 0. Prepare says so here, once, after a top level that
      completed. Nothing else may call this: a callback that halts really has ended
      the program, and clearing that would be the defect wearing the other face. }
    procedure EndOfTopLevel;
    property ErrCode: Integer read FErrCode;
    property ErrMessage: String read FErrMsg;
    property ErrLine: Integer read FErrLine;   // see FileOfLine
    { What each line cost, most instructions first. Only while the program is
      alive, so inside the engine's own run; a host reads TPhosphorEngine.Profile. }
    function ProfileLines: TProfileLines;
    { The program this VM is running, or ran last; nil before the first. }
    property Prog: TProgram read FProg;
    procedure ClearError;   // reset err()/errmsg$()/erl() to "no error"
    { WOULD A FAULT RAISED NOW BE CAUGHT? True while an ON ERROR handler is
      installed and not already running -- the two fields Fault reads before it
      takes a fault. Read-only, like the window below. It exists for the test
      harness (tests/PhosphorTestLib.pas): an assertion whose own argument
      raised under a live trap was skipped by `resume next` -- neither passed
      nor failed -- so the harness refuses to run an assertion while this is
      true. A handler installed by an OUTER activation counts: the nested one
      returns the fault and the outer handler swallows it all the same. }
    function ErrTrapLive: Boolean;
    { READ-ONLY STATE, FOR A HOST THAT WANTS TO LOOK. Nothing here writes, and the
      dispatch loop does not know they exist -- no field was added, no branch was
      put on any execution path, and a program that never calls one costs exactly
      what it cost before.

      WHAT THEY ARE VALID FOR, which is the half that a caller gets wrong. They
      describe the VM AS IT STANDS. That is a useful thing to ask three times:

        * after Prepare, and between CallFunction calls -- the globals the top
          level built, which is what an embedder dumping state wants and is the
          whole reason this is worth having before any debugger exists;
        * from inside a seam the VM called into (OnOutput, OnBreakpoint, a library
          function) -- the frames are live and DbgFrameDepth is above zero;
        * never after the VM has been freed. TPhosphorEngine.Run frees its VM and
          its program in the same finally, so there is nothing left to ask; the
          prepared VM (Prepare) is the one that outlives its call.

      DbgProgram may be nil -- a VM that has not run yet has no program -- and a
      program read back from a .pbc carries no names. Every index is bounded here
      rather than at the caller: a host dumping state loops over counts, and an
      accessor that faulted on a stale count would take down a process that was
      only asking a question. }
    function DbgProgram: TProgram;
    function DbgGlobalCount: Integer;
    function DbgGlobal(AIndex: Integer): TValue;
    { How many activation frames are live. 0 at the top level. }
    function DbgFrameDepth: Integer;
    { AND HOW MANY GOSUB RETURN ADDRESSES ARE PENDING, which is the other half of
      "where am I" and is not a frame. `gosub` pushes a return address and no
      activation, so a debugger that shows only DbgFrameDepth says "top level"
      from inside a subroutine three deep. The stepper compares the PAIR for
      exactly this reason (see FDbgGosub), and a host that wants to render the
      same answer needs the same pair. Note that a subroutine abandoned by `goto`
      instead of `return` leaves its entry pending for the rest of the run: this
      reports the engine's real state, not a tidied one. }
    function DbgGosubDepth: Integer;
    { The index into DbgProgram.UserFuncs of the function frame AFrame is running,
      counting from 0 = the OUTERMOST call, or -1 if there is no such frame. }
    function DbgFrameFunc(AFrame: Integer): Integer;
    { THE SOURCE LINE THE CALLER WAS ON WHEN IT ENTERED FRAME AFrame, or -1 when
      there is no such frame and when the frame carries no caller boundary.

      A HOST WANTS THIS ONE OFF BY ONE FROM WHERE IT LOOKS. The frame records the
      line of ITS OWN caller, so the line where activation `i` is standing is the
      caller line of the frame `i` called into -- `i + 1`, not `i` -- and the
      innermost activation has no such frame at all: its line is the boundary the
      VM stopped at, which the seam already hands the host. Written out because
      getting it wrong reads as a call stack that is right and shifted, which is
      worse than one with no lines in it.

      NOTHING NEW IS RECORDED FOR THIS. TCallFrame.CallerStmtPC has ridden on
      every activation since faults learned to resume in the caller, and this
      only reads it. Not on any path that runs per instruction: it is answered
      when a stopped host asks a question. }
    function DbgFrameCallerLine(AFrame: Integer): Integer;
    function DbgFrameLocalCount(AFrame: Integer): Integer;
    function DbgLocal(AFrame, ASlot: Integer): TValue;
    { ATTACH THE DEBUGGER. ALines is the set of source lines to stop on -- the
      host's breakpoints, which the engine never learns are breakpoints; to it
      they are lines to consult on. AStopAtEntry stops once at the first boundary
      of the next run, before any of it executes.

      THE SET RATHER THAN A CALLBACK PER BOUNDARY, and that is the whole reason
      `continue` stays fast: with an empty set and no step pending, a boundary
      costs one Boolean test, one mode compare and a binary search over nothing.

      Call it again to change the set mid-session -- from inside the seam is the
      normal place -- and it is cheap: the copy is sized by what the host passes.
      Arming does not reset a step already in progress; DisarmDebug does.

      A duplicate or unsorted line set is fine: it is copied, sorted and
      de-duplicated here, once, so that every later boundary can binary-search it.
      A line of 0 or less is dropped: no source has one, only a hand-written .pbc
      can carry one on a boundary, and keeping it would let a host arm a set that
      nothing can ever match. }
    procedure ArmDebug(const ALines: array of Integer; AStopAtEntry: Boolean);
    { Detach. The hook goes back to one never-taken Boolean test and the VM forgets
      every armed line, any pending step and any pending interrupt. }
    procedure DisarmDebug;
    { PAUSE, AND THE ONLY THING IN THIS ENGINE ANOTHER THREAD MAY TOUCH. A host
      reading a debug protocol on a socket thread calls this; the running VM stops
      at its next statement boundary with srPause.

      One interlocked write. It is safe from another thread and nothing else here
      is: the read that consumes it is interlocked too (see DebugPoll), which is
      what makes the pair a handshake rather than an assumption about what -O2
      does with a Boolean field in the hottest loop in the program.

      A VM THAT IS NOT ARMED IGNORES IT, deliberately. The hook is behind
      FDbgArmed, so there is nothing to pause into: a host that wants to be able
      to pause has attached. The flag is cleared at the next arm, so an interrupt
      raised against a detached VM cannot fire at some later session. }
    procedure InterruptDebug;
    { True while a debugger is attached. A host that installed the seam and never
      armed reads False here, which is the difference the cost numbers are about. }
    function DebugAttached: Boolean;
  end;

implementation

uses
  PhosphorIoLib;   // IoSpecialKind, for a channel's OPEN (round 11)

function IsStateFault(E: Exception): Boolean;
begin
  if E = nil then Exit(False);
  if (E is EIntError) or (E is EMathError) then Exit(False);   // value errors
  if IsFpuTrap(E) then Exit(False);                            // the same, on a Mac
  Result := (E is EExternal) or (E is EInvalidPointer);
end;

constructor TPhosphorVM.Create;
begin
  inherited Create();
  SetLength(FStack, 64);
  FSP := 0;
  LastError := NoError();
  ErrorLine := 0;
  // No frames yet, so no local slots held; see MaxFrameDepth.
  FFrameSlots := 0;
  { NO ON ERROR HANDLER, WRITTEN OUT FOR THE REASON THE NEXT PARAGRAPH GIVES ABOUT
    THE DEBUG FIELDS -- and it was missing here, which is a defect and not a
    tidiness.

    -1 IS NOT ZERO, AND ZERO IS A VALID PC. A zeroed instance therefore carries an
    ON ERROR handler installed at instruction 0. `Run` resets these (see its own
    block) so nothing that starts there can see it; `RunFrom` DELIBERATELY does
    not, because an installed handler is part of the session a REPL line runs
    over. So the hole is exactly: a VM that is created and then driven with
    RunFrom, having never been through Run.

    Measured on 2026-09-17, by roadmap item 25's `evaluate`, which is the first
    caller of that shape: a chunk computing `total / 0` over a program whose
    source contains `end` answered 0 and RunFrom returned TRUE. The fault had
    happened -- ErrCode was 2 -- and Fault had dispatched it to the phantom
    handler at pc 0, which ran the whole program from the top and stopped at its
    `end`, so the run ended in an orderly halt and the caller was told it
    succeeded. The same chunk over the same program WITHOUT `end` answered
    "division by zero" correctly, because there the second fault arrived with
    FInHandler already True and so was reported. A defect that depends on whether
    the program being debugged happens to contain `end` is not one anybody finds
    by reading.

    The REPL, which is RunFrom's other caller, is one guard away from it and does
    not trip: at the top level FErrHandlerFrameSP and the fault's own frame floor
    are both 0, and the dispatch test is `>`, not `>=`. That is luck, not design,
    and it is now not load-bearing. }
  FErrHandler := -1;
  FErrHandlerMode := 0;
  FErrHandlerFuncIdx := 0;
  FErrHandlerLine := 0;
  FInHandler := False;
  FErrSaveValid := False;
  // Detached. Written out rather than left to the zeroed instance, because -1 is
  // not zero and FDbgLine's "nowhere" is what makes the first boundary of a
  // stop-at-entry run differ from the line the step was never asked on.
  FDbgArmed := False;
  FDbgMode := dmRun;
  FDbgDepth := 0;
  FDbgGosub := 0;
  FDbgLine := -1;
  FDbgPC := -1;
  FDbgLines := nil;
  FDbgEntryPending := False;
  FDbgInterrupt := 0;
  FDbgInSeam := False;
  FDbgSeamDepth := 0;
  FDbgParkMark := 0;
end;

{ THE VALUE MAY LIVE IN THE ARRAY THIS IS ABOUT TO MOVE.

  V arrives BY REFERENCE (const TValue is passed as a pointer), and a caller is
  entitled to pass a stack slot: opDupN does, deliberately, because copying each
  element into a temporary first would be a managed-string refcount per element in
  the one loop where the count is large. SetLength REALLOCATES -- the old block is
  released and every pointer into it, V included, dangles -- so `FStack[FSP] := V`
  read a freed TValue and then refcounted whatever its Str field happened to
  contain. The comment that used to sit over opDupN's loop defended the INDEX
  across the reallocation, which never needed defending; the REFERENCE did.

  It is reachable from plain source, with no bytecode to craft:

      a@ = dim@(5)
      a@[1,1, ... ,1] += 1        (16384 subscripts or more)

  compiles to `DUPN 16385`, whose 16385th push is the one that doubles the stack.
  Access violation, exit 3, uncatchable, in a process an embedder owns. (2026-09-06.)

  THE FIX IS HERE, NOT AT THE CALL SITE, because "no caller may hold a reference
  into a structure the callee reallocates" is not a rule twenty call sites can be
  trusted to keep -- and the next one to break it would be written by someone who
  had read the reassuring comment. Push is the only routine that grows FStack, so
  Push is where the reference is made safe: the value is copied out BEFORE the
  array moves, and only on the doubling. The ordinary push is the else branch and
  is byte for byte what it was.

  It also refuses to grow past MaxStackDepth; see FStackLimit. }
procedure TPhosphorVM.Push(const V: TValue);
var
  moved: TValue;
  want: Integer;
begin
  if FSP = Length(FStack) then
  begin
    want := Length(FStack) * 2;
    if want < 64 then want := 64;           // (a zero-length stack would never grow)
    if want > MaxStackDepth then want := MaxStackDepth;
    if FSP >= want then
    begin
      // At the ceiling. Nothing is allocated and nothing is written: the value is
      // dropped and the dispatch loop stops the program at the next instruction.
      FStackLimit := True;
      FEveryStep := True;
      Exit;
    end;
    moved := V;                             // out of the block that is about to go
    SetLength(FStack, want);
    FStack[FSP] := moved;
  end
  else
    FStack[FSP] := V;
  Inc(FSP);
end;

function TPhosphorVM.Pop: TValue;
begin
  if FSP = 0 then
  begin
    Result := Default(TValue);
    Exit;
  end;
  Dec(FSP);
  Result := FStack[FSP];
end;

procedure TPhosphorVM.UseProgram(AProg: TProgram);
begin
  FProg := AProg;
  // Every run and every REPL line comes through here, so code added since the last
  // one cannot be answered for by a site resolved before it.
  Inc(FSiteStamp);
  // Sized here, before Run samples the heap, so that the cache is not charged to
  // the script's memory ceiling.
  if FastPaths and (Length(FSites) < AProg.Count) then SetLength(FSites, AProg.Count);
end;

function TPhosphorVM.Site(APC, AConst, AArgc: Integer): PCallSite;
begin
  if (Registry <> nil) and (FSiteRegRev <> Registry.Revision) then
  begin
    FSiteRegRev := Registry.Revision;
    Inc(FSiteStamp);
  end;
  if APC >= Length(FSites) then SetLength(FSites, FProg.Count);
  Result := @FSites[APC];
  if Result^.Stamp = FSiteStamp then Exit;
  Result^.Stamp := FSiteStamp;
  Result^.KindsKnown := False;
  Result^.UserFunc := FProg.FindUserFunc(FProg.Consts.Cell(AConst)^.Str, AArgc);
end;

{ The kinds of ACount cells in one number, four bits each. False past sixteen. }
function PackKinds(ABase: PPhosphorValue; ACount: Integer; out AKinds: QWord): Boolean; inline;
var i: Integer;
begin
  AKinds := 0;
  if ACount > 16 then Exit(False);
  for i := 0 to ACount - 1 do
    AKinds := (AKinds shl 4) or QWord(Ord(ABase[i].Kind));
  Result := True;
end;

{ DefaultValue into a cell in place. }
procedure DefaultCell(ACell: PPhosphorValue; T: TVarType);
begin
  if Pointer(ACell^.Str) <> nil then ACell^.Str := '';
  ACell^.Num := 0;
  ACell^.Int := 0;
  ACell^.Hnd := 0;
  ACell^.Bl := False;
  case T of
    vtString: ACell^.Kind := vkString;
    vtHandle: ACell^.Kind := vkHandle;
    vtBool:   ACell^.Kind := vkBool;
  else
    ACell^.Kind := vkInt;
  end;
end;

function TPhosphorVM.ContainFault(E: Exception): Boolean;
begin
  FFaulted := True;
  { The CLASS is in the message on purpose. "Invalid floating point operation"
    and "Access violation" are different news for whoever reads the log, and by
    the time a host sees this the stack that produced it is gone. }
  LastError := MakeError(peFatal, E.ClassName + ': ' + E.Message);
  if ErrorLine = 0 then ErrorLine := FErrLine;
  Result := False;
end;

function TPhosphorVM.EnterFPU: TFPUExceptionMask;
begin
  Result := GetExceptionMask();
  SetExceptionMask(Result + [exOverflow, exUnderflow, exPrecision, exDenormalized]);
end;

procedure TPhosphorVM.LeaveFPU(const ASaved: TFPUExceptionMask);
begin
  SetExceptionMask(ASaved);
end;

destructor TPhosphorVM.Destroy;
begin
  CloseAllChannels();
  inherited Destroy();
end;

procedure TPhosphorVM.CloseAllChannels;
var i: Integer;
begin
  for i := 1 to MaxChannel do
    if FChannels[i].Open then
    begin
      FChannels[i].Stream.Free;   // nil-safe (INPUT channels keep Stream nil)
      FChannels[i].Stream := nil;
      FChannels[i].Buf := '';
      FChannels[i].Open := False;
    end;
end;

function TPhosphorVM.ValidChannel(ANum: Integer): Boolean;
begin
  Result := (ANum >= 1) and (ANum <= MaxChannel);
end;

{ --- classic-I/O field parsing (shared by console INPUT and INPUT#) ------------
  Take the next delimited field from Buf starting at Pos (1-based), advancing Pos
  past it and one trailing comma. In file mode leading blanks and newlines are
  skipped and an unquoted field ends at a comma OR any whitespace/newline; on the
  console a field ends only at a comma (interior spaces are kept). A leading double
  quote reads a quoted string, with "" meaning a literal quote. }
function NextFieldStr(const Buf: String; var Pos: Integer; AFileMode: Boolean): String;
var
  n, k: Integer;
  r: RawByteString;
begin
  Result := '';
  n := Length(Buf);
  if AFileMode then
    while (Pos <= n) and ((Buf[Pos] = ' ') or (Buf[Pos] = #9) or
                          (Buf[Pos] = #13) or (Buf[Pos] = #10)) do Inc(Pos);
  // The field is built by INDEXED writes into a RawByteString (its length can
  // never exceed the rest of the buffer). Appending byte by byte to a String
  // re-encodes any byte >= 128 through the UTF-8 codepage and lands it as '?',
  // which silently destroyed binary and Latin-1 fields.
  if n - Pos + 1 > 0 then SetLength(r, n - Pos + 1) else SetLength(r, 0);
  k := 0;
  if (Pos <= n) and (Buf[Pos] = '"') then
  begin
    Inc(Pos);   // opening quote
    while Pos <= n do
    begin
      if Buf[Pos] = '"' then
      begin
        if (Pos < n) and (Buf[Pos + 1] = '"') then
          begin Inc(k); r[k] := '"'; Inc(Pos, 2); end      // "" -> a literal quote
        else
          begin Inc(Pos); Break; end;                       // closing quote
      end
      else
        begin Inc(k); r[k] := Buf[Pos]; Inc(Pos); end;
    end;
  end
  else
  begin
    while Pos <= n do
    begin
      if Buf[Pos] = ',' then Break;
      if AFileMode and ((Buf[Pos] = ' ') or (Buf[Pos] = #9) or
                        (Buf[Pos] = #13) or (Buf[Pos] = #10)) then Break;
      Inc(k); r[k] := Buf[Pos];
      Inc(Pos);
    end;
    if not AFileMode then
      while (k > 0) and (r[k] = ' ') do Dec(k);   // trim trailing blanks
  end;
  SetLength(r, k);
  Result := r;
  // consume a single trailing separator comma (skip blanks before it in file mode)
  if AFileMode then
    while (Pos <= n) and ((Buf[Pos] = ' ') or (Buf[Pos] = #9) or
                          (Buf[Pos] = #13) or (Buf[Pos] = #10)) do Inc(Pos);
  if (Pos <= n) and (Buf[Pos] = ',') then Inc(Pos);
end;

{ Coerce a raw input field to a variable's type. Type code: 0 number, 1 string,
  2 int, 3 bool. An empty field takes the type's default; a non-empty field that
  will not parse is a catchable runtime error. }
function CoerceField(const AField: String; ATypeCode: Integer; out V: TValue): TPhosphorError;
var
  iv: Int64;
  dv: Double;
  low, trimmed: String;
  num: TNumberText;

  { A RADIX-PREFIXED INTEGER, read as SIGN AND MAGNITUDE.

      [+|-] ( $ hex | 0x hex | 0X hex | & octal | % binary )

    at least one digit, any number of leading zeros, hex digits in either case.
    Answers 0 when S is not of that shape, 1 with AVal set when it is and its
    value fits an Int64, 2 when it is and does not.

    Until 2026-10-09 (round 3) this shape went to FPC's TryStrToInt64, whose
    fpc_val_int64_shortstr reads a radix magnitude up to High(QWord), CASTS it
    to Int64 and only then applies the sign: "-$FFFFFFFFFFFFFFFF" read as 1,
    "-$8000000000000001" as 9223372036854775807 and "$FFFFFFFFFFFFFFFF" as -1,
    all silently -- a minus sign that gave a positive number. One past 2^64
    was "not a number", and any field past 255 bytes (leading zeros) was
    refused, because Val goes through a ShortString. The language's own radix
    text is sign and magnitude (hex$(-255) is "-FF", and hex$ writes every
    Int64 and nothing else), and the decimal door refuses an integer it cannot
    hold; this reader does both. The magnitude is accumulated in a QWord with
    the overflow decided BEFORE each step, and the sign is applied to the
    magnitude, never to a reinterpreted word: -2^63 is the one magnitude past
    High(Int64) that a minus sign brings back into range.

    The accepted SHAPE is exactly the one TryStrToInt64 accepted behind the old
    IsRadixText pre-check (measured: '$', '0x', '0X', '&', '%' after an optional
    sign, no blank anywhere, at least one digit), so a field that read before
    and fits still reads the same. A NUL is not a digit, so text holding one is
    not of the shape. }
  function ReadRadixText(const S: String; out AVal: Int64): Integer;
  var
    ri, base, dv: Integer;
    mag: QWord;
    neg, over: Boolean;
    c: Char;
  begin
    Result := 0;
    AVal := 0;
    ri := 1;
    neg := False;
    if (ri <= Length(S)) and ((S[ri] = '+') or (S[ri] = '-')) then
    begin
      neg := S[ri] = '-';
      Inc(ri);
    end;
    if ri > Length(S) then Exit;
    if S[ri] = '$' then begin base := 16; Inc(ri); end
    else if S[ri] = '&' then begin base := 8; Inc(ri); end
    else if S[ri] = '%' then begin base := 2; Inc(ri); end
    else if (S[ri] = '0') and (ri < Length(S)) and (S[ri + 1] in ['x', 'X']) then
      begin base := 16; Inc(ri, 2); end
    else Exit;
    if ri > Length(S) then Exit;            // a prefix with no digit
    mag := 0;
    over := False;
    while ri <= Length(S) do
    begin
      c := S[ri];
      if c in ['0'..'9'] then dv := Ord(c) - Ord('0')
      else if c in ['a'..'f'] then dv := Ord(c) - Ord('a') + 10
      else if c in ['A'..'F'] then dv := Ord(c) - Ord('A') + 10
      else Exit;                             // not a digit of any radix: not the shape
      if dv >= base then Exit;               // '8' in octal, '2' in binary
      // past the largest magnitude any Int64 has (2^63): keep reading, so that a
      // bad digit later still makes the field "not a number", but remember it
      if (not over) and (mag > (QWord(High(Int64)) + 1 - QWord(dv)) div QWord(base)) then
        over := True;
      if not over then mag := mag * QWord(base) + QWord(dv);
      Inc(ri);
    end;
    if over then Exit(2);
    if neg then
    begin
      // -High - 1, not Low(Int64): CoerceField's local `low` (a string)
      // shadows Low in here, Pascal being case-insensitive
      if mag = QWord(High(Int64)) + 1 then AVal := -High(Int64) - 1
      else AVal := -Int64(mag);
    end
    else
    begin
      if mag > QWord(High(Int64)) then Exit(2);
      AVal := Int64(mag);
    end;
    Result := 1;
  end;

begin
  Result := NoError();
  V := Default(TValue);
  case ATypeCode of
    1: V := ValStr(AField);
    0, 2:
      begin
        if AField = '' then
        begin
          if ATypeCode = 2 then V := ValInt(0) else V := ValInt(0);
          Exit;
        end;
        { THE ENGINE'S ONE READER OF NUMBER TEXT (PhosphorValue.ReadNumberText):
          correctly rounded, any length, and a NUL makes the field not a number.
          Until 2026-10-09 this was TryStrToInt64 then TryStrToFloat -- FPC's
          Val, one ulp off on some fields, refusing any past 255 bytes, and
          reading only up to an embedded NUL.

          A plain integer that fits an Int64 is stored as one, exactly (IsInt).
          A NEGATIVE ZERO IS NOT AN INTEGER ZERO: `print #` spells -0.0 "-0"
          because the sign is real (see NumToInv), and the reader answers "-0",
          "-00" and so on as the Double -0.0 rather than IsInt -- so `input #`
          brings back the number that was printed, and an int% target still
          lands on 0, because the float branch rounds -0.0 to the Int64 0.

          TRIMMED FIRST, with val()'s whitespace set (TrimNumberSpace): a console
          field keeps its leading blanks -- `input a, b` over "3, 4" hands this
          " 4" -- and both FPC readers it replaces skipped them. }
        trimmed := TrimNumberSpace(AField);
        num := ReadNumberText(trimmed);
        if num.Ok and num.IsInt then
        begin
          V := ValInt(num.Int);   // vtNumber holds an int% happily
          Exit;
        end;
        { A radix field past what an int% holds is refused, into an int% and
          into a number alike: radix text is integer text, and hex$/oct$/bin$
          never write one outside the Int64 range (docs/decisions.md). }
        if not num.Ok then
          case ReadRadixText(trimmed, iv) of
            1: begin
                 V := ValInt(iv);
                 Exit;
               end;
            2: Exit(MakeError(peRuntime, '"' + AField + '" is out of integer range'));
          end;
        if num.Ok then
        begin
          dv := num.Value;
          { NON-FINITE IS DECIDED FIRST, BEFORE ANY COMPARISON TOUCHES dv.

            The int% branch below reached InI64Range, whose own comment says "NaN
            and Inf fail both comparisons, so they answer False" -- true of IEEE
            predicates, false of the instruction FPC emits for them with
            exInvalidOp unmasked. See NonFinite. The two messages are kept exactly
            as they were, so nothing downstream can tell this reordering happened
            except by not crashing. }
          if IsNan(dv) or IsInfinite(dv) then
          begin
            if ATypeCode = 2 then
              Result := MakeError(peRuntime, '"' + AField + '" is out of integer range')
            else
              Result := MakeError(peRuntime, '"' + AField + '" is out of range');
          end
          else if ATypeCode = 2 then
          begin
            if InI64Range(dv) then V := ValInt(Round(dv))
            else Result := MakeError(peRuntime, '"' + AField + '" is out of integer range');
          end
          { THE FINITENESS GATE APPLIES TO INPUT TOO.

            "no TValue ever holds a non-finite Double" (see FiniteD in
            PhosphorValue) is what makes it safe to run a program with the
            invalid-operation trap unmasked -- and the reader answers a field like
            1e999 with +Inf, as it must. `input x` over that field used
            to store the Inf and carry on; the next operation on it (x - x, an Inf
            to NaN) then raised EInvalidOp OUTSIDE the engine's error path, so the
            process died with "unhandled EInvalidOp" at exit 3 and the running
            program could not catch a thing. In an embedded host that is the host's
            process, which decisions.md forbids.

            A field is DATA, not source, so this arrives from a file as readily as
            from a keyboard: `input #1, x` over a data line reaches this same
            function through opFileField. Refused here, next to the int% overflow
            just above, with the offending text in the message. (2026-09-06.) }
          else if IsInfinite(dv) or IsNan(dv) then
            Result := MakeError(peRuntime, '"' + AField + '" is out of range')
          else V := ValDouble(dv);
        end
        else
          Result := MakeError(peRuntime, '"' + AField + '" is not a number');
      end;
    3:
      begin
        low := LowerCase(AField);
        if (low = 'true') or (low = '1') or (low = 'yes') then V := ValBool(True)
        else if (low = 'false') or (low = '0') or (low = 'no') or (low = '') then V := ValBool(False)
        else Result := MakeError(peRuntime, '"' + AField + '" is not true/false');
      end;
  else
    Result := MakeError(peTypeMismatch, 'cannot read input into this variable');
  end;
end;

{ IS THIS VALUE A DOUBLE NO COMPARISON MAY TOUCH?

  `d <> d` is the classic NaN self-test and it is WRONG HERE. On x86-64 FPC emits
  COMISD for a Double comparison, and COMISD signals the invalid-operation
  exception on a QUIET NaN, not merely a signalling one -- and the engine runs
  with exInvalidOp UNMASKED (see EnterFPU: only overflow/underflow/precision/
  denormal are masked, deliberately). So the test written to AVOID a trap IS the
  trap. Measured 2026-09-07 in a process carrying the VM's own mask: `nan <> nan`
  raises EInvalidOp before it can answer.

  Every one of these comparisons sits in the dispatch loop or in a helper the
  dispatch loop calls, outside any try/except, so the raise leaves as "unhandled
  EInvalidOp", exit 217, and the host's process is gone. A host that hands a NaN
  to a prepared script -- CallFunction is the documented seam -- reached this from
  `len(input$(x))`, `eof(x)` and `close #x` alike, all three at exit 217.

  IsNan and IsInfinite read the exponent and mantissa bits (FPC 3.2.2
  rtl/objpas/math.pp:2265, 2304 -- no FP comparison in either) and cannot raise.
  Use them. Never let a Double that came from outside the arithmetic kernel meet a
  comparison, ordered or not, before this has answered False. }
function NonFinite(const V: TValue): Boolean;
begin
  Result := (V.Kind = vkDouble) and (IsNan(V.Num) or IsInfinite(V.Num));
end;

{ A crash-proof Double -> Int32 for the classic-I/O opcodes (file numbers, byte
  counts). Out-of-range or NaN values never reach Round (which would raise): a huge
  magnitude clamps to the Int32 extreme -- for a file number that lands outside
  1..MaxChannel so the channel op reports "out of range", and for a byte count it
  simply means "as many as there are".

  The NaN test comes FIRST and is a bit test, not a comparison; see NonFinite. The
  three ordered comparisons below are safe only because a NaN has already left. }
function SafeI32(const V: TValue): Integer;
var d: Double;
begin
  d := AsDouble(V);
  if IsNan(d) then Result := 0
  else if d >= 2147483647.0 then Result := High(Integer)
  else if d <= -2147483648.0 then Result := Low(Integer)
  else Result := Round(d);
end;

{ The same for a 64-bit quantity -- SEEK's file position, which must not be
  narrowed to 32 bits (a position past 2 GB would clamp and two offsets would
  collapse onto one).

  This exists rather than calling PhosphorValue's ArgI64 because that routine
  still opens with `d <> d`, and opSeekFile is in the dispatch loop with no
  try/except over it, so the trap described at NonFinite would kill the process
  through `seek #1, x`. Fixing ArgI64 belongs to the unit that owns it; NOT
  DEPENDING on that fix belongs here. }
function SafeI64(const V: TValue): Int64;
var d: Double;
begin
  if V.Kind = vkInt then Exit(V.Int);       // exact: no trip through Double
  d := AsDouble(V);
  if IsNan(d) then Result := 0
  else if d >= 9223372036854775808.0 then Result := High(Int64)
  else if d <= -9223372036854775808.0 then Result := Low(Int64)
  else Result := Round(d);
end;

// --- console INPUT -----------------------------------------------------------
function TPhosphorVM.PullLine: Boolean;
var line: String;
begin
  Result := Assigned(OnInput) and OnInput(line);
  if Result then FCharBuf := FCharBuf + line + #10;   // the stripped newline is significant
end;

function TPhosphorVM.ReadInputLine: Boolean;
var nl, i: Integer;
begin
  // Take the next line out of the shared console buffer, pulling host lines until
  // a newline (or the input) runs out. INPUT$ reads from the same cursor, so a
  // mid-line INPUT$ leaves the rest of the line for the next LINE INPUT.
  nl := 0;
  while nl = 0 do
  begin
    for i := FCharPos to Length(FCharBuf) do
      if FCharBuf[i] = #10 then begin nl := i; Break; end;
    if nl > 0 then Break;
    if not PullLine() then Break;
  end;
  if (nl = 0) and (FCharPos > Length(FCharBuf)) then
  begin
    FInBuf := ''; FInPos := 1;
    Exit(False);   // no input remains
  end;
  if nl = 0 then nl := Length(FCharBuf) + 1;   // a final line with no trailing newline
  FInBuf := Copy(FCharBuf, FCharPos, nl - FCharPos);
  if (Length(FInBuf) > 0) and (FInBuf[Length(FInBuf)] = #13) then
    SetLength(FInBuf, Length(FInBuf) - 1);      // drop a CR from a CRLF line
  FInPos := 1;
  FCharPos := nl + 1;
  if FCharPos > Length(FCharBuf) then begin FCharBuf := ''; FCharPos := 1; end;
  Result := True;
end;

function TPhosphorVM.InputField(ATypeCode: Integer; out V: TValue): TPhosphorError;
var field: String;
begin
  field := NextFieldStr(FInBuf, FInPos, False);
  Result := CoerceField(field, ATypeCode, V);
end;

{ THE CONSOLE TWIN OF ChanMore's COST, and the same fix. A console INPUT$ that
  needs more than one line pulled them one at a time through PullLine, and each
  `FCharBuf := FCharBuf + line` copied everything buffered so far: input$(32 MB)
  of 64-byte lines took 2.2 s where 8 MB took 0.24 -- four times the bytes, nine
  times the time (tests/probe_readcost.lpr). The lines this call needs are now
  collected first and joined ONCE, into a string sized for all of them. }
function TPhosphorVM.InputChars(ACount: Integer): String;
var
  parts: array of String;
  line, joined: String;
  np, i, held, total, at: Integer;
begin
  Result := '';
  if ACount <= 0 then Exit;
  held := Length(FCharBuf) - FCharPos + 1;
  if held < 0 then held := 0;
  if held < ACount then
  begin
    parts := nil;
    np := 0;
    total := 0;
    while held + total < ACount do
    begin
      if not (Assigned(OnInput) and OnInput(line)) then Break;   // EOF
      if np = Length(parts) then SetLength(parts, np * 2 + 16);
      parts[np] := line;
      Inc(np);
      Inc(total, Length(line) + 1);        // the stripped newline is significant
    end;
    if np > 0 then
    begin
      SetLength(joined, held + total);
      if held > 0 then Move(FCharBuf[FCharPos], joined[1], held);
      at := held + 1;
      for i := 0 to np - 1 do
      begin
        if Length(parts[i]) > 0 then Move(parts[i][1], joined[at], Length(parts[i]));
        Inc(at, Length(parts[i]));
        joined[at] := #10;
        Inc(at);
      end;
      FCharBuf := joined;
      FCharPos := 1;
    end;
  end;
  if FCharPos > Length(FCharBuf) then Exit;
  Result := Copy(FCharBuf, FCharPos, ACount);
  Inc(FCharPos, Length(Result));
  if FCharPos > Length(FCharBuf) then begin FCharBuf := ''; FCharPos := 1; end;
end;

// --- file channels -----------------------------------------------------------
function TPhosphorVM.ChanOpen(ANum, AMode: Integer; const APath: String): TPhosphorError;
var
  fmode: TChannelMode;
begin
  Result := NoError();
  if not ValidChannel(ANum) then
    Exit(MakeError(peRuntime, 'file number #' + IntToStr(ANum) + ' is out of range (1..' + IntToStr(MaxChannel) + ')'));
  if FChannels[ANum].Open then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is already open'));
  case AMode of
    0: fmode := cmInput;
    1: fmode := cmOutput;
    2: fmode := cmAppend;
    3: fmode := cmBinary;
  else
    Exit(MakeError(peRuntime, 'bad OPEN mode'));
  end;
  // One gate for all five OPEN modes: a channel is the other way a script reaches
  // the filesystem, and it must be bounded by the same root as file_* is.
  if not SandboxAllows(APath, puRead) then
    Exit(MakeError(peRuntime, 'cannot open "' + APath + '": outside the sandbox root'));
  if (fmode <> cmInput) and not SandboxAllows(APath, puWrite) then
    Exit(MakeError(peRuntime, 'cannot open "' + APath + '" for writing: outside the sandbox root'));
  // A FIFO's open blocks in the kernel past every ceiling, a device's read
  // waits on a person: asked before any mode opens it (round 11).
  if IoSpecialKind(APath) <> '' then
    Exit(MakeError(peRuntime, 'cannot open "' + APath + '": not a file but a FIFO, a socket or a device'));
  // Reset the slot field by field -- FillChar over a record holding a managed
  // string would zero the reference without releasing it.
  FChannels[ANum].Stream := nil;
  FChannels[ANum].Buf := '';
  FChannels[ANum].Pos := 1;
  FChannels[ANum].BufStart := 0;
  FChannels[ANum].Mode := fmode;
  try
    case fmode of
      cmInput:
        begin
          if not FileExists(APath) then
            Exit(MakeError(peRuntime, 'cannot open "' + APath + '" for input: no such file'));
          // Streamed, not slurped: the file stays open and is read a window at a
          // time, so a file larger than memory is still readable.
          FChannels[ANum].Stream := OpenToRead(APath);
        end;
      cmOutput:
        // fmCreate ALONE takes an exclusive share on Windows and nothing at all on
        // Linux, so `open f$ for input as #1 : open f$ for output as #4` errored on
        // one platform and worked on the other. Denying other WRITERS while still
        // letting readers in matches what an output channel means, and makes the
        // two platforms answer the same.
        FChannels[ANum].Stream := TFileStream.Create(APath, fmCreate or fmShareDenyWrite);
      cmAppend:
        begin
          if FileExists(APath) then
          begin
            FChannels[ANum].Stream := TFileStream.Create(APath, fmOpenReadWrite or fmShareDenyWrite);
            FChannels[ANum].Stream.Seek(0, soEnd);
          end
          else
            FChannels[ANum].Stream := TFileStream.Create(APath, fmCreate or fmShareDenyWrite);
        end;
      cmBinary:
        begin
          // Read/write and positionable; created empty if it does not exist yet.
          if FileExists(APath) then
            FChannels[ANum].Stream := TFileStream.Create(APath, fmOpenReadWrite or fmShareDenyWrite)
          else
            FChannels[ANum].Stream := TFileStream.Create(APath, fmCreate or fmShareDenyWrite);
        end;
    end;
    FChannels[ANum].Open := True;
  except
    on E: Exception do
      Result := MakeError(peRuntime, 'cannot open "' + APath + '": ' + E.Message);
  end;
end;

{ Pull more bytes from disk onto the end of the window. False at end of file.

  HOW MUCH IS THE WHOLE OF THE COST MODEL, and it was one 64 KB chunk per call
  appended with `Buf := Buf + chunk` -- a copy of everything the window held, per
  chunk. A read that needs N bytes in the window at once (one long line, one long
  field, one big input$) therefore copied about N^2 / 128 KB bytes inside ONE VM
  instruction: a 32 MB line took 6.2 s and a 64 MB one 28 s, while the same bytes
  as 1 MB input$ calls took 0.08 s (tests/suite/81_chan_read_linear.bas).

  Now a call reads AT LEAST what the window already holds, so a run that keeps
  needing more doubles the window each time and the copying sums to O(N); and a
  caller that knows its need (ChanEnsure, for input$) passes it as AWant and gets
  it in one read. The read is sized in place -- SetLength, then the stream writes
  straight into the tail -- and is never larger than what the file has left past
  the stream's position, so input$(2^30, #n) on a small file does not allocate a
  gigabyte. A chunk is still the floor: a file that grows while it is open (a
  channel is a live view) is still noticed.

  The window can now stand at up to about twice the longest run being read, where
  it was that run plus one chunk; it is still bounded by the run, never by the
  file. The consumed prefix is dropped first, as before. }
function TPhosphorVM.ChanMore(ANum: Integer; AWant: Int64): Boolean;
var held, got: Integer; want, left: Int64;
begin
  Result := False;
  if FChannels[ANum].Stream = nil then Exit;
  // Drop what has already been consumed before growing, so the window stays small.
  if FChannels[ANum].Pos > 1 then
  begin
    Inc(FChannels[ANum].BufStart, FChannels[ANum].Pos - 1);
    Delete(FChannels[ANum].Buf, 1, FChannels[ANum].Pos - 1);
    FChannels[ANum].Pos := 1;
  end;
  held := Length(FChannels[ANum].Buf);
  want := AWant;
  if want < held then want := held;            // geometric: never less than held
  if want > ChanChunk then
  begin
    left := FChannels[ANum].Stream.Size - FChannels[ANum].Stream.Position;
    if want > left then want := left;          // no further than the file goes
  end;
  if want < ChanChunk then want := ChanChunk;
  // A string's length is an Integer. A window that cannot grow is the end of what
  // this read can see -- the same answer a 2 GB run always got.
  if want > Int64(High(Integer)) - held - 16 then
    want := Int64(High(Integer)) - held - 16;
  if want <= 0 then Exit;
  SetLength(FChannels[ANum].Buf, held + Integer(want));
  got := FChannels[ANum].Stream.Read(FChannels[ANum].Buf[held + 1], Integer(want));
  if got < 0 then got := 0;
  SetLength(FChannels[ANum].Buf, held + got);
  Result := got > 0;
end;

{ True once ANeed unconsumed bytes are in the window (or the file ran out). The
  shortfall is handed to ChanMore, so a big input$ is one read, not N/64 KB. }
function TPhosphorVM.ChanEnsure(ANum, ANeed: Integer): Boolean;
var avail: Integer;
begin
  avail := Length(FChannels[ANum].Buf) - FChannels[ANum].Pos + 1;
  while avail < ANeed do
  begin
    if not ChanMore(ANum, Int64(ANeed) - avail) then Break;
    avail := Length(FChannels[ANum].Buf) - FChannels[ANum].Pos + 1;
  end;
  Result := avail >= ANeed;
end;

{ The logical file offset of the next byte to be read (0-based). }
function TPhosphorVM.ChanCursor(ANum: Integer): Int64;
begin
  Result := FChannels[ANum].BufStart + FChannels[ANum].Pos - 1;
end;

{ Move the read/write cursor. APos is 1-BASED, like every other index in the
  language: seek #n, 1 is the first byte, and `seek #n, loc(n)` is a no-op. }
function TPhosphorVM.ChanSeek(ANum: Integer; APos: Int64): TPhosphorError;
begin
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  // Every other channel primitive checks the mode; this one did not, so SEEK
  // repositioned an APPEND channel and the next PRINT # overwrote in place. An
  // append-only log lost its first bytes, silently, with exit code 0. OUTPUT and
  // APPEND are write-only and append-only by contract (see the mode table above);
  // BINARY is read/write and positionable, and positioning a read is harmless.
  if not (FChannels[ANum].Mode in [cmInput, cmBinary]) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) +
      ' is not open for random access (only INPUT and BINARY can seek)'));
  if APos < 1 then
    Exit(MakeError(peRuntime, 'seek: position must be 1 or more'));
  Result := NoError();
  try
    FChannels[ANum].Stream.Position := APos - 1;
    FChannels[ANum].Buf := '';
    FChannels[ANum].Pos := 1;
    FChannels[ANum].BufStart := APos - 1;
  except
    on E: Exception do
      Result := MakeError(peRuntime, 'seek failed: ' + E.Message);
  end;
end;

function TPhosphorVM.ChanClose(ANum: Integer): TPhosphorError;
begin
  Result := NoError();
  // No sentinel here any more. `ANum < 0 means close everything` was an internal
  // convention that a USER-supplied number could reach: `close #n%` with n% gone
  // negative closed every open channel and reported success, so a program that
  // computes its channel numbers lost every file it was midway through writing.
  // The bare CLOSE calls CloseAllChannels directly instead.
  if not ValidChannel(ANum) then
    Exit(MakeError(peRuntime, 'file number #' + IntToStr(ANum) + ' is out of range'));
  if not FChannels[ANum].Open then Exit;   // closing an unopened channel is a no-op
  FChannels[ANum].Stream.Free;
  FChannels[ANum].Stream := nil;
  FChannels[ANum].Buf := '';
  FChannels[ANum].Open := False;
end;

function TPhosphorVM.ChanWrite(ANum: Integer; const S: String): TPhosphorError;
begin
  Result := NoError();
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  if FChannels[ANum].Mode = cmInput then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is open for input, not output'));
  if Length(S) = 0 then Exit;
  if FChannels[ANum].Mode = cmBinary then
  begin
    // Overwrite AT THE CURSOR. Reads buffer ahead, so the stream position may sit
    // past it; put the stream back on the logical cursor, write, then drop the
    // stale window and let the cursor follow the write.
    FChannels[ANum].Stream.Position := ChanCursor(ANum);
    FChannels[ANum].Stream.WriteBuffer(S[1], Length(S));
    FChannels[ANum].Buf := '';
    FChannels[ANum].Pos := 1;
    FChannels[ANum].BufStart := FChannels[ANum].Stream.Position;
    Exit;
  end;
  FChannels[ANum].Stream.WriteBuffer(S[1], Length(S));
end;

function TPhosphorVM.ChanField(ANum, ATypeCode: Integer; out V: TValue): TPhosphorError;
var field: String; i, n, off, phase: Integer; c: Char; found, quoted, more: Boolean;
begin
  V := Default(TValue);
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  if not (FChannels[ANum].Mode in [cmInput, cmBinary]) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open for input'));
  { Read ahead until the window holds EVERYTHING NextFieldStr WILL CONSUME: the
    blanks before the field, the field, the blanks after it, and the byte after
    those -- the separator comma it takes, or the first byte of whatever comes
    next -- or until the file ends.

    THE LAST PART WAS MISSING until 2026-10-09, and it is a phantom field. The
    scan stopped at the field's terminator, but NextFieldStr goes on past it: it
    skips the trailing blanks and takes ONE comma. When the terminator or those
    blanks were the last bytes of the window, the comma was not in it yet, so it
    was left behind and the next INPUT read it as an EMPTY field -- "a ,b" with
    the blank on the window's last byte came back as "a", "" and "b", and every
    later field was one place out. A CRLF after the file's last field did the
    same at the end. tests/classic/20_input_field_window.bas places twelve
    shapes on every offset around four window edges.

    EACH PASS RESUMES WHERE THE LAST ONE STOPPED. Rescanning from the cursor
    after every ChanMore made a field N bytes long cost about N / 64 KB scans
    -- quadratic inside one INPUT (tests/suite/81_chan_read_linear.bas). So the
    scan is a small state machine whose position is an OFFSET from the cursor,
    `off`, and whose `phase` says what it is reading: 0 the blanks before the
    field, 1 the field (quoted or not), 2 the blanks after it. ChanMore drops
    the consumed prefix and moves the cursor to 1, which moves every index but
    no offset from the cursor, so the state stays true across a refill.

    A QUOTE AS THE LAST BYTE OF THE WINDOW DECIDES NOTHING. It closes the field,
    or it is the first half of a "" escape whose second half has not been read
    yet; an older scan called it a close, and an escape that straddled the
    window boundary split the field there. It is looked at again once the next
    byte is in -- and at the end of the file it is a close, as NextFieldStr
    reads it. }
  off := 0;
  phase := 0;
  quoted := False;
  repeat
    found := False;
    more := False;
    n := Length(FChannels[ANum].Buf);
    i := FChannels[ANum].Pos + off;
    while (i <= n) and not (found or more) do
    begin
      c := FChannels[ANum].Buf[i];
      case phase of
        0: if (c = ' ') or (c = #9) or (c = #13) or (c = #10) then Inc(i)
           else
           begin
             phase := 1;
             quoted := c = '"';
             if quoted then Inc(i);           // past the opening quote
           end;
        1: if quoted then
           begin
             if c <> '"' then Inc(i)
             else if i = n then more := True  // undecided: see above
             else if FChannels[ANum].Buf[i + 1] = '"' then Inc(i, 2)
             else begin Inc(i); phase := 2; end;   // past the closing quote
           end
           else if (c = ',') or (c = ' ') or (c = #9) or (c = #13) or (c = #10) then
             phase := 2                       // the terminator is phase 2's to read
           else
             Inc(i);
        2: if (c = ' ') or (c = #9) or (c = #13) or (c = #10) then Inc(i)
           else found := True;                // the comma, or what follows: in hand
      end;
    end;
    off := i - FChannels[ANum].Pos;
    if found then Break;
  until not ChanMore(ANum, 0);
  field := NextFieldStr(FChannels[ANum].Buf, FChannels[ANum].Pos, True);
  Result := CoerceField(field, ATypeCode, V);
end;

function TPhosphorVM.ChanLine(ANum: Integer; out S: String): TPhosphorError;
var p, n, start, scanned: Integer; found: Boolean;
begin
  S := '';
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  if not (FChannels[ANum].Mode in [cmInput, cmBinary]) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open for input'));
  Result := NoError();
  // Read ahead until the window holds a line terminator (or the file ends), so a
  // line spanning a chunk boundary still comes back whole. Each pass starts where
  // the last one stopped -- `scanned` bytes past the cursor, an offset ChanMore's
  // shift leaves true -- instead of rescanning the whole line after every read,
  // which made one long LINE INPUT quadratic (see ChanMore and ChanField).
  scanned := 0;
  repeat
    found := False;
    for p := FChannels[ANum].Pos + scanned to Length(FChannels[ANum].Buf) do
      if (FChannels[ANum].Buf[p] = #10) or (FChannels[ANum].Buf[p] = #13) then
        begin found := True; Break; end;
    if found then Break;
    scanned := Length(FChannels[ANum].Buf) - FChannels[ANum].Pos + 1;
  until not ChanMore(ANum, 0);
  n := Length(FChannels[ANum].Buf);
  p := FChannels[ANum].Pos;
  start := p;
  // Scan to the terminator, then take the run with ONE Copy. Appending byte by
  // byte re-encodes any byte >= 128 through the UTF-8 codepage and lands it as
  // '?', silently destroying binary and Latin-1 data.
  while (p <= n) and (FChannels[ANum].Buf[p] <> #10) and (FChannels[ANum].Buf[p] <> #13) do Inc(p);
  S := Copy(FChannels[ANum].Buf, start, p - start);
  // Step over the line terminator (CR, LF, or CRLF). If the CR was the last byte
  // the window held, the LF has not been read yet: commit the position, pull the
  // next chunk, and look again. Without this the pair was split, the LF began the
  // next read, and a two-line file came back as three.
  if (p <= n) and (FChannels[ANum].Buf[p] = #13) then
  begin
    Inc(p);
    if p > n then
    begin
      FChannels[ANum].Pos := p;
      if ChanMore(ANum, 0) then
      begin
        p := FChannels[ANum].Pos;
        n := Length(FChannels[ANum].Buf);
      end;
    end;
  end;
  if (p <= n) and (FChannels[ANum].Buf[p] = #10) then Inc(p);
  FChannels[ANum].Pos := p;
end;

function TPhosphorVM.ChanChars(ANum, ACount: Integer; out S: String): TPhosphorError;
var avail: Integer;
begin
  S := '';
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  if not (FChannels[ANum].Mode in [cmInput, cmBinary]) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open for input'));
  Result := NoError();
  if ACount <= 0 then Exit;
  ChanEnsure(ANum, ACount);                  // pull what the request needs
  avail := Length(FChannels[ANum].Buf) - FChannels[ANum].Pos + 1;
  if avail <= 0 then Exit;
  if ACount > avail then ACount := avail;     // a short read at end of file
  S := Copy(FChannels[ANum].Buf, FChannels[ANum].Pos, ACount);
  Inc(FChannels[ANum].Pos, ACount);
end;

function TPhosphorVM.ChanEof(ANum: Integer; out B: Boolean): TPhosphorError;
begin
  B := True;
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  if not (FChannels[ANum].Mode in [cmInput, cmBinary]) then
    Exit(MakeError(peRuntime, 'eof() needs a file open for input or binary'));
  Result := NoError();
  B := not ChanEnsure(ANum, 1);   // nothing buffered AND nothing left on disk
end;

function TPhosphorVM.ChanLof(ANum: Integer; out N: Int64): TPhosphorError;
begin
  N := 0;
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  Result := NoError();
  N := FChannels[ANum].Stream.Size;   // live size, every mode
end;

function TPhosphorVM.ChanLoc(ANum: Integer; out N: Int64): TPhosphorError;
begin
  N := 0;
  if not (ValidChannel(ANum) and FChannels[ANum].Open) then
    Exit(MakeError(peRuntime, 'file #' + IntToStr(ANum) + ' is not open'));
  Result := NoError();
  // 1-BASED, like every other position in the language: the number of the next
  // byte to be read or written, so `seek #n, loc(n)` changes nothing.
  if FChannels[ANum].Mode in [cmInput, cmBinary] then
    N := ChanCursor(ANum) + 1           // the logical cursor, not the read-ahead
  else
    N := FChannels[ANum].Stream.Position + 1;
end;

// --- PRINT USING formatter ---------------------------------------------------
// A classic-BASIC subset: numeric fields of '#' digit positions with optional
// '.' decimals, ',' grouping, a leading '+' or '$$'/'**', and a trailing '+'/'-';
// string fields '&' (whole), '!' (first char) and '\ \' (fixed width); '_' escapes
// the next literal character. Values fill fields left to right; if values remain
// after the format ends and it held at least one field, the format repeats.
function GroupThousands(const Digits: String): String;
var i, c, w: Integer;
begin
  // Sized up front and filled from the right. The old shape prepended one CHAR at a
  // time, which is both the codepage hazard and quadratic; digits are ASCII so
  // nothing was corrupted, but the rule against concatenating a Char is absolute
  // here so that the check enforcing it needs no exceptions.
  if Digits = '' then Exit('');
  w := Length(Digits) + (Length(Digits) - 1) div 3;
  SetLength(Result, w);
  c := 0;
  for i := Length(Digits) downto 1 do
  begin
    Result[w] := Digits[i];
    Dec(w);
    Inc(c);
    if (c mod 3 = 0) and (i > 1) then
    begin
      Result[w] := ',';
      Dec(w);
    end;
  end;
end;

{ THE DIGITS OF A DOUBLE, EXACTLY. Every finite Double is m * 2^e with an integer
  m below 2^53, so it has a finite decimal expansion, and this produces all of it:
  ADigits holds the significant digits with no leading zero ('0' for zero), and
  APoint says how many of them stand before the decimal point (zero or negative
  when the value is below 0.1). AV must be finite and not negative.

  Arithmetic is on base-10^9 limbs, least significant first. A power of two is
  applied 2^30 at a time and a power of five 5^13 at a time, so a limb times the
  multiplier plus the carry stays below 2^63: (10^9 - 1) * 5^13 + 5^13 is about
  1.22e18. The largest Double needs 309 digits and the smallest subnormal 751
  significant ones -- m * 5^1074 -- which is 86 limbs at the outside. }
procedure ExactDecimalDigits(AV: Double; out ADigits: String; out APoint: Integer);
const
  LimbBase = 1000000000;
var
  bits, m, carry, t, mul: QWord;
  e, expField, n, i, step: Integer;
  limbs: array of QWord;
  part: String;

  procedure MulSmall(AMul: QWord);
  var j: Integer;
  begin
    carry := 0;
    for j := 0 to n - 1 do
    begin
      t := limbs[j] * AMul + carry;
      limbs[j] := t mod LimbBase;
      carry := t div LimbBase;
    end;
    while carry > 0 do
    begin
      if n = Length(limbs) then SetLength(limbs, n * 2 + 4);
      limbs[n] := carry mod LimbBase;
      carry := carry div LimbBase;
      Inc(n);
    end;
  end;

begin
  Move(AV, bits, SizeOf(bits));
  expField := Integer((bits shr 52) and $7FF);
  m := bits and QWord($000FFFFFFFFFFFFF);
  if expField = 0 then
    e := -1074                                    // subnormal (or zero)
  else
  begin
    m := m or (QWord(1) shl 52);
    e := expField - 1075;
  end;
  if m = 0 then
  begin
    ADigits := '0';
    APoint := 1;
    Exit;
  end;
  // Fewer factors to apply, same value: m * 2^e with the twos moved out of m.
  while ((m and 1) = 0) and (e < 0) do
  begin
    m := m shr 1;
    Inc(e);
  end;
  SetLength(limbs, 8);
  n := 0;
  while m > 0 do
  begin
    limbs[n] := m mod LimbBase;
    m := m div LimbBase;
    Inc(n);
  end;
  if e > 0 then
  begin
    i := e;
    while i > 0 do
    begin
      if i > 30 then step := 30 else step := i;
      MulSmall(QWord(1) shl step);
      Dec(i, step);
    end;
  end
  else if e < 0 then
  begin
    // m / 2^k = m * 5^k / 10^k: the digits of m * 5^k, with the point k from the right.
    i := -e;
    while i > 0 do
    begin
      if i > 13 then step := 13 else step := i;
      mul := 1;
      while step > 0 do begin mul := mul * 5; Dec(step); Dec(i); end;
      MulSmall(mul);
    end;
  end;
  ADigits := IntToStr(limbs[n - 1]);
  for i := n - 2 downto 0 do
  begin
    part := IntToStr(limbs[i]);
    ADigits := ADigits + StringOfChar('0', 9 - Length(part)) + part;
  end;
  if e >= 0 then APoint := Length(ADigits) else APoint := Length(ADigits) + e;
end;

{ A NON-NEGATIVE FINITE DOUBLE AS FIXED-POINT TEXT WITH EXACTLY AFrac DECIMALS,
  never an exponent. The rule, which docs/language-reference.md states for PRINT
  USING:

    the digits are the value's own, up to its 17th significant digit -- the
    precision that tells every Double apart -- and every position past that
    prints as 0; the value is rounded ONCE, half away from zero, at whichever
    comes first: the 17th significant digit or the field's last decimal.

  This is the convention 1e16 .. 1e255 already printed with (FPC's ffFixed at
  precision 18 gave 17 significant digits and zeros), carried to the whole range.
  It replaced FloatToStrF, which from 1e256 up answers in EXPONENT form -- the
  caller then split "1.0E+300" at its '.' and printed 1, with no overflow mark --
  and which caps the decimals at 18, so a field with 25 '#' after the point got
  18 of them. The value is computed exactly (ExactDecimalDigits), so the rounding
  is of the real binary value: 2.675 is 2.67499999999999982236431605997495353221893310546875
  and rounds to 2.67 at two decimals. }
function FixedPointText(AV: Double; AFrac: Integer): String;
var
  dg: String;
  p, cut, keep, i: Integer;
  up: Boolean;
begin
  ExactDecimalDigits(AV, dg, p);
  // The smallest place kept, as a power of ten: the 17th significant digit's,
  // or the last decimal's, whichever is the coarser.
  cut := p - 17;
  if cut < -AFrac then cut := -AFrac;
  keep := p - cut;                       // how many leading digits survive
  if keep < Length(dg) then
  begin
    if keep < 0 then
    begin
      dg := '';                          // below half of the last place: zero
      up := False;
    end
    else
    begin
      up := dg[keep + 1] >= '5';         // half away from zero: one digit decides
      SetLength(dg, keep);
    end;
    if up then
    begin
      i := keep;
      while (i >= 1) and (dg[i] = '9') do
      begin
        dg[i] := '0';
        Dec(i);
      end;
      if i >= 1 then
        dg[i] := Succ(dg[i])
      else
      begin
        dg := '1' + dg;                  // 999.. carried into a new leading digit
        Inc(p);
      end;
    end;
    if dg = '' then
    begin
      dg := '0';
      p := 1;
    end;
  end;
  if p <= 0 then
  begin
    dg := StringOfChar('0', 1 - p) + dg;   // a leading 0 before the point
    p := 1;
  end;
  if Length(dg) < p + AFrac then
    dg := dg + StringOfChar('0', p + AFrac - Length(dg));
  Result := Copy(dg, 1, p);
  if AFrac > 0 then Result := Result + '.' + Copy(dg, p + 1, AFrac);
end;

{ ONE NUMERIC FIELD OF A PRINT USING FORMAT, as the scanner cut it. }
type
  TUsingField = record
    Lead: Boolean;        // a '+' written first, before any fill
    PlusAfter: Boolean;   // a '+' written after the fill ("$$+", "**+")
    Dollar: Boolean;      // '$$' or '**$': a floating '$'
    StarFill: Boolean;    // '**' or '**$': pad with '*'
    Grouping: Boolean;    // an interior ','
    Point: Boolean;       // a decimal point, which always has a '#' after it
    NDig: Integer;        // '#' before the point
    Width: Integer;       // columns before the point (or the whole field), trailing sign excluded
    Frac: Integer;        // '#' after the point
    TrailPlus, TrailMinus: Boolean;
  end;

{ THE GRAMMAR OF A NUMERIC FIELD -- the one docs/decisions.md writes down, and
  the only place it lives:

    [+] [ **$ | $$ | ** ] [+]  digits  [ . #... ]  [ + | - ]

  * one sign mark at most: a '+' before or after the fill, or a trailing '+'
    or '-' -- once a leading '+' is taken, a '+' or '-' after the field is text;
  * digits are '#' and ','; a ',' (or a run of them) belongs to the field only
    after a digit position (a '#' or the fill) and before another '#' or the
    field's point -- so "##, ##" is two fields with a comma between them;
  * the point belongs to the field only when a '#' follows it, so a sentence
    may end in "###.##." and "###." is "###" and then a '.';
  * a field holds at least one '#', a fill or a point: a bare '+' is text.

  Answers False, with nothing consumed, when no field starts at AStart; else
  True with AEnd one past the field.

  Until 2026-10-09 (round 3) the START condition and the CONSUMER were two
  different grammars. A field could start only at '#', '+', '$$' or '**', so
  ".##" was a literal '.' and then an integer field -- 0.78 printed ". 1", a
  different number with no '%'. The start condition took '+' before '$$' or
  '**', but the consumer skipped '$$'/'**' only BEFORE a '+', so "+$$##.##"
  became a zero-width '+' field that printed its value as an overflow ("%+5")
  and a second field that took the NEXT value: every later field shifted. The
  consumer also took every '#', ',' and '.' in a run, so "**$" split in two,
  the period ending "Total ###.##." vanished into the field, and the comma in
  "##, ##" became grouping. Cutting and laying out now read the same record. }
function ScanUsingField(const Fmt: String; AStart: Integer; out F: TUsingField;
  out AEnd: Integer): Boolean;
var
  n, j, k: Integer;
  fill: Boolean;
begin
  F := Default(TUsingField);
  n := Length(Fmt);
  j := AStart;
  AEnd := AStart;
  if (j <= n) and (Fmt[j] = '+') then
  begin
    F.Lead := True;
    Inc(j);
  end;
  fill := True;
  if (j + 2 <= n) and (Fmt[j] = '*') and (Fmt[j + 1] = '*') and (Fmt[j + 2] = '$') then
  begin
    F.StarFill := True; F.Dollar := True; Inc(j, 3);
  end
  else if (j + 1 <= n) and (Fmt[j] = '$') and (Fmt[j + 1] = '$') then
  begin
    F.Dollar := True; Inc(j, 2);
  end
  else if (j + 1 <= n) and (Fmt[j] = '*') and (Fmt[j + 1] = '*') then
  begin
    F.StarFill := True; Inc(j, 2);
  end
  else
    fill := False;
  if fill and (not F.Lead) and (j <= n) and (Fmt[j] = '+') then
  begin
    F.PlusAfter := True;
    Inc(j);
  end;
  while j <= n do
  begin
    if Fmt[j] = '#' then
    begin
      Inc(F.NDig);
      Inc(j);
    end
    else if (Fmt[j] = ',') and ((F.NDig > 0) or fill) then
    begin
      k := j;
      while (k <= n) and (Fmt[k] = ',') do Inc(k);
      if (k <= n) and ((Fmt[k] = '#') or
                       ((Fmt[k] = '.') and (k < n) and (Fmt[k + 1] = '#'))) then
      begin
        F.Grouping := True;
        j := k;
      end
      else
        Break;
    end
    else
      Break;
  end;
  F.Width := j - AStart;
  if (j < n) and (Fmt[j] = '.') and (Fmt[j + 1] = '#') then
  begin
    F.Point := True;
    Inc(j);
    while (j <= n) and (Fmt[j] = '#') do
    begin
      Inc(F.Frac);
      Inc(j);
    end;
  end;
  if (F.NDig = 0) and (not fill) and (not F.Point) then Exit(False);
  if (not F.Lead) and (not F.PlusAfter) and (j <= n) then
  begin
    if Fmt[j] = '+' then begin F.TrailPlus := True; Inc(j); end
    else if Fmt[j] = '-' then begin F.TrailMinus := True; Inc(j); end;
  end;
  AEnd := j;
  Result := True;
end;

function FormatNumericField(const F: TUsingField; const V: TValue): String;
var
  core, intPartStr, fracPartStr, numText, leftSign, trailSignStr, dollarStr, intField: String;
  pad, dotPos2: Integer;
  neg: Boolean;
  av: Double;
  padChar: Char;
begin
  // The integer field width (F.Width) is the count of positions the format
  // devotes to the integer part -- including any '+', '$$', '**$' or '**' and
  // grouping commas, but not a trailing sign -- so the sign or floating '$'
  // occupies a real column.
  if F.StarFill then padChar := '*' else padChar := ' ';
  av := AsDouble(V);
  { `av < 0` IS AN ORDERED COMPARISON and PRINT USING is reached with whatever the
    program -- or a host, through CallFunction -- put in the value. A NaN operand
    raises EInvalidOp here, inside opPrintUsing, outside any try/except; see
    NonFinite. A non-finite value has no digits to lay out anyway, so it takes the
    text PRINT would give it and the field's own padding, and never meets a
    comparison at all. }
  if IsNan(av) or IsInfinite(av) then
  begin
    core := ValToStr(V);
    pad := F.Width - Length(core);
    if pad >= 0 then Result := StringOfChar(padChar, pad) + core
    else Result := '%' + core;      // overflow: the classic leading '%'
    Exit;
  end;
  { AN int% IS LAID OUT FROM ITS OWN DIGITS, for the same reason str$ grew a ':%'
    slot: AsDouble above is a widening, and above 2^53 the Double has already
    lost the low digits before any formatter sees it.

      row% = 1234567890123456789
      println using "####################"; row%   ->  1234567890123456800

    while `println row%` printed all nineteen digits correctly. The field is
    twenty columns wide and the value fits; nothing overflowed and nothing was
    reported -- three digits were simply replaced. IntToStr of the Int64 is the
    exact primitive the rest of the engine already uses for vkInt.

    The sign is taken from the INTEGER, and the magnitude by dropping the minus
    from its text rather than by Abs(): Abs(Low(Int64)) has no Int64 result. }
  if V.Kind = vkInt then
  begin
    neg := V.Int < 0;
    numText := IntToStr(V.Int);
    if neg then Delete(numText, 1, 1);
    if F.Frac > 0 then numText := numText + '.' + StringOfChar('0', F.Frac);
  end
  else
  begin
    neg := av < 0;
    numText := FixedPointText(Abs(av), F.Frac);
  end;
  dotPos2 := Pos('.', numText);
  if dotPos2 = 0 then begin intPartStr := numText; fracPartStr := ''; end
  else begin intPartStr := Copy(numText, 1, dotPos2 - 1); fracPartStr := Copy(numText, dotPos2 + 1, MaxInt); end;
  if F.Grouping then intPartStr := GroupThousands(intPartStr);
  { NO DIGIT POSITION BEFORE THE POINT (".##", "+.##"): a value below 1 shows no
    leading 0 -- the classic rule is that a digit position before the point is
    always filled, with 0 if need be, and this field has none. A fill counts as
    positions ("$$.##" is "$0.78"). A value of 1 or more still prints all its
    digits, after the overflow '%'. }
  if F.Point and (F.NDig = 0) and (not F.Dollar) and (not F.StarFill) and
     (intPartStr = '0') then
    intPartStr := '';

  leftSign := ''; trailSignStr := '';
  if F.TrailPlus then begin if neg then trailSignStr := '-' else trailSignStr := '+'; end
  else if F.TrailMinus then begin if neg then trailSignStr := '-' else trailSignStr := ' '; end
  else if F.Lead or F.PlusAfter then begin if neg then leftSign := '-' else leftSign := '+'; end
  else if neg then leftSign := '-';
  if F.Dollar then dollarStr := '$' else dollarStr := '';

  // A '+' written before the fill prints before the '$' ("+$$" -> "+$5.00");
  // otherwise the '$' floats outside the sign, as "$$+" and "$$" always printed.
  if F.Lead then core := leftSign + dollarStr + intPartStr
  else core := dollarStr + leftSign + intPartStr;
  pad := F.Width - Length(core);
  if pad >= 0 then intField := StringOfChar(padChar, pad) + core
  else intField := '%' + core;   // overflow: the classic leading '%'

  Result := intField;
  if F.Point then Result := Result + '.' + fracPartStr;
  Result := Result + trailSignStr;
end;

function ValFieldStr(const V: TValue): String;
begin
  if V.Kind = vkString then Result := V.Str else Result := ValToStr(V);
end;

function FormatUsing(const Fmt: String; const Vals: array of TValue): String;
var
  i, j, n, vi: Integer;
  sv: String;
  fld: TUsingField;
  width, svLen: Integer;
  fieldSeen: Boolean;

  function NextVal: TValue;
  begin
    if vi <= High(Vals) then begin Result := Vals[vi]; Inc(vi); end
    else begin Result := ValInt(0); Inc(vi); end;
  end;

begin
  Result := '';
  n := Length(Fmt);
  vi := 0;
  fieldSeen := False;
  i := 1;
  while i <= n do
  begin
    // numeric field?
    // ONE grammar cuts the field and lays it out: see ScanUsingField.
    if ScanUsingField(Fmt, i, fld, j) then
    begin
      Result := Result + FormatNumericField(fld, NextVal());
      fieldSeen := True;
      i := j;
    end
    else if Fmt[i] = '&' then
    begin
      Result := Result + ValFieldStr(NextVal());
      fieldSeen := True;
      Inc(i);
    end
    else if Fmt[i] = '!' then
    begin
      sv := ValFieldStr(NextVal());
      // Copy(), not sv[1]: a Char carries this unit's codepage into the
      // concatenation and destroys any byte >= 128. A one-character SLICE does not.
      { AND THE SLICE IS ONE CHARACTER, NOT ONE BYTE. Copy(sv,1,1) took the LEAD
        BYTE of a two-byte character -- `print using "[!]"; "ecole"` with an
        accented e wrote 5B C3 5D, a lone 0xC3 between the brackets. The comment
        above was right that a Char must not be concatenated and wrong that a
        one-byte Copy is therefore safe: docs/language-reference.md#print-using--formatted-output defines
        '!' as "its first character", and stdout gets raw bytes, so the pipe or
        the file was left holding half a codepoint. }
      if sv <> '' then Result := Result + Utf8Left(sv, 1) else Result := Result + ' ';
      fieldSeen := True;
      Inc(i);
    end
    else if Fmt[i] = '\' then
    begin
      // '\' ... '\' -- a fixed-width string field of (2 + inner spaces) columns.
      j := i + 1;
      while (j <= n) and (Fmt[j] <> '\') do Inc(j);
      if j <= n then
      begin
        width := j - i + 1;
        sv := ValFieldStr(NextVal());
        { COLUMNS ARE CHARACTERS. Measuring and cutting this field with Length()
          and Copy() did both halves wrong at once: a value longer than the field
          was truncated MID-CODEPOINT (`\  \` with an accented "cafe" emitted
          "caf" + a lone 0xC3), and a value shorter than it was padded by BYTES,
          so a four-character accented cell got one pad space where its
          four-character ASCII neighbour got two and every table with an accent
          in it came out ragged. rtab$ -- the same job, one function away in
          StrLib -- has always padded to CpLen; this now agrees with it. }
        svLen := Utf8Len(sv);
        if svLen >= width then sv := Utf8Left(sv, width)
        else sv := sv + StringOfChar(' ', width - svLen);
        Result := Result + sv;
        fieldSeen := True;
        i := j + 1;
      end
      else
        begin Result := Result + Copy(Fmt, i, 1); Inc(i); end;   // an unpaired '\' is literal
    end
    else if (Fmt[i] = '_') and (i < n) then
    begin
      Result := Result + Copy(Fmt, i + 1, 1);   // '_' escapes the next character literally
      Inc(i, 2);
    end
    else
    begin
      Result := Result + Copy(Fmt, i, 1);
      Inc(i);
    end;
    // reached the end with values to spare and fields to reuse: repeat the format
    if (i > n) and fieldSeen and (vi <= High(Vals)) then
      i := 1;
  end;
end;

function SignatureOf(const AName: String; const AArgs: array of TValue): String;
var
  i: Integer;
begin
  Result := AName + ':';
  for i := 0 to High(AArgs) do
    Result := Result + TPhosphorRegistry.CodeOf(AArgs[i].Kind);
end;

{ `f takes 1 to 3 arguments, and was given 4`; '' when the program has no routine AName. }
function WrongCount(AProg: TProgram; const AName: String; AGiven: Integer): String;
var
  i, k, last, most, found: Integer;
  takes: String;
begin
  Result := '';
  if AProg = nil then Exit;
  most := -1;
  found := -1;
  for i := 0 to AProg.UserFuncCount - 1 do
    if SameText(AProg.UserFuncs[i].Name, AName) then
    begin
      if found < 0 then found := i;
      if AProg.UserFuncs[i].ParamCount > most then most := AProg.UserFuncs[i].ParamCount;
    end;
  if found < 0 then Exit;
  // `1`, `1 to 3`, `1 to 3 or 5`
  takes := '';
  k := 0;
  while k <= most do
  begin
    if AProg.FindUserFunc(AName, k) >= 0 then
    begin
      last := k;
      while AProg.FindUserFunc(AName, last + 1) >= 0 do Inc(last);
      if takes <> '' then takes := takes + ' or ';
      takes := takes + IntToStr(k);
      if last > k then takes := takes + ' to ' + IntToStr(last);
      k := last;
    end;
    Inc(k);
  end;
  Result := AProg.UserFuncSpelling(found) + ' takes ' + takes + ' argument';
  if takes <> '1' then Result := Result + 's';
  Result := Result + ', and was given ' + IntToStr(AGiven);
end;

{ What to say of a call that finds nothing. When the program has a routine of that name and
  the library has none, the count of arguments is what is wrong. }
function NoFunction(AProg: TProgram; AReg: TPhosphorRegistry; const AName: String;
                    const AArgs: array of TValue): String;
begin
  Result := '';
  if (AReg = nil) or not AReg.HasName(AName) then
    Result := WrongCount(AProg, AName, Length(AArgs));
  if Result = '' then Result := 'no function ' + SignatureOf(AName, AArgs);
end;

{ The clock is read when the line changes. It ticks every 1 to 16 ms, so one line's
  time is not exact; but a tick lands on a line as often as the program is there, and
  that is what adds up. The counts are exact. }
procedure TPhosphorVM.ProfileStep(APC, ALine: Integer);
var
  now: QWord;
begin
  if APC >= Length(FProfSteps) then Exit;
  Inc(FProfSteps[APC]);
  if ALine = FProfLine then Exit;
  now := GetTickCount64;
  Inc(FProfTicks[FProfPC], Int64(now - FProfTick));
  FProfTick := now;
  FProfPC := APC;
  FProfLine := ALine;
end;

function ByCost(const A, B: TProfileLine): Boolean;
begin
  if A.Steps <> B.Steps then Result := A.Steps > B.Steps
  else Result := A.Line < B.Line;
end;

procedure SortByCost(var A: TProfileLines; ALo, AHi: Integer);
var
  i, j: Integer;
  mid, swap: TProfileLine;
begin
  while ALo < AHi do
  begin
    i := ALo; j := AHi;
    mid := A[(ALo + AHi) div 2];
    repeat
      while ByCost(A[i], mid) do Inc(i);
      while ByCost(mid, A[j]) do Dec(j);
      if i <= j then
      begin
        swap := A[i]; A[i] := A[j]; A[j] := swap;
        Inc(i); Dec(j);
      end;
    until i > j;
    { The smaller half by recursion, so the depth is log2 of the line count. }
    if j - ALo < AHi - i then
    begin
      SortByCost(A, ALo, j);
      ALo := i;
    end
    else
    begin
      SortByCost(A, i, AHi);
      AHi := j;
    end;
  end;
end;

function TPhosphorVM.ProfileLines: TProfileLines;
var
  pc, n, k: Integer;
  ins: TInstr;
  slots: TNameIndex;
begin
  Result := nil;
  if Length(FProfSteps) = 0 then Exit;
  Inc(FProfTicks[FProfPC], Int64(GetTickCount64 - FProfTick));
  FProfTick := GetTickCount64;
  slots := TNameIndex.Create();
  try
    n := 0;
    for pc := 0 to High(FProfSteps) do
    begin
      if FProfSteps[pc] = 0 then Continue;
      ins := FProg.Instr(pc);
      k := slots.Find(IntToStr(ins.Line));
      if k < 0 then
      begin
        if n = Length(Result) then SetLength(Result, n * 2 + 64);
        k := n;
        slots.Put(IntToStr(ins.Line), k);
        Result[k].Line := ins.Line;
        Inc(n);
      end;
      Inc(Result[k].Steps, FProfSteps[pc]);
      Inc(Result[k].Ms, FProfTicks[pc]);
      { A line is passed as often as its busiest statement is started. }
      if (ins.Op = opStmt) and (FProfSteps[pc] > Result[k].Runs) then
        Result[k].Runs := FProfSteps[pc];
    end;
    SetLength(Result, n);
  finally
    slots.Free;
  end;
  SortByCost(Result, 0, High(Result));
end;

{ Arithmetic must not be able to kill the interpreter.

  FPC leaves the IEEE overflow trap UNMASKED, so an ordinary `x = x * 1.5` in a
  loop eventually raises a hardware EOverflow -- which is not an exception the
  engine can turn into an error value, because it unwinds straight past ExecFrom
  and out of the host. `10.0 ^ 200 * 10.0 ^ 200` aborted the process with exit
  217, and `on error goto` could not see it.

  Masking exOverflow makes that multiplication produce +Inf instead, which
  FiniteD then reports as a catchable Phosphor error at the operator that
  produced it. INVALID-OPERATION AND DIVIDE-BY-ZERO STAY UNMASKED on purpose: the
  finiteness invariant means Inf and NaN never enter the value space, so those
  traps should be unreachable -- and if one ever does fire, it should fire loudly
  rather than silently returning a wrong number.

  The mask is restored on the way out: the engine is embeddable, and a host's FPU
  configuration is the host's business, not ours. }
function TPhosphorVM.Run(AProg: TProgram): Boolean;
var
  i: Integer;
  savedMask: TFPUExceptionMask;
begin
  if FFaulted then
  begin
    LastError := MakeError(peFatal,
      'this interpreter took a fault and cannot run again; create a new one');
    ErrorLine := 0;
    Exit(False);
  end;
  UseProgram(AProg);
  FSP := 0;
  FCSP := 0;
  FFrameSP := 0;
  FDataPtr := 0;
  LastError := NoError();
  ErrorLine := 0;
  FErrHandler := -1;
  FErrHandlerMode := 0;
  FErrHandlerFuncIdx := 0;
  FErrHandlerLine := 0;
  FInHandler := False;
  FErrSaveValid := False;
  FHalted := False;
  FHaltedByDebug := False;
  FCallDepth := 0;
  FLimitFromInner := False;
  FErrCode := 0; FErrMsg := ''; FErrLine := 0;
  FFaultSeq := 0;                 // 0 is "no fault yet": the counter is bumped BEFORE use
  FErrStmtPC := 0; FErrStmtSP := 0; FErrStmtFrameSP := 0;
  FSteps := 0;
  FProfSteps := nil; FProfTicks := nil;
  if Profiling then
  begin
    SetLength(FProfSteps, AProg.Count);
    SetLength(FProfTicks, AProg.Count);
    FProfPC := 0; FProfLine := 0;
    FProfTick := GetTickCount64;
  end;
  FOutputBytes := 0;
  FStackLimit := False;
  FEveryStep := Length(FProfSteps) > 0;
  FStartTick := GetTickCount64;
  FHeapBase := GetFPCHeapStatus().CurrHeapUsed;
  FHeapBased := True;
  FHeapIdle := False;             // a fresh floor: no gap before it to credit
  FTrace := False;
  // The two per-run frame resets the step state machine's enumeration names. The
  // ARMING survives (a host arms once and debugs every run); the step does not.
  DebugBeginRun();
  CloseAllChannels();            // no file channel leaks between programs
  FInBuf := ''; FInPos := 1;
  FCharBuf := ''; FCharPos := 1;
  SetLength(FVars, AProg.VarCount);
  for i := 0 to AProg.VarCount - 1 do
    FVars[i] := DefaultValue(AProg.VarTypes[i]);
  savedMask := EnterFPU();
  // The first of three ExecFrom entries. See FExecDepth.
  Inc(FExecDepth); Inc(FExecEntries);
  try
    try
      Result := ExecFrom(0, -1);
    except
      // See ContainFaults. Only a STATE fault is contained, and only when the
      // host asked for it; anything else travels on exactly as it always did.
      on E: Exception do
        if FContainFaults and IsStateFault(E) then
          Result := ContainFault(E)
        else
          raise;
    end;
  finally
    Dec(FExecDepth);
    LeaveFPU(savedMask);
    HostGapMark();                 // the host has control again; see HostGapCredit
  end;
end;

function TPhosphorVM.RunFrom(AProg: TProgram; AStartPC: Integer): Boolean;
var
  i, had: Integer;
  savedMask: TFPUExceptionMask;
begin
  if FFaulted then
  begin
    LastError := MakeError(peFatal,
      'this interpreter took a fault and cannot run again; create a new one');
    ErrorLine := 0;
    Exit(False);
  end;
  UseProgram(AProg);
  LastError := NoError();
  ErrorLine := 0;
  // A fresh expression/call stack per line; everything else -- globals, handles,
  // open file channels, the DATA cursor, an installed ON ERROR handler -- persists,
  // which is the whole point of a session.
  FSP := 0;
  FCSP := 0;
  FFrameSP := 0;
  { AND A FRESH HALT. `end` ends the LINE that ran it, not the session: the prompt
    is still there and the person is still typing. Run cleared this and RunFrom did
    not, so `end` at the REPL poisoned every later line -- and did it almost
    invisibly, because opCall's post-call check (`if FHalted then Exit(True)`) makes
    the line abort at its FIRST LIBRARY CALL and report success. `println "x"` still
    worked; `println len("x")` printed nothing and answered rc 0. }
  FHalted := False;
  FHaltedByDebug := False;
  had := Length(FVars);
  if AProg.VarCount > had then
  begin
    SetLength(FVars, AProg.VarCount);
    for i := had to AProg.VarCount - 1 do
      FVars[i] := DefaultValue(AProg.VarTypes[i]);
  end;
  // Each line gets its own execution budget.
  FSteps := 0;
  FOutputBytes := 0;
  FStackLimit := False;
  FEveryStep := Length(FProfSteps) > 0;
  FStartTick := GetTickCount64;
  DebugBeginRun();               // see Run: the arming survives, the step does not
  { STEPS AND TIME DO NOT SURVIVE A LINE; MEMORY DOES. Each REPL line is its own
    run for the step counter and the clock, and re-sampling the base here made the
    memory ceiling mean nothing across a session: five lines each just under a
    256 MB ceiling reached 2575 MB and answered rc 0. The base is taken once, when
    the session starts, and ResetHandles-level teardown is what starts a new one. }
  { ...BUT WHAT THE HOST ADDED BETWEEN TWO LINES IS NOT THE SESSION'S. The base
    survives; it moves up by the heap that grew while the host had control. }
  if not FHeapBased then
  begin
    FHeapBase := GetFPCHeapStatus().CurrHeapUsed;
    FHeapBased := True;
    FHeapIdle := False;
  end
  else
    HostGapCredit();
  savedMask := EnterFPU();
  // The second of three ExecFrom entries. See FExecDepth.
  Inc(FExecDepth); Inc(FExecEntries);
  try
    try
      Result := ExecFrom(AStartPC, -1);
    except
      on E: Exception do
        if FContainFaults and IsStateFault(E) then
          Result := ContainFault(E)
        else
          raise;
    end;
  finally
    Dec(FExecDepth);
    LeaveFPU(savedMask);
    HostGapMark();
  end;
end;

{ THE HOST'S BYTES BETWEEN TWO CALLS ARE THE HOST'S (2026-10-09).

  MaxMemoryBytes is cumulative over a session -- docs/embedding.md says so, and
  RunFrom above records why it must be: re-sampling the floor per REPL line let
  five lines each just under a 256 MB ceiling reach 2575 MB. But the floor was
  taken once and nothing else ever moved it up, so RoomFor's "process heap now
  minus the floor" also counted every byte the HOST allocated between two
  CallFunctions, or between two REPL lines: a prepared session whose script
  allocated nothing was refused on its second call because the application had
  built 4 MiB of its own data in between (tests/probe_hostmem.lpr).

  A RE-BASE AT EACH CALL IS THE WRONG FIX, and the probe pins that too: it would
  forgive the script everything it already holds, so splitting the work across
  calls would escape the ceiling. Instead this is the debug seam's rule (see
  DebugPoll's Ask) one level up. HostGapMark samples the heap when an OUTERMOST
  execution ends -- FExecDepth back at 0, so the host has control and no script
  code can run until it calls in again -- and HostGapCredit, at the next
  outermost entry, moves the floor up by whatever the heap gained in between.
  Only UP: a host that freed memory while it had control leaves the heap lower,
  and lowering the floor to match would hand the script a tighter ceiling for
  memory it never held; RoomFor already lowers the floor by its own rule when the
  heap falls below it.

  WHAT IS NOT CREDITED. A nested entry (FExecDepth > 0 -- a `callfunc`, an `on
  error call` handler, a watch evaluated from a debugger stop) runs inside an
  execution, so nothing is marked or credited at it; the stop itself has its own
  credit in DebugPoll, which already declines when the host ran script code in
  the window. A Run takes a fresh floor and clears the mark. }
procedure TPhosphorVM.HostGapCredit;
var
  heapNow: PtrUInt;
begin
  if FExecDepth <> 0 then Exit;
  if FHeapIdle and FHeapBased then
  begin
    heapNow := GetFPCHeapStatus().CurrHeapUsed;
    if heapNow > FHeapIdleMark then Inc(FHeapBase, heapNow - FHeapIdleMark);
  end;
  FHeapIdle := False;
end;

procedure TPhosphorVM.HostGapMark;
begin
  if FExecDepth <> 0 then Exit;
  FHeapIdleMark := GetFPCHeapStatus().CurrHeapUsed;
  FHeapIdle := True;
end;

{ How many bytes this value adds to a concatenation, WITHOUT building its text.
  A string contributes its own bytes; anything else contributes its str$ form,
  which is at most a handful -- 32 is a generous bound and the exactness does not
  matter, because the caller is deciding whether a growth is worth measuring and
  then measuring the heap itself.

  THAT SENTENCE IS A PRECONDITION, NOT A DISCLAIMER, and it has been violated
  once. This was borrowed to price a BREAKPOINT report against MaxOutputBytes,
  where the number is SPENT against a threshold and nothing measures anything
  afterwards -- so three small integers cost 96 bytes for the 5 a host writes, and
  a program whose whole real output was 61 bytes was refused under a 100-byte
  ceiling. A caller that does NOT go on to measure the heap wants ValToStr and its
  real length. The one legitimate caller is opAdd, below, which measures. }
function TextLenOf(const V: TValue): Int64;
begin
  if V.Kind = vkString then Result := Length(V.Str) else Result := 32;
end;

{ BINDING AN ARGUMENT IS AN ASSIGNMENT TO THE PARAMETER, and a returned value is
  one to the function's name: the suffix decides what each may hold, so both go
  through the store rule an assignment uses -- coerced (2.5 into n% is 2) or
  refused, never kept as given. Until 2026-10-11 neither was asked: twice%(2.5)
  answered 5, avg%(1, 2) answered 1.5, and a `$` function could hand back an
  int% that failed far from the call. ASlot < 0 asks for the return value.
  opCall and CallUserFunc bind through this; opRetFunc returns through it.

  THE SUFFIX, NOT THE FINITENESS. A non-finite Double for a name that holds a
  Double passes as it always did: only a HOST can hand one in (CallFunction),
  and isnan/isinfinite/str$ seeing it through a parameter is pinned behaviour
  (tests/probe_value.lpr#CheckLibraryDoorOnNonFinite, probe_bytecode's seam
  cases). Into an int% it is refused, as the int% store refuses it. }
{ THE ANSWER SuffixCheck GIVES WITHOUT ASKING IT: True exactly when the store
  rule would hand V back unchanged, so the callers skip the check, and its
  TValue copies, on the call that already fits -- which is nearly every call.
  Measured 2026-10-11: checking every argument and result made each user call
  13-28% slower (fib(27) 0.68 -> 0.84 s). Anything else, vtAny included, takes
  the full check. }
function KindFits(T: TVarType; K: TValueKind): Boolean; inline;
begin
  case T of
    vtNumber: Result := (K = vkInt) or (K = vkDouble);
    vtInt:    Result := K = vkInt;
    vtString: Result := K = vkString;
    vtHandle: Result := K = vkHandle;
    vtBool:   Result := K = vkBool;
  else
    Result := False;
  end;
end;

function SuffixCheck(AProg: TProgram; AFunc, ASlot: Integer; const V: TValue;
  out R: TValue): TPhosphorError;
var t: TVarType;
begin
  if ASlot < 0 then t := AProg.UserFuncs[AFunc].RetType
  else t := AProg.UserFuncs[AFunc].LocalTypes[ASlot];
  if (V.Kind = vkDouble) and (t in [vtNumber, vtAny]) then
  begin
    R := V;
    Exit(NoError());
  end;
  Result := StoreCheck(t, V, R);
  if Result.Code <> peTypeMismatch then Exit;
  if ASlot < 0 then
    Result := MakeError(peTypeMismatch, 'cannot return ' + KindName(V.Kind) +
      ' from ' + VarTypeName(t) + ' function ' + AProg.UserFuncSpelling(AFunc))
  else
    Result := MakeError(peTypeMismatch, 'cannot pass ' + KindName(V.Kind) +
      ' to ' + VarTypeName(t) + ' parameter ' + AProg.LocalSpelling(AFunc, ASlot) +
      ' of ' + AProg.UserFuncSpelling(AFunc));
end;

function TPhosphorVM.ExecFrom(AStartPC, AStopFrameSP: Integer): Boolean;
var
  pc, i, argc, ufi, savedRet, dupBase: Integer;
  slots: Integer;           // the local slots one frame push adds to FFrameSlots
  ins: TInstr;
  p: PPhosphorValue;        // a stack cell, for the in-place arms only
  rec: TPhosphorRecord;
  fType: TVarType;
  csite: PCallSite;
  kindBits: QWord;
  havePack: Boolean;
  a, b, r, v: TValue;
  e: TPhosphorError;
  args: array of TValue;
  kinds: array of TValueKind;
  res: TResolvedFunc;
  lt: TVarType;
  // This activation's clean statement boundary -- a LOCAL, not a field: a
  // re-entrant call runs its own statements and must not move the resume point of
  // the activation that is waiting for it.
  stmtPC, stmtSP, stmtFrameSP: Integer;
  bpOps: array of TValue;   // a BREAKPOINT's popped operand values
  usingVals: array of TValue;   // a PRINT USING statement's popped values
  sTmp: String;             // scratch for the classic-I/O handlers
  bTmp: Boolean;
  nTmp: Int64;
  // Where an abandoned ON ERROR GOTO handler starts, for the diagnostic at the
  // fall-through. Its own name, not sTmp's: that one is live inside the loop.
  hLine: String;
  { AN `ON ERROR GOTO` HANDLER THIS ACTIVATION JUMPED TO AND HAS NOT COME BACK
    FROM, recorded as the frame DEPTH it jumped out with (-1 = none), with the
    handler's own line, the error it took, and the line to report -- all taken at
    the jump. LOCALS for the reason stmtPC is one, and then some: the ON ERROR
    fields outlive a run on purpose, a handler can switch every one of them off
    from the inside with `on error goto 0`, and a second fault taken INSIDE a
    handler rewrites the two depth fields with its own. A depth rather than a
    flag because resumes nest: only the OUTERMOST abandonment is kept, and only
    a resume that reaches back to it clears the record. See the fall-through. }
  abandonedAt: Integer;
  // WHICH FAULT the record above was taken at, so that the resume of THAT fault
  // settles it and the resume of any later one does not. See RestoreOverlap.
  abandonedSeq: Int64;
  abandonedLine: Integer;
  // The line the abandoning handler was INSTALLED at, for the one case where the
  // handler's own pc has no instruction to read a line from; see the snapshot.
  abandonedInst: Integer;
  abandonedFrom: Integer;
  abandonedMsg: String;
  abandonedName: String;
  { WHICH FRAME SLOTS MAY BE COUNTING ACTIVATIONS NOBODY PUSHED -- the half-open
    range inventedFrom .. inventedTo, empty when inventedFrom is MaxInt. Exactly
    one line in this unit raises the frame pointer with no push behind it -- the
    fault dispatcher standing at a STALE handler's remembered depth -- and the
    slots it steps over held calls that already returned.

    A RANGE rather than a flag, because frames outside it are still real, and
    both ends are needed: above it for the end-of-program check's frame arm
    (which asks whether the frame under it was pushed), below it for the ON ERROR
    arm (which asks whether the failing statement really ran inside a call). A
    flag made both stand down for the rest of the run, which left one spelling of
    the defect uncaught; reading only the top made the ON ERROR arm refuse
    correct programs whose fault was raised in a fabricated slot.

    It can only ever be too WIDE. Two separate fabrications merge into one range
    covering both, and the real frames between them are then discounted as well;
    ranges are lowered when a jump or a resume moves the frame pointer down past
    them, never raised except by the dispatcher. Too wide is a missed detection.
    Too narrow would be a correct program refused. }
  inventedFrom: Integer;
  inventedTo: Integer;
  // The activation the diagnostic at the fall-through names, and the line its
  // body starts on. Read from the frame rather than from any ON ERROR field,
  // because the `gosub` spelling of the same defect never touches one.
  abName: String;
  abLine: Integer;
  growth: Int64;            // bytes a concatenation is about to add; MaxMemoryBytes

  { The frame pointer has just moved DOWN to ALevel, so every fabricated slot at
    or above it has gone with whatever else was there. One place because two
    different operations move it down past a fabrication -- a handler jump to a
    shallower install, and a resume -- and a rule written at one of them only is
    how this class of thing rots. }
  procedure DropInventedAbove(ALevel: Integer);
  begin
    if ALevel >= inventedTo then Exit;
    inventedTo := ALevel;
    if inventedFrom >= inventedTo then
    begin
      inventedFrom := MaxInt;      // nothing is fabricated any more
      inventedTo := 0;
    end;
  end;

  { Put back what the handler ran on top of, and stand at the failing statement's
    level again. Without this the resume re-exposed slots the handler had since
    written into: an enclosing `1000 + risky(0)` came back as 7 + 5 because the
    handler's own `zz = 7` had landed in the slot holding the 1000, and a handler
    that called a function overwrote the faulting frame, so returning from the
    resumed body jumped back into the handler. }
  procedure RestoreOverlap;
  var i, j: Integer;
  begin
    if FErrSaveValid then
    begin
      for i := 0 to High(FErrSaveStack) do
        FStack[FErrHandlerSP + i] := FErrSaveStack[i];
      for i := 0 to High(FErrSaveFrames) do
      begin
        FFrames[FErrHandlerFrameSP + i].FuncIndex := FErrSaveFrames[i].FuncIndex;
        FFrames[FErrHandlerFrameSP + i].ReturnAddr := FErrSaveFrames[i].ReturnAddr;
        FFrames[FErrHandlerFrameSP + i].CallerStmtPC := FErrSaveFrames[i].CallerStmtPC;
        FFrames[FErrHandlerFrameSP + i].CallerStmtSP := FErrSaveFrames[i].CallerStmtSP;
        FFrames[FErrHandlerFrameSP + i].CallerStmtFrameSP := FErrSaveFrames[i].CallerStmtFrameSP;
        // This is the third and last place a frame's local table changes size, so
        // the held-slot count is kept here too; see MaxFrameDepth and FFrameSlots.
        // No ceiling is applied: these arrays are a copy of frames that were
        // already inside the budget when the fault took them aside, and refusing
        // to put them back would break the resume the copy exists for. The total
        // it restores to can stand ABOVE MaxFrameSlots -- the handler's own frames
        // above the resume level are still held -- and the next push refuses.
        Dec(FFrameSlots, Length(FFrames[FErrHandlerFrameSP + i].Locals));
        SetLength(FFrames[FErrHandlerFrameSP + i].Locals, Length(FErrSaveFrames[i].Locals));
        Inc(FFrameSlots, Length(FErrSaveFrames[i].Locals));
        for j := 0 to High(FErrSaveFrames[i].Locals) do
          FFrames[FErrHandlerFrameSP + i].Locals[j] := FErrSaveFrames[i].Locals[j];
      end;
      FErrSaveValid := False;
    end;
    { AND THE ABANDONMENT IS SETTLED ONLY BY THE RESUME OF THE FAULT THAT MADE
      IT. The frames this puts back are the ones FErrSave* took aside, and those
      belong to whichever fault last ran -- so the question is which fault that
      is, and FFaultSeq is the only thing that answers it. An inner handler
      resuming its OWN fault leaves an outer abandonment exactly where it was
      (tests/negative/37, /38, /42): the counter has moved on, and this restore is
      putting back the inner fault's frames, not the outer one's. Here rather than
      in opResume because `on error call` reaches this by a different road and
      must settle its own.

      A DEPTH COMPARISON WAS THE FIRST SPELLING AND IT REFUSED A CORRECT PROGRAM.
      It asked whether the level being restored to was at or below the level the
      handler jumped out with -- but the two are only equal when the fault was
      raised in the handler's OWN frame. Raise it one call deeper, which is the
      overlap this engine documents at FErrSaveStack and which
      `w = 1000 + g(1)` inside a function that installed the handler produces,
      and the resume that puts everything back looked like somebody else's:
      the program answered correctly, printed its tail, and was then refused at
      exit 1. Measured on the round-3 build; tests/suite/66 is that program. }
    if (abandonedAt >= 0) and (FFaultSeq = abandonedSeq) then
    begin
      abandonedAt := -1;
      abandonedSeq := -1;
      abandonedLine := 0;
      abandonedInst := 0;
      abandonedFrom := 0;
      abandonedMsg := '';
      abandonedName := '';
    end;
    { AND THE FABRICATED FRAMES GO WITH THE LEVEL THEY SAT ABOVE. This resume
      stands the VM back at the FAILING STATEMENT's depth, so every slot at or
      above it is out of scope -- including any the fault dispatcher fabricated on
      the way in. The very fault that fabricates them records its own depth BEFORE
      they exist (Fault copies FStmt* first, then the dispatcher raises the frame
      pointer to the handler's remembered level), so a resume that reaches back to
      it puts the range back where it was and both arms can see again. }
    DropInventedAbove(FErrStmtFrameSP);
    FSP := FErrStmtSP; FFrameSP := FErrStmtFrameSP;
    // The second of the three wholesale frame moves. See DebugRebase: a pending
    // step was captured against a stack this resume has just replaced.
    DebugRebase(FErrStmtFrameSP);
  end;

  { Put pc on the statement AFTER the one that faulted -- what `resume next` and a
    zero-returning `on error call` handler both continue at. Call it only once
    RestoreOverlap has stood the VM back at the faulting statement's level.

    "THE NEXT STATEMENT" ONLY EXISTS INSIDE THE BODY THAT FAULTED. A fault in a
    called function resumes in that function (its frame is back), so the next
    statement has to be one of ITS statements; walking on into whatever the
    compiler laid out after the body ran the CALLER's code with the callee's frame
    still stacked. For

        function f(x)
          return no_such_name(x)
        endfunction
        on error goto oops
        println "before: " ; str$(f(-5))

    the scan left the body, found the next boundary in the main program -- the very
    statement that called f -- and called f again: the program printed its first
    line for ever. (2026-09-06.)

    WHEN THE FAULTING STATEMENT WAS THE LAST OF THE BODY, "next" is the end of the
    function: it returns the default value for its type and the caller's pending
    expression carries on with that, exactly as falling off the end of a body
    always does. Unwinding further -- resuming in the caller, as VB does -- was the
    other candidate and is NOT what Phosphor does: a fault deeper in already
    resumes at the next statement of the frame that faulted (54_onerror_reentrancy
    pins `1000 + risky(0)` = 1005), and the last statement of a body is not a
    special case of that rule, it is the end of it.

    A caller of this only ever has to `Continue`. If the end-of-body return unwinds
    the very frame a re-entrant activation was launched for, pc lands past the last
    instruction, so the loop ends and ExecFrom returns True with the value on the
    stack -- what opRetFunc does with Exit(True) at that same moment. It must NOT
    be reached with that frame's ReturnAddr (-1, "no return address"): resuming to
    pc -1 read out of bounds for ever, which is the shape 54_onerror_reentrancy's
    third case was written for. }
  procedure ResumeAtNextStmt;
  var scan, bodyEnd, entry, ufi: Integer;
  begin
    // The body's extent. ParseFunction emits `opJump <past the body>` immediately
    // before the entry point so that normal flow steps over the body, which makes
    // that jump's target the first instruction beyond it. A program not built that
    // way (only a hand-written .pbc can be) gets the bounded answer -- the function
    // ends here -- rather than a jump into open code.
    bodyEnd := FProg.Count;
    if FFrameSP > 0 then
    begin
      entry := FProg.UserFuncs[FFrames[FFrameSP - 1].FuncIndex].Entry;
      if (entry > 0) and (FProg.Instr(entry - 1).Op = opJump) and
         (FProg.Instr(entry - 1).A > entry) and (FProg.Instr(entry - 1).A <= FProg.Count) then
        bodyEnd := FProg.Instr(entry - 1).A
      else
        bodyEnd := entry;   // extent unknown: end the function instead of guessing
    end;
    { WHERE THE FAILING STATEMENT ENDS, WHICH THE COMPILER WROTE DOWN.

      Resuming has to continue in CONTROL-FLOW order, and scanning forward for the
      next opStmt gave the textual one: past the last statement of a `then` block
      it found the `else` block, past a case arm it found the next arm, and past a
      loop body it found the statement after the loop. ParseStatement patches A
      with the pc the statement ends at, so that pc IS the continuation -- the jump
      over the else, the jump to endselect, the loop's own tail -- and executing it
      does the right thing by construction.

      A loop's own test or increment is a boundary too (B = 1, emitted by the
      compiler's EmitLoopBoundary), and ITS A is the pc after the loop: a test
      that faulted could not say "go round again". Before it existed a fault
      there was blamed on the body's last statement, whose end IS the loop tail,
      so resuming there faulted again and the second `resume next` ran off the
      end of the program (tests/suite/80_resume_loop_tail.bas).

      The scan stays as the answer for A = 0, which is a statement whose parse
      failed and any .pbc written before this. Bounded by bodyEnd either way: a
      hand-written .pbc is the only thing that can carry an A pointing elsewhere,
      and it gets the same bounded answer everything else in this procedure gets. }
    scan := FProg.Instr(FErrStmtPC).A;
    if (scan <= FErrStmtPC) or (scan > bodyEnd) then
    begin
      scan := FErrStmtPC + 1;
      while (scan < bodyEnd) and (FProg.Instr(scan).Op <> opStmt) do Inc(scan);
    end;
    if scan < bodyEnd then
    begin
      pc := scan;
      Exit;
    end;
    if FFrameSP = 0 then
    begin
      // Top level, nothing after the failing statement: the program is over. (A
      // function DEFINED after it is not "next" -- the definition's own statement
      // boundary sits in the main program and jumps over the body.)
      pc := FProg.Count;
      Exit;
    end;
    ufi := FFrames[FFrameSP - 1].FuncIndex;
    Push(DefaultValue(FProg.UserFuncs[ufi].RetType));
    pc := FFrames[FFrameSP - 1].ReturnAddr;
    Dec(FFrameSP);
    if FFrameSP = AStopFrameSP then
      pc := FProg.Count   // this activation is done; see the note above
    else
    begin
      stmtPC := FFrames[FFrameSP].CallerStmtPC;
      stmtSP := FFrames[FFrameSP].CallerStmtSP;
      stmtFrameSP := FFrames[FFrameSP].CallerStmtFrameSP;
    end;
  end;

  { A runtime error. Returns True if an ON ERROR handler took it (pc now points at
    the handler; the caller should Continue), False to abort (LastError set; the
    caller should Exit(False)). The handler runs at the stack/frame level it was
    installed at; the failing statement is remembered for resume.

    TWO RULES THIS ACTIVATION MUST RESPECT.

    (1) It may only run a handler that BELONGS to it. AStopFrameSP is this
        activation's floor, so a handler installed at or below that floor was
        installed by an OUTER ExecFrom that is still live on the Pascal stack.
        Running it here used to execute the rest of the program inside the nested
        loop -- which then fell off the end, returned "success" to CallUserFunc, and
        let the caller run everything a second time. The fault is returned instead,
        and the outer activation handles it where its own state is intact.

    (2) It must not destroy what the resume needs. See FErrSaveStack. }
  function Fault(const AErr: TPhosphorError): Boolean;
  var
    callErr: TPhosphorError;
    callRet: TValue;
    i, j, n: Integer;
  begin
    FErrCode := Ord(AErr.Code);
    FErrMsg := AErr.Message;
    FErrLine := ins.Line;
    if (FErrHandler >= 0) and (not FInHandler) and
       (FErrHandlerFrameSP > AStopFrameSP) then
    begin
      { THE HANDLER IS BOUNDED AGAIN HERE, AT THE USE.

        opSetErrHandler checks its operand against the program that CONTAINS the
        instruction. That is the right check for a corrupt .pbc and the wrong one
        for the question asked here, because the handler OUTLIVES its program:
        FErrHandler and FErrHandlerFuncIdx persist across REPL lines on purpose
        (RunFrom keeps the ON ERROR state so a session-installed handler survives)
        while FProg is replaced line by line, and nothing clears them. That is
        safe today only because PhosphorEngine.ReplRun recompiles FReplSource +
        the new line, so every program is a strict superset of the last and a
        prefix index still means the same thing -- a property of the FRONT END,
        two units away, that this file cannot see and did not choose. A check on
        the value about to be USED cannot be fooled by that changing, or by a
        second meaning added to A later. It costs one comparison on the error
        path. }
      { The bound is opSetErrHandler's own, to the letter -- `> FProg.Count` for a
        pc, not `>=`. A handler pc of exactly Count is what the install accepts
        and what ends the program harmlessly when it is jumped to, so tightening
        it here would REFUSE something the other check calls legal. A use-site
        guard that disagrees with its install-site guard is a new bug, not a fix. }
      if ((FErrHandlerMode = 1) and
          ((FErrHandlerFuncIdx < 0) or (FErrHandlerFuncIdx >= FProg.Consts.Count))) or
         ((FErrHandlerMode <> 1) and (FErrHandler > FProg.Count)) then
      begin
        LastError := MakeError(peRuntime,
          'the installed ON ERROR handler does not belong to the running program');
        ErrorLine := ins.Line;
        Exit(False);
      end;
      FErrStmtPC := stmtPC; FErrStmtSP := stmtSP; FErrStmtFrameSP := stmtFrameSP;
      // A NEW FAULT OWNS THE RESUME POINT FROM HERE. Everything the previous one
      // put in those fields, and in FErrSave* below, is gone. See FFaultSeq.
      Inc(FFaultSeq);
      // Copy the overlap aside BEFORE unwinding onto it.
      n := FErrStmtSP - FErrHandlerSP;
      if n < 0 then n := 0;
      SetLength(FErrSaveStack, n);
      for i := 0 to n - 1 do
        FErrSaveStack[i] := FStack[FErrHandlerSP + i];
      n := FErrStmtFrameSP - FErrHandlerFrameSP;
      if n < 0 then n := 0;
      SetLength(FErrSaveFrames, n);
      for i := 0 to n - 1 do
      begin
        FErrSaveFrames[i].FuncIndex := FFrames[FErrHandlerFrameSP + i].FuncIndex;
        FErrSaveFrames[i].ReturnAddr := FFrames[FErrHandlerFrameSP + i].ReturnAddr;
        FErrSaveFrames[i].CallerStmtPC := FFrames[FErrHandlerFrameSP + i].CallerStmtPC;
        FErrSaveFrames[i].CallerStmtSP := FFrames[FErrHandlerFrameSP + i].CallerStmtSP;
        FErrSaveFrames[i].CallerStmtFrameSP := FFrames[FErrHandlerFrameSP + i].CallerStmtFrameSP;
        // The locals are copied ELEMENT BY ELEMENT: assigning the dynamic array
        // would only share a reference, and an element write through the other
        // name would then reach right into the copy.
        SetLength(FErrSaveFrames[i].Locals, Length(FFrames[FErrHandlerFrameSP + i].Locals));
        for j := 0 to High(FFrames[FErrHandlerFrameSP + i].Locals) do
          FErrSaveFrames[i].Locals[j] := FFrames[FErrHandlerFrameSP + i].Locals[j];
      end;
      FErrSaveValid := True;
      { THE ONE LINE IN THIS UNIT THAT RAISES FFrameSP WITH NO PUSH BEHIND IT.
        A handler whose install is stale is remembered at a depth ABOVE the one
        we are standing at, and the assignment below then stands the VM over
        frame slots a returned call left behind. The program is correct and the
        assignment stays; what is recorded is HOW FAR UP those fabricated slots
        now reach, so the fall-through's second arm -- which has nothing but
        FFrameSP to go on -- can discount them instead of standing down for the
        rest of the run. The `else` lowers the mark when the same assignment
        moves the VM DOWN past it: the slots above are gone, so they are no
        longer anybody's fabrication.

        Both branches only ever move the range to the level the frame pointer is
        about to be set to, which is the invariant the arms rest on: FFrameSP is
        never left below inventedTo, so anything above the range was pushed. }
      if FErrHandlerFrameSP > FFrameSP then
      begin
        // Ranges MERGE rather than replace -- an older fabrication is still
        // fabricated -- so the real frames between two of them are discounted as
        // well. Wider can only miss; narrower could refuse a correct program.
        if FFrameSP < inventedFrom then inventedFrom := FFrameSP;
        inventedTo := FErrHandlerFrameSP;
      end
      else
        DropInventedAbove(FErrHandlerFrameSP);
      FSP := FErrHandlerSP; FFrameSP := FErrHandlerFrameSP;
      // The first of the three wholesale frame moves. See DebugRebase.
      DebugRebase(FErrHandlerFrameSP);
      if FErrHandlerMode = 1 then
      begin
        // `on error call func`: run func(code%, msg$), then continue by its result
        // (return 0 = resume next; return non-zero = abort, re-raising the error).
        FInHandler := True;
        callRet := CallUserFunc(FProg.Consts.Get(FErrHandlerFuncIdx).Str,
                                [ValInt(FErrCode), ValStr(FErrMsg)], callErr);
        FInHandler := False;
        if IsError(callErr) then
        begin
          { The handler could not be run, or failed -- and the fault it was
            called FOR would otherwise vanish: `function handler(code, msg)`
            is refused at its msg parameter (2026-10-11), and the program
            stopped naming only that. Both are named. }
          LastError := MakeError(callErr.Code, callErr.Message +
            ' -- while handling: ' + FErrMsg + ' (line ' + FProg.LineText(FErrLine) + ')');
          ErrorLine := FErrLine; Exit(False);
        end;
        if FHalted then Exit(True);          // the handler said END: end the program
        // NonFinite first: `<> 0` on a NaN is a trap, not a test (see NonFinite),
        // and a handler is free to return one. The answer it stands in for is the
        // IEEE one -- NaN and +-Inf are both "not zero" -- so a handler returning
        // one still means abort.
        if (callRet.Kind in [vkInt, vkDouble]) and
           (NonFinite(callRet) or (AsDouble(callRet) <> 0)) then
        begin
          LastError := AErr; ErrorLine := FErrLine; Exit(False);   // handler said: abort
        end;
        RestoreOverlap();                                           // resume next
        ResumeAtNextStmt();
        Result := True;
      end
      else
      begin
        // `on error goto label`: jump to the handler
        FInHandler := True;
        { THE ONE MOMENT THE FIELDS BELOW ARE STILL ABOUT THIS JUMP. The check at
          the fall-through cannot read them: by then a statement inside the
          handler may have rewritten every one, and a second fault taken inside
          it certainly has. So the question is answered here and the answer kept
          in a local.

          FErrHandlerFrameSP > 0 -- the handler is running with an activation
          under it, which top-level code has no opcode to pop. FErrStmtFrameSP >
          0 -- the failing statement really ran inside one, which is what
          separates this from a handler whose install is merely STALE: `on error
          goto h` executed in a function that RETURNED leaves FErrHandlerFrameSP
          at that function's depth for the rest of the run, and a later fault at
          top level is an ordinary correct program.

          AND THE FRAME UNDER THE FAILING STATEMENT HAS TO BE ONE SOMEBODY
          PUSHED. `FErrStmtFrameSP > 0` alone reads a DEPTH, and a depth is not a
          count of real activations once the line above has fabricated some: a
          fault raised by top-level code running inside a handler that stands at
          a stale install's remembered level has FErrStmtFrameSP > 0 with nothing
          open under it at all. Measured -- ten programs of that shape, correct
          and exiting 0 on the shipped binary, were refused before this term
          (tests/suite/67). The range says which slots those are.

          Recorded only if nothing is recorded yet, so nesting keeps the
          OUTERMOST abandonment: a handler that abandons a call and then invokes
          a helper with its own resuming handler must not have its record
          overwritten by the helper's innocent numbers. }
        if (abandonedAt < 0) and (FErrHandlerFrameSP > 0) and
           (FErrStmtFrameSP > 0) and
           ((FErrStmtFrameSP <= inventedFrom) or (FErrStmtFrameSP > inventedTo)) then
        begin
          abandonedAt := FErrHandlerFrameSP;
          abandonedSeq := FFaultSeq;
          abandonedMsg := FErrMsg;
          abandonedFrom := FErrLine;
          // The activation being abandoned is the one the FAILING STATEMENT ran
          // in, and its name is taken here for the same reason the rest is: at
          // the fall-through, FFrameSP - 1 can point into frames a stale install
          // had the dispatcher invent, and naming from there named a function
          // that had already RETURNED.
          abandonedName := FProg.UserFuncs[FFrames[FErrStmtFrameSP - 1].FuncIndex].Name;
          { THE HANDLER'S OWN FIRST LINE -- and, for the one case that has none,
            the line the install was written at. `on error goto h` with `h:` as
            the last thing in the file installs a pc of exactly FProg.Count,
            which the install accepts (:2571, where the bound is strictly greater)
            and which has no instruction to
            read a line from. That case used to produce "the ON ERROR GOTO
            handler at the end of the program took ... and ran to the end of the
            program" -- the same clause twice, naming nothing anyone can go and
            look at. The install site is a line the reader wrote. }
          if (FErrHandler >= 0) and (FErrHandler < FProg.Count) then
            abandonedLine := FProg.Instr(FErrHandler).Line
          else
            abandonedLine := 0;
          abandonedInst := FErrHandlerLine;
        end;
        pc := FErrHandler;
        Result := True;
      end;
    end
    else
    begin
      LastError := AErr;
      ErrorLine := ins.Line;
      Result := False;
    end;
  end;

  { For arithmetic/comparison ops. 0 = ok (result pushed, fall through to Inc pc),
    1 = a handler took the fault (Continue), 2 = abort (Exit False). }
  function Bin(AErr: TPhosphorError; const AResult: TValue): Integer;
  begin
    if IsError(AErr) then
    begin
      if Fault(AErr) then Result := 1 else Result := 2;
    end
    else
    begin
      Push(AResult);
      Result := 0;
    end;
  end;

  { Why a local slot could not be used, for opLoadLocal/opStoreLocal. Built ONLY
    on the failing path -- the guards at those two opcodes stay integer compares,
    which is the whole reason this is not a "check it and return NoError" helper:
    a managed TPhosphorError returned by value on every local access is a real
    cost, and locals are as hot as the VM gets. }
  function BadLocal(ASlot: Integer; const AVerb: String): TPhosphorError;
  begin
    if FFrameSP = 0 then
      Result := MakeError(peRuntime, 'corrupt bytecode: local slot ' +
                          IntToStr(ASlot) + ' ' + AVerb + ' outside any function')
    else
      Result := MakeError(peRuntime, 'corrupt bytecode: local slot ' +
                          IntToStr(ASlot) + ' is outside the ' +
                          IntToStr(Length(FFrames[FFrameSP - 1].Locals)) +
                          ' locals of this function');
  end;

  { The field that slot ASlot of a constructor holds, quoted. From the type and not from
    the function's own names, which a .pbc does not carry. }
  function DefaultOf(AFunc, ASlot: Integer): String;
  var t: Integer;
  begin
    Result := '';
    for t := 0 to High(FProg.Records) do
      if SameText(FProg.Records[t].Name + '@', FProg.UserFuncs[AFunc].Name) and
         (ASlot <= High(FProg.Records[t].Fields)) then
        Exit('''' + FProg.Records[t].Fields[ASlot] + '''');
  end;

  { WOULD ADDING AGrowth BYTES CROSS THE MEMORY CEILING? False = it would, and a
    fatal peLimit is set, so the caller must Exit(False).

    THE CHEAP QUESTION IS ASKED FIRST AND THE EXPENSIVE ONE ALMOST NEVER.
    GetFPCHeapStatus costs about 39 ns on this machine -- twelve times a short
    string concatenation, measured -- so consulting it in front of every `+` would
    be a tax on every string-building script for the sake of a ceiling that only
    large allocations can cross. Callers therefore ask only when the growth is
    worth asking about (MemCheckFrom), and the periodic check in the step loop
    catches an accumulation of small ones. }
  function RoomFor(AGrowth: Int64): Boolean;
  var
    used: PtrUInt;
  begin
    Result := True;
    if MaxMemoryBytes <= 0 then Exit;
    FUncharged := 0;
    used := GetFPCHeapStatus().CurrHeapUsed;
    { THE FLOOR ONLY EVER FALLS, and the first version's `Exit` here turned the
      ceiling OFF for the rest of the run instead.

      Two reachable spellings, both measured. A TPhosphorVM run a SECOND time
      samples its base while the first run's memory is still accounted for, so
      every later question answered "below the base, nothing to charge" and 1.3 GB
      went through a 128 MB ceiling. And a host that frees its own memory during a
      run -- a GUI clearing a log pane from OnOutput -- did the same: 1516 MB
      through a 32 MB ceiling, where the same script with the host holding on was
      refused at 591 MB.

      Sampling the base LATER does not fix it, and that was tried and measured:
      GetFPCHeapStatus().CurrHeapUsed does not fall when the last large chunk is
      released, so the base stays high whatever the ordering. Lowering the floor to
      whatever is actually held is the answer -- the ceiling then means "this much
      more than the least you have held since you started", which is the honest
      reading of a growth bound. }
    if used < FHeapBase then FHeapBase := used;
    if Int64(used - FHeapBase) + AGrowth <= MaxMemoryBytes then Exit;
    LastError := MakeError(peLimit, 'memory limit exceeded (' +
      IntToStr(MaxMemoryBytes) + ' bytes)');
    ErrorLine := ins.Line;
    Result := False;
  end;

  { ARE THE LIVE HANDLES WITHIN MaxHandles? False = they are not, and a fatal
    peLimit is set, so the caller must Exit(False).

    A LEVEL, NOT A COUNT. OwnedHandleCount is what is alive now -- less the
    VIEWS, a JSON child borrowed out of a document that is itself counted (see
    PhosphorHandles.RegisterView) -- so a script that
    creates and frees a hundred thousand lists one at a time never comes near a
    ceiling of 100, and a script that keeps 101 is refused. Counting handles
    ever created would refuse the first; that variant was built and watched
    failing tests/probe_limits.lpr#CheckMaxHandles before this one went in.
    The table is the process's (PhosphorHandles, ledger d13), so the count is
    this run's only for one engine at a time -- which is the supported shape. }
  function HandlesWithin: Boolean;
  begin
    Result := True;
    if MaxHandles <= 0 then Exit;
    if OwnedHandleCount() <= MaxHandles then Exit;
    LastError := MakeError(peLimit, 'handle limit exceeded (' +
      IntToStr(MaxHandles) + ' live handles)');
    ErrorLine := ins.Line;
    Result := False;
  end;

  { The cell of field AField in the record AHandle names, when the record belongs to
    this program and has it; nil leaves the case to the ordinary arm. }
  function FieldCell(AHandle: PPhosphorValue; AField: Integer; out AType: TVarType): PPhosphorValue; inline;
  var
    o: TObject;
    slot: Integer;
  begin
    Result := nil;
    AType := vtAny;
    if AHandle^.Kind <> vkHandle then Exit;
    o := HandleObj(AHandle^.Hnd);
    if (o = nil) or (o.ClassType <> TPhosphorRecord) then Exit;
    with TPhosphorRecord(o) do
    begin
      slot := AField - Def.FirstField;
      if (Def.Owner <> FProg.Serial) or (Cardinal(slot) >= Cardinal(Length(Def.SlotOf))) then Exit;
      slot := Def.SlotOf[slot];
      if slot < 0 then Exit;
      AType := Def.Types[slot];
      Result := @Vals[slot];
    end;
  end;

  { The same question with every answer in words: the record, and the field's place
    in it. An error leaves ARec nil. }
  function FindField(const AHandle: TValue; AField: Integer; out ARec: TPhosphorRecord;
                     out ASlot: Integer): TPhosphorError;
  begin
    ARec := nil;
    ASlot := -1;
    if Cardinal(AField) >= Cardinal(Length(FProg.FieldNames)) then
      Exit(MakeError(peRuntime, 'corrupt bytecode: field ' + IntToStr(AField) + ' is outside the ' +
           IntToStr(Length(FProg.FieldNames)) + ' this program names'));
    ARec := RecordOf(AHandle, FProg.FieldNames[AField], Result);
    if ARec = nil then Exit;
    ASlot := ARec.Def.Find(FProg.FieldNames[AField]);
    if ASlot < 0 then Result := NoSuchField(ARec, FProg.FieldNames[AField]);
  end;

  { V for a field of type AType, by the rule an assignment uses. }
  function FieldCheck(ADef: TRecordDef; ASlot: Integer; const AVal: TValue; out AOut: TValue): TPhosphorError;
  begin
    Result := StoreCheck(ADef.Types[ASlot], AVal, AOut);
    if Result.Code = peTypeMismatch then
      Result := MakeError(peTypeMismatch, 'cannot store ' + KindName(AVal.Kind) + ' into ' +
        VarTypeName(ADef.Types[ASlot]) + ' field ''' + ADef.Fields[ASlot] + '''');
  end;

  { Emit output, enforcing the output-byte ceiling. False = the ceiling was hit
    (a fatal peLimit is set; the caller must Exit(False)). }
  function EmitOutput(const S: String): Boolean;
  begin
    if (MaxOutputBytes > 0) and (FOutputBytes + Length(S) > MaxOutputBytes) then
    begin
      LastError := MakeError(peLimit, 'output limit exceeded (' + IntToStr(MaxOutputBytes) + ' bytes)');
      ErrorLine := ins.Line;
      Exit(False);
    end;
    Inc(FOutputBytes, Length(S));
    if Assigned(OnOutput) then OnOutput(S);
    Result := True;
  end;

begin
  args := nil;
  kinds := nil;
  bpOps := nil;
  usingVals := nil;
  sTmp := '';
  bTmp := False;
  nTmp := 0;
  ins := Default(TInstr);   // so the guards below can report a line before the first fetch
  abandonedAt := -1;
  abandonedSeq := -1;
  abandonedLine := 0;
  abandonedInst := 0;
  abandonedFrom := 0;
  abandonedMsg := '';
  abandonedName := '';
  // An EMPTY range: nothing has been fabricated yet. inventedTo is 0 rather than
  // AStopFrameSP because a re-entrant run already has AStopFrameSP as its floor
  // in the arm itself.
  inventedFrom := MaxInt;
  inventedTo := 0;
  abName := '';
  abLine := 0;
  pc := AStartPC;
  stmtPC := AStartPC; stmtSP := FSP; stmtFrameSP := FFrameSP;
  while pc < FProg.Count do
  begin
    { A NEGATIVE pc IS AN INDEX BEFORE THE PROGRAM, and the loop condition only
      bounds it from above. Eight places assign pc -- opJump, opJumpIfFalse,
      opGosub, opReturn (from the GOSUB stack), opCall (a function entry), the ON
      ERROR install, opResume, and ResumeAtNextStmt (from a frame's ReturnAddr,
      which is deliberately -1 on a frame the host pushed) -- and each is bounded
      by a DIFFERENT argument about where its value came from. This is the one
      place all eight pass through, so the bound is taken once, here, for a cost
      of one integer compare per instruction. AStartPC is covered too: it is
      chosen by the host and by UserFuncs[].Entry.

      Fault, not fatal: a program with `on error goto` gets its handler, and the
      handler pc was checked when it was installed, so the next pc is sound. }
    if pc < 0 then
      if Fault(MakeError(peRuntime, 'corrupt bytecode: jumped to instruction ' +
               IntToStr(pc) + ', before the start of the program')) then Continue else Exit(False);
    ins := FProg.Instr(pc);
    { The value stack hit MaxStackDepth on some push since the last instruction.
      Push cannot report (see FStackLimit); it dropped the value rather than
      allocate, so the stack is short of what the program believes and nothing
      further may run. }
    if FEveryStep then
    begin
      if FStackLimit then
      begin
        LastError := MakeError(peLimit, 'value stack limit exceeded (' +
                               IntToStr(MaxStackDepth) + ' values)');
        ErrorLine := ins.Line;
        Exit(False);
      end;
      ProfileStep(pc, ins.Line);
    end;
    Inc(FSteps);
    if (MaxSteps > 0) and (FSteps > MaxSteps) then
    begin
      LastError := MakeError(peLimit, 'step budget exceeded (' + IntToStr(MaxSteps) + ' instructions)');
      ErrorLine := ins.Line;
      Exit(False);
    end;
    { THERE IS NO PERIODIC MEMORY CHECK HERE, AND THERE WAS.

      It fired every 4096 instructions, which is both too coarse and, once the
      other two checks existed, unnecessary. Too coarse: a script that allocates
      gigabytes in forty instructions never reaches it -- twelve string$ calls
      reached 3814 MB under a 256 MB ceiling. Unnecessary: memory reaches a script
      through exactly two doors, and both are now asked directly. `opAdd`
      accumulates and asks per 64 KB added; every library call asks on the way
      out. Growth through any other seam has to be RETAINED to matter, and
      retaining it means a container (a library call) or a string (an opAdd).

      Removing it also removed its cost, which was not free: one test per
      instruction, measured at 3 to 4 percent on a tight arithmetic loop even with
      no ceiling set. A branch no test can reach, that everything pays for, is
      decoration. }
    if (TimeoutMs > 0) and ((FSteps and $FFF) = 0) and
       (GetTickCount64 - FStartTick > QWord(TimeoutMs)) then
    begin
      LastError := MakeError(peLimit, 'time limit exceeded (' + IntToStr(TimeoutMs) + ' ms)');
      ErrorLine := ins.Line;
      Exit(False);
    end;
    { THE IN-PLACE ARMS (2026-12-28). Each does the whole of a plain case on the
      stack's own cells and continues; anything it is not sure of falls out of this
      `case` into the ordinary arm below, untouched. THE ARMS BELOW ARE THE
      DEFINITION, so nothing here reports an error, and a push that would have to
      grow the stack is left to Push. They come after the step and time checks: an
      instruction costs the same budget whichever arm runs it.

      A push needs room, because a cell is addressed inside FStack. }
    if FastPaths then
      case ins.Op of
        opStmt:
          if not FDbgArmed then
          begin
            stmtPC := pc; stmtSP := FSP; stmtFrameSP := FFrameSP;
            Inc(pc); Continue;
          end;
        opPushConst:
          if (Cardinal(ins.A) < Cardinal(FProg.Consts.Count)) and (FSP < Length(FStack)) then
          begin
            CopyCell(@FStack[FSP], FProg.Consts.Cell(ins.A));
            Inc(FSP); Inc(pc); Continue;
          end;
        opLoadVar:
          if (Cardinal(ins.A) < Cardinal(FProg.VarCount)) and (FSP < Length(FStack)) then
          begin
            CopyCell(@FStack[FSP], @FVars[ins.A]);
            Inc(FSP); Inc(pc); Continue;
          end;
        opLoadLocal:
          if (FFrameSP > 0) and (FSP < Length(FStack)) and
             (Cardinal(ins.A) < Cardinal(Length(FFrames[FFrameSP - 1].Locals))) then
          begin
            CopyCell(@FStack[FSP], @FFrames[FFrameSP - 1].Locals[ins.A]);
            Inc(FSP); Inc(pc); Continue;
          end;
        opStoreVar:
          if (FSP > 0) and (Cardinal(ins.A) < Cardinal(FProg.VarCount)) then
          begin
            p := @FStack[FSP - 1];
            if KindFits(FProg.VarTypes[ins.A], p^.Kind) and
               ((p^.Kind <> vkDouble) or IsFiniteD(p^.Num)) then
            begin
              CopyCell(@FVars[ins.A], p);
              Dec(FSP); Inc(pc); Continue;
            end;
          end;
        opStoreLocal:
          if (FSP > 0) and (FFrameSP > 0) and
             (Cardinal(ins.A) < Cardinal(Length(FFrames[FFrameSP - 1].Locals))) then
          begin
            p := @FStack[FSP - 1];
            if KindFits(FProg.UserFuncs[FFrames[FFrameSP - 1].FuncIndex].LocalTypes[ins.A], p^.Kind) and
               ((p^.Kind <> vkDouble) or IsFiniteD(p^.Num)) then
            begin
              CopyCell(@FFrames[FFrameSP - 1].Locals[ins.A], p);
              Dec(FSP); Inc(pc); Continue;
            end;
          end;
        opAdd, opSub, opMul, opDivReal, opDivInt, opMod,
        opEQ, opNE, opLT, opLE, opGT, opGE, opAnd, opOr:
          if (FSP >= 2) and FastBinary(ins.Op, @FStack[FSP - 2], @FStack[FSP - 1]) then
          begin
            Dec(FSP); Inc(pc); Continue;
          end;
        opNeg, opNot:
          if (FSP >= 1) and FastUnary(ins.Op, @FStack[FSP - 1]) then
          begin
            Inc(pc); Continue;
          end;
        opJumpIfFalse:
          if (FSP > 0) and (FStack[FSP - 1].Kind = vkBool) then
          begin
            Dec(FSP);
            if FStack[FSP].Bl then Inc(pc) else pc := ins.A;
            Continue;
          end;
        opLoadField:
          if FSP > 0 then
          begin
            p := FieldCell(@FStack[FSP - 1], ins.A, fType);
            if p <> nil then
            begin
              CopyCell(@FStack[FSP - 1], p);
              Inc(pc); Continue;
            end;
          end;
        opStoreField:
          if FSP > 1 then
          begin
            p := FieldCell(@FStack[FSP - 2], ins.A, fType);
            if (p <> nil) and KindFits(fType, FStack[FSP - 1].Kind) and
               ((FStack[FSP - 1].Kind <> vkDouble) or IsFiniteD(FStack[FSP - 1].Num)) then
            begin
              CopyCell(p, @FStack[FSP - 1]);
              Dec(FSP, 2); Inc(pc); Continue;
            end;
          end;
        opPop:
          if FSP > 0 then
          begin
            Dec(FSP); Inc(pc); Continue;
          end;
        opDupN:
          if (ins.A >= 0) and (ins.A <= FSP) and (FSP + ins.A <= Length(FStack)) then
          begin
            for i := 0 to ins.A - 1 do
              CopyCell(@FStack[FSP + i], @FStack[FSP - ins.A + i]);
            Inc(FSP, ins.A); Inc(pc); Continue;
          end;
        opCall:
          { Only a library function with an in-place version ends here; a user
            function and every other call use the arm below. }
          if (ins.B > 0) and (ins.B <= FSP) and
             (Cardinal(ins.A) < Cardinal(FProg.Consts.Count)) then
          begin
            csite := Site(pc, ins.A, ins.B);
            if (csite^.UserFunc < 0) and csite^.KindsKnown and
               (csite^.Res.Direct <> nil) and
               PackKinds(@FStack[FSP - ins.B], ins.B, kindBits) and
               (kindBits = csite^.Kinds) and
               csite^.Res.Direct(@FStack[FSP - ins.B], ins.B) then
            begin
              Dec(FSP, ins.B - 1); Inc(pc); Continue;
            end;
          end;
      end;
    case ins.Op of
      opNop: ;
      { THE THREE FREQUENT OPERANDS THAT INDEX, BOUNDED WHERE THEY ARE USED.

        TConstPool.Get and the FVars/VarTypes arrays are UNCHECKED reads
        (PhosphorOpcodes.pas:167 is a bare `Result := FItems[Index]`), so a wrong
        operand here is a read of whatever lies past the array -- and for
        STOREVAR a WRITE. ValidateProgram bounds all three, which covers every
        .pbc; it does NOT cover TPhosphorVM.Run(AProg), a public entry point an
        embedder can hand a TProgram assembled by hand, and that is the same
        argument that put the argc/LocalTypes bound at opCall. Round one left
        these out on the ground that the compiler is not untrusted input and the
        compare would cost real speed. The speed was then MEASURED, on a loop of
        200 000 000 instructions built from exactly these opcodes: three runs at
        28,85 / 29,00 / 29,05 s without the bounds, three at 27,57 / 27,42 /
        27,40 s with them. Not a cost at all -- the bounded build is if anything
        marginally faster, which is code layout, not cleverness. The reason for
        leaving them out was not true, so they are in.

        Written as one UNSIGNED comparison rather than two signed ones: a
        negative A becomes a huge Cardinal and fails the same test, so the pair
        of branches the obvious form emits collapses to one. }
      opPushConst:
        begin
          if Cardinal(ins.A) >= Cardinal(FProg.Consts.Count) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: constant ' +
                     IntToStr(ins.A) + ' is outside the ' +
                     IntToStr(FProg.Consts.Count) + '-entry pool')) then Continue else Exit(False);
          Push(FProg.Consts.Get(ins.A));
        end;
      opPop: Pop();
      opPrint:
        begin
          v := Pop();
          if not EmitOutput(ValToStr(v)) then Exit(False);
        end;
      opPrintLn:
        begin
          v := Pop();
          if not EmitOutput(ValToStr(v) + #10) then Exit(False);
        end;
      opNeg:     begin a := Pop(); case Bin(Negate(a, r), r) of 1: Continue; 2: Exit(False); end; end;
      opAdd:
        begin
          b := Pop(); a := Pop();
          { The one instruction whose result size is known before it is built, and
            the one the budget unit's header names as the hole. A '+' whose LEFT
            operand is a string concatenates; anything else is arithmetic and
            allocates nothing worth counting. }
          if (MaxMemoryBytes > 0) and (a.Kind = vkString) then
          begin
            growth := Int64(Length(a.Str)) + TextLenOf(b);
            Inc(FUncharged, growth);
            if (FUncharged >= MemCheckFrom) and (not RoomFor(growth)) then Exit(False);
          end;
          case Bin(ValAdd(a, b, r), r) of 1: Continue; 2: Exit(False); end;
        end;
      opSub:
        begin
          b := Pop(); a := Pop();
          { `s$ - n` builds a copy of up to all of s$, and was the second door the
            ceiling never asked (2026-10-11): twelve of them kept 1.2 GB under
            256 MB. Priced at the most it can build, exactly as opAdd prices. }
          if (MaxMemoryBytes > 0) and (a.Kind = vkString) then
          begin
            growth := Length(a.Str);
            Inc(FUncharged, growth);
            if (FUncharged >= MemCheckFrom) and (not RoomFor(growth)) then Exit(False);
          end;
          case Bin(ValSub(a, b, r), r) of 1: Continue; 2: Exit(False); end;
        end;
      opMul:     begin b := Pop(); a := Pop(); case Bin(ValMul(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opDivReal: begin b := Pop(); a := Pop(); case Bin(ValDivReal(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opDivInt:  begin b := Pop(); a := Pop(); case Bin(ValDivInt(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opPow:     begin b := Pop(); a := Pop(); case Bin(ValPow(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opMod:     begin b := Pop(); a := Pop(); case Bin(ValMod(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opEQ:      begin b := Pop(); a := Pop(); case Bin(ValCompare(coEQ, a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opNE:      begin b := Pop(); a := Pop(); case Bin(ValCompare(coNE, a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opLT:      begin b := Pop(); a := Pop(); case Bin(ValCompare(coLT, a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opLE:      begin b := Pop(); a := Pop(); case Bin(ValCompare(coLE, a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opGT:      begin b := Pop(); a := Pop(); case Bin(ValCompare(coGT, a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opGE:      begin b := Pop(); a := Pop(); case Bin(ValCompare(coGE, a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opAnd:     begin b := Pop(); a := Pop(); case Bin(ValAnd(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opOr:      begin b := Pop(); a := Pop(); case Bin(ValOr(a, b, r), r) of 1: Continue; 2: Exit(False); end; end;
      opNot:     begin a := Pop(); case Bin(ValNot(a, r), r) of 1: Continue; 2: Exit(False); end; end;
      opLoadVar:
        begin
          // See the note at opPushConst. FVars is sized to FProg.VarCount by Run
          // and only ever grows in RunFrom, so VarCount bounds both arrays.
          if Cardinal(ins.A) >= Cardinal(FProg.VarCount) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: variable ' +
                     IntToStr(ins.A) + ' is outside the ' +
                     IntToStr(FProg.VarCount) + ' this program declares')) then Continue else Exit(False);
          Push(FVars[ins.A]);
        end;
      opStoreVar:
        begin
          // Refused BEFORE the pop, so a `resume` retries a statement whose
          // operand stack is untouched -- the rule opStoreLocal follows.
          if Cardinal(ins.A) >= Cardinal(FProg.VarCount) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: variable ' +
                     IntToStr(ins.A) + ' is outside the ' +
                     IntToStr(FProg.VarCount) + ' this program declares')) then Continue else Exit(False);
          v := Pop();
          e := StoreCheck(FProg.VarTypes[ins.A], v, r);
          if not IsError(e) then
            FVars[ins.A] := r
          else
          begin
            if e.Code = peTypeMismatch then
              e := MakeError(peTypeMismatch, 'cannot store ' + KindName(v.Kind) +
                ' into ' + VarTypeName(FProg.VarTypes[ins.A]) + ' variable');
            if Fault(e) then Continue else Exit(False);
          end;
        end;
      opJumpIfFalse:
        begin
          v := Pop();
          if v.Kind <> vkBool then
            if Fault(MakeError(peTypeMismatch, 'condition is not a boolean')) then Continue else Exit(False);
          if not v.Bl then
          begin
            pc := ins.A;
            Continue;
          end;
        end;
      opJump:
        begin
          pc := ins.A;
          Continue;
        end;
      opReadData:
        begin
          if FDataPtr >= FProg.DataCount then
          begin
            if Fault(MakeError(peRuntime, 'out of DATA')) then Continue else Exit(False);
          end;
          Push(FProg.DataPool[FDataPtr]);
          Inc(FDataPtr);
        end;
      opRestore: FDataPtr := 0;
      { THE TWO DUPS INDEX FStack DIRECTLY, so they -- alone among the stack
        opcodes -- can read below FStack[0].

        Everything else takes its operands through Pop(), which bottoms out
        harmlessly at FSP = 0. These two compute a slot and read it, so a .pbc
        holding `DUPN 1000000` with an empty stack read a megabyte below the array
        and then REFCOUNTED each slot's Str field as if it were a string: an
        out-of-bounds read followed by a write through a garbage pointer, which
        arrived as "unhandled EAccessViolation" and exit 3. (2026-09-06.)

        WHY THE CHECK IS HERE AND NOT IN ValidateProgram. The loader verifies what
        an instruction says about itself -- a constant index, a variable index, a
        jump target. How DEEP the value stack is at an instruction is not a
        property of the instruction; it is a property of the path taken to reach
        it, and the loader has neither a control-flow graph nor a way to build a
        sound one: opGosub/opReturn pick a return address at run time, an ON ERROR
        handler is entered from any faulting instruction with FSP reset to the
        install point, `resume` re-enters mid-statement, and CallUserFunc re-enters
        ExecFrom at a function entry chosen by the host. A static answer would be
        unsound or would reject programs the compiler legitimately emits. FSP here
        is the real depth, so the refusal lives here, and it is one compare.

        ins.A is also re-checked for a negative: ValidateProgram runs on a LOADED
        program, and a program that came straight from the compiler never passed
        through it.

        THE SAME ARGUMENT NAMES THREE MORE OPCODES, and they are checked the same
        way, at opCall, opBreakpoint and opPrintUsing below. Each takes a COUNT
        from its own operand and then pops that many values, and the count is what
        an allocation is sized from. `CALL x, 2000000000` asked SetLength for two
        billion TValues; it did not fail and did not raise -- it COMMITTED the
        96 GB and left the machine paging until it was killed by hand (measured
        2026-09-06; see MaxStackDepth). The bound is FSP in all four cases: there
        is no honest reading of "pop N values" when the stack does not hold N, and
        FSP is a run-time fact for the reason spelled out above. }
      opNewRecord:
        begin
          if (Cardinal(ins.A) >= Cardinal(Length(FProg.Records))) or
             (FSP < Length(FProg.Records[ins.A].Fields)) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: record type ' + IntToStr(ins.A) +
                     ' is not one this program declares')) then Continue else Exit(False);
          if MaxMemoryBytes > 0 then
          begin
            Inc(FUncharged, Int64(Length(FProg.Records[ins.A].Fields)) * SizeOf(TValue));
            if (FUncharged >= MemCheckFrom) and (not RoomFor(0)) then Exit(False);
          end;
          rec := TPhosphorRecord.Create(FProg.Records[ins.A]);
          e := NoError();
          for i := 0 to High(rec.Vals) do
          begin
            e := FieldCheck(rec.Def, i, FStack[FSP - Length(rec.Vals) + i], r);
            if IsError(e) then Break;
            rec.Vals[i] := r;
          end;
          if IsError(e) then
          begin
            rec.Free;
            if Fault(e) then Continue else Exit(False);
          end;
          Dec(FSP, Length(rec.Vals));
          Push(ValHandle(RegisterHandle(rec)));
          if not HandlesWithin() then Exit(False);
        end;
      opLoadField:
        begin
          a := Pop();
          e := FindField(a, ins.A, rec, i);
          if IsError(e) then
            if Fault(e) then Continue else Exit(False);
          Push(rec.Vals[i]);
        end;
      opStoreField:
        begin
          v := Pop();
          a := Pop();
          e := FindField(a, ins.A, rec, i);
          if not IsError(e) then e := FieldCheck(rec.Def, i, v, r);
          if IsError(e) then
            if Fault(e) then Continue else Exit(False);
          rec.Vals[i] := r;
        end;
      opDup2:
        begin
          if FSP < 2 then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: DUP2 needs 2 values ' +
                     'but the stack holds ' + IntToStr(FSP))) then Continue else Exit(False);
          a := FStack[FSP - 2];
          b := FStack[FSP - 1];
          Push(a);
          Push(b);
        end;
      opDupN:
        begin
          if (ins.A < 0) or (ins.A > FSP) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: DUPN wants ' +
                     IntToStr(ins.A) + ' values but the stack holds ' +
                     IntToStr(FSP))) then Continue else Exit(False);
          // Duplicate the top ins.A values in order. dupBase is fixed before the
          // pushes because the INDEX has to survive a reallocation inside Push --
          // and so does the REFERENCE `FStack[dupBase + i]` names, which is the
          // part this comment used to leave out and Push now guarantees. Read the
          // note over Push before changing either.
          dupBase := FSP - ins.A;
          for i := 0 to ins.A - 1 do
            Push(FStack[dupBase + i]);
        end;
      opTrace:
        begin
          // Turn tracing on (a non-zero value) or off (0). A non-numeric value
          // reads as 0 through AsDouble, so it turns tracing off. NonFinite first:
          // `<> 0` on a NaN raises rather than answering (see NonFinite), and a
          // non-finite value is "not zero", so it turns tracing ON.
          v := Pop();
          FTrace := NonFinite(v) or (AsDouble(v) <> 0);
        end;
      opBreakpoint:
        begin
          // Pop the ins.A operand values (reverse of the push order) and then the
          // message. Report-and-continue: the host seam is invoked ONLY when
          // tracing is on AND a callback is installed -- a headless host installs
          // none, so BREAKPOINT then does nothing but balance the stack. It never
          // parks the VM, and it never writes back, so every operand VARIABLE the
          // source passed is left untouched (only copies of their values were
          // pushed).
          //
          // ins.A operands AND the message, so the stack must hold A + 1 -- which
          // is also what bounds the SetLength one line down. See the note at the
          // dups.
          if (ins.A < 0) or (ins.A >= FSP) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: BREAKPOINT wants ' +
                     IntToStr(ins.A) + ' operands and a message but the stack holds ' +
                     IntToStr(FSP) + ' values')) then Continue else Exit(False);
          SetLength(bpOps, ins.A);
          for i := ins.A - 1 downto 0 do
            bpOps[i] := Pop();
          v := Pop();   // the message
          { CHARGED BY `trace`, NOT BY WHO IS LISTENING.

            This was `FTrace and Assigned(OnBreakpoint)`, and that made
            MaxOutputBytes mean two different things depending on a decision the
            SCRIPT cannot see. Measured: `trace 1` plus one `breakpoint "msg", 1,
            22, 333` under a ceiling of 8 was refused by a host that installed a
            reporter and admitted by a host that did not -- one script, one
            ceiling, two verdicts. The other half of that same ceiling never
            asked: EmitOutput charges the bytes and then calls OnOutput only if
            something is there, so PRINT costs the same whether or not the host
            listens.

            This ceiling counts what the SCRIPT produces. A host's decision not
            to install a reporter is not the script printing less, exactly as a
            headless host is not a script that stopped printing. So the gate is
            `trace`, which IS the script's own switch: with tracing off the
            statement does nothing and costs nothing, which is the behaviour the
            language reference already describes. }
          if FTrace then
          begin
            { AND THE REPORT IS CHARGED, WHICH IT WAS NOT, AND THAT WAS A HOLE.

              MaxOutputBytes used to count what left through OnOutput and nothing
              else, so the whole BREAKPOINT stream was outside every ceiling this
              engine has. Measured on the build before this line existed: `trace 1`
              and one breakpoint inside a 100 000-iteration loop wrote 37.8 MB to
              a host's stderr at exit 0, from an eight-line program. The host had
              already bounded ONE report -- the console host caps the message, each
              operand and the whole line by name -- and the count of reports is the
              half no host can bound without lying about the program's state.

              WHAT IS CHARGED IS THE PAYLOAD THIS VM HANDS OVER: the message it
              built, plus each operand RENDERED THE WAY PRINT WOULD RENDER IT. Not
              what the host then writes -- a host that decorates a frame with a
              source name and brackets is spending its own bytes and knows it. The
              point is that the stream is now ON a ceiling instead of beside all
              four, so a host that sets one is protected by it; with
              MaxOutputBytes at 0 this is as unbounded as PRINT is, which is a
              configuration a host chose and not a hole in the engine.

              AND THE RENDERING IS NOT AN EXTRAVAGANCE; THE ESTIMATE WAS A WRONG
              ANSWER. This first spent TextLenOf, which prices any non-string at a
              flat 32 -- and TextLenOf's own header says the exactness does not
              matter "because the caller is deciding whether a growth is worth
              measuring and then measuring the heap itself". That is true of opAdd,
              which measures afterwards, and false here, where the number is SPENT
              against a threshold and nothing measures anything. Three small
              integers were charged 96 bytes for the 5 a host writes, and a program
              whose whole real output was 61 bytes was refused under a 100-byte
              ceiling: a guard refusing something legitimate, from an estimator
              reused outside the assumption written into it. ValToStr is the same
              rendering PRINT charges for the same values, so a BREAKPOINT report
              now costs what printing its payload costs. It runs once per report,
              on a path already gated by `trace`, and never per instruction.

              Charged BEFORE the seam fires, and the refusal is fatal like every
              other ceiling: the report that would cross it is not made at all,
              because half a frame on a debugger's stream is worse than none. }
            sTmp := ValToStr(v);
            growth := Int64(Length(sTmp));
            for i := 0 to High(bpOps) do
              growth := growth + Int64(Length(ValToStr(bpOps[i])));
            if (MaxOutputBytes > 0) and (FOutputBytes + growth > MaxOutputBytes) then
            begin
              LastError := MakeError(peLimit, 'output limit exceeded (' +
                                     IntToStr(MaxOutputBytes) + ' bytes)');
              ErrorLine := ins.Line;
              Exit(False);
            end;
            Inc(FOutputBytes, growth);
            // Charged above whatever the host installed; reported only if it did.
            if Assigned(OnBreakpoint) then OnBreakpoint(sTmp, ins.Line, bpOps);
          end;
        end;
      opStmt:
        begin
          // Mark this clean statement boundary; a fault resumes from here.
          stmtPC := pc; stmtSP := FSP; stmtFrameSP := FFrameSP;
          { THE DEBUG HOOK, AND THE WHOLE OF IT. It goes in this arm and nowhere
            else, for a reason that was measured rather than assumed: this engine
            has already costed both shapes. A test PER INSTRUCTION was 3 to 4
            percent on a tight arithmetic loop and was deleted as decoration (the
            memory check, whose note is a few dozen lines above this case); tests
            added to EXISTING case arms measured at no cost at all (the note
            beside it). An opStmt is one instruction in about fourteen of a tight
            loop, and this arm already runs on every one of them.

            IT IS ALSO THE ONLY PLACE THE RULE CAN BE EVALUATED. The obvious rule
            -- notice when the instruction's line differs from the last one -- is
            wrong against the bytecode this compiler emits: a `for` loop's
            increment instructions carry the `for` line and its body carries its
            own, so a per-instruction line rule fires twice per iteration and one
            Step Over lands on the `for` line every time round. Only the statement
            boundaries are statements.

            TWO CONSEQUENCES A HOST MUST EXPECT, both of them correct and both of
            them reported as bugs by anyone who does not know. A block TERMINATOR
            (`next`, `endwhile`, `endif`, `endfunction`) emits no boundary at all,
            so it can never be stopped on -- TProgram.StoppableLines omits those
            lines and an editor's gutter should too. And a `for` HEADER's boundary
            executes ONCE, before the loop top, so a breakpoint on the `for` line
            fires on entry and never again while a breakpoint on the body line
            fires every iteration.

            AND ONLY A SCRIPT'S STATEMENT IS ONE. B = 1 is a boundary the
            compiler opened for a loop's OWN test or increment
            (PhosphorCompiler, EmitLoopBoundary): it is a resume point -- the
            three assignments above are all it is for -- and not a place a
            person stepping through the program asked to stop, so the hook
            skips it and stepping is what it was before those existed. }
          if FDbgArmed and (ins.B = 0) then
            if not DebugPoll(ins.Line, pc, AStopFrameSP) then
              // daStop set FHalted and means the clean end opHalt means; a seam
              // that raised left it clear and set LastError. One test says which,
              // and it is the same value opHalt hands back.
              Exit(FHalted);
        end;
      { A MEANS TWO DIFFERENT THINGS AND B SAYS WHICH, so one check cannot cover
        both -- and the loader's does not try. ValidateProgram bounds A as a pc
        (-1..Count) for every SETERRHANDLER it sees, which is the RIGHT check when
        B = 0 and the WRONG one when B = 1, where A is an index into the constant
        pool. The two ranges overlap without agreeing: in a program of 200
        instructions and 3 constants, `SETERRHANDLER A=150, B=1` passes the loader
        untouched, and the first fault then reads Consts.Get(150) -- past the pool,
        past the array, and refcounts whatever Str field it lands on.

        So the operand is checked HERE, where B is in hand and says what A is. It
        cannot be moved into the loader without teaching the loader the same case
        split, and this file cannot reach into that one; a check the VM makes on
        the value it is about to USE is in any case the one that cannot be fooled
        by a second meaning added later. SETERRHANDLER runs once per `on error`
        statement, so the cost is not on any path that matters.

        B itself is bounded too. It was assigned straight into FErrHandlerMode and
        only ever compared against 1, so B = 7 quietly meant "goto", with A still
        carrying whatever the file said. }
      opSetErrHandler:
        begin
          if (ins.B <> 0) and (ins.B <> 1) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: ON ERROR mode ' +
                     IntToStr(ins.B) + ' is neither goto (0) nor call (1)')) then Continue else Exit(False);
          if ins.B = 1 then
          begin
            // call mode: A is the const-pool index of the handler's NAME.
            if (ins.A < 0) or (ins.A >= FProg.Consts.Count) then
              if Fault(MakeError(peRuntime, 'corrupt bytecode: ON ERROR CALL names ' +
                       'constant ' + IntToStr(ins.A) + ', outside the ' +
                       IntToStr(FProg.Consts.Count) + '-entry constant pool')) then Continue else Exit(False);
          end
          else
            // goto mode: A is a pc, or any negative for `on error goto 0`.
            if ins.A > FProg.Count then
              if Fault(MakeError(peRuntime, 'corrupt bytecode: ON ERROR GOTO ' +
                       IntToStr(ins.A) + ', outside a program of ' +
                       IntToStr(FProg.Count) + ' instructions')) then Continue else Exit(False);
          FErrHandlerMode := ins.B;   // 0 = goto a label (A = pc), 1 = call a func (A = name idx)
          if (ins.B = 0) and (ins.A < 0) then
            FErrHandler := -1         // on error goto 0 -- disable
          else
          begin
            FErrHandler := ins.A;     // installed (a pc for goto, a name index for call)
            if ins.B = 1 then FErrHandlerFuncIdx := ins.A;
            FErrHandlerSP := FSP; FErrHandlerFrameSP := FFrameSP;
            // Where the install was written. `on error goto h` with `h:` as the
            // last line of the file installs a pc of exactly FProg.Count, and
            // there is no instruction there to take a line from -- this is the
            // one the diagnostic names instead.
            FErrHandlerLine := ins.Line;
          end;
          FInHandler := False;        // (re-)installing re-arms the handler
        end;
      opResume:
        begin
          if not FInHandler then
          begin
            LastError := MakeError(peRuntime, 'resume without an active error handler');
            ErrorLine := ins.Line;
            Exit(False);
          end;
          FInHandler := False;
          // RestoreOverlap, on the next line, is what actually puts the
          // abandoned activation back, so it is also where the abandonment
          // record is settled -- and only if this resume reaches back to it.
          // The field above cannot say any of that: opSetErrHandler clears it
          // too, and `on error goto 0` inside a handler is not a resume, it is
          // the defect with one more line in it.
          RestoreOverlap();
          if ins.A = 1 then
            // resume next: continue at the statement after the one that failed
            ResumeAtNextStmt()
          else
            pc := FErrStmtPC;   // resume: retry the failing statement
          Continue;
        end;
      opHalt:
        begin
          // Flagged, not just returned. A re-entrant activation's Exit(True) reads
          // to CallUserFunc as "the routine returned a value", so a BASIC click
          // handler that says `end` used to pop the CALLER's pending operand as its
          // return value and leak the frame it had pushed.
          FHalted := True;
          Exit(True);
        end;
      opGosub:
        begin
          { THE GOSUB RETURN STACK IS BOUNDED FOR THE REASON THE VALUE STACK IS.
            This doubled without a ceiling, and no operand and no crafted bytecode
            is needed to sit on it -- `1000 gosub 1000` is three lines of source.
            Measured against the build that bounded only the value stack: 1543 MB
            in 1,3 s, still doubling, while the same loop with `goto` holds at
            2,7 MB. See MaxGosubDepth.

            FATAL, not a Fault: it is a resource ceiling like the step and output
            budgets, and a handler that caught it would be running with the return
            stack still pinned at the ceiling. The refusal is taken BEFORE the
            growth, so nothing is allocated on the way out. }
          if FCSP >= MaxGosubDepth then
          begin
            LastError := MakeError(peLimit, 'GOSUB nesting limit exceeded (' +
                                   IntToStr(MaxGosubDepth) + ' levels)');
            ErrorLine := ins.Line;
            Exit(False);
          end;
          if FCSP = Length(FCallStack) then
          begin
            // Clamped so the last doubling lands ON the ceiling instead of one
            // power of two past it; FCSP < MaxGosubDepth above, so the new length
            // is always greater than FCSP.
            i := (FCSP + 1) * 2;
            if i > MaxGosubDepth then i := MaxGosubDepth;
            SetLength(FCallStack, i);
          end;
          FCallStack[FCSP] := pc + 1;   // resume after the GOSUB
          Inc(FCSP);
          pc := ins.A;
          Continue;
        end;
      opReturn:
        begin
          if FCSP = 0 then
            if Fault(MakeError(peRuntime, 'RETURN without GOSUB')) then Continue else Exit(False);
          Dec(FCSP);
          pc := FCallStack[FCSP];
          Continue;
        end;
      { A LOCAL NEEDS AN ACTIVATION FRAME, and the frame it lands in decides how
        many slots there are.

        opReturn and opRetFunc, three lines up, already refuse to run on an empty
        stack of their own kind. These two did not, and a .pbc whose MAIN BODY
        contains `LOADLOCAL 0` reached FFrames[-1]: a read of a TCallFrame's
        dynamic-array header from before the array, and -- worse -- for the store a
        write through whatever that header happened to contain. Both arrived as
        "unhandled EAccessViolation" and exit 3, uncatchable, in a process the host
        owns. (2026-09-06.)

        The slot is bounded against THIS frame, not against the program. The loader
        can only bound it against the widest local table in the file, because
        nothing on disk says which function an instruction belongs to (see the note
        at opLoadLocal in ValidateProgram); a slot legal for the widest function and
        wild for the one actually running still indexed past the frame's Locals.
        That one has not been seen to fault -- a short array's slack is usually
        still mapped -- which is precisely the kind of luck that stops holding. The
        frame knows its own size, so ask the frame.

        STATIC OR RUN TIME: "is a frame live at this instruction" is a property of
        the PATH, not of the instruction, exactly like the stack depth the two dups
        need, so ValidateProgram cannot decide it and the dispatch loop must. The
        two tests are written as separate statements rather than one `or` so that
        the frame index is never formed before the frame is known to exist,
        whatever the boolean-evaluation switch is set to. }
      opLoadLocal:
        begin
          if FFrameSP = 0 then
            if Fault(BadLocal(ins.A, 'read')) then Continue else Exit(False);
          if (ins.A < 0) or (ins.A >= Length(FFrames[FFrameSP - 1].Locals)) then
            if Fault(BadLocal(ins.A, 'read')) then Continue else Exit(False);
          Push(FFrames[FFrameSP - 1].Locals[ins.A]);
        end;
      opStoreLocal:
        begin
          // Refused BEFORE the pop: the store never begins, so a `resume` retries a
          // statement whose operand is still where the saved overlap expects it.
          if FFrameSP = 0 then
            if Fault(BadLocal(ins.A, 'written')) then Continue else Exit(False);
          if (ins.A < 0) or (ins.A >= Length(FFrames[FFrameSP - 1].Locals)) then
            if Fault(BadLocal(ins.A, 'written')) then Continue else Exit(False);
          v := Pop();
          lt := FProg.UserFuncs[FFrames[FFrameSP - 1].FuncIndex].LocalTypes[ins.A];
          e := StoreCheck(lt, v, r);
          if not IsError(e) then
            FFrames[FFrameSP - 1].Locals[ins.A] := r
          else
          begin
            if e.Code = peTypeMismatch then
              if ins.B = 1 then      // a default, in the constructor of a record
                e := MakeError(peTypeMismatch, 'cannot store ' + KindName(v.Kind) + ' into ' + VarTypeName(lt) +
                  ' field ' + DefaultOf(FFrames[FFrameSP - 1].FuncIndex, ins.A))
              else
                e := MakeError(peTypeMismatch, 'cannot store ' + KindName(v.Kind) +
                  ' into ' + VarTypeName(lt) + ' local');
            if Fault(e) then Continue else Exit(False);
          end;
        end;
      opRetFunc:
        begin
          if FFrameSP = 0 then
            if Fault(MakeError(peRuntime, 'return outside a function')) then Continue else Exit(False);
          // The value is coerced to the function's suffix, or refused here, in the
          // function's own frame, at its `return` line. See SuffixCheck.
          if (FSP = 0) or not KindFits(FProg.UserFuncs[FFrames[FFrameSP - 1].FuncIndex].RetType,
                                       FStack[FSP - 1].Kind) then
          begin
            v := Pop();
            e := SuffixCheck(FProg, FFrames[FFrameSP - 1].FuncIndex, -1, v, r);
            if IsError(e) then if Fault(e) then Continue else Exit(False);
            Push(r);
          end;
          savedRet :=FFrames[FFrameSP - 1].ReturnAddr;  // value stays on the stack
          Dec(FFrameSP);
          // A re-entrant call (CallUserFunc) stops here, handing its return value
          // back to the host through the stack, when the frame it pushed unwinds.
          // Its frame carries no caller statement -- the caller is Pascal code, not
          // this activation -- so the restore below is deliberately not reached.
          if FFrameSP = AStopFrameSP then Exit(True);
          // Back in the caller: its statement boundary is the current one again.
          stmtPC := FFrames[FFrameSP].CallerStmtPC;
          stmtSP := FFrames[FFrameSP].CallerStmtSP;
          stmtFrameSP := FFrames[FFrameSP].CallerStmtFrameSP;
          pc := savedRet;
          Continue;
        end;
      opCall:
        begin
          argc := ins.B;
          { THE ARGUMENT COUNT IS AN OPERAND, and it sizes two allocations and
            three loops. ValidateProgram refuses a negative B and stops there; the
            useful bound is the other end, and it is FSP, which the loader cannot
            know (the note at the dups says why). `CALL f, 2000000000` used to
            reach `SetLength(args, 2000000000)` -- 96 GB of TValue -- and the
            EOutOfMemory raised inside the dispatch loop left the process as
            "unhandled", uncatchable, with the host's data still in it. }
          if (argc < 0) or (argc > FSP) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: CALL wants ' +
                     IntToStr(argc) + ' arguments but the stack holds ' +
                     IntToStr(FSP) + ' values')) then Continue else Exit(False);
          // A is the const-pool index of the callee's NAME, and it is read at
          // four places below. One bound, here, covers all four; see opPushConst.
          if Cardinal(ins.A) >= Cardinal(FProg.Consts.Count) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: CALL names constant ' +
                     IntToStr(ins.A) + ', outside the ' +
                     IntToStr(FProg.Consts.Count) + '-entry pool')) then Continue else Exit(False);
          // A user function shadows the library registry for the same name+arity.
          csite := nil;
          if FastPaths then
          begin
            csite := Site(pc, ins.A, argc);
            ufi := csite^.UserFunc;
          end
          else
            ufi := FProg.FindUserFunc(FProg.Consts.Get(ins.A).Str, argc);
          if ufi >= 0 then
          begin
            { AND THE FRAME MUST HOLD THE PARAMETERS. FindUserFunc matches on name
              AND arity, so argc = ParamCount here -- but the frame is sized from
              LocalTypes, and nothing in this file says the two agree. A .pbc whose
              function table claims one parameter and zero locals is refused by
              ValidateProgram, which is the right place for a fact the file
              carries; a program built in memory -- by the compiler, or by an
              embedder assembling a TProgram -- never passes through the loader at
              all, and this write goes out of bounds without it. }
            if argc > Length(FProg.UserFuncs[ufi].LocalTypes) then
              if Fault(MakeError(peRuntime, 'corrupt bytecode: ' +
                       FProg.UserFuncs[ufi].Name + ' is called with ' + IntToStr(argc) +
                       ' arguments but its frame holds ' +
                       IntToStr(Length(FProg.UserFuncs[ufi].LocalTypes)) +
                       ' locals')) then Continue else Exit(False);
            // Each argument is stored into its parameter as an assignment would
            // store it -- coerced in place on the stack, or refused at the CALL,
            // before anything about the frame has changed. See SuffixCheck.
            e := NoError();
            for i := 0 to argc - 1 do
            begin
              if not KindFits(FProg.UserFuncs[ufi].LocalTypes[i], FStack[FSP - argc + i].Kind) then
              begin
                e := SuffixCheck(FProg, ufi, i, FStack[FSP - argc + i], r);
                if IsError(e) then Break;
                FStack[FSP - argc + i] := r;
              end;
            end;
            if IsError(e) then if Fault(e) then Continue else Exit(False);
            { AND THE FRAME STACK IS BOUNDED, for the third time and the same
              reason. MaxCallDepth bounds RE-ENTRANT calls because those cost
              process stack; this bounds ORDINARY BASIC RECURSION, which is a jump
              inside this loop and costs only heap -- and so grew without any
              ceiling at all. `function f(n) return f(n+1)` reached 1020 MB in
              3,3 s. Two ceilings, because a frame's price is a fixed part and a
              per-slot part; see MaxFrameDepth. Fatal, before the growth, as at
              GOSUB. }
            if FFrameSP >= MaxFrameDepth then
            begin
              LastError := MakeError(peLimit, 'call depth limit exceeded (' +
                                     IntToStr(MaxFrameDepth) + ' activation frames)');
              ErrorLine := ins.Line;
              Exit(False);
            end;
            { The slot budget, charged on what the frame array will hold once this
              call has taken its index -- the slots already at that index are about
              to be replaced, so they are given back first.

              COMPARED AS `want > budget - held`, NOT `held + want > budget`. The
              left form never adds two numbers this routine does not control:
              LocalTypes comes from the program, and a .pbc claiming a local table
              near High(Integer) would make the sum wrap negative and pass a test
              it should fail. The right-hand side going negative -- which it does
              whenever RestoreOverlap has put back more than it took away -- is not
              a special case here: every non-negative want is then refused, which
              is exactly what a total already over the budget should do. }
            slots := Length(FProg.UserFuncs[ufi].LocalTypes);
            if FFrameSP < Length(FFrames) then
              Dec(slots, Length(FFrames[FFrameSP].Locals));
            if slots > MaxFrameSlots - FFrameSlots then
            begin
              LastError := MakeError(peLimit, 'local slot limit exceeded (' +
                                     IntToStr(MaxFrameSlots) + ' slots in ' +
                                     IntToStr(FFrameSP) + ' activation frames)');
              ErrorLine := ins.Line;
              Exit(False);
            end;
            Inc(FFrameSlots, slots);
            if FFrameSP = Length(FFrames) then
            begin
              i := (FFrameSP + 1) * 2;
              if i > MaxFrameDepth then i := MaxFrameDepth;
              SetLength(FFrames, i);
            end;
            if FastPaths then
            begin
              // The same frame, filled in place. No other name shares this Locals
              // array -- Fault and RestoreOverlap copy element by element -- so one
              // of the right length is reused as it stands.
              i := Length(FProg.UserFuncs[ufi].LocalTypes);
              if Length(FFrames[FFrameSP].Locals) <> i then
                SetLength(FFrames[FFrameSP].Locals, i);
              Dec(FSP, argc);
              for i := 0 to argc - 1 do
                CopyCell(@FFrames[FFrameSP].Locals[i], @FStack[FSP + i]);
              for i := argc to High(FProg.UserFuncs[ufi].LocalTypes) do
                DefaultCell(@FFrames[FFrameSP].Locals[i], FProg.UserFuncs[ufi].LocalTypes[i]);
            end
            else
            begin
              SetLength(FFrames[FFrameSP].Locals, Length(FProg.UserFuncs[ufi].LocalTypes));
              for i := argc - 1 downto 0 do
                FFrames[FFrameSP].Locals[i] := Pop();
              for i := argc to High(FProg.UserFuncs[ufi].LocalTypes) do
                FFrames[FFrameSP].Locals[i] := DefaultValue(FProg.UserFuncs[ufi].LocalTypes[i]);
            end;
            FFrames[FFrameSP].FuncIndex := ufi;
            FFrames[FFrameSP].ReturnAddr := pc + 1;
            // The caller's statement boundary rides on the frame and comes back at
            // the return, so a fault AFTER the call returns still resumes in the
            // caller. See TCallFrame.
            FFrames[FFrameSP].CallerStmtPC := stmtPC;
            FFrames[FFrameSP].CallerStmtSP := stmtSP;
            FFrames[FFrameSP].CallerStmtFrameSP := stmtFrameSP;
            Inc(FFrameSP);
            pc := FProg.UserFuncs[ufi].Entry;
            Continue;
          end;
          // library call (plain, or host-aware and given the VM to call back with)
          havePack := False;
          kindBits := 0;
          if csite <> nil then
            if argc = 0 then havePack := True
            else havePack := PackKinds(@FStack[FSP - argc], argc, kindBits);
          SetLength(args, argc);
          for i := argc - 1 downto 0 do
            args[i] := Pop();
          if havePack and csite^.KindsKnown and (csite^.Kinds = kindBits) then
            res := csite^.Res
          else
          begin
            SetLength(kinds, argc);
            for i := 0 to argc - 1 do
              kinds[i] := args[i].Kind;
            res := Registry.Resolve(FProg.Consts.Get(ins.A).Str, kinds);
            if havePack and res.Found then
            begin
              csite^.Res := res;
              csite^.Kinds := kindBits;
              csite^.KindsKnown := True;
            end;
          end;
          if not res.Found then
          begin
            if Fault(MakeError(peUnknownFunction,
              NoFunction(FProg, Registry, FProg.Consts.Get(ins.A).Str, args))) then Continue else Exit(False);
          end;
          e := NoError();
          // Cleared HERE, at the dispatch, not at the check: a library that calls
          // back in through CallUserFunc sets it, and only a call that got that far
          // may claim a ceiling was crossed. See FLimitFromInner.
          FLimitFromInner := False;
          // The safety net: a library function must never crash the interpreter.
          // Any Pascal exception it raises (e.g. an out-of-range Double->Int64 in a
          // conversion or index argument) is converted to a CATCHABLE engine error,
          // upholding "errors are values, the program keeps running" even for a
          // fault a library forgot to guard.
          try
            if res.IsHost then
              r := res.HostFunc(Self, args, e)
            else
              r := res.Func(args, e);
            { A LIBRARY CALL IS WHERE THE BIG ALLOCATIONS ARE, and the step-loop
              check could not see them: it fires every 4096 instructions, and a
              script that allocates gigabytes in forty does not reach it. Measured:
              twelve `string$(200000000)` into distinct globals is 3814 MB under a
              256 MB ceiling, rc 0.

              Asked HERE, after every library call, because that is exactly where
              a script's memory comes from that `opAdd` does not supply -- an
              array resized, a document parsed, an archive inflated, a list grown.
              One query per call against a call that costs 21 to 115 microseconds
              on this build is under a thousandth of it, so unlike the `+` path
              this one needs no threshold. }
          except
            on ex: Exception do
            begin
              r := Default(TValue);
              { NOT EVERY EXCEPTION IS AN ERROR THE PROGRAM CAN BE TOLD ABOUT.

                This net used to convert ALL of them to a catchable peRuntime,
                and for a bad argument -- a conversion, a range, a division --
                that is exactly right and stays. But it also handed an ACCESS
                VIOLATION to ON ERROR, and resuming a script after one means
                resuming on memory a wild write has already reached. The script
                then keeps going and answers wrongly, which is worse than the
                crash it replaced: a crash is loud.

                A state fault therefore ends execution here, before Fault is
                consulted, and carries peFatal so the host can tell it apart from
                a script error nobody handled. Whether the PROCESS survives is a
                separate question, answered by ContainFaults at the entry. }
              if IsStateFault(ex) then
              begin
                LastError := MakeError(peFatal,
                  ex.ClassName + ' in ' + FProg.Consts.Get(ins.A).Str +
                  ': ' + ex.Message);
                ErrorLine := ins.Line;
                FFaulted := True;
                Exit(False);
              end;
              e := MakeError(peRuntime, FaultText(ex));
            end;
          end;
          { The memory ceiling, asked after every library call (see the comment
            above the call) -- and the fifth, the handle level, for the same
            reason: a library call is the only thing that mints a handle. Both
            are asked HERE, after the net, and not inside it: a call that minted
            and then RAISED skipped them, and two hundred such calls under a
            ceiling of 100 finished with 200 live (2026-10-07). }
          if (MaxMemoryBytes > 0) and (not RoomFor(0)) then Exit(False);
          if not HandlesWithin() then Exit(False);
          if IsError(e) then
          begin
            { A BUDGET THAT CAME BACK FROM A NESTED ACTIVATION IS STILL A BUDGET.
              `callfunc` re-enters the VM through CallByName/CallUserFunc; when
              the inner ExecFrom aborts on a ceiling, that peLimit arrives here as
              an ordinary library error and would be handed to Fault -- catchable,
              which is exactly what a fatal limit must never be. It happens not to
              have been an escape for the step budget (FSteps is shared, so the
              outer loop re-fires it one instruction later), but that is an
              accident of which counter is per-VM and which is per-activation, and
              the value-stack ceiling stops being self-re-arming the moment
              CallUserFunc restores the stack it borrowed. Decided on the CODE, so
              it holds for every ceiling. peLimit has ELEVEN producers in this
              unit and `grep -n "MakeError(peLimit" engine/PhosphorVM.pas` is how
              that number is arrived at, every time, because this sentence has now
              been wrong twice by being remembered instead: memory (RoomFor) and
              output (EmitOutput), both nested in this routine; value stack,
              steps, time, GOSUB, call depth and local slots in this loop; the
              BREAKPOINT report's charge in the opBreakpoint arm; and the two
              frame ceilings again in CallUserFunc, which is NOT in this loop. And
              `grep -rn peLimit engine/ host/` finds none in any library or host,
              only the two places that NAME the code. So treating one as fatal
              here cannot swallow a legitimate library error. (Round two's report
              said "exactly four producers, all of them the ceilings in this
              loop"; the correction said nine and omitted memory, and then the
              breakpoint charge made it ten.) }
            if (e.Code = peLimit) and FLimitFromInner then
            begin
              LastError := e;
              ErrorLine := ins.Line;
              Exit(False);
            end;
            if Fault(e) then Continue else Exit(False);
          end;
          // The finiteness invariant (PhosphorValue, FiniteD) covers library
          // results too: exp(1000) overflows to +Inf inside the RTL, and pushing
          // that would put a value into the program that no later operator could
          // handle. It reports here instead, at the call that produced it.
          if FHalted then Exit(True);   // a callback ran END
          if (r.Kind = vkDouble) and (IsNan(r.Num) or IsInfinite(r.Num)) then
          begin
            if Fault(MakeError(peIntOverflow, FProg.Consts.Get(ins.A).Str +
              ' has no finite result for those arguments')) then Continue else Exit(False);
          end;
          Push(r);
        end;
      // --- classic console input -----------------------------------------------
      opInputLine: ReadInputLine();   // fill the input buffer; EOF just leaves it empty
      opInputField:
        begin
          e := InputField(ins.A, v);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          Push(v);
        end;
      opInputAll:
        begin
          Push(ValStr(Copy(FInBuf, FInPos, MaxInt)));
          FInPos := Length(FInBuf) + 1;
        end;
      opInputChars:
        begin
          a := Pop();   // count
          Push(ValStr(InputChars(SafeI32(a))));
        end;
      // --- classic file I/O ----------------------------------------------------
      opOpenFile:
        begin
          a := Pop();   // channel number (pushed last)
          b := Pop();   // path (pushed first)
          e := ChanOpen(SafeI32(a), ins.A, ValToStr(b));
          if IsError(e) then if Fault(e) then Continue else Exit(False);
        end;
      opCloseFile:
        begin
          if ins.A = 1 then
            CloseAllChannels()            // CLOSE with no argument: close every channel
          else
          begin
            a := Pop();
            e := ChanClose(SafeI32(a));
            if IsError(e) then if Fault(e) then Continue else Exit(False);
          end;
        end;
      opPrintFile:
        begin
          v := Pop();   // the value (pushed last)
          a := Pop();   // channel number (pushed first)
          e := ChanWrite(SafeI32(a), ValToStr(v));
          if IsError(e) then if Fault(e) then Continue else Exit(False);
        end;
      opFileField:
        begin
          a := Pop();   // channel number
          e := ChanField(SafeI32(a), ins.A, v);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          { A FILE READ IS A DOOR FOR MEMORY TOO, and these three asked nothing:
            `line input #` kept 1 GB from one line under a 256 MB ceiling
            (2026-10-11). The text exists by now -- its length is the file's, not
            known before the read -- so the heap is asked with it already held:
            the overshoot is the one read, as at a library call's exit. }
          if MaxMemoryBytes > 0 then
          begin
            Inc(FUncharged, TextLenOf(v));
            if (FUncharged >= MemCheckFrom) and (not RoomFor(0)) then Exit(False);
          end;
          Push(v);
        end;
      opFileLine:
        begin
          a := Pop();
          e := ChanLine(SafeI32(a), sTmp);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          if MaxMemoryBytes > 0 then   // see opFileField
          begin
            Inc(FUncharged, Length(sTmp));
            if (FUncharged >= MemCheckFrom) and (not RoomFor(0)) then Exit(False);
          end;
          Push(ValStr(sTmp));
        end;
      opFileChars:
        begin
          a := Pop();   // channel number (pushed last, on top)
          b := Pop();   // count (pushed first)
          e := ChanChars(SafeI32(a), SafeI32(b), sTmp);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          if MaxMemoryBytes > 0 then   // see opFileField
          begin
            Inc(FUncharged, Length(sTmp));
            if (FUncharged >= MemCheckFrom) and (not RoomFor(0)) then Exit(False);
          end;
          Push(ValStr(sTmp));
        end;
      opEofFile:
        begin
          a := Pop();
          e := ChanEof(SafeI32(a), bTmp);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          Push(ValBool(bTmp));
        end;
      opLofFile:
        begin
          a := Pop();
          e := ChanLof(SafeI32(a), nTmp);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          Push(ValInt(nTmp));
        end;
      opLocFile:
        begin
          a := Pop();
          e := ChanLoc(SafeI32(a), nTmp);
          if IsError(e) then if Fault(e) then Continue else Exit(False);
          Push(ValInt(nTmp));
        end;
      opSeekFile:
        begin
          a := Pop();   // the 1-based position (pushed last)
          b := Pop();   // the channel number (pushed first)
          // A 64-BIT NARROWING for the POSITION. Narrowing it to 32 bits clamped
          // every offset past 2 GB to 2147483647, so two different positions in a
          // large file collapsed onto one and `seek #1, lof(1) + 1` landed a
          // gigabyte inside the file instead of at its end. The channel NUMBER
          // stays 32-bit -- it is an index into a 255-entry table.
          //
          // SafeI64, not PhosphorValue's ArgI64: same clamping, but its NaN test
          // is a bit test rather than the `d <> d` that traps here. See SafeI64.
          e := ChanSeek(SafeI32(b), SafeI64(a));
          if IsError(e) then if Fault(e) then Continue else Exit(False);
        end;
      // --- formatted output ----------------------------------------------------
      opPrintUsing:
        begin
          // ins.A values AND the format string, so the stack must hold A + 1 --
          // the same bound, for the same allocation, as at BREAKPOINT and CALL.
          if (ins.A < 0) or (ins.A >= FSP) then
            if Fault(MakeError(peRuntime, 'corrupt bytecode: PRINT USING wants ' +
                     IntToStr(ins.A) + ' values and a format but the stack holds ' +
                     IntToStr(FSP) + ' values')) then Continue else Exit(False);
          SetLength(usingVals, ins.A);
          for i := ins.A - 1 downto 0 do usingVals[i] := Pop();
          v := Pop();   // the format string (pushed first)
          if not EmitOutput(FormatUsing(ValToStr(v), usingVals)) then Exit(False);
        end;
    else
      if Fault(MakeError(peRuntime, 'bad opcode ' + IntToStr(Ord(ins.Op)))) then Continue else Exit(False);
    end;
    Inc(pc);
  end;
  { CONTROL LEFT THE PROGRAM WITH A USER-FUNCTION ACTIVATION STILL OPEN.

    A label always lives at TOP LEVEL -- labels are recorded in Compile's
    top-level loop, which a function body never passes through, so `on error
    goto h` with `h:` written in the body answers "undefined label h" (measured).
    Every handler a function can install is therefore OUTSIDE it, and jumping to
    one leaves the call open, holding the caller's half-evaluated operands.
    `resume` and `resume next` are the only way back in: opRetFunc is the one
    opcode that pops a frame and PhosphorCompiler.pas:2170 emits it only inside a
    function body, while at top level `return <value>` is a parse error and bare
    `return` is opReturn, which answers "RETURN without GOSUB".

    THE DAMAGE IS ONE POP. Falling out of the loop answers Exit(True) with
    FHalted False, so CallUserFunc takes its success branch and runs `Result :=
    Pop()` at :3468 over an operand the CALLER still needs. Measured, on the
    shipped binary: the tail of the program ran a SECOND time and put two rows on
    disk from a program that appends one, at exit 0. Through a direct call the
    symptom is the other half of the same wound -- the rest of the calling
    statement is dropped, so `c = 1 + risky(1)` leaves c at its previous value,
    silently. Each occurrence also leaks one activation frame, so a long-running
    program of this shape dies at MaxFrameDepth naming the call site and nothing
    else. PhosphorCompiler.pas:724-725 asks for exactly this check, in these
    words: it is "the same defect through another door, and closing it belongs to
    the VM, which can see at fault time what this site cannot -- that a handler
    jump crossed a frame boundary."

    TWO ARMS, because there are two ways to cross that boundary and they leave
    completely different evidence behind.

    ARM 1, abandonedAt -- A HANDLER JUMPED OUT AND HAS NOT COME BACK.

    The question is asked ONCE, at the instant the jump happens, and the answer
    is kept in a LOCAL. Not one of the fields: every one of them can be rewritten
    from inside the very handler that is abandoning the call.

      - FInHandler is an ARM/DISARM FLAG, not a record of what happened.
        opSetErrHandler ends with `FInHandler := False` OUTSIDE its own if/else
        (:2527), so the DISABLE branch clears it too, and one `on error goto 0`
        written in the handler switched a check keyed on it straight off.
        Measured: the reproduction still put two rows on disk at exit 0.
      - FErrHandlerMode moves to 1 if the handler writes `on error call`.
      - FErrHandlerFrameSP and FErrStmtFrameSP describe the LAST fault, and a
        handler is free to take another one. A handler that abandons a call and
        then invokes an ordinary helper with its own resuming handler overwrites
        both with the helper's shallower, innocent numbers -- and that program
        walked through a check that read them at this line, at exit 0, with the
        duplicated row on disk. tests/negative/37 and /38.

    So the two fields are read where they are still fresh, in the goto arm of the
    fault dispatcher (:2036), and what is kept is the DEPTH the handler jumped
    out with. FErrHandlerFrameSP > 0 says the handler is running with an
    activation still under it, which top-level code cannot pop; FErrStmtFrameSP >
    0 says the failing statement really ran inside one, which separates the
    abandonment from a handler whose install is merely STALE -- `on error goto h`
    executed in a function that RETURNED leaves FErrHandlerFrameSP at that
    function's depth for the rest of the run, and a later fault at top level is
    correct and must stay correct (tests/suite/62).

    The OUTERMOST abandonment, because resumes nest: it is recorded only if
    nothing is recorded yet. What settles it is RestoreOverlap -- the one
    operation that actually puts an abandoned activation back -- and only when
    the fault it is putting back is the one the record was taken at, which
    FFaultSeq is what identifies. An inner handler resuming its own fault
    therefore leaves the outer abandonment on the record, which is precisely
    what a single boolean could not do; and the resume of the abandoning fault
    itself settles it even when the fault was raised a call DEEPER than the
    handler, which a comparison of the two depths got wrong. See RestoreOverlap.

    ARM 2, the honest frame depth -- NOTHING JUMPED; THE FUNCTION SIMPLY NEVER
    CAME BACK.

    `gosub` from inside a function to a top-level label that ends in `goto`
    abandons the activation just as thoroughly, with no `on error` anywhere in
    the program, so arm 1 has nothing to see. PhosphorCompiler.pas:715-716 names
    this spelling in the same sentence as the handler one -- "A subroutine that
    ends in `goto` instead of `return`, and a handler that never reaches
    `resume`, both abandon the activation exactly as `goto` does" -- and it put
    two rows on disk at exit 0 too. tests/negative/39 and /40.

    FFrameSP > 0 -- an activation is open at all. A TOP-LEVEL handler that never
    resumes ends with an empty frame stack, because the fault stands the frame
    pointer back at the level the handler was installed at (:1978); that shape is
    documented and ordinary, and is the false positive this fix was warned about.
    It is pinned by tests/suite/62, and hard: removing it refuses every program
    in the tree, because a clean top-level end reads 0 against the top level's
    floor of -1.

    FFrameSP > AStopFrameSP -- the open activation belongs to THIS run rather
    than to an outer one still live on the Pascal stack. Together the two are
    `FFrameSP > Max(AStopFrameSP, 0)`; apart they say what each half is for. Note
    what AStopFrameSP is NOT doing: it is not a depth being subtracted. RunFrom
    passes -1 (:1583) and CallUserFunc a real depth (:3460), so this term ALONE
    would call a clean top-level end (0 against -1) defective and this very
    defect (1 against 0) the same. It is a floor below which frames belong to
    someone else, and -1 is a floor the frame stack never reaches -- which is
    what the first term supplies.

    AND THIS SECOND TERM IS UNPINNED, DELIBERATELY, WHICH IS WORTH SAYING
    PLAINLY. It is here because ResumeAtNextStmt ends a re-entrant run on purpose
    at :1858-1860, popping to exactly AStopFrameSP and setting pc := FProg.Count
    -- documented legitimate traffic through this same line, and the reason the
    line exists at all is to avoid resuming to a re-entrant frame's ReturnAddr of
    -1. Removing the term breaks nothing measurable: the whole suite, both other
    corpora, a generated sweep of 78 on-error and gosub shapes, 31 hand probes
    and eight programs written for no other purpose than to reach that exit all
    stay green, and a trace build printing FFrameSP and AStopFrameSP at this line
    showed every one of them arriving with AStopFrameSP = -1, the top level. The
    reason appears to be that the compiler's implicit end-of-body return is
    always inside the body, so the resume lands on it and leaves through
    opRetFunc instead. I could not construct a program from BASIC source that
    reaches :1860, so I cannot pin this term -- and I am not dropping it on that
    basis either, because failing to reach an exit is not proof it is
    unreachable, the engine documents it as legitimate, and the cost of the term
    is one comparison while the cost of being wrong is refusing a correct
    program. tests/suite/64 covers the shape it protects even though no mutation
    of this term makes that file fail.

    FFrameSP > inventedTo -- AND THE FRAME UNDER US IS ONE SOMEBODY PUSHED.
    FFrameSP is an honest count everywhere except one line.
    `grep -n 'FFrameSP :=|Inc(FFrameSP)|Dec(FFrameSP)'` over this unit finds nine
    sites: two resets, two pushes, two pops, CallUserFunc's restore,
    RestoreOverlap's restore -- and the fault dispatcher's, which stands the VM at
    the handler's REMEMBERED depth. When that handler's install is stale the
    remembered depth is above the real one and the line fabricates frames over
    slots a returned call left behind. The program is correct (nothing is pending,
    and the top level has no opcode that could return from those slots), so the
    assignment stays as it is and the dispatcher records how far up the
    fabrication reaches instead.

    A LEVEL AND NOT A FLAG, and the difference is a whole spelling of the defect.
    The first version of this was a Boolean, switched off for the rest of the
    activation by any stale install -- which is safe, because standing down can
    only miss, never misfire, but which also left a program that stale-installs
    AND THEN gosub-abandons a direct call with nothing looking at it: arm 1 has no
    record to take (a gosub touches no ON ERROR state) and arm 2 had switched
    itself off. Measured on that build: exit 0, stderr empty, the statement after
    the abandoned call silently dropped. A level keeps the discount exactly as
    wide as the fabrication -- slots pushed ABOVE it are ordinary activations that
    an opCall put there -- so that program is refused while the one the Boolean
    existed for is not. That one is tests/suite/65: a handler over a stale install
    that calls a helper which resumes, which a frame-only build refused and a
    generated sweep caught. It ends with FFrameSP exactly AT the mark.

    The mark moves in two places and only ever to a level the frame pointer is
    being set to at the same moment: up in the dispatcher when the assignment
    fabricates, down in RestoreOverlap when a resume reaches back past it and
    those slots stop existing. So FFrameSP is never left below it, and it can
    never be too LOW -- which is the only direction that could refuse a correct
    program. Too high is a missed detection, and one shape still is: an
    abandonment made BEFORE the fabrication is buried under it, because the mark
    then stands above the open frame. Arm 1 sees every ON ERROR spelling of that
    -- its record is taken at the jump, before anything later can bury it -- so
    what is left uncaught is a `gosub` abandonment followed by a stale-deep
    install's fault. It is written up in docs/libraries/err.md.

    THE HANDLER IS DISARMED AS THIS IS REPORTED, and that is measured too. This
    error travels: through callfunc it comes back to the OUTER activation's
    opCall, which offers it to whatever handler is installed -- and that is this
    same handler. The first build of this check left it armed, so the handler ran
    a SECOND time, put the second ledger row on disk anyway, and reported itself
    nested inside itself. FErrHandlerSP and FErrHandlerFrameSP describe a stack
    that has just been abandoned, so it no longer has anywhere to run. Disarmed,
    opCall's Fault sees no handler and the error aborts once. }
  if (abandonedAt >= 0) or
     ((FFrameSP > 0) and (FFrameSP > AStopFrameSP) and (FFrameSP > inventedTo)) then
  begin
    FInHandler := False;
    FErrHandler := -1;
    if abandonedAt >= 0 then
    begin
      { The handler's own line and the error it took, both SNAPSHOTTED at the
        jump for the reason the verdict is: reading FErrHandler here names
        whatever was installed last (`on error goto 0` leaves it at -1, which
        used to print "at the end of the program"), and reading FErrMsg here
        names whatever faulted last, which may be an inner fault that was
        handled correctly. }
      if abandonedLine > 0 then
        hLine := 'at line ' + FProg.LineText(abandonedLine)
      else if abandonedInst > 0 then
        // The label is the last thing in the file, so the handler has no body and
        // no line of its own. Name where it was PUT there instead: saying "at the
        // end of the program ... and ran to the end of the program" said the same
        // clause twice and gave the reader nothing to go and look at.
        hLine := 'installed at line ' + FProg.LineText(abandonedInst)
      else
        hLine := 'at the end of the program';
      LastError := MakeError(peRuntime,
        'the ON ERROR GOTO handler ' + hLine + ' took ''' + abandonedMsg +
        ''' and ran to the end of the program without ''resume'' or ''resume next'', ' +
        'so the call to ' + abandonedName + ' it was raised inside was never returned from. ' +
        'Resume from the handler, or install it with ''on error call'', which comes ' +
        'back by itself -- a label is always outside the function, so a handler that ' +
        'does neither abandons the call');
      ErrorLine := abandonedFrom;
    end
    else
    begin
      { WHICH ACTIVATION ARM 2 NAMES: the innermost frame still open, which is
        what it just judged. This read lives INSIDE arm 2's branch, not above the
        `if`, and that placement is the whole of it: arm 1 can be the reason we
        are here, and arm 1 does not require FFrameSP > 0, so `FFrames[FFrameSP -
        1]` above the branch indexes -1 whenever it is not. Measured, and by a
        mutation rather than by reading: dropping RestoreOverlap's clear left an
        abandonment recorded across a resume that had popped back to the top
        level, and tests/suite/63 died with an access violation instead of the
        refusal it was written to catch -- a test failing for the wrong reason.
        Arm 1 needs none of this anyway: it carries the name it took at the jump,
        because by here FFrameSP - 1 can also point into frames a stale install
        had the dispatcher invent, and it did -- this named the function that had
        RETURNED rather than the one left open.

        A frame's FuncIndex only ever comes from FindUserFunc, which answers -1
        or a real index and opCall refuses -1, so it needs no bound; Entry does,
        because TProgram.Instr does not bound itself, and ResumeAtNextStmt bounds
        the same field for the same reason at :1816. }
      ufi := FFrames[FFrameSP - 1].FuncIndex;
      abName := FProg.UserFuncs[ufi].Name;
      if (FProg.UserFuncs[ufi].Entry >= 0) and (FProg.UserFuncs[ufi].Entry < FProg.Count) then
        abLine := FProg.Instr(FProg.UserFuncs[ufi].Entry).Line
      else
        abLine := 0;
      LastError := MakeError(peRuntime,
        'control reached the end of the program inside ' + abName + ', so the call ' +
        'to it was never returned from. A ''gosub'' made inside a function must ' +
        '''return'', and an ON ERROR handler a function installs must ''resume'' -- ' +
        'a label is always outside the function, so jumping to one leaves the call ' +
        'open and only those two ways go back into it');
      ErrorLine := abLine;
    end;
    Exit(False);
  end;
  Result := True;
end;

procedure TPhosphorVM.EndOfTopLevel;
begin
  { A DEBUGGER'S STOP IS NOT A TOP LEVEL THAT FINISHED, and this is the one
    place the difference can be told. Prepare calls this after a successful run
    so that the `end` the language reference teaches does not poison every later
    CallFunction. A run that ended because the host returned daStop ended where
    the host said, with the rest of the top level unexecuted -- so clearing the
    flag would open a session on a script that never finished initialising, and
    say nothing. The host that asked for the stop gets what it asked for: the
    session stays closed, and CallUserFunc refuses by name. }
  if FHaltedByDebug then Exit;
  FHalted := False;
end;

function TPhosphorVM.ErrTrapLive: Boolean;
begin
  Result := (FErrHandler >= 0) and (not FInHandler);
end;

procedure TPhosphorVM.ClearError;
begin
  FErrCode := 0;
  FErrMsg := '';
  FErrLine := 0;
end;

{ THE READ-ONLY WINDOW. See the block over the declarations for the lifetime.

  Each of these answers for an index it was not given, rather than indexing and
  hoping. DbgGlobalCount is the program's DECLARED count, not Length(FVars): Run
  sizes the slots to it and RunFrom only grows them, so the two normally agree --
  but FProg is assigned before the slots are sized, and a contained fault leaves
  them in whatever state the unwinding left them. The count a host loops over must
  be the one the program declares, and an index with no slot behind it reads as
  the default for its declared type, which is what the VM itself would read. }
function TPhosphorVM.DbgProgram: TProgram;
begin
  Result := FProg;
end;

function TPhosphorVM.DbgGlobalCount: Integer;
begin
  if FProg = nil then Exit(0);
  Result := FProg.VarCount;
end;

function TPhosphorVM.DbgGlobal(AIndex: Integer): TValue;
begin
  Result := Default(TValue);
  if (FProg = nil) or (AIndex < 0) or (AIndex >= FProg.VarCount) then Exit;
  if AIndex > High(FVars) then
  begin
    if AIndex <= High(FProg.VarTypes) then
      Result := DefaultValue(FProg.VarTypes[AIndex]);
    Exit;
  end;
  Result := FVars[AIndex];
end;

function TPhosphorVM.DbgFrameDepth: Integer;
begin
  Result := FFrameSP;
end;

function TPhosphorVM.DbgGosubDepth: Integer;
begin
  Result := FCSP;
end;

function TPhosphorVM.DbgFrameFunc(AFrame: Integer): Integer;
begin
  if (AFrame < 0) or (AFrame >= FFrameSP) then Exit(-1);
  Result := FFrames[AFrame].FuncIndex;
end;

function TPhosphorVM.DbgFrameCallerLine(AFrame: Integer): Integer;
var
  callPC: Integer;
begin
  Result := -1;
  if (AFrame < 0) or (AFrame >= FFrameSP) then Exit;
  { -1 is what a frame with no caller boundary carries, and the top-level frame
    of a CallFunction entered from a host is one. Bounds-checked against the
    program as well: a .pbc is a file, and a pc read out of one is an input. }
  callPC := FFrames[AFrame].CallerStmtPC;
  if (FProg = nil) or (callPC < 0) or (callPC >= FProg.Count) then Exit;
  Result := FProg.Instr(callPC).Line;
end;

function TPhosphorVM.DbgFrameLocalCount(AFrame: Integer): Integer;
begin
  if (AFrame < 0) or (AFrame >= FFrameSP) then Exit(0);
  Result := Length(FFrames[AFrame].Locals);
end;

function TPhosphorVM.DbgLocal(AFrame, ASlot: Integer): TValue;
begin
  Result := Default(TValue);
  if (AFrame < 0) or (AFrame >= FFrameSP) then Exit;
  if (ASlot < 0) or (ASlot > High(FFrames[AFrame].Locals)) then Exit;
  Result := FFrames[AFrame].Locals[ASlot];
end;

{ ------------------------------------------------------------------------------
  THE STEP STATE MACHINE.
  ------------------------------------------------------------------------------ }

procedure TPhosphorVM.ArmDebug(const ALines: array of Integer; AStopAtEntry: Boolean);
var
  i, j, n, t: Integer;
begin
  { Copied, then insertion-sorted, then de-duplicated in place. Insertion sort
    because the input is a host's breakpoint list -- tens of entries, usually
    already ascending because an editor hands them over in file order -- and on an
    already-sorted list this is one pass of comparisons and no writes. It is not
    on any path that runs per instruction: the whole point of handing the VM a SET
    is that arming happens when the host says so and every boundary after it is a
    search. }
  SetLength(FDbgLines, Length(ALines));
  for i := 0 to High(ALines) do FDbgLines[i] := ALines[i];
  for i := 1 to High(FDbgLines) do
  begin
    t := FDbgLines[i];
    j := i - 1;
    while (j >= 0) and (FDbgLines[j] > t) do
    begin
      FDbgLines[j + 1] := FDbgLines[j];
      Dec(j);
    end;
    FDbgLines[j + 1] := t;
  end;
  n := 0;
  for i := 0 to High(FDbgLines) do
    // A line of 0 or less is not a line any source has; opStmt carries one only
    // in a hand-written .pbc. Dropping it here means a host cannot arm a set that
    // no boundary can ever match and then wonder why nothing stops.
    if (FDbgLines[i] > 0) and ((n = 0) or (FDbgLines[i] <> FDbgLines[n - 1])) then
    begin
      FDbgLines[n] := FDbgLines[i];
      Inc(n);
    end;
  SetLength(FDbgLines, n);
  FDbgEntryPending := AStopAtEntry;
  // A pending interrupt does not survive a re-arm; see InterruptDebug.
  InterlockedExchange(FDbgInterrupt, 0);
  FDbgArmed := True;
end;

procedure TPhosphorVM.DisarmDebug;
begin
  FDbgArmed := False;
  FDbgLines := nil;
  FDbgMode := dmRun;
  FDbgDepth := 0;
  FDbgGosub := 0;
  FDbgLine := -1;
  FDbgPC := -1;
  FDbgEntryPending := False;
  { FDbgInSeam IS NOT PART OF THE ARMING AND IS NOT CLEARED HERE. It says a seam
    call is live on the Pascal stack, which disarming cannot change and cannot
    know. A host that re-syncs the editor's breakpoints from inside a stop -- the
    natural way to write "replace the set" is DisarmDebug then ArmDebug -- used to
    erase the re-entrancy guard with the set, so its very next CallFunction was
    stopped inside its own stop, once per boundary, each level re-syncing and
    evaluating again: 11 stops at seam depth 2 against a control of 1 at depth 1,
    and bounded only by MaxCallDepth without a guard on the host's own side. See
    the field's declaration for the rule this is one half of. }
  InterlockedExchange(FDbgInterrupt, 0);
end;

procedure TPhosphorVM.InterruptDebug;
begin
  InterlockedExchange(FDbgInterrupt, 1);
end;

function TPhosphorVM.DebugAttached: Boolean;
begin
  Result := FDbgArmed;
end;

procedure TPhosphorVM.DebugCapture(ALine, APC: Integer);
begin
  FDbgDepth := FFrameSP;
  FDbgGosub := FCSP;
  FDbgLine := ALine;
  FDbgPC := APC;
end;

{ HOW DEEP THE BOUNDARY WE ARE AT IS, AGAINST THE ONE A STEP WAS ASKED AT: -1
  shallower, 0 the same, +1 deeper. The pair is (activation frames, GOSUB return
  addresses) compared lexicographically, because both are calls and only the first
  is a frame. Its one inexactness is written where it can be met: a subroutine
  abandoned by `goto` instead of `return` leaves its entry on FCallStack for the
  rest of the run (tests/negative/45 and 46 pin that shape), so a step OUT asked
  for inside such a subroutine never sees a shallower boundary. That program has
  no return point to step out TO, and the answer before this pair existed was the
  same silence in EVERY gosub, not only the abandoned one. }
function TPhosphorVM.DebugRelDepth: Integer;
begin
  if FFrameSP <> FDbgDepth then
  begin
    if FFrameSP < FDbgDepth then Result := -1 else Result := 1;
  end
  else if FCSP <> FDbgGosub then
  begin
    if FCSP < FDbgGosub then Result := -1 else Result := 1;
  end
  else
    Result := 0;
end;

procedure TPhosphorVM.DebugRebase(ANewFrameSP: Integer);
begin
  if not FDbgArmed then Exit;
  { WHERE THE STEP WAS ASKED HAS STOPPED EXISTING. A fault dropping to a handler's
    level, a resume climbing back to the failing statement's, and an unwound
    re-entrant call all move the frame pointer wholesale, past frames nobody
    returned from. The depth the step was captured at is then a number about a
    stack that is gone.

    A LINE OF -1 IS "NOWHERE", so the next boundary differs from it whatever line
    it carries. That is the half a depth alone cannot do: a resume can land back
    on the very line the step was asked on, at the very depth it was asked at, and
    a comparison against the old pair would say "not yet" for a jump the user has
    every right to see.

    AND ONLY A STEP IS PROMOTED. If the host said `continue`, a fault is not a
    reason to stop -- that would be a debugger refusing to do the one thing it was
    told, and every ON ERROR / resume in a loop would stop the program on every
    iteration. dmRun stays dmRun; anything else becomes dmStepInto, so the user
    sees where the handler took them and then carries on stepping from there.

    THE GOSUB HALF OF THE DEPTH IS REBASED FROM THE VALUE THAT ACTS. No fault
    path unwinds FCallStack -- a handler reached from inside a subroutine runs
    with that subroutine's return address still on it -- so the honest new
    reference is whatever FCSP is NOW, not zero and not what it was. Writing the
    frame half and leaving this one is the "what else is keyed by what you saved"
    question with a different answer, and it would make the pair describe two
    different moments.

    WHICH OF THESE LINES IS PINNED, measured by removing each one and rebuilding
    with -B. The DEPTH and the PROMOTION are both caught by tests/probe_step.lpr,
    at two different call sites. THE OTHER THREE ARE NOT, and it is worth saying
    exactly why rather than calling them uncovered, because the reason is a proof
    and not a gap in the fixtures:

      after this procedure runs, FDbgMode is dmRun or dmStepInto and nothing
      else. dmRun consults none of these fields. dmStepInto's rule is line, pc
      and FRAME -- it does not consult FDbgGosub at all -- and the line and pc it
      does consult have just been set to "nowhere", which makes the very next
      boundary differ whatever it carries. So between this procedure and the next
      DebugCapture, FDbgGosub is dead, and FDbgLine and FDbgPC can only decide a
      boundary that carries BOTH the same line and the same pc AND the same depth
      as the one the step was asked at -- which needs a `resume` retrying the
      failing statement with no boundary in between to re-capture on.

    All three stay. Leaving a gosub depth or a line number pointing into a scope
    that has gone is a trap for whoever edits this next -- the first time someone
    writes a fourth step mode that reads one of them, the deadness stops being
    true -- and the whole point of this procedure is that the four fields are ONE
    value that moves together or not at all. }
  FDbgDepth := ANewFrameSP;
  FDbgGosub := FCSP;
  FDbgLine := -1;
  FDbgPC := -1;
  if FDbgMode <> dmRun then FDbgMode := dmStepInto;
end;

{ GIVE THE WINDOW BACK AS IT GOES, NOT WHEN IT CLOSES.

  The two wall clocks are corrected by moving their starts forward, and the first
  version of this correction did it once, in the seam's finally. That repairs the
  script's CONTINUATION and not the WINDOW: while the host is still inside the
  seam both clocks still say the run has been going for as long as the person has
  been looking at the breakpoint, so anything the host does in there that
  re-enters the engine is judged against it. Measured on both machines, with a
  control: one prepared session, TimeoutMs 400, a seam that evaluates burn(300000)
  through CallFunction -- which docs/embedding.md names as the watch-expression
  path -- answers 45000150000 with no pause in front of it and `time limit
  exceeded (400 ms)` after a 900 ms one. The budget's own clock is the same hole
  with a different sentence: `string$: that would take 40 units of work and only 0
  are left`.

  So the window is marked at its start and credited at every point the host can
  re-enter, rather than measured at the end. FDbgParkMark is "the instant from
  which un-credited window time has accumulated"; this gives back everything since
  it and re-marks at now, which makes it safe to call as often as there are doors.

  WHAT IS CREDITED IS IDLE, NOT EXECUTION. A host that spends the window running
  SCRIPT -- a watch expression is exactly that -- is charged for it, and
  CallUserFunc re-marks on the way out so that the next credit cannot hand it
  back. That is the same answer the heap already gives two paragraphs down in
  DebugPoll's header, for the same reason and now on every lane: an evaluation's
  milliseconds, its instructions and its bytes are all the script's, and a rule
  that charged two of the three and credited the other would be this project's
  oldest failure mode -- judging a different copy of the value than the one that
  acts. It is also the direction that cannot be exploited.

  AND THE EVALUATION IS STILL BOUNDED, which is the half that has to be measured
  rather than assumed. Lyra gives an evaluation a clock of its OWN because it
  SUSPENDS the script's at the start of the stop, so without one there would be no
  ceiling left to refuse a runaway watch and `print anInfiniteFunction()` hangs the
  session. This engine credits instead of suspending, so the script's own
  TimeoutMs is still standing over the evaluation: measured, a watch on a
  thirty-million-iteration function under a 400 ms ceiling is refused at 400 ms and
  control comes back to the host. A second clock would buy nothing here and would
  need a lane of its own in every ceiling. }
procedure TPhosphorVM.DebugCreditPark;
var
  nowTick, gone: QWord;
begin
  nowTick := GetTickCount64();
  { FStartTick CANNOT BE PUSHED PAST NOW BY THIS, which matters because it is a
    QWord and the ceiling reads `GetTickCount64 - FStartTick`: one millisecond
    into the future would wrap that to about 18 quintillion and refuse the run for
    ever. It cannot happen here by construction rather than by a clamp -- every
    credited interval is a disjoint sub-interval of the run, ending at the `now`
    this line just read, so the sum of them is at most the run's own elapsed time.
    PhosphorBudget.BudgetParked takes an argument from a caller instead of
    measuring, so it clamps. }
  if nowTick > FDbgParkMark then
  begin
    gone := nowTick - FDbgParkMark;
    Inc(FStartTick, gone);
    BudgetParked(Int64(gone));
  end;
  FDbgParkMark := nowTick;
end;

procedure TPhosphorVM.DebugBeginRun;
begin
  { The ARMING survives a run and the STEP does not. A host arms once, before
    Run, and every run of that VM is debugged; a step is a question about one
    boundary and means nothing across a run boundary. FDbgEntryPending is part of
    the arming on purpose -- "stop at entry" is about the next run, and Prepare,
    Run and every CallFunction each start one.

    CALLED FROM THE THREE DOORS THAT START AN EXECUTION FOR A HOST: Run,
    RunFrom (so each REPL line is its own), and CallUserFunc when FExecDepth is
    still 0 (so a host's CallFunction is too). NOT from a re-entrant
    CallUserFunc, which is `callfunc` or an `on error call` handler: those are
    the same run continuing, and a step in progress must travel through them.

    HELD BY probe_step's CheckStepDoesNotSurviveARun, in three directions --
    across two REPL lines, across a prepared run into the host's first
    CallFunction, and NOT across a script's callfunc. The sentence at the top of
    this block was true and unpinned for a round: deleting `FDbgMode := dmRun`
    from here passed every probe on both operating systems, because the only door
    that could then show it (Run) builds a fresh VM per call and the two that
    reuse one were untested. A claim in a comment is a promise; this is the
    proof. }
  FDbgMode := dmRun;
  FDbgDepth := 0;
  FDbgGosub := 0;
  FDbgLine := -1;
  FDbgPC := -1;
  { AND NOT FDbgInSeam, WHICH THIS ROUTINE ALSO USED TO CLEAR. Same rule as
    DisarmDebug's, reached from the other side: the flag describes the Pascal
    stack and only DebugPoll owns that frame. Here the clearer was inert rather
    than wrong -- the seam is called from inside ExecFrom, so FDbgInSeam can only
    be True at FExecDepth >= 1, and of this routine's three callers the host-door
    one is guarded on FExecDepth = 0 while Run and RunFrom on the SAME VM from
    inside its own seam have already destroyed the activation the seam returns
    into. It goes anyway. A flag with two "just in case" clearers is how the
    DisarmDebug defect was written, and a leaked FDbgInSeam fails loudly (the seam
    never fires again) rather than silently. }
end;

function TPhosphorVM.DebugLineArmed(ALine: Integer): Boolean;
var
  lo, hi, mid: Integer;
begin
  lo := 0;
  hi := Length(FDbgLines) - 1;
  while lo <= hi do
  begin
    mid := lo + (hi - lo) div 2;
    if FDbgLines[mid] = ALine then Exit(True);
    if FDbgLines[mid] < ALine then lo := mid + 1 else hi := mid - 1;
  end;
  Result := False;
end;

{ ASK THE HOST WHAT HAPPENS NEXT, IF THIS BOUNDARY IS ONE IT WANTED. True = keep
  running. False = stop the activation, and FHalted says which kind of stop it is:
  set means daStop, which is the clean end `end` gives; clear means the seam
  raised and LastError describes it.

  WHAT PARKING IN HERE COSTS THE SCRIPT, AND WHAT IS GIVEN BACK. A host may sit in
  this call for a minute while a person reads a stack trace. The engine has five
  ceilings and a sixth lane, and a minute of parked wall clock is not the script's
  in any of them:

    MaxSteps        an instruction count. Correct by construction -- parking
                    executes no instruction -- and nothing is done about it.
    TimeoutMs       wall clock, from a tick taken once per run. GIVEN BACK:
                    FStartTick moves forward by the parked milliseconds.
    the budget      a SECOND wall clock, started by BudgetBegin from the same
                    TimeoutMs and read by every library call that consults RULE 1.
                    GIVEN BACK, through BudgetParked. Correcting the first and not
                    this one is the shape this project calls fixing the instance:
                    the script keeps running and its next regex_find$ is refused
                    for time a person spent looking at a breakpoint.
    MaxMemoryBytes  measured as process heap against a floor sampled when the run
                    began, so a debug adapter that buffers a JSON frame in here
                    charges those bytes to the SCRIPT. GIVEN BACK: the heap is
                    sampled either side and the floor moves by the difference, so
                    what the host added while parked is the host's. The VM's own
                    comment at RoomFor records this class measured for a GUI host
                    freeing memory from OnOutput -- 1516 MB through a 32 MB
                    ceiling -- which is the same hole through a different seam.
    MaxOutputBytes  counts what the SCRIPT pushes through an output seam. A host
                    writing its own debug frames to its own stream is not the
                    script printing, and nothing here charges it. A host that
                    writes through OnOutput from in here is printing on the
                    script's behalf and is charged, which is also right.
    MaxHandles      the LIVE count in the process's handle table, asked after a
                    library call. Parking mints none, so nothing is given back.
                    A host that registers handles of its own while parked
                    shares the table and is counted; that is the process-wide
                    table (ledger d13) being what it says it is.

  A HOST THAT RUNS SCRIPT CODE WHILE PARKED IS NOT CREDITED AT ALL, and that is
  the one asymmetry in here. TPhosphorEngine.CallFunction on a stopped frame is
  exactly what a watch expression is, and the bytes it allocates are the SCRIPT's:
  crediting the whole window back would have handed a program a way past its own
  memory ceiling by asking a debugger to run the allocation for it. Measured
  before this term existed: the same five million bytes of script globals was
  refused at rc 4 when the script built them and allowed at rc 0 when a host
  evaluated the identical function from a stop, on both operating systems.

  The engine cannot separate the host's frame buffer from the script's array once
  both happened inside one window, so it declines to credit the window -- the
  direction where a number it does not know is not silently spent by the script.
  FExecEntries is how it knows, and it is the count that ACTS rather than a flag
  at one door: any re-entry through any door moves it. What that costs is a host
  which both sets MaxMemoryBytes and evaluates from a stop paying for its own
  adapter out of the script's ceiling, and the real answer to that is an
  evaluation with a budget of its OWN -- the operator's, not the script's -- which
  belongs to the adapter piece and not to this seam.

  A SEAM THAT RAISES DOES NOT UNWIND THE INTERPRETER. The host is on a socket and
  a socket throws; an exception travelling out of here would leave FSP, FFrameSP
  and every open channel wherever the unwinding left them. It is turned into an
  ordinary engine error at this boundary instead, which is the one place where the
  VM's state is known to be clean. }
function TPhosphorVM.DebugPoll(ALine, APC, AStopFrameSP: Integer): Boolean;
var
  reason: TPhosphorStopReason;
  act: TPhosphorDebugAction;
  stop, interrupted, stepHere: Boolean;
  rel: Integer;

  { ONE CALL TO THE SEAM, with the parking it needs around it. A function because
    a boundary can need TWO: see the re-ask after the first. False means the seam
    raised, and LastError says so. }
  function Ask(AReason: TPhosphorStopReason; out AAct: TPhosphorDebugAction): Boolean;
  var
    entriesFrom: QWord;
    heapFrom, heapTo: PtrUInt;
  begin
    Result := True;
    AAct := daRun;
    { PARKED FROM HERE. Everything after this mark is the host's -- unless the host
      spends the window running the SCRIPT, which the entry count catches for the
      heap and CallUserFunc's re-mark catches for the two clocks.

      THE CLOCKS ARE MARKED, NOT MEASURED AT THE END. See DebugCreditPark: a window
      that is only credited when it closes leaves everything the host does INSIDE it
      judged against the clock the run started with, and re-entering the engine from
      in here is the documented use. FDbgSeamDepth is what tells the host calling
      back in from the script doing it -- a `callfunc` inside an evaluation is
      deeper, and only an activation at the depth the seam was entered at is the
      host's own door. }
    FDbgParkMark := GetTickCount64();
    heapFrom := GetFPCHeapStatus().CurrHeapUsed;
    entriesFrom := FExecEntries;
    FDbgInSeam := True;
    FDbgSeamDepth := FExecDepth;
    try
      try
        AAct := OnDebug(AReason, ALine, FFrameSP);
      except
        on E: Exception do
        begin
          LastError := MakeError(peRuntime,
            'the debug seam raised ' + E.ClassName + ': ' + E.Message);
          ErrorLine := ALine;
          Exit(False);
        end;
      end;
    finally
      FDbgInSeam := False;
      { The LAST of however many credits this window took. If the host re-entered
        the engine, the marks in CallUserFunc have already given back the idle
        either side of each evaluation and charged the evaluations themselves; if it
        did not, this is the whole window in one call. }
      DebugCreditPark();
      { The floor moves by what the host added, and only UPWARD. A host that FREED
        while parked leaves the heap lower than it found it, and lowering the floor
        to match would hand the script a tighter ceiling than it had a moment ago --
        for memory it never held. RoomFor already lowers the floor when it has to,
        by the rule it documents; this one only ever declines to charge.

        AND NOT AT ALL IF THE HOST RAN SCRIPT CODE IN HERE. See the header: the two
        kinds of byte are not separable after the fact, and crediting them was a way
        out of MaxMemoryBytes that a script could ask a watch expression to take for
        it. The entry count is read from the same field the three ExecFrom doors
        move, so a re-entry through ANY of them -- CallFunction, ReplRun, a nested
        Run -- lands here, and not only the one door a flag would have been set on. }
      if FHeapBased and (FExecEntries = entriesFrom) then
      begin
        heapTo := GetFPCHeapStatus().CurrHeapUsed;
        if heapTo > heapFrom then Inc(FHeapBase, heapTo - heapFrom);
      end;
    end;
  end;

begin
  Result := True;
  { RE-ENTRANCY, and the first thing asked because every other question is wrong
    while it is true. A host calling back into the engine from the seam runs
    statements of its own, and each has a boundary. }
  if FDbgInSeam then Exit;
  if not Assigned(OnDebug) then Exit;

  reason := srStep;
  stop := False;
  if FDbgEntryPending then
  begin
    FDbgEntryPending := False;
    reason := srEntry;
    stop := True;
  end;
  { THE INTERRUPT IS READ AND CLEARED IN ONE OPERATION, once per boundary, so two
    threads cannot both consume it and an optimiser cannot keep a stale copy. It
    is consumed even when something else is already stopping us: a pause that was
    asked for and then swallowed by a breakpoint on the same boundary would fire
    again at the next one, which reads as the debugger stopping twice.

    AND IT STAYS ONE OPERATION, WHICH IS A MEASUREMENT AND NOT A PREFERENCE. The
    obvious saving is to read the field plainly first and pay for the lock only
    when it is non-zero -- the handshake would survive, since the CONSUMING read
    would still be interlocked. It was built and benched against this build in the
    same pinned, alternating rotation as everything else in docs/embedding.md,
    over the ARMED-and-never-stopping shape, which is where a debugging session
    spends nearly all of its time: 0.00% and -0.37% on Windows, -0.60% and -0.60%
    on Linux. That is at the resolution of the clock on one machine and just above
    it on the other, against a whole attached cost of 23 to 35 ns a boundary.

    Refused on that number. FDbgInterrupt is the ONE field another thread may
    write, and its entire contract is that it is only ever touched atomically; a
    second, plain read of it makes every future reader re-derive why that is still
    safe. A gain nobody can resolve does not buy that. The measurement is written
    here so the next person does not have to take it again. }
  { CONSUMED HERE, ANSWERED FOR AT THE BOTTOM, and the split is the whole point.

    The consume stays exactly where it was and stays unconditional, for the reason
    written above. What moved is WHICH REASON THE BOUNDARY IS REPORTED UNDER.

    Each of these tests used to carry `if (not stop)`, so the winner was not the
    most specific fact about the boundary -- it was the first one in source order,
    and the interrupt was second. But an interrupt is a fact about the HOST'S
    QUEUE, while an armed line and a pending step are facts about WHERE THE
    PROGRAM IS. Ordering the queue first let any frame arriving on the socket
    erase a position fact, and because the flag is consumed in the same operation
    there was nothing left for the next boundary to re-derive it from: the stop
    was not deferred, it was gone.

    MEASURED, on the shipped build, before this was touched: a 1000-iteration loop
    with one breakpoint, every stop answered `continue`, and a second thread
    sending one unrelated frame every half millisecond -- the traffic an editor
    generates by existing. 762, 751 and 753 stops out of 1000 across three runs.
    The program completed all 1000 iterations every time; only the stops vanished,
    and a user watching a breakpoint saw the debugger skip iterations at random.
    The step half is worse and not a race at all: a step pending when a frame
    arrives is skipped every single time, and the host is handed `pause` where
    `step` belongs.

    The host cannot repair the step half from outside -- FDbgMode is private here
    with no accessor and no seam -- which is why this is a precedence change in
    the engine rather than the branch its sibling has in the console host. }
  interrupted := InterlockedExchange(FDbgInterrupt, 0) <> 0;
  if (not stop) and (Length(FDbgLines) > 0) and DebugLineArmed(ALine) then
  begin
    reason := srBreakpoint;
    stop := True;
  end;
  { HOW DEEP WE ARE AGAINST WHERE THE STEP WAS ASKED, computed ONCE and only when
    a step is pending: two of the three rules need it and dmRun needs nothing. }
  { COMPUTED WHETHER OR NOT THE MARK ALREADY WON, so that a declined mark on
    the step's landing boundary can still be answered as the step -- see the
    re-ask after the seam. It costs nothing when no step is pending. }
  stepHere := False;
  if FDbgMode <> dmRun then
  begin
    rel := DebugRelDepth();
    case FDbgMode of
      dmRun: ;
      { "Somewhere that is not where the step began" -- a different line, or a
        different depth. The depth half is what makes a recursive call on the same
        line stop, and what makes the return from it stop. The line half is what
        makes `a = 1 : b = 2` one step rather than two: it is one line and a
        person stepping through a file steps through lines. }
      dmStepInto:
        stepHere := (ALine <> FDbgLine) or (FFrameSP <> FDbgDepth) or
                (APC = FDbgPC);
      { Never inside a call the step began outside of, so DEEPER is silence. At
        the same depth it is the dmStepInto rule; SHALLOWER, the step ran off the
        end of the body it was in, and that stops whatever the line -- a step-over
        on the last statement of a function lands in its caller.

        "DEPTH" HERE COUNTS BOTH KINDS OF CALL; see DebugRelDepth. On FFrameSP
        alone a `gosub` is not a call at all, and a step over on a `gosub` line
        walked every statement of the subroutine, reporting them as if they were
        the caller's own. }
      dmStepOver:
        stepHere := (rel < 0) or
                ((rel = 0) and ((ALine <> FDbgLine) or (APC = FDbgPC)));
      dmStepOut:
        stepHere := rel < 0;
    end;
  end;
  if (not stop) and stepHere then
    stop := True;   // reason is still srStep

  { THE QUEUE, LAST. srPause is the reason only when nothing more specific won --
    which is what makes it mean "the host asked us to stop and there was no other
    reason to", rather than "a frame happened to arrive here". A pause that shares
    its boundary with a breakpoint or a completed step is still a stop; it is just
    not a pause, and the host is told the truer of the two. }
  if interrupted then
  begin
    if not stop then reason := srPause;
    stop := True;
  end;
  if not stop then Exit;

  if not Ask(reason, act) then Exit(False);
  { A DECLINED MARK WHERE THE STEP LANDED IS STILL THE STEP'S STOP.

    The armed line is tested first and wins the boundary, which is right when
    the host takes it. But a host DECLINES a mark -- a condition that is false,
    the commonest breakpoint there is -- by answering daKeep, and until
    2026-10-05 that was the end of it: the step's own verdict for this boundary
    had never been asked, the step stayed pending, and it stopped at the NEXT
    boundary instead. Measured in tests/probe_step.lpr for all three kinds:
    stepInto landed on line 10 instead of 9, stepOut and stepOver on 4 instead
    of 3 -- a conditional breakpoint on the next line made a step skip it.

    So the step's verdict is computed on its own (stepHere, above), and when
    the mark is declined at a boundary the step would have stopped at, the
    host is asked again, here, as the step it is. Not by flipping the
    precedence: a mark the host TAKES is still reported as a breakpoint, which
    every existing stop depends on. }
  if (act = daKeep) and (reason = srBreakpoint) and stepHere then
    if not Ask(srStep, act) then Exit(False);

  case act of
    daRun:
      { THE USER SAID CONTINUE, and that cancels a pending step -- which is the
        whole difference between this and daKeep below. }
      FDbgMode := dmRun;
    { RESUME WITHOUT DECIDING ANYTHING. A host is called at boundaries it did not
      ask for: to read its socket, or to decline a breakpoint whose condition is
      false. Those resumes are not the user pressing Continue, and until
      2026-09-18 they had no way to say so -- they returned daRun, and daRun set
      dmRun, so any step in flight was annihilated by a frame arriving during it.

      Measured before the split, on the shipped build: `stepOver` a line that
      calls a function, one unrelated frame 0.5 s into the call, and the program
      ran to completion with no `stopped` event; and with a false-condition
      breakpoint on a line INSIDE that call, the same loss with no socket traffic
      at all, 100% of the time. The step survives both now. }
    daKeep: ;
    daStepInto:
      begin
        FDbgMode := dmStepInto;
        DebugCapture(ALine, APC);
      end;
    daStepOver:
      begin
        FDbgMode := dmStepOver;
        DebugCapture(ALine, APC);
      end;
    daStepOut:
      { CLAMPED AT THE RE-ENTRANCY FLOOR. ExecFrom stops when the frame stack
        returns to AStopFrameSP, so the outermost frame of a callback-entered call
        stands at AStopFrameSP + 1 and there may be no shallower boundary for this
        activation to reach: control goes back to the HOST's Pascal, not to more
        BASIC. A step out asked for there would arm a condition nothing can ever
        satisfy and the program would run to its end looking stopped -- the
        debugger silent for the rest of the session.

        Treated as `continue` instead, which is what every debugger does when you
        step out of the top frame. At the top level AStopFrameSP is -1, so `0 <=
        0` also covers the ordinary "step out of the main program": there is
        nothing to step out to.

        AND THE SECOND TERM IS WHY THIS IS NOT JUST `FFrameSP <= AStopFrameSP + 1`.
        Not every re-entrant activation has the host above it. `callfunc("f", x)`
        and an `on error call` handler both re-enter through CallUserFunc from
        INSIDE a running ExecFrom, so there IS more BASIC to come back to -- the
        statement the callfunc was part of. Clamping those makes a step out behave
        as continue in a place where the honest answer was one boundary away.

        THE TERM THAT SAYS SO IS FExecDepth, AND IT USED TO BE `AStopFrameSP <= 0`,
        WHICH WAS A MEASURED WRONG ANSWER. A floor of zero was read as "the host is
        above this", but top-level code makes re-entrant calls with a floor of zero
        too -- `on error call` is the one the language reference teaches, and a
        `callfunc` from the top level is the other. Against the documented handler
        idiom, step out set the mode to dmRun and a step-only session then never
        stopped again: four more boundaries ran, the return to the top level among
        them, and the debugger reported none of them. 12 of 336 generated programs
        and 24 of 20 840 assertions, identically on both operating systems.

        The question the frame pointer cannot answer is whether an ExecFrom is
        live on the PASCAL stack above this one, and FExecDepth is the count of
        exactly that. It is paid once per host call and never per instruction:
        three routines enter an ExecFrom, all three already held a try/finally,
        and an ordinary BASIC call does not re-enter (opCall pushes its frame
        inside the dispatch loop). Measured at nothing distinguishable from noise
        on both machines.

        AND THE THIRD TERM IS GOSUB. A pending `gosub` return address is a
        boundary this activation WILL come back to even at its outermost frame, so
        a step out from inside a top-level subroutine has somewhere to go and must
        not be clamped. Without this term the pair in DebugRelDepth would be
        computed and then thrown away for every top-level gosub.

        THE CLAMP IS PINNED IN BOTH DIRECTIONS. tests/probe_step.lpr asserts that
        a step out from a nested frame is NOT clamped, that one from the outermost
        frame of a host call IS, that `callfunc` and `on error call` reach their
        caller, and that a top-level gosub does. A mutation that fires one level
        too eagerly, one that restores the old `AStopFrameSP <= 0`, and one that
        drops the gosub term are all caught. }
      if (FFrameSP <= AStopFrameSP + 1) and (FExecDepth <= 1) and (FCSP = 0) then
        FDbgMode := dmRun
      else
      begin
        FDbgMode := dmStepOut;
        DebugCapture(ALine, APC);
      end;
    daStop:
      begin
        { The clean stop, not a ninth error code. See TPhosphorDebugAction. }
        FHalted := True;
        FHaltedByDebug := True;
        Result := False;
      end;
  end;
end;

{ Call ANYTHING by name, in the order a direct call uses: the program's own
  routines first, the registry second. That order is opCall's, and matching it is
  the whole point -- callfunc("sqr", 9) has to mean what sqr(9) means, including
  which of two same-named things wins. }
function TPhosphorVM.KnowsName(const AName: String): Boolean;
var
  i: Integer;
begin
  Result := False;
  if FProg <> nil then
    for i := 0 to FProg.UserFuncCount - 1 do
      if SameText(FProg.UserFuncs[i].Name, AName) then Exit(True);
  Result := (Registry <> nil) and Registry.HasName(AName);
end;

function TPhosphorVM.CallByName(const AName: String; const Args: array of TValue;
  out Err: TPhosphorError): TValue;
var
  kinds: array of TValueKind;
  res: TResolvedFunc;
  i: Integer;
  savedMask: TFPUExceptionMask;
begin
  { EXISTENCE DECIDES, not the error code. This used to call the routine and fall
    through to the library whenever the answer came back peUnknownFunction -- on
    the reading that the code meant "there is no such routine". It also means "the
    routine ran and hit a name IT could not resolve", and then the fallback ran a
    DIFFERENT function under the same name and returned its answer as if nothing
    had happened:

      function abs(x)
        return nao_existe(x)
      endfunction
      println abs(-5)             -> no function nao_existe:%      (correct)
      println callfunc("abs", -5) -> 5                             (the library's)

    which is exactly the property callfunc is documented to have: an indirect call
    means what a direct one means. FindUserFunc by name AND arity is how opCall
    decides, so it is how this decides. }
  if FProg.FindUserFunc(AName, Length(Args)) >= 0 then
    Exit(CallUserFunc(AName, Args, Err));

  SetLength(kinds, Length(Args));
  for i := 0 to High(Args) do kinds[i] := Args[i].Kind;
  res := Registry.Resolve(AName, kinds);
  if not res.Found then
  begin
    // Neither a routine of this program nor a library function. One message for
    // both, because from the caller's side there is one question.
    Err := MakeError(peUnknownFunction, NoFunction(FProg, Registry, AName, Args));
    Exit;
  end;
  Err := NoError();
  // The same safety net opCall puts around a library call: a Pascal exception
  // from inside a library becomes a catchable engine error, never a crash. Under
  // the same FPU mask, too: a library that overflows must report the way it
  // reports inside Run, not raise a different exception because the host happened
  // to call in by a different door. See EnterFPU.
  savedMask := EnterFPU();
  try
    try
      if res.IsHost then
        Result := res.HostFunc(Self, Args, Err)
      else
        Result := res.Func(Args, Err);
    except
      on E: Exception do
        Err := MakeError(peRuntime, AName + ': ' + E.Message);
    end;
  finally
    LeaveFPU(savedMask);
  end;
  { AND THE FINITENESS GATE THE MASK MAKES NECESSARY.

    Masking overflow is what turns a raise into a +Inf, so a seam that installs
    the mask and does NOT gate the result is a seam that hands the host an
    infinity where it used to get an error -- a silent wrong answer, which is
    worse than the crash it replaced. opCall applies exactly this test to a
    library result (see the note there); this is the same test on the same values
    reached by the other door, which is also what "an indirect call means what a
    direct one means" requires. It names the function that actually overflowed,
    so `callfunc("exp", 1000)` reports `exp`, as docs/libraries/num.md describes
    the rule, rather than `callfunc`. }
  if (not IsError(Err)) and (Result.Kind = vkDouble) and
     (IsNan(Result.Num) or IsInfinite(Result.Num)) then
  begin
    Err := MakeError(peIntOverflow, AName + ' has no finite result for those arguments');
    Result := Default(TValue);
  end;
end;

function TPhosphorVM.CallUserFunc(const AName: String; const Args: array of TValue;
  out Err: TPhosphorError): TValue;
var
  ufi, i, j, saved, savedSP, slots: Integer;
  savedLimit: Boolean;
  savedMask: TFPUExceptionMask;
  evalAtSeamDoor: Boolean;
  savedErrCode, savedErrLine: Integer;
  savedErrMsg: String;
  bound: array of TValue;
begin
  Result := Default(TValue);
  Err := NoError();
  bound := nil;
  if FProg = nil then
  begin
    Err := MakeError(peRuntime, 'no program is running');
    Exit;
  end;
  { A HALTED SESSION ANSWERS, IT DOES NOT PRETEND.

    This used to run the body and then throw the answer away: the flag was read
    AFTER execution, so a halt raised by a PREVIOUS call was taken to mean "this
    call halted". The body ran -- with all its side effects -- the real return
    value left by opRetFunc was dropped by the finally's FSP := savedSP, and Err
    stayed NoError. A host following docs/embedding.md saw a successful call
    returning 0, for ever, with no way to tell: TPhosphorEngine did not expose
    Halted either.

    Refused here, BEFORE the frame is pushed, so nothing runs at all. `end` means
    the program is over; the honest answer to "call this function" is no.

    AND IT NAMES THE RIGHT CULPRIT. This message knew only about opHalt, so a
    session a DEBUGGER closed was refused with a sentence about an END statement
    -- which a GUI host puts in front of a person, about a script that may not
    contain one. The flag that already answers is FHaltedByDebug; EndOfTopLevel
    is the other place that reads it, for the other half of the same distinction.
    Both refusals are final and both say to Prepare again; only the reason
    differs, because only the reason differed. }
  if FHalted then
  begin
    if FHaltedByDebug then
      Err := MakeError(peRuntime, 'a debugger stopped this session -- ' +
        'Prepare it again before calling into it')
    else
      Err := MakeError(peRuntime, 'the script has run END; this session is over -- ' +
        'Prepare it again before calling into it');
    Exit;
  end;
  ufi := FProg.FindUserFunc(AName, Length(Args));
  if ufi < 0 then
  begin
    Err := MakeError(peUnknownFunction, WrongCount(FProg, AName, Length(Args)));
    if Err.Message = '' then
      Err.Message := 'no BASIC function ' + AName + ' taking ' + IntToStr(Length(Args)) + ' argument(s)';
    Exit;
  end;
  // Push an activation frame, mirroring opCall's user-function path, then run the
  // body re-entrantly until it returns to this frame level. The stack, globals
  // and handle registry are shared with the running program on purpose: a callback
  // sees and mutates the same state, exactly like an in-line GOSUB would.
  // Bounded. Each re-entry is a NATIVE Pascal call, so recursion through callfunc
  // spends process stack: 20000 levels used to raise EStackOverflow deep inside the
  // interpreter, leave FFrameSP thousands deep because no unwinding ran, and then
  // segfault while the ON ERROR handler tried to resume into abandoned frames. An
  // ordinary recursive BASIC function is unaffected -- opCall is a jump inside one
  // interpreter loop and costs only heap.
  { A CEILING CROSSED IN HERE STAYS CROSSED for the rest of the library call
    that made it. A host that dispatches many callbacks from one call -- the
    GUI's event loop is one -- may swallow the peLimit an activation returns,
    and it used to: every later handler then ran, and minted, so a ceiling of
    10 handles stood at 1000 when the call came back (2026-10-07). The
    documented overshoot is what ONE call creates. So while an execution is in
    progress (FExecDepth > 0) no further activation starts once one crossed a
    ceiling; opCall clears the mark at its next dispatch, and a host calling in
    from outside any execution starts clean. }
  if FLimitFromInner and (FExecDepth > 0) then
  begin
    Err := FInnerLimitErr;
    Exit;
  end;
  if FCallDepth >= MaxCallDepth then
  begin
    Err := MakeError(peRuntime, 'call nesting too deep: ' + AName +
      ' is more than ' + IntToStr(MaxCallDepth) + ' re-entrant calls in');
    Exit;
  end;
  // The frame must hold the parameters. This is opCall's check, on opCall's write,
  // reached the other way -- through the host callback seam rather than through an
  // instruction -- so it is made here too rather than left to whoever calls in.
  if Length(Args) > Length(FProg.UserFuncs[ufi].LocalTypes) then
  begin
    Err := MakeError(peRuntime, 'corrupt bytecode: ' + AName + ' is called with ' +
      IntToStr(Length(Args)) + ' arguments but its frame holds ' +
      IntToStr(Length(FProg.UserFuncs[ufi].LocalTypes)) + ' locals');
    Exit;
  end;
  // opCall's argument binding, on opCall's frame, reached the other way: each
  // argument is coerced to its parameter's suffix or the call is refused here,
  // before anything is pushed. See SuffixCheck. `bound` is allocated only when an
  // argument does not already fit (KindFits): this door is callfunc's, per call.
  for i := 0 to High(Args) do
    if not KindFits(FProg.UserFuncs[ufi].LocalTypes[i], Args[i].Kind) then
    begin
      if bound = nil then
      begin
        SetLength(bound, Length(Args));
        for j := 0 to High(Args) do bound[j] := Args[j];
      end;
      Err := SuffixCheck(FProg, ufi, i, Args[i], bound[i]);
      if IsError(Err) then Exit;
    end;
  // opCall's two frame ceilings, on opCall's growth, reached the other way. A host
  // event dispatcher calls in at whatever depth the VM already stands at, so the
  // bounds have to be here too; see MaxFrameDepth.
  if FFrameSP >= MaxFrameDepth then
  begin
    Err := MakeError(peLimit, 'call depth limit exceeded (' +
      IntToStr(MaxFrameDepth) + ' activation frames)');
    FLimitFromInner := True;   // a ceiling, crossed in here; see FLimitFromInner
    FInnerLimitErr := Err;
    Exit;
  end;
  slots := Length(FProg.UserFuncs[ufi].LocalTypes);
  if FFrameSP < Length(FFrames) then
    Dec(slots, Length(FFrames[FFrameSP].Locals));
  if slots > MaxFrameSlots - FFrameSlots then
  begin
    Err := MakeError(peLimit, 'local slot limit exceeded (' +
      IntToStr(MaxFrameSlots) + ' slots in ' + IntToStr(FFrameSP) +
      ' activation frames)');
    FLimitFromInner := True;   // a ceiling, crossed in here; see FLimitFromInner
    FInnerLimitErr := Err;
    Exit;
  end;
  { The host's door: what the heap gained since the host got control back is the
    host's, not this session's. A no-op on a nested entry. See HostGapCredit.
    Here, BEFORE the frame below is built -- its locals and the host's arguments
    are this call's, and the next exit is the finally that marks again. }
  HostGapCredit();
  Inc(FFrameSlots, slots);
  saved := FFrameSP;
  savedSP := FSP;
  savedLimit := FStackLimit;
  if FFrameSP = Length(FFrames) then
  begin
    i := (FFrameSP + 1) * 2;
    if i > MaxFrameDepth then i := MaxFrameDepth;
    SetLength(FFrames, i);
  end;
  SetLength(FFrames[FFrameSP].Locals, Length(FProg.UserFuncs[ufi].LocalTypes));
  for i := 0 to Length(Args) - 1 do
    if bound <> nil then FFrames[FFrameSP].Locals[i] := bound[i]
    else FFrames[FFrameSP].Locals[i] := Args[i];
  for i := Length(Args) to High(FProg.UserFuncs[ufi].LocalTypes) do
    FFrames[FFrameSP].Locals[i] := DefaultValue(FProg.UserFuncs[ufi].LocalTypes[i]);
  FFrames[FFrameSP].FuncIndex := ufi;
  FFrames[FFrameSP].ReturnAddr := -1;   // unused: ExecFrom stops by frame level
  // No caller STATEMENT either -- this frame was pushed by Pascal, not by an opCall
  // in some activation's statement. The slot is reused from an earlier call, so it
  // is cleared rather than left holding a boundary from a program long since past.
  FFrames[FFrameSP].CallerStmtPC := -1;
  FFrames[FFrameSP].CallerStmtSP := 0;
  FFrames[FFrameSP].CallerStmtFrameSP := 0;
  Inc(FFrameSP);
  Inc(FCallDepth);
  savedMask := EnterFPU();   // this is an entry into execution; see EnterFPU
  { A HOST CALL IS A RUN OF ITS OWN, AND THE STEP DOES NOT SURVIVE ONE.

    DebugBeginRun's header says the arming survives a run and the step does not,
    and Run and RunFrom both say it by calling it. This door said it for neither
    -- so a step left pending when a prepared script's top level ended was still
    pending when the host made its first CallFunction, and the host got a stop in
    a line nobody armed, out of a run that was over. TPhosphorEngine.CallFunction
    already treats this door as a run's own boundary for the two ceilings
    (BudgetBegin is on the line before the call); the step state is now on the
    same footing, which is one rule at three doors instead of two.

    ONLY WHEN THE HOST IS THE CALLER. FExecDepth is still 0 here -- the Inc is
    the next line -- and that is precisely "no interpreter activation is live
    above this one". A SCRIPT-initiated re-entry is 1 or more: `callfunc` and an
    `on error call` handler both come through here from inside a running
    ExecFrom, and a step in progress has to carry straight into them and back
    out. Both directions are pinned in tests/probe_step.lpr, because a reset
    written without this term passes the assertion above it and breaks the
    stepper inside every callfunc. }
  if FExecDepth = 0 then DebugBeginRun();
  { AND A CALL THE HOST MAKES FROM INSIDE A STOP IS THE END OF AN IDLE INTERVAL.

    This is the watch-expression door. The window's two wall clocks are credited
    HERE rather than only when the seam returns, because the evaluation about to
    run is judged by them and a person's pause is not the script's time. Without
    it, one prepared session under TimeoutMs 400 answers a watch correctly with no
    pause in front of it and `time limit exceeded (400 ms)` after a 900 ms one --
    on both machines, and with the budget's own clock giving the same verdict in
    its own words.

    THE HOST'S OWN DOOR AND NOT THE SCRIPT'S, which is the same distinction the
    reset above makes and a different measurement of it. FExecDepth is back at the
    value the seam was entered at exactly when no interpreter activation has been
    added since -- so a `callfunc` INSIDE an evaluation, which is deeper, is
    script execution and is charged. A credit written on FDbgInSeam alone would
    hand every nested callfunc in a watch expression a fresh clock.

    The re-mark in the finally is the other half: it stops the NEXT credit from
    giving back what this evaluation spent. }
  evalAtSeamDoor := FDbgInSeam and (FExecDepth = FDbgSeamDepth);
  if evalAtSeamDoor then DebugCreditPark();
  { AND A WATCH'S FAULT IS NOT THE SCRIPT'S ERROR (ledger n6). Fault writes the
    three slots err(), errmsg$() and erl() read, unconditionally, and this door
    used to hand them back as the call left them: a host that evaluated a watch
    from a stop, and whose watch faulted, resumed the script with err() 4 and
    "no function ..." -- measured in tests/probe_step.lpr, where a script that had
    its own division by zero at line 15 read the watch's fault at line 3 instead.
    Saved here and put back in the finally, for the HOST's door AT A STOP only.
    The narrowness is observable in one place, and it is pinned there: a host call
    made OUTSIDE a stop -- a GUI event handler in a prepared session -- runs the
    program's own code, and a fault it raises stays in err() for the program's
    next handler to read, as it always did. (For a script's own `callfunc` or an
    `on error call` handler a restore would change nothing visible: the fault is
    re-raised in the caller, or was already the one in the slots, which is why a
    mutation restoring unconditionally passed every case written for those and
    needed the prepared-session case to fail.) The script's ON ERROR handler is not at risk
    from this door -- Fault already refuses a handler installed below
    AStopFrameSP -- so these three are the whole of what leaked. }
  // Taken on every call (three field reads) so nothing is read uninitialised;
  // put back only at the host's door.
  savedErrCode := FErrCode;
  savedErrMsg := FErrMsg;
  savedErrLine := FErrLine;
  // The third of three ExecFrom entries. See FExecDepth.
  Inc(FExecDepth); Inc(FExecEntries);
  try
   try
    if ExecFrom(FProg.UserFuncs[ufi].Entry, saved) then
    begin
      // A HALT is not a return. opRetFunc never ran, so there is no return value on
      // the stack, and popping one takes whatever the caller had pushed and still
      // needs.
      if FHalted then
      begin
        Result := Default(TValue);
        { AND A HALT THE HOST ASKED FOR SAYS SO AT THE HOST'S OWN DOOR.

          `end` and daStop both arrive here as FHalted, and the answer for `end`
          is right: the script decided, the call has no value, and 0 with no
          error is the honest report of a program that ended itself. daStop is
          not that. The HOST decided, one statement into a function the host
          asked for, and answering 0 with LastError still NoError gave it back
          something it cannot tell from a function that returned zero. Measured:
          a prepared session, ArmDebug on the one line inside f, the seam
          answering daStop -- CallFunction handed back "0" and ErrorMessage "",
          and the next call was then refused for an END the script never ran.

          FExecDepth = 1 IS "THIS IS THE HOST'S OWN DOOR". The Inc is a dozen
          lines above, so 1 means no other ExecFrom is live on the Pascal stack
          above this one. A SCRIPT-initiated re-entry -- `callfunc`, or an `on
          error call` handler -- is 2 or more, and there a debugger's stop has to
          keep travelling as the clean halt opCall already knows how to read
          (`if FHalted then Exit(True)`), exactly like `end` inside a callfunc.
          Reporting an error there would turn a stop into a fault in the middle
          of a statement the interpreter is still holding.

          It does not change WHAT a stop does -- the session stays closed, which
          is FHaltedByDebug's whole reason for existing -- only what the engine
          says about it. }
        if FHaltedByDebug and (FExecDepth = 1) then
          Err := MakeError(peRuntime,
            'a debugger stopped this call before it returned');
      end
      else
        Result := Pop();   // the routine's return value
    end
    else
    begin
      Err := LastError;
      // A ceiling the INNER activation crossed. It travels back to opCall as an
      // ordinary library error, and this is the only place that still knows it was
      // not a library saying no. See FLimitFromInner.
      if Err.Code = peLimit then
      begin
        FLimitFromInner := True;
        FInnerLimitErr := Err;
      end;
    end;
   except
     { THE HOST-CALLBACK DOOR IS AN ENTRY INTO EXECUTION TOO, and it is the one a
       GUI application actually uses: a button click calls a BASIC function
       through here. Containing at Run alone would leave exactly the case the
       option was built for -- an event handler faulting inside the host's own
       message loop -- travelling on to the LCL. See ContainFaults. }
     on E: Exception do
       if FContainFaults and IsStateFault(E) then
       begin
         ContainFault(E);
         Err := LastError;
         Result := Default(TValue);
       end
       else
         raise;
   end;
  finally
    // On EVERY exit -- returned, faulted, or unwound by an exception raised deeper
    // in -- the frame level goes back to where it was. Only the failure branch used
    // to do this, so anything that escaped as a Pascal exception left the frame
    // stack permanently deeper than the program believed.
    Dec(FCallDepth);
    Dec(FExecDepth);
    LeaveFPU(savedMask);
    HostGapMark();                // the host has control again (outermost only)
    { WHAT THE EVALUATION SPENT IS THE SCRIPT'S, so the window is re-marked at now
      and the next credit starts from here. Charged, not credited -- the same
      answer the heap gives a few lines down in DebugPoll's finally, and for the
      same reason: a watch expression really runs the script's code, and a rule
      that credited its milliseconds while charging its bytes and its instructions
      would be two different answers to one question. Read the value that ACTS. }
    if evalAtSeamDoor then
    begin
      FDbgParkMark := GetTickCount64();
      FErrCode := savedErrCode;   // see the save above: the watch's fault is not
      FErrMsg := savedErrMsg;     // the script's, whatever the watch did
      FErrLine := savedErrLine;
    end;
    { THE THIRD WHOLESALE FRAME MOVE, AND THE ONLY ONE THAT IS SOMETIMES NOT ONE.
      On the success path opRetFunc has already popped the frame this pushed, so
      FFrameSP is `saved` and the line below writes back what is there -- an
      ordinary return, and a pending step is still about a stack that is intact.
      On the failure and exception paths the body left the pointer wherever it
      got to and this drops it, sometimes by several levels, with no boundary in
      between. The DIFFERENCE is what decides, read from the value that acts, so
      the question cannot be answered wrongly by reasoning about which path we are
      on: if the pointer is about to MOVE, the step state is stale.

      THIS IS THE THIRD SITE AND THE ONE I COULD NOT PIN, said out loud because
      the other two are pinned at two assertions each. A mutation that removes it
      survives every runner on both operating systems, and the reason is
      structural rather than a gap in the fixtures: this site can only ever LOWER
      the frame pointer, and every step condition is a `<` or a "differs", both of
      which a wholesale drop satisfies on its own. So the boundary after the
      unwind stops either way. What the rebase buys is that it stops for the right
      REASON, against a depth that means something, rather than by accident
      against a depth from a stack that is gone -- and the first time a fourth
      step mode is written with an `=` in it, the accident stops happening. It
      costs one integer compare on a path that has just unwound an activation. }
    if FFrameSP <> saved then DebugRebase(saved);
    FFrameSP := saved;
    { AND THE VALUE STACK, WHICH THIS RESTORED FOR THE FRAMES ONLY.

      A call that ends in an error leaves FSP wherever the failed body left it. On
      the success path the return value has just been popped and FSP is already
      savedSP, so this is a no-op; on the failure path it is the whole fix. A host
      dispatching GUI events through this seam LEAKED ONE SLOT PER FAILING EVENT:
      measured, 400 000 failing callbacks walked the value stack from 3 MB to
      24 MB, and at 1 048 576 of them it reached the ceiling -- at which point
      every LATER callback, including one that could not fail, answered "value
      stack limit exceeded" for ever. Nothing in any script was responsible for
      either half.

      FStackLimit is RESTORED, not cleared. Clearing it would hide a real ceiling
      from an outer ExecFrom that is still live on the Pascal stack; restoring the
      value it had on entry says precisely what is true -- the drop happened above
      savedSP, in slots that are now gone. The ceiling still ends the program,
      because a peLimit coming back out of here is refused as fatal at opCall's
      library branch and by Fault's `on error call` path. }
    FSP := savedSP;
    FStackLimit := savedLimit;
  end;
end;

end.
