# Slate Link Peek

> **File notes:** Describes Slate's native Link Peek overlay, Genie entrance/dismissal motion, fixed-viewport scaling, trackpad pinch gestures, and zero-reload tab promotion.

Link Peek lets you preview any link in a floating native card right over the current page without losing your place or cluttering your tab list.

## Opening Link Peek

- **Shift + Click** any HTTP or HTTPS link on a page (enabled by default in **Settings → General → Link Peek**).
- **Right-click → Peek Link** on any link in a web page.
- **Pinned Tab External Links** (optional in **Settings → General → Link Peek**): clicking a cross-site link inside a pinned tab opens it in Link Peek instead of navigating the pinned tab away.

## Motion and Layout

- **Genie Warp In & Out:** Opening a Peek warps the card smoothly out of the clicked link coordinates using a runtime-validated Core Animation mesh (`SlatePeekMesh`) driven by a critically damped spring at the display's native refresh rate (up to 120 Hz on ProMotion displays). Dismissing the Peek retraces cleanly back into the link. If the mesh runtime is unavailable, Slate falls back smoothly to a spring zoom; with macOS **Reduce Motion** enabled, Peek uses clean opacity fades.
- **Fixed-Viewport Scaling & Zero-Reflow Promotion:** The peeked `WKWebView` is laid out from frame 1 at the exact full tab viewport size and scaled uniformly inside the Peek card. Mouse clicks, hovers, and scroll wheel events are remapped through the inverse transform so interaction lands accurately on the scaled page.
- **Zero-Reload Tab Handoff:** Promoting a Peek to a full tab (`⌘O`, expand button, or spreading two fingers on the trackpad) smoothly expands the card to full tab size and adopts the live `WKWebView` directly into the new tab — preserving scroll position, form inputs, navigation history, and active media with no reload or resize reflow.

## Controls & Gestures

- **Trackpad Pinch:** Spread fingers (`+0.30`) to promote seamlessly to a full tab; pinch closed (`-0.25`) to dismiss back into the link; release in between to spring back to rest.
- **Header Controls:** Back (`⌘[`), Forward (`⌘]`), site favicon + hostname breadcrumb, Copy Link, Open in Split View (`⌥⌘O`), Open as Tab (`⌘O`), and Close (`Esc` or `⌘W`).
- **Scrim & Context:** Clicking the dimmed scrim outside the card, pressing `Esc` or `⌘W`, or switching Spaces dismisses Link Peek cleanly. Command-clicking a link inside a Peek opens it in a new tab.
