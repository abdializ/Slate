// File purpose: Declares SlatePeekStage, the native Link Peek overlay hosting a full-viewport
// WKWebView with Genie warp entrance/dismissal, trackpad pinch-to-expand/close, coordinate
// remapping, and zero-reload handoff into a full tab or Split View.

#pragma once
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SlatePeekStage : NSView

@property (nonatomic, readonly) BOOL isActive;
@property (nonatomic, readonly, nullable) WKWebView *webView;
@property (nonatomic, readonly, copy, nullable) NSString *currentURL;
@property (nonatomic, readonly, copy, nullable) NSString *currentTitle;
@property (nonatomic, assign) uint64_t sourceTabId;
@property (nonatomic, assign) BOOL sourceIncognito;
@property (nonatomic, assign) CGFloat contentTopOffset;
@property (nonatomic, assign) CGFloat plateCornerRadius;
@property (nonatomic, strong, nullable) NSColor *chromeAccentColor;

/// Called when the Peek finishes closing (via Esc, ⌘W, scrim click, close button, or pinch-in).
@property (nonatomic, copy, nullable) void (^onClosed)(void);

/// Called when the Peek finishes promoting to a full tab (via ⌘O, expand button, or spread-pinch).
/// The receiver should adopt `webView` directly into a new tab without reloading.
@property (nonatomic, copy, nullable) void (^onPromoteToTab)(WKWebView *webView, NSString *url, NSString *title, BOOL openInSplit);

/// Called when the user requests opening a link inside the Peek in a new background/foreground tab.
@property (nonatomic, copy, nullable) void (^onOpenNewTab)(NSString *url, BOOL incognito);

/// Presents a new Link Peek for `webView` (already loading `url`) emerging from `sourceStagePoint`
/// in this stage's flipped coordinate space (pass `NSZeroPoint` / `hasSourcePoint:NO` to center).
- (void)presentWebView:(WKWebView *)webView
                   url:(NSString *)url
         atStagePoint:(NSPoint)sourceStagePoint
       hasSourcePoint:(BOOL)hasSourcePoint
          sourceTabId:(uint64_t)sourceTabId
            incognito:(BOOL)incognito
             splitFull:(BOOL)splitFull;

/// Smoothly Genie-closes the active Peek back into its source link.
- (void)dismissAnimated:(BOOL)animated;

/// Smoothly expands the active Peek to full tab size and hands off the live WKWebView.
- (void)promoteToTab;

/// Smoothly promotes the active Peek into Split View beside the source tab.
- (void)promoteToSplit;

/// Updates chrome colors when appearance or active Space accent changes.
- (void)updateChromeAppearance;

/// Handles navigation actions inside the Peek (Back / Forward / Reload / Copy URL).
- (void)goBack;
- (void)goForward;
- (void)reloadPage;
- (void)copyCurrentURL;

@end

NS_ASSUME_NONNULL_END
