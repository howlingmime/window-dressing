import SwiftUI
import AppKit

struct SettingsView: View {
    @Bindable var settings: AppSettings
    var onChange: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                themePreviewBanner
                Form {
                    featuresSection
                    themeSection
                    edgeBarsSection
                    labelsSection
                    inspectorSection
                    hudHotkeySection
                    accessibilitySection
                }
                .formStyle(.grouped)
            }
        }
        // Settings is observed; whenever any field changes we save and broadcast.
        // Rather than chain 30+ .onChange modifiers (which exceeds the
        // type-checker's budget), we save+notify on a single common signal —
        // the @Observable's invalidation.
        .onChange(of: changeStamp) { _, _ in
            applyDerivedRules()
            onChange()
        }
    }

    /// A scalar that changes whenever ANY observed setting changes — pulls
    /// each value into one expression so `.onChange` covers them all at once.
    private var changeStamp: Int {
        var h = Hasher()
        h.combine(settings.showTitleBarLabels)
        h.combine(settings.showEdgeBars)
        h.combine(settings.inspectorEnabled)
        h.combine(settings.launchAtLogin)
        h.combine(settings.themePreset)
        h.combine(settings.foregroundHex)
        h.combine(settings.backgroundHex)
        h.combine(settings.fontName)
        h.combine(settings.fontWeightRaw)
        h.combine(settings.glyphSet)
        h.combine(settings.edgeBarWidth)
        h.combine(settings.edgeBarOpacity)
        h.combine(settings.leftBarEnabled)
        h.combine(settings.rightBarEnabled)
        h.combine(settings.leftBarMode)
        h.combine(settings.rightBarMode)
        h.combine(settings.edgeBarTopInset)
        h.combine(settings.edgeBarBottomInset)
        h.combine(settings.edgeBarRespectMenuBar)
        h.combine(settings.edgeBarRespectDock)
        h.combine(settings.labelsMainWindowOnly)
        h.combine(settings.labelsHideOnFullscreen)
        h.combine(settings.labelsAttributePerWindow)
        h.combine(settings.labelsIdleCPUThreshold)
        h.combine(settings.labelOpacity)
        h.combine(settings.inspectorModifiersRaw)
        h.combine(settings.stickyInspector)
        h.combine(settings.hudHotkeyEnabled)
        h.combine(settings.hudHotkeyModifiersRaw)
        h.combine(settings.hudHotkeyKeyCode)
        h.combine(settings.respectReduceMotion)
        h.combine(settings.showTokenRate)
        h.combine(settings.showCostEstimate)
        return h.finalize()
    }

    private func applyDerivedRules() {
        // If colors no longer match the chosen preset, flip preset to .custom.
        if settings.themePreset != .custom &&
           (settings.foregroundHex != settings.themePreset.foreground ||
            settings.backgroundHex != settings.themePreset.background) {
            settings.themePreset = .custom
        }
    }

    // MARK: - Sections

    @ViewBuilder private var featuresSection: some View {
        Section("Features") {
            Toggle("Per-window CPU labels", isOn: $settings.showTitleBarLabels)
            Toggle("Edge bars",              isOn: $settings.showEdgeBars)
            Toggle("Hotkey + click inspector", isOn: $settings.inspectorEnabled)
            Toggle("Launch at login",        isOn: $settings.launchAtLogin)
        }
    }

    @ViewBuilder private var themeSection: some View {
        Section("Theme") {
            Picker("Preset", selection: presetBinding) {
                ForEach(AppSettings.ThemePreset.allCases) { p in
                    Text(p.label).tag(p)
                }
            }
            ColorRow(label: "Foreground", hex: $settings.foregroundHex)
            ColorRow(label: "Background", hex: $settings.backgroundHex)
            Picker("Glyphs", selection: $settings.glyphSet) {
                ForEach(AppSettings.GlyphSet.allCases) { g in
                    Text(g.label).tag(g)
                }
            }
            Picker("Font", selection: $settings.fontName) {
                ForEach(["Menlo", "Monaco", "Courier New", "SF Mono", "Andale Mono"], id: \.self) { f in
                    Text(f).tag(f)
                }
            }
            Picker("Font weight", selection: $settings.fontWeightRaw) {
                ForEach(weightOptions, id: \.0) { opt in
                    Text(opt.1).tag(Double(opt.0.rawValue))
                }
            }
        }
    }

    @ViewBuilder private var edgeBarsSection: some View {
        Section("Edge bars") {
            HStack {
                Text("Width")
                Slider(value: $settings.edgeBarWidth, in: 2...9, step: 1)
                Text("\(Int(settings.edgeBarWidth)) px")
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            HStack {
                Text("Opacity")
                Slider(value: $settings.edgeBarOpacity, in: 0.1...1.0)
                Text(String(format: "%.0f%%", settings.edgeBarOpacity * 100))
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            Toggle("Left bar enabled",  isOn: $settings.leftBarEnabled)
            Picker("Left shows", selection: $settings.leftBarMode) {
                ForEach(AppSettings.EdgeBarMode.allCases) { m in Text(m.label).tag(m) }
            }
            Toggle("Right bar enabled", isOn: $settings.rightBarEnabled)
            Picker("Right shows", selection: $settings.rightBarMode) {
                ForEach(AppSettings.EdgeBarMode.allCases) { m in Text(m.label).tag(m) }
            }
            Toggle("Respect menu bar (auto-inset)", isOn: $settings.edgeBarRespectMenuBar)
            Toggle("Respect Dock (auto-inset)",     isOn: $settings.edgeBarRespectDock)
            HStack {
                Text("Top inset")
                Slider(value: $settings.edgeBarTopInset, in: 0...80, step: 1)
                Text("\(Int(settings.edgeBarTopInset)) pt")
                    .monospacedDigit().frame(width: 56, alignment: .trailing)
            }
            HStack {
                Text("Bottom inset")
                Slider(value: $settings.edgeBarBottomInset, in: 0...80, step: 1)
                Text("\(Int(settings.edgeBarBottomInset)) pt")
                    .monospacedDigit().frame(width: 56, alignment: .trailing)
            }
        }
    }

    @ViewBuilder private var labelsSection: some View {
        Section("Title-bar labels") {
            Toggle("Only main window of each app", isOn: $settings.labelsMainWindowOnly)
            Toggle("Hide on fullscreen windows",    isOn: $settings.labelsHideOnFullscreen)
            Toggle("Divide CPU% by visible window count", isOn: $settings.labelsAttributePerWindow)
            HStack {
                Text("Idle threshold")
                Slider(value: $settings.labelsIdleCPUThreshold, in: 0...10, step: 0.5)
                Text(String(format: "%.1f%%", settings.labelsIdleCPUThreshold))
                    .monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            HStack {
                Text("Opacity")
                Slider(value: $settings.labelOpacity, in: 0.2...1.0)
                Text(String(format: "%.0f%%", settings.labelOpacity * 100))
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }

    @ViewBuilder private var inspectorSection: some View {
        Section("Inspector hotkey (modifier + click)") {
            modifierToggle(label: "⌃ Control", flag: .control,  in: bindingMods())
            modifierToggle(label: "⌥ Option",  flag: .option,   in: bindingMods())
            modifierToggle(label: "⇧ Shift",   flag: .shift,    in: bindingMods())
            modifierToggle(label: "⌘ Command", flag: .command,  in: bindingMods())
            Toggle("Sticky (no auto-dismiss)", isOn: $settings.stickyInspector)
            Text("Tip: double-tap a modifier while the popover is open to pin it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var hudHotkeySection: some View {
        Section("HUD hotkey") {
            Toggle("Enable global hotkey", isOn: $settings.hudHotkeyEnabled)
            modifierToggle(label: "⌃ Control", flag: .control,  in: bindingHUDMods())
            modifierToggle(label: "⌥ Option",  flag: .option,   in: bindingHUDMods())
            modifierToggle(label: "⇧ Shift",   flag: .shift,    in: bindingHUDMods())
            modifierToggle(label: "⌘ Command", flag: .command,  in: bindingHUDMods())
            HStack {
                Text("Key")
                TextField("keyCode", value: Binding(
                    get: { Int(settings.hudHotkeyKeyCode) },
                    set: { settings.hudHotkeyKeyCode = UInt16(max(0, min($0, 127))) }
                ), format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 60)
                Text("(virtual key code; 4 = H)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var accessibilitySection: some View {
        Section("Accessibility & display") {
            Toggle("Respect Reduce Motion", isOn: $settings.respectReduceMotion)
            Toggle("Show token rate (Claude bar)", isOn: $settings.showTokenRate)
            Toggle("Show cost estimate (HUD)",     isOn: $settings.showCostEstimate)
        }
    }

    // MARK: - Theme preview

    private var themePreviewBanner: some View {
        HStack(spacing: 0) {
            // Mini edge bar samples
            previewBar(width: 8, height: 60, mode: .system)
            VStack(spacing: 4) {
                HStack {
                    Text("Window Dressing — preview")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(settings.foregroundColor)
                    Spacer()
                    Text("42%")
                        .font(.system(.caption, design: .monospaced))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(settings.backgroundColor.opacity(0.6))
                        .foregroundStyle(settings.foregroundColor)
                        .cornerRadius(2)
                }
                Text(settings.glyphSet.characters.prefix(28).map { String($0) }.joined(separator: " "))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(settings.foregroundColor.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(settings.backgroundColor.opacity(0.95))
            previewBar(width: 8, height: 60, mode: .claude)
        }
        .frame(height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal)
    }

    private func previewBar(width: CGFloat, height: CGFloat,
                            mode: AppSettings.EdgeBarMode) -> some View {
        ZStack(alignment: .bottom) {
            settings.backgroundColor
            Rectangle()
                .fill(settings.foregroundColor.opacity(0.5))
                .frame(height: height * (mode == .system ? 0.6 : 0.4))
            VStack {
                Circle()
                    .fill(settings.foregroundColor)
                    .frame(width: max(2, width - 2), height: max(2, width - 2))
                    .padding(.top, 3)
                Spacer()
            }
        }
        .frame(width: width)
    }

    // MARK: - Bindings

    private var presetBinding: Binding<AppSettings.ThemePreset> {
        Binding(
            get: { settings.themePreset },
            set: { p in
                settings.applyPreset(p)
            }
        )
    }

    private func bindingMods() -> Binding<NSEvent.ModifierFlags> {
        Binding(get: { settings.inspectorModifiers },
                set: { settings.inspectorModifiers = $0 })
    }

    private func bindingHUDMods() -> Binding<NSEvent.ModifierFlags> {
        Binding(get: { settings.hudHotkeyModifiers },
                set: { settings.hudHotkeyModifiers = $0 })
    }

    private let weightOptions: [(NSFont.Weight, String)] = [
        (.ultraLight, "Ultra Light"),
        (.thin,       "Thin"),
        (.light,      "Light"),
        (.regular,    "Regular"),
        (.medium,     "Medium"),
        (.semibold,   "Semibold"),
        (.bold,       "Bold"),
        (.heavy,      "Heavy"),
        (.black,      "Black")
    ]

    private func modifierToggle(label: String,
                                flag: NSEvent.ModifierFlags,
                                in binding: Binding<NSEvent.ModifierFlags>) -> some View {
        Toggle(label, isOn: Binding(
            get: { binding.wrappedValue.contains(flag) },
            set: { on in
                if on { binding.wrappedValue.insert(flag) }
                else  { binding.wrappedValue.remove(flag) }
            }
        ))
    }
}

private struct ColorRow: View {
    let label: String
    @Binding var hex: String
    var body: some View {
        HStack {
            Text(label)
            ColorPicker("", selection: Binding(
                get: { Color(hex: hex) ?? .matrixGreen },
                set: { hex = NSColor($0).hexString }
            ))
            .labelsHidden()
            TextField("hex", text: $hex)
                .textFieldStyle(.roundedBorder)
                .monospaced()
                .frame(width: 100)
        }
    }
}
