import Foundation
import SwiftUI

@inline(never)
func makeKey() -> LocalizedStringKey {
    let key: LocalizedStringKey = "File"
    return key
}

var sink: LocalizedStringKey?
var attributedLiteralSink: AttributedString?
var attributedAttributesSink: AttributedString?
var attributedTextSink: Text?
for _ in 0..<10_000 {
    sink = makeKey()
    let literal: AttributedString = "Coding Intelligence"
    attributedLiteralSink = literal
    attributedAttributesSink = AttributedString(
        "Package Dependencies", attributes: AttributeContainer()
    )
    var dynamic = AttributedString("Coding")
    dynamic.append(AttributedString(" Intelligence"))
    attributedTextSink = Text(dynamic)
}
if sink == nil || attributedLiteralSink == nil || attributedAttributesSink == nil || attributedTextSink == nil {
    fatalError("probe was optimized away")
}
