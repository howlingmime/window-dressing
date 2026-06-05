import AppKit
import SwiftUI
import Combine
import Observation

/// Persistent user settings. Observed by SwiftUI; mutations are pushed to
/// UserDefaults via `save()`. Owners call `save()` after mutating a batch.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    // Feature toggles
    var showTitleBarLabels: Bool
    var showEdgeBars: Bool
    var inspectorEnabled: Bool

    // Edge bars
    /// Must stay <10 per the spec. Clamped on set.
    var edgeBarWidth: Double {
        didSet { edgeBarWidth = max(2, min(9, edgeBarWidth)) }
    }
    var edgeBarOpacity: Double {
        didSet { edgeBarOpacity = max(0.1, min(1.0, edgeBarOpacity)) }
    }
    var leftBarEnabled: Bool
    var rightBarEnabled: Bool

    // Theme
    var foregroundHex: String   // e.g. "00FF41"
    var backgroundHex: String   // e.g. "000000"
    var fontName: String        // monospace
    var glyphSet: GlyphSet

    // Title bar label
    var labelOpacity: Double {
        didSet { labelOpacity = max(0.2, min(1.0, labelOpacity)) }
    }

    // Hotkey
    /// Bitmask of NSEvent.ModifierFlags raw values that must all be held.
    var inspectorModifiersRaw: UInt
    var inspectorModifiers: NSEvent.ModifierFlags {
        get { NSEvent.ModifierFlags(rawValue: inspectorModifiersRaw) }
        set { inspectorModifiersRaw = newValue.rawValue }
    }

    enum GlyphSet: String, CaseIterable, Identifiable {
        case katakana   // half-width Katakana — classic Matrix look
        case hex        // 0-9 A-F
        case binary     // 0/1
        case ascii      // printable ASCII
        var id: String { rawValue }
        var label: String {
            switch self {
            case .katakana: return "Katakana (Matrix)"
            case .hex:      return "Hex"
            case .binary:   return "Binary"
            case .ascii:    return "ASCII"
            }
        }
        var characters: [Character] {
            switch self {
            case .katakana:
                // Half-width katakana block + a few digits for variety
                return Array("ｦｧｨｩｪｫｬｭｮｯｰｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ0123456789")
            case .hex:    return Array("0123456789ABCDEF")
            case .binary: return Array("01")
            case .ascii:  return Array("!@#$%^&*+=-/\\|<>?ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
            }
        }
    }

    private init() {
        let d = UserDefaults.standard
        self.showTitleBarLabels = d.object(forKey: K.showTitleBarLabels) as? Bool ?? true
        self.showEdgeBars       = d.object(forKey: K.showEdgeBars)       as? Bool ?? true
        self.inspectorEnabled   = d.object(forKey: K.inspectorEnabled)   as? Bool ?? true

        self.edgeBarWidth   = d.object(forKey: K.edgeBarWidth)   as? Double ?? 6
        self.edgeBarOpacity = d.object(forKey: K.edgeBarOpacity) as? Double ?? 0.85
        self.leftBarEnabled  = d.object(forKey: K.leftBarEnabled)  as? Bool ?? true
        self.rightBarEnabled = d.object(forKey: K.rightBarEnabled) as? Bool ?? true

        self.foregroundHex = d.string(forKey: K.foregroundHex) ?? "00FF41"
        self.backgroundHex = d.string(forKey: K.backgroundHex) ?? "020602"
        self.fontName = d.string(forKey: K.fontName) ?? "Menlo"
        if let raw = d.string(forKey: K.glyphSet), let g = GlyphSet(rawValue: raw) {
            self.glyphSet = g
        } else {
            self.glyphSet = .katakana
        }

        self.labelOpacity = d.object(forKey: K.labelOpacity) as? Double ?? 0.9

        let defaultMods: UInt = (NSEvent.ModifierFlags.control.rawValue |
                                 NSEvent.ModifierFlags.option.rawValue)
        self.inspectorModifiersRaw = d.object(forKey: K.inspectorMods) as? UInt ?? defaultMods
    }

    func save() {
        let d = UserDefaults.standard
        d.set(showTitleBarLabels, forKey: K.showTitleBarLabels)
        d.set(showEdgeBars,       forKey: K.showEdgeBars)
        d.set(inspectorEnabled,   forKey: K.inspectorEnabled)

        d.set(edgeBarWidth,   forKey: K.edgeBarWidth)
        d.set(edgeBarOpacity, forKey: K.edgeBarOpacity)
        d.set(leftBarEnabled,  forKey: K.leftBarEnabled)
        d.set(rightBarEnabled, forKey: K.rightBarEnabled)

        d.set(foregroundHex, forKey: K.foregroundHex)
        d.set(backgroundHex, forKey: K.backgroundHex)
        d.set(fontName,      forKey: K.fontName)
        d.set(glyphSet.rawValue, forKey: K.glyphSet)

        d.set(labelOpacity, forKey: K.labelOpacity)
        d.set(inspectorModifiersRaw, forKey: K.inspectorMods)
    }

    // Convenience for views
    var foregroundColor: Color { Color(hex: foregroundHex) ?? Color.matrixGreen }
    var backgroundColor: Color { Color(hex: backgroundHex) ?? Color(red: 0.008, green: 0.024, blue: 0.008) }

    private enum K {
        static let showTitleBarLabels = "showTitleBarLabels"
        static let showEdgeBars       = "showEdgeBars"
        static let inspectorEnabled   = "inspectorEnabled"
        static let edgeBarWidth       = "edgeBarWidth"
        static let edgeBarOpacity     = "edgeBarOpacity"
        static let leftBarEnabled     = "leftBarEnabled"
        static let rightBarEnabled    = "rightBarEnabled"
        static let foregroundHex      = "foregroundHex"
        static let backgroundHex      = "backgroundHex"
        static let fontName           = "fontName"
        static let glyphSet           = "glyphSet"
        static let labelOpacity       = "labelOpacity"
        static let inspectorMods      = "inspectorModifiers"
    }
}
