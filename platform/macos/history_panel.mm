// File purpose: Implements the minimalist native quick-access History popover with live search,
// recently closed tabs, chronological grouping, hover actions, and keyboard navigation.

#import "platform/macos/history_panel.h"
#import <QuartzCore/QuartzCore.h>
#include <cmath>

static constexpr CGFloat kHistoryPanelWidth = 368.0;
static constexpr CGFloat kHistoryPanelMaxHeight = 492.0;
static constexpr CGFloat kHistoryPanelMinHeight = 220.0;
static constexpr CGFloat kHistoryPanelRadius = 14.0;
static constexpr CGFloat kHistoryHeaderHeight = 36.0;
static constexpr CGFloat kHistorySearchHeight = 38.0;
static constexpr CGFloat kHistoryFooterHeight = 38.0;
static constexpr CGFloat kHistorySectionHeight = 24.0;
static constexpr CGFloat kHistoryEntryHeight = 44.0;
static constexpr CGFloat kHistoryRowRadius = 8.0;
static constexpr NSUInteger kHistoryMaxRecentlyClosed = 4;
static constexpr NSUInteger kHistoryMaxVisibleEntries = 140;

typedef NS_ENUM(NSInteger, SlateHistoryRowKind) {
 SlateHistoryRowKindSection = 0,
 SlateHistoryRowKindClosed  = 1,
 SlateHistoryRowKindVisit   = 2,
};

@interface SlateHistoryListRow : NSObject
@property (nonatomic, assign) SlateHistoryRowKind kind;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* url;
@property (nonatomic, copy) NSString* host;
@property (nonatomic, copy) NSString* subtitle;
@property (nonatomic, assign) NSUInteger closedIndex;
@end

@implementation SlateHistoryListRow
@end

static BOOL HistoryIsDark(NSView* view) {
 NSAppearance* app = view.effectiveAppearance ?: NSApp.effectiveAppearance;
 return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
         isEqualToString:NSAppearanceNameDarkAqua];
}

static NSImage* HistorySymbol(NSString* name, NSString* label, CGFloat pt, NSFontWeight weight) {
 if (@available(macOS 11.0, *)) {
  NSImage* img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
  if (img) {
   NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
   return [img imageWithSymbolConfiguration:cfg] ?: img;
  }
 }
 return nil;
}

static NSImage* HistoryRoundedMaskImage(CGFloat radius) {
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

static CAMediaTimingFunction* HistoryCurveEnter(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.33f :1.0f :0.68f :1.0f];
}

static NSString* HistoryCleanHost(NSString* urlString, NSString* providedHost) {
 NSString* host = providedHost.length ? providedHost.lowercaseString : nil;
 if (!host.length && urlString.length) {
  NSURL* parsed = [NSURL URLWithString:urlString];
  host = parsed.host.lowercaseString ?: @"";
 }
 if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
 return host ?: @"";
}

static NSString* HistoryInitialForRow(NSString* title, NSString* host) {
 NSString* src = host.length ? host : (title.length ? title : @"");
 for (NSUInteger i = 0; i < src.length; ++i) {
  unichar c = [src characterAtIndex:i];
  if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) {
   return [[src substringWithRange:NSMakeRange(i, 1)] uppercaseString];
  }
 }
 return @"•";
}

static NSString* HistoryRelativeTime(double timestampMs, NSDate* now) {
 if (timestampMs <= 0.0) return @"";
 NSDate* date = [NSDate dateWithTimeIntervalSince1970:timestampMs / 1000.0];
 NSTimeInterval diff = [now timeIntervalSinceDate:date];
 if (diff < 60.0) return @"Just now";
 if (diff < 3600.0) return [NSString stringWithFormat:@"%dm ago", (int)(diff / 60.0)];
 if (diff < 86400.0) return [NSString stringWithFormat:@"%dh ago", (int)(diff / 3600.0)];

 NSCalendar* cal = NSCalendar.currentCalendar;
 static NSDateFormatter* timeFmt = nil;
 static NSDateFormatter* weekFmt = nil;
 static NSDateFormatter* dateFmt = nil;
 static dispatch_once_t onceToken;
 dispatch_once(&onceToken, ^{
  timeFmt = [[NSDateFormatter alloc] init];
  timeFmt.dateFormat = @"h:mm a";
  weekFmt = [[NSDateFormatter alloc] init];
  weekFmt.dateFormat = @"EEE";
  dateFmt = [[NSDateFormatter alloc] init];
  dateFmt.dateFormat = @"MMM d";
 });
 if ([cal isDateInYesterday:date]) {
  return [timeFmt stringFromDate:date];
 }
 if (diff < 7.0 * 86400.0) {
  return [weekFmt stringFromDate:date];
 }
 return [dateFmt stringFromDate:date];
}

static NSString* HistorySectionBucket(double timestampMs, NSDate* now, NSDate* startOfToday, NSDate* startOfYesterday, NSDate* startOfWeek) {
 if (timestampMs <= 0.0) return @"EARLIER";
 NSDate* date = [NSDate dateWithTimeIntervalSince1970:timestampMs / 1000.0];
 if ([date compare:startOfToday] != NSOrderedAscending) return @"TODAY";
 if ([date compare:startOfYesterday] != NSOrderedAscending) return @"YESTERDAY";
 if ([date compare:startOfWeek] != NSOrderedAscending) return @"THIS WEEK";
 (void)now;
 return @"EARLIER";
}

#pragma mark - Flat Action Button

@interface SlateHistoryFlatButton : NSView
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* trailingHint;
@property (nonatomic, copy) NSString* leadingSymbol;
@property (nonatomic, assign) BOOL showChevron;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL fullRowStyle;
@property (nonatomic, copy) void (^onPress)(void);
@end

@implementation SlateHistoryFlatButton {
 NSTrackingArea* _track;
 BOOL _hovered;
 BOOL _pressed;
 CALayer* _pill;
 NSImageView* _icon;
 NSTextField* _label;
 NSTextField* _hintLabel;
 NSImageView* _chevron;
}

- (instancetype)initWithFrame:(NSRect)frame {
 if ((self = [super initWithFrame:frame])) {
  _enabled = YES;
  self.wantsLayer = YES;
  _pill = [CALayer layer];
  _pill.cornerRadius = kHistoryRowRadius;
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

  _hintLabel = [NSTextField labelWithString:@""];
  _hintLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
  _hintLabel.alignment = NSTextAlignmentRight;
  _hintLabel.hidden = YES;
  [self addSubview:_hintLabel];

  _chevron = [[NSImageView alloc] initWithFrame:NSZeroRect];
  _chevron.imageScaling = NSImageScaleProportionallyDown;
  _chevron.image = HistorySymbol(@"chevron.right", @"", 9.5, NSFontWeightSemibold);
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

- (void)setTrailingHint:(NSString*)trailingHint {
 _trailingHint = [trailingHint copy];
 _hintLabel.stringValue = trailingHint ?: @"";
 _hintLabel.hidden = (trailingHint.length == 0);
 [self setNeedsLayout:YES];
}

- (void)setLeadingSymbol:(NSString*)leadingSymbol {
 _leadingSymbol = [leadingSymbol copy];
 _icon.image = leadingSymbol.length ? HistorySymbol(leadingSymbol, _title ?: @"", 12.5, NSFontWeightRegular) : nil;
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

- (void)mouseEntered:(NSEvent*)event { (void)event; _hovered = YES; [self updateStyleAnimated:YES]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hovered = NO; _pressed = NO; [self updateStyleAnimated:YES]; }
- (void)mouseDown:(NSEvent*)event { (void)event; if (!_enabled) return; _pressed = YES; [self updateStyleAnimated:NO]; }
- (void)mouseUp:(NSEvent*)event {
 if (!_enabled) return;
 BOOL inside = NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds);
 _pressed = NO;
 [self updateStyleAnimated:YES];
 if (inside && self.onPress) self.onPress();
}

- (void)updateStyleAnimated:(BOOL)animated {
 BOOL dark = HistoryIsDark(self);
 NSColor* pillColor = _pressed
  ? [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.14 : 0.10)]
  : [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.08 : 0.055)];
 NSColor* textColor = _hovered ? NSColor.labelColor : NSColor.secondaryLabelColor;
 NSColor* subtleColor = NSColor.tertiaryLabelColor;

 _label.font = [NSFont systemFontOfSize:(self.fullRowStyle ? 12.0 : 11.5) weight:NSFontWeightMedium];
 _label.textColor = textColor;
 _hintLabel.textColor = subtleColor;
 if (@available(macOS 10.14, *)) {
  _icon.contentTintColor = textColor;
  _chevron.contentTintColor = subtleColor;
 }

 [CATransaction begin];
 [CATransaction setDisableActions:!animated];
 [CATransaction setAnimationDuration:0.10];
 _pill.backgroundColor = pillColor.CGColor;
 _pill.opacity = (_enabled && (_hovered || _pressed)) ? 1.0f : 0.0f;
 [CATransaction commit];
}

- (void)layout {
 [super layout];
 NSRect b = self.bounds;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _pill.frame = b;
 [CATransaction commit];

 CGFloat x = self.fullRowStyle ? 10.0 : 8.0;
 CGFloat rightEdge = NSMaxX(b) - (self.fullRowStyle ? 10.0 : 8.0);
 if (!_chevron.hidden) {
  _chevron.frame = NSMakeRect(rightEdge - 10.0, round((NSHeight(b) - 10.0) * 0.5), 10.0, 10.0);
  rightEdge -= 14.0;
 }
 if (!_hintLabel.hidden) {
  NSSize hs = [_hintLabel sizeThatFits:NSMakeSize(80, 16)];
  CGFloat hw = ceil(hs.width);
  _hintLabel.frame = NSMakeRect(rightEdge - hw, round((NSHeight(b) - 14.0) * 0.5), hw, 14.0);
  rightEdge -= (hw + 6.0);
 }
 if (!_icon.hidden) {
  _icon.frame = NSMakeRect(x, round((NSHeight(b) - 14.0) * 0.5), 14.0, 14.0);
  x += 20.0;
 }
 CGFloat lw = MAX(0.0, rightEdge - x);
 _label.frame = NSMakeRect(x, round((NSHeight(b) - 15.0) * 0.5), lw, 15.0);
 [self updateStyleAnimated:NO];
}

@end

#pragma mark - Mini Hover Icon Button

@interface SlateHistoryIconBtn : NSView
@property (nonatomic, copy) NSString* symbolName;
@property (nonatomic, assign) BOOL destructive;
@property (nonatomic, copy) void (^onPress)(void);
@end

@implementation SlateHistoryIconBtn {
 NSTrackingArea* _track;
 BOOL _hovered;
 CALayer* _bg;
 NSImageView* _img;
}

- (instancetype)initWithSymbol:(NSString*)symbol tip:(NSString*)tip {
 if ((self = [super initWithFrame:NSMakeRect(0, 0, 22, 22)])) {
  _symbolName = [symbol copy];
  self.toolTip = tip;
  self.wantsLayer = YES;
  _bg = [CALayer layer];
  _bg.cornerRadius = 6.0;
  if (@available(macOS 11.0, *)) _bg.cornerCurve = kCACornerCurveContinuous;
  _bg.opacity = 0.0f;
  [self.layer addSublayer:_bg];

  _img = [[NSImageView alloc] initWithFrame:NSMakeRect(4, 4, 14, 14)];
  _img.imageScaling = NSImageScaleProportionallyDown;
  _img.image = HistorySymbol(symbol, tip, 11.0, NSFontWeightMedium);
  [self addSubview:_img];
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

- (void)mouseEntered:(NSEvent*)event { (void)event; _hovered = YES; [self updateStyle]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hovered = NO; [self updateStyle]; }
- (void)mouseDown:(NSEvent*)event { (void)event; }
- (void)mouseUp:(NSEvent*)event {
 BOOL inside = NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds);
 if (inside && self.onPress) self.onPress();
}

- (void)updateStyle {
 BOOL dark = HistoryIsDark(self);
 NSColor* tint = _hovered
  ? (_destructive ? NSColor.systemRedColor : NSColor.labelColor)
  : NSColor.secondaryLabelColor;
 if (@available(macOS 10.14, *)) _img.contentTintColor = tint;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _bg.frame = self.bounds;
 _bg.backgroundColor = (_hovered
  ? (_destructive ? [NSColor.systemRedColor colorWithAlphaComponent:0.14]
                  : [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.12 : 0.08)])
  : NSColor.clearColor).CGColor;
 _bg.opacity = _hovered ? 1.0f : 0.0f;
 [CATransaction commit];
}

- (void)layout {
 [super layout];
 _img.frame = NSMakeRect(round((NSWidth(self.bounds) - 13.0) * 0.5),
                         round((NSHeight(self.bounds) - 13.0) * 0.5), 13.0, 13.0);
 [self updateStyle];
}

@end

#pragma mark - Section Header Row

@interface SlateHistorySectionRowView : NSTableCellView
@property (nonatomic, strong) NSTextField* captionLabel;
- (void)configureWithTitle:(NSString*)title;
@end

@implementation SlateHistorySectionRowView

- (instancetype)initWithFrame:(NSRect)frame {
 if ((self = [super initWithFrame:frame])) {
  _captionLabel = [NSTextField labelWithString:@""];
  [self addSubview:_captionLabel];
 }
 return self;
}

- (void)configureWithTitle:(NSString*)title {
 NSDictionary* attrs = @{
  NSFontAttributeName: [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold],
  NSForegroundColorAttributeName: NSColor.tertiaryLabelColor,
  NSKernAttributeName: @0.75
 };
 _captionLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:(title ?: @"") attributes:attrs];
 [self setNeedsLayout:YES];
}

- (void)layout {
 [super layout];
 _captionLabel.frame = NSMakeRect(12.0, 3.0, MAX(0, NSWidth(self.bounds) - 24.0), 14.0);
}

@end

#pragma mark - Entry Row View

@interface SlateHistoryEntryRowView : NSTableCellView
@property (nonatomic, weak) SlateHistoryPanel* panel;
@property (nonatomic, strong) SlateHistoryListRow* rowItem;
@property (nonatomic, assign) BOOL keyboardSelected;
- (void)configureWithRow:(SlateHistoryListRow*)row icon:(nullable NSImage*)icon keyboardSelected:(BOOL)selected;
@end

@interface SlateHistoryPanel () <NSTextFieldDelegate>
- (void)openRow:(SlateHistoryListRow*)row inNewTab:(BOOL)inNewTab;
- (void)deleteRow:(SlateHistoryListRow*)row;
- (void)copyRowURL:(SlateHistoryListRow*)row;
@end

@implementation SlateHistoryEntryRowView {
 NSTrackingArea* _track;
 BOOL _hovered;
 CALayer* _pill;
 NSView* _iconBadge;
 NSImageView* _faviconView;
 NSTextField* _monogramLabel;
 NSTextField* _titleLabel;
 NSTextField* _metaLabel;
 SlateHistoryIconBtn* _openTabBtn;
 SlateHistoryIconBtn* _deleteBtn;
}

- (instancetype)initWithFrame:(NSRect)frame {
 if ((self = [super initWithFrame:frame])) {
  self.wantsLayer = YES;
  _pill = [CALayer layer];
  _pill.cornerRadius = kHistoryRowRadius;
  if (@available(macOS 11.0, *)) _pill.cornerCurve = kCACornerCurveContinuous;
  _pill.opacity = 0.0f;
  [self.layer addSublayer:_pill];

  _iconBadge = [[NSView alloc] initWithFrame:NSZeroRect];
  _iconBadge.wantsLayer = YES;
  _iconBadge.layer.cornerRadius = 6.0;
  if (@available(macOS 11.0, *)) _iconBadge.layer.cornerCurve = kCACornerCurveContinuous;
  [self addSubview:_iconBadge];

  _faviconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
  _faviconView.imageScaling = NSImageScaleProportionallyUpOrDown;
  [_iconBadge addSubview:_faviconView];

  _monogramLabel = [NSTextField labelWithString:@""];
  _monogramLabel.alignment = NSTextAlignmentCenter;
  _monogramLabel.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold];
  [_iconBadge addSubview:_monogramLabel];

  _titleLabel = [NSTextField labelWithString:@""];
  _titleLabel.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
  _titleLabel.textColor = NSColor.labelColor;
  _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:_titleLabel];

  _metaLabel = [NSTextField labelWithString:@""];
  _metaLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
  _metaLabel.textColor = NSColor.secondaryLabelColor;
  _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:_metaLabel];

  __weak SlateHistoryEntryRowView* weakSelf = self;
  _openTabBtn = [[SlateHistoryIconBtn alloc] initWithSymbol:@"plus.square.on.square" tip:@"Open in New Tab"];
  _openTabBtn.hidden = YES;
  _openTabBtn.onPress = ^{
   SlateHistoryEntryRowView* s = weakSelf;
   if (s && s.rowItem) [s.panel openRow:s.rowItem inNewTab:YES];
  };
  [self addSubview:_openTabBtn];

  _deleteBtn = [[SlateHistoryIconBtn alloc] initWithSymbol:@"xmark" tip:@"Remove from History"];
  _deleteBtn.destructive = YES;
  _deleteBtn.hidden = YES;
  _deleteBtn.onPress = ^{
   SlateHistoryEntryRowView* s = weakSelf;
   if (s && s.rowItem) [s.panel deleteRow:s.rowItem];
  };
  [self addSubview:_deleteBtn];
 }
 return self;
}

- (void)configureWithRow:(SlateHistoryListRow*)row icon:(nullable NSImage*)icon keyboardSelected:(BOOL)selected {
 _rowItem = row;
 _keyboardSelected = selected;
 _hovered = NO;

 _titleLabel.stringValue = row.title.length ? row.title : (row.host.length ? row.host : (row.url ?: @""));
 _metaLabel.stringValue = row.subtitle ?: @"";

 if (row.kind == SlateHistoryRowKindClosed) {
  NSImage* sym = HistorySymbol(@"clock.arrow.circlepath", @"Recently Closed", 12.0, NSFontWeightMedium);
  _faviconView.image = sym;
  _faviconView.hidden = NO;
  _monogramLabel.hidden = YES;
  if (@available(macOS 10.14, *)) _faviconView.contentTintColor = NSColor.secondaryLabelColor;
 } else if (icon) {
  _faviconView.image = icon;
  _faviconView.hidden = NO;
  _monogramLabel.hidden = YES;
  if (@available(macOS 10.14, *)) _faviconView.contentTintColor = nil;
 } else {
  _faviconView.image = nil;
  _faviconView.hidden = YES;
  _monogramLabel.stringValue = HistoryInitialForRow(row.title, row.host);
  _monogramLabel.hidden = NO;
 }

 [self updateAppearance];
 [self setNeedsLayout:YES];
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
 [self updateAppearance];
 [self setNeedsLayout:YES];
}

- (void)mouseExited:(NSEvent*)event {
 (void)event;
 _hovered = NO;
 [self updateAppearance];
 [self setNeedsLayout:YES];
}

- (void)mouseDown:(NSEvent*)event {
 if (!_rowItem) return;
 NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
 if ((!_openTabBtn.hidden && NSPointInRect(pt, _openTabBtn.frame)) ||
     (!_deleteBtn.hidden && NSPointInRect(pt, _deleteBtn.frame))) {
  return;
 }
 BOOL cmd = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
 [self.panel openRow:_rowItem inNewTab:cmd];
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
 (void)event;
 if (!_rowItem) return nil;
 NSMenu* menu = [[NSMenu alloc] initWithTitle:@"History Entry"];
 NSMenuItem* openItem = [menu addItemWithTitle:(_rowItem.kind == SlateHistoryRowKindClosed ? @"Reopen Tab" : @"Open")
                                        action:@selector(ctxOpen:)
                                 keyEquivalent:@""];
 openItem.target = self;
 NSMenuItem* newTabItem = [menu addItemWithTitle:@"Open in New Tab" action:@selector(ctxOpenNewTab:) keyEquivalent:@""];
 newTabItem.target = self;
 NSMenuItem* copyItem = [menu addItemWithTitle:@"Copy Link" action:@selector(ctxCopy:) keyEquivalent:@""];
 copyItem.target = self;
 if (_rowItem.kind == SlateHistoryRowKindVisit) {
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem* delItem = [menu addItemWithTitle:@"Remove from History" action:@selector(ctxDelete:) keyEquivalent:@""];
  delItem.target = self;
 }
 return menu;
}

- (void)ctxOpen:(id)sender { (void)sender; if (_rowItem) [self.panel openRow:_rowItem inNewTab:NO]; }
- (void)ctxOpenNewTab:(id)sender { (void)sender; if (_rowItem) [self.panel openRow:_rowItem inNewTab:YES]; }
- (void)ctxCopy:(id)sender { (void)sender; if (_rowItem) [self.panel copyRowURL:_rowItem]; }
- (void)ctxDelete:(id)sender { (void)sender; if (_rowItem) [self.panel deleteRow:_rowItem]; }

- (void)updateAppearance {
 BOOL dark = HistoryIsDark(self);
 BOOL lit = _hovered || _keyboardSelected;
 _openTabBtn.hidden = !_hovered;
 _deleteBtn.hidden = !(_hovered && _rowItem.kind == SlateHistoryRowKindVisit);
 _monogramLabel.textColor = NSColor.secondaryLabelColor;

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _pill.backgroundColor = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.09 : 0.06)].CGColor;
 _pill.opacity = lit ? 1.0f : 0.0f;
 _iconBadge.layer.backgroundColor = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.08 : 0.055)].CGColor;
 [CATransaction commit];
}

- (void)layout {
 [super layout];
 NSRect b = self.bounds;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _pill.frame = NSMakeRect(6.0, 2.0, MAX(0, NSWidth(b) - 12.0), MAX(0, NSHeight(b) - 4.0));
 [CATransaction commit];

 CGFloat badgeSize = 24.0;
 _iconBadge.frame = NSMakeRect(14.0, round((NSHeight(b) - badgeSize) * 0.5), badgeSize, badgeSize);
 _faviconView.frame = NSMakeRect(4.0, 4.0, 16.0, 16.0);
 _monogramLabel.frame = NSMakeRect(0.0, 4.0, badgeSize, 15.0);

 CGFloat rightLimit = NSWidth(b) - 12.0;
 if (!_deleteBtn.hidden) {
  _deleteBtn.frame = NSMakeRect(rightLimit - 22.0, round((NSHeight(b) - 22.0) * 0.5), 22.0, 22.0);
  rightLimit -= 24.0;
 }
 if (!_openTabBtn.hidden) {
  _openTabBtn.frame = NSMakeRect(rightLimit - 22.0, round((NSHeight(b) - 22.0) * 0.5), 22.0, 22.0);
  rightLimit -= 26.0;
 }

 CGFloat textX = NSMaxX(_iconBadge.frame) + 10.0;
 CGFloat textW = MAX(20.0, rightLimit - textX);
 _titleLabel.frame = NSMakeRect(textX, 22.0, textW, 16.0);
 _metaLabel.frame = NSMakeRect(textX, 6.0, textW, 14.0);
}

@end

#pragma mark - Main History Popover Panel

@implementation SlateHistoryPanel {
 NSView* _container;
 NSVisualEffectView* _card;
 NSTextField* _headerLabel;
 SlateHistoryFlatButton* _clearBtn;
 NSView* _searchBox;
 NSImageView* _searchIcon;
 NSTextField* _searchField;
 SlateHistoryIconBtn* _searchClearBtn;
 NSScrollView* _scroll;
 NSTableView* _table;
 NSTextField* _emptyLabel;
 CALayer* _footerDivider;
 SlateHistoryFlatButton* _fullHistoryBtn;
 NSMutableArray<SlateHistoryListRow*>* _rows;
 NSInteger _highlightedRow;
 id _dismissMonitor;
 __weak NSView* _anchor;
 BOOL _closing;
}

+ (instancetype)sharedPanel {
 static SlateHistoryPanel* panel;
 static dispatch_once_t once;
 dispatch_once(&once, ^{
  panel = [[self alloc] initWithContentRect:NSMakeRect(0, 0, kHistoryPanelWidth, 340)
                                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                    backing:NSBackingStoreBuffered
                                      defer:NO];
 });
 return panel;
}

- (BOOL)canBecomeKeyWindow { return YES; }

- (instancetype)initWithContentRect:(NSRect)rect styleMask:(NSWindowStyleMask)mask backing:(NSBackingStoreType)backing defer:(BOOL)defer {
 if ((self = [super initWithContentRect:rect styleMask:mask backing:backing defer:defer])) {
  _rows = [NSMutableArray array];
  _highlightedRow = -1;

  self.opaque = NO;
  self.backgroundColor = NSColor.clearColor;
  self.hasShadow = YES;
  self.level = NSPopUpMenuWindowLevel;
  self.hidesOnDeactivate = YES;
  self.releasedWhenClosed = NO;
  self.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary;
  self.accessibilityLabel = @"History";

  _container = [[NSView alloc] initWithFrame:rect];
  _container.wantsLayer = YES;
  _container.layer.backgroundColor = NSColor.clearColor.CGColor;
  _container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  self.contentView = _container;

  _card = [[NSVisualEffectView alloc] initWithFrame:_container.bounds];
  _card.material = NSVisualEffectMaterialPopover;
  _card.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  _card.state = NSVisualEffectStateActive;
  _card.maskImage = HistoryRoundedMaskImage(kHistoryPanelRadius);
  _card.wantsLayer = YES;
  _card.layer.cornerRadius = kHistoryPanelRadius;
  if (@available(macOS 11.0, *)) _card.layer.cornerCurve = kCACornerCurveContinuous;
  _card.layer.masksToBounds = YES;
  _card.layer.borderWidth = 0.5;
  _card.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [_container addSubview:_card];

  _headerLabel = [NSTextField labelWithString:@"HISTORY"];
  [_card addSubview:_headerLabel];

  __weak SlateHistoryPanel* weakSelf = self;
  _clearBtn = [[SlateHistoryFlatButton alloc] initWithFrame:NSZeroRect];
  _clearBtn.title = @"Clear…";
  _clearBtn.fullRowStyle = NO;
  _clearBtn.toolTip = @"Clear browsing history";
  _clearBtn.onPress = ^{
   SlateHistoryPanel* s = weakSelf;
   if (s) [s showClearMenu];
  };
  [_card addSubview:_clearBtn];

  _searchBox = [[NSView alloc] initWithFrame:NSZeroRect];
  _searchBox.wantsLayer = YES;
  _searchBox.layer.cornerRadius = 8.0;
  if (@available(macOS 11.0, *)) _searchBox.layer.cornerCurve = kCACornerCurveContinuous;
  [_card addSubview:_searchBox];

  _searchIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
  _searchIcon.imageScaling = NSImageScaleProportionallyDown;
  _searchIcon.image = HistorySymbol(@"magnifyingglass", @"Search", 12.0, NSFontWeightMedium);
  [_searchBox addSubview:_searchIcon];

  _searchField = [[NSTextField alloc] initWithFrame:NSZeroRect];
  _searchField.bordered = NO;
  _searchField.drawsBackground = NO;
  _searchField.focusRingType = NSFocusRingTypeNone;
  _searchField.font = [NSFont systemFontOfSize:12.5];
  _searchField.placeholderString = @"Search history…";
  _searchField.delegate = self;
  [_searchBox addSubview:_searchField];

  _searchClearBtn = [[SlateHistoryIconBtn alloc] initWithSymbol:@"xmark.circle.fill" tip:@"Clear Search"];
  _searchClearBtn.hidden = YES;
  _searchClearBtn.onPress = ^{
   SlateHistoryPanel* s = weakSelf;
   if (!s) return;
   s->_searchField.stringValue = @"";
   [s refreshList];
   [s makeFirstResponder:s->_searchField];
  };
  [_searchBox addSubview:_searchClearBtn];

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
  _table.intercellSpacing = NSZeroSize;
  _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  _table.dataSource = self;
  _table.delegate = self;
  NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"history"];
  col.width = kHistoryPanelWidth;
  col.resizingMask = NSTableColumnAutoresizingMask;
  [_table addTableColumn:col];
  _scroll.documentView = _table;
  [_card addSubview:_scroll];

  _emptyLabel = [NSTextField labelWithString:@"No history yet"];
  _emptyLabel.font = [NSFont systemFontOfSize:12.5];
  _emptyLabel.textColor = NSColor.secondaryLabelColor;
  _emptyLabel.alignment = NSTextAlignmentCenter;
  [_card addSubview:_emptyLabel];

  _footerDivider = [CALayer layer];
  [_card.layer addSublayer:_footerDivider];

  _fullHistoryBtn = [[SlateHistoryFlatButton alloc] initWithFrame:NSZeroRect];
  _fullHistoryBtn.title = @"Show Full History";
  _fullHistoryBtn.trailingHint = @"⌘Y";
  _fullHistoryBtn.leadingSymbol = @"clock";
  _fullHistoryBtn.showChevron = YES;
  _fullHistoryBtn.fullRowStyle = YES;
  _fullHistoryBtn.onPress = ^{
   SlateHistoryPanel* s = weakSelf;
   if (!s) return;
   [s hidePanel];
   [s.owner historyPanelShowFullHistory];
  };
  [_card addSubview:_fullHistoryBtn];

  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(appDeactivated:)
                                             name:NSApplicationDidResignActiveNotification
                                           object:NSApp];
 }
 return self;
}

- (void)showClearMenu {
 NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Clear History"];
 NSMenuItem* hour = [menu addItemWithTitle:@"Clear Last Hour" action:@selector(clearLastHour:) keyEquivalent:@""];
 hour.target = self;
 NSMenuItem* today = [menu addItemWithTitle:@"Clear Today" action:@selector(clearToday:) keyEquivalent:@""];
 today.target = self;
 [menu addItem:NSMenuItem.separatorItem];
 NSMenuItem* all = [menu addItemWithTitle:@"Clear All History" action:@selector(clearAllHistory:) keyEquivalent:@""];
 all.target = self;
 [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, -4) inView:_clearBtn];
}

- (void)clearLastHour:(id)sender { (void)sender; [self.owner historyPanelClearSinceSeconds:3600.0]; [self refreshList]; }
- (void)clearToday:(id)sender {
 (void)sender;
 NSDate* now = NSDate.date;
 NSDate* startOfDay = [NSCalendar.currentCalendar startOfDayForDate:now];
 [self.owner historyPanelClearSinceSeconds:MAX(60.0, [now timeIntervalSinceDate:startOfDay])];
 [self refreshList];
}
- (void)clearAllHistory:(id)sender { (void)sender; [self.owner historyPanelClearSinceSeconds:0.0]; [self refreshList]; }

- (void)openRow:(SlateHistoryListRow*)row inNewTab:(BOOL)inNewTab {
 if (!row) return;
 [self hidePanel];
 if (row.kind == SlateHistoryRowKindClosed && !inNewTab) {
  [self.owner historyPanelReopenClosedAtIndex:row.closedIndex];
 } else if (row.url.length) {
  [self.owner historyPanelOpenURL:row.url inNewTab:inNewTab];
 }
}

- (void)deleteRow:(SlateHistoryListRow*)row {
 if (!row || row.kind != SlateHistoryRowKindVisit || !row.url.length) return;
 [self.owner historyPanelDeleteURL:row.url];
 [self refreshList];
}

- (void)copyRowURL:(SlateHistoryListRow*)row {
 if (!row.url.length) return;
 NSPasteboard* pb = NSPasteboard.generalPasteboard;
 [pb clearContents];
 [pb setString:row.url forType:NSPasteboardTypeString];
}

- (NSInteger)firstSelectableRow {
 for (NSInteger i = 0; i < (NSInteger)_rows.count; ++i) {
  if (_rows[i].kind != SlateHistoryRowKindSection) return i;
 }
 return -1;
}

- (void)moveHighlightBy:(NSInteger)delta {
 if (_rows.count == 0) { _highlightedRow = -1; return; }
 NSInteger cur = _highlightedRow;
 NSInteger count = (NSInteger)_rows.count;
 for (NSInteger step = 0; step < count; ++step) {
  cur = (cur < 0) ? (delta > 0 ? 0 : count - 1) : ((cur + delta + count) % count);
  if (_rows[cur].kind != SlateHistoryRowKindSection) {
   _highlightedRow = cur;
   [_table reloadData];
   [_table scrollRowToVisible:_highlightedRow];
   return;
  }
 }
}

- (void)refreshList {
 NSString* query = [_searchField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
 _searchClearBtn.hidden = (query.length == 0);
 [_rows removeAllObjects];

 NSArray<NSDictionary*>* closed = [self.owner historyPanelRecentlyClosed] ?: @[];
 NSMutableArray<SlateHistoryListRow*>* closedRows = [NSMutableArray array];
 for (NSInteger idx = (NSInteger)closed.count - 1; idx >= 0 && closedRows.count < kHistoryMaxRecentlyClosed; --idx) {
  NSDictionary* d = closed[(NSUInteger)idx];
  NSString* url = [d[@"url"] isKindOfClass:NSString.class] ? d[@"url"] : @"";
  if (!url.length || [url isEqualToString:@"about:blank"]) continue;
  NSString* title = [d[@"title"] isKindOfClass:NSString.class] ? d[@"title"] : @"";
  NSString* host = HistoryCleanHost(url, nil);
  if (query.length) {
   NSString* hay = [NSString stringWithFormat:@"%@ %@ %@", title, host, url].lowercaseString;
   if (![hay containsString:query]) continue;
  }
  SlateHistoryListRow* row = [[SlateHistoryListRow alloc] init];
  row.kind = SlateHistoryRowKindClosed;
  row.title = title.length ? title : (host.length ? host : url);
  row.url = url;
  row.host = host;
  row.subtitle = host.length ? [NSString stringWithFormat:@"Recently closed · %@", host] : @"Recently closed";
  row.closedIndex = (NSUInteger)idx;
  [closedRows addObject:row];
 }

 if (closedRows.count > 0) {
  SlateHistoryListRow* sec = [[SlateHistoryListRow alloc] init];
  sec.kind = SlateHistoryRowKindSection;
  sec.title = @"RECENTLY CLOSED";
  [_rows addObject:sec];
  [_rows addObjectsFromArray:closedRows];
 }

 NSArray<NSDictionary*>* records = [self.owner historyPanelRecords] ?: @[];
 NSDate* now = NSDate.date;
 NSCalendar* cal = NSCalendar.currentCalendar;
 NSDate* startOfToday = [cal startOfDayForDate:now];
 NSDate* startOfYesterday = [cal dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:startOfToday options:0];
 NSDate* startOfWeek = [cal dateByAddingUnit:NSCalendarUnitDay value:-7 toDate:startOfToday options:0];

 NSString* lastBucket = nil;
 NSUInteger addedVisits = 0;
 for (NSDictionary* rec in records) {
  if (addedVisits >= kHistoryMaxVisibleEntries) break;
  NSString* url = [rec[@"url"] isKindOfClass:NSString.class] ? rec[@"url"] : @"";
  if (!url.length) continue;
  NSString* title = [rec[@"title"] isKindOfClass:NSString.class] ? rec[@"title"] : @"";
  NSString* host = HistoryCleanHost(url, [rec[@"host"] isKindOfClass:NSString.class] ? rec[@"host"] : nil);
  if (query.length) {
   NSString* hay = [NSString stringWithFormat:@"%@ %@ %@", title, host, url].lowercaseString;
   if (![hay containsString:query]) continue;
  }
  double tsMs = [rec[@"timestampMs"] respondsToSelector:@selector(doubleValue)] ? [rec[@"timestampMs"] doubleValue] : 0.0;
  NSString* bucket = HistorySectionBucket(tsMs, now, startOfToday, startOfYesterday, startOfWeek);
  if (![bucket isEqualToString:lastBucket]) {
   SlateHistoryListRow* sec = [[SlateHistoryListRow alloc] init];
   sec.kind = SlateHistoryRowKindSection;
   sec.title = bucket;
   [_rows addObject:sec];
   lastBucket = bucket;
  }
  NSString* rel = HistoryRelativeTime(tsMs, now);
  SlateHistoryListRow* row = [[SlateHistoryListRow alloc] init];
  row.kind = SlateHistoryRowKindVisit;
  row.title = title.length ? title : (host.length ? host : url);
  row.url = url;
  row.host = host;
  row.subtitle = (host.length && rel.length) ? [NSString stringWithFormat:@"%@ · %@", host, rel]
               : (host.length ? host : rel);
  [_rows addObject:row];
  addedVisits++;
 }

 _highlightedRow = query.length ? [self firstSelectableRow] : -1;
 _clearBtn.enabled = (records.count > 0);

 NSString* headerText = query.length
  ? [NSString stringWithFormat:@"HISTORY · %lu", (unsigned long)(addedVisits + closedRows.count)]
  : @"HISTORY";
 NSDictionary* headerAttrs = @{
  NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
  NSForegroundColorAttributeName: NSColor.tertiaryLabelColor,
  NSKernAttributeName: @0.9
 };
 _headerLabel.attributedStringValue = [[NSAttributedString alloc] initWithString:headerText attributes:headerAttrs];

 [_table reloadData];
 _scroll.hidden = (_rows.count == 0);
 _emptyLabel.hidden = (_rows.count > 0);
 _emptyLabel.stringValue = query.length ? @"No matching history" : @"No history yet";

 if (self.isVisible && self.parentWindow) {
  [self repositionForAnchor:_anchor inWindow:self.parentWindow animated:NO];
 } else {
  [self layoutContents];
 }
}

- (CGFloat)desiredHeightForScreen:(NSRect)screen {
 CGFloat contentH = 0.0;
 if (_rows.count == 0) {
  contentH = 104.0;
 } else {
  for (SlateHistoryListRow* r in _rows) {
   contentH += (r.kind == SlateHistoryRowKindSection) ? kHistorySectionHeight : kHistoryEntryHeight;
  }
  contentH += 8.0;
 }
 CGFloat chromeH = kHistoryHeaderHeight + kHistorySearchHeight + kHistoryFooterHeight;
 CGFloat maxH = MIN(kHistoryPanelMaxHeight, NSHeight(screen) - 48.0);
 return MAX(kHistoryPanelMinHeight, MIN(maxH, chromeH + contentH));
}

- (void)layoutContents {
 NSRect b = _card.bounds;
 BOOL dark = HistoryIsDark(_card);

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _card.layer.borderColor = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.12 : 0.10)].CGColor;
 _searchBox.layer.backgroundColor = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.08 : 0.055)].CGColor;
 _footerDivider.backgroundColor = [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.10 : 0.08)].CGColor;
 _footerDivider.frame = NSMakeRect(10.0, kHistoryFooterHeight, MAX(0, NSWidth(b) - 20.0), 0.5);
 [CATransaction commit];

 if (@available(macOS 10.14, *)) _searchIcon.contentTintColor = NSColor.tertiaryLabelColor;

 CGFloat topY = NSHeight(b) - kHistoryHeaderHeight;
 _headerLabel.frame = NSMakeRect(14.0, topY + 10.0, 200.0, 15.0);
 _clearBtn.frame = NSMakeRect(NSWidth(b) - 70.0, topY + 6.0, 60.0, 24.0);

 CGFloat searchY = topY - kHistorySearchHeight + 4.0;
 _searchBox.frame = NSMakeRect(10.0, searchY, MAX(0, NSWidth(b) - 20.0), 30.0);
 _searchIcon.frame = NSMakeRect(9.0, 8.0, 14.0, 14.0);
 _searchClearBtn.frame = NSMakeRect(NSWidth(_searchBox.bounds) - 26.0, 4.0, 22.0, 22.0);
 CGFloat fieldRight = _searchClearBtn.hidden ? 8.0 : 28.0;
 _searchField.frame = NSMakeRect(28.0, 6.0, MAX(0, NSWidth(_searchBox.bounds) - 28.0 - fieldRight), 18.0);

 CGFloat listBottom = kHistoryFooterHeight + 2.0;
 CGFloat listTop = searchY - 4.0;
 _scroll.frame = NSMakeRect(0.0, listBottom, NSWidth(b), MAX(0, listTop - listBottom));
 _emptyLabel.frame = NSMakeRect(20.0, listBottom + round((MAX(0, listTop - listBottom) - 18.0) * 0.5),
                                MAX(0, NSWidth(b) - 40.0), 18.0);

 _fullHistoryBtn.frame = NSMakeRect(6.0, 5.0, MAX(0, NSWidth(b) - 12.0), kHistoryFooterHeight - 10.0);
}

- (void)repositionForAnchor:(nullable NSView*)anchor inWindow:(NSWindow*)window animated:(BOOL)animated {
 NSRect screen = (window.screen ?: NSScreen.mainScreen).visibleFrame;
 CGFloat w = MIN(kHistoryPanelWidth, NSWidth(screen) - 24.0);
 CGFloat h = [self desiredHeightForScreen:screen];
 CGFloat x = 0.0;
 CGFloat y = 0.0;

 if (anchor && anchor.window == window && !anchor.hiddenOrHasHiddenAncestor) {
  NSRect target = [window convertRectToScreen:[anchor convertRect:anchor.bounds toView:nil]];
  BOOL openAbove = (NSMidY(target) < NSMidY(window.frame));
  x = (NSMidX(target) < NSMidX(window.frame)) ? (NSMinX(target) - 6.0) : (NSMaxX(target) - w + 4.0);
  y = openAbove ? (NSMaxY(target) + 8.0) : (NSMinY(target) - h - 8.0);
 } else {
  // Keyboard shortcut (⇧⌘Y) when sidebar is hidden/horizontal: open cleanly centered below top chrome.
  NSRect wf = window.frame;
  x = NSMidX(wf) - w * 0.5;
  y = NSMaxY(wf) - 64.0 - h;
 }
 x = MIN(MAX(NSMinX(screen) + 12.0, x), NSMaxX(screen) - w - 12.0);
 y = MAX(NSMinY(screen) + 12.0, MIN(y, NSMaxY(screen) - h - 12.0));

 [self setFrame:NSMakeRect(round(x), round(y), round(w), round(h)) display:YES animate:animated];
 _card.frame = _container.bounds;
 [self layoutContents];
 [self invalidateShadow];
}

- (void)showForAnchor:(nullable NSView*)anchor inWindow:(NSWindow*)window {
 if (!window) return;
 _closing = NO;
 _anchor = anchor;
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
   ctx.timingFunction = HistoryCurveEnter();
   self.animator.alphaValue = 1.0;
  } completionHandler:nil];
 } else {
  self.alphaValue = 1.0;
  [self makeKeyAndOrderFront:nil];
  [self invalidateShadow];
 }

 [self makeFirstResponder:_searchField];
 [self.owner historyPanelDidChangeVisibility:YES];

 if (_dismissMonitor) [NSEvent removeMonitor:_dismissMonitor];
 __weak SlateHistoryPanel* weak = self;
 __weak NSView* weakAnchor = anchor;
 _dismissMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                         handler:^NSEvent*(NSEvent* event) {
  SlateHistoryPanel* s = weak;
  if (!s || !s.isVisible || event.window == s) return event;
  NSView* a = weakAnchor;
  if (a && event.window == a.window && NSPointInRect([a convertPoint:event.locationInWindow fromView:nil], a.bounds)) {
   return event;
  }
  [s hidePanel];
  return event;
 }];
}

- (void)toggleForAnchor:(nullable NSView*)anchor inWindow:(NSWindow*)window {
 if (self.isVisible && !_closing) [self hidePanel];
 else [self showForAnchor:anchor inWindow:window];
}

- (void)hidePanel {
 if (!self.isVisible || _closing) return;
 _closing = YES;
 if (_dismissMonitor) {
  [NSEvent removeMonitor:_dismissMonitor];
  _dismissMonitor = nil;
 }
 [self.owner historyPanelDidChangeVisibility:NO];

 BOOL reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
 if (reduced) {
  _closing = NO;
  [self orderOut:nil];
  if (self.parentWindow) [self.parentWindow removeChildWindow:self];
  return;
 }
 __weak SlateHistoryPanel* weakSelf = self;
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
  ctx.duration = 0.10;
  ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
  self.animator.alphaValue = 0.0;
 } completionHandler:^{
  SlateHistoryPanel* strong = weakSelf;
  if (!strong || !strong->_closing) return;
  strong->_closing = NO;
  [strong orderOut:nil];
  if (strong.parentWindow) [strong.parentWindow removeChildWindow:strong];
  strong.alphaValue = 1.0;
 }];
}

- (void)cancelOperation:(id)sender {
 (void)sender;
 if (_searchField.stringValue.length > 0) {
  _searchField.stringValue = @"";
  [self refreshList];
  return;
 }
 [self hidePanel];
}

- (void)appDeactivated:(NSNotification*)note { (void)note; [self hidePanel]; }

- (void)controlTextDidChange:(NSNotification*)obj {
 if (obj.object == _searchField) [self refreshList];
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)commandSelector {
 (void)control; (void)textView;
 if (commandSelector == @selector(moveDown:)) {
  [self moveHighlightBy:+1];
  return YES;
 }
 if (commandSelector == @selector(moveUp:)) {
  [self moveHighlightBy:-1];
  return YES;
 }
 if (commandSelector == @selector(insertNewline:)) {
  NSInteger idx = (_highlightedRow >= 0 && _highlightedRow < (NSInteger)_rows.count) ? _highlightedRow : [self firstSelectableRow];
  if (idx >= 0 && idx < (NSInteger)_rows.count && _rows[(NSUInteger)idx].kind != SlateHistoryRowKindSection) {
   BOOL cmd = (NSApp.currentEvent.modifierFlags & NSEventModifierFlagCommand) != 0;
   [self openRow:_rows[(NSUInteger)idx] inNewTab:cmd];
  }
  return YES;
 }
 if (commandSelector == @selector(cancelOperation:)) {
  [self cancelOperation:nil];
  return YES;
 }
 return NO;
}

- (BOOL)performKeyEquivalent:(NSEvent*)event {
 if ((event.modifierFlags & NSEventModifierFlagCommand) &&
     [[event.charactersIgnoringModifiers lowercaseString] isEqualToString:@"f"]) {
  [self makeFirstResponder:_searchField];
  return YES;
 }
 return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent*)event {
 if (event.keyCode == 53) { [self cancelOperation:nil]; return; }
 [super keyDown:event];
}

#pragma mark - NSTableViewDataSource / Delegate

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
 (void)tableView;
 return (NSInteger)_rows.count;
}

- (CGFloat)tableView:(NSTableView*)tableView heightOfRow:(NSInteger)row {
 (void)tableView;
 if (row < 0 || row >= (NSInteger)_rows.count) return kHistoryEntryHeight;
 return (_rows[(NSUInteger)row].kind == SlateHistoryRowKindSection) ? kHistorySectionHeight : kHistoryEntryHeight;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)tableColumn row:(NSInteger)row {
 (void)tableColumn;
 if (row < 0 || row >= (NSInteger)_rows.count) return nil;
 SlateHistoryListRow* item = _rows[(NSUInteger)row];
 if (item.kind == SlateHistoryRowKindSection) {
  SlateHistorySectionRowView* sec = [tableView makeViewWithIdentifier:@"historySection" owner:self];
  if (!sec) {
   sec = [[SlateHistorySectionRowView alloc] initWithFrame:NSMakeRect(0, 0, kHistoryPanelWidth, kHistorySectionHeight)];
   sec.identifier = @"historySection";
  }
  [sec configureWithTitle:item.title];
  return sec;
 }
 SlateHistoryEntryRowView* view = [tableView makeViewWithIdentifier:@"historyEntry" owner:self];
 if (!view) {
  view = [[SlateHistoryEntryRowView alloc] initWithFrame:NSMakeRect(0, 0, kHistoryPanelWidth, kHistoryEntryHeight)];
  view.identifier = @"historyEntry";
 }
 view.panel = self;
 NSImage* icon = (item.kind == SlateHistoryRowKindVisit && item.url.length)
  ? [self.owner historyPanelIconForURL:item.url] : nil;
 [view configureWithRow:item icon:icon keyboardSelected:(row == _highlightedRow)];
 return view;
}

- (void)dealloc {
 [NSNotificationCenter.defaultCenter removeObserver:self];
 if (_dismissMonitor) [NSEvent removeMonitor:_dismissMonitor];
}

@end
