#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
VERIFY_CACHE="$(mktemp -d "${TMPDIR:-/tmp}/xcodezh-verify.XXXXXX")"
trap '/bin/rm -rf -- "$VERIFY_CACHE"' EXIT

/bin/bash -n "$ROOT/XcodeZH.command"
/usr/bin/plutil -lint "$ROOT/SafeEntitlements.plist" >/dev/null
PYTHONPYCACHEPREFIX="$VERIFY_CACHE" /usr/bin/python3 -m py_compile "$ROOT/xcodezh.py"
/usr/bin/python3 "$ROOT/xcodezh.py" validate --catalog "$ROOT/translations.json"
PYTHONDONTWRITEBYTECODE=1 /usr/bin/python3 -m unittest discover -s "$ROOT/tests" -p 'test_*.py'
xcrun clang -fobjc-arc -fsyntax-only "$ROOT/RuntimeTranslator.m"

mkdir -p "$VERIFY_CACHE/module-cache"
xcrun clang -arch arm64 -fobjc-arc -c "$ROOT/RuntimeTranslator.m" \
  -o "$VERIFY_CACHE/RuntimeTranslator.o"
xcrun clang -arch arm64 -c "$ROOT/SwiftUIInterpose.c" \
  -o "$VERIFY_CACHE/SwiftUIInterpose.o"
xcrun swiftc -module-cache-path "$VERIFY_CACHE/module-cache" -emit-library \
  -import-objc-header "$ROOT/SwiftUIBridge.h" \
  "$ROOT/SwiftUITranslator.swift" "$VERIFY_CACHE/RuntimeTranslator.o" \
  "$VERIFY_CACHE/SwiftUIInterpose.o" -framework Cocoa -framework SwiftUI \
  -o "$VERIFY_CACHE/libXcodeZH.dylib"
xcrun swiftc -module-cache-path "$VERIFY_CACHE/module-cache" \
  "$ROOT/SwiftUIProbe.swift" -o "$VERIFY_CACHE/swiftui-probe"
xcrun swiftc -module-cache-path "$VERIFY_CACHE/module-cache" \
  "$ROOT/tests/SwiftUIHitProbe.swift" -o "$VERIFY_CACHE/swiftui-hit-probe"
/usr/bin/codesign --force --sign - "$VERIFY_CACHE/libXcodeZH.dylib" >/dev/null
/usr/bin/codesign --force --sign - "$VERIFY_CACHE/swiftui-probe" >/dev/null
 /usr/bin/codesign --force --sign - "$VERIFY_CACHE/swiftui-hit-probe" >/dev/null
probe_symbol='_XZHProbeSettingsPlainLabel'
probe_range=$(/usr/bin/nm -n "$VERIFY_CACHE/swiftui-probe" | /usr/bin/awk -v target="$probe_symbol" '
  $3 == target { start=$1; found=1; next }
  found && $1 ~ /^[[:xdigit:]]+$/ && $1 != start { print start "-" $1; exit }
')
[[ -n "$probe_range" ]]
probe_calls=$(/usr/bin/otool -tvV -p "$probe_symbol" "$VERIFY_CACHE/swiftui-probe" | \
  /usr/bin/awk -v header="$probe_symbol:" '
    $0 == header { in_function=1; next }
    in_function && $0 ~ /^[^[:space:]].*:$/ { exit }
    in_function { print }
  ' | /usr/bin/grep -Fc 'symbol stub for: _$s7SwiftUI4TextVyACxcSyRzlufC' || true)
[[ "$probe_calls" == "1" ]]
probe_text_vmaddr=$(/usr/bin/otool -l "$VERIFY_CACHE/swiftui-probe" | /usr/bin/awk '
  $1 == "segname" && $2 == "__TEXT" { in_text=1; next }
  in_text && $1 == "vmaddr" { print $2; exit }
')
probe_start=${probe_range%-*}; probe_end=${probe_range#*-}; probe_text_vmaddr=${probe_text_vmaddr#0x}
probe_range=$(printf '%x-%x' "$((16#$probe_start - 16#$probe_text_vmaddr))" \
  "$((16#$probe_end - 16#$probe_text_vmaddr))")
env DYLD_INSERT_LIBRARIES="$VERIFY_CACHE/libXcodeZH.dylib" XCODEZH_PROBE=1 \
  XCODEZH_SETTINGS_PLAIN_LABEL_RANGE="$probe_range" \
  XCODEZH_SETTINGS_PANEL_IMAGE="$VERIFY_CACHE/swiftui-probe" \
  XCODEZH_SCOPED_TEXT_IMAGES="$VERIFY_CACHE/swiftui-probe" \
  "$VERIFY_CACHE/swiftui-probe" | grep -qx 'ok'
: >"$VERIFY_CACHE/hits.log"
env DYLD_INSERT_LIBRARIES="$VERIFY_CACHE/libXcodeZH.dylib" \
  XCODEZH_TRANSLATIONS="$ROOT/translations.json" \
  XCODEZH_SCOPED_TEXT_IMAGES="$VERIFY_CACHE/swiftui-hit-probe" \
  XCODEZH_HITS_LOG="$VERIFY_CACHE/hits.log" "$VERIFY_CACHE/swiftui-hit-probe"
[[ "$(wc -l <"$VERIFY_CACHE/hits.log" | tr -d ' ')" == "4" ]]

xcrun swiftc -module-cache-path "$VERIFY_CACHE/module-cache" -emit-silgen \
  -import-objc-header "$ROOT/SwiftUIBridge.h" "$ROOT/SwiftUITranslator.swift" \
  >"$VERIFY_CACHE/translator.sil" 2>&1
grep -q '@XZHLocalizedStringKeyInit.*(@owned String, @thin LocalizedStringKey.Type).*@owned LocalizedStringKey' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHLocalizedStringResourceInit.*(@owned String, @thin LocalizedStringResource.Type).*@out LocalizedStringResource' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHStringLocalizationValueInit.*(@owned String, @thin String.LocalizationValue.Type).*@out String.LocalizationValue' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHTextStringProtocolInit.*<Value where Value : StringProtocol>.*(@in Value, @thin Text.Type).*@owned Text' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHTextVerbatimInit.*(@owned String, @thin Text.Type).*@owned Text' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHAttributedStringLiteralInit.*(@owned String, @thin AttributedString.Type).*@out AttributedString' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHAttributedStringAttributesInit.*(@owned String, @in AttributeContainer, @thin AttributedString.Type).*@out AttributedString' \
  "$VERIFY_CACHE/translator.sil"
grep -q '@XZHTextAttributedStringInit.*(@in AttributedString, @thin Text.Type).*@owned Text' \
  "$VERIFY_CACHE/translator.sil"
grep -q 'XZHCallOriginalTextVerbatimInit' "$VERIFY_CACHE/translator.sil"
grep -q 'XZHCallOriginalAttributedStringLiteralInit' "$VERIFY_CACHE/translator.sil"
grep -q 'XZHCallOriginalAttributedStringAttributesInit' "$VERIFY_CACHE/translator.sil"
grep -q 'XZHCallOriginalTextAttributedStringInit' "$VERIFY_CACHE/translator.sil"

grep -q 'unsetenv("DYLD_INSERT_LIBRARIES")' "$ROOT/RuntimeTranslator.m"
grep -q 'Keep the probe synchronous' "$ROOT/RuntimeTranslator.m"
grep -q 'sign_safe || return 1' "$ROOT/XcodeZH.command"
grep -q 'restore_and_verify_safe' "$ROOT/XcodeZH.command"
grep -q 'settings_plain_label_range' "$ROOT/XcodeZH.command"
grep -q 'XCODEZH_SCOPED_TEXT_IMAGES' "$ROOT/XcodeZH.command"
grep -q 'XZHTranslateVisibleInterface();' "$ROOT/RuntimeTranslator.m"
grep -qx '!SafeEntitlements.plist' "$ROOT/.gitignore"

trap_line=$(grep -n "trap 'xzh_experimental_exit_trap' EXIT" "$ROOT/XcodeZH.command" | head -1 | cut -d: -f1)
sign_line=$(grep -n 'if ! sign_experimental; then' "$ROOT/XcodeZH.command" | head -1 | cut -d: -f1)
[[ -n "$trap_line" && -n "$sign_line" && "$trap_line" -lt "$sign_line" ]]

if grep -q 'for area in \[\]' "$ROOT/XcodeZH.command"; then
  echo "发现旧版禁用循环残留" >&2
  exit 1
fi
if grep -q 'xcspec_pattern\|NULLcanary.*write' "$ROOT/xcodezh.py"; then
  echo "发现不允许的私有规格写入逻辑" >&2
  exit 1
fi

echo "XcodeZH static verification: OK"
