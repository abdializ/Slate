# Slate History (`slate://history`)

> **File notes:** Describes Slate's built-in history viewer, search query extraction, per-item and batch deletion, and time-range clearing.

Slate provides a dedicated local history page accessible via `slate://history`, `about:history`, or **History → Show All History (`⌘Y`)**.

## Capabilities

- **Category Filters:** Switch cleanly between **All**, **Searches**, and **Sites**, or filter live with the search box.
- **Search Query Extraction:** Visits to major search engines (Google, DuckDuckGo, Bing, Brave Search, Kagi, YouTube, Wikipedia, GitHub, Reddit, Perplexity, ChatGPT, and others) display the decoded search query alongside the engine label.
- **Granular Deletion:**
  - **Individual Delete:** Remove any single search or site visit directly from its row.
  - **Multi-Select Batch Delete:** Select multiple rows and remove them in one click.
  - **Time-Range Clearing:** Clear history from the **Last hour**, **Last 2 hours**, **Last 4 hours**, **Last 24 hours**, **Last 7 days**, **Last 2 weeks**, **Last 4 weeks**, or **All time**.
- **Local Storage:** History is stored per-Space on disk (`omnibox-history-<space>.json`), never recorded for private/incognito tabs, and deletions immediately update both `slate://history` and omnibox suggestions.

## Files

```text
engine/history_page.h                   Self-contained slate://history UI and bridge
engine/webkit_engine.mm                 slate:// scheme handler and slateHistory message bridge
platform/macos/search/Omnibox.swift     History store, query extraction, single/batch/range deletion
platform/macos/search/SearchServices.swift  Objective-C bridge for history queries and clearing
tests/search_services_tests.swift       Unit tests for search extraction and granular deletion
```
