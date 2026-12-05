#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output="$root/build/macos"
sdk="$output/sdk/mac-arm64"
rexglue="$sdk/bin/rexglue"
version=0.13.0
archive="rexglue-sdk-$version-mac-arm64.zip"
digest=19abda1aa386128f4c0f91325c63aba875260d3270c2ec21d90a978677cc0aaf
dependencies=(cmake ninja xcodebuild clang python3 curl unzip shasum tar file)

usage() {
  cat >&2 <<EOF
Usage: $0 probe | probe-gpu | doctor
       $0 import [--clean] /path/to/folder-or-image
       $0 build [--clean] /path/to/folder-or-image [-- SDK flags]
       $0 run [--print | --headless] /path/to/folder-or-image [-- SDK flags]
EOF
  exit 2
}

fail() {
  printf '%s\n' "$@" >&2
  exit 1
}

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail "Apple Silicon macOS is required."

mode="${1:-}"
[[ $# == 0 ]] || shift
clean=false
launch=window
source=
extra=()
case "$mode" in
  probe|probe-gpu|doctor) [[ $# == 0 ]] || usage ;;
  import|build|run)
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --clean) [[ "$mode" != run ]] || usage; clean=true ;;
        --print|--headless) [[ "$mode" == run ]] || usage; launch="${1#--}" ;;
        --) [[ "$mode" != import ]] || usage; shift; extra=("$@"); break ;;
        -*) usage ;;
        *) [[ -z "$source" ]] || usage; source="$1" ;;
      esac
      shift
    done
    [[ -n "$source" ]] || usage
    ;;
  *) usage ;;
esac

doctor() {
  local problems=0 tool line kind
  printf '%-12s %s (%s)\n' macOS "$(sw_vers -productVersion)" "$(uname -m)"
  if line="$(xcodebuild -version 2>/dev/null | head -1)"; then
    printf '%-12s %s at %s\n' Xcode "$line" "$(xcode-select -p)"
  else
    printf '%-12s missing, install Xcode 26 or newer\n' Xcode
    problems=$((problems + 1))
  fi
  for tool in clang cmake ninja python3; do
    if command -v "$tool" >/dev/null; then
      printf '%-12s %s\n' "$tool" "$("$tool" --version 2>&1 | head -1)"
    else
      printf '%-12s missing\n' "$tool"
      problems=$((problems + 1))
    fi
  done
  for tool in curl unzip shasum tar file; do
    command -v "$tool" >/dev/null || {
      printf '%-12s missing\n' "$tool"
      problems=$((problems + 1))
    }
  done
  if [[ -x "$rexglue" ]]; then
    printf '%-12s %s at %s\n' ReXGlue "$("$rexglue" --version | head -1)" "$sdk"
  else
    printf '%-12s not downloaded yet, the first probe or build fetches %s\n' ReXGlue "$version"
  fi
  kind="$(file -b "$sdk/lib/libMoltenVK.dylib" 2>/dev/null || true)"
  case "$kind" in
    *'dynamically linked shared library'*) printf '%-12s dynamic library ready\n' MoltenVK ;;
    '') printf '%-12s not installed yet, the first probe or build fetches it\n' MoltenVK ;;
    *) printf '%-12s SDK ships a static archive, the next probe or build replaces it\n' MoltenVK ;;
  esac
  mkdir -p "$output"
  printf '%-12s %s GiB free in %s\n' Disk "$(df -k "$output" | awk 'NR == 2 {print int($4 / 1048576)}')" "$output"
  for line in "$output"/title-*/.rexmac-source; do
    [[ -f "$line" ]] || continue
    if [[ -x "$(dirname "$line")/out/build/mac-arm64/Release/ownedtitle" ]]; then
      printf '%-12s %s\n' Built "$(cat "$line")"
    else
      printf '%-12s %s (not built)\n' Prepared "$(cat "$line")"
    fi
  done
  ((problems == 0)) || fail "$problems problem(s) found."
}

if [[ "$mode" == doctor ]]; then
  doctor
  exit
fi

for dependency in "${dependencies[@]}"; do
  command -v "$dependency" >/dev/null || fail "Missing dependency: $dependency"
done

check_tool="$output/tools/import_check"
gamecheck="$root/App/Sources/GameImport"
run_check() {
  if [[ ! -x "$check_tool" || "$root/Mac/import_check.c" -nt "$check_tool" || "$gamecheck/GameCheck.c" -nt "$check_tool" ]]; then
    mkdir -p "$(dirname "$check_tool")"
    clang -std=gnu17 -O1 -Wall -Wextra -I"$gamecheck" -o "$check_tool" \
      "$root/Mac/import_check.c" "$gamecheck/GameCheck.c"
  fi
  "$check_tool" "$@"
}

if [[ "$mode" == probe || "$mode" == probe-gpu ]]; then
  project=testgame
  kind=probe
  input="$output/probe/assets"
  workspace="$output/probe"
  assets="$input"
  python3 "$root/Tools/make_test_xex.py" "$assets"
else
  project=ownedtitle
  [[ -e "$source" ]] || fail "Not found: $source"
  if [[ -d "$source" ]]; then
    kind=folder
    input="$(cd "$source" && pwd -P)"
    assets="$input"
  elif [[ -f "$source" ]]; then
    kind=image
    input="$(cd "$(dirname "$source")" && pwd -P)/$(basename "$source")"
    [[ -r "$input" ]] || fail "Cannot read $input."
  else
    fail "Not a folder or a disc image: $source"
  fi
  identity="$(printf '%s' "$input" | shasum -a 256 | cut -c1-16)"
  workspace="$output/title-$identity"
  image_root="$output/image-$identity"
  [[ "$kind" == folder ]] || assets="$image_root/game"
fi
binary="$workspace/out/build/mac-arm64/Release/$project"
graphics=(--gpu.driver=vulkan --gpu.vulkan.require_geometry_shader=false
  --gpu.vulkan.require_fill_mode_non_solid=false)
headless=(--apu.driver=none --ui.driver=none --kernel.headless=true)

if [[ "$mode" == run ]]; then
  [[ -x "$binary" && -d "$assets" ]] || fail "No build for $input." "Build it first: $0 build $(printf '%q' "$source")"
  command=("$binary" "--title.game_root=$assets" "${graphics[@]}")
  case "$launch" in
    print)
      printf '%q' "$binary"
      printf ' %q' "${command[@]:1}" ${extra[@]+"${extra[@]}"}
      printf '\n'
      ;;
    headless) exec "${command[@]}" "${headless[@]}" ${extra[@]+"${extra[@]}"} ;;
    window) exec "${command[@]}" ${extra[@]+"${extra[@]}"} ;;
  esac
  exit
fi

if [[ "$kind" == folder ]]; then
  run_check folder "$assets" || fail "$input is not an extracted title folder: it needs a readable default.xex at its top level."
elif [[ "$kind" == image ]]; then
  run_check image "$input" || fail "$input is not an Xbox 360 disc image." \
    "Supply a plain .iso of your own disc, or the folder extracted from it."
fi

mkdir -p "$output/sdk-download"

download_asset() {
  local url="$1" name="$2" checksum="$3"
  local download="$output/sdk-download/$name"
  if [[ ! -f "$download" ]]; then
    curl --fail --location --retry 2 -o "$download.partial" "$url"
    mv "$download.partial" "$download"
  fi
  printf '%s  %s\n' "$checksum" "$download" | shasum -a 256 -c -
}

if [[ ! -x "$rexglue" ]]; then
  download_asset "https://github.com/rexglue/rexglue-sdk/releases/download/v$version/$archive" "$archive" "$digest"
  unzip -q -o "$output/sdk-download/$archive" -d "$output/sdk"
fi

if ! file "$sdk/lib/libMoltenVK.dylib" | grep -q 'dynamically linked shared library'; then
  molten_version=1.4.2
  molten_archive=MoltenVK-macos.tar
  molten_digest=f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e
  download_asset "https://github.com/KhronosGroup/MoltenVK/releases/download/v$molten_version/$molten_archive" "$molten_archive" "$molten_digest"
  molten_file=MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib
  tar xf "$output/sdk-download/$molten_archive" -C "$output/sdk-download" "$molten_file"
  cp "$output/sdk-download/$molten_file" "$sdk/lib/libMoltenVK.dylib"
fi

if [[ "$kind" == image ]]; then
  image_stamp="$(stat -f '%z %m %i' "$input")"
  ! $clean || rm -rf "$image_root"
  if [[ -d "$assets" && "$(cat "$image_root/stamp" 2>/dev/null)" == "$image_stamp" ]]; then
    printf 'Image unchanged, reusing %s\n' "$assets"
  else
    needed=$(($(stat -f %z "$input") / 1024 + 1048576))
    available="$(df -k "$output" | awk 'NR == 2 {print $4}')"
    ((available > needed)) || fail "Not enough free space in $output." \
      "Extracting needs $((needed / 1024)) MiB, $((available / 1024)) MiB are free."
    rm -rf "$image_root"
    mkdir -p "$image_root"
    printf 'Extracting %s\n' "$input"
    "$rexglue" vfs dump "$input" "$image_root/game.partial" || {
      rm -rf "$image_root"
      fail "Could not extract $input with rexglue vfs dump."
    }
    mv "$image_root/game.partial" "$assets"
    printf '%s\n' "$image_stamp" > "$image_root/stamp"
    run_check folder "$assets" || fail "The image has no readable default.xex at its top level."
  fi
  printf 'Extracted title folder: %s\n' "$assets"
fi

[[ "$mode" != import ]] || exit 0

xex="$(find "$assets" -maxdepth 1 -type f -iname default.xex -print -quit)"
[[ -n "$xex" ]] || fail "The title folder must contain default.xex."

fingerprint="$(
  printf '%s %s %s\n' "$version" "$project" "$assets"
  cd "$assets" && find . -type f \( -iname '*.xex' -o -iname '*.dll' \) -exec shasum -a 256 {} + | LC_ALL=C sort
)"
! $clean || rm -rf "$workspace"
mkdir -p "$workspace"
init=("$rexglue" init --project-name "$project" --xex-path "$xex" --game-root "$assets"
  --project-root "$workspace" --scan-dll)
if [[ ! -f "$workspace/CMakeLists.txt" ]]; then
  "${init[@]}"
elif [[ "$(cat "$workspace/.rexmac-input" 2>/dev/null)" != "$fingerprint" ]]; then
  printf '%s\n' "Executable modules changed, refreshing the project and regenerating code."
  "$rexglue" --force "${init[@]:1}"
  find "$workspace/generated" -name codegen.build.stamp -delete 2>/dev/null || true
else
  printf 'Executable modules unchanged, reusing %s\n' "$workspace"
fi
printf '%s\n' "$fingerprint" > "$workspace/.rexmac-input"
printf '%s\n' "$input" > "$workspace/.rexmac-source"

sed "s/@PROJECT@/$project/g" "$root/Mac/main.cpp.in" > "$workspace/src/main.cpp.next"
if cmp -s "$workspace/src/main.cpp.next" "$workspace/src/main.cpp"; then
  rm "$workspace/src/main.cpp.next"
else
  mv "$workspace/src/main.cpp.next" "$workspace/src/main.cpp"
fi

(
  cd "$workspace"
  cmake --preset mac-arm64 "-DCMAKE_PREFIX_PATH=$sdk"
  cmake --build --preset mac-arm64-release --parallel "${MAC_BUILD_JOBS:-4}"
)

file "$binary"
runtime="$(dirname "$binary")"
cp "$sdk/lib/libMoltenVK.dylib" "$runtime/vulkan/lib/libMoltenVK.dylib"
if [[ "$mode" == probe-gpu ]]; then
  "$binary" --title.game_root="$assets" "${graphics[@]}" "${headless[@]}"
elif [[ "$mode" == probe ]]; then
  "$binary" --title.game_root="$assets" --gpu.driver=none "${headless[@]}"
else
  printf 'Built executable: %s\n' "$binary"
  launch_command=("$0" run "$source")
  ((${#extra[@]} == 0)) || launch_command+=(-- "${extra[@]}")
  printf 'Launch with:'
  printf ' %q' "${launch_command[@]}"
  printf '\n'
fi
