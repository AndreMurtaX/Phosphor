#!/usr/bin/env bash
# Builds the headless GUI suite runner (phosphorguitest) on Unix against the LCL
# gtk2 widgetset and runs it over the phase-2 GUI oracle files, byte-comparing
# each summary to its golden. The Unix counterpart of scripts/test-gui.ps1.
#
# gtk2 needs an X display, and this runner gives itself ONE OF ITS OWN: when
# xvfb-run is installed the whole script re-runs under `xvfb-run -a`, the rule
# block X of scripts/test.sh already states -- a display of its own makes the run
# the same on a headless box and on one with somebody logged in. On the live
# desktop a SHOWN form's focus depends on what the person at it has in the
# foreground: on 2026-10-10 tests/gui/24_wave4.bas failed 1 run in 3 on WSLg
# ("and has it once focused -- expected 1, got 0"). Only without xvfb-run does it
# fall back to the live display -- DISPLAY as given, else the logged-in session's
# XWayland (DISPLAY=:0 + the mutter auth cookie). If no usable display is found
# the GUI files are SKIPPED with a message rather than failing -- the
# engine/console suites (test-suite.sh) do not need one.
# scripts/test-gui.ps1 has no such question: the win32 widgetset needs no display.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"

# FIRST, before the fpc and LCL lookups below -- both of which exit non-zero on a
# machine without them, which is how a bogus flag got answered "LCL gtk2 units not
# found" instead of being refused. This runner never read $1 at all; it has no
# prove mode, and now says so.
. "$here/lib/runner.sh"
runner_args "test-gui.sh" noprove "$@"

# A display of its own, before anything is built (see the header). The marker
# stops a second re-exec; an outer xvfb-run (CI wraps this script in one) is not
# trusted to be private, and -a picks a free server number, so nesting is safe.
if [ -z "${PHOSPHOR_GUI_XVFB:-}" ] && command -v xvfb-run > /dev/null 2>&1; then
  export PHOSPHOR_GUI_XVFB=1
  exec xvfb-run -a bash "${BASH_SOURCE[0]}" "$@"
fi

FPC="${FPC:-$(command -v fpc || true)}"
[ -n "$FPC" ] || { echo "fpc not found on PATH (set FPC=/path/to/fpc)"; exit 1; }

. "$here/lib/platform.sh"
platform_target
platform_lcl || exit 1

# Under xvfb-run DISPLAY is Xvfb's. Without it (the fallback): keep an existing
# one, else the live session's XWayland.
if [ "$os" = darwin ]; then
  if ! platform_display; then
    echo "GUI SUITE SKIPPED: nobody is logged in at this Mac's screen (or somebody else is)"; exit 0
  fi
elif [ -z "${DISPLAY:-}" ]; then
  export DISPLAY=:0
  xa="$(ls /run/user/"$(id -u)"/.mutter-Xwaylandauth.* 2>/dev/null | head -1 || true)"
  [ -n "$xa" ] && export XAUTHORITY="$xa"
fi

# build the gtk2 GUI runner
bin="$root/bin"; units="$bin/gui-units/$target"; exe="$bin/phosphorguitest"
mkdir -p "$units"; rm -f "$exe"
strict_build "phosphorguitest" "$FPC" -Mobjfpc -Scghi -O2 -vewn "-T$os" "${lclflags[@]}" \
  -Fu"$root/engine" -Fu"$root/engine/libs" -Fu"$root/tests" -Fu"$root/host/gui/libs" -Fu"$root/host/packages" \
  -FU"$units" -FE"$bin" -o"$exe" "$root/host/gui/phosphorguitest.lpr"
[ -x "$exe" ] || { echo "phosphorguitest did not build"; exit 1; }
if [ -n "${PHOSPHOR_GUI_XVFB:-}" ]; then via="xvfb-run"
elif [ "$os" = darwin ]; then via="the desktop of this Mac"; else via="live display: no xvfb-run"; fi
echo "gui runner built: $exe (DISPLAY=${DISPLAY:-none}, $via)"; echo

# --- and the Lazarus DEMO, which is an LCL application like any embedder's ----
# probe_demo in the main suite runs the demo's LOGIC -- its decisions live in a
# unit with no LCL in it for exactly that reason. The WINDOW is what nothing ran
# until this line: the unit that wires six controls, and the program that
# installs the application's own crash guard before anything can raise.
demoexe="$bin/phosphor_demo"; rm -f "$demoexe"
strict_build "the Lazarus demo" "$FPC" -Mobjfpc -Scghi -O2 -vewn "-T$os" "${lclflags[@]}" \
  -Fu"$root/engine" -Fu"$root/engine/libs" -Fu"$root/lazarus/demo" \
  -FU"$units" -FE"$bin" -o"$demoexe" "$root/lazarus/demo/phosphor_demo.lpr"
[ -x "$demoexe" ] || { echo "the Lazarus demo did not build"; exit 1; }
echo "lazarus demo built: $demoexe"; echo

gui="$root/tests/gui"

# THE FILES THIS RUNNER RAN BY NAME -- the twin of test-gui.ps1's run-ledger,
# which says why a text gate is not enough. Absolute paths, '|'-delimited.
ran_fixed="|"
note_ran() { ran_fixed="$ran_fixed$(cd "$(dirname "$1")" && pwd)/$(basename "$1")|"; }
out="$(mktemp)"; err="$(mktemp)"; trap 'code=$?; rm -f "$out" "$err"; runner_ended $code' EXIT

# probe the display once: if the widgetset cannot connect, skip cleanly.
if ! "$exe" "$gui/00_smoke.bas" > "$out" 2> "$err"; then
  if grep -qiE 'display|gtk|cannot open|X11|Gtk' "$err"; then
    echo "GUI SUITE SKIPPED: no usable display (need a logged-in desktop session; DISPLAY=${DISPLAY:-none})"
    runner_done=1; exit 0
  fi
fi

manifest="$(grep -vE '^[[:space:]]*#' "$gui/manifest.txt" | tr '\n' ' ')"
allok=0
# A game draws in memory here, and needs SDL in bin/ (scripts/get-sdl.sh).
export SDL_VIDEO_DRIVER=dummy SDL_RENDER_DRIVER=software
"$exe" --sdl-check > /dev/null 2>&1 && sdl_here=1 || sdl_here=0
for name in $manifest; do
  case "$name" in *_game_*)
    [ "$sdl_here" -eq 1 ] || { echo "SKIP  $name  (SDL is not in bin/: scripts/get-sdl.sh)"; continue; } ;;
  esac
  "$exe" "$gui/$name.bas" > "$out" 2> "$err"; code=$?
  if [ "$code" -eq 0 ] && cmp -s "$out" "$gui/$name.expected"; then
    echo "PASS  $name  ($(wc -c <"$out") B, exit 0)"
  else
    echo "FAIL  $name  (exit $code)"; echo "  expected: $(cat "$gui/$name.expected")"; echo "  actual:   $(cat "$out")"; [ -s "$err" ] && sed 's/^/    /' "$err"; allok=1
  fi
done

# --- the watchdog: a hang ends the run, and says so (ledger d56) --------------
# The twin of the block in test-gui.ps1, and the half that matters most: the plan
# trusted least that ending a process from inside a timer dispatch returns on gtk2.
# The runner now leaves through fpExit, skipping the LCL's finalization, and this
# run is bounded at 60 s by timeout(1) so a watchdog that hangs is REPORTED.
echo
start=$(date +%s)
timeout 60 "$exe" "$gui/watchdog/hang.bas" --watchdog-ms 2000 > "$out" 2> "$err"; hcode=$?
secs=$(( $(date +%s) - start ))
if [ "$hcode" -eq 4 ] && [ "$(cat "$out")" = "$(printf 'passed: 1\nfailed: 2')" ] &&
   grep -qF -- "did not end within 2000 ms" "$err" &&
   grep -qF -- "modal: 1 queued answer(s) never used" "$err"; then
  note_ran "$gui/watchdog/hang.bas"
  echo "PASS  watchdog: a hang ends the run at the hang  (exit 4, ${secs} s)"
else
  echo "FAIL  watchdog: a hang did not end the run cleanly (exit $hcode, ${secs} s; 124 is timeout's)"
  sed 's/^/        stdout: /' "$out"; sed 's/^/        stderr: /' "$err"
  allok=1
fi

# --- the ledger: a forgotten modal answer or a handler fault fails the run -----
# The twin of the block in test-gui.ps1, which says why.
timeout 60 "$exe" "$gui/ledger/forgot.bas" > "$out" 2> "$err"; lcode=$?
if [ "$lcode" -eq 1 ] && [ "$(cat "$out")" = "$(printf 'passed: 1\nfailed: 7')" ] &&
   grep -qF -- "modal form: 1 shown with no gui_test_modal function queued" "$err" &&
   grep -qF -- "modal form: 1 gui_test_modal function(s) never used" "$err" &&
   grep -qF -- "modal form: 1 left unanswered by its gui_test_modal function" "$err" &&
   grep -qF -- "modal: 1 dialog(s) asked with no answer queued" "$err" &&
   grep -qF -- "modal: 1 queued answer(s) never used" "$err" &&
   grep -qF -- "modal: 1 answer(s) taken by a different kind" "$err" &&
   grep -qE -- "handler: 1 event handler fault\(s\) no test acknowledged.*on_fault" "$err"; then
  note_ran "$gui/ledger/forgot.bas"
  echo "PASS  ledger: a forgotten modal answer or an unacknowledged handler fault fails the run  (exit 1)"
else
  echo "FAIL  ledger: the modal answer ledger did not fail the run (exit $lcode)"
  sed 's/^/        stdout: /' "$out"; sed 's/^/        stderr: /' "$err"
  allok=1
fi


# --- host mode: one binary that decides ---------------------------------------
# phosphor links the LCL and calls CreateWidgetset itself, only when a graphical
# session is reachable. Unix is the platform that can produce BOTH answers, so
# both are checked here -- and the no-session one is produced deliberately, by
# taking the session away for one command, rather than by hoping the machine
# running the suite happens not to have one. (By here DISPLAY is always set --
# Xvfb's, or :0 exported near the top as the fallback -- so asking "is DISPLAY
# empty?" here would always answer no.)
echo
console="$bin/phosphor"
hm="$gui/hostmode"
bash "$here/build.sh" > "$out" 2>&1 || { echo "FAIL  hostmode: phosphor did not build"; sed 's/^/        /' "$out" | tail -12; allok=1; }

host_case() {   # name, want_exit, want_text, args...
  local name="$1" wantexit="$2" wanttext="$3"; shift 3
  local o="$out" a
  "$console" "$@" > "$o" 2>&1; local code=$?
  local ok=0
  [ "$code" -eq "$wantexit" ] || ok=1
  if [ -n "$wanttext" ] && ! grep -qF -- "$wanttext" "$o"; then ok=1; fi
  if [ "$ok" -eq 0 ]; then
    # Noted only after a case that passed and RAN its file -- see test-gui.ps1.
    case " $* " in *" run "*) for a in "$@"; do case "$a" in *.bas) note_ran "$a" ;; esac; done ;; esac
    echo "PASS  hostmode: $name  (exit $code)"
  else
    echo "FAIL  hostmode: $name"
    echo "        wanted exit $wantexit, got $code"
    [ -n "$wanttext" ] && echo "        wanted text containing '$wanttext'"
    sed 's/^/        /' "$o"
    allok=1
  fi
}

host_case_nosession() {   # the same, with the session taken away
  local name="$1" wantexit="$2" wanttext="$3"; shift 3
  local o="$out" a
  # macOS has no variable to unset; what can be taken away is the door to the
  # window server, which is what a process outside any session finds shut.
  local shut=(env -u DISPLAY -u WAYLAND_DISPLAY)
  [ "$os" = darwin ] && shut=(sandbox-exec -p '(version 1)(allow default)(deny mach-lookup (global-name "com.apple.windowserver.active"))')
  "${shut[@]}" "$console" "$@" > "$o" 2>&1; local code=$?
  local ok=0
  [ "$code" -eq "$wantexit" ] || ok=1
  if [ -n "$wanttext" ] && ! grep -qF -- "$wanttext" "$o"; then ok=1; fi
  if [ "$ok" -eq 0 ]; then
    # Noted only after a case that passed and RAN its file -- see test-gui.ps1.
    case " $* " in *" run "*) for a in "$@"; do case "$a" in *.bas) note_ran "$a" ;; esac; done ;; esac
    echo "PASS  hostmode: $name  (exit $code)"
  else
    echo "FAIL  hostmode: $name"
    echo "        wanted exit $wantexit, got $code"
    [ -n "$wanttext" ] && echo "        wanted text containing '$wanttext'"
    sed 's/^/        /' "$o"
    allok=1
  fi
}

if [ -x "$console" ]; then
  # --- with a session ---------------------------------------------------------
  host_case "a GUI program runs with no flag" 0 "gui ok: registrado" run "$hm/gui.bas"
  host_case "and a console program still does" 0 "console ok" run "$hm/hello.bas"
  host_case "a failing program fails the run" 1 "about to fail" run "$hm/fails.bas"
  host_case "--gui is accepted and answered" 0 "no longer needed" --gui run "$hm/gui.bas"
  # --no-console is a no-op on a shared console, and on Unix altogether: the
  # terminal is the user's. The run still prints and still succeeds.
  host_case "--no-console leaves a terminal console alone" 0 "console ok" --no-console run "$hm/hello.bas"
  # AND IT HAS TO BE ABLE TO FAIL (ledger d51): gui.bas touched no path, so this
  # passed with any root or none. gui_sandbox.bas reports the bound root and
  # whether ".." is visible; the unconfined run shows the probe CAN answer 1.
  # -P: on macOS mktemp answers under /var, a link to /private/var, and the root
  # is bound as what it leads to.
  cage="$(cd "$(mktemp -d)" && pwd -P)"
  host_case "the sandbox root reaches a GUI program" 0 "root=$cage|" --sandbox "$cage" run "$hm/gui_sandbox.bas"
  host_case "and confines it: \"..\" is outside the cage" 0 "parent visible: 0" --sandbox "$cage" run "$hm/gui_sandbox.bas"
  host_case "unconfined, the same program sees \"..\"" 0 "parent visible: 1" run "$hm/gui_sandbox.bas"
  # rmdir, not rm -rf: the fixture writes nothing, so the cage is empty, and a
  # cleanup that can only remove an EMPTY directory is the one this tree uses.
  rmdir "$cage"

  # --- a chart on a dark desktop: tests/gui/read_chart.py says why and reads it --
  # Only where the screen is Xvfb's: on a person's own it would read their windows.
  if [ -n "${PHOSPHOR_GUI_XVFB:-}" ]; then
    dark="$(mktemp -d)"
    printf '%s\n' 'style "dark" {' '  fg[NORMAL] = "#f0f0f0"' '  text[NORMAL] = "#f0f0f0"' \
      '  bg[NORMAL] = "#303030"' '  base[NORMAL] = "#303030"' '}' 'class "GtkWidget" style "dark"' > "$dark/gtkrc"
    # In a folder of its own: the program writes its picture where it is.
    ( cd "$dark" && GTK2_RC_FILES="$dark/gtkrc" exec timeout 30 "$console" run "$root/examples/sales_chart.bas" ) > "$err" 2>&1 &
    shown=$!
    if python3 "$gui/read_chart.py" 303030 > "$out" 2>&1; then
      echo "PASS  a chart is black on white on a dark desktop  ($(cat "$out"))"
    else
      echo "FAIL  a chart is not black on white on a dark desktop: $(cat "$out")"; sed 's/^/        /' "$err"; allok=1
    fi
    kill "$shown" 2>/dev/null; wait "$shown" 2>/dev/null
    rm -f "$dark/gtkrc" "$dark/sales_chart.png"; rmdir "$dark"
  elif [ "$os" != darwin ]; then           # the theme is GTK's: on a Mac there is none to skip
    echo "SKIP  a chart on a dark desktop: only under xvfb-run"
  fi

  # --- WITHOUT a session: the half that only exists here ----------------------
  # The binary links the LCL either way. With nothing to connect to it must not
  # try -- it must stay a console interpreter, which is the entire reason the
  # widgetset is created by us instead of by a unit initialization.
  host_case_nosession "with no session it is still a console interpreter" 0 "console ok" run "$hm/hello.bas"
  # And the GUI functions are simply NOT REGISTERED, which the program is told.
  host_case_nosession "and the GUI functions are not registered" 1 "no function form@" run "$hm/gui.bas"
else
  echo "FAIL  hostmode: no phosphor binary, so host mode was not tested"
  allok=1
fi

# --- the run-ledger: every FIXED file ran ------------------------------------
for d in watchdog ledger hostmode; do
  for f in "$gui/$d"/*.bas; do
    [ -e "$f" ] || continue
    abs="$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"
    case "$ran_fixed" in
      *"|$abs|"*) ;;
      *) echo "FAIL  run-ledger: tests/gui/$d/$(basename "$f") is named by no case that ran it"; allok=1 ;;
    esac
  done
done

echo
if [ "$allok" -eq 0 ]; then echo "GUI SUITE OK"; else echo "GUI SUITE FAILED"; fi
runner_done=1
exit "$allok"
