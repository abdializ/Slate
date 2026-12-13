# Slate 0.6.2

## Performance & ProMotion Engine Upgrades
- **True 120 Hz ProMotion Web Rendering by Default**: Enabled `pages_120hz` out of the box and updated `SlateFrameRate` to toggle both `PreferPageRenderingUpdatesNear60FPSEnabled` and `WebAnimationsCustomFrameRateEnabled` live across open, adopted, and spare `WKWebView` instances (measured jump from 60.0 fps / 17 ms p95 to **115.5 fps / 9 ms p95** on Apple Silicon ProMotion), while automatically throttling back to 60 Hz when tabs are occluded or Slate is inactive.
- **Pre-Warmed Spare WebView Pool**: Added a single recycled blank `SlateSwipeWebView` + WebKit `_warmInitialProcess` slot (~9.8 MB, 0% idle CPU) per Space data store so New Tab navigations and waking lazy background tabs skip cold XPC WebContent startup; automatically evicted under memory pressure and disabled in Incognito.
- **Hardened Native DNS + TLS Preconnect**: Added main-frame-only 80 ms hover-intent preconnect (`https://` only) and omnibox top-hit preconnect via WebKit's native `_preconnectToServer:`, with 15 s origin deduplication, ad/tracker filtering, strict blocking of localhost/LAN/private IP/cloud metadata hosts and embedded credentials, and full disable in Incognito.

## Opener-Aware Tab Logic & Zero-RAM Background Link Tabs
- **Adjacent Sibling-Chain Insertion**: Opening links from a page (`target="_blank"`, `window.open()`, `⌘+Click`, middle-click, Link Peek promotion, and Split View links) now inserts directly next to the source tab in sibling-chain order instead of jumping to the bottom. Links from pinned tabs land at the top of the unpinned list; links from grouped tabs inherit and auto-expand their group.
- **0 MB Lazy Background Tabs**: `⌘+Click` and middle-click open links in the background next to the current tab without stealing focus and at **0 MB WebKit RAM / 0% CPU** until you click them.
- **Smart Close Focus**: Closing an active child tab advances to the next sibling from the same opener, then previous sibling, then returns focus to the opener tab. Manual drag-reordering detaches the opener chain.

## Top Omnibox, Bookmarks Bar & PiP Fixes
- **Instant Top Omnibox Typing, Selection & Copy/Paste**: Fixed AppKit's `controlTextDidBeginEditing:` overwriting the first typed character or `⌘V` paste, removed async `selectAll:` races, and expanded the full `https://...` URL synchronously on focus. Single-click, double-click from unfocused, or triple-click anytime cleanly selects the full URL for instant typing, `⌘C`, or `⌘V`.
- **Bookmarks Bar Fix**: Fixed **Show Bookmarks Bar** (`⇧⌘B` / sidebar bookmark button) opening blank when initially hidden, fixed `NSScrollView`/`NSStackView` constraints, repaired bookmark favicon matching (`hostIcons`), and added a clean empty-state hint.
- **New Tab Background PiP Leak Fix**: Prevented background Picture-in-Picture tabs from leaking behind the New Tab page (`syncBrowserOcclusion` + opaque `SlateHomeScroll` surface).
- **Updated System Specs**: Replaced comparative cards in **Settings → About → System Specs** (`SlateSpecsPanel`) and `README.md` with Slate's verified standalone Apple Silicon system specs.
