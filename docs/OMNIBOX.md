# Slate Omnibox & Search

Slate's omnibox combines URL navigation, multi-token history/bookmark/tab ranking, instant inline tools, site-scoped search, and native AppKit interaction into a single keyboard-first surface.

## Architecture

- **Swift Search & Ranking Core** (`platform/macos/search/`):
  - `Address.swift` — URL fixup heuristics (HTTP/HTTPS, localhost, IPv4/IPv6, local domains `.local`/`.test`/`.internal`/`.lan`, single-label `host:port` and trailing-slash intranet hosts, spaced URLs, `javascript:` paste stripping, `Paste and Go` / `Paste and Search` classification, and `⌃↩` `.com` wrapping).
  - `Omnibox.swift` — Unified ranking engine (`SlateOmniboxServices.suggestions`) combining visited history, bookmarks, open tabs, fuzzy browser actions, Quick Create, inline calculations, `!bangs`, forced `?` search, and remote engine suggestions (up to 8 deduplicated rows).
  - `Calculator.swift` — Pure Swift arithmetic evaluator (`+ - * / ^ % ! ()`, functions, constants, `15% of 240`, comma-grouped numbers) and unit converter (length, mass, volume, time, data, speed, temperature).
  - `Shortcuts.swift` — Built-in `!bang` shortcuts (leading or trailing `!trigger`, plus user-defined keywords) and Quick Create shortcuts (`new doc`, `new sheet`, `new repo`, `new notion`, `new figma`, `new linear`, etc.).
  - `SiteSearch.swift` — Built-in and OpenSearch-learned site shortcuts, supporting both `Tab` prefix activation and `Space` exact-host/keyword scoping (including `site:<host>` fallback for previously visited domains).
  - `Engine.swift` / `EngineSuggest.swift` / `SearchServices.swift` — Search engine templates, privacy-filtered remote suggestions, and settings bindings.
- **Native AppKit UI** (`platform/macos/omnibox_overlay.h/.mm`, `platform/macos/main.mm`):
  - Floating center card (`560 × 50`, 14 pt continuous corners) and inline toolbar field sharing the same ranking, completion, and keyboard rules.
  - Non-activating suggestion panel anchored below the field with steady rows under the pointer (deferred remote suggestion updates while hovering).

## Key Behaviors

- **Inline Autocomplete**:
  - Completes visited destinations only (bare host prefix first, or path prefix when typing `/`), preserving typed case (`GIT` → `GIThub.com`).
  - Suppressed on deletions (`⌫`, `⌦`, `⌥⌫`, `⌘⌫`), pastes, trailing spaces, mid-string edits, IME composition, and active site-search scopes.
  - Accepting with `→` / `⌘→` / `Tab` commits the completion and refreshes rows; pressing `⌫` after suppression falls back to verbatim search as Row 0 unless the typed text is a valid URL.
- **Switch to Tab**:
  - Matches open tabs in the current Space and upgrades matching inline/typed URLs to a `Switch to Tab` row (`↩` switches immediately; `⌘↩` / `⌥↩` opens a fresh tab).
- **Scoped Site Search**:
  - Press `Tab` on an offered site or type a host/keyword followed by `Space` (e.g., `youtube.com `, `maps `, `github.com `) to enter a scoped search chip; press `⌫` in an empty scoped field to leave scope and restore what you typed.
- **Instant Shortcuts & Tools**:
  - `?query` forces a verbatim web search (never auto-navigates as a URL).
  - `!bang` works at the start or end (`!yt lo-fi`, `rust traits !gh`, or bare `!w` for site home).
  - Math expressions and unit conversions render an instant `=` row; `↩` or click copies the result.
  - `new <thing>` / `create <thing>` launches Quick Create destinations (`docs.new`, `repo.new`, `figma.new`, etc.).
- **Keyboard & Pointer Controls**:
  - `↑` / `↓` wrap around the list; `PageUp` / `PageDown` jump to first/last row.
  - `⌘↩` opens in a background tab, `⌥↩` opens in a foreground tab, `⇧⌘↩` forces verbatim search, and `⌃↩` wraps a bare word into `https://www.<word>.com/`.
  - `⇧⌦` or clicking the hover `×` button removes a visited URL from history in place.
  - Right-click context menu offers `Paste and Go` or `Paste and Search`.
  - Settings → Search includes a **Default Enter behavior** toggle (`Website first` vs `Search first`).

## Tests

- `search_services`: verifies URL fixup, paste sanitization/classification, `?query`, `!bangs`, calculator & unit conversions, Quick Create, Switch to Tab, visited-only inline completion, `preventInline`, multi-token ranking, `deleteHistory`, and wrap-around navigation.
- `search_components` & `omnibox_components`: exercise the real AppKit editor, UTF-16 completion selection, site chips, hover isolation, and light/dark rendering.
