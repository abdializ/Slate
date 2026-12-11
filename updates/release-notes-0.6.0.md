# Slate 0.6.0

## Slate AI (Native macOS Assistant)
- **Multi-Provider Support**: Connect your ChatGPT subscription (via local Codex App-Server loopback bridge), Google Gemini, OpenAI, Claude, or local offline Ollama models from a clean native macOS setup sheet.
- **Per-Tab Conversations & Live Context**: Each tab maintains its own persistent AI conversation with automatic active-page context attachment, viewport snapshots, and instant provider/model switching.
- **Native Mac File, PDF & Screenshot Uploads**: Attach files via the paperclip picker, drag-and-drop onto the chat panel, or paste (`⌘V`) screenshots and documents directly into the composer with native PDFKit, RTF/Word, and image extraction.
- **Inline Message Editing**: Hover over any sent message and click **Edit** to fix typos in place, preserve attachments, and cleanly rewind and regenerate the reply.
- **Lightweight Local Memory & Document Export**: Optional local personal memory and privacy-guarded browsing memory (`<50 KB`, 0% idle CPU, Incognito and sensitive domains excluded), plus one-click export of AI answers to PDF, DOCX, RTF, Markdown, or plain text.
- **Security Hardening**: Prompt-injection neutralization, credential/token redaction before model dispatch, loopback-only bridge enforcement, and Apple Keychain API key storage.

## Browser & UI Polish
- **Link Peek, Tab Groups & `slate://history`**: Preview links in place, organize tabs cleanly in horizontal and vertical Tab Groups, and search full local history from `slate://history`.
- **Vertical Sidebar & Traffic Lights**: Smooth hover-peek sidebar motion, icon-rail polish, and fixed traffic-light clearance over the Space switcher when hiding, showing, or peeking vertical tabs.
- **Fullscreen Video, Accent Colors & Idle Efficiency**: Fixed fullscreen video pause/resume across sites, preserved custom and preset window accents when opening Slate AI, disabled intrusive Writing Tools badges in chat inputs, and kept idle CPU near zero with App Nap improvements.
