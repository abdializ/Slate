// File purpose: Declares SlateChatPanel — a 100% native AppKit right-side AI assistant drawer
// (zero WKWebView, ~5-15 MB RAM, 0% idle CPU) supporting ChatGPT Subscription via the official
// Codex CLI and direct API streaming (OpenAI, Anthropic, Gemini, OpenAI-compatible/Ollama) with
// macOS Keychain key storage and defense-in-depth page context sanitization.

#pragma once
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const SlateAskChatGPTFromPageNotification;

typedef NS_ENUM(NSInteger, SlateAIProvider) {
  SlateAIProviderCodexSubscription = 0, // ChatGPT Plus/Pro subscription via official local Codex CLI
  SlateAIProviderOpenAI = 1,            // OpenAI API (api.openai.com)
  SlateAIProviderAnthropic = 2,         // Anthropic Claude API (api.anthropic.com)
  SlateAIProviderGemini = 3,            // Google Gemini API (generativelanguage.googleapis.com)
  SlateAIProviderCustom = 4             // Any OpenAI-compatible endpoint (Ollama, LM Studio, OpenRouter)
};

@interface SlateChatTabInfo : NSObject
@property (nonatomic, assign) uint64_t tabId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL inSplit;
@property (nonatomic, assign) BOOL loaded;
@end

/// Structured, security-sanitized snapshot of a browser tab for AI context.
@interface SlateChatPageContext : NSObject
@property (nonatomic, assign) uint64_t tabId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *url;             // Sanitized URL (credentials, auth tokens & tracking stripped)
@property (nonatomic, copy) NSString *siteName;
@property (nonatomic, copy) NSString *metaDescription;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *publishedTime;
@property (nonatomic, copy) NSString *language;
@property (nonatomic, copy) NSString *mediaInfo;       // Video/audio playback context if present
@property (nonatomic, assign) NSInteger scrollPercent;
@property (nonatomic, copy) NSString *selection;       // User's highlighted text (sanitized)
@property (nonatomic, copy) NSString *viewportExcerpt; // Currently visible portion of the page (sanitized)
@property (nonatomic, copy) NSString *bodyMarkdown;    // Full structured page content (headings, tables, code, lists, text)
@property (nonatomic, copy) NSString *transcript;      // Auto-extracted YouTube / HTML5 video transcript with timestamps (sanitized)
@property (nonatomic, assign) BOOL incognito;
@property (nonatomic, assign) BOOL sensitivePage;      // True on banking/auth/checkout/vault/password-input/local/incognito pages
@property (nonatomic, copy) NSString *sensitiveReason;
@property (nonatomic, assign) NSUInteger redactionCount;
@property (nonatomic, assign) NSUInteger injectionBlockedCount;
@property (nonatomic, assign) BOOL hasDomSensitiveFields;

/// Renders a clean, prompt-injection-hardened Markdown document suitable for AI context.
- (NSString *)formattedContextDocument;
/// Short safe filename derived from the page host (e.g. "slate-github-com-context.txt").
- (NSString *)suggestedAttachmentFilename;
/// Stable fingerprint of (tabId, url, selection) to avoid redundant auto-attachments.
- (NSString *)contextFingerprint;
@end

/// Sanitizes a URL by stripping credentials, sensitive auth/session query parameters, tracking params, and token fragments.
FOUNDATION_EXPORT NSString *SlateChatSanitizeURL(NSString * _Nullable rawURL);

/// Redacts private keys, JWTs, API/cloud tokens, Bearer headers, DB passwords, Luhn-valid payment cards, and SSNs.
FOUNDATION_EXPORT NSString *SlateChatSanitizeText(NSString * _Nullable rawText, NSUInteger * _Nullable outRedactions);

/// Strips invisible Unicode smuggling (tag-plane, zero-width, BiDi), escapes context-fence breakouts,
/// and neutralizes prompt-injection override directives from untrusted webpage text.
FOUNDATION_EXPORT NSString *SlateChatNeutralizeUntrustedText(NSString * _Nullable rawText, NSUInteger * _Nullable outBlocked);

/// Returns YES if a URL belongs to a sensitive surface (non-HTTP, local/private network, auth, banking, checkout, vault, health).
FOUNDATION_EXPORT BOOL SlateChatIsSensitiveURL(NSString * _Nullable rawURL, NSString * _Nullable * _Nullable outReason);

/// Returns isolated-world JavaScript that extracts structured visible page content while skipping hidden elements,
/// scripts, form inputs, and sensitive password/card DOM nodes.
FOUNDATION_EXPORT NSString *SlateChatPageExtractionJS(void);

/// Builds a fully sanitized SlateChatPageContext from raw JS dictionary output plus tab metadata.
FOUNDATION_EXPORT SlateChatPageContext *SlateChatBuildSanitizedContext(uint64_t tabId,
                                                                       NSDictionary * _Nullable jsResult,
                                                                       NSString * _Nullable fallbackTitle,
                                                                       NSString * _Nullable fallbackURL,
                                                                       BOOL incognito);

/// Sanitizes an AI-suggested export filename (strips path traversal, control chars, and enforces allowlisted extension).
FOUNDATION_EXPORT NSString *SlateChatSanitizeFilename(NSString * _Nullable rawName, NSString * _Nullable fallbackExt);

/// Renders Markdown/plain content natively into PDF, Word (.docx), RTF, HTML, CSV, Markdown, or Plain Text bytes.
FOUNDATION_EXPORT NSData * _Nullable SlateChatRenderDocumentData(NSString *content,
                                                                 NSString *formatExt,
                                                                 NSString * _Nullable docTitle);

/// Reads a user-selected macOS file (image, PDF, Word/RTF, or code/text) into a compact attachment dictionary:
/// @{ @"label": NSString, @"symbol": NSString, @"text": NSString (optional), @"imageData": NSData (optional) }.
/// Enforces strict 20 MB raw size and 32,000-char text caps to stay lightweight and memory-lite.
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable SlateChatExtractFileAttachment(NSURL *fileURL,
                                                                                          NSString * _Nullable * _Nullable outError);

/// Records a sanitized, non-incognito, non-sensitive browsing visit into Slate's lightweight browsing memory.
FOUNDATION_EXPORT void SlateChatRecordBrowsingVisit(NSString * _Nullable title,
                                                    NSString * _Nullable url,
                                                    BOOL incognito);

/// Returns a compact, nonce-fenced browsing memory context string relevant to `prompt` (or nil if disabled/empty).
FOUNDATION_EXPORT NSString * _Nullable SlateChatBrowsingMemoryContextForPrompt(NSString * _Nullable prompt,
                                                                               NSString * _Nullable excludingURL);

/// Clears Slate's local browsing memory ring buffer immediately.
FOUNDATION_EXPORT void SlateChatClearBrowsingMemory(void);

@interface SlateChatPanel : NSView

@property (nonatomic, readonly) BOOL isOpen;
@property (nonatomic, assign) BOOL fullPageMode;
@property (nonatomic, assign) CGFloat topLeftInset;
@property (nonatomic, assign) BOOL autoContextEnabled;
@property (nonatomic, assign) SlateAIProvider provider;
@property (nonatomic, assign) CGFloat plateCornerRadius;
@property (nonatomic, strong, nullable) NSColor *chromeAccentColor;
@property (nonatomic, strong, nullable) NSColor *spaceSurfaceColor;
@property (nonatomic, strong, nullable) NSColor *barColor;

/// Invoked when the user drags the left-edge resize handle to a new width (clamped 320..620 pt).
@property (nonatomic, copy, nullable) void (^onWidthDragged)(CGFloat newWidth);

/// Invoked when the user finishes dragging the resize handle so width can be persisted.
@property (nonatomic, copy, nullable) void (^onWidthDragEnded)(CGFloat finalWidth);

/// Invoked when the user clicks the panel's close button.
@property (nonatomic, copy, nullable) dispatch_block_t onRequestClose;

/// Invoked when the user clicks a link in a response or opens chatgpt.com in a full browser tab.
@property (nonatomic, copy, nullable) void (^onOpenInNewTab)(NSString *url);

/// Optional browser-level site resolver for "open <site/bookmark>" commands (falls back to built-in parser).
@property (nonatomic, copy, nullable) NSString * _Nullable (^onResolveDirectOpenURL)(NSString *prompt);

/// Kept for source compatibility with Space data-store hooks (no WebView is created).
@property (nonatomic, copy, nullable) WKWebsiteDataStore * _Nullable (^dataStoreProvider)(void);

/// Extracts full sanitized context from the currently active browser tab.
@property (nonatomic, copy, nullable) void (^onExtractActivePage)(void (^completion)(SlateChatPageContext * _Nullable ctx));

/// Extracts full sanitized context from a specific tab by tabId.
@property (nonatomic, copy, nullable) void (^onExtractTabById)(uint64_t tabId,
                                                               void (^completion)(SlateChatPageContext * _Nullable ctx));

/// Returns non-incognito open tabs in the active Space for the Tabs context menu.
@property (nonatomic, copy, nullable) NSArray<SlateChatTabInfo *> * (^openTabsProvider)(void);

/// Captures a PNG screenshot of the currently visible active tab.
@property (nonatomic, copy, nullable) void (^onCaptureActiveScreenshot)(void (^completion)(NSData * _Nullable pngData,
                                                                                         NSString * _Nullable title,
                                                                                         NSString * _Nullable url));

/// Shows or hides the native panel (instant, zero WebView overhead).
- (void)setPanelOpen:(BOOL)open;

/// Updates the live page context card whenever the active tab, URL, or favicon changes (zero polling).
- (void)updateActiveTabId:(uint64_t)tabId
                    title:(nullable NSString *)title
                      url:(nullable NSString *)url
                  favicon:(nullable NSImage *)favicon
                incognito:(BOOL)incognito;

/// Releases the stored per-tab AI chat session when a tab is permanently closed.
- (void)discardSessionForTabId:(uint64_t)tabId;

/// Attaches the active selection (if any) or full sanitized page context (used by right-click "Ask ChatGPT").
- (void)attachActiveSelectionOrPage;

/// Space switch hook (no-op for native panel; preserves current conversation).
- (void)syncDataStore:(nullable WKWebsiteDataStore *)dataStore;

/// Updates theme colors when appearance, Space accent, or toolbar theme changes.
- (void)updateChromeAppearance;

/// Focuses the native composer input.
- (void)focusComposer;

/// Starts a fresh conversation and resets per-conversation context tracking.
- (void)startNewChat;

/// Programmatically populates and submits a prompt (used by omnibox "Ask Slate AI" -> full-page chat tab).
- (void)submitPrompt:(NSString *)prompt;

/// Reloads/refreshes local Codex CLI discovery and status.
- (void)reloadChat;

/// Window occlusion hook (stops nothing needed; native panel uses 0% idle CPU).
- (void)setWindowOccluded:(BOOL)occluded;

/// Releases transient buffers under memory pressure.
- (void)trimMemory;

/// Clean teardown before app exit (terminates any in-flight CLI/HTTP stream).
- (void)teardown;

@end

NS_ASSUME_NONNULL_END
