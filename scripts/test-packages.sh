#!/usr/bin/env bash
# Builds the opt-in-package test runner (phosphorpkgtest) on Unix and runs it over
# the package suite (base64, zip, ...), byte-comparing each summary to its golden.
# The Unix counterpart of scripts/test-packages.ps1. The packages used here ship
# with FPC (fcl-base, paszlib), so no external runtime library is needed.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"

# This runner never read $1 at all, so `-ProveFailure` ran the ordinary package
# suite and printed OK. It has no prove mode to offer -- neither does its
# PowerShell twin -- so it says so and refuses, rather than accepting a flag it
# will not honour. FIRST, before the fpc lookup, so the refusal works on a
# machine that cannot build.
. "$here/lib/runner.sh"
runner_args "test-packages.sh" noprove "$@"
# strict_build comes from lib/runner.sh too -- this file carried the only
# copy of it for months while four runners that needed it had none.

FPC="${FPC:-$(command -v fpc || true)}"
[ -n "$FPC" ] || { echo "fpc not found on PATH (set FPC=/path/to/fpc)"; exit 1; }


. "$here/lib/platform.sh"
platform_target
bin="$root/bin"; units="$bin/pkg-units/$target"
exe="$bin/phosphorpkgtest"
mkdir -p "$units"; rm -f "$exe"
strict_build phosphorpkgtest "$FPC" -Mobjfpc -Scghi -O2 -vewn "-T$os" \
  -Fu"$root/engine" -Fu"$root/engine/libs" -Fu"$root/tests" -Fu"$root/host/packages" \
  -FU"$units" -FE"$bin" -o"$exe" \
  "$root/host/packages/phosphorpkgtest.lpr"
[ -x "$exe" ] || { echo "phosphorpkgtest did not build"; exit 1; }
echo "package runner built: $exe"

# The http package is exercised against a real local server, so it has its own runner
# (phosphorhttptest) that stands the server up. Plain HTTP needs no external library.
httpunits="$bin/http-units/$target"; httpexe="$bin/phosphorhttptest"
mkdir -p "$httpunits"; rm -f "$httpexe"
strict_build phosphorhttptest "$FPC" -Mobjfpc -Scghi -O2 -vewn "-T$os" \
  -Fu"$root/engine" -Fu"$root/engine/libs" -Fu"$root/tests" -Fu"$root/host/packages" \
  -FU"$httpunits" -FE"$bin" -o"$httpexe" \
  "$root/host/packages/phosphorhttptest.lpr"
[ -x "$httpexe" ] || { echo "phosphorhttptest did not build"; exit 1; }
echo "http runner built:    $httpexe"; echo

pkg="$root/tests/packages"
manifest="$(grep -vE '^[[:space:]]*#' "$pkg/manifest.txt" | tr '\n' ' ')"
out="$(mktemp)"; err="$(mktemp)"; trap 'code=$?; rm -f "$out" "$err"; runner_ended $code' EXIT
allok=0

# A package needing an external runtime library is skipped where it is absent --
# and the question is put to the RUNNER, not to a list of directories.
#
# This used to be an ldconfig scan plus seven candidate paths. That is a better
# guess than the Windows side had, and it happened to be right here -- but it is
# still a guess about where a library lives rather than a question to the binary
# that has to load it. The Windows list missed the PATH and skipped 169
# assertions behind a yellow line while PACKAGES OK was printed. Both sides now
# ask, which is what the OpenSSL gate has always done.
#
# NOT `cmd | grep -q`: under `set -o pipefail`, grep -q exits at the first match
# and SIGPIPEs the upstream, so the pipeline reads non-zero even ON a match. The
# exit code is captured on its own line for the same reason.
sqlite_avail=0
"$exe" --sqlite-check >/dev/null 2>&1
rc=$?
[ "$rc" -eq 0 ] && sqlite_avail=1

for name in $manifest; do
  case "$name" in
    *sqlite*) [ "$sqlite_avail" -eq 1 ] || { echo "SKIP  $name  (SQLite runtime library not found)"; continue; } ;;
  esac
  # The https test needs the OpenSSL runtime; the runner reports whether it can load it.
  case "$name" in
    *https*) "$httpexe" --openssl-check >/dev/null 2>&1 || { echo "SKIP  $name  (OpenSSL runtime not available)"; continue; } ;;
  esac
  # The http/https tests need the server-standing runner; everything else the plain one.
  case "$name" in *http*) runner="$httpexe" ;; *) runner="$exe" ;; esac
  "$runner" "$pkg/$name.bas" > "$out" 2> "$err"; code=$?
  if [ "$code" -eq 0 ] && cmp -s "$out" "$pkg/$name.expected"; then
    echo "PASS  $name  ($(wc -c <"$out") B, exit 0)"
  else
    echo "FAIL  $name  (exit $code)"; echo "  expected: $(cat "$pkg/$name.expected")"; echo "  actual:   $(cat "$out")"; [ -s "$err" ] && sed 's/^/    /' "$err"; allok=1
  fi
done

# THE GENERATED HTTP SWEEP -- see the block of the same name in test-packages.ps1.
# Needs Python (a FAILURE without it) and the OpenSSL runtime (a SKIP without it).
PY="$(command -v python3 || command -v python || true)"
"$httpexe" --openssl-check >/dev/null 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then
  echo "SKIP  http sweep  (OpenSSL runtime not available)"
elif [ -z "$PY" ]; then
  echo "FAIL  http sweep: no python interpreter found"; allok=1
else
  "$PY" "$root/tests/http_sweep.py" "$httpexe" </dev/null; rc=$?
  [ "$rc" -eq 0 ] || { echo "  (http_sweep.py exit $rc)"; allok=1; }
fi

echo
if [ "$allok" -eq 0 ]; then echo "PACKAGES OK"; else echo "PACKAGES FAILED"; fi
runner_done=1
exit "$allok"
