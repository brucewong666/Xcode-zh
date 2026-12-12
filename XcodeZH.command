#!/bin/bash
set -u

TOOL_VERSION="1.0.5-experimental"
TOOL_DIR="$(cd "$(dirname "$0")" && pwd)"
HELPER="$TOOL_DIR/xcodezh.py"
CATALOG="$TOOL_DIR/translations.json"
RUNTIME_SOURCE="$TOOL_DIR/RuntimeTranslator.m"
SWIFTUI_SOURCE="$TOOL_DIR/SwiftUITranslator.swift"
SWIFTUI_INTERPOSE_SOURCE="$TOOL_DIR/SwiftUIInterpose.c"
SWIFTUI_BRIDGE_HEADER="$TOOL_DIR/SwiftUIBridge.h"
SWIFTUI_PROBE_SOURCE="$TOOL_DIR/SwiftUIProbe.swift"
SAFE_ENTITLEMENTS="$TOOL_DIR/SafeEntitlements.plist"
LOG_ROOT="$HOME/Library/Logs/XcodeZH"
SUPPORT_ROOT="$HOME/Library/Application Support/XcodeZH"
mkdir -p "$LOG_ROOT" "$SUPPORT_ROOT"
LOG_FILE="$LOG_ROOT/tool-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

green='\033[0;32m'; yellow='\033[0;33m'; red='\033[0;31m'; reset='\033[0m'
ok() { printf "${green}✓${reset} %s\n" "$*"; }
warn() { printf "${yellow}!${reset} %s\n" "$*"; }
fail() { printf "${red}✗${reset} %s\n" "$*"; }
pause() { printf "\n按回车键继续…"; read -r _; }

VARIANT="beta"
SOURCE=""
TARGET=""
STATE_DIR=""
EXPERIMENTAL_CLEANUP_NEEDED=0
EXPERIMENTAL_PID=""

set_variant() {
  VARIANT="$1"
  case "$VARIANT" in
    beta)
      SOURCE="/Applications/Xcode-beta.app"
      TARGET="/Applications/Xcode-beta-ZH.app"
      ;;
    stable)
      SOURCE="/Applications/Xcode.app"
      TARGET="/Applications/Xcode-ZH.app"
      ;;
    *) fail "版本必须是 beta 或 stable"; return 1 ;;
  esac
  STATE_DIR="$SUPPORT_ROOT/$VARIANT"
  mkdir -p "$STATE_DIR"
}

choose_variant() {
  echo "1. Xcode Beta"
  echo "2. Xcode 正式版"
  printf "请选择版本 [1-2]："; read -r answer
  case "$answer" in 1) set_variant beta ;; 2) set_variant stable ;; *) fail "选择无效"; return 1 ;; esac
}

validate_tool() {
  [[ -f "$HELPER" && -f "$CATALOG" && -f "$RUNTIME_SOURCE" && \
     -f "$SWIFTUI_SOURCE" && -f "$SWIFTUI_INTERPOSE_SOURCE" && \
     -f "$SWIFTUI_BRIDGE_HEADER" && -f "$SWIFTUI_PROBE_SOURCE" && \
     -f "$SAFE_ENTITLEMENTS" ]] || {
    fail "工具文件不完整，请保留整个 XcodeZH 文件夹。"; return 1;
  }
  /usr/bin/python3 "$HELPER" validate --catalog "$CATALOG" >/dev/null
}

is_apfs() {
  local filesystem device
  device=$(/bin/df -P /Applications 2>/dev/null | /usr/bin/awk 'NR==2 {print $1}')
  [[ -n "$device" ]] || return 1
  filesystem=$(/usr/sbin/diskutil info -plist "$device" 2>/dev/null | \
    /usr/bin/plutil -extract FilesystemType raw -o - - 2>/dev/null || true)
  [[ "$filesystem" == "apfs" ]]
}

ensure_source() { [[ -d "$SOURCE/Contents/MacOS" ]] || { fail "未找到 $SOURCE"; return 1; }; }
ensure_target() { [[ -d "$TARGET/Contents/MacOS" ]] || { fail "未找到 ${TARGET}，请先创建副本。"; return 1; }; }
marker_path() { printf '%s' "$TARGET/Contents/Resources/.xcodezh-managed"; }

ensure_not_running() {
  if pgrep -f "$TARGET/Contents/MacOS/Xcode" >/dev/null 2>&1; then
    fail "请先完全退出 $TARGET"
    return 1
  fi
}

make_writable() {
  if [[ ! -w "$TARGET/Contents" ]]; then
    sudo chown -R "$(id -u):$(id -g)" "$TARGET"
  fi
  # Older tool runs may have created only this managed locale directory as
  # root even though the rest of the APFS clone belongs to the current user.
  local main_locale="$TARGET/Contents/Resources/zh-Hans.lproj"
  if [[ -d "$main_locale" && ! -w "$main_locale" ]]; then
    sudo chown -R "$(id -u):$(id -g)" "$main_locale"
  fi
}

sign_safe() {
  /usr/bin/python3 "$HELPER" set-mode --target "$TARGET" --mode safe >/dev/null 2>&1 || true
  /usr/bin/codesign --force --deep --sign - \
    --preserve-metadata=identifier,entitlements,requirements,flags,runtime "$TARGET" || return 1
  # A deep ad-hoc resign can preserve root entitlements from a previous failed
  # experiment. Re-sign the root explicitly with an empty entitlement set.
  /usr/bin/codesign --force --sign - --entitlements "$SAFE_ENTITLEMENTS" \
    --preserve-metadata=identifier,requirements,flags,runtime "$TARGET" || return 1
  /usr/bin/codesign --verify --deep --strict "$TARGET" || return 1
  verify_safe_signature_state
}

install_clone() {
  ensure_source || return 1
  [[ ! -e "$TARGET" ]] || { fail "$TARGET 已存在。"; return 1; }
  is_apfs || { fail "Applications 所在磁盘不是 APFS，拒绝普通全量复制。"; return 1; }
  local available
  available=$(df -k /Applications | awk 'NR==2 {print $4}')
  (( available >= 5 * 1024 * 1024 )) || { fail "可用空间不足5GB。"; return 1; }
  printf "将从 %s 创建 APFS 克隆 %s，继续？[y/N] " "$SOURCE" "$TARGET"
  read -r answer; [[ "$answer" =~ ^[Yy]$ ]] || { warn "已取消"; return 0; }
  if [[ -w /Applications ]]; then /bin/cp -cR "$SOURCE" "$TARGET"; else sudo /bin/cp -cR "$SOURCE" "$TARGET"; fi
  make_writable
  safe_localize
}

build_matches() {
  local source_build target_build
  source_build=$(/usr/bin/python3 "$HELPER" info --target "$SOURCE" | \
    /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["build"])')
  target_build=$(/usr/bin/python3 "$HELPER" info --target "$TARGET" | \
    /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["build"])')
  [[ "$source_build" == "$target_build" ]] || {
    fail "Build 不一致：原版 ${source_build}，副本 ${target_build}。请恢复干净克隆。"; return 1;
  }
}

safe_localize() {
  ensure_source && ensure_target && ensure_not_running && build_matches || return 1
  make_writable
  echo "正在恢复旧版本改过的规格并应用安全语言资源…"
  /usr/bin/python3 "$HELPER" safe --source "$SOURCE" --target "$TARGET" --catalog "$CATALOG" || {
    fail "安全语言资源应用失败，正在恢复可验证的安全签名。"
    sign_safe || warn "安全签名恢复失败，请先不要启动该副本。"
    return 1
  }
  sign_safe || { fail "签名验证失败，建议执行恢复干净克隆。"; return 1; }
  ok "安全资源汉化完成"
}

scan_readonly() {
  local app="$SOURCE"
  [[ -d "$TARGET" ]] && app="$TARGET"
  ensure_source || return 1
  echo "只读扫描：$app"
  /usr/bin/python3 "$HELPER" scan --target "$app" --catalog "$CATALOG"
}

compile_runtime() {
  local dylib="$STATE_DIR/libXcodeZH.dylib"
  local build_dir="$STATE_DIR/runtime-build"
  local objc_object="$build_dir/RuntimeTranslator.o"
  local interpose_object="$build_dir/SwiftUIInterpose.o"
  xcrun --find clang >/dev/null 2>&1 || { fail "缺少 Xcode Command Line Tools。"; return 1; }
  xcrun --find swiftc >/dev/null 2>&1 || { fail "缺少 Swift 编译器。"; return 1; }
  mkdir -p "$build_dir/module-cache"
  xcrun clang -arch arm64 -fobjc-arc -c "$RUNTIME_SOURCE" -o "$objc_object" || return 1
  xcrun clang -arch arm64 -c "$SWIFTUI_INTERPOSE_SOURCE" -o "$interpose_object" || return 1
  xcrun swiftc -module-cache-path "$build_dir/module-cache" -emit-library \
    -import-objc-header "$SWIFTUI_BRIDGE_HEADER" \
    "$SWIFTUI_SOURCE" "$objc_object" "$interpose_object" \
    -framework Cocoa -framework SwiftUI -o "$dylib" || return 1
  xcrun swiftc -module-cache-path "$build_dir/module-cache" \
    "$SWIFTUI_PROBE_SOURCE" -o "$STATE_DIR/swiftui-probe" || return 1
  /usr/bin/codesign --force --sign - "$dylib" || return 1
  /usr/bin/codesign --force --sign - "$STATE_DIR/swiftui-probe" || return 1
  printf '%s' "$dylib"
}

symbol_text_initializer_range() {
  local binary="$1" symbol="$2" parsed count start end size calls text_vmaddr
  local start_value end_value text_value
  [[ -f "$binary" ]] || return 1
  parsed=$(/usr/bin/nm -n "$binary" 2>/dev/null | /usr/bin/awk -v target="$symbol" '
    $3 == target { count++; start=$1; found=1; next }
    found && !end && $1 ~ /^[[:xdigit:]]+$/ && $1 != start { end=$1 }
    END { print count + 0, start, end }
  ') || return 1
  read -r count start end <<<"$parsed"
  [[ "$count" == "1" && "$start" =~ ^[[:xdigit:]]+$ && "$end" =~ ^[[:xdigit:]]+$ ]] || return 1
  size=$((16#$end - 16#$start))
  (( size > 0 && size < 512 )) || return 1
  calls=$(/usr/bin/otool -tvV -p "$symbol" "$binary" 2>/dev/null | \
    /usr/bin/awk -v header="$symbol:" '
      $0 == header { in_function=1; next }
      in_function && $0 ~ /^[^[:space:]].*:$/ { exit }
      in_function { print }
    ' | /usr/bin/grep -Fc 'symbol stub for: _$s7SwiftUI4TextVyACxcSyRzlufC' || true)
  [[ "$calls" == "1" ]] || return 1
  text_vmaddr=$(/usr/bin/otool -l "$binary" 2>/dev/null | /usr/bin/awk '
    $1 == "segname" && $2 == "__TEXT" { in_text=1; next }
    in_text && $1 == "vmaddr" { print $2; exit }
  ')
  text_vmaddr=${text_vmaddr#0x}
  [[ "$text_vmaddr" =~ ^[[:xdigit:]]+$ ]] || return 1
  start_value=$((16#$start)); end_value=$((16#$end)); text_value=$((16#$text_vmaddr))
  (( start_value >= text_value && end_value > text_value )) || return 1
  printf '%x-%x' "$((start_value - text_value))" "$((end_value - text_value))"
}

settings_plain_label_range() {
  local binary="$TARGET/Contents/Frameworks/IDESettingsPanel.framework/Versions/A/IDESettingsPanel"
  local symbol='_$s16IDESettingsPanel12SettingsPaneV10plainLabelQrvg7SwiftUI4TextVyXEfU_'
  symbol_text_initializer_range "$binary" "$symbol"
}

probe_plain_label_range() {
  symbol_text_initializer_range "$STATE_DIR/swiftui-probe" '_XZHProbeSettingsPlainLabel'
}

sign_experimental() {
  local original="$STATE_DIR/original-entitlements.plist"
  local merged="$STATE_DIR/experimental-entitlements.plist"
  local original_temp merged_temp
  # Establish a known-safe baseline first. This also repairs v1.0.1 runs that
  # accidentally saved experimental entitlements as the "original" backup.
  sign_safe || return 1
  original_temp=$(/usr/bin/mktemp "$STATE_DIR/original-entitlements.XXXXXX") || return 1
  merged_temp=$(/usr/bin/mktemp "$STATE_DIR/experimental-entitlements.XXXXXX") || {
    /bin/rm -f "$original_temp"
    return 1
  }
  if ! /usr/bin/codesign -d --entitlements :- "$TARGET" >"$original_temp" 2>/dev/null ||
     ! /usr/bin/plutil -lint "$original_temp" >/dev/null 2>&1 ||
     ! /usr/bin/python3 "$HELPER" merge-entitlements \
          --input "$original_temp" --output "$merged_temp" >/dev/null ||
     ! /usr/bin/plutil -lint "$merged_temp" >/dev/null 2>&1; then
    /bin/rm -f "$original_temp" "$merged_temp"
    return 1
  fi
  /bin/mv -f "$original_temp" "$original" || { /bin/rm -f "$merged_temp"; return 1; }
  /bin/mv -f "$merged_temp" "$merged" || return 1
  /usr/bin/python3 "$HELPER" set-mode --target "$TARGET" --mode experimental >/dev/null || return 1
  /usr/bin/codesign --force --sign - --entitlements "$merged" \
    --preserve-metadata=identifier,requirements,flags,runtime "$TARGET" || return 1
  /usr/bin/codesign --verify --deep --strict "$TARGET" || return 1
}

restore_safe_signature() {
  local original="$STATE_DIR/original-entitlements.plist"
  local original_dump=""
  /usr/bin/python3 "$HELPER" set-mode --target "$TARGET" --mode safe >/dev/null 2>&1 || true
  [[ -f "$original" ]] && original_dump=$(<"$original")
  if [[ "$original_dump" == *"com.apple.security.cs.allow-dyld-environment-variables"* || \
        "$original_dump" == *"com.apple.security.cs.disable-library-validation"* ]]; then
    warn "entitlement 备份含实验权限，改用安全签名清理。"
    sign_safe || return 1
  elif [[ -s "$original" ]] && /usr/bin/plutil -lint "$original" >/dev/null 2>&1; then
    /usr/bin/codesign --force --sign - --entitlements "$original" \
      --preserve-metadata=identifier,requirements,flags,runtime "$TARGET" || return 1
    /usr/bin/codesign --verify --deep --strict "$TARGET" || return 1
  else
    sign_safe || return 1
  fi
  local restored_dump
  restored_dump=$(/usr/bin/codesign -d --entitlements :- "$TARGET" 2>/dev/null || true)
  if [[ "$restored_dump" == *"com.apple.security.cs.allow-dyld-environment-variables"* || \
        "$restored_dump" == *"com.apple.security.cs.disable-library-validation"* ]]; then
    warn "检测到实验权限残留，再次应用安全签名。"
    sign_safe || return 1
  fi
}

verify_safe_signature_state() {
  /usr/bin/codesign --verify --deep --strict "$TARGET" >/dev/null 2>&1 || return 1
  local entitlement_dump
  entitlement_dump=$(/usr/bin/codesign -d --entitlements :- "$TARGET" 2>/dev/null) || return 1
  [[ "$entitlement_dump" != *"com.apple.security.cs.allow-dyld-environment-variables"* && \
     "$entitlement_dump" != *"com.apple.security.cs.disable-library-validation"* ]]
}

restore_and_verify_safe() {
  if restore_safe_signature && verify_safe_signature_state; then
    return 0
  fi
  warn "常规恢复未通过，正在重建安全签名基线。"
  sign_safe && verify_safe_signature_state
}

cleanup_experimental_state() {
  if [[ -n "$EXPERIMENTAL_PID" ]]; then
    kill "$EXPERIMENTAL_PID" >/dev/null 2>&1 || true
    wait "$EXPERIMENTAL_PID" >/dev/null 2>&1 || true
    EXPERIMENTAL_PID=""
  fi
  if (( EXPERIMENTAL_CLEANUP_NEEDED )); then
    restore_and_verify_safe || return 1
    EXPERIMENTAL_CLEANUP_NEEDED=0
  fi
}

finish_experimental_cleanup() {
  if cleanup_experimental_state; then
    trap - EXIT HUP INT TERM
    return 0
  fi
  fail "无法确认实验权限已清除，工具将立即停止；请勿启动该副本。"
  exit 1
}

xzh_experimental_exit_trap() {
  local status=$?
  trap - EXIT HUP INT TERM
  if ! cleanup_experimental_state; then
    fail "退出清理失败：无法确认实验权限已清除，请勿启动该副本。"
    exit 1
  fi
  exit "$status"
}

xzh_experimental_signal_trap() {
  trap - EXIT HUP INT TERM
  if ! cleanup_experimental_state; then
    fail "中断清理失败：无法确认实验权限已清除，请勿启动该副本。"
    exit 1
  fi
  exit 130
}

experimental_launch() {
  ensure_target && ensure_not_running && build_matches || return 1
  local dylib marker load_marker pid loaded=0 passed=0 binary hits unmatched bundle_lookups runtime_log
  local runtime_load_marker runtime_marker runtime_ready=0 settings_label_range probe_label_range
  local scoped_text_images
  dylib=$(compile_runtime) || return 1
  # Install cleanup before any signing step: Ctrl-C or a closed terminal during
  # codesign must never leave the clone with experimental entitlements.
  EXPERIMENTAL_CLEANUP_NEEDED=1
  EXPERIMENTAL_PID=""
  trap 'xzh_experimental_exit_trap' EXIT
  trap 'xzh_experimental_signal_trap' HUP INT TERM
  if ! sign_experimental; then
    finish_experimental_cleanup
    fail "无法为实验副本应用最小注入权限。"
    return 1
  fi
  echo "正在运行 SwiftUI 字面量探针…"
  probe_label_range=$(probe_plain_label_range || true)
  if [[ -z "$probe_label_range" ]] || ! env DYLD_INSERT_LIBRARIES="$dylib" XCODEZH_PROBE=1 \
      XCODEZH_SETTINGS_PLAIN_LABEL_RANGE="$probe_label_range" \
      XCODEZH_SETTINGS_PANEL_IMAGE="$STATE_DIR/swiftui-probe" \
      XCODEZH_SCOPED_TEXT_IMAGES="$STATE_DIR/swiftui-probe" \
      "$STATE_DIR/swiftui-probe" | grep -qx 'ok'; then
    finish_experimental_cleanup
    fail "SwiftUI 字面量探针未通过；实验启动已停止，安全签名已验证。"
    return 1
  fi
  ok "SwiftUI 字面量探针通过"
  marker="$STATE_DIR/probe.ok"; load_marker="$STATE_DIR/loaded.ok"
  hits="$STATE_DIR/hits.log"; unmatched="$STATE_DIR/unmatched.log"
  bundle_lookups="$STATE_DIR/bundle-lookups.log"
  runtime_log="$LOG_ROOT/runtime-$VARIANT-$(date +%Y%m%d-%H%M%S).log"
  /bin/rm -f "$marker" "$load_marker"
  local entitlement_dump
  entitlement_dump=$(/usr/bin/codesign -d --entitlements :- "$TARGET" 2>/dev/null || true)
  if [[ "$entitlement_dump" != *"com.apple.security.cs.allow-dyld-environment-variables"* || \
        "$entitlement_dump" != *"com.apple.security.cs.disable-library-validation"* ]]; then
    finish_experimental_cleanup
    fail "实验 entitlement 未正确写入；安全签名已验证。"
    return 1
  fi
  echo "正在运行注入探针…"
  env DYLD_PRINT_LIBRARIES=1 DYLD_INSERT_LIBRARIES="$dylib" \
    XCODEZH_PROBE=1 XCODEZH_LOAD_MARKER="$load_marker" XCODEZH_PROBE_MARKER="$marker" \
    "$TARGET/Contents/MacOS/Xcode" -AppleLanguages '(zh-Hans,en)' >"$runtime_log" 2>&1 &
  pid=$!
  EXPERIMENTAL_PID="$pid"
  for _ in {1..60}; do
    [[ -f "$load_marker" ]] && loaded=1
    [[ -f "$marker" ]] && { passed=1; break; }
    kill -0 "$pid" >/dev/null 2>&1 || break
    sleep 1
  done
  kill "$pid" >/dev/null 2>&1 || true
  wait "$pid" >/dev/null 2>&1 || true
  EXPERIMENTAL_PID=""
  if (( ! passed )); then
    if (( loaded )); then
      fail "动态库已加载，但菜单探针未生效。"
    else
      fail "动态库未加载，可能被签名、Hardened Runtime或dyld策略阻止。"
    fi
    echo "---- 探针日志末尾 ----"
    tail -80 "$runtime_log" 2>/dev/null || true
    echo "---- 日志结束 ----"
    fail "未启动完整翻译层，也未修改 SIP。完整日志：$runtime_log"
    finish_experimental_cleanup
    return 1
  fi
  ok "注入探针通过"
  : >"$hits"; : >"$unmatched"; : >"$bundle_lookups"
  settings_label_range=$(settings_plain_label_range || true)
  if [[ -z "$settings_label_range" ]]; then
    warn "未识别设置侧栏调用范围；将保留这些动态标题的英文。"
  fi
  runtime_load_marker="$STATE_DIR/runtime-loaded.ok"
  runtime_marker="$STATE_DIR/runtime.ok"
  scoped_text_images="$TARGET/Contents/Frameworks/IDESettingsPanel.framework/Versions/A/IDESettingsPanel
$TARGET/Contents/Frameworks/IDEKit.framework/Versions/A/IDEKit
$TARGET/Contents/Frameworks/Xcode3UI.framework/Versions/A/Xcode3UI
$TARGET/Contents/PlugIns/IDEIntelligenceChat.framework/Versions/A/IDEIntelligenceChat"
  /bin/rm -f "$runtime_load_marker" "$runtime_marker"
  env DYLD_INSERT_LIBRARIES="$dylib" XCODEZH_TRANSLATIONS="$CATALOG" \
    XCODEZH_LOAD_MARKER="$runtime_load_marker" \
    XCODEZH_HITS_LOG="$hits" XCODEZH_UNMATCHED_LOG="$unmatched" \
    XCODEZH_BUNDLE_LOOKUP_LOG="$bundle_lookups" \
    XCODEZH_SETTINGS_PLAIN_LABEL_RANGE="$settings_label_range" \
    XCODEZH_SETTINGS_PANEL_IMAGE="$TARGET/Contents/Frameworks/IDESettingsPanel.framework/Versions/A/IDESettingsPanel" \
    XCODEZH_SCOPED_TEXT_IMAGES="$scoped_text_images" \
    XCODEZH_PROBE_MARKER="$runtime_marker" \
    "$TARGET/Contents/MacOS/Xcode" -AppleLanguages '(zh-Hans,en)' >>"$runtime_log" 2>&1 &
  pid=$!
  EXPERIMENTAL_PID="$pid"
  for _ in {1..60}; do
    [[ -f "$runtime_marker" ]] && { runtime_ready=1; break; }
    kill -0 "$pid" >/dev/null 2>&1 || break
    sleep 1
  done
  if (( ! runtime_ready )); then
    kill "$pid" >/dev/null 2>&1 || true
    wait "$pid" >/dev/null 2>&1 || true
    EXPERIMENTAL_PID=""
    if [[ -f "$runtime_load_marker" ]]; then
      fail "完整动态库已加载，但主菜单翻译未确认。"
    else
      fail "完整动态库未加载。"
    fi
    fail "实验启动已停止，日志：$runtime_log"
    finish_experimental_cleanup
    return 1
  fi
  ok "实验翻译层已启动，主菜单翻译已确认。请保留此终端窗口，退出 Xcode 后会恢复安全签名。"
  wait "$pid" || true
  EXPERIMENTAL_PID=""
  finish_experimental_cleanup
  ok "实验进程已退出，副本已恢复安全签名。"
}

status_report() {
  ensure_target || return 1
  echo "版本：$VARIANT"
  /usr/bin/python3 "$HELPER" info --target "$TARGET"
  local marker; marker=$(marker_path)
  if [[ -f "$marker" ]]; then echo "管理标记："; cat "$marker"; else warn "缺少管理标记"; fi
  if /usr/bin/codesign --verify --deep --strict "$TARGET" 2>/dev/null; then ok "签名验证通过"; else fail "签名验证失败"; fi
  if pgrep -f "$TARGET/Contents/MacOS/Xcode" >/dev/null 2>&1; then ok "当前正在运行"; else echo "当前未运行"; fi
  local hits="$STATE_DIR/hits.log" unmatched="$STATE_DIR/unmatched.log"
  local bundle_lookups="$STATE_DIR/bundle-lookups.log"
  [[ -f "$hits" ]] && echo "运行时命中：$(wc -l <"$hits" | tr -d ' ')"
  [[ -f "$unmatched" ]] && echo "过滤后的未命中：$(wc -l <"$unmatched" | tr -d ' ')"
  [[ -f "$bundle_lookups" ]] && echo "本地化查询样本：$(wc -l <"$bundle_lookups" | tr -d ' ')"
}

restore_clean() {
  ensure_source && ensure_target && ensure_not_running || return 1
  [[ -f "$(marker_path)" ]] || { fail "缺少管理标记，拒绝删除未知应用。"; return 1; }
  printf "将删除汉化副本并从原版重新创建 APFS 克隆，继续？[y/N] "
  read -r answer; [[ "$answer" =~ ^[Yy]$ ]] || { warn "已取消"; return 0; }
  sudo /bin/rm -rf -- "$TARGET"
  if [[ -w /Applications ]]; then /bin/cp -cR "$SOURCE" "$TARGET"; else sudo /bin/cp -cR "$SOURCE" "$TARGET"; fi
  make_writable
  safe_localize
}

remove_clone() {
  ensure_target && ensure_not_running || return 1
  [[ -f "$(marker_path)" ]] || { fail "缺少管理标记，拒绝删除未知应用。"; return 1; }
  printf "只删除 %s，原版不受影响。确认？[y/N] " "$TARGET"
  read -r answer; [[ "$answer" =~ ^[Yy]$ ]] || { warn "已取消"; return 0; }
  sudo /bin/rm -rf -- "$TARGET"
  ok "汉化副本已删除"
}

menu() {
  validate_tool || exit 1
  while true; do
    clear
    echo "========================================"
    echo " XcodeZH 三模式工具 v$TOOL_VERSION"
    echo "========================================"
    echo "1. 创建 APFS 汉化副本"
    echo "2. 安全资源汉化"
    echo "3. 实验运行时汉化"
    echo "4. 只读研究扫描"
    echo "5. 检查状态"
    echo "6. 恢复干净克隆"
    echo "7. 删除汉化副本"
    echo "8. 退出"
    printf "\n请选择 [1-8]："; read -r choice
    [[ "$choice" == "8" ]] && exit 0
    choose_variant || { pause; continue; }
    case "$choice" in
      1) install_clone ;; 2) safe_localize ;; 3) experimental_launch ;;
      4) scan_readonly ;; 5) status_report ;; 6) restore_clean ;; 7) remove_clone ;;
      *) warn "请输入1到8" ;;
    esac
    pause
  done
}

run_cli() {
  local action="$1" variant="${2:-beta}"
  validate_tool || exit 1
  set_variant "$variant" || exit 2
  case "$action" in
    --install) install_clone ;; --safe) safe_localize ;; --experimental) experimental_launch ;;
    --scan) scan_readonly ;; --status) status_report ;; --restore) restore_clean ;;
    --remove) remove_clone ;;
    *) echo "用法：$0 [--install|--safe|--experimental|--scan|--status|--restore|--remove] [beta|stable]"; exit 2 ;;
  esac
}

if [[ $# -eq 0 ]]; then menu; else run_cli "$@"; fi
