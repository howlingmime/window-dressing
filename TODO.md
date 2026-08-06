# TODO

Loose backlog. ✅ = shipped, 🚧 = partial, ⏭ = deferred (with reason).

## Edge bars

- [x] **Bilateral split**: left bar = system (CPU/RAM/net), right bar =
      Claude (input/output tokens, message rate). Each side independently
      selectable as `.system` / `.claude` / `.both` in Settings.
- [ ] Hover-to-expand: hovering an edge bar for ~250 ms opens the HUD;
      moving the cursor off it auto-dismisses.
- [ ] Click-through mode (opt-in setting): bars become decorative and never
      intercept mouse events.
- [x] **Global hotkey to toggle the HUD** (default ⌃⌥⌘H, configurable).
- [x] **Net I/O surge highlight**: bars briefly flash on a network spike.
- [ ] HUD: 60-second rolling sparkline per metric. ⏭ Needs a history buffer
      and a Canvas-based sparkline component — separate small project.
- [x] **Per-screen edge bar enable**: `enabledDisplayIDs` set in Settings;
      bars only built on enabled displays.
- [x] **Reduce-motion**: when system "Reduce motion" is on, rain intensity
      drops to 0 (static glyphs only).

## Per-window CPU labels

- 🚧 **AX move/resize observer fast path**: still polling at 0.4 s. ⏭
      Implementing per-app AX observers is fragile across apps that don't
      fully participate — saving for a focused pass.
- [x] **Main-window-only mode**: optional, one label per app.
- [x] **Auto-hide on fullscreen apps** (`AXFullScreen` attribute).
- [ ] Title-bar-button collision detection. ⏭ Per-browser heuristics, would
      cause more confusion than benefit until each case is hand-tuned.
- [x] **Per-window CPU attribution**: optional "divide by window count".
- [x] **Energy impact** alongside CPU% (now in inspector popover).
- [x] **Auto-fade idle labels** when CPU < configurable threshold.

## Hotkey inspector

- [x] **Sticky mode**: settings toggle for permanent stickiness, *or*
      double-tap any inspector modifier while the popover is open to pin it.
- [x] **App icon in popover header**.
- [x] **Top-N child processes** ranked by CPU.
- [x] **Open Activity Monitor** button (launches the app — there's no public
      API to pre-select a PID).
- [x] **Copy-to-clipboard** button for plain-text summary.
- [x] **Disk I/O rate per process** (via `proc_pid_rusage`).
- [x] **Window count** for the inspected process.

## Telemetry

- ⏭ **Real per-process GPU usage**. Requires either `powermetrics` w/ sudo
      or a privileged helper (SMAppService daemon). Multi-day project that
      also affects how the app is signed/installed; deferred to its own
      focused effort.
- [ ] Per-interface network throughput in the HUD (Wi-Fi vs Ethernet vs
      Thunderbolt) instead of summed.
- [x] **Claude token rate** (30 s rolling window, surfaced in HUD).
- [x] **Estimated cost per session** using a hard-coded price table by model
      prefix; cache-read priced at 10×-cheaper, cache-write at 1.25× input.
- [x] **Aggregate today's spend across all projects** — slow 5-minute scan
      of all jsonl files modified today.
- [x] **Active model detection** from the most recent assistant line.

## Settings & theming

- [x] **Theme presets**: Matrix green, Amber CRT, Cyan Tron, Magenta wire,
      Solarized, Custom.
- [ ] Save/load *user-named* custom presets. (Built-in presets work; saving
      named user variants needs a small list-management UI.)
- [x] **Live preview pane** in Settings — mini edge bar + glyph strip + a
      sample label that updates with theme changes.
- [x] **Edge bar position**: top/bottom inset sliders + respect menu bar /
      Dock toggles.
- [ ] Per-screen color overrides. ⏭ Niche; not adding the settings
      complexity until someone asks twice.
- [x] **Font weight selector**.

## Lifecycle / packaging

- [x] **Launch at login** via `SMAppService.mainApp.register()`. Menu and
      Settings toggle both wire to the same path.
- [ ] **Code-sign so Accessibility permission survives rebuilds**.
      Currently each build invalidates the grant. ⏭ Needs a developer cert
      from the user; ad-hoc signing doesn't help because the signature
      changes per build anyway.
- [ ] `./build-and-install.sh` helper. ⏭ Trivial; will add when codesigning
      is sorted.
- ⏭ Sparkle self-update. External dependency + a feed URL needed.
- [x] **About window** with version + build.
- ⏭ Notarize for distribution. Needs Apple ID + signing identity.

## Robustness

- [ ] Stage Manager / Spaces transitions. ⏭ Investigation required —
      depends on how AX reports windows in Stage Manager pools.
- [ ] Skip AX enumeration for apps that have been unresponsive in last N
      ticks.
- [x] **Throttle ProcessMonitor**: when title-bar labels are running, only
      sample PIDs that own a tracked window. Big drop in idle CPU.
- [ ] Multiple concurrent Claude sessions. ⏭ UX question — show the
      newest? sum across? pick from a menu? Defer until I have an opinion.
- [x] **Recover from corrupt UserDefaults**: defensive readers fall back to
      defaults on each field.
- [ ] Crash log capture under `~/Library/Logs/`.

## Polish

- [ ] Generate real app icon set instead of placeholder. ⏭ Needs an icon
      design pass.
- [x] **Menu bar icon**: SF Symbol `rectangle.split.3x1`, switches to
      `…slash` variant when AX permission is missing.
- [ ] README animated demo. ⏭ Can't capture from here.
- [ ] Settings search field.
- [ ] Settings tab order / keyboard nav audit.

## Stretch / fun

- [ ] Custom glyph sets loaded from a text file.
- [ ] Rain "splash" when a tracked process crosses a CPU threshold.
- [ ] Per-window border outline tinted by that window's CPU bucket.
- [ ] Privacy mode (blank HUD + labels during screen recording).
- [ ] CLI companion: `windowdressing snapshot` JSON.
