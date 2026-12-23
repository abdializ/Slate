#import "app_updater.h"
// File purpose: Implements the native minimalist settings window and its connection to browser
// preferences and actions.

#import "platform/macos/settings_panel.h"
#import "platform/macos/passwords_panel.h"
#import "SlatePasswords-Swift.h"
#import "SlateSearch-Swift.h"
#import "spaces_manager.h"
#import "platform/macos/space_icon_picker.h"
#import "platform/macos/import_dialog.h"
#import "platform/macos/download_manager.h"
#import "platform/macos/specs_panel.h"
#import "platform/macos/privacy_security.h"
#import "platform/macos/extensions_manager.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "engine/webkit_shields.h"
#include <algorithm>
#import <QuartzCore/QuartzCore.h>

@interface SlateDelegate : NSObject
@property(strong) SlateSpacesManager* spacesManager;
@property BOOL verticalTabs;
@property BOOL tabsCollapsed;
@property BOOL allowHideIconSidebar;
@property BOOL showBookmarksBar;
@property BOOL pages120Hz;
@property int themeMode;
@property int tabStyle;
@property (copy) NSString* accentId;
@property (copy) NSString* accentHex;
@property (copy) NSString* accentHex2;
@property (copy) NSString* accentHex3;
@property (strong) NSWindow* window;

- (void)showThemeEditor:(id)sender;

- (void)toggleVerticalTabs:(id)sender;
- (void)toggleTabsReveal:(id)sender;
- (void)setAllowHideIconSidebarEnabled:(BOOL)enabled;
- (void)toggleBookmarksBar:(id)sender;
- (void)togglePages120Hz:(id)sender;
- (IBAction)trimMemoryNow:(id)sender;
- (void)toggleShields:(id)sender;
- (void)resumeAdBlockSite:(NSString*)site;
- (void)popupPermissionDidChangeForHost:(NSString*)host;
- (IBAction)showPasswordsPanel:(id)sender;
- (IBAction)showImportBrowserData:(id)sender;
- (void)applyTabStyle;
- (void)applyPlateChrome;
- (void)persistUiPrefs;
- (void)rebuildAccentMenu;
- (NSString*)effectiveAccentId;
- (NSString*)effectiveAccentHex;
- (void)refresh;
- (void)switchSpaceToId:(NSString*)newSpaceId;
- (void)askNewSpace:(id)sender;
- (void)refreshSpacesUI;
- (void)deleteSpaceWithId:(NSString*)spaceId;
@end

#pragma mark - Minimalist UI Primitives

@interface SlateSettingsFlippedView : NSView
@end
@implementation SlateSettingsFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface SlateSettingsHairline : NSView
@end
@implementation SlateSettingsHairline
- (instancetype)initWithFrame:(NSRect)frameRect {
  if (self = [super initWithFrame:frameRect]) {
    self.wantsLayer = YES;
  }
  return self;
}
- (void)updateLayer {
  BOOL dark = [self.effectiveAppearance.name containsString:@"Dark"];
  self.layer.backgroundColor = [NSColor.separatorColor colorWithAlphaComponent:dark ? 0.36 : 0.30].CGColor;
}
- (BOOL)wantsUpdateLayer { return YES; }
@end

@interface SlateSettingsCard : NSView
@end
@implementation SlateSettingsCard
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frameRect {
  if (self = [super initWithFrame:frameRect]) {
    self.wantsLayer = YES;
    self.layer.cornerRadius = 12.0;
    if (@available(macOS 11.0, *)) {
      self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    self.layer.borderWidth = 1.0;
  }
  return self;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
  BOOL dark = [self.effectiveAppearance.name containsString:@"Dark"];
  self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:dark ? 0.042 : 0.022].CGColor;
  self.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:dark ? 0.38 : 0.28].CGColor;
}
@end

@interface SlateQuietButton : NSButton
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL primary;
@property (nonatomic, assign) BOOL destructive;
@end
@implementation SlateQuietButton
- (instancetype)initWithFrame:(NSRect)frameRect title:(NSString*)title target:(id)target action:(SEL)action primary:(BOOL)primary {
  if (self = [super initWithFrame:frameRect]) {
    _primary = primary;
    self.title = title ?: @"";
    self.target = target;
    self.action = action;
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.font = [NSFont systemFontOfSize:12 weight:primary ? NSFontWeightMedium : NSFontWeightRegular];
    self.wantsLayer = YES;
    self.layer.cornerRadius = 7.5;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1.0;
    [self syncStyle];
  }
  return self;
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  for (NSTrackingArea* a in [self.trackingAreas copy]) [self removeTrackingArea:a];
  [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                     options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                       owner:self
                                                    userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event { (void)event; _hovered = YES; [self syncStyle]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hovered = NO; [self syncStyle]; }
- (void)setEnabled:(BOOL)enabled { [super setEnabled:enabled]; [self syncStyle]; }
- (void)setDestructive:(BOOL)destructive { _destructive = destructive; [self syncStyle]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self syncStyle]; }
- (void)syncStyle {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    CGFloat alpha = self.enabled ? 1.0 : 0.45;
    if (_primary) {
      NSColor* bg = [NSColor.labelColor colorWithAlphaComponent:_hovered ? 0.86 : 0.94];
      self.layer.backgroundColor = [bg colorWithAlphaComponent:bg.alphaComponent * alpha].CGColor;
      self.layer.borderColor = NSColor.clearColor.CGColor;
      NSColor* fg = [NSColor.windowBackgroundColor colorWithAlphaComponent:alpha];
      self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title attributes:@{
        NSFontAttributeName: self.font,
        NSForegroundColorAttributeName: fg
      }];
    } else if (_destructive) {
      NSColor* red = NSColor.systemRedColor;
      self.layer.backgroundColor = [red colorWithAlphaComponent:_hovered ? 0.16 : 0.09].CGColor;
      self.layer.borderColor = [red colorWithAlphaComponent:_hovered ? 0.42 : 0.28].CGColor;
      self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [red colorWithAlphaComponent:alpha]
      }];
    } else {
      CGFloat fill = _hovered ? 0.09 : 0.042;
      self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:fill].CGColor;
      self.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:_hovered ? 0.62 : 0.44].CGColor;
      NSColor* fg = [NSColor.labelColor colorWithAlphaComponent:alpha];
      self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title attributes:@{
        NSFontAttributeName: self.font,
        NSForegroundColorAttributeName: fg
      }];
    }
  }];
}
@end

// Razor-aligned sidebar rail item with fixed-width centered icon column and left-aligned label column.
@interface SlateSettingsRailButton : NSButton
@property (nonatomic, assign) BOOL selectedItem;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, copy) NSString* iconName;
@property (nonatomic, copy) NSString* itemTitle;
@property (nonatomic, strong) NSImageView* iconImageView;
@property (nonatomic, strong) NSTextField* labelView;
@end
@implementation SlateSettingsRailButton
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)frameRect pageId:(NSString*)pageId title:(NSString*)title icon:(NSString*)icon {
  if (self = [super initWithFrame:frameRect]) {
    self.identifier = pageId;
    _itemTitle = [title copy];
    _iconName = [icon copy];
    self.title = @"";
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 8.0;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

    _iconImageView = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 7, 18, 18)];
    _iconImageView.imageScaling = NSImageScaleProportionallyDown;
    [self addSubview:_iconImageView];

    _labelView = [NSTextField labelWithString:_itemTitle ?: @""];
    _labelView.lineBreakMode = NSLineBreakByTruncatingTail;
    _labelView.frame = NSMakeRect(36, 7, MAX(40, NSWidth(frameRect) - 44), 17);
    _labelView.autoresizingMask = NSViewWidthSizable;
    [self addSubview:_labelView];

    [self syncStyle];
  }
  return self;
}
- (void)layout {
  [super layout];
  const CGFloat h = NSHeight(self.bounds);
  const CGFloat w = NSWidth(self.bounds);
  _iconImageView.frame = NSMakeRect(10, round((h - 17.0) * 0.5), 18, 17);
  _labelView.frame = NSMakeRect(36, round((h - 17.0) * 0.5), MAX(40, w - 44), 17);
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  for (NSTrackingArea* a in [self.trackingAreas copy]) [self removeTrackingArea:a];
  [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                     options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                       owner:self
                                                    userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event { (void)event; _hovered = YES; [self syncStyle]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hovered = NO; [self syncStyle]; }
- (void)setSelectedItem:(BOOL)selectedItem { _selectedItem = selectedItem; [self syncStyle]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self syncStyle]; }
- (void)syncStyle {
  [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
    NSImage* sym = [NSImage imageWithSystemSymbolName:_iconName accessibilityDescription:_itemTitle];
    if (sym) {
      NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:13.0
                                                                                        weight:_selectedItem ? NSFontWeightSemibold : NSFontWeightRegular];
      _iconImageView.image = [sym imageWithSymbolConfiguration:cfg];
    }
    NSColor* ink = _selectedItem ? NSColor.labelColor : NSColor.secondaryLabelColor;
    _iconImageView.contentTintColor = _selectedItem ? NSColor.labelColor : [NSColor.labelColor colorWithAlphaComponent:0.58];
    _labelView.font = [NSFont systemFontOfSize:13 weight:_selectedItem ? NSFontWeightMedium : NSFontWeightRegular];
    _labelView.textColor = ink;
    if (_selectedItem) {
      self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.09].CGColor;
    } else if (_hovered) {
      self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.045].CGColor;
    } else {
      self.layer.backgroundColor = NSColor.clearColor.CGColor;
    }
  }];
}
@end

@interface SlateThemeSwatchButton : NSButton
@property (nonatomic, copy) NSString* accentKey;
@property (nonatomic, copy) NSString* accentTitle;
@property (nonatomic, strong) NSColor* swatchColor;
@property (nonatomic, assign) BOOL isSelectedSwatch;
@end

@implementation SlateThemeSwatchButton
- (instancetype)initWithFrame:(NSRect)frameRect key:(NSString*)key title:(NSString*)title color:(NSColor*)color {
  if (self = [super initWithFrame:frameRect]) {
    _accentKey = [key copy];
    _accentTitle = [title copy];
    _swatchColor = color;
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.title = @"";
    self.toolTip = title;
    self.wantsLayer = YES;
  }
  return self;
}
- (void)setIsSelectedSwatch:(BOOL)sel {
  _isSelectedSwatch = sel;
  [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
  [super drawRect:dirtyRect];
  NSRect outer = NSInsetRect(self.bounds, 1.5, 1.5);
  if (_isSelectedSwatch) {
    [[NSColor.labelColor colorWithAlphaComponent:0.65] setStroke];
    NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:outer];
    ring.lineWidth = 1.5;
    [ring stroke];
  }
  NSRect dot = NSInsetRect(outer, _isSelectedSwatch ? 3.5 : 2.0, _isSelectedSwatch ? 3.5 : 2.0);
  NSBezierPath* circle = [NSBezierPath bezierPathWithOvalInRect:dot];
  [self.swatchColor setFill];
  [circle fill];
  [[NSColor.labelColor colorWithAlphaComponent:0.12] setStroke];
  circle.lineWidth = 0.75;
  [circle stroke];
}
@end

#pragma mark - Settings Panel

@interface SlateSettingsPanel () <NSWindowDelegate>
@property (nonatomic, strong) NSVisualEffectView* railView;
@property (nonatomic, strong) NSView* containerView;
@property (nonatomic, copy) NSString* currentPage;
@property (nonatomic, strong) NSMutableArray<SlateSettingsRailButton*>* railButtons;
@property (nonatomic, strong) NSMutableArray<SlateThemeSwatchButton*>* swatchButtons;
@property (nonatomic, strong) NSTextField* activeAccentLabel;
@property (nonatomic, assign) BOOL attachedToColorPanel;
@property (nonatomic, assign) CGFloat lastRenderedContainerWidth;
@property (nonatomic, strong) NSSegmentedControl* appearanceSegment;
@property (nonatomic, strong) NSSegmentedControl* tabStyleSegment;
@property (nonatomic, strong) NSSwitch* switch120Hz;
@property (nonatomic, strong) NSSwitch* switchMemoryOptimizer;
@property (nonatomic, strong) NSPopUpButton* autoSleepPopup;
@property (nonatomic, strong) NSTextField* trimMemorySubtitle;
@property (nonatomic, strong) NSSwitch* switchVerticalTabs;
@property (nonatomic, strong) NSSwitch* switchCollapseTabs;
@property (nonatomic, strong) NSSwitch* switchHideIconSidebar;
@property (nonatomic, strong) NSSwitch* switchBookmarks;
@property (nonatomic, strong) NSSwitch* switchShields;
@property (nonatomic, strong) NSSwitch* switchStrictPrivacy;
@property (nonatomic, strong) NSSwitch* switchHttpsOnly;
@property (nonatomic, strong) NSSwitch* switchWebRTCBlock;
@property (nonatomic, strong) NSSwitch* switchBlockPopups;
@property (nonatomic, strong) NSPopUpButton* vpnModePopup;
@property (nonatomic, strong) NSTextField* vpnHostField;
@property (nonatomic, strong) NSTextField* vpnPortField;
@property (nonatomic, strong) NSTextField* vpnUserField;
@property (nonatomic, strong) NSSecureTextField* vpnPassField;
@property (nonatomic, strong) NSButton* vpnFailClosedCheck;
@property (nonatomic, strong) NSTextField* vpnStatusLabel;
@property (nonatomic, strong) NSView* vpnStatusDot;
@property (nonatomic, copy) NSString* selectedSpaceId;
@property (nonatomic, strong) NSTextField* spaceNameField;
@property (nonatomic, strong) NSTextField* spaceDownloadsSubtitle;
@property (nonatomic, strong) NSPopUpButton* defaultSpacePopup;
@property (nonatomic, strong) NSSwitch* switchShowSpaceSwitcher;
@property (nonatomic, strong) NSSwitch* switchSpacesFollowAppearance;
@property (nonatomic, strong) NSTextField* downloadPathLabel;
@property (nonatomic, strong) NSTextField* storeInstallField;
@property (nonatomic, strong) NSTextField* storeInstallStatus;
@end

@implementation SlateSettingsPanel

static SlateSettingsPanel* s_sharedSettingsPanel = nil;

+ (instancetype)sharedPanel {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    s_sharedSettingsPanel = [[SlateSettingsPanel alloc] init];
  });
  return s_sharedSettingsPanel;
}

- (instancetype)init {
  NSRect contentRect = NSMakeRect(0, 0, 820, 580);
  NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView;
  if (self = [super initWithContentRect:contentRect styleMask:style backing:NSBackingStoreBuffered defer:NO]) {
    self.title = @"Settings";
    self.titlebarAppearsTransparent = YES;
    self.titleVisibility = NSWindowTitleHidden;
    self.backgroundColor = NSColor.windowBackgroundColor;
    self.minSize = NSMakeSize(740, 520);
    self.releasedWhenClosed = NO;
    self.hidesOnDeactivate = NO;
    self.delegate = self;
    _currentPage = @"appearance";
    _railButtons = [NSMutableArray array];
    _swatchButtons = [NSMutableArray array];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(extensionsDidChange:) name:SlateExtensionsDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(spacesDidChange:) name:SlateSpacesDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(colorPanelOrSelfWillClose:) name:NSWindowWillCloseNotification object:self];
    [self setupLayout];
  }
  return self;
}

- (void)relayoutForWidthChangeIfNeeded {
  if (!self.isVisible) return;
  if ([self.firstResponder isKindOfClass:[NSTextView class]]) return;
  CGFloat w = NSWidth(_containerView.bounds);
  if (fabs(w - _lastRenderedContainerWidth) < 2.0) return;
  if ([_currentPage isEqualToString:@"spaces"] ||
      [_currentPage isEqualToString:@"appearance"] ||
      [_currentPage isEqualToString:@"extensions"]) {
    [self renderCurrentPage];
  }
}

- (void)windowDidResize:(NSNotification*)notification {
  (void)notification;
  if (!self.inLiveResize) [self relayoutForWidthChangeIfNeeded];
}

- (void)windowDidEndLiveResize:(NSNotification*)notification {
  (void)notification;
  [self relayoutForWidthChangeIfNeeded];
}

- (void)setupLayout {
  NSView* root = self.contentView;
  root.wantsLayer = YES;

  _railView = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 200, 580)];
  _railView.translatesAutoresizingMaskIntoConstraints = NO;
  _railView.material = NSVisualEffectMaterialSidebar;
  _railView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  _railView.state = NSVisualEffectStateFollowsWindowActiveState;
  [root addSubview:_railView];

  SlateSettingsHairline* divider = [[SlateSettingsHairline alloc] initWithFrame:NSZeroRect];
  divider.translatesAutoresizingMaskIntoConstraints = NO;
  [root addSubview:divider];

  _containerView = [[NSView alloc] initWithFrame:NSMakeRect(201, 0, 619, 580)];
  _containerView.translatesAutoresizingMaskIntoConstraints = NO;
  _containerView.wantsLayer = YES;
  [root addSubview:_containerView];

  [NSLayoutConstraint activateConstraints:@[
    [_railView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
    [_railView.topAnchor constraintEqualToAnchor:root.topAnchor],
    [_railView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    [_railView.widthAnchor constraintEqualToConstant:200],

    [divider.leadingAnchor constraintEqualToAnchor:_railView.trailingAnchor],
    [divider.topAnchor constraintEqualToAnchor:root.topAnchor],
    [divider.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    [divider.widthAnchor constraintEqualToConstant:1],

    [_containerView.leadingAnchor constraintEqualToAnchor:divider.trailingAnchor],
    [_containerView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
    [_containerView.topAnchor constraintEqualToAnchor:root.topAnchor],
    [_containerView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]
  ]];

  [self setupRail];
  [self renderCurrentPage];
}

- (void)setupRail {
  for (NSView* v in [_railView.subviews copy]) [v removeFromSuperview];
  [_railButtons removeAllObjects];

  SlateSettingsFlippedView* railDoc = [[SlateSettingsFlippedView alloc] initWithFrame:_railView.bounds];
  railDoc.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [_railView addSubview:railDoc];

  NSTextField* caption = [NSTextField labelWithString:@"SETTINGS"];
  caption.attributedStringValue = [[NSAttributedString alloc] initWithString:@"SETTINGS" attributes:@{
    NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName: NSColor.tertiaryLabelColor,
    NSKernAttributeName: @1.1
  }];
  caption.frame = NSMakeRect(22, 46, 156, 14);
  [railDoc addSubview:caption];

  NSArray<NSArray<NSDictionary*>*>* groups = @[
    @[
      @{@"id":@"appearance", @"title":@"Appearance", @"icon":@"circle.lefthalf.filled"},
      @{@"id":@"spaces",     @"title":@"Spaces",     @"icon":@"square.stack"},
      @{@"id":@"tabs",       @"title":@"Tabs",       @"icon":@"rectangle.split.3x1"},
      @{@"id":@"general",    @"title":@"General",    @"icon":@"slider.horizontal.3"}
    ],
    @[
      @{@"id":@"search",     @"title":@"Search",     @"icon":@"magnifyingglass"},
      @{@"id":@"downloads",  @"title":@"Downloads",  @"icon":@"arrow.down.circle"},
      @{@"id":@"passwords",  @"title":@"Passwords",  @"icon":@"key"},
      @{@"id":@"privacy",    @"title":@"Privacy",    @"icon":@"shield"},
      @{@"id":@"extensions", @"title":@"Extensions", @"icon":@"puzzlepiece.extension"}
    ],
    @[
      @{@"id":@"about",      @"title":@"About",      @"icon":@"info.circle"}
    ]
  ];

  CGFloat y = 70;
  for (NSUInteger g = 0; g < groups.count; ++g) {
    if (g > 0) {
      SlateSettingsHairline* sep = [[SlateSettingsHairline alloc] initWithFrame:NSMakeRect(16, y + 4, 168, 1)];
      [railDoc addSubview:sep];
      y += 14;
    }
    for (NSDictionary* it in groups[g]) {
      SlateSettingsRailButton* btn = [[SlateSettingsRailButton alloc] initWithFrame:NSMakeRect(12, y, 176, 32)
                                                                             pageId:it[@"id"]
                                                                              title:it[@"title"]
                                                                               icon:it[@"icon"]];
      btn.target = self;
      btn.action = @selector(railButtonClicked:);
      [railDoc addSubview:btn];
      [_railButtons addObject:btn];
      y += 35;
    }
  }

  [self updateRailSelection];
}

- (void)updateRailSelection {
  for (SlateSettingsRailButton* b in _railButtons) {
    b.selectedItem = [b.identifier isEqualToString:_currentPage];
  }
}

- (void)railButtonClicked:(SlateSettingsRailButton*)sender {
  if ([_currentPage isEqualToString:sender.identifier]) return;
  _currentPage = sender.identifier;
  [self updateRailSelection];
  [self renderCurrentPage];
}

- (void)showForSlateDelegate:(SlateDelegate*)delegate {
  [self showForSlateDelegate:delegate selectedPage:@"appearance"];
}

- (void)showForSlateDelegate:(SlateDelegate*)delegate selectedPage:(NSString*)page {
  self.slateDelegate = delegate;
  if (page.length) _currentPage = page;
  if (!_selectedSpaceId.length || ![delegate.spacesManager spaceForIdentifier:_selectedSpaceId]) {
    _selectedSpaceId = delegate.spacesManager.currentSpaceId;
  }
  [self updateRailSelection];
  [self renderCurrentPage];
  [self updateFromDelegate];
  [self center];
  [self makeKeyAndOrderFront:nil];
}

- (void)showForSlateDelegate:(SlateDelegate*)delegate spaceId:(NSString*)spaceId {
  self.slateDelegate = delegate;
  if (spaceId.length && [delegate.spacesManager spaceForIdentifier:spaceId]) {
    _selectedSpaceId = [spaceId copy];
  } else {
    _selectedSpaceId = delegate.spacesManager.currentSpaceId;
  }
  [self showForSlateDelegate:delegate selectedPage:@"spaces"];
}

- (void)updateFromDelegate {
  if (!self.slateDelegate) return;

  if (_appearanceSegment) {
    _appearanceSegment.selectedSegment = MAX(0, MIN(2, self.slateDelegate.themeMode));
  }
  if (_tabStyleSegment) {
    _tabStyleSegment.selectedSegment = (self.slateDelegate.tabStyle == 1) ? 1 : 0;
  }
  [self updateSwatches];

  if (_switch120Hz) _switch120Hz.state = self.slateDelegate.pages120Hz ? NSControlStateValueOn : NSControlStateValueOff;
  if (_switchMemoryOptimizer) {
    NSNumber* memPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateMemoryOptimizerEnabled"];
    _switchMemoryOptimizer.state = (!memPref || memPref.boolValue) ? NSControlStateValueOn : NSControlStateValueOff;
  }
  if (_autoSleepPopup) {
    NSNumber* sleepPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateAutoSleepMinutes"];
    NSInteger mins = sleepPref ? sleepPref.integerValue : 10;
    [_autoSleepPopup selectItemWithTag:mins];
  }
  if (_switchVerticalTabs) _switchVerticalTabs.state = self.slateDelegate.verticalTabs ? NSControlStateValueOn : NSControlStateValueOff;
  if (_switchCollapseTabs) _switchCollapseTabs.state = self.slateDelegate.tabsCollapsed ? NSControlStateValueOn : NSControlStateValueOff;
  if (_switchHideIconSidebar) _switchHideIconSidebar.state = self.slateDelegate.allowHideIconSidebar ? NSControlStateValueOn : NSControlStateValueOff;
  if (_switchBookmarks) _switchBookmarks.state = self.slateDelegate.showBookmarksBar ? NSControlStateValueOn : NSControlStateValueOff;
  if (_switchShields) _switchShields.state = slate::WebKitShields::Shared().IsEnabled() ? NSControlStateValueOn : NSControlStateValueOff;

  if (_downloadPathLabel) {
    NSString* dir = [SlateDownloadManager sharedManager].downloadsDirectory ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"];
    _downloadPathLabel.stringValue = [dir stringByReplacingOccurrencesOfString:NSHomeDirectory() withString:@"~"];
  }
}

- (void)updateSwatches {
  NSString* currentAccent = [self.slateDelegate effectiveAccentId] ?: self.slateDelegate.accentId ?: @"graphite";
  NSString* activeName = @"Custom";
  for (SlateThemeSwatchButton* b in _swatchButtons) {
    BOOL match = [b.accentKey isEqualToString:currentAccent];
    [b setIsSelectedSwatch:match];
    if (match) activeName = b.accentTitle;
  }
  if ([currentAccent isEqualToString:@"custom"]) {
    NSString* hex = [self.slateDelegate effectiveAccentHex];
    activeName = hex.length ? [NSString stringWithFormat:@"Custom (%@)", hex] : @"Custom";
  }
  if (_activeAccentLabel) {
    _activeAccentLabel.stringValue = activeName;
  }
}

#pragma mark - Page Canvas Helpers

static const CGFloat kSettingsRowH = 58.0;
static const CGFloat kSettingsPadX = 32.0;

- (SlateSettingsFlippedView*)makePageCanvasWithScroll:(NSScrollView**)outScroll {
  NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:_containerView.bounds];
  scroll.hasVerticalScroller = YES;
  scroll.hasHorizontalScroller = NO;
  scroll.autohidesScrollers = YES;
  scroll.scrollerStyle = NSScrollerStyleOverlay;
  scroll.drawsBackground = NO;
  scroll.borderType = NSNoBorder;
  scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  CGFloat w = MAX(520.0, NSWidth(_containerView.bounds));
  _lastRenderedContainerWidth = NSWidth(_containerView.bounds);
  SlateSettingsFlippedView* doc = [[SlateSettingsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, w, NSHeight(_containerView.bounds))];
  doc.autoresizingMask = NSViewWidthSizable;
  scroll.documentView = doc;
  [_containerView addSubview:scroll];
  if (outScroll) *outScroll = scroll;
  return doc;
}

- (void)finishCanvas:(SlateSettingsFlippedView*)doc scroll:(NSScrollView*)scroll contentHeight:(CGFloat)h {
  CGFloat finalH = MAX(NSHeight(_containerView.bounds), h + 36.0);
  NSRect f = doc.frame;
  f.size.height = finalH;
  doc.frame = f;
  [scroll.contentView scrollToPoint:NSMakePoint(0, 0)];
  [scroll reflectScrolledClipView:scroll.contentView];
}

- (CGFloat)addPageHeaderTo:(NSView*)doc title:(NSString*)title subtitle:(NSString*)subtitle {
  NSTextField* h = [NSTextField labelWithString:title];
  h.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
  h.textColor = NSColor.labelColor;
  h.frame = NSMakeRect(kSettingsPadX, 32, NSWidth(doc.bounds) - kSettingsPadX * 2.0, 25);
  h.autoresizingMask = NSViewWidthSizable;
  [doc addSubview:h];

  if (subtitle.length) {
    NSTextField* s = [NSTextField labelWithString:subtitle];
    s.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    s.textColor = NSColor.secondaryLabelColor;
    s.lineBreakMode = NSLineBreakByTruncatingTail;
    s.frame = NSMakeRect(kSettingsPadX, 60, NSWidth(doc.bounds) - kSettingsPadX * 2.0, 17);
    s.autoresizingMask = NSViewWidthSizable;
    [doc addSubview:s];
    return 96.0;
  }
  return 74.0;
}

- (CGFloat)addSectionCaptionTo:(NSView*)doc y:(CGFloat)y text:(NSString*)text {
  NSTextField* cap = [NSTextField labelWithString:text];
  cap.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
  cap.textColor = NSColor.secondaryLabelColor;
  cap.frame = NSMakeRect(kSettingsPadX + 4, y, NSWidth(doc.bounds) - kSettingsPadX * 2.0 - 8, 15);
  cap.autoresizingMask = NSViewWidthSizable;
  [doc addSubview:cap];
  return y + 23.0;
}

- (SlateSettingsCard*)addCardTo:(NSView*)doc y:(CGFloat)y height:(CGFloat)h {
  SlateSettingsCard* card = [[SlateSettingsCard alloc] initWithFrame:NSMakeRect(kSettingsPadX, y, NSWidth(doc.bounds) - kSettingsPadX * 2.0, h)];
  card.autoresizingMask = NSViewWidthSizable;
  [doc addSubview:card];
  return card;
}

- (void)addDividerToCard:(SlateSettingsCard*)card y:(CGFloat)y {
  SlateSettingsHairline* line = [[SlateSettingsHairline alloc] initWithFrame:NSMakeRect(16, y, NSWidth(card.bounds) - 32, 1)];
  line.autoresizingMask = NSViewWidthSizable;
  [card addSubview:line];
}

- (NSSwitch*)addSwitchRowToCard:(SlateSettingsCard*)card y:(CGFloat)y title:(NSString*)title subtitle:(NSString*)sub on:(BOOL)on action:(SEL)action {
  CGFloat w = NSWidth(card.bounds);
  const CGFloat rightReserved = 64.0;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  t.textColor = NSColor.labelColor;
  t.lineBreakMode = NSLineBreakByTruncatingTail;
  t.frame = NSMakeRect(16, y + 11, MAX(120, w - 16 - rightReserved), 17);
  t.autoresizingMask = NSViewWidthSizable;
  [card addSubview:t];

  NSTextField* s = [NSTextField labelWithString:sub];
  s.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
  s.textColor = NSColor.secondaryLabelColor;
  s.lineBreakMode = NSLineBreakByTruncatingTail;
  s.frame = NSMakeRect(16, y + 30, MAX(120, w - 16 - rightReserved), 15);
  s.autoresizingMask = NSViewWidthSizable;
  [card addSubview:s];

  NSSwitch* sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
  sw.controlSize = NSControlSizeSmall;
  [sw sizeToFit];
  NSSize swSz = sw.frame.size;
  sw.frame = NSMakeRect(w - 16 - swSz.width, y + round((kSettingsRowH - swSz.height) * 0.5), swSz.width, swSz.height);
  sw.state = on ? NSControlStateValueOn : NSControlStateValueOff;
  sw.target = self;
  sw.action = action;
  sw.autoresizingMask = NSViewMinXMargin;
  [card addSubview:sw];
  return sw;
}

- (SlateQuietButton*)addActionRowToCard:(SlateSettingsCard*)card y:(CGFloat)y title:(NSString*)title subtitle:(NSString*)sub buttonTitle:(NSString*)btnTitle buttonWidth:(CGFloat)btnW action:(SEL)action subtitleOut:(NSTextField**)subOut {
  CGFloat w = NSWidth(card.bounds);
  const CGFloat rightReserved = btnW + 30.0;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  t.textColor = NSColor.labelColor;
  t.lineBreakMode = NSLineBreakByTruncatingTail;
  t.frame = NSMakeRect(16, y + 11, MAX(120, w - 16 - rightReserved), 17);
  t.autoresizingMask = NSViewWidthSizable;
  [card addSubview:t];

  NSTextField* s = [NSTextField labelWithString:sub];
  s.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
  s.textColor = NSColor.secondaryLabelColor;
  s.lineBreakMode = NSLineBreakByTruncatingMiddle;
  s.frame = NSMakeRect(16, y + 30, MAX(120, w - 16 - rightReserved), 15);
  s.autoresizingMask = NSViewWidthSizable;
  [card addSubview:s];
  if (subOut) *subOut = s;

  SlateQuietButton* btn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(w - 16 - btnW, y + round((kSettingsRowH - 28.0) * 0.5), btnW, 28)
                                                            title:btnTitle
                                                           target:self
                                                           action:action
                                                          primary:NO];
  btn.autoresizingMask = NSViewMinXMargin;
  [card addSubview:btn];
  return btn;
}

- (NSPopUpButton*)addPopupRowToCard:(SlateSettingsCard*)card y:(CGFloat)y title:(NSString*)title subtitle:(NSString*)sub popupWidth:(CGFloat)popW action:(SEL)action {
  CGFloat w = NSWidth(card.bounds);
  const CGFloat rightReserved = popW + 30.0;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  t.textColor = NSColor.labelColor;
  t.lineBreakMode = NSLineBreakByTruncatingTail;
  t.frame = NSMakeRect(16, y + 11, MAX(120, w - 16 - rightReserved), 17);
  t.autoresizingMask = NSViewWidthSizable;
  [card addSubview:t];

  NSTextField* s = [NSTextField labelWithString:sub];
  s.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
  s.textColor = NSColor.secondaryLabelColor;
  s.lineBreakMode = NSLineBreakByTruncatingTail;
  s.frame = NSMakeRect(16, y + 30, MAX(120, w - 16 - rightReserved), 15);
  s.autoresizingMask = NSViewWidthSizable;
  [card addSubview:s];

  NSPopUpButton* pop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(w - 16 - popW, y + round((kSettingsRowH - 24.0) * 0.5), popW, 24) pullsDown:NO];
  pop.controlSize = NSControlSizeSmall;
  pop.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
  pop.autoresizingMask = NSViewMinXMargin;
  pop.target = self;
  pop.action = action;
  [card addSubview:pop];
  return pop;
}

- (NSSegmentedControl*)addSegmentedRowToCard:(SlateSettingsCard*)card y:(CGFloat)y title:(NSString*)title subtitle:(NSString*)sub labels:(NSArray<NSString*>*)labels width:(CGFloat)segW action:(SEL)action {
  CGFloat w = NSWidth(card.bounds);
  const CGFloat rightReserved = segW + 30.0;
  NSTextField* t = [NSTextField labelWithString:title];
  t.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  t.textColor = NSColor.labelColor;
  t.lineBreakMode = NSLineBreakByTruncatingTail;
  t.frame = NSMakeRect(16, y + 11, MAX(120, w - 16 - rightReserved), 17);
  t.autoresizingMask = NSViewWidthSizable;
  [card addSubview:t];

  NSTextField* s = [NSTextField labelWithString:sub];
  s.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
  s.textColor = NSColor.secondaryLabelColor;
  s.lineBreakMode = NSLineBreakByTruncatingTail;
  s.frame = NSMakeRect(16, y + 30, MAX(120, w - 16 - rightReserved), 15);
  s.autoresizingMask = NSViewWidthSizable;
  [card addSubview:s];

  NSSegmentedControl* seg = [NSSegmentedControl segmentedControlWithLabels:labels
                                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                    target:self
                                                                    action:action];
  seg.controlSize = NSControlSizeSmall;
  [seg sizeToFit];
  CGFloat segH = MAX(22.0, NSHeight(seg.frame));
  seg.frame = NSMakeRect(w - 16 - segW, y + round((kSettingsRowH - segH) * 0.5), segW, segH);
  seg.autoresizingMask = NSViewMinXMargin;
  [card addSubview:seg];
  return seg;
}

#pragma mark - Page Routing

- (void)renderCurrentPage {
  for (NSView* v in [_containerView.subviews copy]) [v removeFromSuperview];
  [_swatchButtons removeAllObjects];
  _activeAccentLabel = nil;
  _appearanceSegment = nil;
  _tabStyleSegment = nil;
  _switch120Hz = nil;
  _switchVerticalTabs = nil;
  _switchCollapseTabs = nil;
  _switchHideIconSidebar = nil;
  _switchBookmarks = nil;
  _switchShields = nil;
  _switchStrictPrivacy = nil;
  _switchHttpsOnly = nil;
  _switchWebRTCBlock = nil;
  _switchBlockPopups = nil;
  _vpnModePopup = nil;
  _vpnHostField = nil;
  _vpnPortField = nil;
  _vpnUserField = nil;
  _vpnPassField = nil;
  _vpnFailClosedCheck = nil;
  _vpnStatusLabel = nil;
  _vpnStatusDot = nil;
  _downloadPathLabel = nil;
  _spaceNameField = nil;
  _spaceDownloadsSubtitle = nil;
  _defaultSpacePopup = nil;
  _switchShowSpaceSwitcher = nil;
  _switchSpacesFollowAppearance = nil;

  if ([_currentPage isEqualToString:@"appearance"]) {
    [self renderAppearancePage];
  } else if ([_currentPage isEqualToString:@"spaces"]) {
    [self renderSpacesPage];
  } else if ([_currentPage isEqualToString:@"search"]) {
    NSView* search = [SlateSearchServices settingsViewWithProfile:self.slateDelegate.spacesManager.currentSpaceId ?: @"default"];
    search.frame = NSMakeRect(kSettingsPadX - 10, 14, MAX(440, NSWidth(_containerView.bounds) - (kSettingsPadX - 10) * 2.0), MAX(360, NSHeight(_containerView.bounds) - 28));
    search.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_containerView addSubview:search];
  } else if ([_currentPage isEqualToString:@"general"]) {
    [self renderGeneralPage];
  } else if ([_currentPage isEqualToString:@"tabs"]) {
    [self renderTabsPage];
  } else if ([_currentPage isEqualToString:@"downloads"]) {
    [self renderDownloadsPage];
  } else if ([_currentPage isEqualToString:@"passwords"]) {
    [self renderPasswordsPage];
  } else if ([_currentPage isEqualToString:@"privacy"]) {
    [self renderPrivacyPage];
  } else if ([_currentPage isEqualToString:@"extensions"]) {
    [self renderExtensionsPage];
  } else if ([_currentPage isEqualToString:@"about"]) {
    [self renderAboutPage];
  }
  [self updateFromDelegate];
}

#pragma mark - Appearance Page

- (void)renderAppearancePage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Appearance" subtitle:@"Quiet chrome, adaptive light & dark modes, and subtle accents."];

  // Theme Mode Card
  y = [self addSectionCaptionTo:doc y:y text:@"Theme"];
  SlateSettingsCard* modeCard = [self addCardTo:doc y:y height:kSettingsRowH];
  _appearanceSegment = [self addSegmentedRowToCard:modeCard
                                                 y:0
                                             title:@"Appearance Mode"
                                          subtitle:@"Match macOS or lock to Light or Dark"
                                            labels:@[@"System", @"Light", @"Dark"]
                                             width:196
                                            action:@selector(appearanceSegmentChanged:)];

  // Accent Swatches Card
  y += kSettingsRowH + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Accent"];
  SlateSettingsCard* accentCard = [self addCardTo:doc y:y height:106];
  CGFloat cw = NSWidth(accentCard.bounds);

  NSTextField* accentTitle = [NSTextField labelWithString:@"Browser Tint"];
  accentTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  accentTitle.frame = NSMakeRect(16, 14, cw - 170, 17);
  accentTitle.autoresizingMask = NSViewWidthSizable;
  [accentCard addSubview:accentTitle];

  _activeAccentLabel = [NSTextField labelWithString:@"Graphite"];
  _activeAccentLabel.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
  _activeAccentLabel.textColor = NSColor.secondaryLabelColor;
  _activeAccentLabel.alignment = NSTextAlignmentRight;
  _activeAccentLabel.frame = NSMakeRect(cw - 156, 15, 140, 15);
  _activeAccentLabel.autoresizingMask = NSViewMinXMargin;
  [accentCard addSubview:_activeAccentLabel];

  NSArray* palette = @[
    @{@"id":@"slate",    @"title":@"Slate",      @"color":[NSColor colorWithSRGBRed:0.39 green:0.45 blue:0.55 alpha:1]},
    @{@"id":@"graphite", @"title":@"Graphite",   @"color":[NSColor colorWithSRGBRed:0.05 green:0.05 blue:0.06 alpha:1]},
    @{@"id":@"sand",     @"title":@"Warm Stone", @"color":[NSColor colorWithSRGBRed:0.66 green:0.60 blue:0.52 alpha:1]},
    @{@"id":@"sky",      @"title":@"Mist Blue",  @"color":[NSColor colorWithSRGBRed:0.29 green:0.51 blue:0.72 alpha:1]},
    @{@"id":@"sage",     @"title":@"Eucalyptus", @"color":[NSColor colorWithSRGBRed:0.36 green:0.55 blue:0.45 alpha:1]},
    @{@"id":@"rose",     @"title":@"Blush",      @"color":[NSColor colorWithSRGBRed:0.72 green:0.42 blue:0.49 alpha:1]},
    @{@"id":@"mauve",    @"title":@"Iris",       @"color":[NSColor colorWithSRGBRed:0.49 green:0.42 blue:0.62 alpha:1]},
    @{@"id":@"coral",    @"title":@"Terracotta", @"color":[NSColor colorWithSRGBRed:0.76 green:0.45 blue:0.38 alpha:1]},
    @{@"id":@"peach",    @"title":@"Apricot",    @"color":[NSColor colorWithSRGBRed:0.79 green:0.54 blue:0.39 alpha:1]},
    @{@"id":@"marigold", @"title":@"Ochre",      @"color":[NSColor colorWithSRGBRed:0.77 green:0.64 blue:0.33 alpha:1]}
  ];

  // Dynamically space swatches cleanly inside the left zone so they NEVER collide with Custom…
  const CGFloat customBtnW = 82.0;
  const CGFloat swatchZoneW = MAX(240.0, cw - 32.0 - customBtnW - 16.0);
  const CGFloat swatchSz = 26.0;
  const CGFloat swatchStep = MIN(34.0, floor((swatchZoneW - swatchSz) / MAX(1.0, (CGFloat)(palette.count - 1))));
  CGFloat sx = 16.0;
  for (NSDictionary* item in palette) {
    SlateThemeSwatchButton* b = [[SlateThemeSwatchButton alloc] initWithFrame:NSMakeRect(sx, 54, swatchSz, swatchSz)
                                                                          key:item[@"id"]
                                                                        title:item[@"title"]
                                                                        color:item[@"color"]];
    b.target = self;
    b.action = @selector(swatchClicked:);
    [accentCard addSubview:b];
    [_swatchButtons addObject:b];
    sx += swatchStep;
  }

  SlateQuietButton* customBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - customBtnW, 53, customBtnW, 28)
                                                                  title:@"Gradient…"
                                                                 target:self
                                                                 action:@selector(chooseCustomColor:)
                                                                primary:NO];
  customBtn.autoresizingMask = NSViewMinXMargin;
  [accentCard addSubview:customBtn];

  // New Tab Background Card
  y += 106 + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"New Tab"];
  SlateSettingsCard* bgCard = [self addCardTo:doc y:y height:kSettingsRowH];
  cw = NSWidth(bgCard.bounds);
  NSString* curBg = [NSUserDefaults.standardUserDefaults stringForKey:@"SlateNewTabBackgroundPath"];
  NSString* bgDesc = curBg.length
    ? [NSString stringWithFormat:@"Active: %@", curBg.lastPathComponent]
    : @"Use your own photo on the New Tab page";

  const CGFloat chooseW = 88.0;
  const CGFloat resetW = 64.0;
  const CGFloat rightReserved = chooseW + 8.0 + resetW + 30.0;

  NSTextField* bgTitle = [NSTextField labelWithString:@"Custom Background"];
  bgTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  bgTitle.lineBreakMode = NSLineBreakByTruncatingTail;
  bgTitle.frame = NSMakeRect(16, 11, MAX(120, cw - 16 - rightReserved), 17);
  bgTitle.autoresizingMask = NSViewWidthSizable;
  [bgCard addSubview:bgTitle];

  NSTextField* bgSub = [NSTextField labelWithString:bgDesc];
  bgSub.font = [NSFont systemFontOfSize:11.5];
  bgSub.textColor = NSColor.secondaryLabelColor;
  bgSub.lineBreakMode = NSLineBreakByTruncatingMiddle;
  bgSub.frame = NSMakeRect(16, 30, MAX(120, cw - 16 - rightReserved), 15);
  bgSub.autoresizingMask = NSViewWidthSizable;
  [bgCard addSubview:bgSub];

  const CGFloat btnY = round((kSettingsRowH - 28.0) * 0.5);
  SlateQuietButton* pickBgBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - chooseW, btnY, chooseW, 28)
                                                                  title:@"Choose…"
                                                                 target:self
                                                                 action:@selector(chooseNewTabBgClicked:)
                                                                primary:NO];
  pickBgBtn.autoresizingMask = NSViewMinXMargin;
  [bgCard addSubview:pickBgBtn];

  SlateQuietButton* clearBgBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(NSMinX(pickBgBtn.frame) - 8 - resetW, btnY, resetW, 28)
                                                                   title:@"Reset"
                                                                  target:self
                                                                  action:@selector(resetNewTabBgClicked:)
                                                                 primary:NO];
  clearBgBtn.enabled = (curBg.length > 0);
  clearBgBtn.autoresizingMask = NSViewMinXMargin;
  [bgCard addSubview:clearBgBtn];

  [self finishCanvas:doc scroll:scroll contentHeight:y + kSettingsRowH];
}

- (void)chooseNewTabBgClicked:(id)sender {
  (void)sender;
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.title = @"Choose New Tab Background";
  panel.canChooseFiles = YES;
  panel.canChooseDirectories = NO;
  panel.allowsMultipleSelection = NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  panel.allowedFileTypes = @[@"png", @"jpg", @"jpeg", @"heic", @"webp", @"gif", @"tiff"];
#pragma clang diagnostic pop
  [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
    if (result != NSModalResponseOK || !panel.URL) return;
    NSString* support = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    NSString* dir = [support stringByAppendingPathComponent:@"Slate"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString* ext = panel.URL.pathExtension.length ? panel.URL.pathExtension.lowercaseString : @"png";
    NSString* dest = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"newtab_background.%@", ext]];
    [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
    if ([[NSFileManager defaultManager] copyItemAtPath:panel.URL.path toPath:dest error:nil]) {
      [NSUserDefaults.standardUserDefaults setObject:dest forKey:@"SlateNewTabBackgroundPath"];
      [[NSNotificationCenter defaultCenter] postNotificationName:@"SlateNewTabBackgroundDidChange" object:nil];
      [self renderCurrentPage];
    }
  }];
}

- (void)resetNewTabBgClicked:(id)sender {
  (void)sender;
  NSString* cur = [NSUserDefaults.standardUserDefaults stringForKey:@"SlateNewTabBackgroundPath"];
  if (cur.length) [[NSFileManager defaultManager] removeItemAtPath:cur error:nil];
  [NSUserDefaults.standardUserDefaults removeObjectForKey:@"SlateNewTabBackgroundPath"];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"SlateNewTabBackgroundDidChange" object:nil];
  [self renderCurrentPage];
}

- (void)appearanceSegmentChanged:(NSSegmentedControl*)sender {
  if (!self.slateDelegate) return;
  self.slateDelegate.themeMode = (int)sender.selectedSegment;
  NSAppearance* target = (self.slateDelegate.themeMode == 1)
    ? [NSAppearance appearanceNamed:NSAppearanceNameAqua]
    : ((self.slateDelegate.themeMode == 2) ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : nil);
  self.appearance = target;
  [self.slateDelegate applyPlateChrome];
  [self.slateDelegate persistUiPrefs];
  [self renderCurrentPage];
}

- (void)detachColorPanelTarget {
  if (!_attachedToColorPanel || ![NSColorPanel sharedColorPanelExists]) return;
  _attachedToColorPanel = NO;
  NSColorPanel* panel = [NSColorPanel sharedColorPanel];
  [panel setTarget:nil];
  [panel setAction:nil];
}

- (void)colorPanelOrSelfWillClose:(NSNotification*)note {
  if (note.object == self || ([NSColorPanel sharedColorPanelExists] && note.object == [NSColorPanel sharedColorPanel])) {
    [self detachColorPanelTarget];
  }
}

- (void)swatchClicked:(SlateThemeSwatchButton*)sender {
  if (!self.slateDelegate) return;
  [self detachColorPanelTarget];
  self.slateDelegate.accentId = sender.accentKey;
  self.slateDelegate.accentHex = @"";
  self.slateDelegate.accentHex2 = @"";
  self.slateDelegate.accentHex3 = @"";
  if (![SlateSpacesManager sharedManager].spacesFollowAppearance) {
    SlateSpace* cur = [[SlateSpacesManager sharedManager] currentSpace];
    if (cur) {
      [[SlateSpacesManager sharedManager] setSpaceAccent:cur.identifier accentId:sender.accentKey hex:@"" hex2:@""];
    }
  }
  [self.slateDelegate applyPlateChrome];
  [self.slateDelegate persistUiPrefs];
  [self.slateDelegate rebuildAccentMenu];
  [self updateSwatches];
}

- (void)chooseCustomColor:(id)sender {
  (void)sender;
  if (self.slateDelegate && [self.slateDelegate respondsToSelector:@selector(showThemeEditor:)]) {
    [self.slateDelegate showThemeEditor:self];
  }
}

- (void)customColorChanged:(NSColorPanel*)panel {
  if (!self.slateDelegate || !panel) return;
  // Ignore programmatic setColor: pushes from NSTextView/updateFontPanel when the color panel isn't actively being used.
  if (!panel.isVisible) {
    [self detachColorPanelTarget];
    return;
  }
  if (!panel.isKeyWindow && [NSApp.keyWindow.firstResponder isKindOfClass:NSTextView.class]) {
    return;
  }
  NSColor* col = [panel.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: panel.color;
  NSString* hex = [NSString stringWithFormat:@"#%02X%02X%02X",
                   (int)llround(col.redComponent * 255.0),
                   (int)llround(col.greenComponent * 255.0),
                   (int)llround(col.blueComponent * 255.0)];
  self.slateDelegate.accentId = @"custom";
  self.slateDelegate.accentHex = hex;
  self.slateDelegate.accentHex2 = @"";
  if (![SlateSpacesManager sharedManager].spacesFollowAppearance) {
    SlateSpace* cur = [[SlateSpacesManager sharedManager] currentSpace];
    if (cur) {
      [[SlateSpacesManager sharedManager] setSpaceAccent:cur.identifier accentId:@"custom" hex:hex hex2:@""];
    }
  }
  [self.slateDelegate applyPlateChrome];
  [self.slateDelegate persistUiPrefs];
  [self.slateDelegate rebuildAccentMenu];
  [self updateSwatches];
}

#pragma mark - General Page

- (void)renderGeneralPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"General" subtitle:@"Performance, memory, link previews, and system defaults."];

  y = [self addSectionCaptionTo:doc y:y text:@"Browser"];
  SlateSettingsCard* card = [self addCardTo:doc y:y height:kSettingsRowH * 2];
  _switch120Hz = [self addSwitchRowToCard:card y:0
                                    title:@"Pages at 120 Hz"
                                 subtitle:@"Render scrolling and animations up to 120 fps on ProMotion displays"
                                       on:self.slateDelegate.pages120Hz
                                   action:@selector(toggle120HzClicked:)];
  [self addDividerToCard:card y:kSettingsRowH - 1];
  [self addActionRowToCard:card y:kSettingsRowH
                     title:@"Default Web Browser"
                  subtitle:@"Open web links from other apps in Slate"
               buttonTitle:@"Set Default"
               buttonWidth:94
                    action:@selector(makeDefaultClicked:)
               subtitleOut:nil];
  y += kSettingsRowH * 2 + 22;

  y = [self addSectionCaptionTo:doc y:y text:@"Memory & Performance"];
  SlateSettingsCard* memCard = [self addCardTo:doc y:y height:kSettingsRowH * 3];
  NSNumber* memPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateMemoryOptimizerEnabled"];
  _switchMemoryOptimizer = [self addSwitchRowToCard:memCard y:0
                                              title:@"Optimize Heavy Sites"
                                           subtitle:@"Pause offscreen feed previews and hidden muted streams on media sites"
                                                 on:(!memPref || memPref.boolValue)
                                             action:@selector(toggleMemoryOptimizerClicked:)];
  [self addDividerToCard:memCard y:kSettingsRowH - 1];

  NSPopUpButton* sleepPop = [self addPopupRowToCard:memCard
                                                  y:kSettingsRowH
                                              title:@"Auto-Sleep Idle Tabs"
                                           subtitle:@"Unload inactive tabs to 0 MB (never sleeps audio, PiP, or downloads)"
                                         popupWidth:132
                                             action:@selector(autoSleepChanged:)];
  NSArray<NSDictionary*>* sleepOpts = @[
    @{@"t": @"Off", @"m": @0},
    @{@"t": @"5 minutes", @"m": @5},
    @{@"t": @"10 minutes", @"m": @10},
    @{@"t": @"30 minutes", @"m": @30},
    @{@"t": @"1 hour", @"m": @60},
    @{@"t": @"2 hours", @"m": @120}
  ];
  for (NSDictionary* opt in sleepOpts) {
    [sleepPop addItemWithTitle:opt[@"t"]];
    sleepPop.lastItem.tag = [opt[@"m"] integerValue];
  }
  NSNumber* sleepPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateAutoSleepMinutes"];
  NSInteger curMins = sleepPref ? sleepPref.integerValue : 10;
  if (![sleepPop selectItemWithTag:curMins]) [sleepPop selectItemWithTag:10];
  _autoSleepPopup = sleepPop;

  [self addDividerToCard:memCard y:kSettingsRowH * 2 - 1];
  NSTextField* trimSub = nil;
  [self addActionRowToCard:memCard y:kSettingsRowH * 2
                     title:@"Reclaim Unused Memory"
                  subtitle:@"Clear WebKit back/forward caches, prune offscreen DOM, and trim malloc"
               buttonTitle:@"Trim Now"
               buttonWidth:90
                    action:@selector(trimMemoryClicked:)
               subtitleOut:&trimSub];
  _trimMemorySubtitle = trimSub;
  y += kSettingsRowH * 3 + 22;

  y = [self addSectionCaptionTo:doc y:y text:@"Link Peek"];
  SlateSettingsCard* peekCard = [self addCardTo:doc y:y height:kSettingsRowH * 2];
  NSPopUpButton* peekPop = [self addPopupRowToCard:peekCard
                                                 y:0
                                             title:@"Click Shortcut to Peek Links"
                                          subtitle:@"Preview links in a floating card (pinch or ⌘O to promote; ⌥⇧-click splits)"
                                        popupWidth:132
                                            action:@selector(peekModifierChanged:)];
  [peekPop addItemWithTitle:@"Shift + Click"]; peekPop.lastItem.tag = 1;
  [peekPop addItemWithTitle:@"Option + Click"]; peekPop.lastItem.tag = 2;
  [peekPop addItemWithTitle:@"Off"]; peekPop.lastItem.tag = 0;
  NSString* peekMod = [NSUserDefaults.standardUserDefaults stringForKey:@"SlatePeekModifier"];
  NSInteger selTag = 1;
  if ([peekMod isEqualToString:@"alt"]) selTag = 2;
  else if ([peekMod isEqualToString:@"off"]) selTag = 0;
  else if (!peekMod.length) {
    NSNumber* legacy = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateShiftClickPeekEnabled"];
    if (legacy && !legacy.boolValue) selTag = 0;
  }
  [peekPop selectItemWithTag:selTag];

  [self addDividerToCard:peekCard y:kSettingsRowH - 1];
  NSNumber* pinnedExternalPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlatePeekPinnedExternalLinksEnabled"];
  BOOL pinnedExternalPeek = (!pinnedExternalPref || pinnedExternalPref.boolValue);
  [self addSwitchRowToCard:peekCard y:kSettingsRowH
                     title:@"Peek External Links from Pinned Tabs"
                  subtitle:@"Open cross-site links clicked in pinned tabs inside Link Peek"
                        on:pinnedExternalPeek
                    action:@selector(togglePinnedExternalPeekClicked:)];

  [self finishCanvas:doc scroll:scroll contentHeight:y + kSettingsRowH * 2];
}

- (void)peekModifierChanged:(NSPopUpButton*)sender {
  NSInteger tag = sender.selectedItem ? sender.selectedItem.tag : 1;
  NSString* mode = (tag == 2) ? @"alt" : (tag == 0 ? @"off" : @"shift");
  [NSUserDefaults.standardUserDefaults setObject:mode forKey:@"SlatePeekModifier"];
  [NSUserDefaults.standardUserDefaults setBool:(tag != 0) forKey:@"SlateShiftClickPeekEnabled"];
}

- (void)toggleShiftClickPeekClicked:(NSSwitch*)sender {
  BOOL on = (sender.state == NSControlStateValueOn);
  [NSUserDefaults.standardUserDefaults setBool:on forKey:@"SlateShiftClickPeekEnabled"];
  [NSUserDefaults.standardUserDefaults setObject:(on ? @"shift" : @"off") forKey:@"SlatePeekModifier"];
}

- (void)togglePinnedExternalPeekClicked:(NSSwitch*)sender {
  [NSUserDefaults.standardUserDefaults setBool:(sender.state == NSControlStateValueOn) forKey:@"SlatePeekPinnedExternalLinksEnabled"];
}

- (void)toggleMemoryOptimizerClicked:(NSSwitch*)sender {
  BOOL on = (sender.state == NSControlStateValueOn);
  [NSUserDefaults.standardUserDefaults setBool:on forKey:@"SlateMemoryOptimizerEnabled"];
}

- (void)autoSleepChanged:(NSPopUpButton*)sender {
  NSInteger mins = sender.selectedItem ? sender.selectedItem.tag : 30;
  [NSUserDefaults.standardUserDefaults setInteger:mins forKey:@"SlateAutoSleepMinutes"];
}

- (void)trimMemoryClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate trimMemoryNow:sender];
  if (_trimMemorySubtitle) {
    _trimMemorySubtitle.stringValue = @"Caches cleared and unused memory reclaimed";
  }
}

- (void)toggle120HzClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate togglePages120Hz:sender];
}

- (void)makeDefaultClicked:(id)sender {
  CFStringRef bundleId = (__bridge CFStringRef)[[NSBundle mainBundle] bundleIdentifier];
  if (bundleId) {
    LSSetDefaultHandlerForURLScheme(CFSTR("http"), bundleId);
    LSSetDefaultHandlerForURLScheme(CFSTR("https"), bundleId);
  }
}

#pragma mark - Tabs Page

- (void)renderTabsPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Tabs" subtitle:@"Layout, sidebar behavior, and bookmarks bar."];

  y = [self addSectionCaptionTo:doc y:y text:@"Style"];
  SlateSettingsCard* styleCard = [self addCardTo:doc y:y height:kSettingsRowH];
  _tabStyleSegment = [self addSegmentedRowToCard:styleCard
                                               y:0
                                           title:@"Tab Shape"
                                        subtitle:@"Floating capsules or classic browser tabs"
                                          labels:@[@"Pill", @"Regular"]
                                           width:152
                                          action:@selector(tabStyleSegmentChanged:)];

  y += kSettingsRowH + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Layout"];
  SlateSettingsCard* layoutCard = [self addCardTo:doc y:y height:kSettingsRowH * 4];
  _switchVerticalTabs = [self addSwitchRowToCard:layoutCard y:0
                                           title:@"Sidebar Tabs"
                                        subtitle:@"Show tabs vertically along the left edge (⇧⌘S)"
                                              on:self.slateDelegate.verticalTabs
                                          action:@selector(toggleVerticalTabsClicked:)];
  [self addDividerToCard:layoutCard y:kSettingsRowH - 1];
  _switchCollapseTabs = [self addSwitchRowToCard:layoutCard y:kSettingsRowH
                                           title:@"Fold Tabs Away"
                                        subtitle:@"Hide the tab strip until you hover the edge (⌘S)"
                                              on:self.slateDelegate.tabsCollapsed
                                          action:@selector(toggleCollapseTabsClicked:)];
  [self addDividerToCard:layoutCard y:kSettingsRowH * 2 - 1];
  _switchHideIconSidebar = [self addSwitchRowToCard:layoutCard y:kSettingsRowH * 2
                                              title:@"Hide Sidebar in Icon Mode"
                                           subtitle:@"Allow hiding the vertical sidebar when narrowed to icons"
                                                 on:self.slateDelegate.allowHideIconSidebar
                                             action:@selector(toggleHideIconSidebarClicked:)];
  [self addDividerToCard:layoutCard y:kSettingsRowH * 3 - 1];
  _switchBookmarks = [self addSwitchRowToCard:layoutCard y:kSettingsRowH * 3
                                        title:@"Bookmarks Bar"
                                     subtitle:@"Show bookmarks below the address bar (⇧⌘B)"
                                           on:self.slateDelegate.showBookmarksBar
                                       action:@selector(toggleBookmarksClicked:)];

  [self finishCanvas:doc scroll:scroll contentHeight:y + kSettingsRowH * 4];
}

- (void)tabStyleSegmentChanged:(NSSegmentedControl*)sender {
  if (!self.slateDelegate) return;
  self.slateDelegate.tabStyle = (int)sender.selectedSegment;
  if ([self.slateDelegate respondsToSelector:@selector(applyTabStyle)]) {
    [self.slateDelegate applyTabStyle];
  }
  [self.slateDelegate persistUiPrefs];
}

- (void)toggleVerticalTabsClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate toggleVerticalTabs:sender];
}
- (void)toggleCollapseTabsClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate toggleTabsReveal:sender];
  [self updateFromDelegate];
}
- (void)toggleHideIconSidebarClicked:(NSSwitch*)sender {
  if (self.slateDelegate) {
    [self.slateDelegate setAllowHideIconSidebarEnabled:(sender.state == NSControlStateValueOn)];
  }
  [self updateFromDelegate];
}
- (void)toggleBookmarksClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate toggleBookmarksBar:sender];
}

#pragma mark - Spaces Page

- (void)spacesDidChange:(NSNotification*)note {
  (void)note;
  if (self.isVisible && [_currentPage isEqualToString:@"spaces"]) {
    if (![self.slateDelegate.spacesManager spaceForIdentifier:_selectedSpaceId]) {
      _selectedSpaceId = self.slateDelegate.spacesManager.currentSpaceId;
    }
    [self renderCurrentPage];
  }
}

- (void)renderSpacesPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Spaces" subtitle:@"Organize tabs, visual accents, and sign-in isolation per workspace."];

  SlateSpacesManager* mgr = self.slateDelegate.spacesManager ?: [SlateSpacesManager sharedManager];
  NSArray<SlateSpace*>* spaces = mgr.spaces;
  SlateSpace* selected = [mgr spaceForIdentifier:_selectedSpaceId] ?: mgr.currentSpace ?: spaces.firstObject;
  if (selected) _selectedSpaceId = selected.identifier;

  // Horizontal scrollable Space Selector Bar + pinned "+ New" button
  CGFloat cw = NSWidth(doc.bounds) - kSettingsPadX * 2.0;
  NSView* barWrap = [[NSView alloc] initWithFrame:NSMakeRect(kSettingsPadX, y, cw, 34)];
  barWrap.autoresizingMask = NSViewWidthSizable;
  [doc addSubview:barWrap];

  const CGFloat newBtnW = 84.0;
  NSScrollView* pillsScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, MAX(120, cw - newBtnW - 10.0), 34)];
  pillsScroll.drawsBackground = NO;
  pillsScroll.borderType = NSNoBorder;
  pillsScroll.hasVerticalScroller = NO;
  pillsScroll.hasHorizontalScroller = NO;
  pillsScroll.autoresizingMask = NSViewWidthSizable;
  SlateSettingsFlippedView* pillsDoc = [[SlateSettingsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 120, 34)];
  pillsScroll.documentView = pillsDoc;
  [barWrap addSubview:pillsScroll];

  CGFloat px = 0;
  for (NSInteger i = 0; i < (NSInteger)spaces.count; ++i) {
    SlateSpace* sp = spaces[i];
    BOOL isSel = [sp.identifier isEqualToString:selected.identifier];
    NSString* title = sp.name ?: @"Space";
    NSSize textSz = [title sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:isSel ? NSFontWeightSemibold : NSFontWeightRegular]}];
    CGFloat pillW = MIN(152.0, MAX(72.0, ceil(textSz.width) + 40.0));

    NSButton* pill = [[NSButton alloc] initWithFrame:NSMakeRect(px, 2, pillW, 30)];
    pill.bordered = NO;
    pill.bezelStyle = NSBezelStyleInline;
    pill.wantsLayer = YES;
    pill.layer.cornerRadius = 8.5;
    if (@available(macOS 11.0, *)) pill.layer.cornerCurve = kCACornerCurveContinuous;
    NSColor* swColor = [SlateSpacesManager swatchColorForAccentId:sp.accentId hex:sp.accentHex];
    pill.layer.backgroundColor = isSel
      ? [swColor colorWithAlphaComponent:0.18].CGColor
      : [NSColor.labelColor colorWithAlphaComponent:0.045].CGColor;
    pill.layer.borderWidth = isSel ? 1.0 : 0.75;
    pill.layer.borderColor = isSel
      ? [swColor colorWithAlphaComponent:0.52].CGColor
      : [NSColor.separatorColor colorWithAlphaComponent:0.30].CGColor;
    pill.title = [NSString stringWithFormat:@" %@", title];
    pill.font = [NSFont systemFontOfSize:12 weight:isSel ? NSFontWeightSemibold : NSFontWeightRegular];
    pill.contentTintColor = isSel ? NSColor.labelColor : NSColor.secondaryLabelColor;
    pill.image = [sp menuIconImageAtPointSize:12.0];
    pill.imagePosition = NSImageLeft;
    pill.identifier = sp.identifier;
    pill.target = self;
    pill.action = @selector(settingsSpacePillClicked:);
    [pillsDoc addSubview:pill];
    px += pillW + 6.0;
  }
  pillsDoc.frame = NSMakeRect(0, 0, MAX(NSWidth(pillsScroll.bounds), px), 34);

  SlateQuietButton* addSpaceBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - newBtnW, 3, newBtnW, 28)
                                                                    title:@"+ New"
                                                                   target:self
                                                                   action:@selector(settingsNewSpaceClicked:)
                                                                  primary:NO];
  addSpaceBtn.autoresizingMask = NSViewMinXMargin;
  [barWrap addSubview:addSpaceBtn];
  y += 34 + 18;

  if (selected) {
    // Space Identity Hero Banner
    NSColor* heroTint = [SlateSpacesManager swatchColorForAccentId:selected.accentId hex:selected.accentHex];
    SlateSettingsCard* heroCard = [self addCardTo:doc y:y height:78];
    CGFloat hcw = NSWidth(heroCard.bounds);

    NSButton* badge = [[NSButton alloc] initWithFrame:NSMakeRect(16, 15, 48, 48)];
    badge.bordered = NO;
    badge.title = @"";
    badge.toolTip = @"Click to change Emoji, Icon, or Image";
    badge.target = self;
    badge.action = @selector(settingsOpenSpaceIconPicker:);
    badge.wantsLayer = YES;
    badge.layer.cornerRadius = 13.0;
    if (@available(macOS 11.0, *)) badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.layer.backgroundColor = [heroTint colorWithAlphaComponent:0.16].CGColor;
    badge.layer.borderWidth = 1.0;
    badge.layer.borderColor = [heroTint colorWithAlphaComponent:0.36].CGColor;
    [heroCard addSubview:badge];

    if ([selected iconKind] == SlateSpaceIconKindEmoji && selected.iconEmoji.length) {
      NSTextField* emLbl = [NSTextField labelWithString:selected.iconEmoji];
      emLbl.font = [NSFont systemFontOfSize:24.0];
      emLbl.alignment = NSTextAlignmentCenter;
      emLbl.frame = NSMakeRect(0, 10, 48, 28);
      [badge addSubview:emLbl];
    } else if ([selected iconKind] == SlateSpaceIconKindImage && selected.iconImageData.length) {
      NSImageView* badgeIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(10, 10, 28, 28)];
      badgeIcon.imageScaling = NSImageScaleProportionallyDown;
      badgeIcon.wantsLayer = YES;
      badgeIcon.layer.cornerRadius = 6.0;
      badgeIcon.layer.masksToBounds = YES;
      badgeIcon.image = [SlateSpacesManager iconImageFromData:selected.iconImageData points:28.0];
      [badge addSubview:badgeIcon];
    } else if ([selected iconKind] == SlateSpaceIconKindNone) {
      NSView* dot = [[NSView alloc] initWithFrame:NSMakeRect(18, 18, 12, 12)];
      dot.wantsLayer = YES;
      dot.layer.cornerRadius = 6.0;
      dot.layer.backgroundColor = heroTint.CGColor;
      [badge addSubview:dot];
    } else {
      NSImageView* badgeIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(12, 12, 24, 24)];
      badgeIcon.imageScaling = NSImageScaleProportionallyDown;
      if (@available(macOS 11.0, *)) {
        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:18 weight:NSFontWeightMedium];
        badgeIcon.image = [[NSImage imageWithSystemSymbolName:selected.symbol accessibilityDescription:selected.name] imageWithSymbolConfiguration:cfg];
      }
      badgeIcon.contentTintColor = heroTint;
      [badge addSubview:badgeIcon];
    }

    NSTextField* heroName = [NSTextField labelWithString:selected.name ?: @"Space"];
    heroName.font = [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
    heroName.lineBreakMode = NSLineBreakByTruncatingTail;
    heroName.frame = NSMakeRect(76, 18, MAX(120, hcw - 196), 21);
    heroName.autoresizingMask = NSViewWidthSizable;
    [heroCard addSubview:heroName];

    NSArray<SlateSpace*>* group = [mgr spacesSharingDataWith:selected.identifier];
    NSString* storageDesc = nil;
    if (![mgr spaceHasIsolatedStore:selected] && group.count > 1) {
      storageDesc = [NSString stringWithFormat:@"Shared sign-ins · %lu spaces in data group", (unsigned long)group.count];
    } else if (!selected.sharesSignIns) {
      storageDesc = @"Isolated cookies & sign-ins";
    } else if (group.count > 1) {
      storageDesc = [NSString stringWithFormat:@"Shares sign-ins with %lu spaces", (unsigned long)(group.count - 1)];
    } else {
      storageDesc = @"Primary workspace · Default sign-ins";
    }
    NSTextField* heroSub = [NSTextField labelWithString:storageDesc];
    heroSub.font = [NSFont systemFontOfSize:11.5];
    heroSub.textColor = NSColor.secondaryLabelColor;
    heroSub.lineBreakMode = NSLineBreakByTruncatingTail;
    heroSub.frame = NSMakeRect(76, 42, MAX(120, hcw - 196), 16);
    heroSub.autoresizingMask = NSViewWidthSizable;
    [heroCard addSubview:heroSub];

    BOOL isActiveSpace = [selected.identifier isEqualToString:mgr.currentSpaceId];
    if (!isActiveSpace) {
      SlateQuietButton* switchBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(hcw - 16 - 82, 25, 82, 28)
                                                                      title:@"Switch"
                                                                     target:self
                                                                     action:@selector(settingsSwitchToSelectedSpace:)
                                                                    primary:YES];
      switchBtn.autoresizingMask = NSViewMinXMargin;
      [heroCard addSubview:switchBtn];
    } else {
      NSView* tagPill = [[NSView alloc] initWithFrame:NSMakeRect(hcw - 16 - 60, 27, 60, 24)];
      tagPill.wantsLayer = YES;
      tagPill.layer.cornerRadius = 12.0;
      tagPill.layer.backgroundColor = [heroTint colorWithAlphaComponent:0.15].CGColor;
      tagPill.layer.borderWidth = 0.75;
      tagPill.layer.borderColor = [heroTint colorWithAlphaComponent:0.35].CGColor;
      tagPill.autoresizingMask = NSViewMinXMargin;
      NSTextField* activeTag = [NSTextField labelWithString:@"Active"];
      activeTag.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
      activeTag.textColor = heroTint;
      activeTag.alignment = NSTextAlignmentCenter;
      activeTag.frame = NSMakeRect(0, 4, 60, 15);
      [tagPill addSubview:activeTag];
      [heroCard addSubview:tagPill];
    }
    y += 78 + 22;

    // This Space Identity & Appearance Card
    y = [self addSectionCaptionTo:doc y:y text:@"This Space"];
    const CGFloat idCardH = 54 + 86 + 86 + kSettingsRowH;
    SlateSettingsCard* idCard = [self addCardTo:doc y:y height:idCardH];
    CGFloat icw = NSWidth(idCard.bounds);

    // Row 1 (0..54): Name
    NSTextField* nameLbl = [NSTextField labelWithString:@"Name"];
    nameLbl.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    nameLbl.frame = NSMakeRect(16, 18, 120, 17);
    [idCard addSubview:nameLbl];

    _spaceNameField = [[NSTextField alloc] initWithFrame:NSMakeRect(icw - 16 - 220, 15, 220, 24)];
    _spaceNameField.stringValue = selected.name ?: @"";
    _spaceNameField.placeholderString = @"Space name";
    _spaceNameField.bezelStyle = NSTextFieldRoundedBezel;
    _spaceNameField.font = [NSFont systemFontOfSize:12.5];
    _spaceNameField.autoresizingMask = NSViewMinXMargin;
    _spaceNameField.target = self;
    _spaceNameField.action = @selector(settingsSpaceNameCommitted:);
    [idCard addSubview:_spaceNameField];
    [self addDividerToCard:idCard y:53];

    // Row 2 (54..140): Icon Strip + Emoji / Image picker button
    NSTextField* iconLbl = [NSTextField labelWithString:@"Icon"];
    iconLbl.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    iconLbl.frame = NSMakeRect(16, 66, 120, 17);
    [idCard addSubview:iconLbl];

    SlateQuietButton* moreIconsBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(icw - 16 - 118, 62, 118, 24)
                                                                       title:@"Emoji & Image…"
                                                                      target:self
                                                                      action:@selector(settingsOpenSpaceIconPicker:)
                                                                     primary:NO];
    moreIconsBtn.autoresizingMask = NSViewMinXMargin;
    [idCard addSubview:moreIconsBtn];

    NSArray<NSString*>* curatedIcons = @[
      @"house", @"briefcase", @"laptopcomputer", @"terminal",
      @"sparkles", @"book", @"music.note", @"gamecontroller",
      @"paintpalette", @"cart", @"airplane", @"heart"
    ];
    const CGFloat innerW = MAX(320.0, icw - 32.0);
    const CGFloat iconGap = 6.0;
    const CGFloat iconBtnW = floor((innerW - iconGap * (curatedIcons.count - 1)) / (CGFloat)curatedIcons.count);
    CGFloat ix = 16.0;
    for (NSString* sym in curatedIcons) {
      BOOL chosen = ([selected iconKind] == SlateSpaceIconKindSymbol && [selected.symbol isEqualToString:sym]);
      NSButton* ib = [[NSButton alloc] initWithFrame:NSMakeRect(ix, 92, iconBtnW, 32)];
      ib.bordered = NO;
      ib.bezelStyle = NSBezelStyleInline;
      ib.wantsLayer = YES;
      ib.layer.cornerRadius = 8.0;
      if (@available(macOS 11.0, *)) ib.layer.cornerCurve = kCACornerCurveContinuous;
      ib.layer.backgroundColor = chosen
        ? [heroTint colorWithAlphaComponent:0.20].CGColor
        : [NSColor.labelColor colorWithAlphaComponent:0.04].CGColor;
      ib.layer.borderWidth = chosen ? 1.0 : 0.0;
      ib.layer.borderColor = chosen ? [heroTint colorWithAlphaComponent:0.55].CGColor : NSColor.clearColor.CGColor;
      if (@available(macOS 11.0, *)) {
        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
        ib.image = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:sym] imageWithSymbolConfiguration:cfg];
      }
      ib.contentTintColor = chosen ? heroTint : NSColor.secondaryLabelColor;
      ib.identifier = sym;
      ib.target = self;
      ib.action = @selector(settingsSpaceIconClicked:);
      [idCard addSubview:ib];
      ix += iconBtnW + iconGap;
    }
    [self addDividerToCard:idCard y:139];

    // Row 3 (140..226): Per-Space Accent Swatches — evenly distributed across inner card width
    NSTextField* colLbl = [NSTextField labelWithString:@"Space Accent"];
    colLbl.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    colLbl.frame = NSMakeRect(16, 152, 140, 17);
    [idCard addSubview:colLbl];

    NSTextField* colNote = [NSTextField labelWithString:mgr.spacesFollowAppearance ? @"Overridden by global Appearance" : @"Tints chrome when this Space is active"];
    colNote.font = [NSFont systemFontOfSize:11];
    colNote.textColor = NSColor.secondaryLabelColor;
    colNote.alignment = NSTextAlignmentRight;
    colNote.lineBreakMode = NSLineBreakByTruncatingTail;
    colNote.frame = NSMakeRect(164, 154, MAX(120, icw - 180), 15);
    colNote.autoresizingMask = NSViewWidthSizable;
    [idCard addSubview:colNote];

    NSArray* presets = [SlateSpacesManager accentPresets];
    const CGFloat gradBtnW = 86.0;
    const CGFloat swZoneW = MAX(200.0, innerW - gradBtnW - 14.0);
    const CGFloat swSz = 26.0;
    const CGFloat swStep = MIN(34.0, floor((swZoneW - swSz) / MAX(1.0, (CGFloat)(presets.count - 1))));
    CGFloat sx = 16.0;
    for (NSDictionary* preset in presets) {
      SlateThemeSwatchButton* sb = [[SlateThemeSwatchButton alloc] initWithFrame:NSMakeRect(sx, 180, swSz, swSz)
                                                                             key:preset[@"id"]
                                                                           title:preset[@"title"]
                                                                           color:preset[@"color"]];
      sb.isSelectedSwatch = [selected.accentId isEqualToString:preset[@"id"]];
      sb.target = self;
      sb.action = @selector(settingsSpaceSwatchClicked:);
      [idCard addSubview:sb];
      sx += swStep;
    }
    SlateQuietButton* spaceGradBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(icw - 16 - gradBtnW, 179, gradBtnW, 28)
                                                                       title:@"Gradient…"
                                                                      target:self
                                                                      action:@selector(chooseCustomColor:)
                                                                     primary:NO];
    spaceGradBtn.autoresizingMask = NSViewMinXMargin;
    [idCard addSubview:spaceGradBtn];
    [self addDividerToCard:idCard y:225];

    // Row 4 (226..284): Per-Space Downloads Folder
    NSString* dlDesc = selected.downloads.length
      ? [selected.downloads stringByReplacingOccurrencesOfString:NSHomeDirectory() withString:@"~"]
      : @"Default Downloads folder";
    NSTextField* dlSub = nil;
    [self addActionRowToCard:idCard y:226
                       title:@"Downloads Folder"
                    subtitle:dlDesc
                 buttonTitle:@"Change…"
                 buttonWidth:88
                      action:@selector(settingsSpaceDownloadsClicked:)
                 subtitleOut:&dlSub];
    _spaceDownloadsSubtitle = dlSub;
    y += idCardH + 22;
  }

  // All Spaces Workspace Behavior Card
  y = [self addSectionCaptionTo:doc y:y text:@"All Spaces"];
  SlateSettingsCard* allCard = [self addCardTo:doc y:y height:kSettingsRowH * 3];

  _defaultSpacePopup = [self addPopupRowToCard:allCard
                                             y:0
                                         title:@"Default Space"
                                      subtitle:@"Workspace opened when Slate launches fresh"
                                    popupWidth:156
                                        action:@selector(settingsDefaultSpaceChanged:)];
  for (SlateSpace* sp in spaces) {
    [_defaultSpacePopup addItemWithTitle:sp.name ?: @"Space"];
    _defaultSpacePopup.lastItem.representedObject = sp.identifier;
    if ([sp.identifier isEqualToString:mgr.defaultSpaceId]) {
      [_defaultSpacePopup selectItem:_defaultSpacePopup.lastItem];
    }
  }
  [self addDividerToCard:allCard y:kSettingsRowH - 1];

  _switchShowSpaceSwitcher = [self addSwitchRowToCard:allCard y:kSettingsRowH
                                                title:@"Show Space Switcher in Sidebar"
                                             subtitle:@"Display Space icons along the bottom of the sidebar"
                                                   on:mgr.showSpaceSwitcher
                                               action:@selector(settingsShowSpaceSwitcherChanged:)];
  [self addDividerToCard:allCard y:kSettingsRowH * 2 - 1];

  _switchSpacesFollowAppearance = [self addSwitchRowToCard:allCard y:kSettingsRowH * 2
                                                     title:@"Spaces Follow Global Appearance"
                                                  subtitle:@"Use one shared tint across all Spaces instead of per-Space accents"
                                                        on:mgr.spacesFollowAppearance
                                                    action:@selector(settingsSpacesFollowAppearanceChanged:)];
  y += kSettingsRowH * 3 + 22;

  // Data & Removal Card
  if (selected) {
    y = [self addSectionCaptionTo:doc y:y text:@"Data"];
    CGFloat dataH = selected.isFirst ? kSettingsRowH : (kSettingsRowH * 2);
    SlateSettingsCard* dataCard = [self addCardTo:doc y:y height:dataH];
    [self addActionRowToCard:dataCard y:0
                       title:@"Clear Space Website Data"
                    subtitle:[mgr spaceHasIsolatedStore:selected]
                              ? @"Erase cookies, cache, and site storage for this Space"
                              : @"Erase cookies, cache, and site storage for the shared data group"
                 buttonTitle:@"Clear…"
                 buttonWidth:88
                      action:@selector(settingsClearSpaceDataClicked:)
                 subtitleOut:nil];
    if (!selected.isFirst) {
      [self addDividerToCard:dataCard y:kSettingsRowH - 1];
      SlateQuietButton* delBtn = [self addActionRowToCard:dataCard y:kSettingsRowH
                                                    title:[NSString stringWithFormat:@"Delete “%@”", selected.name ?: @"Space"]
                                                 subtitle:@"Close its tabs and remove this Space from Slate"
                                              buttonTitle:@"Delete…"
                                              buttonWidth:88
                                                   action:@selector(settingsDeleteSpaceClicked:)
                                              subtitleOut:nil];
      delBtn.destructive = YES;
      [delBtn syncStyle];
    }
    y += dataH + 16;
  }

  [self finishCanvas:doc scroll:scroll contentHeight:y];
}

- (void)settingsSpacePillClicked:(NSButton*)sender {
  if (!sender.identifier.length) return;
  _selectedSpaceId = [sender.identifier copy];
  [self renderCurrentPage];
}

- (void)settingsNewSpaceClicked:(id)sender {
  (void)sender;
  if (self.slateDelegate) [self.slateDelegate askNewSpace:nil];
}

- (void)settingsSwitchToSelectedSpace:(id)sender {
  (void)sender;
  if (self.slateDelegate && _selectedSpaceId.length) {
    [self.slateDelegate switchSpaceToId:_selectedSpaceId];
    [self renderCurrentPage];
  }
}

- (void)settingsSpaceNameCommitted:(NSTextField*)sender {
  NSString* trimmed = [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!trimmed.length || !_selectedSpaceId.length) return;
  [self.slateDelegate.spacesManager renameSpace:_selectedSpaceId toName:trimmed];
  [self.slateDelegate refreshSpacesUI];
}

- (void)settingsOpenSpaceIconPicker:(id)sender {
  if (!_selectedSpaceId.length) return;
  SlateSpacesManager* mgr = self.slateDelegate.spacesManager ?: [SlateSpacesManager sharedManager];
  SlateSpace* sp = [mgr spaceForIdentifier:_selectedSpaceId];
  NSView* anchor = [sender isKindOfClass:NSView.class] ? (NSView*)sender : self.contentView;
  if (!sp || !anchor) return;
  NSString* spaceId = [sp.identifier copy];
  SlateSpaceIconPicker* picker = [SlateSpaceIconPicker sharedPicker];
  __weak SlateSettingsPanel* weakSelf = self;
  picker.onPickEmoji = ^(NSString* emoji) {
    [mgr setSpaceEmoji:spaceId emoji:emoji];
    [weakSelf.slateDelegate refreshSpacesUI];
    [weakSelf renderCurrentPage];
  };
  picker.onPickSymbol = ^(NSString* sym) {
    [mgr setSpaceIcon:spaceId icon:sym];
    [weakSelf.slateDelegate refreshSpacesUI];
    [weakSelf renderCurrentPage];
  };
  picker.onPickImageData = ^(NSData* pngData) {
    [mgr setSpaceImageData:spaceId data:pngData];
    [weakSelf.slateDelegate refreshSpacesUI];
    [weakSelf renderCurrentPage];
  };
  picker.onClearIcon = ^{
    [mgr clearSpaceIcon:spaceId];
    [weakSelf.slateDelegate refreshSpacesUI];
    [weakSelf renderCurrentPage];
  };
  [picker showForSpace:sp relativeToView:anchor preferredEdge:NSRectEdgeMaxY];
}

- (void)settingsSpaceIconClicked:(NSButton*)sender {
  if (!sender.identifier.length || !_selectedSpaceId.length) return;
  [self.slateDelegate.spacesManager setSpaceIcon:_selectedSpaceId icon:sender.identifier];
  [self.slateDelegate refreshSpacesUI];
}

- (void)settingsSpaceSwatchClicked:(SlateThemeSwatchButton*)sender {
  if (!sender.accentKey.length || !_selectedSpaceId.length) return;
  SlateSpacesManager* mgr = self.slateDelegate.spacesManager;
  [mgr setSpaceAccent:_selectedSpaceId accentId:sender.accentKey hex:@"" hex2:@""];
  if ([_selectedSpaceId isEqualToString:mgr.currentSpaceId]) {
    [self.slateDelegate applyPlateChrome];
  }
  [self.slateDelegate refreshSpacesUI];
}

- (void)settingsSpaceDownloadsClicked:(id)sender {
  (void)sender;
  SlateSpace* sp = [self.slateDelegate.spacesManager spaceForIdentifier:_selectedSpaceId];
  if (!sp) return;
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseFiles = NO;
  panel.canChooseDirectories = YES;
  panel.canCreateDirectories = YES;
  panel.prompt = @"Use Folder";
  [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse resp) {
    if (resp == NSModalResponseOK && panel.URL.path.length) {
      [self.slateDelegate.spacesManager setSpaceDownloads:sp.identifier folder:panel.URL.path];
      if ([sp.identifier isEqualToString:self.slateDelegate.spacesManager.currentSpaceId]) {
        [SlateDownloadManager sharedManager].downloadsDirectory = panel.URL.path;
      }
      [self.slateDelegate refreshSpacesUI];
    }
  }];
}

- (void)settingsDefaultSpaceChanged:(NSPopUpButton*)sender {
  NSString* spaceId = sender.selectedItem.representedObject;
  if (![spaceId isKindOfClass:NSString.class] || !spaceId.length) return;
  self.slateDelegate.spacesManager.defaultSpaceId = spaceId;
  [self.slateDelegate.spacesManager saveSpaces];
}

- (void)settingsShowSpaceSwitcherChanged:(NSSwitch*)sender {
  self.slateDelegate.spacesManager.showSpaceSwitcher = (sender.state == NSControlStateValueOn);
  [self.slateDelegate.spacesManager saveSpaces];
  [self.slateDelegate refreshSpacesUI];
}

- (void)settingsSpacesFollowAppearanceChanged:(NSSwitch*)sender {
  self.slateDelegate.spacesManager.spacesFollowAppearance = (sender.state == NSControlStateValueOn);
  [self.slateDelegate.spacesManager saveSpaces];
  [self.slateDelegate applyPlateChrome];
  [self.slateDelegate refreshSpacesUI];
  [self renderCurrentPage];
}

- (void)settingsClearSpaceDataClicked:(id)sender {
  (void)sender;
  SlateSpace* sp = [self.slateDelegate.spacesManager spaceForIdentifier:_selectedSpaceId];
  if (!sp) return;
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Clear website data for “%@”?", sp.name ?: @"Space"];
  alert.informativeText = @"Cookies, cache, and site sign-ins for this workspace's data store will be removed.";
  NSButton* clearBtn = [alert addButtonWithTitle:@"Clear Data"];
  [clearBtn setHasDestructiveAction:YES];
  [alert addButtonWithTitle:@"Cancel"];
  [alert beginSheetModalForWindow:self completionHandler:^(NSModalResponse resp) {
    if (resp == NSAlertFirstButtonReturn) {
      [self.slateDelegate.spacesManager clearWebsiteDataForSpaceId:sp.identifier completion:nil];
    }
  }];
}

- (void)settingsDeleteSpaceClicked:(id)sender {
  (void)sender;
  if (!_selectedSpaceId.length || !self.slateDelegate) return;
  [self.slateDelegate deleteSpaceWithId:_selectedSpaceId];
}

#pragma mark - Downloads Page

- (void)renderDownloadsPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Downloads" subtitle:@"Where Slate saves downloaded files."];

  y = [self addSectionCaptionTo:doc y:y text:@"Destination"];
  SlateSettingsCard* card = [self addCardTo:doc y:y height:kSettingsRowH];
  NSTextField* pathSub = nil;
  [self addActionRowToCard:card y:0
                     title:@"Download Folder"
                  subtitle:@"~/Downloads"
               buttonTitle:@"Change…"
               buttonWidth:88
                    action:@selector(changeDownloadFolder:)
               subtitleOut:&pathSub];
  _downloadPathLabel = pathSub;

  [self finishCanvas:doc scroll:scroll contentHeight:y + kSettingsRowH];
}

- (void)changeDownloadFolder:(id)sender {
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseFiles = NO;
  panel.canChooseDirectories = YES;
  panel.allowsMultipleSelection = NO;
  panel.canCreateDirectories = YES;
  panel.prompt = @"Select";
  [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
    if (result == NSModalResponseOK && panel.URL.path.length) {
      [SlateDownloadManager sharedManager].downloadsDirectory = panel.URL.path;
      [self updateFromDelegate];
    }
  }];
}

#pragma mark - Passwords Page

- (void)renderPasswordsPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Passwords" subtitle:@"Encrypted locally in your macOS Keychain."];

  y = [self addSectionCaptionTo:doc y:y text:@"Vault"];
  SlateSettingsCard* card = [self addCardTo:doc y:y height:kSettingsRowH * 2];
  [self addActionRowToCard:card y:0
                     title:@"Saved Passwords"
                  subtitle:@"View, edit, and generate strong passwords"
               buttonTitle:@"Open Vault"
               buttonWidth:96
                    action:@selector(openPasswordsClicked:)
               subtitleOut:nil];
  [self addDividerToCard:card y:kSettingsRowH - 1];
  [self addActionRowToCard:card y:kSettingsRowH
                     title:@"Import Browser Data"
                  subtitle:@"Import logins, bookmarks, and history from other browsers"
               buttonTitle:@"Import…"
               buttonWidth:88
                    action:@selector(importDataClicked:)
               subtitleOut:nil];

  y += kSettingsRowH * 2 + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Autofill"];
  SlateSettingsCard* servicesCard = [self addCardTo:doc y:y height:228];
  NSView* services = [SlatePasswordServices.shared settingsView];
  services.frame = NSMakeRect(10, 6, NSWidth(servicesCard.bounds) - 20, 216);
  services.autoresizingMask = NSViewWidthSizable;
  [servicesCard addSubview:services];

  [self finishCanvas:doc scroll:scroll contentHeight:y + 228];
}

- (void)openPasswordsClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate showPasswordsPanel:sender];
}
- (void)importDataClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate showImportBrowserData:sender];
}

#pragma mark - Privacy Page

- (void)renderPrivacyPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Privacy" subtitle:@"Content blocking, tracking defense, and private network routing."];

  // Protection Card
  y = [self addSectionCaptionTo:doc y:y text:@"Protection"];
  SlateSettingsCard* shieldCard = [self addCardTo:doc y:y height:kSettingsRowH * 6];
  _switchShields = [self addSwitchRowToCard:shieldCard y:0
                                      title:@"Ad & Tracker Blocker"
                                   subtitle:@"Native WebKit filter (EasyList, EasyPrivacy, and Slate rules)"
                                         on:slate::WebKitShields::Shared().IsEnabled()
                                     action:@selector(toggleShieldsClicked:)];
  [self addDividerToCard:shieldCard y:kSettingsRowH - 1];
  [self addSwitchRowToCard:shieldCard y:kSettingsRowH
                     title:@"Always Block Ads in Incognito"
                  subtitle:@"Keep native ad blocking on in Private tabs even when off in normal tabs"
                        on:slate::WebKitShields::Shared().IsAlwaysBlockInIncognito()
                    action:@selector(toggleAlwaysIncognitoAdsClicked:)];
  [self addDividerToCard:shieldCard y:kSettingsRowH * 2 - 1];
  _switchStrictPrivacy = [self addSwitchRowToCard:shieldCard y:kSettingsRowH * 2
                                            title:@"Strict Tracking Protection"
                                         subtitle:@"Strip URL tracking parameters and send GPC & Do Not Track"
                                               on:[SlatePrivacySecurity strictTrackingProtectionEnabled]
                                           action:@selector(toggleStrictPrivacyClicked:)];
  [self addDividerToCard:shieldCard y:kSettingsRowH * 3 - 1];
  _switchHttpsOnly = [self addSwitchRowToCard:shieldCard y:kSettingsRowH * 3
                                        title:@"HTTPS-Only Mode"
                                     subtitle:@"Upgrade insecure http:// requests to https:// automatically"
                                           on:[SlatePrivacySecurity httpsOnlyEnabled]
                                       action:@selector(toggleHttpsOnlyClicked:)];
  [self addDividerToCard:shieldCard y:kSettingsRowH * 4 - 1];
  _switchWebRTCBlock = [self addSwitchRowToCard:shieldCard y:kSettingsRowH * 4
                                          title:@"Block WebRTC IP Leaks in Incognito"
                                       subtitle:@"Disable RTCPeerConnection in Private tabs"
                                             on:[SlatePrivacySecurity blockWebRTCInIncognito]
                                         action:@selector(toggleWebRTCBlockClicked:)];
  [self addDividerToCard:shieldCard y:kSettingsRowH * 5 - 1];
  _switchBlockPopups = [self addSwitchRowToCard:shieldCard y:kSettingsRowH * 5
                                          title:@"Block Unsolicited Pop-ups"
                                       subtitle:@"Allow user-triggered pop-ups and per-site exceptions while blocking automatic pop-ups"
                                             on:[SlatePrivacySecurity blockPopupsEnabled]
                                         action:@selector(toggleBlockPopupsClicked:)];

  // Allowed Pop-up Sites Card
  NSArray<NSString*>* popupSites = [SlatePrivacySecurity allowedPopupHosts];
  y += kSettingsRowH * 6 + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Allowed Pop-up Sites"];
  const CGFloat popupCardH = popupSites.count == 0
      ? 50.0
      : (CGFloat)(popupSites.count * 48.0 + (popupSites.count > 1 ? 48.0 : 0.0));
  SlateSettingsCard* popupCard = [self addCardTo:doc y:y height:popupCardH];
  CGFloat cw = NSWidth(popupCard.bounds);
  if (popupSites.count == 0) {
    NSTextField* emptyPop = [NSTextField labelWithString:@"No sites allowed — click the omnibox badge or Site Card to allow pop-ups on a site."];
    emptyPop.font = [NSFont systemFontOfSize:12];
    emptyPop.textColor = NSColor.secondaryLabelColor;
    emptyPop.lineBreakMode = NSLineBreakByTruncatingTail;
    emptyPop.frame = NSMakeRect(16, 17, cw - 32, 16);
    emptyPop.autoresizingMask = NSViewWidthSizable;
    [popupCard addSubview:emptyPop];
  } else {
    CGFloat ry = 0;
    for (NSUInteger i = 0; i < popupSites.count; ++i) {
      NSString* host = popupSites[i];
      NSTextField* label = [NSTextField labelWithString:host];
      label.font = [NSFont systemFontOfSize:12.5];
      label.frame = NSMakeRect(16, ry + 16, cw - 110, 16);
      label.lineBreakMode = NSLineBreakByTruncatingMiddle;
      label.autoresizingMask = NSViewWidthSizable;
      [popupCard addSubview:label];

      SlateQuietButton* remove = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - 72, ry + 10, 72, 28)
                                                                   title:@"Remove"
                                                                  target:self
                                                                  action:@selector(removeAllowedPopupSiteClicked:)
                                                                 primary:NO];
      remove.identifier = host;
      remove.autoresizingMask = NSViewMinXMargin;
      [popupCard addSubview:remove];
      if (i + 1 < popupSites.count || popupSites.count > 1) {
        [self addDividerToCard:popupCard y:ry + 47];
      }
      ry += 48;
    }
    if (popupSites.count > 1) {
      NSTextField* countLbl = [NSTextField labelWithString:[NSString stringWithFormat:@"%lu sites allowed to open pop-up windows", (unsigned long)popupSites.count]];
      countLbl.font = [NSFont systemFontOfSize:12];
      countLbl.textColor = NSColor.secondaryLabelColor;
      countLbl.frame = NSMakeRect(16, ry + 16, cw - 126, 16);
      countLbl.autoresizingMask = NSViewWidthSizable;
      [popupCard addSubview:countLbl];

      SlateQuietButton* clearAll = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - 84, ry + 10, 84, 28)
                                                                     title:@"Clear All"
                                                                    target:self
                                                                    action:@selector(clearAllowedPopupSitesClicked:)
                                                                   primary:NO];
      clearAll.autoresizingMask = NSViewMinXMargin;
      [popupCard addSubview:clearAll];
    }
  }

  // Incognito VPN / Proxy Tunnel Card
  y += popupCardH + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Incognito Tunnel"];
  SlateSettingsCard* vpnCard = [self addCardTo:doc y:y height:242];
  cw = NSWidth(vpnCard.bounds);

  NSTextField* vpnTitle = [NSTextField labelWithString:@"VPN / Proxy Routing"];
  vpnTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  vpnTitle.frame = NSMakeRect(16, 14, cw - 32, 17);
  vpnTitle.autoresizingMask = NSViewWidthSizable;
  [vpnCard addSubview:vpnTitle];

  NSTextField* vpnSub = [NSTextField labelWithString:@"Route Private tabs through Tor or a SOCKS5 / HTTP proxy"];
  vpnSub.font = [NSFont systemFontOfSize:11.5];
  vpnSub.textColor = NSColor.secondaryLabelColor;
  vpnSub.frame = NSMakeRect(16, 33, cw - 32, 15);
  vpnSub.autoresizingMask = NSViewWidthSizable;
  [vpnCard addSubview:vpnSub];

  NSPopUpButton* modePop = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(16, 58, cw - 32, 24) pullsDown:NO];
  modePop.controlSize = NSControlSizeSmall;
  modePop.font = [NSFont systemFontOfSize:12];
  modePop.autoresizingMask = NSViewWidthSizable;
  [modePop addItemsWithTitles:@[
    @"Off (Direct)",
    @"Tor Local Tunnel (SOCKS5 127.0.0.1:9050)",
    @"Custom SOCKS5 VPN / Proxy",
    @"Custom HTTP CONNECT Proxy"
  ]];
  [modePop selectItemAtIndex:(NSInteger)[SlatePrivacySecurity incognitoProxyMode]];
  modePop.target = self;
  modePop.action = @selector(vpnModeChanged:);
  self.vpnModePopup = modePop;
  [vpnCard addSubview:modePop];

  self.vpnHostField = [[NSTextField alloc] initWithFrame:NSMakeRect(16, 92, cw - 134, 24)];
  self.vpnHostField.controlSize = NSControlSizeSmall;
  self.vpnHostField.font = [NSFont systemFontOfSize:12];
  self.vpnHostField.placeholderString = @"Host (e.g. 10.64.0.1)";
  self.vpnHostField.stringValue = [SlatePrivacySecurity incognitoProxyHost];
  self.vpnHostField.autoresizingMask = NSViewWidthSizable;
  [vpnCard addSubview:self.vpnHostField];

  self.vpnPortField = [[NSTextField alloc] initWithFrame:NSMakeRect(cw - 110, 92, 94, 24)];
  self.vpnPortField.controlSize = NSControlSizeSmall;
  self.vpnPortField.font = [NSFont systemFontOfSize:12];
  self.vpnPortField.placeholderString = @"Port";
  NSInteger portVal = [SlatePrivacySecurity incognitoProxyPort];
  self.vpnPortField.stringValue = portVal > 0 ? [NSString stringWithFormat:@"%ld", (long)portVal] : @"";
  self.vpnPortField.autoresizingMask = NSViewMinXMargin;
  [vpnCard addSubview:self.vpnPortField];

  CGFloat half = floor((cw - 40) / 2.0);
  self.vpnUserField = [[NSTextField alloc] initWithFrame:NSMakeRect(16, 124, half, 24)];
  self.vpnUserField.controlSize = NSControlSizeSmall;
  self.vpnUserField.font = [NSFont systemFontOfSize:12];
  self.vpnUserField.placeholderString = @"Username (optional)";
  self.vpnUserField.stringValue = [SlatePrivacySecurity incognitoProxyUsername];
  self.vpnUserField.autoresizingMask = NSViewWidthSizable | NSViewMaxXMargin;
  [vpnCard addSubview:self.vpnUserField];

  self.vpnPassField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(24 + half, 124, cw - 40 - half, 24)];
  self.vpnPassField.controlSize = NSControlSizeSmall;
  self.vpnPassField.font = [NSFont systemFontOfSize:12];
  self.vpnPassField.placeholderString = @"Password (Keychain)";
  self.vpnPassField.stringValue = [SlatePrivacySecurity incognitoProxyPassword];
  self.vpnPassField.autoresizingMask = NSViewWidthSizable | NSViewMinXMargin;
  [vpnCard addSubview:self.vpnPassField];

  self.vpnFailClosedCheck = [NSButton checkboxWithTitle:@"Kill Switch: block Incognito if tunnel is unreachable" target:nil action:nil];
  self.vpnFailClosedCheck.controlSize = NSControlSizeSmall;
  self.vpnFailClosedCheck.state = [SlatePrivacySecurity incognitoProxyFailClosed] ? NSControlStateValueOn : NSControlStateValueOff;
  self.vpnFailClosedCheck.font = [NSFont systemFontOfSize:12];
  self.vpnFailClosedCheck.frame = NSMakeRect(16, 158, cw - 32, 18);
  self.vpnFailClosedCheck.autoresizingMask = NSViewWidthSizable;
  [vpnCard addSubview:self.vpnFailClosedCheck];

  SlateQuietButton* saveVpn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(16, 190, 88, 28)
                                                                title:@"Save"
                                                               target:self
                                                               action:@selector(saveVpnClicked:)
                                                              primary:YES];
  [vpnCard addSubview:saveVpn];

  SlateQuietButton* testVpn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(112, 190, 96, 28)
                                                                title:@"Test Tunnel"
                                                               target:self
                                                               action:@selector(testVpnClicked:)
                                                              primary:NO];
  [vpnCard addSubview:testVpn];

  BOOL tunnelOn = [SlatePrivacySecurity isIncognitoTunnelActive];
  self.vpnStatusDot = [[NSView alloc] initWithFrame:NSMakeRect(222, 201, 6, 6)];
  self.vpnStatusDot.wantsLayer = YES;
  self.vpnStatusDot.layer.cornerRadius = 3;
  self.vpnStatusDot.layer.backgroundColor = (tunnelOn ? NSColor.systemGreenColor : NSColor.tertiaryLabelColor).CGColor;
  [vpnCard addSubview:self.vpnStatusDot];

  self.vpnStatusLabel = [NSTextField labelWithString:tunnelOn ? @"Active on new Incognito tabs" : @"Tunnel off"];
  self.vpnStatusLabel.font = [NSFont systemFontOfSize:11.5];
  self.vpnStatusLabel.textColor = NSColor.secondaryLabelColor;
  self.vpnStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  self.vpnStatusLabel.frame = NSMakeRect(234, 196, MAX(100, cw - 250), 16);
  self.vpnStatusLabel.autoresizingMask = NSViewWidthSizable;
  [vpnCard addSubview:self.vpnStatusLabel];
  [self updateVpnFieldStates];

  // Allowed Sites Card
  auto sites = slate::WebKitShields::Shared().DisabledSites();
  std::sort(sites.begin(), sites.end());
  y += 242 + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Allowed Sites"];
  CGFloat sitesH = sites.empty() ? 50.0 : (CGFloat)(sites.size() * 48.0);
  SlateSettingsCard* sitesCard = [self addCardTo:doc y:y height:sitesH];
  cw = NSWidth(sitesCard.bounds);
  if (sites.empty()) {
    NSTextField* empty = [NSTextField labelWithString:@"No exceptions — all sites are protected."];
    empty.font = [NSFont systemFontOfSize:12];
    empty.textColor = NSColor.secondaryLabelColor;
    empty.frame = NSMakeRect(16, 17, cw - 32, 16);
    empty.autoresizingMask = NSViewWidthSizable;
    [sitesCard addSubview:empty];
  } else {
    CGFloat ry = 0;
    for (size_t i = 0; i < sites.size(); ++i) {
      NSString* name = [NSString stringWithUTF8String:sites[i].c_str()];
      NSTextField* label = [NSTextField labelWithString:name];
      label.font = [NSFont systemFontOfSize:12.5];
      label.frame = NSMakeRect(16, ry + 16, cw - 110, 16);
      label.lineBreakMode = NSLineBreakByTruncatingMiddle;
      label.autoresizingMask = NSViewWidthSizable;
      [sitesCard addSubview:label];

      SlateQuietButton* remove = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - 72, ry + 10, 72, 28)
                                                                   title:@"Remove"
                                                                  target:self
                                                                  action:@selector(removeAllowedSiteClicked:)
                                                                 primary:NO];
      remove.identifier = name;
      remove.autoresizingMask = NSViewMinXMargin;
      [sitesCard addSubview:remove];
      if (i + 1 < sites.size()) [self addDividerToCard:sitesCard y:ry + 47];
      ry += 48;
    }
  }

  [self finishCanvas:doc scroll:scroll contentHeight:y + sitesH];
}

- (void)updateVpnFieldStates {
  SlateProxyMode mode = (SlateProxyMode)self.vpnModePopup.indexOfSelectedItem;
  BOOL custom = (mode == SlateProxyModeSOCKS5 || mode == SlateProxyModeHTTP);
  self.vpnHostField.enabled = custom;
  self.vpnPortField.enabled = custom;
  self.vpnUserField.enabled = custom;
  self.vpnPassField.enabled = custom;
  self.vpnFailClosedCheck.enabled = (mode != SlateProxyModeOff);
  if (mode == SlateProxyModeTor) {
    self.vpnHostField.stringValue = @"127.0.0.1";
    self.vpnPortField.stringValue = @"9050";
  }
}

- (void)vpnModeChanged:(id)sender {
  (void)sender;
  [self updateVpnFieldStates];
}

- (void)saveVpnClicked:(id)sender {
  (void)sender;
  SlateProxyMode mode = (SlateProxyMode)self.vpnModePopup.indexOfSelectedItem;
  [SlatePrivacySecurity setIncognitoProxyMode:mode];
  if (mode == SlateProxyModeSOCKS5 || mode == SlateProxyModeHTTP) {
    [SlatePrivacySecurity setIncognitoProxyHost:self.vpnHostField.stringValue];
    [SlatePrivacySecurity setIncognitoProxyPort:self.vpnPortField.integerValue];
    [SlatePrivacySecurity setIncognitoProxyUsername:self.vpnUserField.stringValue];
    [SlatePrivacySecurity setIncognitoProxyPassword:self.vpnPassField.stringValue];
  } else if (mode == SlateProxyModeOff) {
    [SlatePrivacySecurity setIncognitoProxyPassword:@""];
  }
  [SlatePrivacySecurity setIncognitoProxyFailClosed:(self.vpnFailClosedCheck.state == NSControlStateValueOn)];
  BOOL active = [SlatePrivacySecurity isIncognitoTunnelActive];
  self.vpnStatusLabel.stringValue = active ? @"Saved — active on new Incognito tabs" : (mode == SlateProxyModeOff ? @"Tunnel off" : @"Enter a valid host and port");
  self.vpnStatusDot.layer.backgroundColor = (active ? NSColor.labelColor : NSColor.tertiaryLabelColor).CGColor;
}

- (void)testVpnClicked:(id)sender {
  [self saveVpnClicked:sender];
  self.vpnStatusLabel.stringValue = @"Testing tunnel…";
  __weak SlateSettingsPanel* weakSelf = self;
  [SlatePrivacySecurity testIncognitoTunnelWithCompletion:^(BOOL reachable, NSString* message) {
    SlateSettingsPanel* strongSelf = weakSelf;
    if (!strongSelf || !strongSelf.vpnStatusLabel) return;
    strongSelf.vpnStatusLabel.stringValue = message;
    strongSelf.vpnStatusDot.layer.backgroundColor = (reachable ? NSColor.labelColor : NSColor.tertiaryLabelColor).CGColor;
  }];
}

- (void)toggleStrictPrivacyClicked:(NSSwitch*)sender {
  [SlatePrivacySecurity setStrictTrackingProtectionEnabled:(sender.state == NSControlStateValueOn)];
}
- (void)toggleHttpsOnlyClicked:(NSSwitch*)sender {
  [SlatePrivacySecurity setHttpsOnlyEnabled:(sender.state == NSControlStateValueOn)];
}
- (void)toggleWebRTCBlockClicked:(NSSwitch*)sender {
  [SlatePrivacySecurity setBlockWebRTCInIncognito:(sender.state == NSControlStateValueOn)];
}
- (void)toggleBlockPopupsClicked:(NSSwitch*)sender {
  [SlatePrivacySecurity setBlockPopupsEnabled:(sender.state == NSControlStateValueOn)];
  if ([self.slateDelegate respondsToSelector:@selector(popupPermissionDidChangeForHost:)]) {
    [self.slateDelegate popupPermissionDidChangeForHost:nil];
  }
}
- (void)removeAllowedPopupSiteClicked:(NSButton*)sender {
  NSString* host = sender.identifier;
  if (host.length) {
    [SlatePrivacySecurity setPopupsAllowed:NO forHost:host];
    if ([self.slateDelegate respondsToSelector:@selector(popupPermissionDidChangeForHost:)]) {
      [self.slateDelegate popupPermissionDidChangeForHost:host];
    }
  }
  [self renderCurrentPage];
}
- (void)clearAllowedPopupSitesClicked:(id)sender {
  (void)sender;
  [SlatePrivacySecurity clearAllowedPopupHosts];
  if ([self.slateDelegate respondsToSelector:@selector(popupPermissionDidChangeForHost:)]) {
    [self.slateDelegate popupPermissionDidChangeForHost:nil];
  }
  [self renderCurrentPage];
}
- (void)removeAllowedSiteClicked:(NSButton*)sender {
  [self.slateDelegate resumeAdBlockSite:sender.identifier];
  [self renderCurrentPage];
}
- (void)toggleShieldsClicked:(id)sender {
  if (self.slateDelegate) [self.slateDelegate toggleShields:sender];
}
- (void)toggleAlwaysIncognitoAdsClicked:(NSSwitch*)sender {
  slate::WebKitShields::Shared().SetAlwaysBlockInIncognito(sender.state == NSControlStateValueOn);
}

#pragma mark - Extensions Page

- (void)extensionsDidChange:(NSNotification*)note {
  (void)note;
  if ([_currentPage isEqualToString:@"extensions"] && self.isVisible) {
    [self renderCurrentPage];
  }
}

- (void)renderExtensionsPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"Extensions" subtitle:@"Run Chrome WebExtensions natively on macOS WebKit."];

  if (![SlateExtensionsManager isSupported]) {
    SlateSettingsCard* unavail = [self addCardTo:doc y:y height:64];
    NSTextField* msg = [NSTextField wrappingLabelWithString:@"Native WebExtensions require macOS 15.4 or later."];
    msg.font = [NSFont systemFontOfSize:12.5];
    msg.textColor = NSColor.secondaryLabelColor;
    msg.frame = NSMakeRect(16, 22, NSWidth(unavail.bounds) - 32, 20);
    msg.autoresizingMask = NSViewWidthSizable;
    [unavail addSubview:msg];
    [self finishCanvas:doc scroll:scroll contentHeight:y + 64];
    return;
  }

  // Master Extensions On/Off Card
  BOOL extGlobalOn = [SlateExtensionsManager sharedManager].globalEnabled;
  y = [self addSectionCaptionTo:doc y:y text:@"Extensions"];
  SlateSettingsCard* masterCard = [self addCardTo:doc y:y height:kSettingsRowH];
  [self addSwitchRowToCard:masterCard y:0
                     title:@"Enable Chrome Extensions"
                  subtitle:@"Turn all installed extensions on or off (managed only in Settings)"
                        on:extGlobalOn
                    action:@selector(toggleExtensionsMaster:)];

  y += kSettingsRowH + 22;
  // Chrome Web Store Card
  y = [self addSectionCaptionTo:doc y:y text:@"Chrome Web Store"];
  SlateSettingsCard* storeCard = [self addCardTo:doc y:y height:120];
  CGFloat cw = NSWidth(storeCard.bounds);

  NSTextField* storeField = [[NSTextField alloc] initWithFrame:NSMakeRect(16, 15, cw - 124, 26)];
  storeField.controlSize = NSControlSizeSmall;
  storeField.font = [NSFont systemFontOfSize:12];
  storeField.placeholderString = @"Paste Chrome Web Store URL or 32-char extension ID…";
  storeField.autoresizingMask = NSViewWidthSizable;
  self.storeInstallField = storeField;
  [storeCard addSubview:storeField];

  SlateQuietButton* storeInstallBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - 84, 14, 84, 28)
                                                                        title:@"Install"
                                                                       target:self
                                                                       action:@selector(installFromStoreFieldClicked:)
                                                                      primary:YES];
  storeInstallBtn.autoresizingMask = NSViewMinXMargin;
  [storeCard addSubview:storeInstallBtn];

  NSTextField* storeStatus = [NSTextField labelWithString:@"Or browse chromewebstore.google.com and click “Add to Slate” on any extension."];
  storeStatus.font = [NSFont systemFontOfSize:11];
  storeStatus.textColor = NSColor.secondaryLabelColor;
  storeStatus.lineBreakMode = NSLineBreakByTruncatingTail;
  storeStatus.frame = NSMakeRect(16, 48, cw - 32, 15);
  storeStatus.autoresizingMask = NSViewWidthSizable;
  self.storeInstallStatus = storeStatus;
  [storeCard addSubview:storeStatus];

  [self addDividerToCard:storeCard y:71];

  const CGFloat bGap = 8.0;
  const CGFloat rowAvail = MAX(360.0, cw - 32.0);
  const CGFloat b1W = floor((rowAvail - bGap * 2.0) * 0.38);
  const CGFloat b2W = floor((rowAvail - bGap * 2.0) * 0.32);
  const CGFloat b3W = MAX(96.0, rowAvail - b1W - b2W - bGap * 2.0);

  SlateQuietButton* browseStoreBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(16, 82, b1W, 28)
                                                                       title:@"Chrome Web Store"
                                                                      target:self
                                                                      action:@selector(openChromeWebStoreClicked:)
                                                                     primary:NO];
  [storeCard addSubview:browseStoreBtn];

  SlateQuietButton* crxBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(16 + b1W + bGap, 82, b2W, 28)
                                                               title:@"Install .crx / .zip…"
                                                              target:self
                                                              action:@selector(installExtensionArchiveClicked:)
                                                             primary:NO];
  [storeCard addSubview:crxBtn];

  SlateQuietButton* unpackedBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(16 + b1W + bGap + b2W + bGap, 82, b3W, 28)
                                                                    title:@"Load Unpacked…"
                                                                   target:self
                                                                   action:@selector(loadUnpackedExtensionClicked:)
                                                                  primary:NO];
  [storeCard addSubview:unpackedBtn];

  // Installed Extensions Card
  y += 120 + 22;
  NSArray<SlateExtensionRecord*>* list = [SlateExtensionsManager sharedManager].extensions;
  y = [self addSectionCaptionTo:doc y:y text:[NSString stringWithFormat:@"Installed (%lu)", (unsigned long)list.count]];

  if (list.count == 0) {
    SlateSettingsCard* emptyCard = [self addCardTo:doc y:y height:68];
    NSTextField* empty = [NSTextField wrappingLabelWithString:@"No extensions installed yet. Choose a Chrome .crx / .zip package or an unpacked extension folder containing manifest.json."];
    empty.font = [NSFont systemFontOfSize:12];
    empty.textColor = NSColor.secondaryLabelColor;
    empty.frame = NSMakeRect(16, 18, NSWidth(emptyCard.bounds) - 32, 34);
    empty.autoresizingMask = NSViewWidthSizable;
    [emptyCard addSubview:empty];
    [self finishCanvas:doc scroll:scroll contentHeight:y + 68];
    return;
  }

  const CGFloat rowH = 88.0;
  SlateSettingsCard* listCard = [self addCardTo:doc y:y height:list.count * rowH];
  cw = NSWidth(listCard.bounds);
  CGFloat ry = 0;
  for (NSUInteger i = 0; i < list.count; ++i) {
    SlateExtensionRecord* rec = list[i];

    NSImageView* iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(16, ry + 15, 28, 28)];
    iconView.image = rec.icon ?: [NSImage imageWithSystemSymbolName:@"puzzlepiece.extension" accessibilityDescription:nil];
    iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
    [listCard addSubview:iconView];

    NSString* headerStr = rec.version.length ? [NSString stringWithFormat:@"%@  %@", rec.name ?: @"Extension", rec.version] : (rec.name ?: @"Extension");
    NSTextField* nameField = [NSTextField labelWithString:headerStr];
    nameField.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    nameField.textColor = NSColor.labelColor;
    nameField.lineBreakMode = NSLineBreakByTruncatingTail;
    nameField.frame = NSMakeRect(54, ry + 12, cw - 118, 17);
    nameField.autoresizingMask = NSViewWidthSizable;
    [listCard addSubview:nameField];

    NSString* descStr = rec.loadError.length ? rec.loadError : (rec.summary.length ? rec.summary : @"Chrome WebExtension");
    NSTextField* descField = [NSTextField labelWithString:descStr];
    descField.font = [NSFont systemFontOfSize:11.5];
    descField.textColor = NSColor.secondaryLabelColor;
    descField.lineBreakMode = NSLineBreakByTruncatingTail;
    descField.frame = NSMakeRect(54, ry + 31, cw - 118, 15);
    descField.autoresizingMask = NSViewWidthSizable;
    [listCard addSubview:descField];

    NSSwitch* sw = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    sw.controlSize = NSControlSizeSmall;
    [sw sizeToFit];
    NSSize swSz = sw.frame.size;
    sw.frame = NSMakeRect(cw - 16 - swSz.width, ry + 17, swSz.width, swSz.height);
    sw.state = rec.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    sw.identifier = rec.identifier;
    sw.target = self;
    sw.action = @selector(toggleExtensionEnabled:);
    sw.autoresizingMask = NSViewMinXMargin;
    [listCard addSubview:sw];

    NSButton* privCheck = [NSButton checkboxWithTitle:@"Allow in Incognito" target:self action:@selector(toggleExtensionPrivate:)];
    privCheck.controlSize = NSControlSizeSmall;
    privCheck.font = [NSFont systemFontOfSize:11.5];
    privCheck.state = rec.allowInPrivate ? NSControlStateValueOn : NSControlStateValueOff;
    privCheck.identifier = rec.identifier;
    privCheck.frame = NSMakeRect(54, ry + 56, 148, 18);
    [listCard addSubview:privCheck];

    // Right-to-left stack for action buttons so any combination aligns with exact 6pt spacing and zero overlap.
    __block CGFloat rightEdge = cw - 16.0;
    const CGFloat actY = ry + 53.0;
    const CGFloat actH = 24.0;

    auto placeRightBtn = ^(NSString* label, CGFloat bw, SEL act, BOOL isDestructive) {
      rightEdge -= bw;
      SlateQuietButton* btn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(rightEdge, actY, bw, actH)
                                                                title:label
                                                               target:self
                                                               action:act
                                                              primary:NO];
      btn.identifier = rec.identifier;
      btn.autoresizingMask = NSViewMinXMargin;
      if (isDestructive) { btn.destructive = YES; [btn syncStyle]; }
      [listCard addSubview:btn];
      rightEdge -= 6.0;
    };

    placeRightBtn(@"Remove", 64, @selector(removeExtensionClicked:), YES);
    if (rec.hasOptionsPage && rec.enabled) {
      placeRightBtn(@"Options", 64, @selector(openExtensionOptions:), NO);
    }
    if (rec.sidePanelPath.length && rec.enabled && extGlobalOn) {
      placeRightBtn(@"Side Panel", 78, @selector(openExtensionSidePanel:), NO);
    }
    if (rec.enabled && extGlobalOn) {
      placeRightBtn(@"Open", 56, @selector(openExtensionPopupClicked:), NO);
    }

    if (i + 1 < list.count) [self addDividerToCard:listCard y:ry + rowH - 1];
    ry += rowH;
  }

  [self finishCanvas:doc scroll:scroll contentHeight:y + list.count * rowH];
}

- (void)showExtensionInstallError:(NSError*)error {
  if (!error) return;
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = @"Could not install extension";
  alert.informativeText = error.localizedDescription ?: @"Invalid Chrome extension package.";
  [alert addButtonWithTitle:@"OK"];
  [alert beginSheetModalForWindow:self completionHandler:nil];
}

- (void)installFromStoreFieldClicked:(id)sender {
  (void)sender;
  NSString* input = self.storeInstallField.stringValue ?: @"";
  NSString* storeId = [SlateExtensionsManager chromeStoreExtensionIdFromInput:input];
  if (!storeId.length) {
    self.storeInstallStatus.stringValue = @"Enter a valid Chrome Web Store URL or 32-character extension ID.";
    return;
  }
  self.storeInstallStatus.stringValue = @"Downloading from Chrome Web Store…";
  __weak SlateSettingsPanel* weakSelf = self;
  [[SlateExtensionsManager sharedManager] installFromChromeWebStoreId:storeId completion:^(SlateExtensionRecord* rec, NSError* err) {
    SlateSettingsPanel* strongSelf = weakSelf;
    if (!strongSelf) return;
    if (err || !rec) {
      strongSelf.storeInstallStatus.stringValue = err.localizedDescription ?: @"Could not install extension.";
    } else {
      strongSelf.storeInstallField.stringValue = @"";
      strongSelf.storeInstallStatus.stringValue = [NSString stringWithFormat:@"Installed %@", rec.name ?: @"extension"];
      [strongSelf renderCurrentPage];
    }
  }];
}

- (void)openChromeWebStoreClicked:(id)sender {
  (void)sender;
  id<SlateExtensionHostDelegate> host = [SlateExtensionsManager sharedManager].hostDelegate;
  if (host) {
    [host extensionHostOpenURL:[NSURL URLWithString:@"https://chromewebstore.google.com/"] incognito:NO activate:YES];
    [self.slateDelegate.window makeKeyAndOrderFront:nil];
  }
}

- (void)installExtensionArchiveClicked:(id)sender {
  (void)sender;
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseFiles = YES;
  panel.canChooseDirectories = NO;
  panel.allowsMultipleSelection = NO;
  panel.prompt = @"Install";
  if (@available(macOS 11.0, *)) {
    UTType* crxType = [UTType typeWithFilenameExtension:@"crx"];
    NSMutableArray<UTType*>* types = [NSMutableArray arrayWithObject:UTTypeZIP];
    if (crxType) [types addObject:crxType];
    panel.allowedContentTypes = types;
  }
  [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
    if (result != NSModalResponseOK || !panel.URL) return;
    [[SlateExtensionsManager sharedManager] installFromArchiveURL:panel.URL completion:^(SlateExtensionRecord* rec, NSError* err) {
      (void)rec;
      if (err) [self showExtensionInstallError:err];
      else [self renderCurrentPage];
    }];
  }];
}

- (void)loadUnpackedExtensionClicked:(id)sender {
  (void)sender;
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  panel.canChooseFiles = NO;
  panel.canChooseDirectories = YES;
  panel.allowsMultipleSelection = NO;
  panel.prompt = @"Load";
  [panel beginSheetModalForWindow:self completionHandler:^(NSModalResponse result) {
    if (result != NSModalResponseOK || !panel.URL) return;
    [[SlateExtensionsManager sharedManager] installFromUnpackedDirectory:panel.URL completion:^(SlateExtensionRecord* rec, NSError* err) {
      (void)rec;
      if (err) [self showExtensionInstallError:err];
      else [self renderCurrentPage];
    }];
  }];
}

- (void)toggleExtensionsMaster:(NSSwitch*)sender {
  [SlateExtensionsManager sharedManager].globalEnabled = (sender.state == NSControlStateValueOn);
  [self renderCurrentPage];
}

- (void)openExtensionPopupClicked:(NSButton*)sender {
  if (!sender.identifier.length) return;
  [[SlateExtensionsManager sharedManager] performActionForExtensionId:sender.identifier anchorView:sender];
}

- (void)toggleExtensionEnabled:(NSSwitch*)sender {
  if (!sender.identifier.length) return;
  [[SlateExtensionsManager sharedManager] setExtensionId:sender.identifier enabled:(sender.state == NSControlStateValueOn)];
}

- (void)toggleExtensionPrivate:(NSButton*)sender {
  if (!sender.identifier.length) return;
  [[SlateExtensionsManager sharedManager] setExtensionId:sender.identifier allowInPrivate:(sender.state == NSControlStateValueOn)];
}

- (void)openExtensionOptions:(NSButton*)sender {
  if (!sender.identifier.length) return;
  [[SlateExtensionsManager sharedManager] openOptionsPageForExtensionId:sender.identifier];
}

- (void)openExtensionSidePanel:(NSButton*)sender {
  if (!sender.identifier.length) return;
  [[SlateExtensionsManager sharedManager] openSidePanelForExtensionId:sender.identifier path:nil];
}

- (void)removeExtensionClicked:(NSButton*)sender {
  if (!sender.identifier.length) return;
  [[SlateExtensionsManager sharedManager] removeExtensionId:sender.identifier];
  [self renderCurrentPage];
}

#pragma mark - About Page

- (void)renderAboutPage {
  NSScrollView* scroll = nil;
  SlateSettingsFlippedView* doc = [self makePageCanvasWithScroll:&scroll];
  CGFloat y = [self addPageHeaderTo:doc title:@"About" subtitle:@"Version info, updates, and keyboard shortcuts."];

  // Brand Hero Card
  SlateSettingsCard* hero = [self addCardTo:doc y:y height:88];
  CGFloat cw = NSWidth(hero.bounds);

  NSImageView* iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(16, 18, 52, 52)];
  NSImage* appIcon = [NSApp applicationIconImage] ?: [NSImage imageNamed:@"AppIcon"];
  if (!appIcon) {
    NSString* iconPath = [[NSBundle mainBundle] pathForResource:@"AppIcon" ofType:@"png"];
    if (iconPath) appIcon = [[NSImage alloc] initWithContentsOfFile:iconPath];
  }
  iconView.image = appIcon;
  iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
  [hero addSubview:iconView];

  const CGFloat specsW = 102.0;
  const CGFloat replayW = 94.0;
  const CGFloat rightReserve = specsW + 8.0 + replayW + 30.0;

  NSTextField* title = [NSTextField labelWithString:@"Slate"];
  title.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
  title.lineBreakMode = NSLineBreakByTruncatingTail;
  title.frame = NSMakeRect(80, 21, MAX(100, cw - 80 - rightReserve), 23);
  title.autoresizingMask = NSViewWidthSizable;
  [hero addSubview:title];

  NSDictionary* info = NSBundle.mainBundle.infoDictionary;
  NSString* version = [NSString stringWithFormat:@"Version %@ (%@) · Apple Silicon",
                       info[@"CFBundleShortVersionString"] ?: @"", info[@"CFBundleVersion"] ?: @""];
  NSTextField* ver = [NSTextField labelWithString:version];
  ver.font = [NSFont systemFontOfSize:12];
  ver.textColor = NSColor.secondaryLabelColor;
  ver.lineBreakMode = NSLineBreakByTruncatingTail;
  ver.frame = NSMakeRect(80, 46, MAX(100, cw - 80 - rightReserve), 16);
  ver.autoresizingMask = NSViewWidthSizable;
  [hero addSubview:ver];

  SlateQuietButton* specsBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - specsW, 30, specsW, 28)
                                                                 title:@"System Specs"
                                                                target:self
                                                                action:@selector(viewSpecsClicked:)
                                                               primary:NO];
  specsBtn.autoresizingMask = NSViewMinXMargin;
  [hero addSubview:specsBtn];

  SlateQuietButton* replayBtn = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(NSMinX(specsBtn.frame) - 8 - replayW, 30, replayW, 28)
                                                                  title:@"Replay Intro"
                                                                 target:self
                                                                 action:@selector(replayIntroClicked:)
                                                                primary:NO];
  replayBtn.autoresizingMask = NSViewMinXMargin;
  [hero addSubview:replayBtn];

  // Updates Card
  y += 88 + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Updates"];
  SlateSettingsCard* updCard = [self addCardTo:doc y:y height:150];
  cw = NSWidth(updCard.bounds);
  SlateAppUpdater* updater = [SlateAppUpdater sharedUpdater];

  const CGFloat checkW = 136.0;
  NSTextField* updTitle = [NSTextField labelWithString:@"Software Updates"];
  updTitle.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  updTitle.frame = NSMakeRect(16, 13, MAX(120, cw - checkW - 44), 17);
  updTitle.autoresizingMask = NSViewWidthSizable;
  [updCard addSubview:updTitle];

  NSTextField* updateNote = [NSTextField wrappingLabelWithString:updater.status ?: @""];
  [updateNote bind:NSValueBinding toObject:updater withKeyPath:@"status" options:nil];
  updateNote.font = [NSFont systemFontOfSize:11.5];
  updateNote.textColor = NSColor.secondaryLabelColor;
  updateNote.frame = NSMakeRect(16, 33, MAX(120, cw - checkW - 44), 30);
  updateNote.autoresizingMask = NSViewWidthSizable;
  [updCard addSubview:updateNote];

  SlateQuietButton* check = [[SlateQuietButton alloc] initWithFrame:NSMakeRect(cw - 16 - checkW, 20, checkW, 28)
                                                              title:@"Check for Updates…"
                                                             target:updater
                                                             action:@selector(checkForUpdates:)
                                                            primary:NO];
  check.autoresizingMask = NSViewMinXMargin;
  [check bind:NSEnabledBinding toObject:updater withKeyPath:@"canCheckForUpdates" options:nil];
  [updCard addSubview:check];

  [self addDividerToCard:updCard y:73];

  NSButton* automatic = [NSButton checkboxWithTitle:@"Automatically check for updates" target:self action:@selector(updateChecksChanged:)];
  automatic.controlSize = NSControlSizeSmall;
  automatic.font = [NSFont systemFontOfSize:12];
  automatic.state = updater.automaticallyChecksForUpdates ? NSControlStateValueOn : NSControlStateValueOff;
  automatic.frame = NSMakeRect(16, 87, cw - 32, 18);
  automatic.autoresizingMask = NSViewWidthSizable;
  [updCard addSubview:automatic];

  NSButton* downloads = [NSButton checkboxWithTitle:@"Automatically download updates" target:self action:@selector(updateDownloadsChanged:)];
  downloads.controlSize = NSControlSizeSmall;
  downloads.font = [NSFont systemFontOfSize:12];
  downloads.state = updater.automaticallyDownloadsUpdates ? NSControlStateValueOn : NSControlStateValueOff;
  downloads.enabled = updater.automaticallyChecksForUpdates;
  downloads.frame = NSMakeRect(16, 114, cw - 32, 18);
  downloads.autoresizingMask = NSViewWidthSizable;
  [updCard addSubview:downloads];

  // Keyboard Shortcuts Card with crisp aligned keycap badges
  y += 150 + 22;
  y = [self addSectionCaptionTo:doc y:y text:@"Shortcuts"];
  NSArray* shortcuts = @[
    @[@"⌘ T",     @"New Tab"],
    @[@"⌘ W",     @"Close Tab"],
    @[@"⌘ L",     @"Focus Address Bar"],
    @[@"⇧ ⌘ C",   @"Copy Current URL"],
    @[@"⌥ ⇧ ⌘ T", @"Tidy Loose Tabs into Groups"],
    @[@"⌥ ⌘ K",   @"Clean Up Inactive Tabs"],
    @[@"⇧ ↩",     @"Ask Slate AI from Omnibox"],
    @[@"⌘ 1–9",   @"Switch Tab"],
    @[@"⇧ ⌘ S",   @"Toggle Sidebar Tabs"],
    @[@"⌘ S",     @"Fold / Unfold Tab Strip"],
    @[@"⇧ ⌘ B",   @"Toggle Bookmarks Bar"],
    @[@"⌥ ⌘ I",   @"Toggle Slate Inspector"],
    @[@"⌥ ⌘ P",   @"Picture-in-Picture"],
    @[@"⌘ ,",     @"Open Settings"]
  ];
  const CGFloat scRowH = 38.0;
  CGFloat scH = shortcuts.count * scRowH;
  SlateSettingsCard* scCard = [self addCardTo:doc y:y height:scH];
  cw = NSWidth(scCard.bounds);
  CGFloat sy = 0;
  for (NSUInteger i = 0; i < shortcuts.count; ++i) {
    NSArray* sc = shortcuts[i];
    NSTextField* descField = [NSTextField labelWithString:sc[1]];
    descField.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    descField.textColor = NSColor.labelColor;
    descField.lineBreakMode = NSLineBreakByTruncatingTail;
    descField.frame = NSMakeRect(16, sy + 11, cw - 120, 16);
    descField.autoresizingMask = NSViewWidthSizable;
    [scCard addSubview:descField];

    NSString* keyStr = sc[0];
    NSFont* keyFont = [NSFont monospacedSystemFontOfSize:11.0 weight:NSFontWeightMedium];
    CGFloat capW = MAX(42.0, ceil([keyStr sizeWithAttributes:@{NSFontAttributeName: keyFont}].width) + 16.0);
    NSView* cap = [[NSView alloc] initWithFrame:NSMakeRect(cw - 16 - capW, sy + 8, capW, 22)];
    cap.wantsLayer = YES;
    cap.layer.cornerRadius = 5.5;
    if (@available(macOS 11.0, *)) cap.layer.cornerCurve = kCACornerCurveContinuous;
    cap.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.06].CGColor;
    cap.layer.borderWidth = 0.75;
    cap.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:0.40].CGColor;
    cap.autoresizingMask = NSViewMinXMargin;

    NSTextField* keyField = [NSTextField labelWithString:keyStr];
    keyField.font = keyFont;
    keyField.textColor = NSColor.secondaryLabelColor;
    keyField.alignment = NSTextAlignmentCenter;
    keyField.frame = NSMakeRect(0, 4, capW, 14);
    [cap addSubview:keyField];
    [scCard addSubview:cap];

    if (i + 1 < shortcuts.count) [self addDividerToCard:scCard y:sy + scRowH - 1];
    sy += scRowH;
  }

  [self finishCanvas:doc scroll:scroll contentHeight:y + scH];
}

#if defined(SLATE_ENABLE_VERIFY)
- (void)prepareUpdaterVerification:(SlateDelegate*)delegate {
  self.slateDelegate = delegate;
  self.currentPage = @"about";
  [self renderCurrentPage];
}
#endif

- (void)updateChecksChanged:(NSButton*)sender {
  [SlateAppUpdater sharedUpdater].automaticallyChecksForUpdates = (sender.state == NSControlStateValueOn);
  [self renderCurrentPage];
}

- (void)updateDownloadsChanged:(NSButton*)sender {
  [SlateAppUpdater sharedUpdater].automaticallyDownloadsUpdates = (sender.state == NSControlStateValueOn);
}

- (void)replayIntroClicked:(id)sender {
  (void)sender;
  [self orderOut:nil];
  if (self.slateDelegate && [self.slateDelegate respondsToSelector:@selector(replayIntro:)]) {
    [self.slateDelegate performSelector:@selector(replayIntro:) withObject:nil];
  }
}

- (void)viewSpecsClicked:(id)sender {
  [[SlateSpecsPanel sharedPanel] showForWindow:self];
}

@end
