#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output="$root/build/macos/package"

usage() {
  printf '%s\n' "Usage: $0 [probe | /path/to/built/executable]" >&2
  exit 2
}

[[ $# -le 1 ]] || usage
case "${1:-probe}" in
  probe) binary="$root/build/macos/probe/out/build/mac-arm64/Release/testgame" ;;
  -*) usage ;;
  *) binary="$1" ;;
esac

[[ -f "$binary" && -x "$binary" ]] || {
  printf 'No built executable at %s. Run ./Mac/build.sh first.\n' "$binary" >&2
  exit 1
}
file "$binary" | grep -q 'Mach-O 64-bit executable arm64' || {
  printf '%s is not an arm64 Mach-O executable.\n' "$binary" >&2
  exit 1
}

runtime="$(cd "$(dirname "$binary")" && pwd)"
name="$(basename "$binary")"
vulkan="$runtime/vulkan/lib"
for required in "$vulkan/libvulkan.1.dylib" "$vulkan/libMoltenVK.dylib"; do
  [[ -f "$required" ]] || {
    printf 'Missing %s. Run ./Mac/build.sh first.\n' "$required" >&2
    exit 1
  }
done
file -L "$vulkan/libMoltenVK.dylib" | grep -q 'dynamically linked shared library' || {
  printf '%s is not a dynamic library.\n' "$vulkan/libMoltenVK.dylib" >&2
  exit 1
}

app="$output/$name.app"
contents="$app/Contents"
frameworks="$contents/Frameworks"
loader="$contents/lib"
icd="$contents/Resources/vulkan/icd.d"
rm -rf "$app"
mkdir -p "$contents/MacOS" "$frameworks" "$loader" "$icd"

cp "$binary" "$contents/MacOS/$name"
cp "$runtime"/lib*.dylib "$frameworks/"
cp "$vulkan/libMoltenVK.dylib" "$frameworks/"
cp "$vulkan/libvulkan.1.dylib" "$loader/"
libraries=("$frameworks"/*.dylib "$loader/libvulkan.1.dylib")
chmod u+w "${libraries[@]}" "$contents/MacOS/$name"
for library in "${libraries[@]}"; do
  [[ "$(lipo -archs "$library")" == arm64 ]] || lipo -thin arm64 "$library" -output "$library"
done

edit() {
  install_name_tool "$@" 2>&1 | { grep -v 'will invalidate the code signature' || true; } >&2
}

cat > "$icd/MoltenVK_icd.json" <<'JSON'
{
    "file_format_version": "1.0.0",
    "ICD": {
        "library_path": "../../../Frameworks/libMoltenVK.dylib",
        "api_version": "1.4.0",
        "is_portability_driver": true
    }
}
JSON

identifier="$(printf '%s' "$name" | tr -c 'A-Za-z0-9.\n-' '-')"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$name</string>
  <key>CFBundleIdentifier</key>
  <string>local.rexglue.$identifier</string>
  <key>CFBundleName</key>
  <string>$name</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.13.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.3</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

rpaths() {
  otool -l "$1" | awk '$1 == "cmd" && $2 == "LC_RPATH" { getline; getline; print $2 }'
}

for path in $(rpaths "$contents/MacOS/$name"); do
  edit -delete_rpath "$path" "$contents/MacOS/$name"
done
edit -add_rpath @executable_path/../Frameworks "$contents/MacOS/$name"

for library in "${libraries[@]}"; do
  edit -id "@rpath/$(basename "$library")" "$library"
  for path in $(rpaths "$library"); do
    [[ "$path" == @loader_path ]] || edit -delete_rpath "$path" "$library"
  done
  rpaths "$library" | grep -qx @loader_path || edit -add_rpath @loader_path "$library"
done

dependencies() {
  otool -l "$1" | awk '$1 == "cmd" && $2 ~ /^LC_(LOAD|LOAD_WEAK|REEXPORT|LAZY_LOAD)_DYLIB$/ { getline; getline; print $2 }'
}

references="$(for image in "$contents/MacOS/$name" "${libraries[@]}"; do
  dependencies "$image"
done | sort -u)"
foreign="$(grep -v -E '^(@rpath/|/usr/lib/|/System/Library/)' <<<"$references" || true)"
[[ -z "$foreign" ]] || {
  printf 'Unresolved library references:\n%s\n' "$foreign" >&2
  exit 1
}
while read -r reference; do
  [[ -f "$frameworks/${reference#@rpath/}" ]] || {
    printf 'Missing bundled library for %s\n' "$reference" >&2
    exit 1
  }
done < <(grep '^@rpath/' <<<"$references" || true)

for library in "${libraries[@]}"; do
  codesign --force --sign - --timestamp=none "$library"
done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"

printf 'Packaged app: %s\n' "$app"
printf 'Headless check:'
printf ' %q' "$contents/MacOS/$name" "--title.game_root=/path/to/extracted-title-folder" \
  --gpu.driver=vulkan --gpu.vulkan.require_geometry_shader=false \
  --gpu.vulkan.require_fill_mode_non_solid=false --apu.driver=none --ui.driver=none \
  --kernel.headless=true
printf '\n'
