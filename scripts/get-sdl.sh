#!/usr/bin/env bash
# Puts the SDL libraries a game needs into bin/, beside phosphor: SDL3,
# SDL3_ttf and SDL3_mixer, each a fixed version with a known SHA-256, from libsdl-org's releases.
#
#   bash scripts/get-sdl.sh
#
# macOS gets the frameworks the project publishes. There are none for Linux, so
# this compiles them, which takes cmake, a C compiler and the headers that
# docs/building.md lists. It keeps its downloads and its build in bin/sdl/.
# SDL_ALL=1 makes a driver left out for want of its headers a failure.
# SDL_DOWNLOADS=<folder> takes the archives from there instead of the network.
set -euo pipefail

SDL=3.4.22
TTF=3.2.2
MIX=3.2.6
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib/runner.sh"
runner_args "get-sdl.sh" noprove "$@"
bin="$(dirname "$here")/bin"; work="$bin/sdl"
mkdir -p "$work"
cd "$work"

fetch() {   # $1 = project, $2 = file, $3 = its SHA-256
  local tag="${2#*-}"; tag="${tag%.tar.gz}"; tag="${tag%.dmg}"
  if [ ! -f "$2" ]; then
    if [ -n "${SDL_DOWNLOADS:-}" ]; then cp "$SDL_DOWNLOADS/$2" "$2.part"
    else curl -fsSL --retry 5 --retry-delay 10 -o "$2.part" \
           "https://github.com/libsdl-org/$1/releases/download/release-$tag/$2"; fi
    mv "$2.part" "$2"
  fi
  local got
  if command -v sha256sum > /dev/null; then got="$(sha256sum "$2")"; else got="$(shasum -a 256 "$2")"; fi
  [ "${got%% *}" = "$3" ] || { echo "$2 is not the file this script knows: SHA-256 ${got%% *}" >&2; exit 1; }
}

if [ "$(uname -s)" = Darwin ]; then
  frameworks() {   # $1 = the library, $2 = the image
    local at="$work/mount-$1" from
    mkdir -p "$at"
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$at" "$2"
    from="$(ls -d "$at/$1.xcframework"/macos-*/"$1.framework" | head -1)"
    if [ -n "$from" ]; then ditto "$from" "$bin/$1.framework"; fi
    hdiutil detach -quiet "$at"
    [ -n "$from" ] || { echo "$2 holds no $1.framework for macOS" >&2; exit 1; }
  }
  fetch SDL "SDL3-$SDL.dmg" 9f5e89a9280b25ed82fc74f647d56fc75e5aac10da3e79851db43c9725365231
  fetch SDL_ttf "SDL3_ttf-$TTF.dmg" 2c7035eba9e63df137dbe95d2672f4c52e68d76bf6dd7c47a325f29bb6ba3cf7
  fetch SDL_mixer "SDL3_mixer-$MIX.dmg" 49ca946d40eeb3945653843c6cbaea83072a819269cc1056f708e0b4cf58c36f
  frameworks SDL3 "SDL3-$SDL.dmg"
  frameworks SDL3_ttf "SDL3_ttf-$TTF.dmg"
  frameworks SDL3_mixer "SDL3_mixer-$MIX.dmg"
else
  CMAKE="${CMAKE:-$(command -v cmake || true)}"
  [ -n "$CMAKE" ] || { echo "cmake not found on PATH (set CMAKE=/path/to/cmake)" >&2; exit 1; }
  fetch SDL "SDL3-$SDL.tar.gz" 60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427
  fetch SDL_ttf "SDL3_ttf-$TTF.tar.gz" 63547d58d0185c833213885b635a2c0548201cc8f301e6587c0be1a67e1e045d
  fetch SDL_mixer "SDL3_mixer-$MIX.tar.gz" 21ae2d101350e0aae075383c01a51aa5a66f18bf87181fd83df1707926b50569
  [ -d "SDL3-$SDL" ] || tar -xzf "SDL3-$SDL.tar.gz"
  [ -d "SDL3_ttf-$TTF" ] || tar -xzf "SDL3_ttf-$TTF.tar.gz"
  [ -d "SDL3_mixer-$MIX" ] || tar -xzf "SDL3_mixer-$MIX.tar.gz"
  jobs="$(( ($(nproc) + 1) / 2 ))"
  build() {   # $1 = source, $2 = build folder; $3.. = options
    local src="$1" to="$2"; shift 2
    "$CMAKE" -S "$src" -B "$to" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_LIBDIR=lib \
      -DCMAKE_INSTALL_PREFIX="$work/out" '-DCMAKE_INSTALL_RPATH=$ORIGIN' "$@" > "$to.log" 2>&1 &&
    "$CMAKE" --build "$to" -j "$jobs" >> "$to.log" 2>&1 &&
    "$CMAKE" --install "$to" --strip >> "$to.log" 2>&1 ||
      { tail -20 "$to.log" >&2; echo "$src did not build: $work/$to.log" >&2; exit 1; }
  }
  # A part of X11 whose headers are missing stops SDL's configuration, which names the
  # option that leaves it out. A game does without it, so here it is left out and said.
  without=()
  while [ -z "${SDL_ALL:-}" ] && [ "${#without[@]}" -lt 12 ]; do
    "$CMAKE" -S "SDL3-$SDL" -B build-sdl -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
      ${without[@]+"${without[@]}"} > build-sdl.log 2>&1 && break
    option="$(sed -n 's/.*configure with \(-DSDL_X11_[A-Z0-9_]*=OFF\).*/\1/p' build-sdl.log | head -1)"
    [ -n "$option" ] || break
    echo "SDL is built with $option: its headers are not here (docs/building.md)" >&2
    without+=("$option")
  done
  build "SDL3-$SDL" build-sdl -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF ${without[@]+"${without[@]}"}
  # A driver whose headers are missing is left out without a word, and a game made
  # with this library is then silent, or finds no Wayland, on somebody else's machine.
  missing=""
  for d in SDL_X11 SDL_WAYLAND SDL_ALSA SDL_PULSEAUDIO SDL_PIPEWIRE SDL_LIBUDEV; do
    grep -qE "$d +\(Wanted: ON\): ON" build-sdl.log || missing="$missing $d"
  done
  if [ -n "$missing" ]; then
    echo "SDL was built without$missing: their headers are not here (docs/building.md)" >&2
    [ -z "${SDL_ALL:-}" ] || exit 1
  fi
  # Emoji in colour would take plutosvg, which no distribution of today carries.
  build "SDL3_ttf-$TTF" build-ttf -DSDL3_DIR="$work/out/lib/cmake/SDL3" \
    -DSDLTTF_VENDORED=OFF -DSDLTTF_PLUTOSVG=OFF -DSDLTTF_SAMPLES=OFF
  # WAV, OGG, MP3 and FLAC by the readers it carries itself, so that it needs no other
  # library on the machine a game goes to.
  build "SDL3_mixer-$MIX" build-mix -DSDL3_DIR="$work/out/lib/cmake/SDL3" \
    -DSDLMIXER_VENDORED=OFF -DSDLMIXER_TESTS=OFF -DSDLMIXER_EXAMPLES=OFF \
    -DSDLMIXER_FLAC_LIBFLAC=OFF -DSDLMIXER_MP3_MPG123=OFF -DSDLMIXER_VORBIS_VORBISFILE=OFF \
    -DSDLMIXER_OPUS=OFF -DSDLMIXER_GME=OFF -DSDLMIXER_MOD=OFF -DSDLMIXER_MIDI=OFF \
    -DSDLMIXER_WAVPACK=OFF
  cp -L out/lib/libSDL3.so.0 out/lib/libSDL3_ttf.so.0 out/lib/libSDL3_mixer.so.0 "$bin/"
fi
echo "SDL3 $SDL, SDL3_ttf $TTF and SDL3_mixer $MIX are in $bin"
