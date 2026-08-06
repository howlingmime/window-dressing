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

    // MARK: Feature toggles
    var showTitleBarLabels: Bool
    var showEdgeBars: Bool
    var inspectorEnabled: Bool

    // MARK: Edge bars — geometry
    /// Must stay <10 per the spec. Clamped on set.
    var edgeBarWidth: Double {
        didSet { edgeBarWidth = max(2, min(9, edgeBarWidth)) }
    }
    var edgeBarOpacity: Double {
        didSet { edgeBarOpacity = max(0.1, min(1.0, edgeBarOpacity)) }
    }
    var leftBarEnabled: Bool
    var rightBarEnabled: Bool
    /// Skip the menu bar / dock so bars don't run under them.
    var edgeBarTopInset: Double {
        didSet { edgeBarTopInset = max(0, min(200, edgeBarTopInset)) }
    }
    var edgeBarBottomInset: Double {
        didSet { edgeBarBottomInset = max(0, min(200, edgeBarBottomInset)) }
    }
    var edgeBarRespectMenuBar: Bool
    var edgeBarRespectDock: Bool
    /// Per-display kill switch. nil = enabled on all displays. Set of CGDirectDisplayID.
    var enabledDisplayIDs: Set<UInt32>?

    // MARK: Edge bars — data sources (bilateral split)
    enum EdgeBarMode: String, CaseIterable, Identifiable {
        case system, claude, both
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return "System (CPU / RAM / net)"
            case .claude: return "Claude (tokens / cost)"
            case .both:   return "Both, stacked"
            }
        }
    }
    var leftBarMode: EdgeBarMode
    var rightBarMode: EdgeBarMode

    // MARK: Theme
    enum ThemePreset: String, CaseIterable, Identifiable {
        case custom, matrixGreen, amberCRT, cyanTron, magentaWire, solarized
        var id: String { rawValue }
        var label: String {
            switch self {
            case .custom:      return "Custom"
            case .matrixGreen: return "Matrix green"
            case .amberCRT:    return "Amber CRT"
            case .cyanTron:    return "Cyan Tron"
            case .magentaWire: return "Magenta wire"
            case .solarized:   return "Solarized"
            }
        }
        var foreground: String {
            switch self {
            case .custom:      return ""
            case .matrixGreen: return "00FF41"
            case .amberCRT:    return "FFB000"
            case .cyanTron:    return "00E5FF"
            case .magentaWire: return "FF00C8"
            case .solarized:   return "839496"
            }
        }
        var background: String {
            switch self {
            case .custom:      return ""
            case .matrixGreen: return "020602"
            case .amberCRT:    return "1A0A00"
            case .cyanTron:    return "00141A"
            case .magentaWire: return "1A0014"
            case .solarized:   return "002B36"
            }
        }
    }
    var themePreset: ThemePreset
    var foregroundHex: String   // e.g. "00FF41"
    var backgroundHex: String   // e.g. "000000"
    var fontName: String        // monospace
    var fontWeightRaw: Double   // NSFont.Weight rawValue
    var glyphSet: GlyphSet

    // MARK: Title bar labels
    var labelOpacity: Double {
        didSet { labelOpacity = max(0.2, min(1.0, labelOpacity)) }
    }
    /// Only label the main / frontmost window of each app.
    var labelsMainWindowOnly: Bool
    /// Hide labels for windows whose app is in macOS fullscreen.
    var labelsHideOnFullscreen: Bool
    /// Below this process-CPU (in %), fade the label to make it disappear.
    var labelsIdleCPUThreshold: Double {
        didSet { labelsIdleCPUThreshold = max(0, min(50, labelsIdleCPUThreshold)) }
    }
    /// Divide each window's displayed CPU by the number of visible windows
    /// the owning app has — so a 4-window app at 400% shows "100%" per window.
    var labelsAttributePerWindow: Bool

    // MARK: Inspector
    /// Bitmask of NSEvent.ModifierFlags raw values that must all be held.
    var inspectorModifiersRaw: UInt
    var inspectorModifiers: NSEvent.ModifierFlags {
        get { NSEvent.ModifierFlags(rawValue: inspectorModifiersRaw) }
        set { inspectorModifiersRaw = newValue.rawValue }
    }
    /// Keep the popover up until explicitly dismissed (no 4s timeout).
    var stickyInspector: Bool

    // MARK: HUD hotkey
    var hudHotkeyEnabled: Bool
    var hudHotkeyModifiersRaw: UInt
    var hudHotkeyModifiers: NSEvent.ModifierFlags {
        get { NSEvent.ModifierFlags(rawValue: hudHotkeyModifiersRaw) }
        set { hudHotkeyModifiersRaw = newValue.rawValue }
    }
    var hudHotkeyKeyCode: UInt16    // virtual key code; default 4 = 'h'

    // MARK: Lifecycle
    var launchAtLogin: Bool

    // MARK: Accessibility
    var respectReduceMotion: Bool

    // MARK: Telemetry display flags
    var showTokenRate: Bool
    var showCostEstimate: Bool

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
                return Array("ｦｧｨｩｪｫｬｭｮｯｰｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ0123456789")
            case .hex:    return Array("0123456789ABCDEF")
            case .binary: return Array("01")
            case .ascii:  return Array("!@#$%^&*+=-/\\|<>?ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
            }
        }
    }

    private init() {
        let d = UserDefaults.standard
        // Defensive readers — if any value is corrupt we fall back to the default.
        self.showTitleBarLabels = d.object(forKey: K.showTitleBarLabels) as? Bool ?? true
        self.showEdgeBars       = d.object(forKey: K.showEdgeBars)       as? Bool ?? true
        self.inspectorEnabled   = d.object(forKey: K.inspectorEnabled)   as? Bool ?? true

        self.edgeBarWidth   = d.object(forKey: K.edgeBarWidth)   as? Double ?? 6
        self.edgeBarOpacity = d.object(forKey: K.edgeBarOpacity) as? Double ?? 0.85
        self.leftBarEnabled  = d.object(forKey: K.leftBarEnabled)  as? Bool ?? true
        self.rightBarEnabled = d.object(forKey: K.rightBarEnabled) as? Bool ?? true
        self.edgeBarTopInset    = d.object(forKey: K.edgeBarTopInset)    as? Double ?? 0
        self.edgeBarBottomInset = d.object(forKey: K.edgeBarBottomInset) as? Double ?? 0
        self.edgeBarRespectMenuBar = d.object(forKey: K.edgeBarRespectMenuBar) as? Bool ?? true
        self.edgeBarRespectDock    = d.object(forKey: K.edgeBarRespectDock)    as? Bool ?? false
        if let arr = d.object(forKey: K.enabledDisplayIDs) as? [UInt32] {
            self.enabledDisplayIDs = Set(arr)
        } else {
            self.enabledDisplayIDs = nil
        }

        let leftMode = d.string(forKey: K.leftBarMode).flatMap(EdgeBarMode.init(rawValue:)) ?? .system
        let rightMode = d.string(forKey: K.rightBarMode).flatMap(EdgeBarMode.init(rawValue:)) ?? .claude
        self.leftBarMode = leftMode
        self.rightBarMode = rightMode

        let preset = d.string(forKey: K.themePreset).flatMap(ThemePreset.init(rawValue:)) ?? .matrixGreen
        self.themePreset = preset
        self.foregroundHex = d.string(forKey: K.foregroundHex) ?? (preset != .custom ? preset.foreground : "00FF41")
        self.backgroundHex = d.string(forKey: K.backgroundHex) ?? (preset != .custom ? preset.background : "020602")
        self.fontName = d.string(forKey: K.fontName) ?? "Menlo"
        self.fontWeightRaw = d.object(forKey: K.fontWeight) as? Double ?? Double(NSFont.Weight.regular.rawValue)
        if let raw = d.string(forKey: K.glyphSet), let g = GlyphSet(rawValue: raw) {
            self.glyphSet = g
        } else {
            self.glyphSet = .katakana
        }

        self.labelOpacity = d.object(forKey: K.labelOpacity) as? Double ?? 0.9
        self.labelsMainWindowOnly  = d.object(forKey: K.labelsMainWindowOnly)  as? Bool ?? false
        self.labelsHideOnFullscreen = d.object(forKey: K.labelsHideOnFullscreen) as? Bool ?? true
        self.labelsIdleCPUThreshold = d.object(forKey: K.labelsIdleCPUThreshold) as? Double ?? 0.5
        self.labelsAttributePerWindow = d.object(forKey: K.labelsAttributePerWindow) as? Bool ?? false

        let defaultInspectorMods: UInt = (NSEvent.ModifierFlags.control.rawValue |
                                          NSEvent.ModifierFlags.option.rawValue)
        self.inspectorModifiersRaw = d.object(forKey: K.inspectorMods) as? UInt ?? defaultInspectorMods
        self.stickyInspector = d.object(forKey: K.stickyInspector) as? Bool ?? false

        let defaultHUDMods: UInt = (NSEvent.ModifierFlags.control.rawValue |
                                    NSEvent.ModifierFlags.option.rawValue |
                                    NSEvent.ModifierFlags.command.rawValue)
        self.hudHotkeyEnabled = d.object(forKey: K.hudHotkeyEnabled) as? Bool ?? true
        self.hudHotkeyModifiersRaw = d.object(forKey: K.hudHotkeyMods) as? UInt ?? defaultHUDMods
        self.hudHotkeyKeyCode = (d.object(forKey: K.hudHotkeyKeyCode) as? Int).map(UInt16.init) ?? 4

        self.launchAtLogin = d.object(forKey: K.launchAtLogin) as? Bool ?? false
        self.respectReduceMotion = d.object(forKey: K.respectReduceMotion) as? Bool ?? true
        self.showTokenRate    = d.object(forKey: K.showTokenRate)    as? Bool ?? true
        self.showCostEstimate = d.object(forKey: K.showCostEstimate) as? Bool ?? true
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
        d.set(edgeBarTopInset,    forKey: K.edgeBarTopInset)
        d.set(edgeBarBottomInset, forKey: K.edgeBarBottomInset)
        d.set(edgeBarRespectMenuBar, forKey: K.edgeBarRespectMenuBar)
        d.set(edgeBarRespectDock,    forKey: K.edgeBarRespectDock)
        if let s = enabledDisplayIDs {
            d.set(Array(s), forKey: K.enabledDisplayIDs)
        } else {
            d.removeObject(forKey: K.enabledDisplayIDs)
        }
        d.set(leftBarMode.rawValue,  forKey: K.leftBarMode)
        d.set(rightBarMode.rawValue, forKey: K.rightBarMode)

        d.set(themePreset.rawValue, forKey: K.themePreset)
        d.set(foregroundHex, forKey: K.foregroundHex)
        d.set(backgroundHex, forKey: K.backgroundHex)
        d.set(fontName,      forKey: K.fontName)
        d.set(fontWeightRaw, forKey: K.fontWeight)
        d.set(glyphSet.rawValue, forKey: K.glyphSet)

        d.set(labelOpacity, forKey: K.labelOpacity)
        d.set(labelsMainWindowOnly,  forKey: K.labelsMainWindowOnly)
        d.set(labelsHideOnFullscreen, forKey: K.labelsHideOnFullscreen)
        d.set(labelsIdleCPUThreshold, forKey: K.labelsIdleCPUThreshold)
        d.set(labelsAttributePerWindow, forKey: K.labelsAttributePerWindow)

        d.set(inspectorModifiersRaw, forKey: K.inspectorMods)
        d.set(stickyInspector,       forKey: K.stickyInspector)

        d.set(hudHotkeyEnabled,        forKey: K.hudHotkeyEnabled)
        d.set(hudHotkeyModifiersRaw,   forKey: K.hudHotkeyMods)
        d.set(Int(hudHotkeyKeyCode),   forKey: K.hudHotkeyKeyCode)

        d.set(launchAtLogin,       forKey: K.launchAtLogin)
        d.set(respectReduceMotion, forKey: K.respectReduceMotion)
        d.set(showTokenRate,       forKey: K.showTokenRate)
        d.set(showCostEstimate,    forKey: K.showCostEstimate)
    }

    /// Apply a theme preset. `.custom` is a no-op — keeps current colors.
    func applyPreset(_ p: ThemePreset) {
        themePreset = p
        if p != .custom {
            foregroundHex = p.foreground
            backgroundHex = p.background
        }
    }

    // Convenience for views
    var foregroundColor: Color { Color(hex: foregroundHex) ?? Color.matrixGreen }
    var backgroundColor: Color { Color(hex: backgroundHex) ?? Color(red: 0.008, green: 0.024, blue: 0.008) }
    var fontWeight: NSFont.Weight { NSFont.Weight(CGFloat(fontWeightRaw)) }

    private enum K {
        static let showTitleBarLabels = "showTitleBarLabels"
        static let showEdgeBars       = "showEdgeBars"
        static let inspectorEnabled   = "inspectorEnabled"
        static let edgeBarWidth       = "edgeBarWidth"
        static let edgeBarOpacity     = "edgeBarOpacity"
        static let leftBarEnabled     = "leftBarEnabled"
        static let rightBarEnabled    = "rightBarEnabled"
        static let edgeBarTopInset    = "edgeBarTopInset"
        static let edgeBarBottomInset = "edgeBarBottomInset"
        static let edgeBarRespectMenuBar = "edgeBarRespectMenuBar"
        static let edgeBarRespectDock    = "edgeBarRespectDock"
        static let enabledDisplayIDs  = "enabledDisplayIDs"
        static let leftBarMode        = "leftBarMode"
        static let rightBarMode       = "rightBarMode"

        static let themePreset        = "themePreset"
        static let foregroundHex      = "foregroundHex"
        static let backgroundHex      = "backgroundHex"
        static let fontName           = "fontName"
        static let fontWeight         = "fontWeight"
        static let glyphSet           = "glyphSet"

        static let labelOpacity       = "labelOpacity"
        static let labelsMainWindowOnly  = "labelsMainWindowOnly"
        static let labelsHideOnFullscreen = "labelsHideOnFullscreen"
        static let labelsIdleCPUThreshold = "labelsIdleCPUThreshold"
        static let labelsAttributePerWindow = "labelsAttributePerWindow"

        static let inspectorMods      = "inspectorModifiers"
        static let stickyInspector    = "stickyInspector"

        static let hudHotkeyEnabled   = "hudHotkeyEnabled"
        static let hudHotkeyMods      = "hudHotkeyModifiers"
        static let hudHotkeyKeyCode   = "hudHotkeyKeyCode"

        static let launchAtLogin      = "launchAtLogin"
        static let respectReduceMotion = "respectReduceMotion"
        static let showTokenRate      = "showTokenRate"
        static let showCostEstimate   = "showCostEstimate"
    }
}
