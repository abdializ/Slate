# Slate 0.6.2.1

## Complete Tab Protection Contract & Cancellable Idle Auto-Sleep
- **Real WebKit Page Protection Inspection**: Replaced the stubbed `inspect_protection()` with live, generation-stamped, fail-closed protection signals across every blocker category:
  - **Dirty Forms & Editing**: Passive dirty-input watcher (`input`/`change`) across standard, spare, and Link Peek WebViews plus live DOM inspection for modified `<input>`, `<textarea>`, `<select>`, checkboxes/radios, and focused/edited `contenteditable` editors.
  - **Active Media & Capture**: Live playing/audible `<video>`/`<audio>`, active `MediaStream`, Picture-in-Picture, `cameraCaptureState`/`microphoneCaptureState`, and sticky media permission requests until the next document commit.
  - **Downloads, Dialogs & Fail-Closed Watchdog**: Live active download matching per `WKWebView`, JS dialog tracking (`alert`/`confirm`/`prompt`), monotonic `documentGeneration` counters, and a 1.5 s timeout watchdog that marks unresponsive or opaque pages `uncertain = true` so they are never unloaded.
- **Safe Two-Phase Cancellable Auto-Sleep**: Wired `sleepIdleTabsIfNeeded:` (controlled by **Settings → General → Sleep Idle Tabs**) to asynchronously verify live protection signals before issuing `CloseReason::Discard`, cancelling immediately if the user activates or interacts with the tab.

## Bookmarks Bar Polish & Lag Fix
- **Zero-Lag Show/Hide**: Replaced the frame-by-frame `bookmarksBarHeight` constraint animation (which resized and reflowed `WKWebView` ~24 times per toggle) with a single instant layout pass and a 90 ms GPU opacity fade.
- **Seamless Chrome Color Blending**: Matched `bookmarksBar` unconditionally to the active toolbar chrome color (`syncBookmarksBarAppearance`), cleared `NSScrollView`/`NSClipView` default gray fills, and switched bookmark items to borderless transparent buttons with `barInk`-tinted hover washes across all custom accents, dark/light themes, site colors, and Incognito mode.
