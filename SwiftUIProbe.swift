import Darwin
import Foundation
import SwiftUI

func xzhMemoryInUse() -> UInt {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return UInt(statistics.size_in_use)
}

@_silgen_name("XZHProbeSettingsPlainLabel")
@inline(never)
public func xzhProbeSettingsPlainLabel(_ value: __owned String) -> Text {
    Text(value)
}

let key: LocalizedStringKey = "XcodeZH SwiftUI Probe"
let raw = Mirror(reflecting: key).children.first(where: { $0.label == "key" })?.value
let resource: LocalizedStringResource = "XcodeZH SwiftUI Probe"
let resourceRaw = String(describing: resource.key)
let localizationValue: String.LocalizationValue = "XcodeZH SwiftUI Probe"
let localizationRaw = String(localized: localizationValue)
let scopedTextRaw = String(describing: xzhProbeSettingsPlainLabel("General"))
let outsideTextRaw = String(describing: Text(String("General")))
let projectNameRaw = String(describing: xzhProbeSettingsPlainLabel("ProjectName"))
let scopedTextProbeRaw = String(describing: Text(String("XcodeZH Scoped Text Probe")))
let scopedProjectNameRaw = String(describing: Text(String("ProjectName")))
let verbatimProbeRaw = String(describing: Text(verbatim: "XcodeZH Scoped Text Probe"))
let verbatimProjectNameRaw = String(describing: Text(verbatim: "ProjectName"))
if String(describing: raw ?? "") == "XcodeZH SwiftUI 探针" &&
    resourceRaw == "XcodeZH SwiftUI 探针" &&
    localizationRaw == "XcodeZH SwiftUI 探针" &&
    scopedTextRaw.contains("通用") && !outsideTextRaw.contains("通用") &&
    projectNameRaw.contains("ProjectName") &&
    scopedTextProbeRaw.contains("XcodeZH 作用域文本探针") &&
    scopedProjectNameRaw.contains("ProjectName") &&
    verbatimProbeRaw.contains("XcodeZH 作用域文本探针") &&
    verbatimProjectNameRaw.contains("ProjectName") {
    let before = xzhMemoryInUse()
    var keySink: LocalizedStringKey?
    var resourceSink: LocalizedStringResource?
    var localizationSink: String.LocalizationValue?
    var textSink: Text?
    for index in 0..<250_000 {
        autoreleasepool {
            let value = String(repeating: "x", count: 80) + String(index)
            keySink = LocalizedStringKey(stringLiteral: value)
            resourceSink = LocalizedStringResource(stringLiteral: value)
            localizationSink = String.LocalizationValue(stringLiteral: value)
            textSink = Text(value)
        }
    }
    let after = xzhMemoryInUse()
    let growth = after >= before ? after - before : 0
    if growth <= 8 * 1024 * 1024 && keySink != nil && resourceSink != nil &&
        localizationSink != nil {
        _ = textSink
        print("ok")
    } else {
        print("failed: Swift ABI memory growth \(growth)")
        exit(1)
    }
} else {
    print("failed: key=\(String(describing: raw ?? "missing")); " +
          "resource=\(resourceRaw); localized=\(localizationRaw); " +
          "scoped=\(scopedTextRaw); outside=\(outsideTextRaw); " +
          "project=\(projectNameRaw); scopedProbe=\(scopedTextProbeRaw); " +
          "scopedProject=\(scopedProjectNameRaw); verbatim=\(verbatimProbeRaw); " +
          "verbatimProject=\(verbatimProjectNameRaw)")
    exit(1)
}
