<p align="center">
  <img src="assets/app_mark.png" width="96" alt="EgressNest">
</p>

<h1 align="center">EgressNest</h1>

<p align="center">
  <a href="README.md">简体中文</a> · English
</p>

<p align="center">
  A multi-port proxy workbench built for multi-account / multi-instance apps:
  one subscription, many local ports, one fixed egress per port.<br>
  Flutter · Windows first (Android / macOS / Linux scaffolds generated, not yet verified one by one)
</p>

## Multi-port use case

![Multi-port use case: MuseIsle accounts each bound to a local port, EgressNest multi-instance fixed egress on the right](docs/images/museisle-multi-port.png)

> EgressNest was built for **[MuseIsle](https://github.com/Yu-jq/museisle) and similar apps that need multi-port proxies**:
> these apps run many accounts / instances at once, and each account needs its own
> independent, stable egress IP — they cannot share one proxy port, and egresses must never cross.
>
> How it works (screenshot above): in MuseIsle's proxy pool on the left, each account
> is bound to a local port (`socks5h://127.0.0.1:17890`, `17891`, `17892`, …);
> EgressNest multi-instance mode on the right picks a regional node per port and
> verifies each port's egress IP and egress type for real. Accounts stay egress-isolated,
> the egress-IP exclusivity switch keeps ports from colliding on the same egress,
> and a failed port refuses connections instead of silently falling back to a direct
> connection that would expose your real IP.
> Account names, subscription names and egress IPs in the screenshot are redacted.

![Multi-instance overview: port summary, site connectivity and per-port profiles](docs/images/multi-port.png)

## Why

Ordinary proxy clients have one local port and one current node. For apps like
MuseIsle that run many accounts / instances in parallel, each needing a fixed,
independent egress, a single proxy port forces every account through the same
egress — isolation is impossible — while running several clients makes them fight
over the system proxy.

EgressNest makes this a first-class citizen:

- **Multi-instance mode**: each instance = one independent [mihomo](https://github.com/MetaCubeX/mihomo) kernel process + one local port + its own node selection.
  Hong Kong port, Japan port, Singapore port… run side by side without interfering,
  with egress verified and shown per port.
- **Single-port mode**: one kernel, one port (default `27890`), whole-subscription switching
  (nodes + proxy groups + rules + rule-providers + DNS switch together) — minimal setup for everyday browsing.
- Switch between the two modes in one click on the overview page; they run mutually
  exclusively and never grab the system proxy.

## Features

### Multi-instance (fixed egress)

- Per-port profiles with four sources: region pool / single node / original rules / custom rule set.
  Fixed-egress ports don't run the subscription's original rules — all traffic entering
  a port goes through that port's node, so the egress is predictable
- Egress-IP exclusivity switch: when ports collide on the same egress IP, unlocked ports
  automatically move to the next node and re-verify
- Batch port retest: one click re-verifies egress IP / connectivity / latency through each
  port itself, with limited concurrency and per-port progress
- Egress type labels: datacenter / residential / mobile network (IP-database labels,
  for reference only, may be wrong)
- Manually locked nodes are never pushed away by auto-switching; dead nodes auto-unlock
  after repeated failures and switch to a working node in the same region
- PAC routing: send different sites to different ports by domain, named domains prefer
  fixed ports; if the target port isn't running, matching domains are refused — no direct leak
- Port summary, global traffic peak chart, per-port live rates and cumulative traffic

### Single port (whole subscription)

![Single-port mode: whole subscription and AUTO selection](docs/images/single-port.png)

- Whole-subscription import and switching: proxy groups, rules, rule-providers and DNS
  take effect with the subscription; your custom rule overlay and per-group selections
  are remembered per subscription and restored when you switch back
- Node list bound to the current subscription; full TCP-knock latency scan on start
- Persistent AUTO selection: once enabled it re-checks periodically and switches on
  failure, survives page switches and restarts, and only exits when you manually pick
  a specific node (which is clearly indicated)
- Rule / global routing modes; egress IP, country flag and egress type shown automatically

### Probes and speed tests (metrics kept separate, never mixed)

- **Node latency**: TCP knock to the node server, same magnitude as router-backend tests
- **Site time**: full DNS + TLS + HTTPS first-byte through the local port, median of warm connections
- **Hybrid probe**: knock-based ranking day to day; before switching, a full `generate_204`
  confirms real egress — only then does it switch. Full probes are low-frequency with
  jitter and failure backoff, never hammering sites
- Customizable site-connectivity list (nine sites by default) with adjustable refresh
  interval; the check cycle and last results persist across pages — returning to the
  overview doesn't reset the timer or retest immediately
- Download speed test through a chosen port with a real download; custom URLs with saved presets

### More

- Subscription library: links / local YAML in one place, with local copies, updates,
  health and traffic info
- Connection monitor: target, rule, chain, process, up/down traffic, keyword filter,
  disconnect one or all
- Tray icon colored by state (stopped gray / single-port blue / multi-port green /
  takeover purple / starting yellow-blink / error red); close-to-tray, single-instance recall
- System-proxy takeover off by default; when on, the switch, copy, PAC and the actual
  registry value all agree; turning it off restores the original value and never fights
  other proxy apps
- Simplified Chinese / Traditional Chinese / English; dark / light / follow system
- Minimum window 690×690, responsive layout

## Quick start

### Installer (Windows)

Download `EgressNest-<version>-setup.exe` from Releases and double-click to install
(no admin needed; installs to `%LOCALAPPDATA%\Programs\EgressNest`;
uninstalling keeps subscriptions and instance config under `%APPDATA%\egress-nest`).
The installer is unsigned — choose "Run anyway" if SmartScreen prompts.

### Upgrading from the pre-rename version

- The old version lived in a folder named after the old project under
  `%LOCALAPPDATA%\Programs` (or possibly Program Files). The installer recognizes it,
  installs to the new `%LOCALAPPDATA%\Programs\EgressNest`, and **automatically removes
  the old folder, old shortcuts, old registry entries and old autostart value** — no duplicate installs;
- Subscriptions, settings and port profiles live in `%APPDATA%`: on first launch the new
  version copies the old data folder (named after the old project) to
  `%APPDATA%\egress-nest\data`, **leaving the old folder untouched** — delete it yourself
  once the new version checks out;
- The old autostart entry is migrated to the new value name (pointing at the new exe);
  no need to set it up again.

### Usage

1. Add a subscription (link or local YAML) on the Subscriptions page in the sidebar
2. Multi-instance: create a port per account / instance, pick a region pool or node, start it;
   in apps like MuseIsle, bind each account to one local port in the proxy pool,
   e.g. `socks5h://127.0.0.1:<port>` (or `http://127.0.0.1:<port>`) — egresses never cross
3. Single port: pick a subscription, start it, set your proxy to `http://127.0.0.1:27890`
4. For per-site routing use the PAC address from the Rules page; egress and connectivity
   live on the overview page

## Building from source

Requirements: Flutter (Dart SDK ^3.14.4) and the Windows desktop toolchain (Visual Studio C++).

```powershell
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

Artifacts land in `build\windows\x64\runner\Release\`. The kernel binary is not in the repo:
download the Windows amd64 build from [MetaCubeX/mihomo releases](https://github.com/MetaCubeX/mihomo/releases),
rename it to `mihomo.exe`, and put it in the artifact's `bin\` folder before distributing.

> MSBuild may fail to read intermediates from paths containing non-ASCII characters.
> Build from an ASCII path, or point a directory junction (`mklink /J`) at one.

End-to-end tests need a real kernel and a local subscription, passed via environment
variables (never hard-code personal paths):

```powershell
$env:MPH_KERNEL = "build\windows\x64\runner\Release\bin\mihomo.exe"
$env:MPH_TEST_SUB = "C:\path\to\your-subscription.yaml"
flutter test test\e2e_kernel_test.dart
```

To build the installer: copy the Release folder to an ASCII staging directory, then
compile `installer\setup.nsi` with NSIS.

## Project layout

```
lib/
  main.dart            Entry: config loading, theme, window
  app_state.dart       State hub: instance lifecycle, probes, speed tests, single port
  store.dart           Local persistence (%APPDATA%\egress-nest\data)
  config_gen.dart      Per-instance mihomo config generation
  sub_package.dart     Whole-subscription parsing (groups / rules / DNS)
  pool.dart            Region-pool detection and node classification
  pac.dart             PAC generation
  kernel.dart          Kernel process hosting and REST calls
  net_knock.dart       TCP-knock latency
  models.dart          Data models
  l10n*.dart           Trilingual copy
  design/              Design tokens and theme
  platform/            Tray, system proxy, autostart, etc.
  ui/                  Pages and components
assets/                Icons and fonts (Inter / JetBrains Mono)
design/icon/           World-tree icon sources
docs/images/           README images
installer/setup.nsi    NSIS installer script
test/                  Unit / smoke / end-to-end tests
tool/                  Dev probes and screenshot scripts (not runtime deps)
windows/               Windows runner (tray, single instance, window)
android/ macos/ linux/ Other platform scaffolds
```

## Security notes

- All proxy ports listen on `127.0.0.1` only — never exposed to LAN or the internet
- System-proxy takeover is off by default; it's an explicit switch and restores the
  original value when turned off
- Fail-closed, never direct: if a port isn't up or its node is unavailable, connections
  are refused instead of silently falling back to a direct connection that exposes your real IP
- Subscription links and node credentials live only in `%APPDATA%\egress-nest` on your
  machine and are never uploaded; redact subscription domains and egress IPs before
  filing issues or sharing screenshots
- Kernel control ports use a random secret and are reachable only locally

## License

Released under the [GNU General Public License v3.0](LICENSE).
Bundled third-party components (mihomo kernel, Flutter runtime, fonts, …) and their
sources are listed in [NOTICE.md](NOTICE.md). This project is not affiliated with MetaCubeX.
