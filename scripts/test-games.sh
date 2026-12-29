#!/usr/bin/env bash
# Builds the runner of the game package (phosphorgametest) and runs it over
# tests/games, byte-comparing each summary to its golden. The Unix counterpart of
# scripts/test-games.ps1.
#
# NOTHING SHOWS. The two variables below make SDL draw in memory, with the same
# pixels on every machine, so this needs no display and takes nobody's.
#
#   bash scripts/test-games.sh -ProveFailure   # corrupts a golden, wants a FAIL
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"
. "$here/lib/runner.sh"
runner_args "test-games.sh" prove "$@"

FPC="${FPC:-$(command -v fpc || true)}"
[ -n "$FPC" ] || { echo "fpc not found on PATH (set FPC=/path/to/fpc)"; exit 1; }

. "$here/lib/platform.sh"
platform_target
bin="$root/bin"; units="$bin/game-units/$target"; exe="$bin/phosphorgametest"
mkdir -p "$units"; rm -f "$exe"
strict_build phosphorgametest "$FPC" -Mobjfpc -Scghi -O2 -vewn "-T$os" \
  -Fu"$root/engine" -Fu"$root/engine/libs" -Fu"$root/tests" -Fu"$root/host/packages" \
  -FU"$units" -FE"$bin" -o"$exe" \
  "$root/host/packages/phosphorgametest.lpr"
[ -x "$exe" ] || { echo "phosphorgametest did not build"; exit 1; }
echo "game runner built: $exe"; echo

export SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=software
out="$(mktemp)"; err="$(mktemp)"; bad=""
trap 'code=$?; rm -f "$out" "$err" "$bad"; runner_ended $code' EXIT

# Asked of the runner, as for SQLite: it is what has to load them.
"$exe" --sdl-check > /dev/null 2> "$err"; rc=$?
if [ "$rc" -ne 0 ]; then
  echo "SKIP  games  (the SDL libraries are not in bin/: bash scripts/get-sdl.sh)"
  sed 's/^/    /' "$err"
  [ "$runner_prove" -eq 1 ] && { echo "PROVE FAILURE FAILED: nothing ran"; exit 1; }
  runner_done=1
  exit 0
fi

cd "$root" || exit 1
allok=0
for name in $(grep -vE '^[[:space:]]*#' tests/games/manifest.txt); do
  want="tests/games/$name.expected"
  if [ "$runner_prove" -eq 1 ] && [ -z "$bad" ]; then
    bad="$(mktemp)"; sed 's/passed: /passed: 9/' "$want" > "$bad"; want="$bad"
  fi
  timeout -k 5 30 "$exe" "tests/games/$name.bas" > "$out" 2> "$err" < /dev/null; code=$?
  if [ "$code" -eq 0 ] && cmp -s "$out" "$want"; then
    echo "PASS  $name  ($(wc -c < "$out" | tr -d ' ') B, exit 0)"
  else
    echo "FAIL  $name  (exit $code)"
    echo "  expected: $(cat "$want")"; echo "  actual:   $(cat "$out")"
    sed 's/^/    /' "$err"; allok=1
  fi
done

echo
runner_done=1
if [ "$runner_prove" -eq 1 ]; then
  if [ "$allok" -ne 0 ]; then echo "PROVE FAILURE OK: the corrupted golden was caught"; exit 0; fi
  echo "PROVE FAILURE FAILED: a corrupted golden passed"; exit 1
fi
if [ "$allok" -eq 0 ]; then echo "GAMES OK"; else echo "GAMES FAILED"; fi
exit "$allok"
