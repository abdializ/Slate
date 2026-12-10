# Slate AI

**A 100% native AppKit AI assistant drawer built for speed, low memory, zero idle CPU, and defense-in-depth privacy.**

Slate AI (`platform/macos/chat_panel.h`, `platform/macos/chat_panel.mm`) lives as a collapsible right-side drawer (`⌘⇧A` or the toolbar chat icon) inside Slate's browser window. Rather than embedding a second browser or loading a heavy web app inside a `WKWebView`, Slate AI is rendered natively with AppKit controls and CoreAnimation layers—keeping footprint around **5–15 MiB RAM** and **0% idle CPU**, while matching Slate's active Space accent and light/dark theme.

---

## Architecture Overview

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Slate Main Window (AppKit + WebKit)                                     │
│                                                                         │
│  Active Tab (WKWebView)              SlateChatPanel (Native AppKit)     │
│  ├─ Isolated-world JS extractor ───► ├─ Sanitizer & Injection Defense   │
│  │  (DOM, selection, transcripts)    ├─ Per-Tab Sessions (tabId map)    │
│  ├─ Viewport snapshot (JPEG) ──────► ├─ Mac File / PDF / Image Reader   │
│  └─ Event-driven visit hook ───────► ├─ Local Memory Store (<50 KB)     │
│                                      └─ Streaming Transport Layer       │
└──────────────────────────────────────────────────┬──────────────────────┘
                                                   │
         ┌─────────────────────────────────────────┴──────────────────────┐
         ▼                                                                ▼
  Local Codex App-Server Bridge                             Direct HTTPS SSE APIs
  (ws://127.0.0.1:47821, read-only)                         (OpenAI, Anthropic, Gemini,
  ChatGPT Plus/Pro Subscription                              Ollama / OpenAI-compatible)
  • Loopback ws:// or wss:// only                           • Keys stored in macOS Keychain
```

---

## Core Capabilities

### 0. Guided 3-Step Onboarding & Sign-In (`SlateChatSetupSheetController`)
Designed so any user can connect Slate AI in under a minute without developer jargon:
- **Automatic first-run prompt:** When no account or local helper is connected yet, Slate AI's empty state greets the user with a single **Get Started — Guided Setup** button (and **Guided Setup & Sign In…** is always reachable from the top-bar model selector or `+` menu).
- **Step 1 — Choose your AI:** Large visual choice cards with live status badges (`Connected ✓`, `Easiest · Free`, `Saved ✓`) for ChatGPT Account, Google Gemini, OpenAI, Claude, and Offline Local AI (Ollama).
- **Step 2 — Guided Connection & Live Verification:**
  - *Gemini / OpenAI / Claude:* Direct button that opens the exact key page in a Slate tab, a borderless secure input box with a 1-click **Paste** button, and live HTTPS verification before saving the key into macOS Keychain (with plain-English feedback if a key is invalid).
  - *ChatGPT Account:* Live auto-detection of the local helper with a 1-click **Copy Setup Command** button and automatic green transition the moment the helper starts (plus a 1-click shortcut to free Google Gemini if the user prefers no Terminal).
  - *Local Offline AI (Ollama):* Direct download link, pre-filled `localhost` server address, and live model discovery.
- **Step 3 — Ready Screen:** Confirms the active connection and highlights three core tips (automatic page reading, drag/paste file uploads, and Memory).

### 1. Zero-WebView Native Interface & Per-Tab Sessions
- **Per-tab conversations (`SlateChatTabSession`):** Each browser tab keeps its own independent chat history, draft composer text, pending attachments, and active thread ID (`sessionsByTabId`). Switching tabs preserves each conversation seamlessly—even while a response is still streaming in the background on another tab.
- **Automatic cleanup:** Closing a tab permanently releases its stored chat session (`discardSessionForTabId:`), and memory-pressure callbacks (`trimMemory`) cap retained history on inactive tabs.
- **1-click top-bar model picker (`SlateChatModelPill`):** Displays the active model right in the drawer header, discovers live subscription models via Codex `model/list`, switches reasoning effort (`low` / `medium` / `high`), and lets you switch providers in one click.

### 2. Multi-Provider Streaming Backends
Slate AI supports five backends without any third-party SDKs:

| Provider | Transport | Credentials |
| --- | --- | --- |
| **ChatGPT Subscription (Codex Bridge)** | Local JSON-RPC WebSocket (`ws://127.0.0.1:47821`) to official `codex app-server` | Uses your local Codex CLI ChatGPT login (ephemeral, `sandbox: "read-only"`, `approvalPolicy: "never"`) |
| **OpenAI API** | Native `NSURLSession` SSE (`api.openai.com/v1/chat/completions`) | Stored in macOS Keychain (`com.slate.browser.ai`) |
| **Anthropic Claude API** | Native `NSURLSession` SSE (`api.anthropic.com/v1/messages`) | Stored in macOS Keychain (`x-api-key` header) |
| **Google Gemini API** | Native `NSURLSession` SSE (`generativelanguage.googleapis.com`) | Stored in macOS Keychain (`x-goog-api-key` header, never in URL query strings) |
| **Custom / Local (Ollama, LM Studio, OpenRouter)** | Native `NSURLSession` SSE (OpenAI-compatible) | Optional Keychain key; unencrypted `http://` with an API key is strictly blocked for non-loopback hosts |

### 3. Live Page Context, Multi-Tab Context & Video Transcripts
- **Automatic active-page awareness:** When enabled (default), Slate extracts structured content from the active tab inside WebKit's isolated `WKContentWorld` (`SlateChatPageExtractionJS`): page title, sanitized URL, metadata, highlighted selection, currently visible viewport excerpt, and cleaned Markdown body.
- **Per-page skip (`×`):** Dismissing the page card skips auto-context only for that page/tab—auto-attach resumes automatically on other tabs or navigations.
- **Multi-tab & Split View context (`+` menu):** Attach the highlighted selection, a specific open tab, both panes of an active Split View, or a sanitized summary of all non-sensitive open tabs.
- **Automatic video transcript extraction:**
  - **YouTube:** Uses same-origin `/youtubei/v1/player` inside the tab's isolated world to retrieve caption tracks cleanly across both initial loads and SPA video switches, parsing timedtext XML and `json3` into timestamped segments.
  - **HTML5 video:** Reads WebVTT cues from `<video>.textTracks` on lecture/media platforms.

### 4. Native macOS File, Screenshot & Drag-and-Drop Uploads
100% App-Sandbox compliant (`com.apple.security.files.user-selected.read-write`) using Apple frameworks only:
- **3 input paths:**
  1. **File picker (`📎` button or `+` → Upload File…):** Native `NSOpenPanel` with multi-select.
  2. **Drag & Drop:** Drop files or images anywhere onto the AI drawer (with Space-accent drop highlight).
  3. **Clipboard Paste (`⌘V`):** Paste macOS screenshots (`⌘⌃⇧4`), copied images, or Finder files directly into the composer.
- **Supported formats & memory caps (20 MB raw / 32,000 chars text):**
  - **Images** (`.png`, `.jpg`, `.jpeg`, `.webp`, `.heic`, `.heif`, `.gif`, `.tiff`, `.bmp`): Decoded natively via `NSImage`, resized to max `1600 px`, compressed to compact JPEG (`0.80` quality), shown as clickable popover thumbnails, and sent as multi-image vision inputs (up to 4 images and 6 total attachments per turn).
  - **PDFs** (`.pdf`): Extracted page-by-page using Apple `PDFKit` (`PDFDocument`). For scanned image-only PDFs with no text layer, Slate renders page 1 as a compact image so vision models can read it.
  - **Word & Rich Documents** (`.docx`, `.doc`, `.rtf`, `.rtfd`, `.odt`): Read natively via `NSAttributedString`.
  - **Code, Markdown, CSV, JSON & Logs:** Bounded UTF-8 reads with binary-blob detection.
- **Active-tab screenshot (`📷`):** Captures the visible tab via `WKWebView.takeSnapshotWithConfiguration:` and compresses to compact JPEG (`0.82` quality).

### 5. Native Document Generation & Export
When you ask Slate AI to create a document or report, the assistant emits a fenced ```` ```slate-doc:Filename.ext ```` block (or you can export any response via the **Export** pill). Slate renders files natively on-device—never touching disk without an explicit macOS `NSSavePanel` confirmation:
- **PDF (`.pdf`):** Native AppKit US Letter print pagination (`NSPrintOperation`).
- **Word (`.docx`):** Native AppKit `NSOfficeOpenXMLTextDocumentType` archive.
- **Rich Text (`.rtf`), Markdown (`.md`), Plain Text (`.txt`), CSV (`.csv`), and sanitized HTML (`.html`)** (with `<script>`, `on*=` event handlers, and `javascript:` URLs stripped).

### 6. Personal Memory, ChatGPT.com Sync & Browsing Memory
Accessible via the top-bar **Brain (`🧠`)** icon (`SlateChatMemorySheetController`), persisted locally inside Slate's sandboxed Application Support directory (`ai_memory.json`, typically `<50 KB`, debounced async utility-queue writes, **0% idle CPU**):
- **Personal Memory (`personalFacts` + `customInstructions`):**
  - Stores your custom instructions ("About You") and up to 100 concise saved memories injected into the system prompt across all providers and tabs.
  - **ChatGPT.com Sync:** OpenAI's local Codex CLI does not expose `chatgpt.com`'s cloud memory store, so Slate provides a 3-step **Import from ChatGPT ▾** menu (*Copy Export Prompt → Open ChatGPT Personalization → Paste & Merge*) that cleans bullets, deduplicates, and merges your memories locally.
  - **In-chat remembering:** Saying *"remember that I…"* lets the assistant emit a hidden `[slate-remember: ...]` tag that Slate strips from view and saves automatically.
- **Browsing Memory (bounded 60-page ring buffer):**
  - Records non-sensitive HTTP(S) visits event-driven on navigation updates—zero background polling timers.
  - On fresh turns or when you ask about past browsing, Slate scores stored visits by keyword overlap + recency and injects at most the **top 8** entries (`<1,400` chars) inside a nonce-fenced untrusted-data envelope.
  - Independently toggleable and clearable in one click.

---

## Security & Privacy Model

Slate AI assumes every webpage is potentially hostile and applies four defense-in-depth layers before context leaves the browser:

1. **Sensitive-Surface Privacy Guard (`SlateChatIsSensitiveURL`):**
   - Auto-context, open-tabs lists, and browsing memory **automatically skip**:
     - Private / Incognito tabs
     - Internal schemes (`slate://`, `file://`, `about:`, `chrome-extension://`)
     - Local, loopback, LAN, and private-overlay addresses (`localhost`, `127.0.0.0/8`, `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10` Tailscale/CGNAT, `169.254.0.0/16`, IPv6 `::1` / `fc00::/7` / `fe80::/10`, `.local`, `.home.arpa`, single-label intranet hosts)
     - Banking, payment/checkout, authentication/SSO, password vaults, health portals, and pages displaying visible password/OTP/card inputs (`hasSensitiveFields`)
2. **URL & Secret Redaction (`SlateChatSanitizeURL`, `SlateChatSanitizeText`):**
   - Strips URL userinfo credentials, auth/session/token/PII query parameters, tracking parameters, and token fragments.
   - Redacts PEM private keys, JWTs, API/cloud keys (`sk-*`, `AKIA*`, `AIza*`, `ghp_*`, `xox*`), Bearer headers, DB connection passwords, Luhn-validated payment cards, SSNs, and embedded local/LAN/Tailscale URLs before transmission.
3. **4-Layer Prompt-Injection Defense (`SlateChatNeutralizeUntrustedText`):**
   - **DOM filtering:** Extraction JS skips hidden, zero-opacity, `1×1`, off-screen, and same-color stealth text nodes.
   - **Unicode smuggling removal:** UTF-32 pass strips Unicode Tag Plane (`U+E0000..U+E007F`), zero-width characters, BiDi spoofing overrides, and control characters.
   - **Boundary & tag neutralization:** Escapes spoofed `<untrusted_webpage_data>`, `<slate_personal_memory>`, `<user_attached_file>`, `[slate-remember: ...]`, model control tokens (`<|im_start|>`, `[INST]`), and spoofed ```` ```slate-doc ```` fences—ensuring websites can never poison personal memory or forge save cards.
   - **Per-request random nonce fencing:** Every webpage snapshot, selection, open-tabs list, and browsing-memory slice is wrapped in `<untrusted_webpage_data kind="..." nonce="<64-bit-random>">`.
4. **Transport & File-System Safety:**
   - Codex WebSocket bridge allows only strict loopback `ws://` (`127.0.0.1` / `localhost` / `::1`) or encrypted `wss://`, always runs in `sandbox: "read-only"` with `approvalPolicy: "never"`.
   - API keys live exclusively in macOS Keychain (`kSecAttrAccessibleAfterFirstUnlock`) and are never written to plaintext preferences or URL query strings.
   - AI-suggested export filenames are sanitized (`SlateChatSanitizeFilename`) against path traversal and restricted to an explicit document-extension allowlist; links clicked in AI responses are restricted to `http://` and `https://`.

---

## Local Codex Bridge Setup (Optional — for ChatGPT Subscription)

If you want to use your existing ChatGPT Plus/Pro subscription instead of an API key, start the official local Codex app-server on loopback:

```sh
codex app-server --listen ws://127.0.0.1:47821
```

Slate connects automatically over `ws://127.0.0.1:47821` and discovers your available subscription models. You can switch to OpenAI, Anthropic Claude, Google Gemini, or a local Ollama endpoint at any time from the top-bar model selector.

---

## Implementation Reference

| File | Responsibility |
| --- | --- |
| `platform/macos/chat_panel.h` | Public panel interface, page context model, sanitizer/upload/export/memory APIs |
| `platform/macos/chat_panel.mm` | Native AppKit UI, Memory sheet, Codex WebSocket & HTTP SSE streaming, PDFKit/AppKit upload readers, document exporters, 4-layer sanitizer & prompt-injection defense |
| `platform/macos/main.mm` | Drawer slide animation, active-tab JS/screenshot wiring, open-tabs privacy filtering, event-driven browsing-memory recording |
| `platform/macos/settings_panel.mm` | Accent/appearance integration and `NSColorPanel` target isolation |
