# Slate Link Peek

> **File notes:** Describes Slate's native Link Peek overlay, Genie entrance/dismissal motion, fixed-viewport scaling, trackpad pinch gestures, and zero-reload tab promotion.

Link Peek lets you preview any link in a floating native card right over the current page without losing your place or cluttering your tab list.

## Opening Link Peek

- **Shift + Click** any HTTP or HTTPS link on a page (configurable to **Option + Click** or **Off** in **Settings → General → Link Peek**), including single-page apps, SVG links, and shadow DOM links.
- **Option + Shift + Click** (or **Option + ⌘ + Click**) opens any link directly in **Split View** beside the current tab.
- **Right-click → Peek Link** on any link in a web page (opens smoothly from the right-clicked link coordinates).
- **Pinned Tab External Links** (enabled by default in **Settings → General → Link Peek**): clicking a cross-site link inside a pinned tab opens it in Link Peek instead of navigating the pinned tab away.

## Motion and Layout

- **Genie Warp In & Out:** Opening a Peek warps the card smoothly out of the clicked link coordinates using a runtime-validated Core Animation mesh (`SlatePeekMesh`) driven by a critically damped spring at the display's native refresh rate (up to 120 Hz on ProMotion displays). Dismissing the Peek retraces cleanly back into the link. If the mesh runtime is unavailable, Slate falls back smoothly to a spring zoom; with macOS **Reduce Motion** enabled, Peek uses clean opacity fades.
- **Fixed-Viewport Scaling & Zero-Reflow Promotion:** The peeked `WKWebView` is sized to the exact full tab viewport before its initial request loads and scaled uniformly inside the Peek card. Mouse clicks, hovers, drags, and scroll wheel events are remapped through the inverse transform so interaction lands accurately across the entire scaled page.
- **Zero-Reload Tab Handoff:** Promoting a Peek to a full tab (`⌘O`, expand button, or spreading two fingers on the trackpad) or directly into Split View (`⌥⌘O` or the Split button) adopts the live `WKWebView` directly into the new tab inside a single Core Animation commit — preserving scroll position, form inputs, navigation history, shields, and active media with no reload, reflow, or flicker, and inheriting the source tab's Tab Group when applicable.

## Controls & Gestures

- **Trackpad Pinch:** Spread fingers (`+0.30`) to promote seamlessly to a full tab; pinch closed (`-0.25`) to dismiss back into the link; release in between to spring back to rest.
- **Header Controls:** Back (`⌘[`), Forward (`⌘]`), Reload (`⌘R`), PNG-first site favicon + hostname breadcrumb, Copy Link, Open in Split View (`⌥⌘O`), Open as Tab (`⌘O`), and Close (`Esc` or `⌘W`).
- **Scrim & Context:** Clicking the dimmed scrim outside the card, pressing `Esc` or `⌘W`, switching tabs/Spaces, or closing the source tab dismisses Link Peek cleanly and restores keyboard focus to the active page. Command-clicking a link inside a Peek opens it in a new tab.
