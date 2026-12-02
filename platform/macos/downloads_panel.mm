// File purpose: Implements a minimalist native toolbar download indicator and native
// download popover with hover-revealed actions, single-click open, file drag-out, and quick menus.

#import "platform/macos/downloads_panel.h"
#import "platform/macos/plate_components.h"
#import <QuartzCore/QuartzCore.h>
#include <cmath>

static constexpr CGFloat kDownloadsPanelWidth = 336.0;
static constexpr CGFloat kDownloadsRowHeight = 46.0;
static constexpr NSInteger kDownloadsMaxVisibleRows = 8;
static constexpr CGFloat kDownloadsHeaderHeight = 36.0;
static constexpr CGFloat kDownloadsSearchBarHeight = 32.0;
static constexpr CGFloat kDownloadsFooterHeight = 38.0;
static constexpr CGFloat kDownloadsPanelRadius = 14.0;
static constexpr CGFloat kDownloadsRowRadius = 8.0;
static constexpr CGFloat kDownloadsFileIconSize = 24.0;

static BOOL SlateDownloadsIsDark(NSView* view) {
 NSAppearance* app = view.effectiveAppearance ?: NSApp.effectiveAppearance;
 return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
         isEqualToString:NSAppearanceNameDarkAqua];
}

static NSImage* DownloadSymbol(NSString* name, NSString* label, CGFloat pt, NSFontWeight weight) {
 if (@available(macOS 11.0, *)) {
  NSImage* img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
  if (img) {
   NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
   return [img imageWithSymbolConfiguration:cfg] ?: img;
  }
 }
 return nil;
}

static NSMenuItem* MakeSymbolMenuItem(NSString* title, NSString* symbol, SEL action, id target, BOOL enabled) {
 NSMenuItem* mi = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
 mi.target = target;
 mi.enabled = enabled;
 if (symbol.length) {
  mi.image = DownloadSymbol(symbol, title, 12.5, NSFontWeightRegular);
 }
 return mi;
}

static NSImage* DownloadsRoundedMaskImage(CGFloat radius) {
 CGFloat edge = radius * 2.0 + 2.0;
 NSImage* img = [NSImage imageWithSize:NSMakeSize(edge, edge) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
  [[NSColor blackColor] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:dstRect xRadius:radius yRadius:radius] fill];
  return YES;
 }];
 img.capInsets = NSEdgeInsetsMake(radius, radius, radius, radius);
 img.resizingMode = NSImageResizingModeStretch;
 return img;
}

static CAMediaTimingFunction* DownloadsCurveEnter(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.33f :1.0f :0.68f :1.0f];
}

static CAMediaTimingFunction* DownloadsCurveHover(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.25f :0.1f :0.25f :1.0f];
}

#pragma mark - Minimalist Hover Text / Footer Button

@interface SlateDownloadFlatButton : NSView
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* leadingSymbol;
@property (nonatomic, assign) BOOL showChevron;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL fullRowStyle;
@property (nonatomic, copy) void (^onPress)(void);
@end

@implementation SlateDownloadFlatButton {
 NSTrackingArea* _track;
 BOOL _hovered;
 BOOL _pressed;
 CALayer* _pill;
 NSImageView* _icon;
 NSTextField* _label;
 NSImageView* _chevron;
}

- (instancetype)initWithFrame:(NSRect)frame {
 if ((self = [super initWithFrame:frame])) {
  _enabled = YES;
  self.wantsLayer = YES;
  _pill = [CALayer layer];
  _pill.cornerRadius = kDownloadsRowRadius;
  if (@available(macOS 11.0, *)) _pill.cornerCurve = kCACornerCurveContinuous;
  _pill.opacity = 0.0f;
  [self.layer addSublayer:_pill];

  _icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
  _icon.imageScaling = NSImageScaleProportionallyDown;
  _icon.hidden = YES;
  [self addSubview:_icon];

  _label = [NSTextField labelWithString:@""];
  _label.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:_label];

  _chevron = [[NSImageView alloc] initWithFrame:NSZeroRect];
  _chevron.imageScaling = NSImageScaleProportionallyDown;
  _chevron.image = DownloadSymbol(@"chevron.right", @"", 9.5, NSFontWeightSemibold);
  _chevron.hidden = YES;
  [self addSubview:_chevron];
 }
 return self;
}

- (void)setTitle:(NSString*)title {
 _title = [title copy];
 _label.stringValue = title ?: @"";
 [self setNeedsLayout:YES];
}

- (void)setLeadingSymbol:(NSString*)leadingSymbol {
 _leadingSymbol = [leadingSymbol copy];
 _icon.image = leadingSymbol.length ? DownloadSymbol(leadingSymbol, _title ?: @"", 12.5, NSFontWeightRegular) : nil;
 _icon.hidden = (_icon.image == nil);
 [self setNeedsLayout:YES];
}

- (void)setShowChevron:(BOOL)showChevron {
 _showChevron = showChevron;
 _chevron.hidden = !showChevron;
 [self setNeedsLayout:YES];
}

- (void)setEnabled:(BOOL)enabled {
 _enabled = enabled;
 self.alphaValue = enabled ? 1.0 : 0.38;
 [self updateStyleAnimated:NO];
}

- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if (_track) [self removeTrackingArea:_track];
 _track = [[NSTrackingArea alloc] initWithRect:self.bounds
                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                         owner:self
                                      userInfo:nil];
 [self addTrackingArea:_track];
}

- (void)mouseEntered:(NSEvent*)event {
 (void)event;
 _hovered = YES;
 [self updateStyleAnimated:YES];
}

- (void)mouseExited:(NSEvent*)event {
 (void)event;
 _hovered = NO;
 _pressed = NO;
 [self updateStyleAnimated:YES];
}

- (void)mouseDown:(NSEvent*)event {
 (void)event;
 if (!_enabled) return;
 _pressed = YES;
 [self updateStyleAnimated:NO];
}

- (void)mouseUp:(NSEvent*)event {
 NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
 BOOL inside = NSPointInRect(pt, self.bounds);
 _pressed = NO;
 [self updateStyleAnimated:YES];
 if (_enabled && inside && self.onPress) self.onPress();
}

- (void)viewDidChangeEffectiveAppearance {
 [super viewDidChangeEffectiveAppearance];
 [self updateStyleAnimated:NO];
}

- (void)layout {
 [super layout];
 CGFloat w = NSWidth(self.bounds);
 CGFloat h = NSHeight(self.bounds);
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _pill.frame = self.bounds;
 [CATransaction commit];

 if (self.fullRowStyle) {
  _label.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
  CGFloat x = 10.0;
  if (!_icon.hidden) {
   _icon.frame = NSMakeRect(x, round((h - 14.0) * 0.5), 15.0, 14.0);
   x += 22.0;
  }
  CGFloat rightPad = _chevron.hidden ? 10.0 : 24.0;
  _label.alignment = NSTextAlignmentLeft;
  _label.frame = NSMakeRect(x, round((h - 16.0) * 0.5), MAX(0, w - x - rightPad), 16.0);
  if (!_chevron.hidden) {
   _chevron.frame = NSMakeRect(w - 20.0, round((h - 11.0) * 0.5), 10.0, 11.0);
  }
 } else {
  _label.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
  _label.alignment = NSTextAlignmentCenter;
  _label.frame = NSMakeRect(6.0, round((h - 15.0) * 0.5), MAX(0, w - 12.0), 15.0);
 }
 [self updateStyleAnimated:NO];
}

- (void)updateStyleAnimated:(BOOL)animated {
 BOOL dark = SlateDownloadsIsDark(self);
 NSColor* baseInk = dark ? NSColor.whiteColor : NSColor.blackColor;
 BOOL showFill = _enabled && (_hovered || _pressed);
 CGFloat fillAlpha = _pressed ? (dark ? 0.14 : 0.10) : (dark ? 0.08 : 0.055);
 [CATransaction begin];
 [CATransaction setDisableActions:!animated];
 if (animated) {
  [CATransaction setAnimationDuration:_hovered ? 0.05 : 0.18];
  [CATransaction setAnimationTimingFunction:DownloadsCurveHover()];
 }
 _pill.backgroundColor = [baseInk colorWithAlphaComponent:fillAlpha].CGColor;
 _pill.opacity = showFill ? 1.0f : 0.0f;
 [CATransaction commit];

 NSColor* textCol = (_hovered && _enabled) ? NSColor.labelColor : NSColor.secondaryLabelColor;
 _label.textColor = textCol;
 _icon.contentTintColor = textCol;
 _chevron.contentTintColor = NSColor.tertiaryLabelColor;
}

@end

#pragma mark - Minimalist Download Row (with Hover Controls + File Drag-Out)

@interface SlateDownloadRowView : NSTableCellView <NSDraggingSource>
@property (nonatomic, strong) SlateDownloadItem* item;
@property (nonatomic, weak) SlateDownloadsPanel* panel;
- (void)configureWithItem:(SlateDownloadItem*)item;
@end

@implementation SlateDownloadRowView {
 NSTrackingArea* _track;
 BOOL _hovered;
 BOOL _pressed;
 NSPoint _mouseDownPt;
 BOOL _dragStarted;

 CALayer* _hoverPill;
 NSImageView* _fileImage;
 NSTextField* _filenameLabel;
 CALayer* _progressTrack;
 CALayer* _progressFill;
 NSTextField* _detailLabel;
 NSButton* _primaryBtn;
 NSButton* _secondaryBtn;
}

- (instancetype)initWithFrame:(NSRect)frame {
 if ((self = [super initWithFrame:frame])) {
  self.wantsLayer = YES;
  self.layer.masksToBounds = NO;

  _hoverPill = [CALayer layer];
  _hoverPill.cornerRadius = kDownloadsRowRadius;
  if (@available(macOS 11.0, *)) _hoverPill.cornerCurve = kCACornerCurveContinuous;
  _hoverPill.opacity = 0.0f;
  [self.layer addSublayer:_hoverPill];

  _fileImage = [[NSImageView alloc] initWithFrame:NSZeroRect];
  _fileImage.imageScaling = NSImageScaleProportionallyUpOrDown;
  [self addSubview:_fileImage];

  _filenameLabel = [NSTextField labelWithString:@""];
  _filenameLabel.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
  _filenameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
  [self addSubview:_filenameLabel];

  _progressTrack = [CALayer layer];
  _progressTrack.cornerRadius = 1.5;
  _progressTrack.masksToBounds = YES;
  _progressTrack.hidden = YES;
  [self.layer addSublayer:_progressTrack];

  _progressFill = [CALayer layer];
  _progressFill.cornerRadius = 1.5;
  [_progressTrack addSublayer:_progressFill];

  _detailLabel = [NSTextField labelWithString:@""];
  _detailLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightRegular];
  _detailLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:_detailLabel];

  _primaryBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(primaryAction:)];
  _secondaryBtn = [NSButton buttonWithTitle:@"" target:self action:@selector(secondaryAction:)];
  for (NSButton* btn in @[_primaryBtn, _secondaryBtn]) {
   btn.bordered = NO;
   btn.bezelStyle = NSBezelStyleInline;
   btn.imagePosition = NSImageOnly;
   btn.wantsLayer = YES;
   btn.refusesFirstResponder = YES;
   [self addSubview:btn];
  }
 }
 return self;
}

- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if (_track) [self removeTrackingArea:_track];
 _track = [[NSTrackingArea alloc] initWithRect:self.bounds
                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                         owner:self
                                      userInfo:nil];
 [self addTrackingArea:_track];
}

- (void)mouseEntered:(NSEvent*)event {
 (void)event;
 _hovered = YES;
 [self updateVisualStateAnimated:YES];
}

- (void)mouseExited:(NSEvent*)event {
 (void)event;
 _hovered = NO;
 _pressed = NO;
 [self updateVisualStateAnimated:YES];
}

- (void)viewDidChangeEffectiveAppearance {
 [super viewDidChangeEffectiveAppearance];
 [self updateVisualStateAnimated:NO];
}

- (void)layout {
 [super layout];
 CGFloat w = NSWidth(self.bounds);
 CGFloat h = NSHeight(self.bounds);

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _hoverPill.frame = NSMakeRect(0, 1.0, w, MAX(0, h - 2.0));
 [CATransaction commit];

 _fileImage.frame = NSMakeRect(10.0, round((h - kDownloadsFileIconSize) * 0.5), kDownloadsFileIconSize, kDownloadsFileIconSize);

 BOOL showSecondary = !_secondaryBtn.hidden;
 BOOL showPrimary = !_primaryBtn.hidden;
 CGFloat rightPad = 10.0;
 if (showSecondary) {
  _secondaryBtn.frame = NSMakeRect(w - 6.0 - 24.0, round((h - 24.0) * 0.5), 24.0, 24.0);
  rightPad = 32.0;
 }
 if (showPrimary) {
  CGFloat px = showSecondary ? (NSMinX(_secondaryBtn.frame) - 24.0) : (w - 6.0 - 24.0);
  _primaryBtn.frame = NSMakeRect(px, round((h - 24.0) * 0.5), 24.0, 24.0);
  rightPad = MAX(rightPad, w - px + 4.0);
 }

 CGFloat textX = 44.0;
 CGFloat textW = MAX(40.0, w - textX - rightPad);

 BOOL showProgress = !_progressTrack.hidden;
 if (showProgress) {
  _filenameLabel.frame = NSMakeRect(textX, h - 19.0, textW, 16.0);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _progressTrack.frame = NSMakeRect(textX, 18.0, textW, 3.0);
  CGFloat pct = (self.item && self.item.totalBytes > 0) ? MAX(0.03, MIN(1.0, self.item.progress)) : 0.28;
  _progressFill.frame = NSMakeRect(0, 0, round(textW * pct), 3.0);
  [CATransaction commit];
  _detailLabel.frame = NSMakeRect(textX, 3.0, textW, 13.0);
 } else {
  _filenameLabel.frame = NSMakeRect(textX, round(h * 0.5), textW, 16.0);
  _detailLabel.frame = NSMakeRect(textX, round(h * 0.5) - 15.0, textW, 14.0);
 }
}

- (void)configureWithItem:(SlateDownloadItem*)item {
 BOOL changed = (self.item != item);
 self.item = item;
 if (changed || !_fileImage.image) {
  _fileImage.image = item.fileIcon;
 }

 BOOL completed = (item.state == SlateDownloadStateCompleted);
 BOOL exists = !completed || item.fileAvailable;
 BOOL transferring = (item.state == SlateDownloadStateInProgress);
 BOOL paused = (item.state == SlateDownloadStatePaused);
 BOOL finishing = (item.state == SlateDownloadStateFinishing);
 BOOL active = transferring || paused || finishing;
 BOOL failedOrCancelled = (item.state == SlateDownloadStateFailed || item.state == SlateDownloadStateCancelled);

 _fileImage.alphaValue = exists ? 1.0 : 0.42;

 NSString* name = item.filename.length ? item.filename : @"Preparing…";
 if (completed && !exists) {
  NSDictionary* attrs = @{
   NSFontAttributeName: [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
   NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
   NSStrikethroughStyleAttributeName: @(NSUnderlineStyleSingle)
  };
  _filenameLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:name attributes:attrs];
 } else {
  _filenameLabel.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
  _filenameLabel.textColor = NSColor.labelColor;
  _filenameLabel.stringValue = name;
 }

 _detailLabel.stringValue = item.formattedStatus ?: @"";
 _detailLabel.textColor = (item.state == SlateDownloadStateFailed)
  ? [NSColor.systemRedColor colorWithAlphaComponent:0.88]
  : NSColor.secondaryLabelColor;

 _progressTrack.hidden = !active;

 if (transferring || paused) {
  _primaryBtn.hidden = NO;
  _primaryBtn.image = DownloadSymbol(paused ? @"play.circle.fill" : @"pause.circle.fill", paused ? @"Resume" : @"Pause", 14.5, NSFontWeightRegular);
  _primaryBtn.toolTip = paused ? @"Resume" : @"Pause";
  _primaryBtn.enabled = transferring || item.canResume;

  _secondaryBtn.hidden = NO;
  _secondaryBtn.image = DownloadSymbol(@"xmark.circle.fill", @"Cancel", 14.5, NSFontWeightRegular);
  _secondaryBtn.toolTip = @"Cancel";
  _secondaryBtn.enabled = YES;
 } else if (completed && exists) {
  _primaryBtn.hidden = NO;
  _primaryBtn.image = DownloadSymbol(@"magnifyingglass.circle.fill", @"Show in Finder", 14.5, NSFontWeightRegular);
  _primaryBtn.toolTip = @"Show in Finder";
  _primaryBtn.enabled = YES;
  _secondaryBtn.hidden = YES;
 } else if (failedOrCancelled && item.originalURL) {
  _primaryBtn.hidden = NO;
  _primaryBtn.image = DownloadSymbol(@"arrow.clockwise.circle.fill", @"Retry", 14.5, NSFontWeightRegular);
  _primaryBtn.toolTip = @"Retry Download";
  _primaryBtn.enabled = YES;
  _secondaryBtn.hidden = YES;
 } else {
  _primaryBtn.hidden = YES;
  _secondaryBtn.hidden = YES;
 }

 // Never attach a giant multi-line tooltip over the entire row.
 self.toolTip = nil;
 [self setNeedsLayout:YES];
 [self updateVisualStateAnimated:NO];
}

- (void)updateVisualStateAnimated:(BOOL)animated {
 BOOL dark = SlateDownloadsIsDark(self);
 NSColor* baseInk = dark ? NSColor.whiteColor : NSColor.blackColor;
 BOOL completed = (self.item.state == SlateDownloadStateCompleted && self.item.fileAvailable);
 BOOL active = (self.item.state == SlateDownloadStateInProgress || self.item.state == SlateDownloadStatePaused);

 CGFloat fillAlpha = (_pressed && completed) ? (dark ? 0.14 : 0.10) : (dark ? 0.08 : 0.055);

 [CATransaction begin];
 [CATransaction setDisableActions:!animated];
 if (animated) {
  [CATransaction setAnimationDuration:_hovered ? 0.05 : 0.18];
  [CATransaction setAnimationTimingFunction:DownloadsCurveHover()];
 }
 _hoverPill.backgroundColor = [baseInk colorWithAlphaComponent:fillAlpha].CGColor;
 _hoverPill.opacity = (_hovered || _pressed) ? 1.0f : 0.0f;

 // Progress bar colors: clean monochrome/accent fill, muted when paused.
 _progressTrack.backgroundColor = [baseInk colorWithAlphaComponent:dark ? 0.12 : 0.09].CGColor;
 NSColor* fillColor = (self.item.state == SlateDownloadStatePaused)
  ? NSColor.tertiaryLabelColor
  : (self.panel.accentInk ?: NSColor.labelColor);
 _progressFill.backgroundColor = fillColor.CGColor;
 [CATransaction commit];

 // Hover actions: finished & retry icons fade in quietly only on hover; active pause/cancel stay visible.
 CGFloat actionAlpha = active ? 0.78 : (_hovered ? 0.78 : 0.0);
 NSColor* btnTint = NSColor.secondaryLabelColor;
 _primaryBtn.contentTintColor = btnTint;
 _secondaryBtn.contentTintColor = btnTint;

 if (animated) {
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
   ctx.duration = _hovered ? 0.06 : 0.16;
   ctx.timingFunction = DownloadsCurveHover();
   _primaryBtn.animator.alphaValue = _primaryBtn.hidden ? 0.0 : actionAlpha;
   _secondaryBtn.animator.alphaValue = _secondaryBtn.hidden ? 0.0 : actionAlpha;
  } completionHandler:nil];
 } else {
  _primaryBtn.alphaValue = _primaryBtn.hidden ? 0.0 : actionAlpha;
  _secondaryBtn.alphaValue = _secondaryBtn.hidden ? 0.0 : actionAlpha;
 }
}

- (void)primaryAction:(id)sender {
 (void)sender;
 if (!self.item) return;
 if (self.item.state == SlateDownloadStateInProgress) {
  [self.item pause];
 } else if (self.item.state == SlateDownloadStatePaused && self.item.canResume) {
  [self.item resume];
 } else if (self.item.state == SlateDownloadStateCompleted && self.item.fileAvailable) {
  [self.panel hidePanel];
  [self.item showInFinder];
 } else if ((self.item.state == SlateDownloadStateFailed || self.item.state == SlateDownloadStateCancelled) && self.item.originalURL) {
  [[SlateDownloadManager sharedManager] retryDownloadItem:self.item];
 }
}

- (void)secondaryAction:(id)sender {
 (void)sender;
 if (!self.item) return;
 if (self.item.state == SlateDownloadStateInProgress || self.item.state == SlateDownloadStatePaused) {
  [self.item cancel];
 }
}

#pragma mark - Single-click open + Drag file out to Finder/Desktop/Apps

- (void)mouseDown:(NSEvent*)event {
 _mouseDownPt = [self convertPoint:event.locationInWindow fromView:nil];
 _dragStarted = NO;
 _pressed = YES;
 [self updateVisualStateAnimated:NO];
}

- (void)mouseDragged:(NSEvent*)event {
 if (_dragStarted || !self.item || !self.item.fileAvailable || !self.item.destinationURL) return;
 NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
 if (hypot(pt.x - _mouseDownPt.x, pt.y - _mouseDownPt.y) < 4.5) return;

 _dragStarted = YES;
 _pressed = NO;
 [self updateVisualStateAnimated:NO];

 NSDraggingItem* dragItem = [[NSDraggingItem alloc] initWithPasteboardWriter:self.item.destinationURL];
 NSImage* icon = self.item.fileIcon ?: DownloadSymbol(@"doc", @"", 28.0, NSFontWeightRegular);
 NSRect dragRect = NSMakeRect(pt.x - 16.0, pt.y - 16.0, 32.0, 32.0);
 [dragItem setDraggingFrame:dragRect contents:icon];
 [self beginDraggingSessionWithItems:@[dragItem] event:event source:self];
}

- (void)mouseUp:(NSEvent*)event {
 NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
 BOOL inside = NSPointInRect(pt, self.bounds);
 _pressed = NO;
 [self updateVisualStateAnimated:YES];

 if (!_dragStarted && inside && self.item.state == SlateDownloadStateCompleted && self.item.fileAvailable) {
  [self.panel hidePanel];
  [self.item openFile];
 }
 _dragStarted = NO;
}

- (NSDragOperation)draggingSession:(NSDraggingSession*)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
 (void)session;
 return (context == NSDraggingContextOutsideApplication)
  ? (NSDragOperationCopy | NSDragOperationMove | NSDragOperationLink)
  : NSDragOperationCopy;
}

#pragma mark - Download Context Menu

- (NSMenu*)menuForEvent:(NSEvent*)event {
 (void)event;
 if (!self.item) return nil;
 NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Download"];
 menu.autoenablesItems = NO;

 BOOL active = (self.item.state == SlateDownloadStateInProgress || self.item.state == SlateDownloadStatePaused || self.item.state == SlateDownloadStateFinishing);
 BOOL paused = (self.item.state == SlateDownloadStatePaused);
 BOOL exists = self.item.fileAvailable;

 if (active) {
  NSMenuItem* openDone = MakeSymbolMenuItem(@"Open When Done", nil, @selector(toggleOpenWhenDone:), self, YES);
  openDone.state = self.item.openWhenDone ? NSControlStateValueOn : NSControlStateValueOff;
  [menu addItem:openDone];

  if (paused) {
   [menu addItem:MakeSymbolMenuItem(@"Resume", @"play", @selector(resumeAction:), self, self.item.canResume)];
  } else {
   [menu addItem:MakeSymbolMenuItem(@"Pause", @"pause", @selector(pauseAction:), self, self.item.state == SlateDownloadStateInProgress)];
  }
  [menu addItem:MakeSymbolMenuItem(@"Cancel", @"xmark.circle", @selector(cancelAction:), self, YES)];
 } else {
  if (self.item.state == SlateDownloadStateFailed || self.item.state == SlateDownloadStateCancelled) {
   [menu addItem:MakeSymbolMenuItem(@"Retry Download", @"arrow.clockwise", @selector(retryAction:), self, self.item.originalURL != nil)];
  } else {
   [menu addItem:MakeSymbolMenuItem(@"Open", @"arrow.up.forward.app", @selector(openAction:), self, exists)];
   [menu addItem:MakeSymbolMenuItem(@"Show in Finder", @"folder", @selector(revealAction:), self, exists)];
  }
 }

 [menu addItem:NSMenuItem.separatorItem];
 [menu addItem:MakeSymbolMenuItem(@"Copy Link", @"link", @selector(copyLinkAction:), self, self.item.originalURL != nil)];

 [menu addItem:NSMenuItem.separatorItem];
 [menu addItem:MakeSymbolMenuItem(@"Remove from List", @"minus.circle", @selector(removeAction:), self, !active)];
 if (exists) {
  [menu addItem:MakeSymbolMenuItem(@"Move to Trash", @"trash", @selector(trashAction:), self, YES)];
 }
 return menu;
}

- (void)toggleOpenWhenDone:(id)sender { (void)sender; self.item.openWhenDone = !self.item.openWhenDone; }
- (void)pauseAction:(id)sender { (void)sender; [self.item pause]; }
- (void)resumeAction:(id)sender { (void)sender; [self.item resume]; }
- (void)cancelAction:(id)sender { (void)sender; [self.item cancel]; }
- (void)retryAction:(id)sender { (void)sender; [[SlateDownloadManager sharedManager] retryDownloadItem:self.item]; }
- (void)openAction:(id)sender { (void)sender; [self.panel hidePanel]; [self.item openFile]; }
- (void)revealAction:(id)sender { (void)sender; [self.panel hidePanel]; [self.item showInFinder]; }
- (void)copyLinkAction:(id)sender {
 (void)sender;
 if (!self.item.originalURL.absoluteString.length) return;
 [NSPasteboard.generalPasteboard clearContents];
 [NSPasteboard.generalPasteboard setString:self.item.originalURL.absoluteString forType:NSPasteboardTypeString];
}
- (void)removeAction:(id)sender { (void)sender; [[SlateDownloadManager sharedManager] removeItem:self.item]; }
- (void)trashAction:(id)sender { (void)sender; [self.item moveToTrash]; }

@end

#pragma mark - Minimalist Toolbar Download Button (with Progress Ring + Quick Right-Click Menu)

@implementation SlateDownloadButton {
 NSTrackingArea* _trackingArea;
 BOOL _completedPulse;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
 self = [super initWithFrame:frameRect];
 if (self) {
  self.wantsLayer = YES;
  self.toolTip = @"Downloads (⌘J)";
  self.accessibilityRole = NSAccessibilityButtonRole;
  self.accessibilityLabel = @"Downloads";
  [self updateStatus];
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self selector:@selector(onDownloadsChanged:) name:SlateDownloadsChangedNotification object:nil];
  [nc addObserver:self selector:@selector(onDownloadProgress:) name:SlateDownloadProgressNotification object:nil];
  [nc addObserver:self selector:@selector(onDownloadCompleted:) name:SlateDownloadCompletedNotification object:nil];
 }
 return self;
}

- (void)dealloc {
 [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if (_trackingArea) [self removeTrackingArea:_trackingArea];
 _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                              options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                                owner:self
                                             userInfo:nil];
 [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent*)event {
 (void)event;
 self.hovered = YES;
 [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent*)event {
 (void)event;
 self.hovered = NO;
 [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent*)event {
 (void)event;
 [[SlateDownloadsPanel sharedPanel] toggleForButton:self inWindow:self.window];
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
 (void)event;
 NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Downloads"];
 menu.autoenablesItems = NO;

 NSMenuItem* showItem = MakeSymbolMenuItem(@"Show Downloads", @"arrow.down.circle", @selector(menuShowDownloads:), self, YES);
 showItem.keyEquivalent = @"j";
 showItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 [menu addItem:showItem];
 [menu addItem:MakeSymbolMenuItem(@"Open Downloads Folder", @"folder", @selector(menuOpenFolder:), self, YES)];

 BOOL hasClearable = NO;
 for (SlateDownloadItem* it in SlateDownloadManager.sharedManager.items) {
  if (it.state != SlateDownloadStateInProgress && it.state != SlateDownloadStatePaused && it.state != SlateDownloadStateFinishing) {
   hasClearable = YES;
   break;
  }
 }
 [menu addItem:NSMenuItem.separatorItem];
 [menu addItem:MakeSymbolMenuItem(@"Clear Downloads", @"xmark.circle", @selector(menuClearDownloads:), self, hasClearable)];
 return menu;
}

- (void)menuShowDownloads:(id)sender { (void)sender; [[SlateDownloadsPanel sharedPanel] showForButton:self inWindow:self.window]; }
- (void)menuOpenFolder:(id)sender { (void)sender; [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:SlateDownloadManager.sharedManager.downloadsDirectory]]; }
- (void)menuClearDownloads:(id)sender {
 (void)sender;
 [[SlateDownloadsPanel sharedPanel] hidePanel];
 [SlateDownloadManager.sharedManager clearCompleted];
}

- (BOOL)accessibilityPerformPress {
 [[SlateDownloadsPanel sharedPanel] toggleForButton:self inWindow:self.window];
 return YES;
}

- (void)onDownloadsChanged:(NSNotification*)note { (void)note; [self updateStatus]; }
- (void)onDownloadProgress:(NSNotification*)note { (void)note; [self updateStatus]; }
- (void)onDownloadCompleted:(NSNotification*)note {
 (void)note;
 _completedPulse = YES;
 [self setNeedsDisplay:YES];
 __weak SlateDownloadButton* weakSelf = self;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
  SlateDownloadButton* strongSelf = weakSelf;
  if (!strongSelf) return;
  strongSelf->_completedPulse = NO;
  [strongSelf setNeedsDisplay:YES];
 });
}

- (void)updateStatus {
 SlateDownloadManager* mgr = [SlateDownloadManager sharedManager];
 self.hasActiveDownloads = mgr.hasActiveDownloads;
 self.progress = mgr.overallProgress;
 self.accessibilityValue = mgr.hasActiveDownloads
  ? [NSString stringWithFormat:@"%lu active downloads", (unsigned long)mgr.activeDownloads.count]
  : @"No active downloads";
 [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
 (void)dirtyRect;
 const NSRect bounds = self.bounds;
 NSColor* ink = self.barInk ?: NSColor.labelColor;
 NSColor* muted = self.barMuted ?: [ink colorWithAlphaComponent:0.68];
 NSColor* activeColor = self.accentInk ?: ink;

 if (self.active || self.hovered) {
  NSBezierPath* bg = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5) xRadius:6.0 yRadius:6.0];
  [[ink colorWithAlphaComponent:self.active ? 0.14 : 0.08] setFill];
  [bg fill];
 }

 const NSPoint center = NSMakePoint(round(bounds.size.width * 0.5), round(bounds.size.height * 0.5));
 const CGFloat radius = 7.75;

 if (self.hasActiveDownloads) {
  NSBezierPath* track = [NSBezierPath bezierPath];
  [track appendBezierPathWithArcWithCenter:center radius:radius startAngle:0 endAngle:360];
  track.lineWidth = 1.6;
  [[ink colorWithAlphaComponent:0.18] setStroke];
  [track stroke];

  CGFloat pct = MAX(0.03, MIN(1.0, self.progress));
  NSBezierPath* prog = [NSBezierPath bezierPath];
  [prog appendBezierPathWithArcWithCenter:center radius:radius startAngle:90.0 endAngle:90.0 - (pct * 360.0) clockwise:YES];
  prog.lineWidth = 1.6;
  prog.lineCapStyle = NSLineCapStyleRound;
  [activeColor setStroke];
  [prog stroke];

  NSBezierPath* arrow = [NSBezierPath bezierPath];
  [arrow moveToPoint:NSMakePoint(center.x, center.y + 3.5)];
  [arrow lineToPoint:NSMakePoint(center.x, center.y - 2.75)];
  [arrow moveToPoint:NSMakePoint(center.x - 2.6, center.y - 0.5)];
  [arrow lineToPoint:NSMakePoint(center.x, center.y - 3.1)];
  [arrow lineToPoint:NSMakePoint(center.x + 2.6, center.y - 0.5)];
  arrow.lineWidth = 1.3;
  arrow.lineCapStyle = NSLineCapStyleRound;
  arrow.lineJoinStyle = NSLineJoinStyleRound;
  [activeColor setStroke];
  [arrow stroke];
  return;
 }

 NSString* symName = _completedPulse ? @"checkmark.circle" : @"arrow.down.circle";
 NSImage* sym = DownloadSymbol(symName, @"Downloads", 14.5, NSFontWeightRegular);
 if (sym) {
  NSColor* tint = _completedPulse ? activeColor : ((self.hovered || self.active) ? ink : muted);
  NSImage* tinted = [sym copy];
  [tinted lockFocus];
  [tint set];
  NSRectFillUsingOperation(NSMakeRect(0, 0, tinted.size.width, tinted.size.height), NSCompositingOperationSourceAtop);
  [tinted unlockFocus];
  NSRect imgRect = NSMakeRect(round((bounds.size.width - tinted.size.width) * 0.5),
                              round((bounds.size.height - tinted.size.height) * 0.5),
                              tinted.size.width, tinted.size.height);
  [tinted drawInRect:imgRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
 }
}

@end

#pragma mark - Minimalist Downloads Popover

@interface SlateDownloadsPanel () <NSTextFieldDelegate>
@end

@implementation SlateDownloadsPanel {
 NSView* _container;
 NSVisualEffectView* _card;
 NSTextField* _headerLabel;
 SlateDownloadFlatButton* _clearBtn;
 NSView* _searchBox;
 NSTextField* _searchField;
 BOOL _searchVisible;
 NSScrollView* _scroll;
 NSTableView* _table;
 NSTextField* _emptyLabel;
 CALayer* _footerDivider;
 SlateDownloadFlatButton* _folderBtn;
 NSArray<SlateDownloadItem*>* _visibleItems;
 id _dismissMonitor;
 __weak NSView* _anchor;
 BOOL _closing;
}

+ (instancetype)sharedPanel {
 static SlateDownloadsPanel* panel;
 static dispatch_once_t once;
 dispatch_once(&once, ^{
  panel = [[self alloc] initWithContentRect:NSMakeRect(0, 0, kDownloadsPanelWidth, 240)
                                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                    backing:NSBackingStoreBuffered
                                      defer:NO];
 });
 return panel;
}

- (BOOL)canBecomeKeyWindow { return YES; }

- (instancetype)initWithContentRect:(NSRect)rect styleMask:(NSWindowStyleMask)mask backing:(NSBackingStoreType)backing defer:(BOOL)defer {
 if ((self = [super initWithContentRect:rect styleMask:mask backing:backing defer:defer])) {
  self.opaque = NO;
  self.backgroundColor = NSColor.clearColor;
  self.hasShadow = YES;
  self.level = NSPopUpMenuWindowLevel;
  self.hidesOnDeactivate = YES;
  self.releasedWhenClosed = NO;
  self.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
  self.accessibilityLabel = @"Downloads";

  _container = [[NSView alloc] initWithFrame:rect];
  _container.wantsLayer = YES;
  _container.layer.backgroundColor = NSColor.clearColor.CGColor;
  _container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  self.contentView = _container;

  _card = [[NSVisualEffectView alloc] initWithFrame:_container.bounds];
  _card.material = NSVisualEffectMaterialPopover;
  _card.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  _card.state = NSVisualEffectStateActive;
  _card.maskImage = DownloadsRoundedMaskImage(kDownloadsPanelRadius);
  _card.wantsLayer = YES;
  _card.layer.cornerRadius = kDownloadsPanelRadius;
  if (@available(macOS 11.0, *)) _card.layer.cornerCurve = kCACornerCurveContinuous;
  _card.layer.masksToBounds = YES;
  _card.layer.borderWidth = 0.5;
  _card.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [_container addSubview:_card];

  // Minimal tracked caption header
  _headerLabel = [NSTextField labelWithString:@"DOWNLOADS"];
  [_card addSubview:_headerLabel];

  __weak SlateDownloadsPanel* weakSelf = self;
  _clearBtn = [[SlateDownloadFlatButton alloc] initWithFrame:NSZeroRect];
  _clearBtn.title = @"Clear";
  _clearBtn.fullRowStyle = NO;
  _clearBtn.toolTip = @"Clear finished downloads from list";
  _clearBtn.onPress = ^{
   SlateDownloadsPanel* strong = weakSelf;
   if (!strong) return;
   [strong hidePanel];
   [SlateDownloadManager.sharedManager clearCompleted];
  };
  [_card addSubview:_clearBtn];

  // Hidden-by-default minimal inline search pill (revealed with ⌘F)
  _searchBox = [[NSView alloc] initWithFrame:NSZeroRect];
  _searchBox.wantsLayer = YES;
  _searchBox.layer.cornerRadius = 7.0;
  if (@available(macOS 11.0, *)) _searchBox.layer.cornerCurve = kCACornerCurveContinuous;
  _searchBox.hidden = YES;
  [_card addSubview:_searchBox];

  _searchField = [[NSTextField alloc] initWithFrame:NSZeroRect];
  _searchField.bordered = NO;
  _searchField.drawsBackground = NO;
  _searchField.focusRingType = NSFocusRingTypeNone;
  _searchField.font = [NSFont systemFontOfSize:12.0];
  _searchField.placeholderString = @"Filter downloads…";
  _searchField.delegate = self;
  [_searchBox addSubview:_searchField];

  _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
  _scroll.drawsBackground = NO;
  _scroll.hasVerticalScroller = YES;
  _scroll.hasHorizontalScroller = NO;
  _scroll.horizontalScrollElasticity = NSScrollElasticityNone;
  _scroll.autohidesScrollers = YES;
  _scroll.borderType = NSNoBorder;

  _table = [[NSTableView alloc] initWithFrame:NSZeroRect];
  if (@available(macOS 11.0, *)) {
   _table.style = NSTableViewStylePlain;
  }
  _table.headerView = nil;
  _table.backgroundColor = NSColor.clearColor;
  _table.rowHeight = kDownloadsRowHeight;
  _table.intercellSpacing = NSMakeSize(0, 0);
  _table.dataSource = self;
  _table.delegate = self;
  _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"download"];
  col.resizingMask = NSTableColumnAutoresizingMask;
  col.width = kDownloadsPanelWidth - 12.0;
  [_table addTableColumn:col];
  _scroll.documentView = _table;
  [_card addSubview:_scroll];

  _emptyLabel = [NSTextField labelWithString:@"No downloads yet"];
  _emptyLabel.alignment = NSTextAlignmentCenter;
  _emptyLabel.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
  _emptyLabel.textColor = NSColor.secondaryLabelColor;
  [_card addSubview:_emptyLabel];

  _footerDivider = [CALayer layer];
  [_card.layer addSublayer:_footerDivider];

  _folderBtn = [[SlateDownloadFlatButton alloc] initWithFrame:NSZeroRect];
  _folderBtn.title = @"Open Downloads Folder";
  _folderBtn.leadingSymbol = @"folder";
  _folderBtn.showChevron = YES;
  _folderBtn.fullRowStyle = YES;
  _folderBtn.onPress = ^{
   SlateDownloadsPanel* strong = weakSelf;
   if (strong) [strong hidePanel];
   [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:SlateDownloadManager.sharedManager.downloadsDirectory]];
  };
  [_card addSubview:_folderBtn];

  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appDeactivated:) name:NSApplicationDidResignActiveNotification object:NSApp];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(downloadsChanged:) name:SlateDownloadsChangedNotification object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(progressChanged:) name:SlateDownloadProgressNotification object:nil];
 }
 return self;
}

- (void)applyChromeColors {
 BOOL dark = SlateDownloadsIsDark(_card);
 NSColor* borderCol = dark ? [NSColor.whiteColor colorWithAlphaComponent:0.13] : [NSColor.blackColor colorWithAlphaComponent:0.09];
 NSColor* divCol = dark ? [NSColor.whiteColor colorWithAlphaComponent:0.08] : [NSColor.blackColor colorWithAlphaComponent:0.07];
 NSColor* searchBg = dark ? [NSColor.whiteColor colorWithAlphaComponent:0.07] : [NSColor.blackColor colorWithAlphaComponent:0.05];

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _card.layer.borderColor = borderCol.CGColor;
 _footerDivider.backgroundColor = divCol.CGColor;
 _searchBox.layer.backgroundColor = searchBg.CGColor;
 [CATransaction commit];
}

- (CGFloat)desiredHeightForScreen:(NSRect)screen {
 CGFloat searchH = _searchVisible ? kDownloadsSearchBarHeight : 0.0;
 CGFloat listH = (_visibleItems.count == 0)
  ? 46.0
  : (MIN((NSInteger)_visibleItems.count, kDownloadsMaxVisibleRows) * kDownloadsRowHeight + 4.0);
 CGFloat total = kDownloadsHeaderHeight + searchH + listH + 1.0 + kDownloadsFooterHeight + 4.0;
 return MIN(total, NSHeight(screen) - 48.0);
}

- (void)layoutContents {
 [self applyChromeColors];
 CGFloat w = NSWidth(_card.bounds);
 CGFloat h = NSHeight(_card.bounds);

 // Header row (top)
 CGFloat headerY = h - kDownloadsHeaderHeight;
 _headerLabel.frame = NSMakeRect(16.0, headerY + 9.0, w - 76.0, 15.0);
 _clearBtn.frame = NSMakeRect(w - 58.0, headerY + 6.0, 48.0, 22.0);

 CGFloat contentTop = headerY;
 if (_searchVisible) {
  _searchBox.hidden = NO;
  _searchBox.frame = NSMakeRect(12.0, contentTop - 26.0, w - 24.0, 24.0);
  _searchField.frame = NSMakeRect(8.0, 3.0, MAX(20.0, NSWidth(_searchBox.bounds) - 16.0), 18.0);
  contentTop -= kDownloadsSearchBarHeight;
 } else {
  _searchBox.hidden = YES;
 }

 // Footer row (bottom)
 CGFloat footerTop = kDownloadsFooterHeight;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _footerDivider.frame = NSMakeRect(10.0, footerTop, MAX(0, w - 20.0), 0.5);
 [CATransaction commit];
 _folderBtn.frame = NSMakeRect(6.0, 4.0, w - 12.0, kDownloadsFooterHeight - 8.0);

 // List or empty caption
 CGFloat listBottom = footerTop + 3.0;
 CGFloat listH = MAX(32.0, contentTop - listBottom);
 _scroll.frame = NSMakeRect(6.0, listBottom, w - 12.0, listH);
 _emptyLabel.frame = NSMakeRect(16.0, listBottom + round((listH - 18.0) * 0.5), w - 32.0, 18.0);
 CGFloat colW = MAX(80.0, _scroll.contentSize.width > 0 ? _scroll.contentSize.width : (w - 12.0));
 NSTableColumn* col = _table.tableColumns.firstObject;
 col.minWidth = colW;
 col.maxWidth = colW;
 col.width = colW;
 [_table setFrameSize:NSMakeSize(colW, MAX(NSHeight(_table.frame), listH))];
 [_table sizeLastColumnToFit];
 [_scroll.contentView scrollToPoint:NSMakePoint(0, _scroll.contentView.bounds.origin.y)];
 [_scroll reflectScrolledClipView:_scroll.contentView];
}

- (void)updateHeaderCaption {
 SlateDownloadManager* mgr = SlateDownloadManager.sharedManager;
 NSUInteger active = mgr.activeDownloads.count;
 NSString* caption = active > 0
  ? [NSString stringWithFormat:@"%lu DOWNLOADING", (unsigned long)active]
  : @"DOWNLOADS";
 NSDictionary* attrs = @{
  NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
  NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
  NSKernAttributeName: @(0.65)
 };
 _headerLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:caption attributes:attrs];
}

- (void)refreshList {
 NSString* query = _searchVisible ? _searchField.stringValue : @"";
 NSMutableArray<SlateDownloadItem*>* matches = [NSMutableArray array];
 BOOL hasClearable = NO;
 for (SlateDownloadItem* item in SlateDownloadManager.sharedManager.items) {
  BOOL active = (item.state == SlateDownloadStateInProgress || item.state == SlateDownloadStatePaused || item.state == SlateDownloadStateFinishing);
  if (!active) hasClearable = YES;
  if (query.length) {
   BOOL hitName = [item.filename rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound;
   BOOL hitHost = [(item.originalURL.host ?: @"") rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound;
   if (!hitName && !hitHost) continue;
  }
  [matches addObject:item];
 }
 [matches sortUsingComparator:^NSComparisonResult(SlateDownloadItem* a, SlateDownloadItem* b) {
  BOOL aa = (a.state == SlateDownloadStateInProgress || a.state == SlateDownloadStatePaused || a.state == SlateDownloadStateFinishing);
  BOOL bb = (b.state == SlateDownloadStateInProgress || b.state == SlateDownloadStatePaused || b.state == SlateDownloadStateFinishing);
  if (aa != bb) return aa ? NSOrderedAscending : NSOrderedDescending;
  return [b.startDate compare:a.startDate];
 }];
 _visibleItems = matches;
 [_table reloadData];
 _scroll.hidden = (matches.count == 0);
 _emptyLabel.hidden = (matches.count > 0);
 _emptyLabel.stringValue = query.length ? @"No matching downloads" : @"No downloads yet";
 _clearBtn.hidden = !hasClearable;
 [self updateHeaderCaption];

 if (self.isVisible && _anchor && _anchor.window) {
  [self repositionForAnchor:_anchor inWindow:_anchor.window animated:NO];
 } else {
  [self layoutContents];
 }
}

- (void)downloadsChanged:(NSNotification*)note {
 (void)note;
 if (self.isVisible) [self refreshList];
}

- (void)progressChanged:(NSNotification*)note {
 (void)note;
 if (!self.isVisible) return;
 for (NSInteger row = 0; row < (NSInteger)_visibleItems.count; ++row) {
  SlateDownloadRowView* view = [_table viewAtColumn:0 row:row makeIfNecessary:NO];
  if (view) [view configureWithItem:_visibleItems[row]];
 }
 [self updateHeaderCaption];
}

- (void)controlTextDidChange:(NSNotification*)obj {
 if (obj.object == _searchField) [self refreshList];
}

- (void)repositionForAnchor:(NSView*)anchor inWindow:(NSWindow*)window animated:(BOOL)animated {
 NSRect target = [window convertRectToScreen:[anchor convertRect:anchor.bounds toView:nil]];
 NSRect screen = (window.screen ?: NSScreen.mainScreen).visibleFrame;
 CGFloat w = MIN(kDownloadsPanelWidth, NSWidth(screen) - 24.0);
 CGFloat h = [self desiredHeightForScreen:screen];

 // Smart placement: open above when anchored in lower half (sidebar footer),
 // open below when anchored in top toolbar.
 BOOL openAbove = (NSMidY(target) < NSMidY(window.frame));
 CGFloat x = NSMaxX(target) - w + 4.0;
 if (NSMidX(target) < NSMidX(window.frame)) {
  x = NSMinX(target) - 6.0;
 }
 x = MIN(MAX(NSMinX(screen) + 12.0, x), NSMaxX(screen) - w - 12.0);
 CGFloat y = openAbove ? (NSMaxY(target) + 8.0) : (NSMinY(target) - h - 8.0);
 y = MAX(NSMinY(screen) + 12.0, MIN(y, NSMaxY(screen) - h - 12.0));

 [self setFrame:NSMakeRect(round(x), round(y), round(w), round(h)) display:YES animate:animated];
 _card.frame = _container.bounds;
 [self layoutContents];
 [self invalidateShadow];
}

- (void)showForButton:(NSView*)anchor inWindow:(NSWindow*)window {
 if (!anchor || anchor.window != window) return;
 _closing = NO;
 _anchor = anchor;
 _searchVisible = NO;
 _searchField.stringValue = @"";
 [self refreshList];
 [self repositionForAnchor:anchor inWindow:window animated:NO];

 if (self.parentWindow != window) {
  if (self.parentWindow) [self.parentWindow removeChildWindow:self];
  [window addChildWindow:self ordered:NSWindowAbove];
 }

 BOOL reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
 if (!reduced) {
  self.alphaValue = 0.0;
  [self makeKeyAndOrderFront:nil];
  [self invalidateShadow];
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
   ctx.duration = 0.14;
   ctx.timingFunction = DownloadsCurveEnter();
   self.animator.alphaValue = 1.0;
  } completionHandler:nil];
 } else {
  self.alphaValue = 1.0;
  [self makeKeyAndOrderFront:nil];
  [self invalidateShadow];
 }

 if ([anchor isKindOfClass:SlateDownloadButton.class]) {
  ((SlateDownloadButton*)anchor).active = YES;
  [anchor setNeedsDisplay:YES];
 }
 if (_dismissMonitor) [NSEvent removeMonitor:_dismissMonitor];
 __weak SlateDownloadsPanel* weak = self;
 _dismissMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                         handler:^NSEvent*(NSEvent* event) {
  if (!weak.isVisible || event.window == weak) return event;
  if (event.window == anchor.window && NSPointInRect([anchor convertPoint:event.locationInWindow fromView:nil], anchor.bounds)) return event;
  [weak hidePanel];
  return event;
 }];
}

- (void)toggleForButton:(NSView*)anchor inWindow:(NSWindow*)window {
 if (self.isVisible && !_closing) [self hidePanel];
 else [self showForButton:anchor inWindow:window];
}

- (void)hidePanel {
 if (!self.isVisible || _closing) return;
 _closing = YES;
 if ([_anchor isKindOfClass:SlateDownloadButton.class]) {
  ((SlateDownloadButton*)_anchor).active = NO;
  [_anchor setNeedsDisplay:YES];
 }
 if (_dismissMonitor) {
  [NSEvent removeMonitor:_dismissMonitor];
  _dismissMonitor = nil;
 }
 BOOL reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
 if (reduced) {
  _closing = NO;
  [self orderOut:nil];
  if (self.parentWindow) [self.parentWindow removeChildWindow:self];
  return;
 }
 __weak SlateDownloadsPanel* weakSelf = self;
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
  ctx.duration = 0.10;
  ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
  self.animator.alphaValue = 0.0;
 } completionHandler:^{
  SlateDownloadsPanel* strong = weakSelf;
  if (!strong || !strong->_closing) return;
  strong->_closing = NO;
  [strong orderOut:nil];
  if (strong.parentWindow) [strong.parentWindow removeChildWindow:strong];
  strong.alphaValue = 1.0;
 }];
}

- (void)cancelOperation:(id)sender {
 (void)sender;
 if (_searchVisible) {
  _searchVisible = NO;
  _searchField.stringValue = @"";
  [self refreshList];
  return;
 }
 [self hidePanel];
}

- (void)appDeactivated:(NSNotification*)note { (void)note; [self hidePanel]; }

- (BOOL)performKeyEquivalent:(NSEvent*)event {
 if ((event.modifierFlags & NSEventModifierFlagCommand) && [[event.charactersIgnoringModifiers lowercaseString] isEqualToString:@"f"]) {
  _searchVisible = YES;
  [self refreshList];
  [self makeFirstResponder:_searchField];
  return YES;
 }
 return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent*)event {
 if (event.keyCode == 53) { [self cancelOperation:nil]; return; }
 [super keyDown:event];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)table {
 (void)table;
 return _visibleItems.count;
}

- (NSView*)tableView:(NSTableView*)table viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
 (void)column;
 if (row < 0 || row >= (NSInteger)_visibleItems.count) return nil;
 SlateDownloadRowView* view = [table makeViewWithIdentifier:@"downloadRow" owner:self];
 if (!view) {
  view = [[SlateDownloadRowView alloc] initWithFrame:NSMakeRect(0, 0, kDownloadsPanelWidth - 12.0, kDownloadsRowHeight)];
  view.identifier = @"downloadRow";
 }
 view.panel = self;
 [view configureWithItem:_visibleItems[row]];
 return view;
}

- (void)dealloc {
 [NSNotificationCenter.defaultCenter removeObserver:self];
 if (_dismissMonitor) [NSEvent removeMonitor:_dismissMonitor];
}

@end
