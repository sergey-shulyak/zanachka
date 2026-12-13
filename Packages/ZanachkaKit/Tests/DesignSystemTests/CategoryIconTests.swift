import Foundation
import Testing

@testable import DesignSystem

#if canImport(AppKit)
    import AppKit

    @Test func everyCategoryIconExistsOnceAndHasAName() throws {
        let symbols = CategoryIconGroup.all.flatMap(\.symbols)
        #expect(Set(symbols).count == symbols.count)
        let catalog = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/DesignSystem/CategoryIcons.xcstrings")
        let strings = try #require((JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])?["strings"] as? [String: Any])
        for symbol in symbols {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
            #expect(strings["icon.\(symbol)"] != nil, "\(symbol)")
        }
        for group in CategoryIconGroup.all { #expect(strings["group.\(group.id)"] != nil, "\(group.id)") }
    }
#endif
