import Foundation
import SwiftUI

@_silgen_name("XZHCallOriginalAttributedStringLiteralInit")
func xzhCallOriginalAttributedStringLiteralInit(
    _ value: __owned String,
    _ type: AttributedString.Type
) -> AttributedString

@_silgen_name("XZHCallOriginalAttributedStringAttributesInit")
func xzhCallOriginalAttributedStringAttributesInit(
    _ value: __owned String,
    _ attributes: __owned AttributeContainer,
    _ type: AttributedString.Type
) -> AttributedString

@_silgen_name("XZHCallOriginalTextAttributedStringInit")
func xzhCallOriginalTextAttributedStringInit(
    _ value: __owned AttributedString,
    _ type: Text.Type
) -> Text

@_silgen_name("XZHCallOriginalTextVerbatimInit")
func xzhCallOriginalTextVerbatimInit(
    _ value: __owned String,
    _ type: Text.Type
) -> Text

// Several Xcode 27 SwiftUI panes construct styled headings and explanations as
// AttributedString before creating Text. Interpose the two exact String-based
// constructors while tail-calling the original implementations, preserving the
// complete attribute container and changing only reviewed, caller-scoped keys.
@_silgen_name("XZHAttributedStringLiteralInit")
public func xzhAttributedStringLiteralInit(
    _ value: __owned String,
    _ type: AttributedString.Type
) -> AttributedString {
    return xzhCallOriginalAttributedStringLiteralInit(
        XZHTranslateScopedText(value), type
    )
}

@_silgen_name("XZHAttributedStringAttributesInit")
public func xzhAttributedStringAttributesInit(
    _ value: __owned String,
    _ attributes: __owned AttributeContainer,
    _ type: AttributedString.Type
) -> AttributedString {
    return xzhCallOriginalAttributedStringAttributesInit(
        XZHTranslateScopedText(value), attributes, type
    )
}

@_silgen_name("XZHTextAttributedStringInit")
public func xzhTextAttributedStringInit(
    _ value: __owned AttributedString,
    _ type: Text.Type
) -> Text {
    var output = value
    // Work from the end so replacing one run cannot shift a later range. The
    // character-view mutation keeps the run's existing attributes (font,
    // color, links, emphasis) instead of flattening the styled explanation.
    let candidates = value.runs.reversed().map { run in
        (run.range, String(value.characters[run.range]))
    }
    for (range, raw) in candidates {
        let translated = XZHTranslateScopedText(raw)
        if translated != raw {
            output.characters.replaceSubrange(range, with: translated)
        }
    }
    let plain = String(output.characters)
    for item in XZHScopedAttributedReplacements(plain) {
        guard let location = item["location"] as? Int,
              let length = item["length"] as? Int,
              let replacement = item["replacement"] as? String,
              location >= 0, length >= 0,
              let lower = output.characters.index(
                  output.startIndex, offsetBy: location, limitedBy: output.endIndex
              ),
              let upper = output.characters.index(
                  lower, offsetBy: length, limitedBy: output.endIndex
              ) else { continue }
        output.characters.replaceSubrange(lower..<upper, with: replacement)
    }
    return xzhCallOriginalTextAttributedStringInit(output, type)
}

// The Swift calling convention and concrete return type intentionally match
// SwiftUI.LocalizedStringKey.init(stringLiteral:).
@_silgen_name("XZHLocalizedStringKeyInit")
public func xzhLocalizedStringKeyInit(
    _ value: __owned String,
    _ type: LocalizedStringKey.Type
) -> LocalizedStringKey {
    _ = type
    return LocalizedStringKey(stringLiteral: XZHTranslateSwiftUILiteral(value))
}

// Foundation's deferred localization resource is also literal-only. Xcode
// uses it for some settings and plug-in labels instead of LocalizedStringKey.
@_silgen_name("XZHLocalizedStringResourceInit")
public func xzhLocalizedStringResourceInit(
    _ value: __owned String,
    _ type: LocalizedStringResource.Type
) -> LocalizedStringResource {
    _ = type
    return LocalizedStringResource(stringLiteral: XZHTranslateSwiftUILiteral(value))
}

// String(localized:) first constructs this Foundation key type. Some Xcode
// labels resolve to String before reaching SwiftUI, bypassing both types above.
@_silgen_name("XZHStringLocalizationValueInit")
public func xzhStringLocalizationValueInit(
    _ value: __owned String,
    _ type: String.LocalizationValue.Type
) -> String.LocalizationValue {
    _ = type
    return String.LocalizationValue(
        stringLiteral: XZHTranslateSwiftUILiteral(value)
    )
}

// Text(String) is intentionally verbatim and normally must never be globally
// translated: it can contain project names or user content. Only eight known
// settings-pane titles are sent to an Objective-C helper, which additionally
// verifies the exact IDESettingsPanel.plainLabel caller range for this build.
@_silgen_name("XZHTextStringProtocolInit")
public func xzhTextStringProtocolInit<Value: StringProtocol>(
    _ value: __owned Value,
    _ type: Text.Type
) -> Text {
    _ = type
    let raw = String(value)
    guard ObjectIdentifier(Value.self) == ObjectIdentifier(String.self) else {
        return Text(verbatim: raw)
    }
    let sidebarText: String
    switch raw {
    case "General", "Appearance", "Behaviors", "Navigation", "Editing",
         "Shortcuts", "Components", "Locations", "XcodeZH SwiftUI Probe":
        sidebarText = XZHTranslateSettingsSidebarText(raw)
    default:
        sidebarText = raw
    }
    if sidebarText != raw { return Text(verbatim: sidebarText) }
    return Text(verbatim: XZHTranslateScopedText(raw))
}

// Text(verbatim:) is used by several dynamically rebuilt Xcode panes. The C
// trampoline calls the untouched SwiftUI implementation directly, so only
// reviewed scoped keys change and all other strings preserve verbatim behavior.
@_silgen_name("XZHTextVerbatimInit")
public func xzhTextVerbatimInit(
    _ value: __owned String,
    _ type: Text.Type
) -> Text {
    let translated = XZHTranslateScopedText(value)
    return xzhCallOriginalTextVerbatimInit(translated, type)
}
