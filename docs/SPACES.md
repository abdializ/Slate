# Slate Spaces

> **File notes:** Describes workspace organization, per-space visual identity, tab and group parking, shared versus isolated website storage, and sidebar switching controls.

Spaces let you separate browsing contexts (such as Personal, Work, Study, or Research) inside a single native Slate window without juggling multiple browser profiles or windows.

## Identity and Visual Language

Each Space has its own name, curated SF Symbol icon, optional downloads folder, and one of Slate's 10 quiet chrome accents (`slate`, `graphite`, `sand`, `sky`, `sage`, `rose`, `mauve`, `coral`, `peach`, `marigold`) or a custom tint.

- **Per-Space Chrome Accent:** By default, switching Spaces smoothly adapts the window backdrop, sidebar tint, Space title indicator dot, and active footer plate to that Space's accent. Enable **Spaces Follow Global Appearance** in **Settings → Spaces** to use one shared accent across every Space instead.
- **New Space Sheet:** Pressing `⌃N` or clicking `+` in the Space switcher opens a native frosted sheet with a live Space preview card, name input, 12-icon SF Symbol selector, 10-accent palette, and cookie isolation controls.

## Switching, Reordering, and Moving Tabs

- **Keyboard & Gestures:** Jump directly to Spaces 1–9 with `⌃1`–`⌃9`, cycle with `⌃{` / `⌃}`, or swipe horizontally across the sidebar trackpad surface with a smooth spring transition.
- **Sidebar Footer Switcher:** Displays Space icons in a centered row (automatically collapsing to compact dots when space is tight) alongside a quick `+` button. You can hide the footer switcher in **Settings → Spaces**.
- **Drag to Reorder:** Drag any Space icon horizontally in the sidebar footer to reorder your Spaces; shortcuts (`⌃1`–`⌃9`) update immediately.
- **Move Tabs Across Spaces:** Drag any non-private tab from the sidebar and drop it onto another Space icon in the footer, or right-click a tab and choose **Move Tab to Space**.
- **Per-Space Context Menu:** Right-click any Space icon or the Space title pill to rename it, pick an icon or accent, set its downloads folder, open **Space Settings…**, move it left/right, or delete it.

## Lifecycle, Tab Groups, and Website Storage

When switching away from a Space, Slate pauses playing media, closes outgoing WebKit page instances to keep memory and idle CPU low, and parks both the Space's tab list and its tab groups (titles, colors, memberships, and collapsed state) to `spaces.json`. Switching back restores the full tab and group structure. Split View pairs stay local to their active Space.

- **Shared or Isolated Sign-Ins:** A new Space can share cookies and sign-ins with the primary Space, share cookies with another existing isolated data group, or start signed out in its own persistent `WKWebsiteDataStore`.
- **Safe Data Erasure:** Clearing a Space's website data or deleting an isolated Space removes its dedicated `WKWebsiteDataStore` only when no remaining Space shares that data group. Bookmarks and history remain preserved.

## Settings Management

**Settings → Spaces** provides a dedicated management view with a Space selector bar, Space identity header, inline name editing, icon and accent pickers, per-Space downloads folder selection, global Space preferences (default Space, switcher visibility, global accent override), and per-Space data clearing or deletion.
