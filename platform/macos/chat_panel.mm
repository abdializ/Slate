// File purpose: Implements SlateChatPanel — a minimalist, ultra-lightweight right-side ChatGPT
// drawer sharing Slate's persistent WebKit session, with a single 36pt adaptive bar for one-click
// Page, Selection, Tabs, Screenshot, and Summarize context injection and automatic idle unloading.

#import "platform/macos/chat_panel.h"
#import "engine/webkit_engine.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

@implementation SlateChatTabInfo
@end

namespace {

constexpr CGFloat kChatBarHeight = 36.0;
constexpr CGFloat kChatResizeEdgeWidth = 6.0;
constexpr CGFloat kChatMinWidth = 320.0;
constexpr CGFloat kChatMaxWidth = 620.0;
constexpr NSTimeInterval kChatIdleUnloadSeconds = 300.0; // Unload closed panel after 5 min idle -> 0 MB.

static NSString *const kChatGPTURL = @"https://chatgpt.com/";

static NSString *ChatSafariApplicationName(void) {
  static NSString *appName = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString *version = nil;
    for (NSString *path in @[
      @"/System/Cryptexes/App/System/Applications/Safari.app",
      @"/Applications/Safari.app"
    ]) {
      NSBundle *bundle = [NSBundle bundleWithPath:path];
      NSString *v = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
      if (v.length) {
        version = v;
        break;
      }
    }
    appName = [NSString stringWithFormat:@"Version/%@ Safari/605.1.15", version.length ? version : @"18.0"];
  });
  return appName;
}

static NSImage *ChatSymbol(NSString *name, CGFloat pt, NSFontWeight weight) {
  if (@available(macOS 11.0, *)) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (img) {
      NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
      return [img imageWithSymbolConfiguration:cfg] ?: img;
    }
  }
  return nil;
}

static BOOL IsDarkAppearance(NSAppearance *appearance) {
  NSAppearance *a = appearance ?: NSApp.effectiveAppearance;
  return [[a bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
      isEqualToString:NSAppearanceNameDarkAqua];
}

static BOOL IsAuthPopupHost(NSString *host) {
  NSString *h = host.lowercaseString;
  if (!h.length) return NO;
  for (NSString *suffix in @[
    @"chatgpt.com", @"openai.com", @"auth.openai.com", @"auth0.openai.com",
    @"accounts.google.com", @"appleid.apple.com", @"idmsa.apple.com",
    @"login.microsoftonline.com", @"login.live.com", @"challenges.cloudflare.com"
  ]) {
    if ([h isEqualToString:suffix] || [h hasSuffix:[@"." stringByAppendingString:suffix]]) return YES;
  }
  return NO;
}

} // namespace

// MARK: - Quiet Minimalist Icon Button (explicit luminance-matched ink)

@interface SlateChatIconButton : NSButton
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL darkSurface;
@property (nonatomic, strong) NSTrackingArea *hoverArea;
- (void)syncLook;
@end

@implementation SlateChatIconButton
- (instancetype)initWithSymbol:(NSString *)symbol size:(CGFloat)pt toolTip:(NSString *)tip target:(id)target action:(SEL)action {
  if (self = [super initWithFrame:NSMakeRect(0, 0, 24, 24)]) {
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.imagePosition = NSImageOnly;
    self.image = ChatSymbol(symbol, pt, NSFontWeightMedium);
    self.imageScaling = NSImageScaleProportionallyDown;
    self.toolTip = tip;
    self.target = target;
    self.action = action;
    self.refusesFirstResponder = YES;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6.0;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    [self syncLook];
  }
  return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
  self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                                  owner:self
                                               userInfo:nil];
  [self addTrackingArea:self.hoverArea];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self syncLook]; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; [self syncLook]; }
- (void)syncLook {
  NSColor *base = self.darkSurface ? NSColor.whiteColor : NSColor.blackColor;
  if (self.hovered) {
    self.contentTintColor = [base colorWithAlphaComponent:0.94];
    self.layer.backgroundColor = [base colorWithAlphaComponent:self.darkSurface ? 0.11 : 0.075].CGColor;
  } else {
    self.contentTintColor = [base colorWithAlphaComponent:self.darkSurface ? 0.62 : 0.56];
    self.layer.backgroundColor = NSColor.clearColor.CGColor;
  }
}
@end

// MARK: - Minimalist Context Action Chip

@interface SlateChatChipButton : NSButton
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL darkSurface;
@property (nonatomic, strong) NSTrackingArea *hoverArea;
- (void)syncLook;
@end

@implementation SlateChatChipButton
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol toolTip:(NSString *)tip target:(id)target action:(SEL)action {
  if (self = [super initWithFrame:NSZeroRect]) {
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.title = title;
    self.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    self.image = ChatSymbol(symbol, 11.0, NSFontWeightMedium);
    self.imagePosition = NSImageLeft;
    self.imageHugsTitle = YES;
    self.toolTip = tip;
    self.target = target;
    self.action = action;
    self.refusesFirstResponder = YES;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6.5;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    [self syncLook];
  }
  return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { (void)event; return YES; }
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
  self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                                  owner:self
                                               userInfo:nil];
  [self addTrackingArea:self.hoverArea];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self syncLook]; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; [self syncLook]; }
- (void)syncLook {
  NSColor *base = self.darkSurface ? NSColor.whiteColor : NSColor.blackColor;
  self.layer.backgroundColor = [base colorWithAlphaComponent:self.hovered ? (self.darkSurface ? 0.13 : 0.09) : (self.darkSurface ? 0.075 : 0.05)].CGColor;
  self.layer.borderWidth = 0.5;
  self.layer.borderColor = [base colorWithAlphaComponent:self.darkSurface ? 0.11 : 0.08].CGColor;
  NSColor *fg = [base colorWithAlphaComponent:self.hovered ? 0.96 : 0.80];
  self.contentTintColor = fg;
  self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title ?: @""
                                                         attributes:@{
    NSFontAttributeName: self.font,
    NSForegroundColorAttributeName: fg
  }];
}
@end

// MARK: - Left-Edge Resize Handle

@interface SlateChatResizeHandle : NSView
@property (nonatomic, copy) void (^onDragDelta)(CGFloat deltaX);
@property (nonatomic, copy) dispatch_block_t onDragEnd;
@property (nonatomic, assign) CGFloat lastScreenX;
@property (nonatomic, assign) BOOL dragging;
@end

@implementation SlateChatResizeHandle
- (void)resetCursorRects {
  [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor];
}
- (void)mouseDown:(NSEvent *)event {
  (void)event;
  self.dragging = YES;
  self.lastScreenX = [NSEvent mouseLocation].x;
}
- (void)mouseDragged:(NSEvent *)event {
  (void)event;
  if (!self.dragging) return;
  const CGFloat curX = [NSEvent mouseLocation].x;
  const CGFloat delta = self.lastScreenX - curX;
  self.lastScreenX = curX;
  if (self.onDragDelta && fabs(delta) > 0.01) self.onDragDelta(delta);
}
- (void)mouseUp:(NSEvent *)event {
  (void)event;
  if (!self.dragging) return;
  self.dragging = NO;
  if (self.onDragEnd) self.onDragEnd();
}
@end

// MARK: - Flipped Container

@interface SlateChatFlippedView : NSView
@end

@implementation SlateChatFlippedView
- (BOOL)isFlipped { return YES; }
@end

// MARK: - SlateChatPanel

@interface SlateChatPanel () <WKNavigationDelegate, WKUIDelegate> {
  BOOL _isOpen;
  BOOL _observingProgress;
  BOOL _windowOccluded;
  CGFloat _dragWidth;
}

@property (nonatomic, strong) SlateChatFlippedView *plateView;
@property (nonatomic, strong) SlateChatFlippedView *topBar;
@property (nonatomic, strong) NSView *topDivider;
@property (nonatomic, strong) CALayer *progressLayer;
@property (nonatomic, strong) NSView *webHost;
@property (nonatomic, strong) SlateChatResizeHandle *resizeHandle;

@property (nonatomic, strong) SlateChatChipButton *pageChip;
@property (nonatomic, strong) SlateChatIconButton *contextMenuBtn;
@property (nonatomic, strong) SlateChatIconButton *snapBtn;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) SlateChatIconButton *composeBtn;
@property (nonatomic, strong) SlateChatIconButton *popoutBtn;
@property (nonatomic, strong) SlateChatIconButton *closeBtn;

@property (nonatomic, strong, nullable) WKWebView *webView;
@property (nonatomic, weak, nullable) WKWebsiteDataStore *loadedDataStore;
@property (nonatomic, strong, nullable) NSTimer *idleUnloadTimer;
@property (nonatomic, assign) NSUInteger statusGen;

@end

@implementation SlateChatPanel

- (instancetype)initWithFrame:(NSRect)frame {
  if (self = [super initWithFrame:frame]) {
    self.wantsLayer = YES;
    self.layer.masksToBounds = NO;
    self.hidden = YES;
    self.plateCornerRadius = 10.0;

    self.plateView = [[SlateChatFlippedView alloc] initWithFrame:self.bounds];
    self.plateView.wantsLayer = YES;
    self.plateView.layer.masksToBounds = YES;
    if (@available(macOS 11.0, *)) self.plateView.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:self.plateView];

    self.topBar = [[SlateChatFlippedView alloc] initWithFrame:NSZeroRect];
    self.topBar.wantsLayer = YES;
    [self.plateView addSubview:self.topBar];

    self.topDivider = [[NSView alloc] initWithFrame:NSZeroRect];
    self.topDivider.wantsLayer = YES;
    [self.plateView addSubview:self.topDivider];

    self.progressLayer = [CALayer layer];
    self.progressLayer.opacity = 0.0f;
    [self.plateView.layer addSublayer:self.progressLayer];

    self.webHost = [[NSView alloc] initWithFrame:NSZeroRect];
    self.webHost.wantsLayer = YES;
    [self.plateView addSubview:self.webHost];

    // Minimalist single-row controls: [Page] [+] [📷]   status   [✎] [↗] [×]
    self.pageChip = [[SlateChatChipButton alloc] initWithTitle:@"Page"
                                                        symbol:@"doc.text"
                                                       toolTip:@"Attach current page to ChatGPT"
                                                        target:self
                                                        action:@selector(attachPageClicked:)];
    self.contextMenuBtn = [[SlateChatIconButton alloc] initWithSymbol:@"plus"
                                                                 size:11.5
                                                              toolTip:@"More Context (Summarize, Selection, Tabs…)"
                                                               target:self
                                                               action:@selector(showContextMenuClicked:)];
    self.snapBtn = [[SlateChatIconButton alloc] initWithSymbol:@"camera"
                                                          size:11.5
                                                       toolTip:@"Attach screenshot of active tab"
                                                        target:self
                                                        action:@selector(attachScreenshotClicked:)];

    self.statusLabel = [NSTextField labelWithString:@""];
    self.statusLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.statusLabel.alphaValue = 0.0;

    self.composeBtn = [[SlateChatIconButton alloc] initWithSymbol:@"square.and.pencil"
                                                             size:11.5
                                                          toolTip:@"New Chat"
                                                           target:self
                                                           action:@selector(startNewChat)];
    self.popoutBtn = [[SlateChatIconButton alloc] initWithSymbol:@"arrow.up.right"
                                                            size:11.0
                                                         toolTip:@"Open in Tab"
                                                          target:self
                                                          action:@selector(openInTabClicked:)];
    self.closeBtn = [[SlateChatIconButton alloc] initWithSymbol:@"xmark"
                                                           size:11.0
                                                        toolTip:@"Close (⌘⇧A)"
                                                         target:self
                                                         action:@selector(closeClicked:)];

    [self.topBar addSubview:self.pageChip];
    [self.topBar addSubview:self.contextMenuBtn];
    [self.topBar addSubview:self.snapBtn];
    [self.topBar addSubview:self.statusLabel];
    [self.topBar addSubview:self.composeBtn];
    [self.topBar addSubview:self.popoutBtn];
    [self.topBar addSubview:self.closeBtn];

    // Left-edge resize handle
    self.resizeHandle = [[SlateChatResizeHandle alloc] initWithFrame:NSZeroRect];
    __weak SlateChatPanel *weakSelf = self;
    self.resizeHandle.onDragDelta = ^(CGFloat deltaX) {
      SlateChatPanel *s = weakSelf;
      if (!s) return;
      if (s->_dragWidth < kChatMinWidth) s->_dragWidth = NSWidth(s.bounds);
      s->_dragWidth = MIN(MAX(s->_dragWidth + deltaX, kChatMinWidth), kChatMaxWidth);
      if (s.onWidthDragged) s.onWidthDragged(round(s->_dragWidth));
    };
    self.resizeHandle.onDragEnd = ^{
      SlateChatPanel *s = weakSelf;
      if (!s) return;
      const CGFloat finalW = MIN(MAX(round(s->_dragWidth > 0 ? s->_dragWidth : NSWidth(s.bounds)), kChatMinWidth), kChatMaxWidth);
      s->_dragWidth = 0;
      if (s.onWidthDragEnded) s.onWidthDragEnded(finalW);
    };
    [self addSubview:self.resizeHandle];

    [self updateChromeAppearance];
  }
  return self;
}

- (void)dealloc {
  [self teardown];
}

- (BOOL)isFlipped { return YES; }

- (BOOL)isOpen { return _isOpen; }

- (void)layout {
  [super layout];
  const CGFloat w = NSWidth(self.bounds);
  const CGFloat h = NSHeight(self.bounds);
  if (w < 10.0 || h < 10.0) return;

  self.plateView.frame = self.bounds;
  self.resizeHandle.frame = NSMakeRect(0.0, 0.0, kChatResizeEdgeWidth, h);

  self.topBar.frame = NSMakeRect(0.0, 0.0, w, kChatBarHeight);
  self.topDivider.frame = NSMakeRect(0.0, kChatBarHeight, w, 0.5);

  const CGFloat webY = kChatBarHeight + 0.5;
  self.webHost.frame = NSMakeRect(0.0, webY, w, MAX(1.0, h - webY));
  if (self.webView && self.webView.superview == self.webHost) {
    self.webView.frame = self.webHost.bounds;
  }

  const CGFloat btnY = round((kChatBarHeight - 24.0) * 0.5);
  [self.pageChip sizeToFit];
  const CGFloat chipW = ceil(NSWidth(self.pageChip.frame)) + 14.0;
  self.pageChip.frame = NSMakeRect(10.0, btnY, chipW, 24.0);
  const CGFloat menuX = 10.0 + chipW + 4.0;
  self.contextMenuBtn.frame = NSMakeRect(menuX, btnY, 24.0, 24.0);
  const CGFloat snapX = menuX + 26.0;
  self.snapBtn.frame = NSMakeRect(snapX, btnY, 24.0, 24.0);

  CGFloat rx = w - 8.0 - 24.0;
  self.closeBtn.frame = NSMakeRect(rx, btnY, 24.0, 24.0); rx -= 26.0;
  self.popoutBtn.frame = NSMakeRect(rx, btnY, 24.0, 24.0); rx -= 26.0;
  self.composeBtn.frame = NSMakeRect(rx, btnY, 24.0, 24.0);

  const CGFloat statusX = snapX + 30.0;
  const CGFloat statusW = MAX(0.0, rx - statusX - 6.0);
  self.statusLabel.frame = NSMakeRect(statusX, round((kChatBarHeight - 14.0) * 0.5), statusW, 14.0);
}

- (void)viewDidChangeEffectiveAppearance {
  [super viewDidChangeEffectiveAppearance];
  [self updateChromeAppearance];
}

- (void)updateChromeAppearance {
  // Match ChatGPT's native dark/light canvas seamlessly with guaranteed high-contrast ink.
  const BOOL dark = IsDarkAppearance(NSApp.effectiveAppearance);
  NSColor *accent = self.chromeAccentColor ?: NSColor.controlAccentColor;

  NSColor *surface = dark ? [NSColor colorWithCalibratedRed:0.095 green:0.095 blue:0.10 alpha:1.0]
                          : [NSColor colorWithCalibratedRed:0.975 green:0.975 blue:0.98 alpha:1.0];
  NSColor *webBg = dark ? [NSColor colorWithCalibratedRed:0.082 green:0.082 blue:0.086 alpha:1.0]
                        : [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0];
  NSColor *baseInk = dark ? NSColor.whiteColor : NSColor.blackColor;

  self.plateView.layer.cornerRadius = self.plateCornerRadius;
  self.plateView.layer.borderWidth = 0.75;
  self.plateView.layer.borderColor = [baseInk colorWithAlphaComponent:dark ? 0.12 : 0.09].CGColor;
  self.plateView.layer.backgroundColor = surface.CGColor;
  self.topBar.layer.backgroundColor = surface.CGColor;
  self.topDivider.layer.backgroundColor = [baseInk colorWithAlphaComponent:dark ? 0.09 : 0.07].CGColor;

  self.layer.shadowColor = NSColor.blackColor.CGColor;
  self.layer.shadowOpacity = dark ? 0.20f : 0.08f;
  self.layer.shadowRadius = 8.0;
  self.layer.shadowOffset = CGSizeMake(0.0, -1.0);

  self.statusLabel.textColor = [baseInk colorWithAlphaComponent:0.58];
  self.progressLayer.backgroundColor = accent.CGColor;

  self.webHost.layer.backgroundColor = webBg.CGColor;
  if (self.webView) {
    if (@available(macOS 12.0, *)) self.webView.underPageBackgroundColor = webBg;
    self.webView.layer.backgroundColor = webBg.CGColor;
  }

  self.pageChip.darkSurface = dark;
  [self.pageChip syncLook];
  for (SlateChatIconButton *btn in @[self.contextMenuBtn, self.snapBtn, self.composeBtn, self.popoutBtn, self.closeBtn]) {
    btn.darkSurface = dark;
    [btn syncLook];
  }
}

// MARK: - Lightweight WebView Lifecycle & Idle Auto-Unload

- (void)cancelIdleUnloadTimer {
  if (self.idleUnloadTimer) {
    [self.idleUnloadTimer invalidate];
    self.idleUnloadTimer = nil;
  }
}

- (void)scheduleIdleUnloadTimer {
  [self cancelIdleUnloadTimer];
  if (!self.webView || _isOpen) return;
  __weak SlateChatPanel *weakSelf = self;
  self.idleUnloadTimer = [NSTimer scheduledTimerWithTimeInterval:kChatIdleUnloadSeconds
                                                         repeats:NO
                                                           block:^(NSTimer *timer) {
    (void)timer;
    SlateChatPanel *s = weakSelf;
    if (!s || s->_isOpen) return;
    [s destroyWebView];
  }];
  // Generous 30s tolerance so macOS coalesces timer ticks without disturbing App Nap.
  self.idleUnloadTimer.tolerance = 30.0;
}

- (void)ensureWebView {
  [self cancelIdleUnloadTimer];
  WKWebsiteDataStore *desiredStore = self.dataStoreProvider ? self.dataStoreProvider() : [WKWebsiteDataStore defaultDataStore];
  if (!desiredStore) desiredStore = [WKWebsiteDataStore defaultDataStore];
  if (self.webView && self.loadedDataStore == desiredStore) return;

  [self destroyWebView];

  WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
  // Reuse Slate's shared lean process pool instead of spinning up an extra WebKit process pool.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  void *sharedPool = slate::SharedWebKitProcessPool(false);
  if (sharedPool) config.processPool = (__bridge WKProcessPool *)sharedPool;
#pragma clang diagnostic pop
  config.applicationNameForUserAgent = ChatSafariApplicationName();
  config.websiteDataStore = desiredStore;
  config.allowsAirPlayForMediaPlayback = NO;
  config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
  if (@available(macOS 10.15, *)) {
    WKWebpagePreferences *prefs = [[WKWebpagePreferences alloc] init];
    prefs.allowsContentJavaScript = YES;
    prefs.preferredContentMode = WKContentModeDesktop;
    config.defaultWebpagePreferences = prefs;
  }
  config.preferences.javaScriptCanOpenWindowsAutomatically = YES;
  if (@available(macOS 14.0, *)) {
    config.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicySuspend;
  }
  for (NSString *selName in @[
    @"_setDOMTimersThrottlingEnabled:",
    @"_setHiddenPageDOMTimerThrottlingEnabled:",
    @"_setHiddenPageDOMTimerThrottlingAutoIncreases:",
    @"_setHiddenPageCSSAnimationSuspensionEnabled:",
    @"_setPageVisibilityBasedProcessSuppressionEnabled:",
    @"_setLowPowerVideoAudioBufferSizeEnabled:",
    @"_setAnimatedImageAsyncDecodingEnabled:",
    @"_setLargeImageAsyncDecodingEnabled:"
  ]) {
    SEL s = NSSelectorFromString(selName);
    if ([config.preferences respondsToSelector:s]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, s, YES);
    }
  }
  // Always cap the side panel at 60Hz (PreferPageRenderingUpdatesNear60FPSEnabled = YES)
  // so it never burns 120Hz ProMotion energy on a text chat sidebar.
  [SlateFrameRate setFeatureValue:YES inPreferences:config.preferences];

  WKWebView *wv = [[WKWebView alloc] initWithFrame:self.webHost.bounds configuration:config];
  wv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  wv.wantsLayer = YES;
  wv.allowsMagnification = NO;
  wv.allowsBackForwardNavigationGestures = NO;
  wv.navigationDelegate = self;
  wv.UIDelegate = self;

  for (NSString *selName in @[@"_setAlwaysBounceHorizontal:", @"_setAlwaysBounceVertical:"]) {
    SEL s = NSSelectorFromString(selName);
    if ([wv respondsToSelector:s]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(wv, s, NO);
    }
  }

  const BOOL dark = IsDarkAppearance(NSApp.effectiveAppearance);
  NSColor *webBg = dark ? [NSColor colorWithCalibratedRed:0.082 green:0.082 blue:0.086 alpha:1.0]
                        : [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0];
  if (@available(macOS 12.0, *)) wv.underPageBackgroundColor = webBg;
  wv.layer.backgroundColor = webBg.CGColor;

  self.webView = wv;
  self.loadedDataStore = desiredStore;
  [wv addObserver:self forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionNew context:nil];
  _observingProgress = YES;

  [self.webHost addSubview:wv];
  [wv loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:kChatGPTURL]]];
}

- (void)destroyWebView {
  [self cancelIdleUnloadTimer];
  if (!self.webView) return;
  if (_observingProgress) {
    _observingProgress = NO;
    @try { [self.webView removeObserver:self forKeyPath:@"estimatedProgress"]; } @catch (NSException *) {}
  }
  if (@available(macOS 12.0, *)) {
    [self.webView pauseAllMediaPlaybackWithCompletionHandler:nil];
  }
  SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
  if ([self.webView respondsToSelector:clearBfcSel]) {
    reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(self.webView, clearBfcSel);
  }
  [self.webView stopLoading];
  self.webView.navigationDelegate = nil;
  self.webView.UIDelegate = nil;
  [self.webView removeFromSuperview];
  SEL closeSel = NSSelectorFromString(@"_close");
  if ([self.webView respondsToSelector:closeSel]) {
    reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(self.webView, closeSel);
  }
  self.webView = nil;
  self.loadedDataStore = nil;
}

- (void)setPanelOpen:(BOOL)open {
  _isOpen = open;
  if (open) {
    [self cancelIdleUnloadTimer];
    self.hidden = NO;
    [self ensureWebView];
    if (self.webView && self.webView.superview != self.webHost) {
      self.webView.frame = self.webHost.bounds;
      [self.webHost addSubview:self.webView];
    }
    if (@available(macOS 12.0, *)) {
      if (self.webView && !_windowOccluded) {
        [self.webView setAllMediaPlaybackSuspended:NO completionHandler:nil];
      }
    }
    [self setNeedsLayout:YES];
  } else {
    self.hidden = YES;
    if (self.webView) {
      if (@available(macOS 12.0, *)) {
        [self.webView setAllMediaPlaybackSuspended:YES completionHandler:nil];
      }
      SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
      if ([self.webView respondsToSelector:clearBfcSel]) {
        reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(self.webView, clearBfcSel);
      }
      if (self.webView.superview) {
        [self.webView removeFromSuperview];
      }
      [self scheduleIdleUnloadTimer];
    }
  }
}

- (void)syncDataStore:(WKWebsiteDataStore *)dataStore {
  if (!self.webView || !dataStore || self.loadedDataStore == dataStore) return;
  if (_isOpen) {
    [self ensureWebView];
  } else {
    [self destroyWebView];
  }
}

- (void)setWindowOccluded:(BOOL)occluded {
  if (_windowOccluded == occluded) return;
  _windowOccluded = occluded;
  if (!self.webView || !_isOpen) return;
  if (@available(macOS 12.0, *)) {
    [self.webView setAllMediaPlaybackSuspended:occluded completionHandler:nil];
  }
  self.webHost.hidden = occluded;
}

- (void)trimMemory {
  if (!self.webView) return;
  if (!_isOpen) {
    // Reclaim 100% of closed panel RAM immediately under memory pressure.
    [self destroyWebView];
    return;
  }
  SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
  if ([self.webView respondsToSelector:clearBfcSel]) {
    reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(self.webView, clearBfcSel);
  }
}

- (void)teardown {
  [self destroyWebView];
}

// MARK: - Actions & Status Feedback

- (void)showStatus:(NSString *)text {
  self.statusGen += 1;
  const NSUInteger gen = self.statusGen;
  self.statusLabel.stringValue = text ?: @"";
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
    ctx.duration = 0.14;
    self.statusLabel.animator.alphaValue = text.length ? 1.0 : 0.0;
  } completionHandler:nil];
  if (text.length) {
    __weak SlateChatPanel *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      SlateChatPanel *s = weakSelf;
      if (!s || s.statusGen != gen) return;
      [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.24;
        s.statusLabel.animator.alphaValue = 0.0;
      } completionHandler:nil];
    });
  }
}

- (void)startNewChat {
  [self ensureWebView];
  [self.webView loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:kChatGPTURL]]];
  [self showStatus:@"New chat"];
}

- (void)reloadChat {
  if (self.webView) [self.webView reload];
}

- (void)openInTabClicked:(id)sender {
  (void)sender;
  NSString *u = self.webView.URL.absoluteString;
  if (!u.length) u = kChatGPTURL;
  if (self.onOpenInNewTab) self.onOpenInNewTab(u);
}

- (void)closeClicked:(id)sender {
  (void)sender;
  if (self.onRequestClose) self.onRequestClose();
}

- (void)focusComposer {
  if (!self.webView) return;
  [self.window makeFirstResponder:self.webView];
  NSString *js = @R"JS(
    (function() {
      const el = document.querySelector('#prompt-textarea') ||
                 document.querySelector('div[contenteditable="true"][role="textbox"]') ||
                 document.querySelector('textarea');
      if (el) { el.focus(); }
    })();
  )JS";
  [self.webView evaluateJavaScript:js completionHandler:nil];
}

// MARK: - Composer Injection

- (void)injectTextIntoComposer:(NSString *)text statusOnSuccess:(NSString *)statusMsg {
  if (!text.length) return;
  [self ensureWebView];
  [self.window makeFirstResponder:self.webView];

  NSString *js = @R"JS(
    const text = payload;
    const el = document.querySelector('#prompt-textarea') ||
               document.querySelector('div[contenteditable="true"][role="textbox"]') ||
               document.querySelector('textarea');
    if (!el) return 'no-composer';
    el.focus();
    if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {
      const proto = Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value');
      const cur = el.value || '';
      const next = cur.length ? (cur + '\n\n' + text) : text;
      if (proto && proto.set) proto.set.call(el, next); else el.value = next;
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.scrollTop = el.scrollHeight;
      return 'ok';
    }
    const sel = window.getSelection();
    if (sel) {
      const range = document.createRange();
      range.selectNodeContents(el);
      range.collapse(false);
      sel.removeAllRanges();
      sel.addRange(range);
    }
    const existing = (el.innerText || '').trim();
    const toInsert = existing.length ? ('\n\n' + text) : text;
    let ok = false;
    try { ok = document.execCommand('insertText', false, toInsert); } catch (_) {}
    if (!ok) {
      try {
        const dt = new DataTransfer();
        dt.setData('text/plain', toInsert);
        el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
        ok = true;
      } catch (_) {}
    }
    if (!ok) {
      el.textContent = (existing.length ? existing + '\n\n' : '') + text;
      el.dispatchEvent(new InputEvent('input', { bubbles: true, data: toInsert, inputType: 'insertText' }));
    }
    el.scrollTop = el.scrollHeight;
    return 'ok';
  )JS";

  __weak SlateChatPanel *weakSelf = self;
  if (@available(macOS 11.0, *)) {
    [self.webView callAsyncJavaScript:js
                            arguments:@{@"payload": text}
                              inFrame:nil
                       inContentWorld:[WKContentWorld pageWorld]
                    completionHandler:^(id result, NSError *error) {
      SlateChatPanel *s = weakSelf;
      if (!s) return;
      if (!error && [result isKindOfClass:NSString.class] && [(NSString *)result isEqualToString:@"ok"]) {
        [s showStatus:statusMsg ?: @"Attached"];
      } else {
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        [pb setString:text forType:NSPasteboardTypeString];
        [s showStatus:@"Copied (⌘V)"];
      }
    }];
  }
}

- (void)injectPNGIntoComposer:(NSData *)pngData filename:(NSString *)filename {
  if (!pngData.length) {
    [self showStatus:@"No page"];
    return;
  }
  [self ensureWebView];
  [self.window makeFirstResponder:self.webView];

  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb clearContents];
  [pb setData:pngData forType:NSPasteboardTypePNG];

  NSString *b64 = [pngData base64EncodedStringWithOptions:0];
  NSString *js = @R"JS(
    const bin = atob(b64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    const file = new File([bytes], fname || 'slate-page.png', { type: 'image/png' });
    const el = document.querySelector('#prompt-textarea') ||
               document.querySelector('div[contenteditable="true"][role="textbox"]') ||
               document.querySelector('textarea');
    if (!el) return 'no-composer';
    el.focus();
    try {
      const dt = new DataTransfer();
      dt.items.add(file);
      const ev = new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true });
      el.dispatchEvent(ev);
      return 'ok';
    } catch (_) {}
    const fileInput = document.querySelector('input[type="file"]');
    if (fileInput) {
      try {
        const dt = new DataTransfer();
        dt.items.add(file);
        fileInput.files = dt.files;
        fileInput.dispatchEvent(new Event('change', { bubbles: true }));
        return 'ok';
      } catch (_) {}
    }
    return 'fallback';
  )JS";

  __weak SlateChatPanel *weakSelf = self;
  if (@available(macOS 11.0, *)) {
    [self.webView callAsyncJavaScript:js
                            arguments:@{@"b64": b64, @"fname": filename ?: @"slate-page.png"}
                              inFrame:nil
                       inContentWorld:[WKContentWorld pageWorld]
                    completionHandler:^(id result, NSError *error) {
      SlateChatPanel *s = weakSelf;
      if (!s) return;
      if (!error && [result isKindOfClass:NSString.class] && [(NSString *)result isEqualToString:@"ok"]) {
        [s showStatus:@"Screenshot attached"];
      } else {
        [s showStatus:@"Copied (⌘V)"];
      }
    }];
  }
}

// MARK: - Context Actions & Unified Minimalist Menu

- (void)attachPageClicked:(id)sender {
  (void)sender;
  if (!self.onExtractActivePage) return;
  [self showStatus:@"Reading…"];
  __weak SlateChatPanel *weakSelf = self;
  self.onExtractActivePage(^(NSString *title, NSString *url, NSString *selection, NSString *bodyText) {
    (void)selection;
    SlateChatPanel *s = weakSelf;
    if (!s) return;
    if (!url.length && !bodyText.length) {
      [s showStatus:@"No active page"];
      return;
    }
    NSMutableString *block = [NSMutableString string];
    [block appendFormat:@"[Page: %@]\n%@\n", title.length ? title : @"Untitled", url ?: @""];
    if (bodyText.length) [block appendFormat:@"\n%@\n", bodyText];
    [block appendString:@"\n"];
    [s injectTextIntoComposer:block statusOnSuccess:@"Page attached"];
  });
}

- (void)summarizePageClicked:(id)sender {
  (void)sender;
  if (!self.onExtractActivePage) return;
  [self showStatus:@"Reading…"];
  __weak SlateChatPanel *weakSelf = self;
  self.onExtractActivePage(^(NSString *title, NSString *url, NSString *selection, NSString *bodyText) {
    SlateChatPanel *s = weakSelf;
    if (!s) return;
    NSString *content = selection.length ? selection : bodyText;
    if (!url.length && !content.length) {
      [s showStatus:@"No active page"];
      return;
    }
    NSMutableString *block = [NSMutableString string];
    [block appendString:@"Summarize the key points concisely:\n\n"];
    [block appendFormat:@"%@ — %@\n", title.length ? title : @"Page", url ?: @""];
    if (content.length) [block appendFormat:@"\n%@", content];
    [s injectTextIntoComposer:block statusOnSuccess:@"Summary ready"];
  });
}

- (void)attachSelectionClicked:(id)sender {
  (void)sender;
  if (!self.onExtractActivePage) return;
  __weak SlateChatPanel *weakSelf = self;
  self.onExtractActivePage(^(NSString *title, NSString *url, NSString *selection, NSString *bodyText) {
    (void)bodyText;
    SlateChatPanel *s = weakSelf;
    if (!s) return;
    if (!selection.length) {
      [s showStatus:@"Highlight text first"];
      return;
    }
    NSString *block = [NSString stringWithFormat:@"> \"%@\"\n(from %@ — %@)\n\n",
                       selection, title.length ? title : @"Page", url ?: @""];
    [s injectTextIntoComposer:block statusOnSuccess:@"Selection attached"];
  });
}

- (void)attachScreenshotClicked:(id)sender {
  (void)sender;
  if (!self.onCaptureActiveScreenshot) return;
  [self showStatus:@"Capturing…"];
  __weak SlateChatPanel *weakSelf = self;
  self.onCaptureActiveScreenshot(^(NSData *pngData, NSString *title, NSString *url) {
    (void)title;
    (void)url;
    SlateChatPanel *s = weakSelf;
    if (!s) return;
    [s injectPNGIntoComposer:pngData filename:@"slate-tab.png"];
  });
}

- (void)showContextMenuClicked:(id)sender {
  (void)sender;
  NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Context"];

  NSMenuItem *sumItem = [[NSMenuItem alloc] initWithTitle:@"Summarize Current Page" action:@selector(summarizePageClicked:) keyEquivalent:@""];
  sumItem.target = self;
  sumItem.image = ChatSymbol(@"sparkles", 12.0, NSFontWeightMedium);
  [menu addItem:sumItem];

  NSMenuItem *selItem = [[NSMenuItem alloc] initWithTitle:@"Attach Highlighted Selection" action:@selector(attachSelectionClicked:) keyEquivalent:@""];
  selItem.target = self;
  selItem.image = ChatSymbol(@"text.cursor", 12.0, NSFontWeightMedium);
  [menu addItem:selItem];

  NSMenuItem *snapItem = [[NSMenuItem alloc] initWithTitle:@"Attach Page Screenshot" action:@selector(attachScreenshotClicked:) keyEquivalent:@""];
  snapItem.target = self;
  snapItem.image = ChatSymbol(@"camera", 12.0, NSFontWeightMedium);
  [menu addItem:snapItem];

  NSArray<SlateChatTabInfo *> *tabs = self.openTabsProvider ? self.openTabsProvider() : @[];
  if (tabs.count) {
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *allItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"All Open Tabs (%lu)", (unsigned long)tabs.count]
                                                     action:@selector(attachAllTabsMenuItem:)
                                              keyEquivalent:@""];
    allItem.target = self;
    allItem.representedObject = tabs;
    allItem.image = ChatSymbol(@"square.stack", 12.0, NSFontWeightMedium);
    [menu addItem:allItem];

    NSMutableArray<SlateChatTabInfo *> *splitTabs = [NSMutableArray array];
    for (SlateChatTabInfo *t in tabs) {
      if (t.inSplit) [splitTabs addObject:t];
    }
    if (splitTabs.count >= 2) {
      NSMenuItem *splitItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Active Split View (%lu tabs)", (unsigned long)splitTabs.count]
                                                         action:@selector(attachSplitTabsMenuItem:)
                                                  keyEquivalent:@""];
      splitItem.target = self;
      splitItem.representedObject = splitTabs;
      splitItem.image = ChatSymbol(@"rectangle.split.2x1", 12.0, NSFontWeightMedium);
      [menu addItem:splitItem];
    }

    NSMenu *tabSub = [[NSMenu alloc] initWithTitle:@"Pick a Tab"];
    for (SlateChatTabInfo *t in tabs) {
      NSString *label = t.title.length ? t.title : (t.url.length ? t.url : @"Untitled");
      if (label.length > 44) label = [[label substringToIndex:43] stringByAppendingString:@"…"];
      NSMenuItem *ti = [[NSMenuItem alloc] initWithTitle:label action:@selector(attachSingleTabMenuItem:) keyEquivalent:@""];
      ti.target = self;
      ti.representedObject = t;
      ti.state = t.selected ? NSControlStateValueOn : NSControlStateValueOff;
      [tabSub addItem:ti];
    }
    NSMenuItem *pickParent = [[NSMenuItem alloc] initWithTitle:@"Attach Specific Tab" action:nil keyEquivalent:@""];
    pickParent.image = ChatSymbol(@"macwindow", 12.0, NSFontWeightMedium);
    pickParent.submenu = tabSub;
    [menu addItem:pickParent];
  }

  [menu addItem:[NSMenuItem separatorItem]];
  NSMenuItem *reloadItem = [[NSMenuItem alloc] initWithTitle:@"Reload ChatGPT" action:@selector(reloadChat) keyEquivalent:@""];
  reloadItem.target = self;
  reloadItem.image = ChatSymbol(@"arrow.clockwise", 12.0, NSFontWeightMedium);
  [menu addItem:reloadItem];

  const NSPoint pt = NSMakePoint(0.0, NSHeight(self.contextMenuBtn.bounds) + 4.0);
  [menu popUpMenuPositioningItem:nil atLocation:pt inView:self.contextMenuBtn];
}

- (void)attachAllTabsMenuItem:(NSMenuItem *)sender {
  NSArray<SlateChatTabInfo *> *tabs = sender.representedObject;
  if (![tabs isKindOfClass:NSArray.class] || !tabs.count) return;
  NSMutableString *block = [NSMutableString stringWithFormat:@"[Open Tabs (%lu)]\n", (unsigned long)tabs.count];
  NSUInteger idx = 1;
  for (SlateChatTabInfo *t in tabs) {
    [block appendFormat:@"%lu. %@ — %@%@\n",
     (unsigned long)idx++,
     t.title.length ? t.title : @"Untitled",
     t.url ?: @"",
     t.selected ? @" (active)" : @""];
  }
  [block appendString:@"\n"];
  [self injectTextIntoComposer:block statusOnSuccess:[NSString stringWithFormat:@"%lu tabs attached", (unsigned long)tabs.count]];
}

- (void)attachSplitTabsMenuItem:(NSMenuItem *)sender {
  NSArray<SlateChatTabInfo *> *tabs = sender.representedObject;
  if (![tabs isKindOfClass:NSArray.class] || !tabs.count || !self.onExtractTabById) return;
  [self showStatus:@"Reading split…"];

  NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:tabs.count];
  for (NSUInteger i = 0; i < tabs.count; ++i) [parts addObject:@""];
  __block NSUInteger remaining = tabs.count;
  __weak SlateChatPanel *weakSelf = self;

  for (NSUInteger i = 0; i < tabs.count; ++i) {
    SlateChatTabInfo *info = tabs[i];
    self.onExtractTabById(info.tabId, ^(NSString *title, NSString *url, NSString *bodyText) {
      SlateChatPanel *s = weakSelf;
      if (!s) return;
      NSString *trimmed = bodyText.length > 5000 ? [[bodyText substringToIndex:5000] stringByAppendingString:@"\n…[truncated]"] : (bodyText ?: @"");
      parts[i] = [NSString stringWithFormat:@"[Pane %lu: %@]\n%@\n%@\n",
                  (unsigned long)(i + 1), title.length ? title : info.title, url.length ? url : info.url, trimmed];
      if (--remaining == 0) {
        NSString *combined = [[parts componentsJoinedByString:@"\n---\n"] stringByAppendingString:@"\n"];
        [s injectTextIntoComposer:combined statusOnSuccess:@"Split attached"];
      }
    });
  }
}

- (void)attachSingleTabMenuItem:(NSMenuItem *)sender {
  SlateChatTabInfo *info = sender.representedObject;
  if (![info isKindOfClass:SlateChatTabInfo.class] || !self.onExtractTabById) return;
  [self showStatus:@"Reading tab…"];
  __weak SlateChatPanel *weakSelf = self;
  self.onExtractTabById(info.tabId, ^(NSString *title, NSString *url, NSString *bodyText) {
    SlateChatPanel *s = weakSelf;
    if (!s) return;
    NSMutableString *block = [NSMutableString string];
    [block appendFormat:@"[Tab: %@]\n%@\n",
     title.length ? title : (info.title ?: @"Untitled"),
     url.length ? url : (info.url ?: @"")];
    if (bodyText.length) [block appendFormat:@"\n%@\n", bodyText];
    [block appendString:@"\n"];
    [s injectTextIntoComposer:block statusOnSuccess:@"Tab attached"];
  });
}

// MARK: - KVO & WKNavigationDelegate / WKUIDelegate

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
  (void)change;
  (void)context;
  if (object != self.webView || ![keyPath isEqualToString:@"estimatedProgress"]) return;
  const double p = self.webView.estimatedProgress;
  const CGFloat w = NSWidth(self.plateView.bounds);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.progressLayer.frame = NSMakeRect(0.0, kChatBarHeight - 1.5, w * (CGFloat)p, 1.5);
  self.progressLayer.opacity = (p > 0.02 && p < 0.995) ? 0.85f : 0.0f;
  [CATransaction commit];
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
  NSURL *url = navigationAction.request.URL;
  NSString *scheme = url.scheme.lowercaseString;
  if (navigationAction.navigationType == WKNavigationTypeLinkActivated &&
      ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) &&
      !IsAuthPopupHost(url.host) &&
      (navigationAction.modifierFlags & NSEventModifierFlagCommand) != 0) {
    if (self.onOpenInNewTab && url.absoluteString.length) {
      self.onOpenInNewTab(url.absoluteString);
    }
    decisionHandler(WKNavigationActionPolicyCancel);
    return;
  }
  decisionHandler(WKNavigationActionPolicyAllow);
}

- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
   forNavigationAction:(WKNavigationAction *)navigationAction
        windowFeatures:(WKWindowFeatures *)windowFeatures {
  (void)configuration;
  (void)windowFeatures;
  NSURL *url = navigationAction.request.URL;
  if (!url || !url.absoluteString.length) return nil;
  NSString *scheme = url.scheme.lowercaseString;
  if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return nil;
  if (IsAuthPopupHost(url.host)) {
    [webView loadRequest:navigationAction.request];
  } else if (self.onOpenInNewTab) {
    self.onOpenInNewTab(url.absoluteString);
  }
  return nil;
}

@end
