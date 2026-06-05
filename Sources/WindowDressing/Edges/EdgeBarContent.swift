import SwiftUI

/// Edge-bar visual: a vertical Matrix rain column whose density/speed/brightness
/// is modulated by current activity. Underneath, two thin vertical bars on the
/// inner edge show CPU and RAM as filled meters. A faint accent at the top hints
/// at Claude session token usage.
struct EdgeBarContent: View {
    @ObservedObject var system: SystemMonitor
    @ObservedObject var claude: ClaudeUsageMonitor
    @Bindable var settings: AppSettings

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Background — near-black so the green pops
                settings.backgroundColor
                    .opacity(0.55)

                // Matrix rain — fills full column
                MatrixRainView(intensity: rainIntensity,
                               color: settings.foregroundColor,
                               glyphs: settings.glyphSet.characters,
                               fontName: settings.fontName)
                    .allowsHitTesting(false)

                // System meters: CPU rising from bottom (left half), RAM from bottom (right half)
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        meter(fill: system.snapshot.cpuPercent / 100.0,
                              height: geo.size.height,
                              color: settings.foregroundColor)
                        meter(fill: system.snapshot.memoryUsedFraction,
                              height: geo.size.height,
                              color: settings.foregroundColor.opacity(0.7))
                    }
                    .frame(height: geo.size.height * 0.55)
                }
                .allowsHitTesting(false)

                // Claude session token accent — a faint dot near the top that
                // brightens with token volume.
                VStack {
                    Circle()
                        .fill(settings.foregroundColor)
                        .opacity(claudeAccent)
                        .frame(width: max(2, geo.size.width - 2),
                               height: max(2, geo.size.width - 2))
                        .padding(.top, 4)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
    }

    /// 0…1 rain density driven by system + claude activity
    private var rainIntensity: Double {
        let s = system.snapshot
        let cpu = min(1.0, s.cpuPercent / 100.0)
        let net = min(1.0, (s.netInBytesPerSec + s.netOutBytesPerSec) / 5_000_000) // 5 MB/s saturates
        let claudeActive = (claude.snapshot.sessionUpdatedAt.map { Date().timeIntervalSince($0) < 30 } ?? false) ? 1.0 : 0.0
        return max(0.18, 0.4 * cpu + 0.35 * net + 0.25 * claudeActive)
    }

    private var claudeAccent: Double {
        // Saturate at 200k tokens (typical heavy session)
        let t = Double(claude.snapshot.totalTokens)
        return min(1.0, max(0.18, t / 200_000.0))
    }

    @ViewBuilder
    private func meter(fill: Double, height: CGFloat, color: Color) -> some View {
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
