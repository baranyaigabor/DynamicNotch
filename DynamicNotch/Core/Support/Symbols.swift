import AppKit
import SwiftUI

/// The app's own symbols. Everything else comes from SF Symbols.
enum AppSymbol {
    static let agent = "agent.bubble.fill"
    /// For the settings toolbar, where all symbols are outlines.
    static let agentOutline = "agent.bubble"
    static let all: Set<String> = [agent, agentOutline]

    static func image(_ name: String) -> NSImage? {
        all.contains(name) ? NSImage(named: name) : NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}

extension Image {
    /// One of the app's own symbols or an SF Symbol. `variable` only works for the latter.
    init(symbol name: String, variable: Double? = nil) {
        if AppSymbol.all.contains(name) { self.init(name) } else { self.init(systemName: name, variableValue: variable) }
    }
}
