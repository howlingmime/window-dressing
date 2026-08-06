import AppKit
import SwiftUI

/// Wider HUD panel summoned by clicking an edge bar. Shows full readable text
/// for the data the edge bars hint at: CPU, RAM, net, Claude session totals,
/// today's Claude activity.
@MainActor
final class HUDWindow: NSPanel {
    private let host: NSHostingView<HUDView>

    init(system: SystemMonitor, claude: ClaudeUsageMonitor, settings: AppSettings) {
        let view = HUDView(system: system, claude: claude, settings: settings)
        host = NSHostingView(rootView: view)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 320),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 320)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present() {
        let size = host.fittingSize
        let w: CGFloat = 320
        let h = max(220, size.height + 16)
        guard let screen = NSScreen.main else { return }
        let f = screen.visibleFrame
        let origin = NSPoint(x: f.maxX - w - 18, y: f.maxY - h - 36)
        setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)
        orderFrontRegardless()
    }

    @objc func dismiss() { orderOut(nil) }

    // Click or right-click anywhere on the HUD dismisses it.
    override func mouseDown(with event: NSEvent)      { dismiss() }
    override func rightMouseDown(with event: NSEvent) { dismiss() }
}

struct HUDView: View {
    @ObservedObject var system: SystemMonitor
    @ObservedObject var claude: ClaudeUsageMonitor
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("System")
            row("CPU",     String(format: "%.1f%%", system.snapshot.cpuPercent))
            row("Memory",  String(format: "%.0f%% (%@/%@)",
                                  system.snapshot.memoryUsedFraction * 100,
                                  formatBytes(system.snapshot.memoryUsedBytes) as NSString,
                                  formatBytes(system.snapshot.memoryTotalBytes) as NSString))
            row("Net ▼",   formatRate(system.snapshot.netInBytesPerSec))
            row("Net ▲",   formatRate(system.snapshot.netOutBytesPerSec))

            Divider().background(settings.foregroundColor.opacity(0.3))

            header("Claude — current session")
            if let proj = claude.snapshot.sessionProject {
                row("Project", proj)
            }
            if let model = claude.snapshot.activeModel {
                row("Model", model)
            }
            row("Messages",   "\(claude.snapshot.sessionMessages)")
            row("Tool calls", "\(claude.snapshot.sessionToolCalls)")
            row("Input",      formatTokens(claude.snapshot.sessionInput))
            row("Cache R",    formatTokens(claude.snapshot.sessionCacheRead))
            row("Cache W",    formatTokens(claude.snapshot.sessionCacheCreate))
            row("Output",     formatTokens(claude.snapshot.sessionOutput))
            row("Total",      formatTokens(claude.snapshot.totalTokens))
            if settings.showTokenRate {
                row("In tok/s",  String(format: "%.0f", claude.snapshot.inputTokensPerSec))
                row("Out tok/s", String(format: "%.0f", claude.snapshot.outputTokensPerSec))
            }
            if settings.showCostEstimate {
                row("Est. cost", String(format: "$%.4f", claude.snapshot.sessionCostUSD))
            }

            Divider().background(settings.foregroundColor.opacity(0.3))

            header("Claude — today")
            row("Sessions",   "\(claude.snapshot.todaySessions)")
            row("Messages",   "\(claude.snapshot.todayMessages)")
            row("Tool calls", "\(claude.snapshot.todayToolCalls)")
            if settings.showCostEstimate {
                row("Spend", String(format: "$%.2f", claude.snapshot.todayCostUSD))
            }
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(settings.backgroundColor.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(settings.foregroundColor.opacity(0.55), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func header(_ text: String) -> some View {
        Text(text)
            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
            .foregroundStyle(settings.foregroundColor)
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(settings.foregroundColor.opacity(0.7))
            Spacer()
            Text(value)
                .foregroundStyle(settings.foregroundColor)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private func formatBytes(_ b: UInt64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .memory
        return f.string(fromByteCount: Int64(b))
    }

    private func formatRate(_ bps: Double) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB]
        f.countStyle = .decimal
        return f.string(fromByteCount: Int64(bps)) + "/s"
    }

    private func formatTokens(_ t: UInt64) -> String {
        switch t {
        case ..<1_000: return "\(t)"
        case ..<1_000_000:
            return String(format: "%.1fK", Double(t) / 1_000)
        default:
            return String(format: "%.2fM", Double(t) / 1_000_000)
        }
    }
}
