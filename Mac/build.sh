#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output="$root/build/macos"
sdk="$output/sdk/mac-arm64"
version=0.13.0
archive="rexglue-sdk-$version-mac-arm64.zip"
digest=19abda1aa386128f4c0f91325c63aba875260d3270c2ec21d90a978677cc0aaf

usage() {
  printf '%s\n' "Usage: $0 probe | probe-gpu | build /path/to/extracted-title-folder" >&2
  exit 2
}

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
  printf '%s\n' "Apple Silicon macOS is required." >&2
  exit 1
}

mode="${1:-}"
case "$mode" in
  probe|probe-gpu) [[ $# == 1 ]] || usage ;;
  build) [[ $# == 2 && -d "$2" ]] || usage ;;
  *) usage ;;
esac

for dependency in cmake ninja xcodebuild python3 curl unzip shasum tar file; do
  command -v "$dependency" >/dev/null || {
    printf 'Missing dependency: %s\n' "$dependency" >&2
    exit 1
  }
done

if [[ "$mode" != build ]]; then
  project=testgame
  workspace="$output/probe"
  assets="$workspace/assets"
  python3 "$root/Tools/make_test_xex.py" "$assets"
else
  project=ownedtitle
  assets="$(cd "$2" && pwd)"
  identity="$(printf '%s' "$assets" | shasum -a 256 | cut -c1-16)"
  workspace="$output/title-$identity"
fi

[[ -f "$assets/default.xex" ]] || {
  printf '%s\n' "The extracted folder must contain default.xex." >&2
  exit 1
}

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

if [[ ! -x "$sdk/bin/rexglue" ]]; then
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

rexglue="$sdk/bin/rexglue"
mkdir -p "$workspace"
if [[ ! -f "$workspace/CMakeLists.txt" ]]; then
  "$rexglue" init --project-name "$project" --xex-path "$assets/default.xex" \
    --game-root "$assets" --project-root "$workspace" --scan-dll
fi

sed "s/@PROJECT@/$project/g" "$root/Mac/main.cpp.in" > "$workspace/src/main.cpp"

(
  cd "$workspace"
  cmake --preset mac-arm64 "-DCMAKE_PREFIX_PATH=$sdk"
  cmake --build --preset mac-arm64-release --parallel "${MAC_BUILD_JOBS:-4}"
)

binary="$workspace/out/build/mac-arm64/Release/$project"
file "$binary"
runtime="$(dirname "$binary")"
cp "$sdk/lib/libMoltenVK.dylib" "$runtime/vulkan/lib/libMoltenVK.dylib"
graphics=(--gpu.driver=vulkan --gpu.vulkan.require_geometry_shader=false
  --gpu.vulkan.require_fill_mode_non_solid=false)
if [[ "$mode" == probe-gpu ]]; then
  "$binary" --title.game_root="$assets" "${graphics[@]}" --apu.driver=none \
    --ui.driver=none --kernel.headless=true
elif [[ "$mode" == probe ]]; then
  "$binary" --title.game_root="$assets" --gpu.driver=none --apu.driver=none \
    --ui.driver=none --kernel.headless=true
else
  printf 'Built executable: %s\n' "$binary"
  printf 'Launch with:'
  printf ' %q' "$binary" "--title.game_root=$assets" "${graphics[@]}"
  printf '\n'
fi
