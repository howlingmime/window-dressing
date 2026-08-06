import SwiftUI
import AppKit

/// Edge-bar visual. Two modes: `.system` shows CPU/RAM/net rain + meters,
/// `.claude` shows token-flow rain + a "spend" accent. The two sides of the
/// screen can each pick a mode independently, so a typical setup is
/// left = system, right = Claude.
struct EdgeBarContent: View {
    @ObservedObject var system: SystemMonitor
    @ObservedObject var claude: ClaudeUsageMonitor
    @Bindable var settings: AppSettings
    let mode: AppSettings.EdgeBarMode

    var body: some View {
        GeometryReader { geo in
            ZStack {
                settings.backgroundColor.opacity(0.55)

                // Rain
                MatrixRainView(intensity: settings.respectReduceMotion && reduceMotionOn ? 0 : rainIntensity,
                               color: rainColor,
                               glyphs: settings.glyphSet.characters,
                               fontName: settings.fontName)
                    .allowsHitTesting(false)

                // Foreground meters
                meterStack(in: geo.size)
                    .allowsHitTesting(false)

                // Accent dot at top
                VStack {
                    Circle()
                        .fill(rainColor)
                        .opacity(accentOpacity)
                        .frame(width: max(2, geo.size.width - 2),
                               height: max(2, geo.size.width - 2))
                        .padding(.top, 4)
                    Spacer()
                }
                .allowsHitTesting(false)

                // Net surge flash overlay (system mode)
                if mode == .system && netSurge {
                    settings.foregroundColor.opacity(0.6)
                        .blendMode(.plusLighter)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    // MARK: - Computed visuals

    private var reduceMotionOn: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var rainColor: Color {
        switch mode {
        case .system, .both: return settings.foregroundColor
        case .claude:        return settings.foregroundColor
        }
    }

    private var rainIntensity: Double {
        let s = system.snapshot
        let cpu = min(1.0, s.cpuPercent / 100.0)
        let net = min(1.0, (s.netInBytesPerSec + s.netOutBytesPerSec) / 5_000_000)
        let claudeRecency = claude.snapshot.sessionUpdatedAt.map {
            Date().timeIntervalSince($0) < 30 ? 1.0 : 0.0
        } ?? 0.0
        switch mode {
        case .system:
            return max(0.18, 0.5 * cpu + 0.35 * net + 0.15 * claudeRecency)
        case .claude:
            // Bind rain density to token flow
            let inR = min(1.0, claude.snapshot.inputTokensPerSec / 5_000)
            let outR = min(1.0, claude.snapshot.outputTokensPerSec / 1_000)
            return max(0.18, 0.5 * outR + 0.3 * inR + 0.2 * claudeRecency)
        case .both:
            return max(0.18, 0.35 * cpu + 0.25 * net + 0.4 * claudeRecency)
        }
    }

    private var accentOpacity: Double {
        switch mode {
        case .system, .both:
            return min(1.0, max(0.18, system.snapshot.cpuPercent / 100.0))
        case .claude:
            // Saturate at $1 session cost — most heavy sessions land here
            return min(1.0, max(0.18, claude.snapshot.sessionCostUSD))
        }
    }

    /// True when network throughput is sharply above its baseline. Brief flash.
    private var netSurge: Bool {
        (system.snapshot.netInBytesPerSec + system.snapshot.netOutBytesPerSec) > 2_000_000
    }

    @ViewBuilder
    private func meterStack(in size: CGSize) -> some View {
        switch mode {
        case .system:
            // CPU + RAM, side by side, rising from the bottom
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    meter(fill: system.snapshot.cpuPercent / 100.0,
                          color: settings.foregroundColor)
                    meter(fill: system.snapshot.memoryUsedFraction,
                          color: settings.foregroundColor.opacity(0.7))
                }
                .frame(height: size.height * 0.55)
            }
        case .claude:
            // Input tokens (left half) + Output tokens (right half) as bars
            // Each saturates at a sensible rate so the bars feel responsive.
            let inFill  = min(1.0, claude.snapshot.inputTokensPerSec  / 8_000)
            let outFill = min(1.0, claude.snapshot.outputTokensPerSec / 1_200)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    meter(fill: inFill,  color: settings.foregroundColor.opacity(0.6))
                    meter(fill: outFill, color: settings.foregroundColor)
                }
                .frame(height: size.height * 0.55)
            }
        case .both:
            // Top half = system; bottom half = Claude
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    meter(fill: system.snapshot.cpuPercent / 100.0,
                          color: settings.foregroundColor)
                    meter(fill: min(1.0, claude.snapshot.outputTokensPerSec / 1_200),
                          color: settings.foregroundColor.opacity(0.7))
                }
                .frame(height: size.height * 0.55)
            }
        }
    }

    @ViewBuilder
    private func meter(fill: Double, color: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .bottom) {
                Color.clear
                Rectangle()
                    .fill(color.opacity(0.55))
                    .frame(height: max(0, min(g.size.height, g.size.height * fill)))
            }
        }
    }
}
