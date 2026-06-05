import SwiftUI
import AppKit

struct SettingsView: View {
    @Bindable var settings: AppSettings
    var onChange: () -> Void

    var body: some View {
        Form {
            Section("Features") {
                Toggle("Per-window CPU labels", isOn: $settings.showTitleBarLabels)
                Toggle("Edge bars",              isOn: $settings.showEdgeBars)
                Toggle("Hotkey + click inspector", isOn: $settings.inspectorEnabled)
            }

            Section("Edge bars") {
                HStack {
                    Text("Width")
                    Slider(value: $settings.edgeBarWidth, in: 2...9, step: 1)
                    Text("\(Int(settings.edgeBarWidth)) px").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                HStack {
                    Text("Opacity")
                    Slider(value: $settings.edgeBarOpacity, in: 0.1...1.0)
                    Text(String(format: "%.0f%%", settings.edgeBarOpacity * 100))
                        .monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Toggle("Left edge",  isOn: $settings.leftBarEnabled)
                Toggle("Right edge", isOn: $settings.rightBarEnabled)
            }

            Section("Theme") {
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
            }

            Section("Title bar labels") {
                HStack {
                    Text("Opacity")
                    Slider(value: $settings.labelOpacity, in: 0.2...1.0)
                    Text(String(format: "%.0f%%", settings.labelOpacity * 100))
                        .monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }

            Section("Inspector hotkey") {
                ModifierPickerRow(label: "⌃ Control", flag: .control,  flags: bindingFlags())
                ModifierPickerRow(label: "⌥ Option",  flag: .option,   flags: bindingFlags())
                ModifierPickerRow(label: "⇧ Shift",   flag: .shift,    flags: bindingFlags())
                ModifierPickerRow(label: "⌘ Command", flag: .command,  flags: bindingFlags())
                Text("Hold the selected keys and click any window to inspect.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.bottom, 4)
        .onChange(of: settings.showTitleBarLabels) { _, _ in onChange() }
        .onChange(of: settings.showEdgeBars)       { _, _ in onChange() }
        .onChange(of: settings.inspectorEnabled)   { _, _ in onChange() }
        .onChange(of: settings.edgeBarWidth)       { _, _ in onChange() }
        .onChange(of: settings.edgeBarOpacity)     { _, _ in onChange() }
        .onChange(of: settings.leftBarEnabled)     { _, _ in onChange() }
        .onChange(of: settings.rightBarEnabled)    { _, _ in onChange() }
        .onChange(of: settings.foregroundHex)      { _, _ in onChange() }
        .onChange(of: settings.backgroundHex)      { _, _ in onChange() }
        .onChange(of: settings.glyphSet)           { _, _ in onChange() }
        .onChange(of: settings.fontName)           { _, _ in onChange() }
        .onChange(of: settings.labelOpacity)       { _, _ in onChange() }
        .onChange(of: settings.inspectorModifiersRaw) { _, _ in onChange() }
    }

    private func bindingFlags() -> Binding<NSEvent.ModifierFlags> {
        Binding(get: { settings.inspectorModifiers },
                set: { settings.inspectorModifiers = $0 })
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

private struct ModifierPickerRow: View {
    let label: String
    let flag: NSEvent.ModifierFlags
    @Binding var flags: NSEvent.ModifierFlags
    var body: some View {
        Toggle(label, isOn: Binding(
            get: { flags.contains(flag) },
            set: { on in
                if on { flags.insert(flag) } else { flags.remove(flag) }
            }
        ))
    }
}
