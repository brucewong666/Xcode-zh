#include <stdint.h>

// SwiftUI.LocalizedStringKey.init(stringLiteral:). This is deliberately much
// narrower than intercepting CoreText or drawing calls: it sees localizable UI
// literals, but not source code, console output, paths, or dynamic String text.
extern void XZHLocalizedStringKeyInit(void);
extern void XZHSwiftUIOriginalLocalizedStringKeyInit(void)
    __asm__("_$s7SwiftUI18LocalizedStringKeyV13stringLiteralACSS_tcfC");
extern void XZHLocalizedStringResourceInit(void);
extern void XZHFoundationOriginalLocalizedStringResourceInit(void)
    __asm__("_$s10Foundation23LocalizedStringResourceV13stringLiteralACSS_tcfC");
extern void XZHStringLocalizationValueInit(void);
extern void XZHFoundationOriginalStringLocalizationValueInit(void)
    __asm__("_$sSS10FoundationE17LocalizationValueV13stringLiteralACSS_tcfC");
extern void XZHTextStringProtocolInit(void);
extern void XZHSwiftUIOriginalTextStringProtocolInit(void)
    __asm__("_$s7SwiftUI4TextVyACxcSyRzlufC");
extern void XZHTextVerbatimInit(void);
extern void XZHSwiftUIOriginalTextVerbatimInit(void)
    __asm__("_$s7SwiftUI4TextV8verbatimACSS_tcfC");
extern void XZHAttributedStringLiteralInit(void);
extern void XZHFoundationOriginalAttributedStringLiteralInit(void)
    __asm__("_$s10Foundation16AttributedStringV13stringLiteralACSS_tcfC");
extern void XZHAttributedStringAttributesInit(void);
extern void XZHFoundationOriginalAttributedStringAttributesInit(void)
    __asm__("_$s10Foundation16AttributedStringV_10attributesACSS_AA18AttributeContainerVtcfC");
extern void XZHTextAttributedStringInit(void);
extern void XZHSwiftUIOriginalTextAttributedStringInit(void)
    __asm__("_$s7SwiftUI4TextVyAC10Foundation16AttributedStringVcfC");

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHSwiftUIKeyInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHLocalizedStringKeyInit,
    (const void *)(uintptr_t)&XZHSwiftUIOriginalLocalizedStringKeyInit,
};

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHLocalizedResourceInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHLocalizedStringResourceInit,
    (const void *)(uintptr_t)&XZHFoundationOriginalLocalizedStringResourceInit,
};

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHLocalizationValueInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHStringLocalizationValueInit,
    (const void *)(uintptr_t)&XZHFoundationOriginalStringLocalizationValueInit,
};

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHTextStringProtocolInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHTextStringProtocolInit,
    (const void *)(uintptr_t)&XZHSwiftUIOriginalTextStringProtocolInit,
};

__attribute__((used)) struct {
    const void *replacement;
    const void *replacee;
} XZHTextVerbatimInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHTextVerbatimInit,
    (const void *)(uintptr_t)&XZHSwiftUIOriginalTextVerbatimInit,
};

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHAttributedStringLiteralInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHAttributedStringLiteralInit,
    (const void *)(uintptr_t)&XZHFoundationOriginalAttributedStringLiteralInit,
};

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHAttributedStringAttributesInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHAttributedStringAttributesInit,
    (const void *)(uintptr_t)&XZHFoundationOriginalAttributedStringAttributesInit,
};

__attribute__((used)) static struct {
    const void *replacement;
    const void *replacee;
} XZHTextAttributedStringInterpose __attribute__((section("__DATA,__interpose"))) = {
    (const void *)(uintptr_t)&XZHTextAttributedStringInit,
    (const void *)(uintptr_t)&XZHSwiftUIOriginalTextAttributedStringInit,
};

// Swift values are passed and returned with the native Swift ABI. A naked
// tail-call through the replacee pointer preserves every register exactly and
// avoids resolving the interposed symbol again.
__attribute__((naked)) void XZHCallOriginalTextVerbatimInit(void) {
    __asm__ volatile(
        "adrp x16, _XZHTextVerbatimInterpose@PAGE\n"
        "add x16, x16, _XZHTextVerbatimInterpose@PAGEOFF\n"
        "ldr x16, [x16, #8]\n"
        "br x16\n"
    );
}

__attribute__((naked)) void XZHCallOriginalAttributedStringLiteralInit(void) {
    __asm__ volatile(
        "adrp x16, _XZHAttributedStringLiteralInterpose@PAGE\n"
        "add x16, x16, _XZHAttributedStringLiteralInterpose@PAGEOFF\n"
        "ldr x16, [x16, #8]\n"
        "br x16\n"
    );
}

__attribute__((naked)) void XZHCallOriginalAttributedStringAttributesInit(void) {
    __asm__ volatile(
        "adrp x16, _XZHAttributedStringAttributesInterpose@PAGE\n"
        "add x16, x16, _XZHAttributedStringAttributesInterpose@PAGEOFF\n"
        "ldr x16, [x16, #8]\n"
        "br x16\n"
    );
}

__attribute__((naked)) void XZHCallOriginalTextAttributedStringInit(void) {
    __asm__ volatile(
        "adrp x16, _XZHTextAttributedStringInterpose@PAGE\n"
        "add x16, x16, _XZHTextAttributedStringInterpose@PAGEOFF\n"
        "ldr x16, [x16, #8]\n"
        "br x16\n"
    );
}
