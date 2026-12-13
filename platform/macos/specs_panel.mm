// File purpose: Implements a native System Specs panel presenting Slate's verified performance and resource specs.

#import "platform/macos/specs_panel.h"

@interface SlateSpecCard : NSView
@end

@implementation SlateSpecCard

- (instancetype)initWithIcon:(NSString*)symbolName
                       title:(NSString*)title
                    subtitle:(NSString*)subtitle
                        rows:(NSArray<NSDictionary*>*)rows {
  self = [super initWithFrame:NSZeroRect];
  if (self) {
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 12.0;
    if (@available(macOS 11.0, *)) {
      self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    self.layer.borderWidth = 0.75;
    self.layer.borderColor = [[NSColor labelColor] colorWithAlphaComponent:0.10].CGColor;
    self.layer.backgroundColor = [[NSColor labelColor] colorWithAlphaComponent:0.035].CGColor;

    NSImageView* icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    NSImageSymbolConfiguration* iconConf = [NSImageSymbolConfiguration configurationWithPointSize:13.5 weight:NSFontWeightMedium];
    icon.image = [[NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil] imageWithSymbolConfiguration:iconConf];
    icon.contentTintColor = [NSColor labelColor];

    NSTextField* titleField = [NSTextField labelWithString:title];
    titleField.translatesAutoresizingMaskIntoConstraints = NO;
    titleField.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    titleField.textColor = [NSColor labelColor];

    NSTextField* subField = [NSTextField labelWithString:subtitle];
    subField.translatesAutoresizingMaskIntoConstraints = NO;
    subField.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    subField.textColor = [NSColor secondaryLabelColor];
    subField.lineBreakMode = NSLineBreakByWordWrapping;

    [self addSubview:icon];
    [self addSubview:titleField];
    [self addSubview:subField];

    [NSLayoutConstraint activateConstraints:@[
      [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
      [icon.topAnchor constraintEqualToAnchor:self.topAnchor constant:14],
      [icon.widthAnchor constraintEqualToConstant:17],
      [icon.heightAnchor constraintEqualToConstant:17],
      [titleField.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],
      [titleField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
      [titleField.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
      [subField.leadingAnchor constraintEqualToAnchor:titleField.leadingAnchor],
      [subField.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
      [subField.topAnchor constraintEqualToAnchor:titleField.bottomAnchor constant:2]
    ]];

    NSView* previousAnchor = subField;
    for (NSUInteger idx = 0; idx < rows.count; ++idx) {
      NSDictionary* r = rows[idx];
      NSString* name = r[@"name"] ?: @"";
      NSString* val = r[@"val"] ?: @"";
      BOOL accent = [r[@"accent"] boolValue];

      NSView* rowView = [[NSView alloc] initWithFrame:NSZeroRect];
      rowView.translatesAutoresizingMaskIntoConstraints = NO;

      NSTextField* nameLabel = [NSTextField labelWithString:name];
      nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
      nameLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
      nameLabel.textColor = [NSColor secondaryLabelColor];
      [nameLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

      NSTextField* valLabel = [NSTextField labelWithString:val];
      valLabel.translatesAutoresizingMaskIntoConstraints = NO;
      valLabel.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:accent ? NSFontWeightSemibold : NSFontWeightMedium];
      valLabel.textColor = [NSColor labelColor];
      valLabel.alignment = NSTextAlignmentRight;
      [valLabel setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

      [rowView addSubview:nameLabel];
      [rowView addSubview:valLabel];

      [NSLayoutConstraint activateConstraints:@[
        [rowView.heightAnchor constraintEqualToConstant:21],
        [nameLabel.leadingAnchor constraintEqualToAnchor:rowView.leadingAnchor],
        [nameLabel.centerYAnchor constraintEqualToAnchor:rowView.centerYAnchor],
        [nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:valLabel.leadingAnchor constant:-10],
        [valLabel.trailingAnchor constraintEqualToAnchor:rowView.trailingAnchor],
        [valLabel.centerYAnchor constraintEqualToAnchor:rowView.centerYAnchor]
      ]];

      [self addSubview:rowView];
      [NSLayoutConstraint activateConstraints:@[
        [rowView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [rowView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
        [rowView.topAnchor constraintEqualToAnchor:previousAnchor.bottomAnchor constant:(idx == 0 ? 11 : 3)]
      ]];
      previousAnchor = rowView;
    }

    [self.bottomAnchor constraintGreaterThanOrEqualToAnchor:previousAnchor.bottomAnchor constant:13].active = YES;
  }
  return self;
}

@end

@implementation SlateSpecsPanel

+ (instancetype)sharedPanel {
  static SlateSpecsPanel* instance = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    instance = [[SlateSpecsPanel alloc] init];
  });
  return instance;
}

- (instancetype)init {
  const NSRect frame = NSMakeRect(0, 0, 780, 490);
  NSUInteger style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView;
  self = [super initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
  if (self) {
    self.title = @"Slate System Specs";
    self.titlebarAppearsTransparent = YES;
    self.titleVisibility = NSWindowTitleHidden;
    self.movableByWindowBackground = YES;

    NSVisualEffectView* visualEffect = [[NSVisualEffectView alloc] initWithFrame:frame];
    visualEffect.material = NSVisualEffectMaterialUnderWindowBackground;
    visualEffect.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    visualEffect.state = NSVisualEffectStateActive;
    visualEffect.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.contentView = visualEffect;

    NSView* root = [[NSView alloc] initWithFrame:frame];
    root.translatesAutoresizingMaskIntoConstraints = NO;
    [visualEffect addSubview:root];

    [NSLayoutConstraint activateConstraints:@[
      [root.leadingAnchor constraintEqualToAnchor:visualEffect.leadingAnchor],
      [root.trailingAnchor constraintEqualToAnchor:visualEffect.trailingAnchor],
      [root.topAnchor constraintEqualToAnchor:visualEffect.topAnchor],
      [root.bottomAnchor constraintEqualToAnchor:visualEffect.bottomAnchor]
    ]];

    NSString* ver = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.6.2";
    NSString* bld = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
    NSString* buildText = bld.length
        ? [NSString stringWithFormat:@"v%@ (Build %@)", ver, bld]
        : [NSString stringWithFormat:@"v%@", ver];

    NSTextField* titleLabel = [NSTextField labelWithString:@"Slate System Specs"];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.font = [NSFont systemFontOfSize:16.5 weight:NSFontWeightSemibold];
    titleLabel.textColor = [NSColor labelColor];

    NSTextField* buildLabel = [NSTextField labelWithString:buildText];
    buildLabel.translatesAutoresizingMaskIntoConstraints = NO;
    buildLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium];
    buildLabel.textColor = [NSColor tertiaryLabelColor];
    buildLabel.alignment = NSTextAlignmentRight;

    NSTextField* subLabel = [NSTextField labelWithString:@"Native AppKit + WebKit + Swift architecture. Measured on Apple M3 Pro (macOS, fresh profile)."];
    subLabel.translatesAutoresizingMaskIntoConstraints = NO;
    subLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
    subLabel.textColor = [NSColor secondaryLabelColor];

    NSBox* sep = [[NSBox alloc] init];
    sep.boxType = NSBoxSeparator;
    sep.translatesAutoresizingMaskIntoConstraints = NO;

    [root addSubview:titleLabel];
    [root addSubview:buildLabel];
    [root addSubview:subLabel];
    [root addSubview:sep];

    [NSLayoutConstraint activateConstraints:@[
      [titleLabel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:26],
      [titleLabel.topAnchor constraintEqualToAnchor:root.topAnchor constant:28],
      [buildLabel.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-26],
      [buildLabel.firstBaselineAnchor constraintEqualToAnchor:titleLabel.firstBaselineAnchor],
      [subLabel.leadingAnchor constraintEqualToAnchor:titleLabel.leadingAnchor],
      [subLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:4],
      [sep.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:24],
      [sep.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
      [sep.topAnchor constraintEqualToAnchor:subLabel.bottomAnchor constant:14]
    ]];

    SlateSpecCard* cardFootprint = [[SlateSpecCard alloc] initWithIcon:@"internaldrive"
                                                                 title:@"Footprint & Memory"
                                                              subtitle:@"Native shell with lazy tab lifecycle."
                                                                  rows:@[
      @{@"name": @"App Bundle on Disk",       @"val": @"12 MB",              @"accent": @YES},
      @{@"name": @"1-Tab Total Memory",       @"val": @"234 MiB",            @"accent": @NO},
      @{@"name": @"12 Heavy Tabs Memory",     @"val": @"515 MiB (+25.5/tab)",@"accent": @NO},
      @{@"name": @"Background Link Tabs",     @"val": @"0 MB until clicked", @"accent": @YES}
    ]];

    SlateSpecCard* cardSpeed = [[SlateSpecCard alloc] initWithIcon:@"bolt.fill"
                                                             title:@"Speed & ProMotion"
                                                          subtitle:@"120 Hz rendering, warm spare tab, and preconnect."
                                                              rows:@[
      @{@"name": @"Window on Screen",         @"val": @"117.5 ms",           @"accent": @YES},
      @{@"name": @"ProMotion / Canvas FPS",   @"val": @"115.5 fps (9 ms p95)",@"accent": @YES},
      @{@"name": @"Cold Boot to First Page",  @"val": @"766 ms",             @"accent": @NO},
      @{@"name": @"12-Tab Burst Load",        @"val": @"422.8 ms",           @"accent": @NO}
    ]];

    SlateSpecCard* cardEnergy = [[SlateSpecCard alloc] initWithIcon:@"leaf.fill"
                                                              title:@"Energy & Idle Efficiency"
                                                           subtitle:@"Automatic background suspension and throttling."
                                                               rows:@[
      @{@"name": @"Idle CPU (12 tabs open)",  @"val": @"0.98%",              @"accent": @YES},
      @{@"name": @"Active OS Threads (12 tabs)", @"val": @"69 threads",      @"accent": @NO},
      @{@"name": @"Pre-Warmed Spare Tab",     @"val": @"9.8 MB · 0% CPU",    @"accent": @NO},
      @{@"name": @"Slate AI Idle Overhead",   @"val": @"< 50 KB · 0% CPU",   @"accent": @NO}
    ]];

    SlateSpecCard* cardEngine = [[SlateSpecCard alloc] initWithIcon:@"cpu"
                                                              title:@"Compute & Privacy"
                                                           subtitle:@"Apple Silicon JavaScriptCore & local Keychain."
                                                               rows:@[
      @{@"name": @"JS Compute (JSON / Sort)", @"val": @"63 ms",              @"accent": @YES},
      @{@"name": @"Float64 Math + Sieve",     @"val": @"21 ms",              @"accent": @NO},
      @{@"name": @"WebCrypto SHA-256",        @"val": @"2.13 GB/s",          @"accent": @YES},
      @{@"name": @"Telemetry & Passwords",    @"val": @"Zero · Keychain",    @"accent": @NO}
    ]];

    [root addSubview:cardFootprint];
    [root addSubview:cardSpeed];
    [root addSubview:cardEnergy];
    [root addSubview:cardEngine];

    [NSLayoutConstraint activateConstraints:@[
      [cardFootprint.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:22],
      [cardFootprint.topAnchor constraintEqualToAnchor:sep.bottomAnchor constant:16],
      [cardFootprint.widthAnchor constraintEqualToAnchor:root.widthAnchor multiplier:0.465],

      [cardSpeed.leadingAnchor constraintEqualToAnchor:cardFootprint.trailingAnchor constant:14],
      [cardSpeed.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-22],
      [cardSpeed.topAnchor constraintEqualToAnchor:sep.bottomAnchor constant:16],

      [cardEnergy.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:22],
      [cardEnergy.topAnchor constraintEqualToAnchor:cardFootprint.bottomAnchor constant:14],
      [cardEnergy.widthAnchor constraintEqualToAnchor:root.widthAnchor multiplier:0.465],

      [cardEngine.leadingAnchor constraintEqualToAnchor:cardEnergy.trailingAnchor constant:14],
      [cardEngine.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-22],
      [cardEngine.topAnchor constraintEqualToAnchor:cardSpeed.bottomAnchor constant:14]
    ]];
  }
  return self;
}

- (void)showForWindow:(NSWindow*)parentWindow {
  (void)parentWindow;
  [self center];
  [self makeKeyAndOrderFront:nil];
}

@end
