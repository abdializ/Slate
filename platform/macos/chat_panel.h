// File purpose: Declares SlateChatPanel — a native docked right-side ChatGPT side panel that
// reuses Slate's persistent WebKit session (preserving ChatGPT Plus/Pro logins) and injects live
// page, selection, multi-tab, and screenshot context straight into ChatGPT's composer.

#pragma once
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SlateChatTabInfo : NSObject
@property (nonatomic, assign) uint64_t tabId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *url;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL inSplit;
@property (nonatomic, assign) BOOL loaded;
@end

@interface SlateChatPanel : NSView

@property (nonatomic, readonly) BOOL isOpen;
@property (nonatomic, assign) CGFloat plateCornerRadius;
@property (nonatomic, strong, nullable) NSColor *chromeAccentColor;
@property (nonatomic, strong, nullable) NSColor *barColor;

/// Invoked when the user drags the left-edge resize handle to a new width (clamped 320..620 pt).
@property (nonatomic, copy, nullable) void (^onWidthDragged)(CGFloat newWidth);

/// Invoked when the user finishes dragging the resize handle so width can be persisted.
@property (nonatomic, copy, nullable) void (^onWidthDragEnded)(CGFloat finalWidth);

/// Invoked when the user clicks the panel's close button.
@property (nonatomic, copy, nullable) dispatch_block_t onRequestClose;

/// Invoked when the user wants to open the current ChatGPT conversation in a full browser tab.
@property (nonatomic, copy, nullable) void (^onOpenInNewTab)(NSString *url);

/// Supplies the active Space's persistent WKWebsiteDataStore so ChatGPT stays signed in.
@property (nonatomic, copy, nullable) WKWebsiteDataStore * _Nullable (^dataStoreProvider)(void);

/// Extracts active tab context: completion receives (title, url, selectionText, readableText).
@property (nonatomic, copy, nullable) void (^onExtractActivePage)(void (^completion)(NSString * _Nullable title,
                                                                                  NSString * _Nullable url,
                                                                                  NSString * _Nullable selection,
                                                                                  NSString * _Nullable bodyText));

/// Extracts a specific tab's context by tabId.
@property (nonatomic, copy, nullable) void (^onExtractTabById)(uint64_t tabId,
                                                               void (^completion)(NSString * _Nullable title,
                                                                                  NSString * _Nullable url,
                                                                                  NSString * _Nullable bodyText));

/// Returns the list of open tabs in the active Space for the Tabs context menu.
@property (nonatomic, copy, nullable) NSArray<SlateChatTabInfo *> * (^openTabsProvider)(void);

/// Captures a PNG screenshot of the currently visible active tab.
@property (nonatomic, copy, nullable) void (^onCaptureActiveScreenshot)(void (^completion)(NSData * _Nullable pngData,
                                                                                         NSString * _Nullable title,
                                                                                         NSString * _Nullable url));

/// Shows or hides the panel. When hidden, detaches its WKWebView and suspends media for 0% idle CPU.
- (void)setPanelOpen:(BOOL)open;

/// Switches to a new Space's WKWebsiteDataStore if it differs from the currently loaded store.
- (void)syncDataStore:(nullable WKWebsiteDataStore *)dataStore;

/// Updates theme colors when appearance, Space accent, or toolbar theme changes.
- (void)updateChromeAppearance;

/// Focuses the ChatGPT prompt input inside the panel.
- (void)focusComposer;

/// Starts a fresh ChatGPT conversation.
- (void)startNewChat;

/// Reloads the ChatGPT panel webview.
- (void)reloadChat;

/// Suspends/resumes panel WebView when window is occluded or minimized.
- (void)setWindowOccluded:(BOOL)occluded;

/// Releases cached memory (or unloads immediately if closed) under memory pressure.
- (void)trimMemory;

/// Clean teardown before app exit.
- (void)teardown;

@end

NS_ASSUME_NONNULL_END
