#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SOURCE_DIR=${1:-$SCRIPT_DIR}
OUTPUT_DIR=${OUTPUT_DIR:-$SCRIPT_DIR/dist}
BUILD_MODE=${BUILD_MODE:-release}
ABI=arm64-v8a
DEFAULT_CONFIG_FILE="$SOURCE_DIR/../assets/default-config.yaml"

cleanup_build_files() {
  rm -rf \
    "$SOURCE_DIR/build" \
    "$SOURCE_DIR/.dart_tool" \
    "$SOURCE_DIR/.pub" \
    "$SOURCE_DIR/android/.gradle" \
    "$SOURCE_DIR/android/.kotlin"
  rm -f \
    "$SOURCE_DIR/android/app/src/main/jniLibs/$ABI/libmclash.so" \
    "$SOURCE_DIR/android/app/src/main/jniLibs/$ABI/libhev-socks5-tunnel.so" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geosite-ai.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geosite-youtube.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geosite-telegram.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geoip-telegram.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geosite-google.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geosite-cn.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geosite-non-cn.mrs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset/geoip-cn.mrs"
  rmdir \
    "$SOURCE_DIR/android/app/src/main/jniLibs/$ABI" \
    "$SOURCE_DIR/android/app/src/main/jniLibs" \
    "$SOURCE_DIR/android/app/src/main/assets/ruleset" \
    2>/dev/null || true
}
trap cleanup_build_files EXIT

case "$BUILD_MODE" in
  debug|release) ;;
  *) echo "BUILD_MODE 只能是 debug 或 release" >&2; exit 1 ;;
esac

for command_name in flutter dart unzip sha256sum python3; do
  command -v "$command_name" >/dev/null 2>&1 || {
    echo "缺少必需命令：$command_name" >&2
    exit 1
  }
done

[ -f "$SOURCE_DIR/pubspec.yaml" ] || {
  echo "源码目录无效：$SOURCE_DIR" >&2
  exit 1
}

required_runtime_files=(
  "android/app/src/main/jniLibs/$ABI/libmclash.so"
  "android/app/src/main/jniLibs/$ABI/libhev-socks5-tunnel.so"
  "android/app/src/main/assets/ruleset/geosite-ai.mrs"
  "android/app/src/main/assets/ruleset/geosite-youtube.mrs"
  "android/app/src/main/assets/ruleset/geosite-telegram.mrs"
  "android/app/src/main/assets/ruleset/geoip-telegram.mrs"
  "android/app/src/main/assets/ruleset/geosite-google.mrs"
  "android/app/src/main/assets/ruleset/geosite-cn.mrs"
  "android/app/src/main/assets/ruleset/geosite-non-cn.mrs"
  "android/app/src/main/assets/ruleset/geoip-cn.mrs"
)
for required_file in "${required_runtime_files[@]}"; do
  [ -s "$SOURCE_DIR/$required_file" ] || {
    echo "缺少 Android 运行资源：$SOURCE_DIR/$required_file" >&2
    exit 1
  }
done
[ -s "$DEFAULT_CONFIG_FILE" ] || {
  echo "缺少内置默认 Mihomo 配置：$DEFAULT_CONFIG_FILE" >&2
  exit 1
}
[ "$(wc -c < "$DEFAULT_CONFIG_FILE")" -le 8388608 ] || {
  echo "内置默认 Mihomo 配置超过 8 MB" >&2
  exit 1
}
grep -Eq '^[[:space:]]*(proxies|proxy-providers|proxy-groups|rules|mixed-port|port|socks-port|redir-port|tproxy-port)[[:space:]]*:' \
  "$DEFAULT_CONFIG_FILE" || {
  echo "内置文件不是 Mihomo/Clash YAML 配置" >&2
  exit 1
}

mkdir -p "$OUTPUT_DIR"
cd "$SOURCE_DIR"
flutter pub get
# Local checkouts run the private tests by default; public source builds
# explicitly perform static checks without requiring unpublished test files.
RUN_TESTS=${RUN_TESTS:-auto}
if [[ "$RUN_TESTS" == auto ]]; then
  if [[ -f ../tools/run-tests.py && -d ../tests/android/flutter && -d ../tests/android/kotlin ]]; then
    RUN_TESTS=1
  else
    RUN_TESTS=0
  fi
fi
case "$RUN_TESTS" in
  1)
    [[ -f ../tools/run-tests.py && -d ../tests/android/flutter && -d ../tests/android/kotlin ]] || {
      echo "RUN_TESTS=1 requires the local private Android tests" >&2; exit 1;
    }
    python3 ../tools/run-tests.py android-flutter --no-pub
    (cd android && ./gradlew :app:testDebugUnitTest --console=plain)
    ;;
  0)
    dart format --output=none --set-exit-if-changed lib
    flutter analyze
    ;;
  *) echo "RUN_TESTS must be 0, 1 or auto" >&2; exit 1 ;;
esac
flutter build apk "--$BUILD_MODE" --target-platform android-arm64

APK="$SOURCE_DIR/build/app/outputs/flutter-apk/app-$BUILD_MODE.apk"
[ -f "$APK" ] || { echo "Android APK 未生成" >&2; exit 1; }
unzip -t "$APK" >/dev/null

DEST="$OUTPUT_DIR/Mclash-android-$ABI-$BUILD_MODE.apk"
cp "$APK" "$DEST"
DEST_NAME=$(basename "$DEST")
SUMS_FILE="$OUTPUT_DIR/SHA256SUMS.txt"
SUMS_TMP="$SUMS_FILE.tmp.$$"
(
  cd "$OUTPUT_DIR"
  if [ -f SHA256SUMS.txt ]; then
    awk -v target="$DEST_NAME" 'NF >= 2 { name = $0; sub(/^[0-9a-fA-F]{64}[ \t]+\*?/, "", name); if (name != target) print }' SHA256SUMS.txt
  fi
  sha256sum -- "$DEST_NAME"
) | LC_ALL=C sort -k2 > "$SUMS_TMP"
mv "$SUMS_TMP" "$SUMS_FILE"
echo "构建完成：$DEST"
echo "校验文件：$SUMS_FILE"
