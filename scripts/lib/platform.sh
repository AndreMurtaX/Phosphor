# Which Unix this is, and where its LCL lives. SOURCED, never executed.
#
#   . "$here/lib/platform.sh"
#   platform_target                 # sets $cpu $os $target
#   platform_lcl || exit 1          # sets $lcl $lazroot $ws and the array $lclflags
#   if platform_display; then timeout 60 "${guirun[@]}" program ...
#
# WHY THIS FILE EXISTS. Until macOS joined (2026-12-28) `-Tlinux`, `gtk2` and
# `<cpu>-linux` were written out in five runners and two lists of Lazarus
# directories, and the two lists had already drifted: build.sh honoured
# $LAZARUSDIR and test-gui.sh never read it. A second Unix would have made ten
# copies of one decision.

platform_target() {   # needs $FPC
  cpu="$("$FPC" -iTP)"          # x86_64, aarch64
  os="$("$FPC" -iTO)"           # linux, darwin
  case "$os" in
    linux)  ws=gtk2 ;;
    darwin) ws=cocoa ;;
    *) echo "unsupported target '$os': Phosphor builds on Linux and macOS (and on Windows, with the .ps1 scripts)" >&2
       exit 1 ;;
  esac
  target="${cpu}-${os}"
}

# $LAZARUSDIR FIRST, because someone who built Lazarus with fpcupdeluxe or by hand
# has it nowhere on this list and knows where it is. The list after it covers the
# distribution packages and the common manual locations, and the failure names
# every root it looked in rather than only the package to install: a search that
# reports what it searched is one the reader can correct.
platform_lcl() {      # needs platform_target
  local roots="" d
  [ -n "${LAZARUSDIR:-}" ] && roots="$LAZARUSDIR/lcl/units/$target"
  if [ "$os" = darwin ]; then
    roots="$roots /Applications/Lazarus/lcl/units/$target"
    roots="$roots /Library/Lazarus/lcl/units/$target"
  else
    roots="$roots /usr/share/lazarus/*/lcl/units/$target"
    roots="$roots /usr/lib/lazarus/*/lcl/units/$target"
    roots="$roots /opt/lazarus/lcl/units/$target"
  fi
  roots="$roots $HOME/lazarus/lcl/units/$target"
  roots="$roots $HOME/fpcupdeluxe/lazarus/lcl/units/$target"
  lcl=""
  for d in $roots; do
    [ -d "$d/$ws" ] && { lcl="$d"; break; }
  done
  if [ -z "$lcl" ]; then
    echo "LCL $ws units not found (install Lazarus as docs/building.md describes, or set \$LAZARUSDIR)"
    echo "looked in:"
    for d in $roots; do echo "  $d"; done
    return 1
  fi
  lazroot="${lcl%/lcl/units/*}"
  lclflags=(-dLCL "-dLCL$ws" "-Fu$lcl/$ws" "-Fu$lcl"
    "-Fu$lazroot/components/lazutils/lib/$target"
    "-Fu$lazroot/packager/units/$target"
    # TAChart draws the charts, and names the units of the three after it.
    "-Fu$lazroot/components/tachart/lib/$target/$ws"
    "-Fu$lazroot/components/ideintf/units/$target/$ws"
    "-Fu$lazroot/components/lazcontrols/lib/$target/$ws"
    "-Fu$lazroot/components/buildintf/units/$target")
  # The LCL's tray icon names Apple's notification classes and leaves the
  # framework to whoever links it (lazbuild gets it from the LCL package).
  [ "$os" = darwin ] && lclflags+=(-k-framework -kUserNotifications)
  return 0
}

# How a test that shows windows gets a display: put "${guirun[@]}" in front of the
# program. False when there is none to give, and the caller says SKIP.
#   Linux: one of its own, from xvfb-run, never the live desktop, so a run is the
#          same with somebody logged in and with nobody.
#   macOS: has no such thing. The desktop is used when this user is the one logged
#          in at it: windows come and go there while the tests run.
platform_display() {
  guirun=()
  if [ "$(uname -s)" = Darwin ]; then
    [ "$(stat -f %Su /dev/console 2>/dev/null)" = "$(id -un)" ] || return 1
    guirun=(env)
  else
    command -v xvfb-run > /dev/null 2>&1 || return 1
    guirun=(xvfb-run -a)
  fi
}
