#!/usr/bin/env bash
# Local firmware build for Linux, equivalent to tools/build-firmware-local.ps1
# and the CI compile step in .github/workflows/firmware.yml.
#
# Usage: tools/build-firmware-local.sh --profile <name> [--define NAME[=VALUE]]...
#          [--output-dir DIR] [--build-path DIR] [--skip-tests] [--clean] [--fast]
#          [--optimize FLAGS]
#
# --optimize replaces the core's -Os for the sketch and its libraries (not the
# prebuilt ESP-IDF). -O2 measured 10-20 % faster Assist screen frames on the
# 7B for 720 KB more flash (docs-dev/assist-screens.md); it is not the
# default and the Tab5 has no room for it. Use its own --build-path.
#
# Requires arduino-cli with arduino-esp32 4.0.0 (ESP-IDF 6.1) in its own data
# folder, like tools/build-firmware-local.ps1, so the 3.3.7 installation in
# ~/.arduino15 stays untouched for older branches. Install it once:
#   export ARDUINO_DIRECTORIES_DATA=~/Arduino/esp32-core-4.0.0
#   export ARDUINO_BOARD_MANAGER_ADDITIONAL_URLS=https://espressif.github.io/arduino-esp32/package_esp32_index.json
#   arduino-cli core update-index && arduino-cli core install esp32:esp32@4.0.0
# The other libraries pinned in sketch.yaml come from ~/Arduino/libraries;
# LVGL 9.6.0 too. M5GFX 0.2.27 and M5Unified 0.2.20 live in
# ~/Arduino/m5gfx-0.2.27/M5GFX and ~/Arduino/m5unified-0.2.20/M5Unified
# (`arduino-cli lib download`, unzipped and renamed to the library name).
set -euo pipefail

core_version="4.0.0"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
arduino_cli="${ARDUINO_CLI:-$(command -v arduino-cli || echo "$HOME/.local/bin/arduino-cli")}"
arduino_data="${HOMETILES_ARDUINO_DATA:-$HOME/Arduino/esp32-core-$core_version}"
export ARDUINO_DIRECTORIES_DATA="$arduino_data"
arduino_esp32="$arduino_data/packages/esp32"
libraries="$HOME/Arduino/libraries"
m5gfx_library="$HOME/Arduino/m5gfx-0.2.27/M5GFX"
m5unified_library="$HOME/Arduino/m5unified-0.2.20/M5Unified"
# GFX Library for Arduino 1.6.5 needs upstream's ESP-IDF 6 changes; the build
# uses a copy made from the sketchbook one (tools/arduino-gfx-1.6.5-idf6).
gfx_library="$HOME/Arduino/gfx-1.6.5-idf6/GFX_Library_for_Arduino"

profile=""
output_dir=""
build_path=""
skip_tests=0
clean=0
fast=0
optimize=""
extra_defines=()

while [ $# -gt 0 ]; do
  case "$1" in
    --profile) profile="${2,,}"; shift 2 ;;
    --define) extra_defines+=("$2"); shift 2 ;;
    --output-dir) output_dir="$2"; shift 2 ;;
    --build-path) build_path="$2"; shift 2 ;;
    --skip-tests) skip_tests=1; shift ;;
    --clean) clean=1; shift ;;
    --fast) fast=1; shift ;;
    --optimize) optimize="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$profile" ] || { echo "Missing --profile" >&2; exit 2; }
[ -x "$arduino_cli" ] || { echo "Arduino CLI was not found: $arduino_cli" >&2; exit 1; }
grep -qx "version=9.6.0" "$libraries/lvgl/library.properties" ||
  { echo "LVGL 9.6.0 was not found in $libraries/lvgl" >&2; exit 1; }
[ -f "$arduino_esp32/hardware/esp32/$core_version/platform.txt" ] ||
  { echo "arduino-esp32 $core_version was not found in $arduino_data (see the install note above)." >&2; exit 1; }
for pinned in "$m5gfx_library:0.2.27" "$m5unified_library:0.2.20"; do
  grep -qx "version=${pinned##*:}" "${pinned%:*}/library.properties" 2>/dev/null ||
    { echo "$(basename "${pinned%:*}") ${pinned##*:} was not found: ${pinned%:*}" >&2; exit 1; }
done

# CI pins Node 24. Newer Node releases ship a zlib whose gzip output differs,
# which makes the generated WebUI asset check fail. HOMETILES_NODE_DIR (default
# ~/.local/node24/bin) is preferred when it exists.
node_dir="${HOMETILES_NODE_DIR:-$HOME/.local/node24/bin}"
[ ! -x "$node_dir/node" ] || export PATH="$node_dir:$PATH"
node_major="$(node -p 'process.versions.node.split(".")[0]')"
[ "$node_major" = "24" ] ||
  { echo "Node 24 is required (found $(node --version)); set HOMETILES_NODE_DIR." >&2; exit 1; }

# The LVGL host tests use the same LVGL 9.6.0 library as the firmware.
export LVGL_INCLUDE="${LVGL_INCLUDE:-$libraries/lvgl}"
# The Admin DOM tests need Chrome; a Chrome for Testing headless shell in
# ~/.local/chrome (npx @puppeteer/browsers install chrome-headless-shell@stable
# --path ~/.local/chrome) is used when CHROME_PATH is unset.
if [ -z "${CHROME_PATH:-}" ]; then
  chrome_shell="$(find "$HOME/.local/chrome" -type f -name chrome-headless-shell -perm -u+x 2>/dev/null | sort | tail -1)"
  [ -z "$chrome_shell" ] || export CHROME_PATH="$chrome_shell"
fi

cd "$repo_root"
sketch_profiles="$repo_root/sketch.yaml"
hidden_sketch_profiles="$repo_root/sketch.yaml.hometiles-local-build"
[ ! -e "$hidden_sketch_profiles" ] ||
  { echo "Temporary profile file already exists: $hidden_sketch_profiles" >&2; exit 1; }

profile_json="$(node tools/device-catalog.js --profile "$profile")"
field() { node -e 'const p=JSON.parse(process.argv[1]); process.stdout.write(String(p[process.argv[2]] ?? ""))' "$profile_json" "$1"; }
define="$(field define)"
chip_family="$(field chipFamily)"
rx_variant="$(field rxVariant)"
elf_flags="$(field elfFlags)"

node tools/generate-device-profiles.mjs --check
node tools/generate-web-assets.mjs --check
node tools/arduino-gfx-idf6.mjs --library "$gfx_library" --from "$libraries/GFX_Library_for_Arduino"
# arduino-esp32 4.0.0 takes one interrupt per USB poll of an open serial
# monitor; tools/arduino-core-hwcdc.mjs leaves a patched core untouched.
node tools/arduino-core-hwcdc.mjs --core "$arduino_esp32/hardware/esp32/$core_version"
if [ "$skip_tests" -eq 0 ]; then
  node tools/run-tests.mjs
fi

if [ -z "$build_path" ]; then
  suffix=""
  if [ ${#extra_defines[@]} -gt 0 ]; then
    suffix="-$(printf '%s\n' "${extra_defines[@]}" | sort | paste -sd, - | tr -d '\n' | sha256sum | cut -c1-8)"
  fi
  # Own caches for the 4.0 toolchain: the 3.3.7 ones stay warm.
  build_path="$HOME/.cache/arduino/sketches/hometiles-idf6-$profile$suffix"
fi
mkdir -p "$build_path"
echo "Build cache: $build_path"

fqbn="$(awk -v wanted="$profile" '
  /^  [^[:space:]][^:]*:$/ { name=$1; sub(/:$/, "", name); in_profile=(name == wanted); next }
  in_profile && /^    fqbn:/ { sub(/^    fqbn:[[:space:]]*/, ""); print; exit }
' sketch.yaml)"
[ -n "$fqbn" ] || { echo "FQBN for profile '$profile' was not found in sketch.yaml." >&2; exit 1; }

output_dir="${output_dir:-build/local-safe-$profile}"
case "$output_dir" in /*) ;; *) output_dir="$repo_root/$output_dir" ;; esac
mkdir -p "$output_dir"

# Replace archive members with the repository objects. Archives that already
# hold identical members stay untouched so compiler caches remain valid.
patch_archive() {
  local archive="$1"; shift
  local ar_bin="$1"; shift
  [ -f "$archive" ] || { echo "Archive not found: $archive" >&2; exit 1; }
  [ -f "$archive.hometiles-unpatched-backup" ] || cp "$archive" "$archive.hometiles-unpatched-backup"
  local work_dir
  work_dir="$(mktemp -d)"
  local object name changed=0
  for object in "$@"; do
    [ -f "$object" ] || { echo "Patch object not found: $object" >&2; exit 1; }
    name="$(basename "$object")"
    if ! (cd "$work_dir" && rm -f "$name" && "$ar_bin" x "$archive" "$name" 2>/dev/null && cmp -s "$name" "$object"); then
      cp "$object" "$work_dir/$name"
      "$ar_bin" rs "$archive" "$work_dir/$name"
      (cd "$work_dir" && rm "$name" && "$ar_bin" x "$archive" "$name" && cmp "$name" "$object")
      changed=1
    fi
  done
  rm -rf "$work_dir"
  if [ "$changed" -eq 1 ]; then echo "Patched $archive"; else echo "Already patched: $archive"; fi
}

native_wifi=0
[ "$chip_family" != "ESP32-S3" ] && [ "$chip_family" != "ESP32-S31" ] || native_wifi=1
silicon_variant="$(field siliconVariant)"
if [ "$native_wifi" -eq 0 ]; then
  [ "$rx_variant" != "repo-short-tail" ] ||
    { echo "The short-tail RX experiment is not available for arduino-esp32 $core_version." >&2; exit 1; }
  ar_bin="$(find "$arduino_esp32/tools" -type f -path '*/bin/riscv32-esp-elf-ar' -print -quit)"
  [ -x "$ar_bin" ] || { echo "riscv32-esp-elf-ar was not found" >&2; exit 1; }
  # ESP-Hosted 2.13.1 plus the HomeTiles RX and RPC rules:
  # tools/esp-hosted-4.0.0-fixes/README.md.
  hosted_fix="$repo_root/tools/esp-hosted-4.0.0-fixes"
  # A running camera stream survives flash writes:
  # tools/esp-idf-4.0.0-p4-camera-cache-safe/README.md.
  camera_safe="$repo_root/tools/esp-idf-4.0.0-p4-camera-cache-safe"
  for variant in esp32p4-libs esp32p4_es-libs; do
    lib_dir="$arduino_esp32/tools/$variant/$core_version/lib"
    objects=("$hosted_fix/$variant"/*.obj)
    [ "${#objects[@]}" -eq 5 ] || { echo "Expected five ESP-Hosted objects in $hosted_fix/$variant" >&2; exit 1; }
    if [ "$variant" = "esp32p4_es-libs" ]; then
      port_sdio_variant="stock"
      [ "$rx_variant" != "repo-guition-jc8012-rx-single-block" ] || port_sdio_variant="guition-jc8012-rx-single-block"
      objects+=("$hosted_fix/$port_sdio_variant/$variant/port_esp_hosted_host_sdio.c.obj")
    fi
    patch_archive "$lib_dir/libespressif__esp_hosted.a" "$ar_bin" "${objects[@]}"
    for pair in dw_gdma.c.obj:libesp_driver_dma.a esp_cam_ctlr_csi.c.obj:libesp_driver_cam.a; do
      patch_archive "$lib_dir/${pair##*:}" "$ar_bin" "$camera_safe/$variant/${pair%%:*}"
    done
  done
fi

# arduino-cli requires the sketch folder name to match HomeTiles.ino and
# resolves symlinks. A checkout in another folder (for example a git worktree)
# compiles from a HomeTiles mirror beside the build cache (arduino-cli owns
# the build folder itself); rsync keeps mtimes so incremental builds stay
# incremental.
sketch_dir="$repo_root"
if [ "$(basename "$repo_root")" != "HomeTiles" ]; then
  sketch_dir="$build_path.src/HomeTiles"
  [ ! -L "$sketch_dir" ] || rm "$sketch_dir"
  mkdir -p "$sketch_dir"
  rsync -a --delete --exclude=/.git --exclude=/build --exclude=/node_modules \
    --exclude=/sketch.yaml --exclude=/sketch.yaml.hometiles-local-build \
    "$repo_root/" "$sketch_dir/"
fi

common_flags="-DLV_CONF_INCLUDE_SIMPLE -I$sketch_dir -I$libraries"
# arduino-esp32 4.0 no longer ships TensorFlow Lite Micro (the P4 wake word):
# tools/esp-tflite-micro-4.0.0/README.md, one library per P4 silicon variant.
extra_libs=""
if [ "$chip_family" = "ESP32-P4" ]; then
  tflm_root="$repo_root/tools/esp-tflite-micro-4.0.0"
  tflm_variant="esp32p4"
  [ "$silicon_variant" != "pre_v3" ] || tflm_variant="esp32p4_es"
  [ -f "$tflm_root/lib/$tflm_variant/libhometiles_tflm.a" ] ||
    { echo "TensorFlow Lite Micro library missing: $tflm_root/lib/$tflm_variant" >&2; exit 1; }
  common_flags+=" -I$tflm_root/include"
  extra_libs="-L$tflm_root/lib/$tflm_variant -lhometiles_tflm"
fi
if [ "$chip_family" = "ESP32-S3" ]; then
  # LVGL's per-object draw code runs from internal RAM (tools/s3-lvgl-iram);
  # the camera's JPEG decoder takes its memory from PSRAM first.
  elf_flags="$elf_flags -Wl,-T,$repo_root/tools/s3-lvgl-iram/lvgl-iram.ld"
  for jpeg_alloc in jpeg_calloc jpeg_calloc_inner jpeg_calloc_align jpeg_calloc_align_inner; do
    elf_flags="$elf_flags -Wl,--wrap=$jpeg_alloc"
  done
elif [ "$native_wifi" -eq 0 ]; then
  # Every ESP32-P4: the Wi-Fi start guard (issue #181) and LVGL's text and
  # pixel fill code in internal RAM (tools/p4-lvgl-iram); revision 3 names
  # its RAM region differently.
  iram_script="lvgl-iram-rev3.ld"
  [ "$silicon_variant" != "pre_v3" ] || iram_script="lvgl-iram.ld"
  elf_flags="$elf_flags -Wl,--wrap=esp_netif_action_connected -Wl,-T,$repo_root/tools/p4-lvgl-iram/$iram_script"
fi
elf_flags="${elf_flags# }"
extra_define_flags=""
for d in "${extra_defines[@]}"; do
  [[ "$d" =~ ^[A-Za-z_][A-Za-z0-9_]*(=.*)?$ ]] || { echo "Invalid extra compiler define: $d" >&2; exit 1; }
  extra_define_flags+=" -D$d"
done
cpp_flags="-DHOMETILES_CI_TARGET -D$define$extra_define_flags $common_flags"

# HomeTiles never throws or catches; repeat the platform.txt line and append
# -fno-exceptions after the SDK flag file. A new core must update both lines.
platform_cpp_flags='-MMD -c "@{compiler.sdk.path}/flags/cpp_flags" {compiler.warning_flags} {compiler.optimization_flags} {compiler.common_werror_flags}'
grep -Fqx "compiler.cpp.flags=$platform_cpp_flags" "$arduino_esp32/hardware/esp32/$core_version/platform.txt" ||
  { echo "compiler.cpp.flags in platform.txt changed; update the -fno-exceptions override." >&2; exit 1; }

build_args=(
  --fqbn "$fqbn"
  --build-path "$build_path"
  --build-property "compiler.c.extra_flags=$cpp_flags"
  --build-property "compiler.cpp.extra_flags=$cpp_flags"
  --build-property "compiler.cpp.flags=$platform_cpp_flags -fno-exceptions"
  --build-property "compiler.c.elf.extra_flags=$elf_flags"
  --build-property "build.extra_libs=$extra_libs"
  --library "$libraries/lvgl"
  --library "$m5gfx_library"
  --library "$m5unified_library"
  --library "$gfx_library"
)
# arduino-esp32 4.0.0 offers no flash size menu for the ESP32-S31.
[ "$chip_family" != "ESP32-S31" ] || build_args+=(--build-property "build.flash_size=16MB")
if [ -n "$optimize" ]; then
  [[ "$optimize" =~ ^-O[0-3sz]$ ]] || { echo "Invalid --optimize (use -O0..-O3, -Os, -Oz): $optimize" >&2; exit 1; }
  build_args+=(--build-property "compiler.optimization_flags=$optimize")
fi

# arduino-cli reinstalls sketch.yaml profile dependencies (and the stock
# ESP-Hosted archive) when it sees the profile file, so hide it while compiling.
mv "$sketch_profiles" "$hidden_sketch_profiles"
trap '[ -f "$hidden_sketch_profiles" ] && mv "$hidden_sketch_profiles" "$sketch_profiles"' EXIT

fast_done=0
if [ "$fast" -eq 1 ] && [ "$clean" -eq 0 ]; then
  props_file="$build_path/hometiles-fast-props.txt"
  props_key_file="$build_path/hometiles-fast-props.key"
  props_key="$(printf '%s|' "${build_args[@]}")"
  if [ ! -f "$props_file" ] || [ "$(cat "$props_key_file" 2>/dev/null)" != "$props_key" ]; then
    "$arduino_cli" compile "${build_args[@]}" --show-properties=expanded "$sketch_dir" > "$props_file"
    printf '%s' "$props_key" > "$props_key_file"
  fi
  set +e
  node tools/fast-build.mjs --build-path "$build_path" --repo "$sketch_dir" --props "$props_file" \
    --output-dir "$output_dir" --expect-flags "$cpp_flags -fno-exceptions" --fqbn "$fqbn"
  status=$?
  set -e
  if [ $status -eq 0 ]; then fast_done=1
  elif [ $status -eq 3 ]; then echo "Falling back to the full arduino-cli build."
  else echo "Fast build failed for profile '$profile'." >&2; exit 1; fi
fi
if [ "$fast_done" -eq 0 ]; then
  clean_args=()
  [ "$clean" -eq 0 ] || clean_args+=(--clean)
  "$arduino_cli" compile "${clean_args[@]}" "${build_args[@]}" --export-binaries --output-dir "$output_dir" "$sketch_dir"
fi

mv "$hidden_sketch_profiles" "$sketch_profiles"
trap - EXIT

firmware_bin="$output_dir/HomeTiles.ino.bin"
[ -f "$firmware_bin" ] || { echo "Firmware binary was not created: $firmware_bin" >&2; exit 1; }
firmware_bytes="$(stat -c %s "$firmware_bin")"
ota_slot_bytes=$((0x680000))
[ "$firmware_bytes" -le "$ota_slot_bytes" ] ||
  { echo "Firmware is $firmware_bytes bytes, larger than the $ota_slot_bytes-byte OTA slot." >&2; exit 1; }

if [ "$native_wifi" -eq 0 ]; then
  for fatal_assert in copy_buff pkt_rxbuff; do
    ! grep -a -q "$fatal_assert" "$firmware_bin" ||
      { echo "Stock ESP-Hosted assert '$fatal_assert' found in $firmware_bin" >&2; exit 1; }
  done
  for marker in \
    "HomeTiles SDIO RX on ESP-Hosted 2.13.1 (raw PKT_LEN check and pending drain upstream)" \
    "HomeTiles SDIO RX parks reads for the drain task and skips empty windows (ESP-Hosted 3.x)" \
    "HomeTiles SDIO RX follows 4-byte frame padding (co-processor firmware 3.x)" \
    "HomeTiles RPC %s: no answer from the co-processor, nothing copied" \
    "HomeTiles RPC sync serialization active" \
    "ESP-Hosted host %lu.%lu.%lu, C6 firmware"; do
    grep -a -F -q "$marker" "$firmware_bin" || { echo "ESP-Hosted marker missing: $marker" >&2; exit 1; }
  done
  firmware_map="$output_dir/HomeTiles.ino.map"
  ! grep -F -q "esp_cam_ctlr_csi.c.obj" "$firmware_map" ||
    grep -a -F -q "on_trans_finished callback not in IRAM" "$firmware_bin" ||
    { echo "Cache-safe P4 camera objects missing from $firmware_bin" >&2; exit 1; }
  grep -F -q ".iram0.hometiles_lvgl" "$firmware_map" ||
    { echo "LVGL RAM code section missing from $firmware_map" >&2; exit 1; }
  grep -F -q "__wrap_esp_netif_action_connected" "$firmware_map" ||
    { echo "Wi-Fi start guard wrapper missing from $firmware_map" >&2; exit 1; }
fi

echo "Firmware: $firmware_bin"
echo "Size: $firmware_bytes bytes"
echo "SHA256: $(sha256sum "$firmware_bin" | cut -d' ' -f1)"
