#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
assets="$root/build/macos/probe/assets"
output="$root/build/macos/graphics-probe"

usage() {
  printf '%s\n' "Usage: $0 [probe | package | /path/to/built/testgame]" >&2
  exit 2
}

[[ $# -le 1 ]] || usage
case "${1:-probe}" in
  probe) binary="$root/build/macos/probe/out/build/mac-arm64/Release/testgame" ;;
  package) binary="$root/build/macos/package/testgame.app/Contents/MacOS/testgame" ;;
  -*) usage ;;
  *) binary="$1" ;;
esac

[[ -x "$binary" ]] || {
  printf 'No executable at %s. Run ./Mac/build.sh probe-gpu (and ./Mac/package.sh for package).\n' \
    "$binary" >&2
  exit 1
}
[[ -f "$assets/default.xex" ]] || {
  printf 'No synthetic program at %s. Run ./Mac/build.sh probe-gpu first.\n' "$assets" >&2
  exit 1
}

rm -rf "$output"
mkdir -p "$output/app-root" "$output/work"
cd "$output/work"

headless=(--title.game_root="$assets" --app.root="$output/app-root" --apu.driver=none
  --ui.driver=none --kernel.headless=true)
vulkan=(--gpu.driver=vulkan --gpu.vulkan.require_geometry_shader=false
  --gpu.vulkan.require_fill_mode_non_solid=false)
pattern='Graphics driver|resolution_scale|draw resolution scale|resolution scaling|video_mode|Loaded Vulkan runtime|with driver|VK_EXT_metal_objects|Descriptor sets binding|Title exited'
failures=0

run() {
  local label="$1"
  shift
  local log="$output/$label.log"
  local status=0
  "$binary" "$@" >"$log" 2>&1 || status=$?
  printf '== %s (exit %s)\n' "$label" "$status"
  grep -E "$pattern" "$log" | grep -v -E '^(Setting |\[mvk-info\])' |
    sed -E -e 's/^[0-9-]+ [0-9:.]+ [A-Z] +[a-z]+ +t[0-9]+ //' -e 's/^Vulkan Info \(.*\): +//' \
      -e 's/ \(object 0: .*\)$//' -e 's/^[[:space:]]+//' | sort -u || true
  if [[ "$status" != 0 ]] || ! grep -q '^Title exited: normal_exit$' "$log"; then
    failures=$((failures + 1))
  fi
}

run cpu --gpu.driver=none "${headless[@]}"
for scale in 1 2 3 4 5 6 7 8; do
  run "vulkan-scale-$scale" "${vulkan[@]}" "${headless[@]}" \
    --gpu.resolution_scale_x="$scale" --gpu.resolution_scale_y="$scale"
done
run vulkan-scale-2x1 "${vulkan[@]}" "${headless[@]}" \
  --gpu.resolution_scale_x=2 --gpu.resolution_scale_y=1
run vulkan-scale-0 "${vulkan[@]}" "${headless[@]}" \
  --gpu.resolution_scale_x=0 --gpu.resolution_scale_y=0
run vulkan-scale-9 "${vulkan[@]}" "${headless[@]}" \
  --gpu.resolution_scale_x=9 --gpu.resolution_scale_y=9
run vulkan-video-2160p "${vulkan[@]}" "${headless[@]}" \
  --ui.video_mode_width=3840 --ui.video_mode_height=2160
run vulkan-video-4096 "${vulkan[@]}" "${headless[@]}" --ui.video_mode_width=4096
MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS=0 run vulkan-mvk-no-argument-buffers "${vulkan[@]}" \
  "${headless[@]}"
run vulkan-settings "${vulkan[@]}" "${headless[@]}" --graphics-settings
grep '^Setting ' "$output/vulkan-settings.log" >"$output/settings.txt" || true

printf 'Settings: %s (%s lines)\n' "$output/settings.txt" "$(wc -l <"$output/settings.txt" | tr -d ' ')"
printf 'Logs: %s\n' "$output"
[[ "$failures" == 0 ]] || {
  printf '%s runs did not end with Title exited: normal_exit\n' "$failures" >&2
  exit 1
}
