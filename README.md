# Window Dressing

A macOS menu-bar agent that decorates your screen with live system + Claude
Code telemetry. Three features:

1. **Per-window CPU labels** — small floating labels that sit just above each
   window's title bar showing that app's current CPU usage. (macOS does not
   allow modifying another app's actual title bar; the labels are independent
   floating panels tracked to each window via the Accessibility API.)
2. **Hotkey + click inspector** — hold the configured modifiers (default
   ⌃⌥) and click any window to pop up a detailed readout: CPU, RAM, threads,
   plus current system load.
3. **Edge bars** — narrow (≤9 px) Matrix-style rain columns pinned to the
   left and right edges of every display. Density/speed reflect CPU + network
   activity; a top accent dot brightens with Claude Code session token usage.
   Click either bar to open a full HUD with readable numbers (CPU/RAM/net,
   current session tokens, today's Claude activity).

Default theme is matrix-green (`#00FF41`) on near-black, monospace
(`Menlo`), half-width katakana glyphs. All of that is configurable in
**Settings…** from the menu-bar item.

## Requirements

- macOS 14 (Sonoma) or newer
- Xcode 16+ (tested with Xcode 26.1.1 / Swift 6.2)
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) — `brew install xcodegen`

## Build & run

```sh
xcodegen generate
xcodebuild -project WindowDressing.xcodeproj \
           -scheme WindowDressing \
           -configuration Release \
           -derivedDataPath build \
           CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO \
           build
open build/Build/Products/Release/WindowDressing.app
```

On first launch you'll be prompted to grant **Accessibility** access in
System Settings → Privacy & Security → Accessibility. The per-window labels
and the inspector hotkey both require it. Edge bars do not.

### Running from the command line

`open` detaches the app, which is fine for daily use. When you want the
app attached to a terminal (to stream stdout/stderr for debugging), run
the binary inside the bundle directly:

```sh
./build/Build/Products/Release/WindowDressing.app/Contents/MacOS/WindowDressing
```

Because WindowDressing is a menu-bar agent (no Dock icon, no main
window), it produces no terminal output on its own — this form is only
useful once you've added `print` / `os_log` calls, or want to see crash
tracebacks.

Other useful one-liners:

```sh
# Build + launch in one shot (Debug config, faster incremental builds)
xcodegen generate && \
xcodebuild -project WindowDressing.xcodeproj -scheme WindowDressing \
           -configuration Debug -derivedDataPath build \
           CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO build && \
open build/Build/Products/Debug/WindowDressing.app

# Kill a running instance (menu-bar apps have no Cmd-Q by default)
pkill -x WindowDressing

# Tail unified-log output emitted by the app
log stream --predicate 'process == "WindowDressing"' --level debug
```

## Configuration

Click the menu-bar icon (`▮`) and choose **Settings…**:

- Toggle each of the three features
- Edge bar width (clamped 2–9 px), opacity, left/right enable
- Foreground / background colors (color picker + hex), glyph set, font
- Title-bar label opacity
- Inspector hotkey — any subset of ⌃ ⌥ ⇧ ⌘ must all be held

Settings persist in `defaults` under `com.omeros.windowdressing`.

## Data sources

- System CPU / RAM: `host_statistics` (mach), `vm_statistics64`
- Network throughput: `getifaddrs` `if_data.ifi_{i,o}bytes` summed across
  non-loopback interfaces, delta per second
- Per-process CPU + RSS + threads: `proc_pidinfo(PROC_PIDTASKINFO)`
- Window enumeration: Accessibility API on each foreground app
- Inspector window identification: `CGWindowListCopyWindowInfo`
- Claude Code session: most recently modified
  `~/.claude/projects/<encoded-cwd>/<sessionId>.jsonl`, parsed incrementally
  for assistant message `usage` objects
- Today's Claude activity: `~/.claude/stats-cache.json`

No network calls. No API keys required.

## Notes / limitations

- The label position polls window frames every ~0.4 s. Dragging a window
  shows the label snap to the new position rather than tracking continuously.
  (Frame-perfect tracking would need AX move/resize observers per window,
  which is doable but adds a lot of fragility around apps that don't
  participate in AX.)
- "CPU %" follows the Activity Monitor convention: 100% per fully-pinned
  core. A process pegging four cores reads 400%.
- The label inserts itself near the top-right of each window. Apps with
  toolbar buttons there (browsers, etc.) may overlap; lower the opacity in
  Settings if it's distracting.
- Clicking the edge bar grabs the click — if you want to interact with
  whatever's underneath that ≤9 px strip, drag from inside the window
  instead.
