// File purpose: Minimalist Slate-native Web Inspector (Elements, Console, Network, Storage)
// with live page element picker, computed styles, JS REPL, and 1-click fallback to native WebKit Inspector.

#import "platform/macos/inspector_panel.h"
#import <QuartzCore/QuartzCore.h>

static NSImage *InspectorSymbol(NSString *name, CGFloat pt, NSFontWeight weight) {
  if (@available(macOS 11.0, *)) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:name];
    if (img) {
      NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
      return [img imageWithSymbolConfiguration:cfg] ?: img;
    }
  }
  return nil;
}

static NSString *const kSlateInspectorBootstrapJS = @R"JS(
(function() {
  if (window.__slateInsp) return 'ready';
  const S = window.__slateInsp = {
    logs: [],
    net: [],
    picking: false,
    selected: null,
    overlay: null,
    seq: 1
  };

  function safeStr(v) {
    try {
      if (v === null) return 'null';
      if (v === undefined) return 'undefined';
      if (typeof v === 'string') return v;
      if (typeof v === 'number' || typeof v === 'boolean') return String(v);
      if (v instanceof Error) return v.name + ': ' + v.message;
      return JSON.stringify(v, null, 2);
    } catch (e) { return String(v); }
  }

  function pushLog(level, args) {
    const msg = Array.from(args).map(safeStr).join(' ');
    S.logs.push({ level: level, msg: msg.slice(0, 1200), ts: Date.now() });
    if (S.logs.length > 200) S.logs.shift();
  }

  ['log', 'warn', 'error', 'info'].forEach(function(lvl) {
    const orig = console[lvl];
    if (typeof orig === 'function') {
      console[lvl] = function() {
        pushLog(lvl, arguments);
        return orig.apply(console, arguments);
      };
    }
  });

  window.addEventListener('error', function(e) {
    pushLog('error', [e.message || 'Error']);
  });

  if (typeof window.fetch === 'function') {
    const origFetch = window.fetch;
    window.fetch = function(input, init) {
      const url = typeof input === 'string' ? input : (input && input.url ? input.url : String(input));
      const method = (init && init.method) ? String(init.method).toUpperCase() : 'GET';
      const t0 = performance.now();
      return origFetch.apply(this, arguments).then(function(resp) {
        S.net.push({ method: method, status: resp.status, url: url.slice(0, 240), ms: Math.round(performance.now() - t0) });
        if (S.net.length > 150) S.net.shift();
        return resp;
      }, function(err) {
        S.net.push({ method: method, status: 0, url: url.slice(0, 240), ms: Math.round(performance.now() - t0) });
        if (S.net.length > 150) S.net.shift();
        throw err;
      });
    };
  }

  S.describeNode = function(el) {
    if (!el || el.nodeType !== 1) return null;
    const tag = el.tagName.toLowerCase();
    const id = el.id ? ('#' + el.id) : '';
    const cls = (typeof el.className === 'string' && el.className.trim())
      ? '.' + el.className.trim().split(/\s+/).slice(0, 3).join('.')
      : '';
    const rect = el.getBoundingClientRect();
    const cs = window.getComputedStyle(el);
    return {
      selector: tag + id + cls,
      tag: tag,
      id: el.id || '',
      classes: typeof el.className === 'string' ? el.className.trim() : '',
      size: Math.round(rect.width) + ' × ' + Math.round(rect.height),
      text: (el.innerText || '').trim().slice(0, 120),
      styles: {
        display: cs.display,
        position: cs.position,
        color: cs.color,
        background: cs.backgroundColor,
        font: cs.fontSize + ' ' + (cs.fontFamily || '').split(',')[0].replace(/['"]/g, ''),
        margin: cs.margin,
        padding: cs.padding,
        radius: cs.borderRadius
      },
      outerHTML: (el.outerHTML || '').slice(0, 600)
    };
  };

  S.getTree = function(root, depth) {
    root = root || document.body || document.documentElement;
    if (!root || depth > 3) return [];
    const out = [];
    const kids = root.children || [];
    for (let i = 0; i < Math.min(kids.length, 40); i++) {
      const el = kids[i];
      if (!el || el.id === '__slate_insp_hl__') continue;
      const tag = el.tagName.toLowerCase();
      if (tag === 'script' || tag === 'style' || tag === 'noscript') continue;
      const id = el.id ? ('#' + el.id) : '';
      const cls = (typeof el.className === 'string' && el.className.trim())
        ? '.' + el.className.trim().split(/\s+/).slice(0, 2).join('.')
        : '';
      out.push({ depth: depth, label: '<' + tag + id + cls + '>', children: el.children ? el.children.length : 0 });
      if (depth < 2 && el.children && el.children.length > 0 && out.length < 70) {
        const sub = S.getTree(el, depth + 1);
        for (let j = 0; j < sub.length && out.length < 85; j++) out.push(sub[j]);
      }
    }
    return out;
  };

  S.ensureOverlay = function() {
    if (S.overlay && S.overlay.isConnected) return S.overlay;
    const d = document.createElement('div');
    d.id = '__slate_insp_hl__';
    d.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;border:1.5px solid rgba(255,255,255,0.9);background:rgba(120,160,255,0.16);border-radius:4px;transition:all 0.06s ease;display:none;';
    (document.documentElement || document.body).appendChild(d);
    S.overlay = d;
    return d;
  };

  function onMove(e) {
    if (!S.picking) return;
    const el = document.elementFromPoint(e.clientX, e.clientY);
    if (!el || el.id === '__slate_insp_hl__') return;
    const r = el.getBoundingClientRect();
    const ov = S.ensureOverlay();
    ov.style.display = 'block';
    ov.style.left = r.left + 'px';
    ov.style.top = r.top + 'px';
    ov.style.width = r.width + 'px';
    ov.style.height = r.height + 'px';
  }

  function onClick(e) {
    if (!S.picking) return;
    e.preventDefault();
    e.stopPropagation();
    const el = document.elementFromPoint(e.clientX, e.clientY);
    S.setPicking(false);
    if (el && el.id !== '__slate_insp_hl__') {
      S.selected = el;
    }
  }

  S.setPicking = function(on) {
    S.picking = !!on;
    if (S.picking) {
      document.addEventListener('mousemove', onMove, true);
      document.addEventListener('click', onClick, true);
    } else {
      document.removeEventListener('mousemove', onMove, true);
      document.removeEventListener('click', onClick, true);
      if (S.overlay) S.overlay.style.display = 'none';
    }
    return S.picking;
  };

  return 'installed';
})();
)JS";

@interface SlateInspectorPanel () <NSTextFieldDelegate>
@property (nonatomic, strong) NSView *rootView;
@property (nonatomic, strong) NSView *headerBar;
@property (nonatomic, strong) NSButton *pickBtn;
@property (nonatomic, strong) NSArray<NSButton *> *tabButtons;
@property (nonatomic, strong) NSButton *webkitBtn;
@property (nonatomic, strong) NSButton *closeBtn;
@property (nonatomic, strong) NSScrollView *bodyScroll;
@property (nonatomic, strong) NSTextView *bodyText;
@property (nonatomic, strong) NSView *inputBar;
@property (nonatomic, strong) NSTextField *inputField;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) NSInteger activeTab; // 0=Elements, 1=Console, 2=Network, 3=Storage
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, assign) BOOL picking;
@property (nonatomic, strong) NSColor *surfaceColor;
@property (nonatomic, strong) NSColor *accentColor;
@end

@implementation SlateInspectorPanel

+ (instancetype)sharedPanel {
  static SlateInspectorPanel *sPanel = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    sPanel = [[SlateInspectorPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 620)
                                                    styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskResizable
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
  });
  return sPanel;
}

- (instancetype)initWithContentRect:(NSRect)contentRect
                          styleMask:(NSWindowStyleMask)style
                            backing:(NSBackingStoreType)backingStoreType
                              defer:(BOOL)flag {
  if (self = [super initWithContentRect:contentRect styleMask:style backing:backingStoreType defer:flag]) {
    self.opaque = NO;
    self.backgroundColor = NSColor.clearColor;
    self.hasShadow = YES;
    self.floatingPanel = YES;
    self.becomesKeyOnlyIfNeeded = NO;
    self.releasedWhenClosed = NO;
    self.minSize = NSMakeSize(300, 360);
    [self buildUI];
  }
  return self;
}

- (BOOL)canBecomeKeyWindow { return YES; }

- (void)buildUI {
  NSView *root = [[NSView alloc] initWithFrame:self.contentView.bounds];
  root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  root.wantsLayer = YES;
  root.layer.cornerRadius = 12.0;
  if (@available(macOS 11.0, *)) root.layer.cornerCurve = kCACornerCurveContinuous;
  root.layer.masksToBounds = YES;
  root.layer.borderWidth = 0.5;
  self.rootView = root;
  self.contentView = root;

  // Minimalist 38px header bar
  NSView *hdr = [[NSView alloc] initWithFrame:NSMakeRect(0, NSHeight(root.bounds) - 38, NSWidth(root.bounds), 38)];
  hdr.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  hdr.wantsLayer = YES;
  self.headerBar = hdr;
  [root addSubview:hdr];

  self.pickBtn = [self makeIconButton:@"scope" tooltip:@"Pick element on page" action:@selector(togglePicker:)];
  self.pickBtn.frame = NSMakeRect(8, 7, 24, 24);
  [hdr addSubview:self.pickBtn];

  NSArray<NSString *> *titles = @[@"Elements", @"Console", @"Network", @"Storage"];
  NSMutableArray<NSButton *> *tabs = [NSMutableArray array];
  CGFloat tx = 38;
  for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(tx, 7, 64, 24)];
    b.title = titles[i];
    b.tag = i;
    b.bordered = NO;
    b.bezelStyle = NSBezelStyleRegularSquare;
    b.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    b.wantsLayer = YES;
    b.layer.cornerRadius = 6.0;
    b.target = self;
    b.action = @selector(tabClicked:);
    [hdr addSubview:b];
    [tabs addObject:b];
    tx += 66;
  }
  self.tabButtons = tabs;

  self.webkitBtn = [self makeIconButton:@"wrench.and.screwdriver" tooltip:@"Open full WebKit Inspector" action:@selector(openWebKitClicked:)];
  self.webkitBtn.frame = NSMakeRect(NSWidth(hdr.bounds) - 58, 7, 24, 24);
  self.webkitBtn.autoresizingMask = NSViewMinXMargin;
  [hdr addSubview:self.webkitBtn];

  self.closeBtn = [self makeIconButton:@"xmark" tooltip:@"Close Inspector (⌥⌘I)" action:@selector(closeClicked:)];
  self.closeBtn.frame = NSMakeRect(NSWidth(hdr.bounds) - 30, 7, 24, 24);
  self.closeBtn.autoresizingMask = NSViewMinXMargin;
  [hdr addSubview:self.closeBtn];

  // Bottom 36px REPL / CSS input bar
  NSView *inBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(root.bounds), 36)];
  inBar.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
  inBar.wantsLayer = YES;
  self.inputBar = inBar;
  [root addSubview:inBar];

  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(12, 7, NSWidth(inBar.bounds) - 24, 22)];
  field.autoresizingMask = NSViewWidthSizable;
  field.bordered = NO;
  field.drawsBackground = NO;
  field.focusRingType = NSFocusRingTypeNone;
  field.font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightRegular];
  field.placeholderString = @"› Run JS or set CSS (e.g. color: red)…";
  field.delegate = self;
  field.target = self;
  field.action = @selector(inputSubmitted:);
  self.inputField = field;
  [inBar addSubview:field];

  // Monospace content area
  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 36, NSWidth(root.bounds), NSHeight(root.bounds) - 74)];
  scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.borderType = NSNoBorder;
  self.bodyScroll = scroll;

  NSTextView *tv = [[NSTextView alloc] initWithFrame:scroll.bounds];
  tv.autoresizingMask = NSViewWidthSizable;
  tv.drawsBackground = NO;
  tv.editable = NO;
  tv.selectable = YES;
  tv.textContainerInset = NSMakeSize(10, 10);
  tv.font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightRegular];
  scroll.documentView = tv;
  self.bodyText = tv;
  [root addSubview:scroll];
}

- (NSButton *)makeIconButton:(NSString *)symbol tooltip:(NSString *)tip action:(SEL)action {
  NSButton *b = [[NSButton alloc] initWithFrame:NSZeroRect];
  b.bordered = NO;
  b.bezelStyle = NSBezelStyleRegularSquare;
  b.imagePosition = NSImageOnly;
  b.image = InspectorSymbol(symbol, 12.0, NSFontWeightMedium);
  b.toolTip = tip;
  b.wantsLayer = YES;
  b.layer.cornerRadius = 6.0;
  b.target = self;
  b.action = action;
  return b;
}

- (void)showAttachedToWindow:(NSWindow *)parentWindow
                surfaceColor:(NSColor *)surfaceColor
                 accentColor:(NSColor *)accentColor
                        dark:(BOOL)dark {
  if (parentWindow) {
    NSRect pf = parentWindow.frame;
    CGFloat w = MIN(400.0, MAX(320.0, round(pf.size.width * 0.28)));
    CGFloat h = MAX(420.0, pf.size.height - 64.0);
    NSRect f = NSMakeRect(NSMaxX(pf) - w - 12.0, NSMinY(pf) + 12.0, w, h);
    [self setFrame:f display:YES];
  }
  [self updateThemeWithSurfaceColor:surfaceColor accentColor:accentColor dark:dark];
  [self makeKeyAndOrderFront:nil];
  [self bootstrapAndRefresh];

  [self.pollTimer invalidate];
  self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.2
                                                    target:self
                                                  selector:@selector(refreshActiveTab)
                                                  userInfo:nil
                                                   repeats:YES];
}

- (void)updateThemeWithSurfaceColor:(NSColor *)surfaceColor
                        accentColor:(NSColor *)accentColor
                               dark:(BOOL)dark {
  self.darkMode = dark;
  self.surfaceColor = surfaceColor ?: (dark ? [NSColor colorWithCalibratedWhite:0.06 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.98 alpha:1.0]);
  self.accentColor = accentColor ?: NSColor.controlAccentColor;

  NSColor *ink = dark ? [NSColor colorWithCalibratedWhite:0.94 alpha:0.94] : [NSColor colorWithCalibratedWhite:0.10 alpha:0.92];
  NSColor *muted = dark ? [NSColor colorWithCalibratedWhite:0.94 alpha:0.48] : [NSColor colorWithCalibratedWhite:0.10 alpha:0.48];
  NSColor *hairline = dark ? [NSColor colorWithCalibratedWhite:1.0 alpha:0.10] : [NSColor colorWithCalibratedWhite:0.0 alpha:0.09];

  self.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
  self.rootView.layer.backgroundColor = [self.surfaceColor colorWithAlphaComponent:0.97].CGColor;
  self.rootView.layer.borderColor = hairline.CGColor;
  self.headerBar.layer.backgroundColor = [ink colorWithAlphaComponent:0.03].CGColor;
  self.inputBar.layer.backgroundColor = [ink colorWithAlphaComponent:0.04].CGColor;

  self.pickBtn.contentTintColor = self.picking ? NSColor.systemBlueColor : ink;
  self.pickBtn.layer.backgroundColor = self.picking ? [NSColor.systemBlueColor colorWithAlphaComponent:0.18].CGColor : NSColor.clearColor.CGColor;
  self.webkitBtn.contentTintColor = muted;
  self.closeBtn.contentTintColor = muted;

  for (NSButton *b in self.tabButtons) {
    const BOOL sel = (b.tag == self.activeTab);
    b.layer.backgroundColor = sel ? [ink colorWithAlphaComponent:dark ? 0.11 : 0.08].CGColor : NSColor.clearColor.CGColor;
    NSMutableAttributedString *att = [[NSMutableAttributedString alloc] initWithString:b.title attributes:@{
      NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:sel ? NSFontWeightSemibold : NSFontWeightMedium],
      NSForegroundColorAttributeName: sel ? ink : muted
    }];
    b.attributedTitle = att;
  }

  self.bodyText.textColor = ink;
  self.inputField.textColor = ink;
  self.inputField.placeholderAttributedString = [[NSAttributedString alloc] initWithString:
    (self.activeTab == 0 ? @"› Apply CSS to selected (e.g. opacity: 0.5)…" : @"› Evaluate JavaScript in page…")
    attributes:@{
      NSFontAttributeName: self.inputField.font,
      NSForegroundColorAttributeName: muted
    }];
}

- (void)bootstrapAndRefresh {
  if (!self.onEvaluateJS) return;
  __weak typeof(self) weakSelf = self;
  self.onEvaluateJS(kSlateInspectorBootstrapJS, ^(id result, NSError *error) {
    (void)result; (void)error;
    [weakSelf refreshActiveTab];
  });
}

- (void)refreshActiveTab {
  if (!self.isVisible || !self.onEvaluateJS) return;
  NSString *js = nil;
  if (self.activeTab == 0) {
    js = @"JSON.stringify({ picked: window.__slateInsp && window.__slateInsp.selected ? window.__slateInsp.describeNode(window.__slateInsp.selected) : null, picking: !!(window.__slateInsp && window.__slateInsp.picking), tree: window.__slateInsp ? window.__slateInsp.getTree(document.body, 0) : [] })";
  } else if (self.activeTab == 1) {
    js = @"JSON.stringify(window.__slateInsp ? window.__slateInsp.logs : [])";
  } else if (self.activeTab == 2) {
    js = @"JSON.stringify(window.__slateInsp ? window.__slateInsp.net : [])";
  } else {
    js = @"JSON.stringify({ local: Object.keys(localStorage || {}).slice(0,60).map(k => [k, String(localStorage.getItem(k)).slice(0,120)]), session: Object.keys(sessionStorage || {}).slice(0,60).map(k => [k, String(sessionStorage.getItem(k)).slice(0,120)]) })";
  }
  __weak typeof(self) weakSelf = self;
  self.onEvaluateJS(js, ^(id result, NSError *error) {
    SlateInspectorPanel *strongSelf = weakSelf;
    if (!strongSelf || error || ![result isKindOfClass:NSString.class]) return;
    NSData *data = [(NSString *)result dataUsingEncoding:NSUTF8StringEncoding];
    id parsed = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (!parsed) return;
    [strongSelf renderPayload:parsed];
  });
}

- (void)renderPayload:(id)parsed {
  NSMutableString *out = [NSMutableString string];
  if (self.activeTab == 0 && [parsed isKindOfClass:NSDictionary.class]) {
    BOOL pickingNow = [parsed[@"picking"] boolValue];
    if (pickingNow != self.picking) {
      self.picking = pickingNow;
      [self updateThemeWithSurfaceColor:self.surfaceColor accentColor:self.accentColor dark:self.darkMode];
    }
    NSDictionary *picked = [parsed[@"picked"] isKindOfClass:NSDictionary.class] ? parsed[@"picked"] : nil;
    if (picked) {
      [out appendFormat:@"SELECTED ELEMENT\n%@\nSize: %@\n", picked[@"selector"] ?: @"", picked[@"size"] ?: @""];
      NSDictionary *st = [picked[@"styles"] isKindOfClass:NSDictionary.class] ? picked[@"styles"] : nil;
      if (st) {
        [out appendFormat:@"display: %@  |  position: %@\n", st[@"display"] ?: @"", st[@"position"] ?: @""];
        [out appendFormat:@"color: %@\nbackground: %@\n", st[@"color"] ?: @"", st[@"background"] ?: @""];
        [out appendFormat:@"font: %@\nmargin: %@  |  padding: %@\nradius: %@\n",
          st[@"font"] ?: @"", st[@"margin"] ?: @"", st[@"padding"] ?: @"", st[@"radius"] ?: @""];
      }
      [out appendFormat:@"\nHTML\n%@\n\n────────────────────────\n\n", picked[@"outerHTML"] ?: @""];
    } else {
      [out appendString:@"Click the crosshair (⌖) above to pick any element on the page.\n\n"];
    }
    [out appendString:@"DOM TREE\n"];
    NSArray *tree = [parsed[@"tree"] isKindOfClass:NSArray.class] ? parsed[@"tree"] : @[];
    for (NSDictionary *n in tree) {
      NSInteger d = [n[@"depth"] integerValue];
      NSString *indent = [@"" stringByPaddingToLength:(NSUInteger)(d * 2) withString:@" " startingAtIndex:0];
      [out appendFormat:@"%@%@\n", indent, n[@"label"] ?: @""];
    }
  } else if (self.activeTab == 1 && [parsed isKindOfClass:NSArray.class]) {
    NSArray *logs = (NSArray *)parsed;
    if (!logs.count) {
      [out appendString:@"No console output yet.\nType any JavaScript expression below and press Enter.\n"];
    }
    for (NSDictionary *item in logs) {
      NSString *lvl = [item[@"level"] uppercaseString] ?: @"LOG";
      [out appendFormat:@"[%@] %@\n", lvl, item[@"msg"] ?: @""];
    }
  } else if (self.activeTab == 2 && [parsed isKindOfClass:NSArray.class]) {
    NSArray *net = (NSArray *)parsed;
    if (!net.count) {
      [out appendString:@"Listening for fetch() requests…\n"];
    }
    for (NSDictionary *r in net) {
      [out appendFormat:@"%@ %@  (%@ ms)  %@\n", r[@"method"] ?: @"GET", r[@"status"] ?: @0, r[@"ms"] ?: @0, r[@"url"] ?: @""];
    }
  } else if (self.activeTab == 3 && [parsed isKindOfClass:NSDictionary.class]) {
    NSArray *loc = [parsed[@"local"] isKindOfClass:NSArray.class] ? parsed[@"local"] : @[];
    NSArray *ses = [parsed[@"session"] isKindOfClass:NSArray.class] ? parsed[@"session"] : @[];
    [out appendFormat:@"LOCAL STORAGE (%lu)\n", (unsigned long)loc.count];
    for (NSArray *pair in loc) {
      if (pair.count >= 2) [out appendFormat:@"  %@ = %@\n", pair[0], pair[1]];
    }
    [out appendFormat:@"\nSESSION STORAGE (%lu)\n", (unsigned long)ses.count];
    for (NSArray *pair in ses) {
      if (pair.count >= 2) [out appendFormat:@"  %@ = %@\n", pair[0], pair[1]];
    }
  }
  if (![self.bodyText.string isEqualToString:out]) {
    self.bodyText.string = out;
  }
}

- (void)tabClicked:(NSButton *)sender {
  self.activeTab = sender.tag;
  [self updateThemeWithSurfaceColor:self.surfaceColor accentColor:self.accentColor dark:self.darkMode];
  [self refreshActiveTab];
}

- (void)togglePicker:(id)sender {
  (void)sender;
  self.picking = !self.picking;
  [self updateThemeWithSurfaceColor:self.surfaceColor accentColor:self.accentColor dark:self.darkMode];
  if (self.onEvaluateJS) {
    NSString *js = [NSString stringWithFormat:@"window.__slateInsp && window.__slateInsp.setPicking(%@)", self.picking ? @"true" : @"false"];
    self.onEvaluateJS(js, ^(id r, NSError *e) { (void)r; (void)e; });
  }
}

- (void)inputSubmitted:(NSTextField *)sender {
  NSString *cmd = [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!cmd.length || !self.onEvaluateJS) return;
  sender.stringValue = @"";

  if (self.activeTab == 0 && [cmd containsString:@":"] && ![cmd containsString:@"("]) {
    // Quick inline CSS tweak on selected element
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[cmd] options:0 error:nil];
    NSString *lit = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : @"[\"\"]";
    NSString *js = [NSString stringWithFormat:
      @"(function(){ var s = (%@)[0]; if(window.__slateInsp && window.__slateInsp.selected){ window.__slateInsp.selected.style.cssText += ';' + s; } })()", lit];
    __weak typeof(self) weakSelf = self;
    self.onEvaluateJS(js, ^(id r, NSError *e) { (void)r; (void)e; [weakSelf refreshActiveTab]; });
    return;
  }

  // Evaluate JS in page and append to console log
  NSData *json = [NSJSONSerialization dataWithJSONObject:@[cmd] options:0 error:nil];
  NSString *lit = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : @"[\"\"]";
  NSString *js = [NSString stringWithFormat:
    @"(function(){ var code = (%@)[0]; try { var res = (0, eval)(code); console.log('←', res); } catch(e) { console.error(e); } })()", lit];
  self.activeTab = 1;
  [self updateThemeWithSurfaceColor:self.surfaceColor accentColor:self.accentColor dark:self.darkMode];
  __weak typeof(self) weakSelf = self;
  self.onEvaluateJS(js, ^(id r, NSError *e) { (void)r; (void)e; [weakSelf refreshActiveTab]; });
}

- (void)openWebKitClicked:(id)sender {
  (void)sender;
  if (self.onOpenNativeWebKitInspector) self.onOpenNativeWebKitInspector();
}

- (void)closeClicked:(id)sender {
  (void)sender;
  [self dismissPanel];
}

- (void)dismissPanel {
  [self.pollTimer invalidate];
  self.pollTimer = nil;
  if (self.picking && self.onEvaluateJS) {
    self.picking = NO;
    self.onEvaluateJS(@"window.__slateInsp && window.__slateInsp.setPicking(false)", ^(id r, NSError *e) { (void)r; (void)e; });
  }
  [self orderOut:nil];
  if (self.onClose) self.onClose();
}

@end
