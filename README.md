# Slate




**A native Mac browser built around the cost of keeping tabs open.**

Slate is for people who keep a large browsing workspace and move between a few active pages. Its central goal is to reduce the resources that workspace needs while keeping active work responsive and under the user's control.

The project centers on **tab lifecycle and resource use**: a saved tab can exist without a loaded page, a loaded page can survive workspace switches, and unloading is an explicit decision with clear consequences. The browser uses AppKit and the system WebKit engine on Apple Silicon, with browsing data stored locally.

## Why Slate exists

The workload that guides Slate is simple: keep 20–30 tabs available, work in a few, move between them quickly, and return to the others when needed. The questions that matter are how many pages must stay live, how much memory the whole browser uses, how quickly a page returns, and what state survives the transition.

Slate approaches that workload through three design choices:

- **Separate the tab list from loaded pages.** Saved tabs retain their identity, address, title, grouping, and Keep loaded preference. Restart restores the tab list and loads the selected workspace; other pages load when selected. Users can unload a page while retaining its tab.
- **Keep active pages intact while switching.** Moving between loaded tabs and split groups reuses their existing WebKit views. The tested switching path preserves edited forms and in-page state. PiP uses the existing page's media session, and its lifecycle is coordinated with the selected workspace.
- **Keep the browser shell small and local.** Slate uses native macOS UI and the system rendering engine, so it does not bundle a separate Chromium runtime. Browser state and content-blocking preferences are stored locally; saved passwords use macOS Keychain.

Split tabs, vertical tabs, spaces, and PiP are ways to use that foundation. The project should earn its place through resource use, page continuity, and predictable behavior in a small native application.

## Tab Lifecycle, Protection & Automatic Sleep

Slate separates logical tab metadata from live WebKit renderers, restores sessions lazily, reuses live views across workspace/split switches, and supports **safe, cancellable automatic idle tab unloading** (configurable in **Settings → General → Sleep Idle Tabs**: Off / 5 min / 10 min / 30 min / 1 hr / 2 hr, default 10 min; tightened automatically under macOS Warning/Critical memory pressure).

Before unloading any idle background tab, Slate runs a **two-phase live protection check** (`inspect_protection`) that fails closed on uncertain or timed-out renderers (1.5 s watchdog) and strictly protects any tab with:
- **Unsaved editing or interaction** (dirty `<input>`, `<textarea>`, `<select>`, focused/modified `contenteditable`, or sticky `page_interacted` state)
- **Active media or PiP** (playing/audible `<video>`/`<audio>`, active `MediaStream`, or Picture-in-Picture)
- **Camera/microphone capture or media permission prompts**
- **Active downloads** (`SlateDownloadManager` source webview tracking)
- **Open JavaScript dialogs** (`alert` / `confirm` / `prompt`) or in-flight navigations
- **Pinned tabs, Split View partners, detached windows, or user-marked Keep Loaded tabs**

Clicking or activating a tab immediately cancels any in-flight protection check or pending discard. Manual unload warns that page history and scrolling may be lost; restoring a sleeping tab reloads its URL while retaining its title, group, zoom, and sidebar position.

## System Specs & Measured Performance

Measured on an Apple M3 Pro Mac (18 GiB RAM, macOS, fresh profile) on the current native AppKit + WebKit + Swift release build:

| Category | Metric | Slate |
| --- | --- | ---: |
| **Footprint** | App bundle on disk | **12 MB** |
| **Memory** | 1-tab total footprint (incl. pre-warmed spare tab) | **234 MiB** |
| **Memory** | 12 heavy tabs loaded | **515 MiB** (+25.5 MiB/tab) |
| **Memory** | Lazy background link tabs (`⌘+Click` / middle-click) | **0 MB / 0% CPU until clicked** |
| **Rendering** | ProMotion / Canvas frame rate | **115.5 fps** (p95 9 ms) |
| **Responsiveness** | First window on screen | **117.5 ms** |
| **Responsiveness** | Cold launch to first page | **766–897 ms** |
| **Responsiveness** | 12-tab burst load | **422.8 ms** |
| **Efficiency** | Idle CPU (12 tabs open, 8 s window) | **0.98%** |
| **Efficiency** | Active OS threads (12 tabs open) | **69 threads** |
| **Compute** | JavaScript compute (JSON / Sort / RegExp) | **63 ms** |
| **Compute** | Float64 matrix math + prime sieve | **21 ms** |
| **Compute** | WebCrypto SHA-256 throughput | **2.13 GB/s** |

Slate runs 120 Hz ProMotion web rendering out of the box (automatically throttling to 60 Hz when a tab is occluded or the app is inactive), keeps a single 9.8 MB / 0% CPU pre-warmed spare WebView that releases immediately under memory pressure, and uses hardened native DNS/TLS preconnect (disabled in Incognito and blocked on local/private networks). See [detailed workspace benchmarks](docs/BENCHMARKS.md) and [resource lifecycle and safety](docs/RESOURCE_SAFETY.md) for methodology and boundaries.

The next milestone is extending the automated benchmark suite to mixed-origin real sites, longer multi-hour sessions, and end-to-end visual frame latency.

## Everyday browsing

Slate includes horizontal and vertical tabs, persistent split groups, [Spaces](docs/SPACES.md), [Tab Groups](docs/TAB_GROUPS.md), [Link Peek](docs/PEEK.md), native [Slate AI](docs/SLATE_AI.md) (`⌘⇧A`, zero-WebView drawer with live page/transcript context, Mac file/PDF/screenshot uploads, document export, and local memory), an enhanced [Omnibox](docs/OMNIBOX.md) (instant calculator/unit converter, `!bangs`, site search, and Switch to Tab), dedicated [History](docs/HISTORY.md) (`slate://history`, `⌘Y`) with granular single/batch/time-range deletion, instant native Picture-in-Picture, bookmarks, downloads, and local content blocking (including WebKit-hardened Twitch stream ad blocking). WebKit tabs automatically throttle background refresh rate and muted autoplay feeds to reduce idle energy use, lock viewport scroll edges cleanly against loose overscroll, and resolve raster PNG favicons via multi-candidate fallback loading.

## Build

Requirements: Apple Silicon Mac, Xcode command-line tools, CMake 3.21 or later, and Python 3. Node.js is optional for the JavaScript fixture tests.

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j 4
open build/platform/macos/Slate.app
```

No Chromium SDK is required. The signing script uses a local Apple Development identity when available and an ad-hoc signature otherwise. Certificates and provisioning profiles are not included.

## Updates

Slate 0.2.0 adds **Slate → Check for Updates…** and automatic update controls in
**Settings → About**. Updates install inside the app; routine results appear in
Settings without an OK popup. The signed release feed must be published to
activate delivery. See [release setup and verification](docs/UPDATES.md).

## Tests

```sh
ctest --test-dir build --output-on-failure
```

The current macOS build has 34 automated tests (including C++ unit tests, security hardening, and optional Node.js fixture tests). Native workspace regressions use a separate verification build:

```sh
cmake -S . -B build-verify -DCMAKE_BUILD_TYPE=Release -DSLATE_ENABLE_VERIFY=ON
cmake --build build-verify -j 4
python3 scripts/verify_split_switch.py --app build-verify/platform/macos/Slate.app
python3 scripts/verify_split_switch.py --app build-verify/platform/macos/Slate.app --followup
python3 scripts/verify_fullscreen_controls.py --app build-verify/platform/macos/Slate.app
```

The verification command runner is disabled by default. Regression runs use fresh temporary browser data and local fixture pages. The split/PiP checks passed locally; authenticated Max playback has not been verified, and integrated stream ads may still appear.

## Privacy and security

This repository contains application source, public filter lists, and synthetic test fixtures. It excludes personal browser data, cookies, saved passwords, API keys, signing certificates, local build artifacts, and historical development logs. Security features and their tests remain part of the application.

The browser stores personal browsing data locally at runtime. Keep local browser profiles and signing material outside Git. See [security architecture](docs/SECURITY.md), [Slate AI](docs/SLATE_AI.md), [password storage](docs/PASSWORDS.md), [Apple Passwords and passkeys](docs/APPLE_PASSWORDS.md), and [ad-block architecture](docs/ADBLOCK_MEDIA_ARCHITECTURE.md) for implementation details.

## Source layout

- `core/`: tabs, navigation, credentials, resources, and library models.
- `engine/`: WebKit integration, media monitoring, and content rules.
- `platform/macos/`: native browser UI and OS integrations.
- `filtering/`: filter engine and bundled lists, with attribution in `filtering/lists/NOTICE.txt`.
- `tests/`: unit tests and synthetic browser fixtures.
- `scripts/`: build, signing, and verification helpers.
- `docs/`: architecture and feature documentation.

## License

Original Slate source is available under the [MIT license](LICENSE). Bundled EasyList and EasyPrivacy filter data retain their separate terms in [filtering/lists/NOTICE.txt](filtering/lists/NOTICE.txt). The optional flower media fixtures are CC0, as noted in [tests/fixtures/README.md](tests/fixtures/README.md).
