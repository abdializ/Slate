// File purpose: Implements the bridge between the C++ BrowserEngine interface and native WKWebView
// pages.

#import "engine/webkit_engine.h"
#import "engine/webkit_shields.h"
#import "engine/swipe_navigation.h"
#import "platform/macos/privacy_security.h"
#import "platform/macos/extensions_manager.h"
#include "engine/page_theme_js.h"
#include "engine/image_download_js.h"
#include "engine/extension_shims_js.h"
#include "engine/memory_optimizer_js.h"
#include "engine/pip_state.h"
#import "engine/history_page.h"
#import "platform/macos/download_manager.h"
#import "platform/macos/form_relay.h"
#import "platform/macos/pdf_overlay.h"
#import "platform/macos/favicon_loader.h"
#import "SlatePasswords-Swift.h"
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>
#import <PDFKit/PDFKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <chrono>



// Match WebKit's genuine macOS Safari User-Agent to the installed Safari version
// so TLS/JA4, HTTP/2, JavaScriptCore, and User-Agent are 100% consistent across
// all pages, iframes (e.g. Cloudflare Turnstile), and Web Workers.
static NSString* SlateSafariApplicationName() {
  static NSString* appName;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString* version = nil;
    for (NSString* path in @[
      @"/System/Cryptexes/App/System/Applications/Safari.app",
      @"/Applications/Safari.app"
    ]) {
      NSBundle* bundle = [NSBundle bundleWithPath:path];
      NSString* v = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
      if (v.length) {
        version = v;
        break;
      }
    }
    if (!version.length) {
      NSURL* safariURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.Safari"];
      version = safariURL ? [[NSBundle bundleWithURL:safariURL] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] : nil;
    }
    appName = [NSString stringWithFormat:@"Version/%@ Safari/605.1.15", version.length ? version : @"18.0"];
  });
  return appName;
}

// MARK: - Link Peek Click Verification & Capture Script

static const NSEventModifierFlags kSlatePeekModMask =
    NSEventModifierFlagOption | NSEventModifierFlagShift |
    NSEventModifierFlagCommand | NSEventModifierFlagControl;

static NSEventModifierFlags gSlatePeekUpKeys = 0;
static CFTimeInterval gSlatePeekUpAt = -1.0;
static __weak WKWebView* gSlatePeekUpView = nil;
static NSPoint gSlatePeekUpScreenPoint = NSZeroPoint;
static NSUInteger gSlatePeekUpSeq = 0;
static NSUInteger gSlatePeekUsedSeq = 0;
static BOOL gSlatePeekPressedSinceUp = NO;

// Recent user interaction tracker (8.0s same-site grace window) so async user-triggered
// window.open() flows (e.g. click -> fetch() -> open test/exam/OAuth window)
// succeed on the first try while unsolicited automatic pop-ups remain blocked.
static __weak WKWebView* gSlateLastGestureView = nil;
static NSString* gSlateLastGestureHost = nil;
static CFTimeInterval gSlateLastGestureAt = -1.0;

static NSString* SlateRegistrableDomain(NSString* host) {
  if (!host.length) return @"";
  NSString* h = host.lowercaseString;
  while ([h hasSuffix:@"."]) h = [h substringToIndex:h.length - 1];
  if ([h hasPrefix:@"www."] && h.length > 4) h = [h substringFromIndex:4];
  NSArray<NSString*>* parts = [h componentsSeparatedByString:@"."];
  if (parts.count < 2) return h;
  NSString* last = parts.lastObject;
  NSString* second = parts[parts.count - 2];
  static NSSet<NSString*>* kSecondLevelCc = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    kSecondLevelCc = [NSSet setWithArray:@[@"co", @"com", @"edu", @"ac", @"gov", @"org", @"net"]];
  });
  if (parts.count >= 3 && last.length == 2 && [kSecondLevelCc containsObject:second]) {
    return [NSString stringWithFormat:@"%@.%@.%@", parts[parts.count - 3], second, last];
  }
  return [NSString stringWithFormat:@"%@.%@", second, last];
}

static BOOL SlateSameSiteDomain(NSString* a, NSString* b) {
  if (!a.length || !b.length) return NO;
  NSString* ra = SlateRegistrableDomain(a);
  NSString* rb = SlateRegistrableDomain(b);
  return ra.length > 0 && [ra isEqualToString:rb];
}

static NSString* SlatePeekModifierSetting(void) {
  NSString* mode = [NSUserDefaults.standardUserDefaults stringForKey:@"SlatePeekModifier"];
  if ([mode isEqualToString:@"shift"] || [mode isEqualToString:@"alt"] || [mode isEqualToString:@"off"]) {
    return mode;
  }
  NSNumber* legacy = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateShiftClickPeekEnabled"];
  return (!legacy || legacy.boolValue) ? @"shift" : @"off";
}

static NSEventModifierFlags SlatePeekModifierFlag(void) {
  NSString* mode = SlatePeekModifierSetting();
  if ([mode isEqualToString:@"shift"]) return NSEventModifierFlagShift;
  if ([mode isEqualToString:@"alt"]) return NSEventModifierFlagOption;
  return 0;
}

static NSHashTable<WKWebView*>* SlateLiveWebViews(void) {
  static NSHashTable<WKWebView*>* table = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    table = [NSHashTable weakObjectsHashTable];
  });
  return table;
}

static void SlatePushPeekConfigToWebView(WKWebView* webView) {
  if (!webView) return;
  NSString* mode = SlatePeekModifierSetting();
  NSString* js = [NSString stringWithFormat:@"window.__slatePeekMod = '%@';", mode];
  if (@available(macOS 11.0, *)) {
    [webView evaluateJavaScript:js inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:nil];
  } else {
    [webView evaluateJavaScript:js completionHandler:nil];
  }
}

static WKWebView* SlateWebViewUnderEvent(NSEvent* event) {
  NSWindow* win = event.window;
  if (!win) return nil;
  NSView* content = win.contentView;
  NSView* root = content.superview ?: content;
  if (!root) return nil;
  NSView* hit = [root hitTest:[root convertPoint:event.locationInWindow fromView:nil]];
  for (NSView* v = hit; v; v = v.superview) {
    if ([v isKindOfClass:[WKWebView class]]) return (WKWebView*)v;
  }
  return nil;
}

static void SlateInstallPeekClickMonitor(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const NSEventMask mask = NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp |
                             NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown |
                             NSEventMaskKeyDown;
    [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent*(NSEvent* event) {
      if (event.type == NSEventTypeLeftMouseDown) {
        gSlatePeekPressedSinceUp = YES;
        WKWebView* wv = SlateWebViewUnderEvent(event);
        if (wv) {
          gSlateLastGestureView = wv;
          gSlateLastGestureHost = wv.URL.host.lowercaseString ?: @"";
          gSlateLastGestureAt = CACurrentMediaTime();
        }
        return event;
      }
      if (event.type == NSEventTypeLeftMouseUp) {
        gSlatePeekUpKeys = event.modifierFlags & kSlatePeekModMask;
        gSlatePeekUpAt = CACurrentMediaTime();
        WKWebView* wv = SlateWebViewUnderEvent(event);
        gSlatePeekUpView = wv;
        if (wv) {
          gSlateLastGestureView = wv;
          gSlateLastGestureHost = wv.URL.host.lowercaseString ?: @"";
          gSlateLastGestureAt = gSlatePeekUpAt;
        }
        gSlatePeekUpScreenPoint = event.window
            ? [event.window convertPointToScreen:event.locationInWindow]
            : [NSEvent mouseLocation];
        gSlatePeekPressedSinceUp = NO;
        gSlatePeekUpSeq++;
        return event;
      }
      if (event.type == NSEventTypeKeyDown) {
        const NSEventModifierFlags cmdCtrl = NSEventModifierFlagCommand | NSEventModifierFlagControl;
        if ((event.modifierFlags & cmdCtrl) == 0) {
          NSResponder* resp = event.window.firstResponder;
          if ([resp isKindOfClass:[NSView class]]) {
            for (NSView* v = (NSView*)resp; v; v = v.superview) {
              if ([v isKindOfClass:[WKWebView class]]) {
                WKWebView* wv = (WKWebView*)v;
                gSlateLastGestureView = wv;
                gSlateLastGestureHost = wv.URL.host.lowercaseString ?: @"";
                gSlateLastGestureAt = CACurrentMediaTime();
                break;
              }
            }
          }
        }
        return event;
      }
      if (event.type == NSEventTypeRightMouseDown || event.type == NSEventTypeOtherMouseDown) {
        gSlatePeekPressedSinceUp = YES;
        return event;
      }
      return event;
    }];

    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification* note) {
      (void)note;
      for (WKWebView* wv in SlateLiveWebViews().allObjects) {
        SlatePushPeekConfigToWebView(wv);
      }
    }];
  });
}

static NSString* SlatePeekAndContextScriptSource(NSString* initialMod) {
  return [NSString stringWithFormat:@R"SLATEJS((() => {
    window.__slatePeekMod = '%@';
    const SVG_NS = 'http://www.w3.org/2000/svg';
    const XHTML_NS = 'http://www.w3.org/1999/xhtml';
    const PRESS_SLOP = 6;
    const linkUrl = (el) => {
      if (!el || el.nodeType !== 1) return null;
      const tag = (el.localName || '').toLowerCase();
      if (tag !== 'a' && tag !== 'area') return null;
      if (el.namespaceURI === SVG_NS) {
        const raw = el.getAttribute('href') ?? el.getAttributeNS('http://www.w3.org/1999/xlink', 'href');
        if (raw === null) return '';
        try { return new URL(raw, el.baseURI).href; } catch (_) { return ''; }
      }
      if (!el.hasAttribute('href')) return '';
      return el.href || '';
    };
    const linkAt = (e) => {
      const path = e.composedPath ? e.composedPath() : [];
      for (let i = 0; i < path.length; i++) {
        const node = path[i];
        if (!node || node === window || node === document || node.nodeType !== 1) continue;
        const url = linkUrl(node);
        if (url !== null) return { link: node, url, path };
      }
      return null;
    };
    const inEditable = (path) => {
      for (let i = 0; i < path.length; i++) {
        const node = path[i];
        if (!node || node === window || node === document || node.nodeType !== 1) continue;
        if (node.namespaceURI === XHTML_NS) return !!node.isContentEditable;
      }
      return false;
    };
    const isPeekable = (hit) =>
      !!hit && !!hit.url && !hit.link.hasAttribute('download') && /^https?:/i.test(hit.url) && !inEditable(hit.path);

    const postContext = (e) => {
      if (!e.isTrusted) return;
      const hit = linkAt(e);
      const href = (hit && hit.url && /^https?:/i.test(hit.url)) ? hit.url : '';
      try { window.webkit.messageHandlers.slateLinkContext.postMessage(href); } catch (_) {}
    };
    document.addEventListener('contextmenu', postContext, true);
    document.addEventListener('mousedown', (e) => {
      if (e.isTrusted && e.button === 2) postContext(e);
    }, true);

    const keyOf = (e) => {
      if (e.ctrlKey) return null;
      if (e.metaKey) return (e.altKey && !e.shiftKey) ? 'altMeta' : null;
      if (e.altKey) return e.shiftKey ? 'altShift' : 'alt';
      return e.shiftKey ? 'shift' : null;
    };

    let press = null;
    let peeked = null;

    window.addEventListener('mousedown', (e) => {
      press = null;
      peeked = null;
      if (!e.isTrusted || e.button !== 0) return;
      const hit = linkAt(e);
      if (!isPeekable(hit)) return;
      press = { link: hit.link, url: hit.url, x: e.clientX, y: e.clientY };
    }, true);

    window.addEventListener('mouseup', (e) => {
      const pressed = press;
      press = null;
      if (!pressed || !e.isTrusted || e.button !== 0) return;
      const key = keyOf(e);
      if (!key) return;
      const mod = window.__slatePeekMod || 'shift';
      const isPeek = (mod !== 'off' && key === mod);
      const isSplit = (key === 'altShift' || key === 'altMeta');
      if (!isPeek && !isSplit) return;
      const hit = linkAt(e);
      if (!hit || hit.link !== pressed.link || !isPeekable(hit)) return;
      if (Math.hypot(e.clientX - pressed.x, e.clientY - pressed.y) > PRESS_SLOP) return;
      peeked = { link: hit.link, stamp: e.timeStamp };
      try {
        window.webkit.messageHandlers.slatePeek.postMessage({
          url: hit.url,
          key,
          x: e.clientX,
          y: e.clientY
        });
      } catch (_) {}
    }, true);

    window.addEventListener('click', (e) => {
      const shown = peeked;
      if (!shown || !e.isTrusted) return;
      const path = e.composedPath ? e.composedPath() : [];
      if (Math.abs(e.timeStamp - shown.stamp) > 250 || !path.includes(shown.link)) return;
      peeked = null;
      e.preventDefault();
      e.stopImmediatePropagation();
    }, true);
  })();)SLATEJS", initialMod ?: @"shift"];
}

static BOOL SlateWebViewIsInFullscreen(WKWebView* webView) {
  if (!webView) return NO;
  // macOS 16+ public WKWebView.fullscreenState (0 = NotInFullscreen; 1/2/3 = Entering/In/Exiting)
  SEL fsStateSel = NSSelectorFromString(@"fullscreenState");
  if ([webView respondsToSelector:fsStateSel]) {
    NSInteger st = reinterpret_cast<NSInteger (*)(id, SEL)>(objc_msgSend)(webView, fsStateSel);
    if (st != 0) return YES;
  }
  for (NSString* selName in @[@"_isInFullscreen", @"isInFullscreen", @"_hasFullScreenWindow"]) {
    SEL s = NSSelectorFromString(selName);
    if ([webView respondsToSelector:s]) {
      if (reinterpret_cast<BOOL (*)(id, SEL)>(objc_msgSend)(webView, s)) return YES;
    }
  }
  // WebKit's native element/video fullscreen spawns a WKFullScreenWindow on top of the browser window.
  for (NSWindow* win in NSApp.windows) {
    if (!win.isVisible) continue;
    NSString* cls = NSStringFromClass(win.class);
    if ([cls containsString:@"FullScreen"] || [cls containsString:@"Fullscreen"]) {
      return YES;
    }
  }
  return NO;
}

@interface SlateWebNavigationDelegate : NSObject <WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler> {
  slate::PiPState pipState_;
}
@property (nonatomic, assign) slate::EngineEvents* events;
@property (nonatomic, weak) WKWebView* webView;
@property (nonatomic, strong) NSMutableDictionary<NSString*, NSDictionary*>* mediaFrames;
@property (nonatomic, assign) BOOL incognito;
@property (nonatomic, assign) BOOL inFullscreen;
@property (nonatomic, assign) BOOL pageThemeReported;
@property (nonatomic, strong) NSURL* imageMenuURL;
@property (nonatomic, strong) SlateFaviconRequest* faviconRequest;
@property (nonatomic) NSUInteger navigationGeneration;
@property (nonatomic, assign) uint64_t documentGeneration;
@property (nonatomic, assign) BOOL mediaPermissionRequested;
@property (nonatomic, assign) NSInteger activeDialogCount;
@property (nonatomic, assign) BOOL hasActiveMedia;
@property (nonatomic, assign) BOOL pageMuted;
@property (nonatomic, assign) uint64_t protectionInspectSeq;
@property (nonatomic, copy) NSURL* typedFileURL;
- (slate::ProtectionSignals)buildBaseProtectionSignals;
- (void)emitBaseProtectionSignals;
- (void)inspectProtectionAsync;
@end

static NSString* const kSlateDirtyFormWatchJs = @R"JS(
(function() {
  if (window.__slateDirtyWatch) return;
  window.__slateDirtyWatch = true;
  window.__slateHasDirtyInput = false;
  var mark = function(e) {
    var t = e && e.target;
    if (!t) return;
    var tag = t.tagName;
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || t.isContentEditable) {
      window.__slateHasDirtyInput = true;
    }
  };
  document.addEventListener('input', mark, { passive: true, capture: true });
  document.addEventListener('change', mark, { passive: true, capture: true });
})();
)JS";

static NSString* const kSlateInspectProtectionJs = @R"JS(
(function() {
  try {
    var dirtyForm = !!window.__slateHasDirtyInput;
    if (!dirtyForm) {
      var ae = document.activeElement;
      if (ae && (ae.tagName === 'TEXTAREA' || ae.isContentEditable ||
          (ae.tagName === 'INPUT' && ae.type !== 'hidden' && ae.type !== 'button' && ae.type !== 'submit' && ae.type !== 'reset' && ae.value && ae.value.length > 0))) {
        dirtyForm = true;
      }
    }
    if (!dirtyForm) {
      var tas = document.getElementsByTagName('textarea');
      for (var i = 0; i < tas.length && i < 64; i++) {
        if (tas[i].value !== tas[i].defaultValue && tas[i].value.length > 0) { dirtyForm = true; break; }
      }
    }
    if (!dirtyForm) {
      var ins = document.getElementsByTagName('input');
      for (var j = 0; j < ins.length && j < 128; j++) {
        var el = ins[j];
        var t = (el.type || 'text').toLowerCase();
        if (t === 'hidden' || t === 'submit' || t === 'button' || t === 'reset' || t === 'image') continue;
        if (t === 'checkbox' || t === 'radio') {
          if (el.checked !== el.defaultChecked) { dirtyForm = true; break; }
        } else if (el.value !== el.defaultValue && el.value.length > 0) {
          dirtyForm = true; break;
        }
      }
    }
    var activeMedia = false;
    var vids = document.querySelectorAll('video,audio');
    for (var k = 0; k < vids.length && k < 32; k++) {
      var m = vids[k];
      if ((!m.paused && !m.ended && m.readyState > 0) || !!m.srcObject) {
        activeMedia = true; break;
      }
    }
    return { form: dirtyForm, media: activeMedia };
  } catch (e) {
    return null;
  }
})();
)JS";

static void SlateApplyNativePageMute(WKWebView* webView, BOOL muted) {
  if (!webView) return;
  SEL setMutedSel = NSSelectorFromString(@"_setPageMuted:");
  if (![webView respondsToSelector:setMutedSel]) return;
  NSUInteger state = 0;
  SEL getMutedSel = NSSelectorFromString(@"_mediaMutedState");
  if ([webView respondsToSelector:getMutedSel]) {
    state = reinterpret_cast<NSUInteger (*)(id, SEL)>(objc_msgSend)(webView, getMutedSel);
  }
  const NSUInteger next = muted ? (state | 1UL) : (state & ~1UL);
  if (next != state || muted) {
    reinterpret_cast<void (*)(id, SEL, NSUInteger)>(objc_msgSend)(webView, setMutedSel, next);
  }
}

@implementation SlateWebNavigationDelegate

- (slate::ProtectionSignals)buildBaseProtectionSignals {
  slate::ProtectionSignals signals;
  signals.document_generation = self.documentGeneration ? self.documentGeneration : 1;
  signals.observed = true;
  signals.loading = self.webView ? self.webView.isLoading : true;
  signals.uncertain = (self.webView == nil);
  signals.media_permission_requested = self.mediaPermissionRequested;
  signals.dialog = (self.activeDialogCount > 0);
  signals.media_elements = self.hasActiveMedia;
  if (@available(macOS 12.0, *)) {
    if (self.webView && (self.webView.cameraCaptureState != WKMediaCaptureStateNone ||
                         self.webView.microphoneCaptureState != WKMediaCaptureStateNone)) {
      signals.capture = true;
    }
  }
  if (self.webView) {
    for (SlateDownloadItem* dl in [SlateDownloadManager sharedManager].activeDownloads) {
      if (dl.sourceWebView == self.webView) {
        signals.download = true;
        break;
      }
    }
  }
  signals.observed_at = std::chrono::steady_clock::now();
  return signals;
}

- (void)emitBaseProtectionSignals {
  if (!self.events || !self.events->protection_changed) return;
  self.events->protection_changed([self buildBaseProtectionSignals]);
}

- (void)inspectProtectionAsync {
  if (!self.events || !self.events->protection_changed) return;
  slate::ProtectionSignals base = [self buildBaseProtectionSignals];
  if (!self.webView || base.loading || base.capture || base.download ||
      base.dialog || base.media_permission_requested || base.media_elements) {
    self.events->protection_changed(base);
    return;
  }
  const uint64_t gen = base.document_generation;
  const uint64_t seq = ++self.protectionInspectSeq;
  __block BOOL settled = NO;
  __weak SlateWebNavigationDelegate* weakSelf = self;

  // Fail-closed watchdog: if the renderer does not respond within 1.5s, mark uncertain so
  // policy-driven unloading never destroys a hung or opaque page.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1500LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    SlateWebNavigationDelegate* s = weakSelf;
    if (settled || !s || !s.events || !s.events->protection_changed) return;
    if (s.protectionInspectSeq != seq || (s.documentGeneration ? s.documentGeneration : 1) != gen) return;
    settled = YES;
    slate::ProtectionSignals timeoutSig = [s buildBaseProtectionSignals];
    timeoutSig.document_generation = gen;
    timeoutSig.uncertain = true;
    timeoutSig.observed_at = std::chrono::steady_clock::now();
    s.events->protection_changed(timeoutSig);
  });

  void (^handleResult)(id, NSError*) = ^(id result, NSError* error) {
    SlateWebNavigationDelegate* s = weakSelf;
    if (settled || !s || !s.events || !s.events->protection_changed) return;
    if (s.protectionInspectSeq != seq || (s.documentGeneration ? s.documentGeneration : 1) != gen) return;
    settled = YES;
    slate::ProtectionSignals signals = [s buildBaseProtectionSignals];
    signals.document_generation = gen;
    if (error || ![result isKindOfClass:[NSDictionary class]]) {
      signals.uncertain = true;
    } else {
      NSDictionary* dict = (NSDictionary*)result;
      signals.form_controls = [dict[@"form"] boolValue];
      signals.media_elements = signals.media_elements || [dict[@"media"] boolValue];
      signals.uncertain = false;
    }
    signals.observed_at = std::chrono::steady_clock::now();
    s.events->protection_changed(signals);
  };

  if (@available(macOS 11.0, *)) {
    [self.webView evaluateJavaScript:kSlateInspectProtectionJs
                             inFrame:nil
                      inContentWorld:[WKContentWorld defaultClientWorld]
                   completionHandler:handleResult];
  } else {
    [self.webView evaluateJavaScript:kSlateInspectProtectionJs completionHandler:handleResult];
  }
}

- (void)startImageDownloadToDirectory:(NSString*)directory filename:(NSString*)filename {
  WKWebView* webView = self.webView;
  NSURL* imageURL = self.imageMenuURL;
  if (!webView || !imageURL) return;
  NSURLRequest* request = [NSURLRequest requestWithURL:imageURL];
  if (@available(macOS 11.3, *)) {
    [webView startDownloadUsingRequest:request completionHandler:^(WKDownload* download) {
      if (!download) return;
      SlateDownloadManager* manager = [SlateDownloadManager sharedManager];
      [manager registerDownload:download forWebView:webView
             requestedFilename:filename inDirectory:directory];
      download.delegate = manager;
    }];
  }
}

- (void)saveImage:(id)sender {
  [self startImageDownloadToDirectory:nil filename:nil];
}

- (void)copyImageAddress:(id)sender {
  if (!self.imageMenuURL) return;
  NSPasteboard* pasteboard = [NSPasteboard generalPasteboard];
  [pasteboard clearContents];
  [pasteboard setString:self.imageMenuURL.absoluteString forType:NSPasteboardTypeString];
}

- (void)saveImageAs:(id)sender {
  WKWebView* webView = self.webView;
  NSURL* imageURL = self.imageMenuURL;
  if (!webView || !imageURL) return;
  NSSavePanel* panel = [NSSavePanel savePanel];
  panel.nameFieldStringValue = imageURL.lastPathComponent.pathExtension.length
    ? imageURL.lastPathComponent : @"image";
  panel.directoryURL = [NSURL fileURLWithPath:[SlateDownloadManager sharedManager].downloadsDirectory isDirectory:YES];
  __weak SlateWebNavigationDelegate* weakSelf = self;
  [panel beginSheetModalForWindow:webView.window completionHandler:^(NSModalResponse result) {
    SlateWebNavigationDelegate* strongSelf = weakSelf;
    if (result != NSModalResponseOK || !strongSelf || !panel.URL.isFileURL ||
        ![strongSelf.imageMenuURL isEqual:imageURL]) return;
    [strongSelf startImageDownloadToDirectory:panel.URL.URLByDeletingLastPathComponent.path
                                    filename:panel.URL.lastPathComponent];
  }];
}

- (void)showImageMenuForURL:(NSURL*)imageURL {
  WKWebView* webView = self.webView;
  if (!webView.window) return;
  self.imageMenuURL = imageURL;
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Image"];
  NSMenuItem* save = [[NSMenuItem alloc] initWithTitle:@"Save Image" action:@selector(saveImage:) keyEquivalent:@""];
  save.target = self;
  [menu addItem:save];
  NSMenuItem* saveAs = [[NSMenuItem alloc] initWithTitle:@"Save Image As…" action:@selector(saveImageAs:) keyEquivalent:@""];
  saveAs.target = self;
  [menu addItem:saveAs];
  [menu addItem:NSMenuItem.separatorItem];
  NSMenuItem* copyAddress = [[NSMenuItem alloc] initWithTitle:@"Copy Image Address" action:@selector(copyImageAddress:) keyEquivalent:@""];
  copyAddress.target = self;
  [menu addItem:copyAddress];
  NSPoint windowPoint = [webView.window convertPointFromScreen:[NSEvent mouseLocation]];
  NSPoint viewPoint = [webView convertPoint:windowPoint fromView:nil];
  [menu popUpMenuPositioningItem:nil atLocation:viewPoint inView:webView];
}

- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(WKNavigation *)navigation {
  [SlatePasswordServices.shared navigating:webView];
  [self.faviconRequest cancel];
  self.faviconRequest = nil;
  ++self.navigationGeneration;
  [self.mediaFrames removeAllObjects];
  pipState_.clear_frames();
  if (self.inFullscreen) {
    self.inFullscreen = NO;
    if (self.events && self.events->fullscreen_changed) self.events->fullscreen_changed(false);
  }
  self.pageThemeReported = NO;
  if (self.pageMuted) SlateApplyNativePageMute(webView, YES);
  fprintf(stderr, "SLATE_NAV_START url=%s\n", webView.URL.absoluteString.UTF8String ?: "nil");
  NSAppearance* curApp = NSApp.effectiveAppearance;
  const BOOL isDarkApp = [curApp.name isEqualToString:NSAppearanceNameDarkAqua] ||
    [[curApp bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
  NSColor* webBg = isDarkApp ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0] : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
  if (@available(macOS 12.0, *)) {
    webView.underPageBackgroundColor = webBg;
  }
  webView.layer.backgroundColor = webBg.CGColor;
  if (self.events && self.events->loading_changed) {
    self.events->loading_changed(true, 0.1);
  }
}

- (void)webView:(WKWebView *)webView didCommitNavigation:(WKNavigation *)navigation {
  self.documentGeneration = (self.documentGeneration ? self.documentGeneration : 1) + 1;
  self.mediaPermissionRequested = NO;
  self.hasActiveMedia = NO;
  self.pageThemeReported = NO;
  if (self.pageMuted) SlateApplyNativePageMute(webView, YES);
  if (self.events && self.events->theme_color_changed) {
    BOOL reportedNative = NO;
    if (@available(macOS 12.0, *)) {
      if (webView.themeColor) {
        NSColor* srgb = [webView.themeColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (srgb) {
          CGFloat r = 0, g = 0, b = 0, a = 0;
          [srgb getRed:&r green:&g blue:&b alpha:&a];
          if (a >= 0.85) {
            char hex[10];
            snprintf(hex, sizeof(hex), "#%02x%02x%02x", (int)lround(r * 255.0), (int)lround(g * 255.0), (int)lround(b * 255.0));
            self.events->theme_color_changed(hex);
            reportedNative = YES;
          }
        }
      }
    }
    if (!reportedNative) {
      self.events->theme_color_changed("");
    }
  }
  if (self.events && self.events->protection_changed) {
    slate::ProtectionSignals sig = [self buildBaseProtectionSignals];
    sig.loading = true;
    sig.uncertain = true;
    self.events->protection_changed(sig);
  }
  [SlatePasswordServices.shared navigated:webView];
  fprintf(stderr, "SLATE_NAV_COMMIT url=%s\n", webView.URL.absoluteString.UTF8String ?: "nil");
  slate::WebKitShields::Shared().InjectStreamingProtection(webView);
  dispatch_async(dispatch_get_main_queue(), ^{
    [SlatePDFOverlay checkAndConfigureForWebView:webView];
  });
  if (self.events) {
    if (self.events->address_changed && webView.URL) {
      self.events->address_changed(webView.URL.absoluteString.UTF8String ?: "");
    }
    if (self.events->navigation_changed) {
      self.events->navigation_changed(webView.canGoBack, webView.canGoForward);
    }
    if (self.events->loading_changed) {
      self.events->loading_changed(true, webView.estimatedProgress);
    }
    if (self.events->sign_in_settled) {
      self.events->sign_in_settled(true);
    }
  }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
  fprintf(stderr, "SLATE_NAV_FINISH url=%s title=%s\n",
          webView.URL.absoluteString.UTF8String ?: "nil",
          webView.title.UTF8String ?: "nil");
  // Prevent a single tab from piling up 5-20 frozen SPA snapshots (200-600 MB) in BFCache.
  if (webView.backForwardList.backList.count >= 2) {
    SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
    if ([webView respondsToSelector:clearBfcSel]) {
      reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(webView, clearBfcSel);
    }
  }
  slate::WebKitShields::Shared().InjectStreamingProtection(webView);
  dispatch_async(dispatch_get_main_queue(), ^{
    [SlatePDFOverlay checkAndConfigureForWebView:webView];
  });
  if (self.pageMuted) SlateApplyNativePageMute(webView, YES);
  if (self.events) {
    if (self.events->loading_changed) {
      self.events->loading_changed(false, 1.0);
    }
    if (self.events->title_changed && webView.title) {
      self.events->title_changed(webView.title.UTF8String ?: "");
    }
    if (self.events->address_changed && webView.URL) {
      self.events->address_changed(webView.URL.absoluteString.UTF8String ?: "");
    }
    if (self.events->navigation_changed) {
      self.events->navigation_changed(webView.canGoBack, webView.canGoForward);
    }
    if (self.events->protection_changed) {
      [self inspectProtectionAsync];
    }
    if (!self.pageThemeReported && webView && ![webView.URL.absoluteString isEqualToString:@"about:blank"]) {
      // Ensure BFCache restores and instant client navigations always re-emit the page color.
      if (@available(macOS 11.0, *)) {
        [webView evaluateJavaScript:@"if (typeof window.__slateReportTheme === 'function') window.__slateReportTheme(true);"
                            inFrame:nil
                     inContentWorld:[WKContentWorld defaultClientWorld]
                  completionHandler:nil];
      }
    }
    if (self.events->favicon_changed && webView.URL && ![webView.URL.absoluteString isEqualToString:@"about:blank"]) {
      NSString* js = @"(function() {"
        "var links = Array.prototype.slice.call(document.querySelectorAll('link[rel]'));"
        "var items = [];"
        "for (var i = 0; i < links.length; i++) {"
          "var el = links[i];"
          "var rel = (el.getAttribute('rel') || '').toLowerCase();"
          "if (rel.indexOf('icon') === -1 || rel.indexOf('mask-icon') !== -1) continue;"
          "var href = el.href;"
          "if (!href || !/^https?:\\/\\//i.test(href)) continue;"
          "var type = (el.getAttribute('type') || '').toLowerCase();"
          "var path = href.split('?')[0].split('#')[0].toLowerCase();"
          "var isSvg = type.indexOf('svg') !== -1 || path.endsWith('.svg');"
          "if (isSvg) continue;"
          "var isApple = rel.indexOf('apple-touch-icon') !== -1;"
          "var isPng = type.indexOf('png') !== -1 || path.endsWith('.png');"
          "var isIco = type.indexOf('icon') !== -1 || path.endsWith('.ico');"
          "var media = (el.getAttribute('media') || '').trim();"
          "var mediaMatch = !media || (window.matchMedia && window.matchMedia(media).matches);"
          "var sizes = (el.getAttribute('sizes') || '').toLowerCase();"
          "var bestDim = 0;"
          "var m = sizes.match(/(\\d+)x(\\d+)/g);"
          "if (m) { for (var j = 0; j < m.length; j++) { var d = parseInt(m[j], 10) || 0; if (d > bestDim) bestDim = d; } }"
          "var score = 0;"
          "if (mediaMatch) score += 1000;"
          "if (isPng) score += 300; else if (isIco) score += 150; else score += 200;"
          "if (!isApple) score += 120;"
          "if (bestDim >= 32 && bestDim <= 192) score += 80 - Math.abs(bestDim - 64) * 0.1;"
          "else if (bestDim > 192) score += 40;"
          "items.push({ href: href, score: score, order: i });"
        "}"
        "items.sort(function(a, b) { return (b.score - a.score) || (a.order - b.order); });"
        "var out = [];"
        "for (var k = 0; k < items.length; k++) {"
          "if (out.indexOf(items[k].href) === -1) out.push(items[k].href);"
        "}"
        "if (window.location && window.location.origin && /^https?:\\/\\//i.test(window.location.origin)) {"
          "var ico = window.location.origin + '/favicon.ico';"
          "if (out.indexOf(ico) === -1) out.push(ico);"
          "var apple = window.location.origin + '/apple-touch-icon.png';"
          "if (out.indexOf(apple) === -1) out.push(apple);"
        "}"
        "return out.slice(0, 6);"
      "})()";
      __weak SlateWebNavigationDelegate* weakNav = self;
      const NSUInteger generation = self.navigationGeneration;
      [webView evaluateJavaScript:js completionHandler:^(id result, NSError *error) {
        SlateWebNavigationDelegate* nav = weakNav;
        if (!nav || !nav.events || nav.navigationGeneration != generation || error) return;
        NSMutableArray<NSURL*>* urls = [NSMutableArray array];
        if ([result isKindOfClass:NSArray.class]) {
          for (id entry in (NSArray*)result) {
            if (![entry isKindOfClass:NSString.class] || ![(NSString*)entry length]) continue;
            NSURL* u = [NSURL URLWithString:(NSString*)entry];
            if (u) [urls addObject:u];
          }
        } else if ([result isKindOfClass:NSString.class] && [(NSString*)result length]) {
          NSURL* u = [NSURL URLWithString:(NSString*)result];
          if (u) [urls addObject:u];
        }
        if (!urls.count) return;
        [nav.faviconRequest cancel];
        nav.faviconRequest = [[SlateFaviconLoader sharedLoader] loadURLs:urls
          private:nav.incognito completion:^(NSData* png) {
            SlateWebNavigationDelegate* current = weakNav;
            if (!current || !current.events || current.navigationGeneration != generation) return;
            if (current.events->favicon_changed)
              current.events->favicon_changed(std::string((const char*)png.bytes, png.length));
          }];
      }];
    }
  }
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  fprintf(stderr, "SLATE_NAV_FAIL url=%s error=%s\n",
          webView.URL.absoluteString.UTF8String ?: "nil",
          error.localizedDescription.UTF8String ?: "unknown");
  if (self.events && self.events->loading_changed) {
    self.events->loading_changed(false, 0.0);
  }
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  fprintf(stderr, "SLATE_NAV_FAIL_PROVISIONAL url=%s domain=%s code=%ld desc=%s userinfo=%s\n",
          webView.URL.absoluteString.UTF8String ?: "nil",
          error.domain.UTF8String ?: "nil",
          (long)error.code,
          error.localizedDescription.UTF8String ?: "nil",
          error.userInfo.description.UTF8String ?: "nil");
  if (self.events && self.events->loading_changed) {
    self.events->loading_changed(false, 0.0);
  }
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
  NSURL* targetUrl = navigationAction.request.URL;
  NSString* urlStr = targetUrl.absoluteString;
  NSString* scheme = targetUrl.scheme.lowercaseString;
  fprintf(stderr, "SLATE_NAV_DECIDE_POLICY targetFrame=%p url=%s\n",
          navigationAction.targetFrame, urlStr.UTF8String ?: "nil");
  if (navigationAction.shouldPerformDownload) {
    fprintf(stderr, "SLATE_DOWNLOAD_ACTION url=%s\n", urlStr.UTF8String ?: "nil");
    decisionHandler(WKNavigationActionPolicyDownload);
    return;
  }

  // Security: Disallow remote web content from navigating to local file:// resources
  if (targetUrl.isFileURL) {
    if (!webView.URL.isFileURL && !(navigationAction.targetFrame.isMainFrame && [targetUrl isEqual:self.typedFileURL])) {
      fprintf(stderr, "SLATE_BLOCKED_LOCAL_FILE_NAV\n");
      decisionHandler(WKNavigationActionPolicyCancel);
      return;
    }
  }

  if(navigationAction.targetFrame.isMainFrame) self.typedFileURL=nil;

  // Security: Disallow dangerous / malicious / network-shell schemes
  static NSSet<NSString*>* kBlockedExternalSchemes = nil;
  static dispatch_once_t kBlockedSchemesOnce;
  dispatch_once(&kBlockedSchemesOnce, ^{
    kBlockedExternalSchemes = [NSSet setWithArray:@[
      @"javascript", @"applescript", @"osascript", @"terminal", @"vbscript", @"diskcopy",
      @"smb", @"afp", @"nfs", @"ftp", @"sftp", @"ssh", @"telnet", @"vnc", @"rdp",
      @"ldap", @"itms-services", @"search-ms", @"ms-msdt", @"shell", @"rlogin",
      @"x-man-page", @"man", @"help"
    ]];
  });
  if (!scheme.length || [kBlockedExternalSchemes containsObject:scheme]) {
    decisionHandler(WKNavigationActionPolicyCancel);
    return;
  }

  // Security: Handle safe external schemes only when explicitly activated by user click
  if ([scheme isEqualToString:@"mailto"] || [scheme isEqualToString:@"tel"]) {
    if (navigationAction.navigationType == WKNavigationTypeLinkActivated) {
      [[NSWorkspace sharedWorkspace] openURL:targetUrl];
    }
    decisionHandler(WKNavigationActionPolicyCancel);
    return;
  }

  // Internal slate:// pages (e.g. slate://history): allow only main-frame user/internal loads
  if ([scheme isEqualToString:@"slate"]) {
    BOOL allowed = navigationAction.targetFrame.isMainFrame &&
      (navigationAction.navigationType == WKNavigationTypeOther ||
       [webView.URL.scheme.lowercaseString isEqualToString:@"slate"]);
    decisionHandler(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
    return;
  }

  // External application deep links (e.g. figma://, slack://, linear://, zoommtg://, vscode://):
  // Never silently launch external apps from web content — verify an installed macOS app handles
  // the scheme and ask the user with a native confirmation sheet (Safari/Chrome pattern).
  if (![scheme isEqualToString:@"http"] &&
      ![scheme isEqualToString:@"https"] &&
      ![scheme isEqualToString:@"about"] &&
      ![scheme isEqualToString:@"blob"] &&
      ![scheme isEqualToString:@"data"] &&
      ![scheme isEqualToString:@"webkit-extension"] &&
      ![scheme isEqualToString:@"safari-web-extension"] &&
      ![scheme isEqualToString:@"chrome-extension"] &&
      !targetUrl.isFileURL) {
    decisionHandler(WKNavigationActionPolicyCancel);
    NSURL* appURL = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenURL:targetUrl];
    if (!appURL) {
      fprintf(stderr, "SLATE_BLOCKED_EXTERNAL_SCHEME scheme=%s (no handler)\n", scheme.UTF8String ?: "nil");
      return;
    }
    // Never hand off a deep link to a terminal/script runner even if registered for a custom scheme.
    NSString* appName = [[NSFileManager defaultManager] displayNameAtPath:appURL.path];
    if (!appName.length) appName = appURL.URLByDeletingPathExtension.lastPathComponent ?: scheme;
    NSString* lowerApp = appName.lowercaseString;
    if ([lowerApp isEqualToString:@"terminal"] || [lowerApp isEqualToString:@"script editor"] ||
        [lowerApp isEqualToString:@"automator"]) {
      fprintf(stderr, "SLATE_BLOCKED_EXTERNAL_SCHEME scheme=%s (disallowed app=%s)\n",
              scheme.UTF8String ?: "nil", appName.UTF8String ?: "nil");
      return;
    }
    static BOOL sExternalAppPromptActive = NO;
    if (sExternalAppPromptActive) return;
    sExternalAppPromptActive = YES;
    NSString* pageHost = webView.URL.host.length ? webView.URL.host : @"This page";
    NSWindow* hostWindow = webView.window ?: NSApp.keyWindow;
    dispatch_async(dispatch_get_main_queue(), ^{
      NSAlert* alert = [[NSAlert alloc] init];
      alert.alertStyle = NSAlertStyleInformational;
      alert.messageText = [NSString stringWithFormat:@"Open %@?", appName];
      alert.informativeText = [NSString stringWithFormat:@"%@ wants to open this application.", pageHost];
      [alert addButtonWithTitle:[NSString stringWithFormat:@"Open %@", appName]];
      [alert addButtonWithTitle:@"Cancel"];
      void (^finish)(NSModalResponse) = ^(NSModalResponse resp) {
        sExternalAppPromptActive = NO;
        if (resp == NSAlertFirstButtonReturn) {
          [[NSWorkspace sharedWorkspace] openURL:targetUrl];
        }
      };
      if (hostWindow) {
        [alert beginSheetModalForWindow:hostWindow completionHandler:finish];
      } else {
        finish([alert runModal]);
      }
    });
    return;
  }

  // Ad & Tracker Blocking: Cancel navigation for third-party ad iframes when shields are active
  if (navigationAction.targetFrame != nil && !navigationAction.targetFrame.isMainFrame) {
    if (slate::WebKitShields::Shared().IsEnabledForIncognito(self.incognito)) {
      NSString* reqHost = targetUrl.host.lowercaseString;
      if (slate::WebKitShields::Shared().IsAdOrTrackerHost(reqHost)) {
        fprintf(stderr, "SLATE_BLOCKED_AD_SUBFRAME host=%s\n", reqHost.UTF8String ?: "nil");
        decisionHandler(WKNavigationActionPolicyCancel);
        return;
      }
    }
  }

  // Link Peek & Split View fallback: handles modifier-click or cross-site clicks from pinned tabs
  // if not already intercepted by the capture-phase page script.
  if (navigationAction.navigationType == WKNavigationTypeLinkActivated &&
      ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) &&
      self.events) {
    const NSEventModifierFlags mods = navigationAction.modifierFlags & kSlatePeekModMask;
    const NSEventModifierFlags peekFlag = SlatePeekModifierFlag();
    const BOOL isPeekMod = (peekFlag != 0 && mods == peekFlag);
    const BOOL isSplitMod = (mods == (NSEventModifierFlagOption | NSEventModifierFlagShift)) ||
                            (mods == (NSEventModifierFlagOption | NSEventModifierFlagCommand));
    const BOOL isExternalPinned = (mods == 0) && self.events->should_peek_external_link &&
                                  self.events->should_peek_external_link(urlStr.UTF8String ?: "",
                                                                         webView.URL.absoluteString.UTF8String ?: "");
    if (isSplitMod && self.events->split_link_requested) {
      self.events->split_link_requested(urlStr.UTF8String ?: "");
      decisionHandler(WKNavigationActionPolicyCancel);
      return;
    }
    if ((isPeekMod || isExternalPinned) && self.events->peek_link_requested) {
      const BOOL alreadyHandled = isPeekMod && (gSlatePeekUpView == webView) &&
                                  (gSlatePeekUpSeq == gSlatePeekUsedSeq) &&
                                  (gSlatePeekUpAt >= 0.0 && (CACurrentMediaTime() - gSlatePeekUpAt) < 0.5);
      if (!alreadyHandled) {
        const NSPoint screenPt = (gSlatePeekUpView == webView && gSlatePeekUpAt >= 0.0 &&
                                  (CACurrentMediaTime() - gSlatePeekUpAt) < 1.5)
            ? gSlatePeekUpScreenPoint
            : [NSEvent mouseLocation];
        self.events->peek_link_requested(urlStr.UTF8String ?: "", screenPt.x, screenPt.y);
      }
      decisionHandler(WKNavigationActionPolicyCancel);
      return;
    }
    const BOOL isMiddleClick = (navigationAction.buttonNumber == 2);
    const BOOL isCmdClick = (mods == NSEventModifierFlagCommand) ||
                            (mods == (NSEventModifierFlagCommand | NSEventModifierFlagShift));
    if ((isMiddleClick || isCmdClick) && self.events->open_link_in_tab) {
      const BOOL openInBackground = (mods & NSEventModifierFlagShift) == 0;
      self.events->open_link_in_tab(urlStr.UTF8String ?: "", openInBackground);
      decisionHandler(WKNavigationActionPolicyCancel);
      return;
    }
  }

  if (navigationAction.targetFrame != nil && navigationAction.targetFrame.isMainFrame) {
    slate::WebKitShields::Shared().UpdateControllerForURL(webView.configuration.userContentController, targetUrl);
  }

  decisionHandler(WKNavigationActionPolicyAllow);
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)navigationResponse decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler {
  if ([navigationResponse.response isKindOfClass:[NSHTTPURLResponse class]]) {
    NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)navigationResponse.response;
    NSString *disposition = [httpResponse valueForHTTPHeaderField:@"Content-Disposition"];
    if (disposition && [disposition localizedCaseInsensitiveContainsString:@"attachment"]) {
      fprintf(stderr, "SLATE_DOWNLOAD_ATTACHMENT url=%s disposition=%s\n",
              navigationResponse.response.URL.absoluteString.UTF8String ?: "nil",
              disposition.UTF8String ?: "nil");
      decisionHandler(WKNavigationResponsePolicyDownload);
      return;
    }
  }
  NSString* mime = navigationResponse.response.MIMEType.lowercaseString;
  if ([mime isEqualToString:@"application/pdf"] || [mime isEqualToString:@"text/pdf"] || [navigationResponse.response.URL.path.lowercaseString hasSuffix:@".pdf"]) {
    decisionHandler(WKNavigationResponsePolicyAllow);
    return;
  }
  if (!navigationResponse.canShowMIMEType) {
    fprintf(stderr, "SLATE_DOWNLOAD_MIME url=%s mime=%s\n",
            navigationResponse.response.URL.absoluteString.UTF8String ?: "nil",
            navigationResponse.response.MIMEType.UTF8String ?: "nil");
    decisionHandler(WKNavigationResponsePolicyDownload);
    return;
  }
  decisionHandler(WKNavigationResponsePolicyAllow);
}

- (void)attachDownload:(WKDownload *)download forWebView:(WKWebView *)webView source:(const char *)source {
  if (!download) return;
  fprintf(stderr, "SLATE_DOWNLOAD_STARTED %s url=%s\n",
          source ?: "unknown",
          download.originalRequest.URL.absoluteString.UTF8String ?: "nil");
  SlateDownloadManager *manager = [SlateDownloadManager sharedManager];
  // Register BEFORE assigning delegate so decideDestinationUsingResponse: always finds the item
  // even when WebKit invokes the delegate synchronously upon assignment.
  [manager registerDownload:download forWebView:webView];
  download.delegate = manager;
  [self emitBaseProtectionSignals];
}

- (void)webView:(WKWebView *)webView navigationResponse:(WKNavigationResponse *)navigationResponse didBecomeDownload:(WKDownload *)download {
  (void)navigationResponse;
  [self attachDownload:download forWebView:webView source:"response"];
}

- (void)webView:(WKWebView *)webView navigationAction:(WKNavigationAction *)navigationAction didBecomeDownload:(WKDownload *)download {
  (void)navigationAction;
  [self attachDownload:download forWebView:webView source:"action"];
}

// Private WebKit delegate hook for "Download Linked File" from the native context menu.
- (void)_webView:(WKWebView *)webView contextMenuDidCreateDownload:(WKDownload *)download {
  [self attachDownload:download forWebView:webView source:"context_menu"];
}


// WKUIDelegate: Handle window.open popups
- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
   forNavigationAction:(WKNavigationAction *)navigationAction
        windowFeatures:(WKWindowFeatures *)windowFeatures {
  NSURL* url = navigationAction.request.URL;
  NSString* urlStr = url.absoluteString;
  fprintf(stderr, "SLATE_CREATE_WEBVIEW targetFrame=%p url=%s navType=%ld download=%d\n",
          navigationAction.targetFrame,
          urlStr.UTF8String ?: "nil",
          (long)navigationAction.navigationType,
          navigationAction.shouldPerformDownload ? 1 : 0);

  if (navigationAction.shouldPerformDownload) {
    if (@available(macOS 11.3, *)) {
      __weak SlateWebNavigationDelegate* weakSelf = self;
      [webView startDownloadUsingRequest:navigationAction.request completionHandler:^(WKDownload *download) {
        [weakSelf attachDownload:download forWebView:webView source:"popup_action"];
      }];
      return nil;
    }
  }

  // Block ad-network popups & popunders when Slate Shields is active on the opener page.
  {
    const bool isIncog = !webView.configuration.websiteDataStore.isPersistent;
    const std::string openerHost = webView.URL.host ? webView.URL.host.UTF8String : "";
    auto& shields = slate::WebKitShields::Shared();
    if (shields.IsEnabledForIncognito(isIncog) && (openerHost.empty() || shields.IsSiteEnabled(openerHost))) {
      NSString* targetHost = url.host.lowercaseString ?: @"";
      NSString* targetPath = url.path ?: @"";
      const BOOL isNovaPromoRedirect =
          ([targetHost isEqualToString:@"novahd.cc"] || [targetHost hasSuffix:@".novahd.cc"]) &&
          [targetPath hasPrefix:@"/r/"];
      if (isNovaPromoRedirect || (targetHost.length && shields.IsAdOrTrackerHost(targetHost))) {
        fprintf(stderr, "SLATE_SHIELD_BLOCKED_POPUP url=%s\n", urlStr.UTF8String ?: "nil");
        return nil;
      }
    }
  }

  // Smart Pop-up Blocker Gatekeeper:
  // Allow pop-ups when (a) pop-up blocking is disabled globally, (b) the opener site or source
  // iframe host is explicitly allowed, or (c) the pop-up was triggered by a direct user gesture
  // (including async fetch() -> window.open() flows within a 3.5s same-site grace window).
  // Unsolicited/automatic pop-ups are blocked and reported so the user can allow the site in 1 click.
  {
    NSString* openerHostNS = webView.URL.host ?: @"";
    NSString* sourceFrameHostNS = navigationAction.sourceFrame.request.URL.host ?: @"";
    const BOOL siteAllowed =
        ![SlatePrivacySecurity blockPopupsEnabled] ||
        [SlatePrivacySecurity popupsAllowedForHost:openerHostNS] ||
        (sourceFrameHostNS.length > 0 && [SlatePrivacySecurity popupsAllowedForHost:sourceFrameHostNS]);
    BOOL isUserInitiated =
        (navigationAction.navigationType == WKNavigationTypeLinkActivated ||
         navigationAction.navigationType == WKNavigationTypeFormSubmitted);
    if (!isUserInitiated) {
      SEL userInitSel = NSSelectorFromString(@"_isUserInitiated");
      if ([navigationAction respondsToSelector:userInitSel]) {
        isUserInitiated = reinterpret_cast<BOOL (*)(id, SEL)>(objc_msgSend)(navigationAction, userInitSel);
      }
    }
    if (!isUserInitiated && gSlateLastGestureView == webView && gSlateLastGestureAt >= 0.0) {
      const CFTimeInterval dt = CACurrentMediaTime() - gSlateLastGestureAt;
      if (dt >= 0.0 && dt < 8.0) {
        const BOOL hostMatches =
            (!openerHostNS.length && !gSlateLastGestureHost.length) ||
            SlateSameSiteDomain(gSlateLastGestureHost, openerHostNS) ||
            (sourceFrameHostNS.length > 0 && SlateSameSiteDomain(gSlateLastGestureHost, sourceFrameHostNS));
        if (hostMatches) {
          isUserInitiated = YES;
        }
      }
    }
    if (!siteAllowed && !isUserInitiated) {
      NSString* reportHost = openerHostNS.length ? openerHostNS : sourceFrameHostNS;
      fprintf(stderr, "SLATE_POPUP_BLOCKED opener=%s url=%s\n",
              reportHost.UTF8String ?: "", urlStr.UTF8String ?: "about:blank");
      if (self.events && self.events->popup_blocked) {
        self.events->popup_blocked(reportHost.UTF8String ?: "", urlStr.UTF8String ?: "");
      }
      return nil;
    }
  }

  // Link Peek & Split View on genuine target="_blank" link clicks (never hijack scripted window.open).
  if (urlStr.length && self.events && navigationAction.navigationType == WKNavigationTypeLinkActivated) {
    NSString* scheme = url.scheme.lowercaseString;
    if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
      const NSEventModifierFlags mods = navigationAction.modifierFlags & kSlatePeekModMask;
      const NSEventModifierFlags peekFlag = SlatePeekModifierFlag();
      const BOOL isPeekMod = (peekFlag != 0 && mods == peekFlag);
      const BOOL isSplitMod = (mods == (NSEventModifierFlagOption | NSEventModifierFlagShift)) ||
                              (mods == (NSEventModifierFlagOption | NSEventModifierFlagCommand));
      const BOOL isExternalPinned = (mods == 0) && self.events->should_peek_external_link &&
                                    self.events->should_peek_external_link(urlStr.UTF8String ?: "",
                                                                           webView.URL.absoluteString.UTF8String ?: "");
      if (isSplitMod && self.events->split_link_requested) {
        self.events->split_link_requested(urlStr.UTF8String ?: "");
        return nil;
      }
      if ((isPeekMod || isExternalPinned) && self.events->peek_link_requested) {
        const NSPoint screenPt = (gSlatePeekUpView == webView && gSlatePeekUpAt >= 0.0 &&
                                  (CACurrentMediaTime() - gSlatePeekUpAt) < 1.5)
            ? gSlatePeekUpScreenPoint
            : [NSEvent mouseLocation];
        self.events->peek_link_requested(urlStr.UTF8String ?: "", screenPt.x, screenPt.y);
        return nil;
      }
    }
  }

  // Return the actual tab-owned view so WebKit retains window.opener, POST
  // requests, and script-populated about:blank windows.
  if (self.events && self.events->create_popup_tab) {
    const NSEventModifierFlags mods = navigationAction.modifierFlags & kSlatePeekModMask;
    const BOOL isMiddleClick = (navigationAction.buttonNumber == 2);
    const BOOL isCmdClick = (mods & NSEventModifierFlagCommand) != 0;
    const BOOL openInBackground = (isMiddleClick || isCmdClick) && ((mods & NSEventModifierFlagShift) == 0);
    // Invisible 1x1 popup-blocker probe (e.g. exam sites calling window.open('', '', 'width=1,height=1').close()):
    // keep the probe tab in the background so it returns a live non-closed Window without flashing focus.
    const BOOL isTinyProbe =
        (!urlStr.length || [urlStr isEqualToString:@"about:blank"]) &&
        windowFeatures.width != nil && windowFeatures.height != nil &&
        windowFeatures.width.doubleValue > 0.0 && windowFeatures.width.doubleValue <= 16.0 &&
        windowFeatures.height.doubleValue > 0.0 && windowFeatures.height.doubleValue <= 16.0;
    // Keep Cmd+Click / Middle-Click background links lazy (0 MB WebKit RAM until clicked)
    // when it is a plain HTTP(S) link activation that does not need a synchronous window.opener.
    NSString* scheme = url.scheme.lowercaseString;
    if (openInBackground &&
        navigationAction.navigationType == WKNavigationTypeLinkActivated &&
        ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) &&
        self.events->open_link_in_tab) {
      self.events->open_link_in_tab(urlStr.UTF8String ?: "", true);
      return nil;
    }
    return (__bridge WKWebView*)self.events->create_popup_tab(
        (__bridge void*)configuration, urlStr.UTF8String ?: "about:blank", openInBackground || isTinyProbe);
  }
  return nil;
}

- (void)webViewDidClose:(WKWebView *)webView {
  if (self.events && self.events->popup_close_requested) {
    self.events->popup_close_requested();
  }
}

// WKUIDelegatePrivate: Report real browser window geometry so DOM window.outerWidth,
// window.outerHeight, screenX, and screenY are non-zero (required by Safari/WebKit
// pop-up blocker checks on Oleeo, HireVue, Pearson, Canvas, and OAuth pop-ups).
- (void)_webView:(WKWebView *)webView getWindowFrameWithCompletionHandler:(void (^)(CGRect))completionHandler {
  if (!completionHandler) return;
  CGRect frame = CGRectZero;
  if (webView.window) {
    frame = NSRectToCGRect(webView.window.frame);
  } else {
    NSWindow* fallbackWin = NSApp.keyWindow ?: NSApp.mainWindow;
    if (fallbackWin) {
      frame = NSRectToCGRect(fallbackWin.frame);
    } else if (!NSIsEmptyRect(webView.bounds)) {
      frame = CGRectMake(0.0, 0.0, NSWidth(webView.bounds), NSHeight(webView.bounds));
    } else {
      frame = CGRectMake(100.0, 100.0, 1280.0, 800.0);
    }
  }
  if (frame.size.width < 1.0 || frame.size.height < 1.0) {
    frame = CGRectMake(frame.origin.x, frame.origin.y,
                       MAX(frame.size.width, MAX(NSWidth(webView.bounds), 1024.0)),
                       MAX(frame.size.height, MAX(NSHeight(webView.bounds), 768.0)));
  }
  completionHandler(frame);
}

// Keep tabbed browser geometry intact if a script calls window.resizeTo()/moveTo().
- (void)_webView:(WKWebView *)webView setWindowFrame:(CGRect)frame {
  (void)webView;
  (void)frame;
}

// Bring an already-open popup tab to the foreground when the opener calls popup.focus().
- (void)_focusWebView:(WKWebView *)webView {
  (void)webView;
  if (self.events && self.events->focus_requested) {
    self.events->focus_requested();
  }
}

// WKUIDelegate: Handle media capture permissions (mic/camera for Wispr Flow, Zoom, Canvas)
- (void)webView:(WKWebView *)webView requestMediaCapturePermissionForOrigin:(WKSecurityOrigin *)origin
  initiatedByFrame:(WKFrameInfo *)frame
              type:(WKMediaCaptureType)type
   decisionHandler:(void (^)(WKPermissionDecision))decisionHandler API_AVAILABLE(macos(12.0)) {
  self.mediaPermissionRequested = YES;
  [self emitBaseProtectionSignals];
  decisionHandler(WKPermissionDecisionPrompt);
}

// WKUIDelegate: Handle JavaScript dialogs so SPAs do not hang
- (void)webView:(WKWebView *)webView runJavaScriptAlertPanelWithMessage:(NSString *)message
  initiatedByFrame:(WKFrameInfo *)frame
 completionHandler:(void (^)(void))completionHandler {
  self.activeDialogCount += 1;
  [self emitBaseProtectionSignals];
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = message;
  [alert addButtonWithTitle:@"OK"];
  [alert runModal];
  self.activeDialogCount = MAX(0, self.activeDialogCount - 1);
  [self emitBaseProtectionSignals];
  completionHandler();
}

- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message
  initiatedByFrame:(WKFrameInfo *)frame
 completionHandler:(void (^)(BOOL result))completionHandler {
  self.activeDialogCount += 1;
  [self emitBaseProtectionSignals];
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = message;
  [alert addButtonWithTitle:@"OK"];
  [alert addButtonWithTitle:@"Cancel"];
  BOOL ok = ([alert runModal] == NSAlertFirstButtonReturn);
  self.activeDialogCount = MAX(0, self.activeDialogCount - 1);
  [self emitBaseProtectionSignals];
  completionHandler(ok);
}

- (void)webView:(WKWebView *)webView runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt
       defaultText:(NSString *)defaultText
  initiatedByFrame:(WKFrameInfo *)frame
 completionHandler:(void (^)(NSString *result))completionHandler {
  self.activeDialogCount += 1;
  [self emitBaseProtectionSignals];
  NSAlert* alert = [[NSAlert alloc] init];
  alert.messageText = prompt;
  NSTextField* input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
  input.stringValue = defaultText ?: @"";
  alert.accessoryView = input;
  [alert addButtonWithTitle:@"OK"];
  [alert addButtonWithTitle:@"Cancel"];
  NSString* answer = ([alert runModal] == NSAlertFirstButtonReturn) ? input.stringValue : nil;
  self.activeDialogCount = MAX(0, self.activeDialogCount - 1);
  [self emitBaseProtectionSignals];
  completionHandler(answer);
}

// WKUIDelegate: Handle file upload dialogs (<input type="file"> for resumes, job applications, attachments)
- (void)webView:(WKWebView *)webView runOpenPanelWithParameters:(WKOpenPanelParameters *)parameters
   initiatedByFrame:(WKFrameInfo *)frame
  completionHandler:(void (^)(NSArray<NSURL *> * _Nullable URLs))completionHandler {
#if defined(SLATE_ENABLE_VERIFY)
  fprintf(stderr, "SLATE_OPEN_PANEL multiple=%d\n", parameters.allowsMultipleSelection ? 1 : 0);
#endif
  void (^runBlock)(void) = ^{
    [NSApp activateIgnoringOtherApps:YES];
    NSOpenPanel* openPanel = [NSOpenPanel openPanel];
    openPanel.canChooseFiles = YES;
    openPanel.canChooseDirectories = NO;
    if (@available(macOS 10.13.4, *)) {
      openPanel.canChooseDirectories = parameters.allowsDirectories;
    }
    openPanel.allowsMultipleSelection = parameters.allowsMultipleSelection;
    openPanel.resolvesAliases = YES;
    openPanel.title = @"Choose File to Upload";
    openPanel.prompt = @"Upload";
    openPanel.message = parameters.allowsMultipleSelection ? @"Select files to upload:" : @"Select a file to upload:";

    NSWindow* window = webView.window ?: [NSApp keyWindow] ?: [NSApp mainWindow];
    if (window && !window.attachedSheet) {
      [openPanel beginSheetModalForWindow:window completionHandler:^(NSModalResponse returnCode) {
        if (returnCode == NSModalResponseOK) {
          completionHandler(openPanel.URLs);
        } else {
          completionHandler(nil);
        }
      }];
    } else {
      NSModalResponse returnCode = [openPanel runModal];
      if (returnCode == NSModalResponseOK) {
        completionHandler(openPanel.URLs);
      } else {
        completionHandler(nil);
      }
    }
  };

  if ([NSThread isMainThread]) {
    runBlock();
  } else {
    dispatch_async(dispatch_get_main_queue(), runBlock);
  }
}

#include "engine/autofill_js.h"
#include "engine/media_monitor_js.h"

static void SlatePreconnectFromWebView(WKWebView* webView, NSString* rawUrl, bool incognito);

// WKScriptMessageHandler: Handle media playing and audible updates from in-page media observer
- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
  if ([message.name isEqualToString:@"slatePreconnect"]) {
    if (self.incognito || !message.frameInfo.isMainFrame || message.webView != self.webView || ![message.body isKindOfClass:[NSString class]]) return;
    SlatePreconnectFromWebView(self.webView, (NSString*)message.body, self.incognito);
    return;
  }

  if ([message.name isEqualToString:@"slateExtShim"]) {
    if (message.webView != self.webView || ![message.body isKindOfClass:[NSDictionary class]]) return;
    NSURL* frameURL = message.frameInfo.request.URL;
    NSString* fScheme = frameURL.scheme.lowercaseString ?: @"";
    if (![fScheme isEqualToString:@"webkit-extension"] &&
        ![fScheme isEqualToString:@"safari-web-extension"] &&
        ![fScheme isEqualToString:@"chrome-extension"]) {
      return;
    }
    [[SlateExtensionsManager sharedManager] handleShimMessage:(NSDictionary*)message.body fromWebView:self.webView frameURL:frameURL];
    return;
  }

  if ([message.name isEqualToString:@"slateWebStore"]) {
    if (!message.frameInfo.isMainFrame || message.webView != self.webView || ![message.body isKindOfClass:[NSDictionary class]]) return;
    NSURL* storeURL = message.frameInfo.request.URL;
    NSString* storeHost = storeURL.host.lowercaseString ?: @"";
    if (![storeURL.scheme.lowercaseString isEqualToString:@"https"] ||
        (![storeHost isEqualToString:@"chromewebstore.google.com"] && ![storeHost isEqualToString:@"chrome.google.com"])) {
      return;
    }
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* op = [dict[@"op"] isKindOfClass:[NSString class]] ? dict[@"op"] : @"";
    NSString* extId = [dict[@"id"] isKindOfClass:[NSString class]] ? dict[@"id"] : @"";
    if (!extId.length) return;
    __weak WKWebView* weakWeb = self.webView;
    auto sendState = ^(NSString* state, NSString* msg) {
      WKWebView* wv = weakWeb;
      if (!wv) return;
      NSDictionary* payload = @{@"id": extId, @"state": state ?: @"", @"message": msg ?: @""};
      NSData* json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
      NSString* jsonStr = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : @"{}";
      NSString* js = [NSString stringWithFormat:@"window.__slateWebStoreUpdate && window.__slateWebStoreUpdate(%@);", jsonStr];
      if (@available(macOS 11.0, *)) {
        [wv evaluateJavaScript:js inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:nil];
      }
    };
    if ([op isEqualToString:@"query"]) {
      if (![SlateExtensionsManager sharedManager].globalEnabled) {
        sendState(@"disabled", @"");
        return;
      }
      BOOL installed = [[SlateExtensionsManager sharedManager] isExtensionInstalled:extId];
      sendState(installed ? @"installed" : @"ready", @"");
    } else if ([op isEqualToString:@"install"]) {
      sendState(@"installing", @"");
      [[SlateExtensionsManager sharedManager] installFromChromeWebStoreId:extId completion:^(SlateExtensionRecord* rec, NSError* err) {
        if (err || !rec) {
          sendState(@"error", err.localizedDescription ?: @"Install failed");
        } else {
          sendState(@"installed", rec.name ?: @"Installed");
        }
      }];
    } else if ([op isEqualToString:@"remove"]) {
      [[SlateExtensionsManager sharedManager] removeExtensionId:extId];
      sendState(@"ready", @"");
    }
    return;
  }

  if ([message.name isEqualToString:kSlateSwipeScrollMessageName]) {
    if (message.webView != self.webView || ![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* side = [dict[@"side"] isKindOfClass:[NSString class]] ? dict[@"side"] : nil;
    if (side && [self.webView isKindOfClass:[SlateSwipeWebView class]]) {
      [(SlateSwipeWebView*)self.webView handleSwipeScrollAnswerFree:[side isEqualToString:@"free"]];
    }
    return;
  }
  if ([message.name isEqualToString:@"slateHistory"]) {
    if (!message.frameInfo.isMainFrame || message.webView != self.webView) return;
    if (![message.frameInfo.request.URL.scheme.lowercaseString isEqualToString:@"slate"]) return;
    if (![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* op = [dict[@"op"] isKindOfClass:NSString.class] ? dict[@"op"] : @"";
    if (!op.length || !self.events || !self.events->history_page_message) return;
    NSData* json = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    NSString* jsonStr = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : @"{}";
    self.events->history_page_message(op.UTF8String, jsonStr.UTF8String ?: "{}");
    return;
  }
  if ([message.name isEqualToString:@"slateLinkContext"]) {
    if (message.webView != self.webView || ![message.body isKindOfClass:NSString.class]) return;
    NSString* href = (NSString*)message.body;
    if (href.length > 8192) return;
    if ([self.webView isKindOfClass:[SlateSwipeWebView class]]) {
      SlateSwipeWebView* swv = (SlateSwipeWebView*)self.webView;
      swv.contextLinkURL = href.length ? href : nil;
      swv.contextLinkTime = [NSDate timeIntervalSinceReferenceDate];
    }
    return;
  }
  if ([message.name isEqualToString:@"slatePeek"]) {
    if (message.webView != self.webView || ![message.body isKindOfClass:NSDictionary.class]) return;
    if (!self.events) return;
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* urlStr = [dict[@"url"] isKindOfClass:NSString.class] ? dict[@"url"] : @"";
    NSString* key = [dict[@"key"] isKindOfClass:NSString.class] ? dict[@"key"] : @"";
    if (!urlStr.length || urlStr.length > 8192) return;
    NSURL* parsed = [NSURL URLWithString:urlStr];
    NSString* scheme = parsed.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;

    NSEventModifierFlags expected = 0;
    BOOL wantsSplit = NO;
    if ([key isEqualToString:@"altShift"]) {
      expected = NSEventModifierFlagOption | NSEventModifierFlagShift;
      wantsSplit = YES;
    } else if ([key isEqualToString:@"altMeta"]) {
      expected = NSEventModifierFlagOption | NSEventModifierFlagCommand;
      wantsSplit = YES;
    } else if ([key isEqualToString:@"shift"]) {
      expected = NSEventModifierFlagShift;
      if (SlatePeekModifierFlag() != expected) return;
    } else if ([key isEqualToString:@"alt"]) {
      expected = NSEventModifierFlagOption;
      if (SlatePeekModifierFlag() != expected) return;
    } else {
      return;
    }

    const CFTimeInterval age = gSlatePeekUpAt >= 0.0 ? (CACurrentMediaTime() - gSlatePeekUpAt) : 99.0;
    if (gSlatePeekPressedSinceUp || gSlatePeekUpSeq == gSlatePeekUsedSeq || age > 3.0 ||
        gSlatePeekUpView != self.webView || gSlatePeekUpKeys != expected) {
      return;
    }
    gSlatePeekUsedSeq = gSlatePeekUpSeq;

    if (wantsSplit) {
      if (self.events->split_link_requested) {
        self.events->split_link_requested(urlStr.UTF8String);
      }
      return;
    }
    if (self.events->peek_link_requested) {
      NSPoint screenPt = gSlatePeekUpScreenPoint;
      if (message.frameInfo.isMainFrame && self.webView.window &&
          [dict[@"x"] isKindOfClass:NSNumber.class] && [dict[@"y"] isKindOfClass:NSNumber.class]) {
        const CGFloat cx = [dict[@"x"] doubleValue];
        const CGFloat cy = [dict[@"y"] doubleValue];
        const NSRect b = self.webView.bounds;
        const NSPoint localPt = NSMakePoint(
            MIN(MAX(cx, NSMinX(b)), NSMaxX(b)),
            self.webView.isFlipped ? MIN(MAX(cy, NSMinY(b)), NSMaxY(b))
                                   : MIN(MAX(NSHeight(b) - cy, NSMinY(b)), NSMaxY(b)));
        const NSPoint winPt = [self.webView convertPoint:localPt toView:nil];
        screenPt = [self.webView.window convertPointToScreen:winPt];
      }
      self.events->peek_link_requested(urlStr.UTF8String, screenPt.x, screenPt.y);
    }
    return;
  }
  if ([message.name isEqualToString:@"slateImageDownload"]) {
    if (message.webView != self.webView || ![message.body isKindOfClass:NSString.class]) return;
    NSString* source = (NSString*)message.body;
    if (source.length > 8192) return;
    NSURL* imageURL = [NSURL URLWithString:source];
    NSString* scheme = imageURL.scheme.lowercaseString;
    if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) return;
    if (!imageURL.host.length) return;
    [self showImageMenuForURL:imageURL];
  } else if ([message.name isEqualToString:@"slateTheme"]) {
    if (!message.frameInfo.isMainFrame || message.webView != self.webView || ![message.body isKindOfClass:[NSString class]]) return;
    NSString* value = (NSString*)message.body;
    if (value.length != 7 || [value characterAtIndex:0] != '#') return;
    NSCharacterSet* hexDigits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    if ([[value substringFromIndex:1] rangeOfCharacterFromSet:hexDigits.invertedSet].location != NSNotFound) return;
    self.pageThemeReported = YES;
    unsigned int rgb = 0;
    if ([[NSScanner scannerWithString:[value substringFromIndex:1]] scanHexInt:&rgb]) {
      NSColor* pageBg = [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFF) / 255.0
                                            green:((rgb >> 8) & 0xFF) / 255.0
                                             blue:(rgb & 0xFF) / 255.0
                                            alpha:1.0];
      if (@available(macOS 12.0, *)) {
        self.webView.underPageBackgroundColor = pageBg;
      }
      self.webView.layer.backgroundColor = pageBg.CGColor;
    }
    if (self.events && self.events->theme_color_changed) self.events->theme_color_changed(value.UTF8String);
  } else if ([message.name isEqualToString:@"slateMedia"] && [message.body isKindOfClass:[NSDictionary class]]) {
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* frameId = dict[@"frame_id"];
    if (![frameId isKindOfClass:NSString.class] || frameId.length > 80 ||
        [frameId rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet].invertedSet].location != NSNotFound) return;
    if (!self.mediaFrames) self.mediaFrames = [NSMutableDictionary dictionary];
    const bool pipChanged=[dict[@"removed"] boolValue]
      ? pipState_.remove_frame(frameId.UTF8String) : pipState_.frame(frameId.UTF8String,[dict[@"pip"] boolValue]);
    if(pipChanged && self.events && self.events->pip_changed) self.events->pip_changed(pipState_.active());
    if ([dict[@"removed"] boolValue]) [self.mediaFrames removeObjectForKey:frameId];
    else self.mediaFrames[frameId] = dict;
    BOOL audible = NO, video = NO, hasVideo = NO, userStarted = NO, anyFullscreen = NO;
    int width = 0, height = 0;
    double bestScore = -1;
    NSString* primaryFrame = @"";
    for (NSString* candidateId in self.mediaFrames) {
      NSDictionary* frame = self.mediaFrames[candidateId];
      audible |= [frame[@"audible"] boolValue];
      video |= [frame[@"video"] boolValue];
      hasVideo |= [frame[@"has_video"] boolValue];
      userStarted |= [frame[@"user_started"] boolValue];
      anyFullscreen |= [frame[@"fullscreen"] boolValue];
      if ([frame[@"candidate_score"] doubleValue] > bestScore && [frame[@"video"] boolValue]) {
        bestScore = [frame[@"candidate_score"] doubleValue];
        primaryFrame = candidateId;
        width = [frame[@"width"] intValue];
        height = [frame[@"height"] intValue];
      }
    }
    if (anyFullscreen != self.inFullscreen) {
      self.inFullscreen = anyFullscreen;
      if (self.events && self.events->fullscreen_changed) {
        self.events->fullscreen_changed(anyFullscreen);
      }
    }
    self.hasActiveMedia = (audible || video);
    if (self.pageMuted) SlateApplyNativePageMute(self.webView, YES);
    if (self.events && self.events->media_ui_changed) {
      self.events->media_ui_changed(audible, video, hasVideo, userStarted,
        primaryFrame.UTF8String ?: "");
    }
    if (self.events && self.events->media_quality_changed) {
      NSString* quality = height > 0 ? [NSString stringWithFormat:@"%dp", height] : @"";
      self.events->media_quality_changed(width, height, quality.UTF8String ?: "", NO);
    }
  } else if ([message.name isEqualToString:@"slatePiP"] && [message.body isKindOfClass:[NSDictionary class]]) {
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* frameId=dict[@"frame_id"];
    // Legacy/unidentified frame signals cannot override an active player.
    if(![frameId isKindOfClass:NSString.class] || !self.mediaFrames[frameId]) return;
    if(pipState_.frame(frameId.UTF8String,[dict[@"active"] boolValue]) && self.events && self.events->pip_changed)
      self.events->pip_changed(pipState_.active());
  } else if ([message.name isEqualToString:@"slateConsole"]) {
    NSString* text = [NSString stringWithFormat:@"%@", message.body];
    fprintf(stderr, "%s\n", text.UTF8String);
  } else if ([message.name isEqualToString:@"slateAutofill"] && [message.body isKindOfClass:[NSDictionary class]]) {
    if (self.incognito) return; // Strict privacy: never autofill or prompt to save in incognito
    // The page must not choose which site's passwords it requests.
    if (!message.frameInfo.isMainFrame || message.webView != self.webView) return;
    WKSecurityOrigin* caller = message.frameInfo.securityOrigin;
    if (![caller.protocol.lowercaseString isEqualToString:@"https"] || !caller.host.length) return;
    NSURLComponents* trusted = [NSURLComponents new];
    trusted.scheme = caller.protocol.lowercaseString;
    trusted.host = caller.host.lowercaseString;
    if (caller.port && caller.port != 443) trusted.port = @(caller.port);
    NSString* origin = trusted.string;
    NSURLComponents* current = [NSURLComponents componentsWithURL:self.webView.URL resolvingAgainstBaseURL:NO];
    if (![current.scheme.lowercaseString isEqualToString:trusted.scheme] ||
        ![current.host.lowercaseString isEqualToString:trusted.host] ||
        (current.port ? current.port.integerValue : 443) != (trusted.port ? trusted.port.integerValue : 443)) return;
    NSDictionary* dict = (NSDictionary*)message.body;
    NSString* action = [dict[@"action"] isKindOfClass:NSString.class] ? dict[@"action"] : @"";
    if ([action isEqualToString:@"save"] && self.events && self.events->credential_save_requested) {
      NSString* username = [dict[@"username"] isKindOfClass:NSString.class] ? dict[@"username"] : @"";
      NSString* password = [dict[@"password"] isKindOfClass:NSString.class] ? dict[@"password"] : @"";
      if (origin.length && password.length) {
        if ([SlatePasswordServices.shared consumedAppleFill:self.webView host:caller.host user:username password:password]) return;
        self.events->credential_save_requested(origin.UTF8String, username.UTF8String, password.UTF8String);
      }
    }
    // Security: Webpages cannot query credentials. Autofill requires explicit native authorization.
  } else if ([message.name isEqualToString:@"officeForms"] && [message.body isKindOfClass:[NSDictionary class]]) {
    NSDictionary* body = (NSDictionary*)message.body;
    NSString* kind = [body[@"kind"] isKindOfClass:[NSString class]] ? body[@"kind"] : @"";
    if ([kind isEqualToString:@"form"]) {
      if (self.events && self.events->sign_in_found) {
        self.events->sign_in_found();
      }
    } else if ([kind isEqualToString:@"submit"]) {
      if (self.incognito) return;
      WKSecurityOrigin* caller = message.frameInfo.securityOrigin;
      NSString* scheme = caller.protocol.lowercaseString;
      NSString* host = caller.host.lowercaseString;
      if (![scheme isEqualToString:@"https"] && ![host isEqualToString:@"localhost"] && ![host isEqualToString:@"127.0.0.1"]) return;
      NSString* portPart = (caller.port && caller.port != 443 && caller.port != 80) ? [NSString stringWithFormat:@":%ld", (long)caller.port] : @"";
      NSString* origin = [NSString stringWithFormat:@"%@://%@%@", scheme, host, portPart];
      NSString* user = [body[@"user"] isKindOfClass:[NSString class]] ? body[@"user"] : @"";
      NSString* pass = [body[@"password"] isKindOfClass:[NSString class]] ? body[@"password"] : @"";
      if (origin.length && pass.length) {
        if ([SlatePasswordServices.shared consumedAppleFill:self.webView host:host user:user password:pass]) return;
        if (self.events && self.events->sign_in_submitted) {
          self.events->sign_in_submitted(origin.UTF8String, user.UTF8String, pass.UTF8String);
        }
        if (self.events && self.events->credential_save_requested) {
          self.events->credential_save_requested(origin.UTF8String, user.UTF8String, pass.UTF8String);
        }
      }
    } else if ([kind isEqualToString:@"settled"]) {
      if (self.incognito) return;
      if (self.events && self.events->sign_in_settled) {
        self.events->sign_in_settled(false);
      }
    } else if ([kind isEqualToString:@"focus"]) {
      BOOL typing = [body[@"typing"] boolValue];
      NSDictionary* rect = [body[@"rect"] isKindOfClass:[NSDictionary class]] ? body[@"rect"] : nil;
      if (rect) {
        double x = [rect[@"x"] doubleValue];
        double y = [rect[@"y"] doubleValue];
        double w = [rect[@"w"] doubleValue];
        double h = [rect[@"h"] doubleValue];
        if (self.events && self.events->focus_changed) {
          self.events->focus_changed(typing, x, y, w, h, true);
        }
      } else {
        if (self.events && self.events->focus_changed) {
          self.events->focus_changed(typing, 0, 0, 0, 0, false);
        }
      }
    } else if ([kind isEqualToString:@"fullscreen"]) {
      BOOL on = [body[@"on"] boolValue];
      self.inFullscreen = on;
      if (self.events && self.events->fullscreen_changed) {
        self.events->fullscreen_changed(on);
      }
    }
  } else if ([message.name isEqualToString:@"omidJsSessionService"]) {
    // Open Measurement (OMID) ad verification message safely handled
    return;
  }
}

- (void)_webView:(WKWebView *)webView hasVideoInPictureInPictureDidChange:(BOOL)inPictureInPicture {
  pipState_.native(inPictureInPicture);
  if (self.events && self.events->pip_changed) {
    self.events->pip_changed(inPictureInPicture);
  }
}

@end

@implementation SlateFrameRate

static BOOL sFast = NO;
static NSHashTable<WKPreferences*>* sTrackedPrefs = nil;
static id sNear60Feature = nil;
static id sCustomAnimRateFeature = nil;
static dispatch_once_t sFeatureToken;

+ (id)near60Feature {
  dispatch_once(&sFeatureToken, ^{
    sTrackedPrefs = [NSHashTable weakObjectsHashTable];
    SEL listSel = NSSelectorFromString(@"_features");
    id cls = [WKPreferences class];
    if ([cls respondsToSelector:listSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
      NSArray* features = [cls performSelector:listSel];
#pragma clang diagnostic pop
      for (id f in features) {
        NSString* key = [f valueForKey:@"key"];
        if ([key isEqualToString:@"PreferPageRenderingUpdatesNear60FPSEnabled"]) {
          sNear60Feature = f;
        } else if ([key isEqualToString:@"WebAnimationsCustomFrameRateEnabled"]) {
          sCustomAnimRateFeature = f;
        }
      }
    }
  });
  return sNear60Feature;
}

+ (BOOL)is120HzAvailable {
  return [self near60Feature] != nil;
}

+ (BOOL)isFast {
  return sFast;
}

+ (void)setFeatureValue:(BOOL)val inPreferences:(WKPreferences*)prefs {
  id feature = [self near60Feature];
  if (!prefs) return;
  [sTrackedPrefs addObject:prefs];
  SEL setSel = NSSelectorFromString(@"_setEnabled:forFeature:");
  if ([prefs respondsToSelector:setSel]) {
    typedef void (*SetterFn)(id, SEL, BOOL, id);
    SetterFn fn = (SetterFn)[prefs methodForSelector:setSel];
    if (feature) fn(prefs, setSel, val, feature);
    if (sCustomAnimRateFeature) fn(prefs, setSel, !val, sCustomAnimRateFeature);
  }
}

+ (void)setFast:(BOOL)fast {
  if (sFast == fast) return;
  sFast = fast;
  id feature = [self near60Feature];
  if (!feature) return;

  for (WKPreferences* p in [sTrackedPrefs allObjects]) {
    [self setFeatureValue:!sFast inPreferences:p];
  }
}

+ (void)applyToPreferences:(WKPreferences*)prefs {
  if (![self near60Feature] || !prefs) return;
  [sTrackedPrefs addObject:prefs];
  [self setFeatureValue:!sFast inPreferences:prefs];
}

+ (BOOL)prefersNear60:(WKPreferences*)prefs {
  id feature = [self near60Feature];
  SEL getSel = NSSelectorFromString(@"_isEnabledForFeature:");
  if (feature && [prefs respondsToSelector:getSel]) {
    typedef BOOL (*GetterFn)(id, SEL, id);
    GetterFn fn = (GetterFn)[prefs methodForSelector:getSel];
    return fn(prefs, getSel, feature);
  }
  return YES;
}

@end

@interface WKProcessPool (SlatePrivatePool)
- (instancetype)_initWithConfiguration:(id)configuration __attribute__((objc_method_family(init)));
- (void)_clearWebProcessCache;
- (void)_garbageCollectJavaScriptObjectsForTesting;
- (void)_warmInitialProcess;
- (void)_preconnectToServer:(NSURL*)serverURL;
@end

@interface WKWebView (SlatePerfSPI)
- (void)_preconnectToServer:(NSURL*)serverURL;
@end

@interface NSObject (SlatePrivatePoolConfig)
- (void)setUsesWebProcessCache:(BOOL)uses;
- (void)setSuspendsWebProcessesAggressivelyOnMemoryPressure:(BOOL)suspends;
@end

// Ultra-light hover-intent preconnect (80 ms dwell on cross-origin HTTP(S) links).
// Zero DOM mutation, passive listeners, disabled in Incognito.
static NSString* const kSlateHoverPreconnectJs = @R"JS(
(function() {
  if (window.__slateHoverPreconnectInit) return;
  window.__slateHoverPreconnectInit = true;
  var sent = Object.create(null);
  var sentCount = 0;
  var timer = 0;
  var pendingOrigin = null;
  var curOrigin = '';
  try { curOrigin = location.origin || ''; } catch(e) {}
  function cancel() {
    if (timer) { clearTimeout(timer); timer = 0; }
    pendingOrigin = null;
  }
  function findAnchor(el) {
    for (var i = 0; i < 4 && el; i++, el = el.parentElement) {
      if (el.tagName === 'A' && el.href) return el;
    }
    return null;
  }
  document.addEventListener('pointerover', function(ev) {
    if (sentCount >= 24) return;
    var a = findAnchor(ev.target);
    if (!a) return;
    var href = a.href;
    if (!href || (href.charCodeAt(0) !== 104 && href.charCodeAt(0) !== 72)) return; // 'h'/'H'
    var u;
    try { u = new URL(href, location.href); } catch(e) { return; }
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return;
    var orig = u.origin;
    if (!orig || orig === 'null' || orig === curOrigin || sent[orig]) return;
    if (pendingOrigin === orig) return;
    cancel();
    pendingOrigin = orig;
    timer = setTimeout(function() {
      timer = 0;
      if (!pendingOrigin || sent[pendingOrigin]) return;
      sent[pendingOrigin] = 1;
      sentCount++;
      try {
        window.webkit.messageHandlers.slatePreconnect.postMessage(pendingOrigin);
      } catch(e) {}
      pendingOrigin = null;
    }, 80);
  }, { passive: true, capture: true });
  document.addEventListener('pointerout', cancel, { passive: true, capture: true });
  document.addEventListener('pointerdown', cancel, { passive: true, capture: true });
  window.addEventListener('scroll', cancel, { passive: true, capture: true });
})();
)JS";

namespace slate {

static NSHashTable<WKWebsiteDataStore*>* KnownDataStores() {
  static NSHashTable<WKWebsiteDataStore*>* table = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    table = [NSHashTable weakObjectsHashTable];
  });
  return table;
}

static WKProcessPool* MakeLeanProcessPool() {
  Class cfgCls = NSClassFromString(@"_WKProcessPoolConfiguration");
  if (cfgCls && [WKProcessPool instancesRespondToSelector:@selector(_initWithConfiguration:)]) {
    id cfg = [[cfgCls alloc] init];
    if (cfg) {
      if ([cfg respondsToSelector:@selector(setUsesWebProcessCache:)]) {
        [cfg setUsesWebProcessCache:NO];
      }
      if ([cfg respondsToSelector:@selector(setSuspendsWebProcessesAggressivelyOnMemoryPressure:)]) {
        [cfg setSuspendsWebProcessesAggressivelyOnMemoryPressure:YES];
      }
      WKProcessPool* pool = [[WKProcessPool alloc] _initWithConfiguration:cfg];
      if (pool) return pool;
    }
  }
  return [[WKProcessPool alloc] init];
}

static WKProcessPool* g_sharedPool = nil;
static WKProcessPool* g_incognitoPool = nil;

static WKProcessPool* GetSharedProcessPool(bool incognito) {
  if (incognito) {
    if (!g_incognitoPool) g_incognitoPool = MakeLeanProcessPool();
    return g_incognitoPool;
  } else {
    if (!g_sharedPool) g_sharedPool = MakeLeanProcessPool();
    return g_sharedPool;
  }
}

static BOOL IsPrivateOrLocalHost(NSString* host) {
  if (!host.length) return YES;
  NSString* h = host.lowercaseString;
  if ([h hasPrefix:@"["] && [h hasSuffix:@"]"] && h.length > 2) {
    h = [h substringWithRange:NSMakeRange(1, h.length - 2)];
  }
  if ([h isEqualToString:@"localhost"] ||
      [h hasSuffix:@".localhost"] ||
      [h hasSuffix:@".local"] ||
      [h hasSuffix:@".internal"] ||
      [h hasSuffix:@".lan"] ||
      [h hasSuffix:@".home.arpa"] ||
      [h isEqualToString:@"0.0.0.0"] ||
      [h isEqualToString:@"::1"] ||
      [h isEqualToString:@"::"] ||
      [h hasPrefix:@"fe80:"] ||
      [h hasPrefix:@"fc"] ||
      [h hasPrefix:@"fd"] ||
      [h hasPrefix:@"::ffff:127."] ||
      [h hasPrefix:@"::ffff:10."] ||
      [h hasPrefix:@"::ffff:192.168."] ||
      [h hasPrefix:@"::ffff:169.254."]) {
    return YES;
  }
  // Reject IPv4 loopback, RFC1918 private, CGNAT (100.64/10), and link-local / cloud metadata (169.254/16).
  NSArray<NSString*>* parts = [h componentsSeparatedByString:@"."];
  if (parts.count == 4) {
    BOOL allNum = YES;
    int oct[4] = {0, 0, 0, 0};
    for (int i = 0; i < 4; ++i) {
      NSString* p = parts[(NSUInteger)i];
      if (!p.length || p.length > 3) { allNum = NO; break; }
      for (NSUInteger j = 0; j < p.length; ++j) {
        unichar c = [p characterAtIndex:j];
        if (c < '0' || c > '9') { allNum = NO; break; }
      }
      if (!allNum) break;
      oct[i] = p.intValue;
      if (oct[i] < 0 || oct[i] > 255) { allNum = NO; break; }
    }
    if (allNum) {
      if (oct[0] == 0 || oct[0] == 10 || oct[0] == 127) return YES;
      if (oct[0] == 169 && oct[1] == 254) return YES;
      if (oct[0] == 172 && oct[1] >= 16 && oct[1] <= 31) return YES;
      if (oct[0] == 192 && oct[1] == 168) return YES;
      if (oct[0] == 100 && oct[1] >= 64 && oct[1] <= 127) return YES;
    }
  }
  return NO;
}

static void RunPreconnectInternal(WKWebView* webView, NSString* rawUrl, bool incognito, bool httpsOnly) {
  if (incognito || !rawUrl.length) return;
  NSString* trimmed = [rawUrl stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!trimmed.length) return;
  if (![trimmed containsString:@"://"]) {
    if ([trimmed containsString:@"."] && ![trimmed containsString:@" "]) {
      trimmed = [@"https://" stringByAppendingString:trimmed];
    } else {
      return;
    }
  }
  NSURL* parsed = [NSURL URLWithString:trimmed];
  if (!parsed || parsed.user.length || parsed.password.length) return;
  NSString* scheme = parsed.scheme.lowercaseString;
  NSString* host = parsed.host.lowercaseString;
  if (!host.length) return;
  if (httpsOnly) {
    if (![scheme isEqualToString:@"https"]) return;
  } else {
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;
  }
  if (IsPrivateOrLocalHost(host)) return;
  if (WebKitShields::Shared().IsEnabledForIncognito(false) &&
      WebKitShields::Shared().IsAdOrTrackerHost(host)) {
    return;
  }
  NSString* originKey = parsed.port
      ? [NSString stringWithFormat:@"%@://%@:%@", scheme, host, parsed.port]
      : [NSString stringWithFormat:@"%@://%@", scheme, host];
  NSURL* originURL = [NSURL URLWithString:originKey];
  if (!originURL) return;

  static NSMutableDictionary<NSString*, NSNumber*>* sPreconnectedAt = nil;
  static CFTimeInterval sLastPreconnectAt = 0.0;
  if (!sPreconnectedAt) sPreconnectedAt = [NSMutableDictionary dictionary];
  const CFTimeInterval now = CACurrentMediaTime();
  NSNumber* prev = sPreconnectedAt[originKey];
  if (prev && (now - prev.doubleValue) < 15.0) return;
  if ((now - sLastPreconnectAt) < 0.10) return;
  if (sPreconnectedAt.count >= 64) [sPreconnectedAt removeAllObjects];
  sPreconnectedAt[originKey] = @(now);
  sLastPreconnectAt = now;

  if (webView && [webView respondsToSelector:@selector(_preconnectToServer:)]) {
    [webView _preconnectToServer:originURL];
  } else {
    WKProcessPool* pool = GetSharedProcessPool(false);
    if ([pool respondsToSelector:@selector(_preconnectToServer:)]) {
      [pool _preconnectToServer:originURL];
    }
  }
  if (getenv("SLATE_PERF_TRACE")) {
    fprintf(stderr, "SLATE_PERF preconnect=%s\n", originKey.UTF8String);
  }
}

} // namespace slate

static void SlatePreconnectFromWebView(WKWebView* webView, NSString* rawUrl, bool incognito) {
  slate::RunPreconnectInternal(webView, rawUrl, incognito, /*httpsOnly=*/true);
}

namespace slate {

// Pre-warmed 1-slot spare WKWebView cache so New Tab navigations and waking lazy background
// tabs skip cold WKWebViewConfiguration + WebContent XPC startup (~150-350 ms -> <5 ms).
struct SpareWebViewSlot {
  SlateSwipeWebView* __strong webView = nil;
  WKWebsiteDataStore* __weak store = nil;
  BOOL httpsOnly = NO;
  BOOL memOpt = YES;
  BOOL shieldsEnabled = YES;
  NSString* __strong peekModifier = nil;
  uint64_t generation = 0;
};
static SpareWebViewSlot g_spare;

static WKWebView* BuildSpareWebView(WKWebsiteDataStore* store);
static void ScheduleSpareRefill(WKWebsiteDataStore* store, double delaySec);

class WebKitEngine final : public BrowserEngine {

 public:
  WebKitEngine(void* native_view, EngineEvents events, const std::string& url, ShieldController* shields, bool incognito, void* website_data_store = nullptr, void* popup_configuration = nullptr)
      : events_(std::move(events)), incognito_(incognito) {
    NSView* parent = (__bridge NSView*)native_view;

    // Slate note: Preserve a supplied popup configuration, or create one for a new page; storage and
    // injected scripts are configured before constructing the WKWebView.
    WKWebViewConfiguration* config = popup_configuration
        ? (__bridge WKWebViewConfiguration*)popup_configuration
        : [[WKWebViewConfiguration alloc] init];
    // Each tab owns its message handlers; retain WebKit's related-page configuration.
    if (popup_configuration) {
      config.userContentController = [[WKUserContentController alloc] init];
    } else {
      config.processPool = GetSharedProcessPool(incognito_);
    }
    config.applicationNameForUserAgent = SlateSafariApplicationName();
    if (@available(macOS 15.4, *)) {
      WKWebExtensionController* extCtrl = [SlateExtensionsManager sharedManager].controller;
      if (extCtrl) {
        config.webExtensionController = extCtrl;
      }
    }
    config.allowsAirPlayForMediaPlayback = YES;
    config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAudio;

    if (@available(macOS 10.15, *)) {
      WKWebpagePreferences* prefs = [[WKWebpagePreferences alloc] init];
      prefs.allowsContentJavaScript = YES;
      prefs.preferredContentMode = WKContentModeDesktop;
      config.defaultWebpagePreferences = prefs;
      config.preferences.fraudulentWebsiteWarningEnabled = YES;
    }
    // Route all window.open() calls through our delegate gatekeeper so per-site allowlist,
    // user-gesture grace window, and the omnibox Pop-up Blocked indicator work reliably.
    config.preferences.javaScriptCanOpenWindowsAutomatically = YES;

    if (popup_configuration) {
      // Preserve the opener's store, including its private or per-space session.
    } else if (incognito_) {
      WKWebsiteDataStore* privateStore = [WKWebsiteDataStore nonPersistentDataStore];
      [SlatePrivacySecurity applyIncognitoProxyToDataStore:privateStore];
      config.websiteDataStore = privateStore;
    } else if (website_data_store) {
      config.websiteDataStore = (__bridge WKWebsiteDataStore*)website_data_store;
    } else {
      config.websiteDataStore = [WKWebsiteDataStore defaultDataStore];
    }
    if (config.websiteDataStore) {
      [KnownDataStores() addObject:config.websiteDataStore];
    }
    if (@available(macOS 11.3, *)) {
      config.upgradeKnownHostsToHTTPS = [SlatePrivacySecurity httpsOnlyEnabled];
    }

    // Preferences for media & popups
    if (@available(macOS 12.3, *)) {
      config.preferences.elementFullscreenEnabled = YES;
      config.preferences.siteSpecificQuirksModeEnabled = YES;
    }
    @try {
      config.allowsAirPlayForMediaPlayback = YES;
      [config setValue:@YES forKey:@"allowsPictureInPictureMediaPlayback"];
    } @catch (id ex) {}
    @try {
      [config.preferences setValue:@YES forKey:@"allowsPictureInPictureMediaPlayback"];
      [config.preferences setValue:@YES forKey:@"fullScreenEnabled"];
    } @catch (id ex) {}
    SEL setPipSel = NSSelectorFromString(@"_setAllowsPictureInPictureMediaPlayback:");
    if ([config.preferences respondsToSelector:setPipSel]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, setPipSel, YES);
    }
    SEL setFsSel = NSSelectorFromString(@"_setFullScreenEnabled:");
    if ([config.preferences respondsToSelector:setFsSel]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, setFsSel, YES);
    }
    // Disable legacy macOS WebKit Backspace/Delete -> Go Back navigation so web apps and games
    // (e.g. Wordle) receive Backspace without accidentally navigating to the previous page.
    SEL setBackspaceNavSel = NSSelectorFromString(@"_setBackspaceKeyNavigationEnabled:");
    if ([config.preferences respondsToSelector:setBackspaceNavSel]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, setBackspaceNavSel, NO);
    } else {
      @try {
        [config.preferences setValue:@NO forKey:@"backspaceKeyNavigationEnabled"];
      } @catch (id ex) {}
    }
    // macOS energy & battery optimization: match Safari's background tab suspension,
    // progressive hidden-tab DOM timer throttling, and low-power media audio/video buffering.
    if (@available(macOS 14.0, *)) {
      config.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicySuspend;
    }
    for (NSString* selName in @[
      @"_setDOMTimersThrottlingEnabled:",
      @"_setHiddenPageDOMTimerThrottlingEnabled:",
      @"_setHiddenPageDOMTimerThrottlingAutoIncreases:",
      @"_setHiddenPageCSSAnimationSuspensionEnabled:",
      @"_setPageVisibilityBasedProcessSuppressionEnabled:",
      @"_setAnimatedImageAsyncDecodingEnabled:",
      @"_setLargeImageAsyncDecodingEnabled:"
    ]) {
      SEL s = NSSelectorFromString(selName);
      if ([config.preferences respondsToSelector:s]) {
        reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, s, YES);
      }
    }
    [SlateFrameRate applyToPreferences:config.preferences];
    @try { [config.preferences setValue:@YES forKey:@"developerExtrasEnabled"]; } @catch (NSException*) {}

    // Register internal slate:// URL scheme handler (e.g. slate://history)
    if (![config urlSchemeHandlerForURLScheme:@"slate"]) {
      static SlateInternalSchemeHandler* sInternalScheme = nil;
      static dispatch_once_t onceInternalScheme;
      dispatch_once(&onceInternalScheme, ^{ sInternalScheme = [[SlateInternalSchemeHandler alloc] init]; });
      [config setURLSchemeHandler:sInternalScheme forURLScheme:@"slate"];
    }
    [config.userContentController addScriptMessageHandler:delegate_ name:@"slateHistory"];

    // Attach shields (ad blocking, stream ad defusers, and anti-fingerprinting)
    WebKitShields::Shared().ApplyToUserContentController(config.userContentController, incognito_);

    // Attach high-alert privacy hardening (GPC, DNT, and WebRTC IP-leak blocking in Incognito)
    static WKUserScript* sHardeningNormal = nil;
    static WKUserScript* sHardeningIncog = nil;
    WKUserScript* hardeningScript = incognito_ ? sHardeningIncog : sHardeningNormal;
    if (!hardeningScript) {
      NSString* hardeningJs = [SlatePrivacySecurity hardeningScriptForIncognito:incognito_];
      if (hardeningJs.length > 0) {
        hardeningScript = [[WKUserScript alloc] initWithSource:hardeningJs
                                                 injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                              forMainFrameOnly:NO];
        if (incognito_) sHardeningIncog = hardeningScript; else sHardeningNormal = hardeningScript;
      }
    }
    if (hardeningScript) {
      [config.userContentController addUserScript:hardeningScript];
    }

    // Anti-flashbang dark mode styling at document start
    static WKUserScript* sAntiFlashScript = nil;
    if (!sAntiFlashScript) {
      NSString* antiFlashJs = @R"JS(
        (function() {
          try {
            const isDark = (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
            if (isDark) {
              const style = document.createElement('style');
              style.id = '__slate_anti_flash__';
              style.textContent = `
                @media (prefers-color-scheme: dark) {
                  html:not([data-slate-ready]) {
                    background-color: #121214 !important;
                    color-scheme: dark;
                  }
                }
              `;
              if (document.documentElement) {
                document.documentElement.appendChild(style);
              }
              const cleanup = function() {
                const el = document.getElementById('__slate_anti_flash__');
                if (el) el.remove();
                if (document.documentElement) {
                  document.documentElement.setAttribute('data-slate-ready', 'true');
                }
              };
              if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', cleanup, { once: true });
                window.addEventListener('load', cleanup, { once: true });
              } else {
                cleanup();
              }
            }
          } catch(e) {}
        })();
      )JS";
      sAntiFlashScript = [[WKUserScript alloc] initWithSource:antiFlashJs
                                                injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                             forMainFrameOnly:YES];
    }
    [config.userContentController addUserScript:sAntiFlashScript];

    // Attach media monitoring script
    static WKUserScript* sMediaScript = nil;
    if (@available(macOS 11.0, *)) {
      if (!sMediaScript) {
        NSString* mediaMonitorJs = [NSString stringWithUTF8String:slate::kMediaMonitorJs];
        sMediaScript = [[WKUserScript alloc] initWithSource:mediaMonitorJs
                                              injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                           forMainFrameOnly:NO
                                             inContentWorld:[WKContentWorld defaultClientWorld]];
      }
      [config.userContentController addUserScript:sMediaScript];

      // Site-scoped idle memory optimizer (offscreen preview cleanup and hidden muted stream suspension).
      // Default ON; user-configurable in Settings.
      NSNumber* memOptPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateMemoryOptimizerEnabled"];
      if (!memOptPref || memOptPref.boolValue) {
        static WKUserScript* sMemOptScript = nil;
        if (!sMemOptScript) {
          NSString* memOptJs = [NSString stringWithUTF8String:slate::kMemoryOptimizerJs];
          sMemOptScript = [[WKUserScript alloc] initWithSource:memOptJs
                                                 injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                              forMainFrameOnly:YES
                                                inContentWorld:[WKContentWorld defaultClientWorld]];
        }
        [config.userContentController addUserScript:sMemOptScript];
      }
    } else {
      if (!sMediaScript) {
        NSString* mediaMonitorJs = [NSString stringWithUTF8String:slate::kMediaMonitorJs];
        sMediaScript = [[WKUserScript alloc] initWithSource:mediaMonitorJs
                                              injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                           forMainFrameOnly:NO];
      }
      [config.userContentController addUserScript:sMediaScript];
    }

    if (getenv("SLATE_DEBUG_CONSOLE")) {
      NSString* consoleCaptureJs = @R"JS(
        (function() {
          const send = (msg) => {
            try { window.webkit.messageHandlers.slateConsole.postMessage(msg); } catch(e){}
          };
          const origLog = console.log;
          console.log = function(...args) {
            send(args.join(' '));
            origLog.apply(console, args);
          };
          const origErr = console.error;
          console.error = function(...args) {
            send('ERROR: ' + args.join(' '));
            origErr.apply(console, args);
          };
          const origWarn = console.warn;
          console.warn = function(...args) {
            send('WARN: ' + args.join(' '));
            origWarn.apply(console, args);
          };
          window.addEventListener('error', function(e) {
            send('GLOBAL_ERR: ' + e.message + ' at ' + e.filename + ':' + e.lineno);
          }, true);
          window.addEventListener('unhandledrejection', function(e) {
            send('UNHANDLED_REJECTION: ' + (e.reason ? (e.reason.message || e.reason.stack || e.reason) : 'unknown'));
          });
          document.addEventListener('error', function(e) {
            if (e.target && (e.target.tagName === 'VIDEO' || e.target.tagName === 'AUDIO')) {
              var err = e.target.error;
              send('MEDIA_ELEMENT_ERR: ' + (err ? (err.code + ': ' + (err.message || '')) : 'unknown') + ' src=' + (e.target.src || e.target.currentSrc));
            }
          }, true);
          const origFetch = window.fetch;
          window.fetch = async function(...args) {
            try {
              const resp = await origFetch.apply(this, args);
              if (!resp.ok && resp.status >= 400) {
                const url = (args[0] && (args[0].url || args[0])) || '';
                const urlStr = typeof url === 'string' ? url : (url.href || '');
                send('FETCH_FAIL: status=' + resp.status + ' url=' + urlStr.substring(0, 160));
              }
              return resp;
            } catch(err) {
              const url = (args[0] && (args[0].url || args[0])) || '';
              const urlStr = typeof url === 'string' ? url : (url.href || '');
              send('FETCH_ERR: ' + err.message + ' url=' + urlStr.substring(0, 160));
              throw err;
            }
          };
        })();
      )JS";
      WKUserScript* consoleScript = [[WKUserScript alloc] initWithSource:consoleCaptureJs
                                                           injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                        forMainFrameOnly:NO];
      [config.userContentController addUserScript:consoleScript];
    }

    NSString* chromeCompatJs = @R"JS(
      (function() {
        try {
          var host = '';
          try {
            if (window.top && window.top.location && window.top.location.hostname) {
              host = window.top.location.hostname.toLowerCase();
            }
          } catch(e) {}
          if (!host && window.location && window.location.hostname) {
            host = window.location.hostname.toLowerCase();
          }
          if (!host && document.referrer) {
            try { host = (new URL(document.referrer)).hostname.toLowerCase(); } catch(e) {}
          }
          var streamingSuffixes = [
            'google.com', 'accounts.google.com', 'gstatic.com', 'googleusercontent.com', 'googleapis.com',
            'apple.com', 'icloud.com', 'appleid.apple.com',
            'microsoft.com', 'live.com', 'login.microsoftonline.com', 'office.com',
            'x.com', 'twitter.com', 'twimg.com',
            'max.com', 'hbomax.com', 'hbo.com', 'discomax.com', 'h264.io', 'warnermediacdn.com', 'warnermedia.com', 'wbd.com',
            'netflix.com', 'nflxvideo.net', 'nflximg.net', 'nflxext.com',
            'disneyplus.com', 'bamgrid.com', 'disney-plus.net',
            'hulu.com', 'hulustream.com',
            'peacocktv.com',
            'paramountplus.com',
            'primevideo.com', 'amazon.com', 'amazonvideo.com', 'aiv-cdn.net',
            'spotify.com',
            'crunchyroll.com',
            'tubitv.com',
            'pluto.tv',
            'fubo.tv',
            'sling.com',
            'starz.com',
            'mgmplus.com',
            'directv.com',
            'sho.com', 'showtime.com',
            'youtube.com', 'youtu.be', 'ytimg.com', 'googlevideo.com',
            'twitch.tv', 'kick.com'
          ];
          for (var i = 0; i < streamingSuffixes.length; i++) {
            var s = streamingSuffixes[i];
            if (host === s || host.endsWith('.' + s)) {
              return; // Keep pure Safari environment for FairPlay DRM and secure authentications
            }
          }
        } catch(e) {}

        if (typeof window.chrome === 'undefined') {
          window.chrome = {
            app: { isInstalled: false, InstallState: { DISABLED: 'disabled', INSTALLED: 'installed', NOT_INSTALLED: 'not_installed' }, RunningState: { CANNOT_RUN: 'cannot_run', READY_TO_RUN: 'ready_to_run', RUNNING: 'running' } },
            runtime: {
              OnInstalledReason: { CHROME_UPDATE: 'chrome_update', INSTALL: 'install', SHARED_MODULE_UPDATE: 'shared_module_update', UPDATE: 'update' },
              PlatformArch: { ARM: 'arm', ARM64: 'arm64', MIPS: 'mips', MIPS64: 'mips64', X86_32: 'x86-32', X86_64: 'x86-64' },
              PlatformNaclArch: { ARM: 'arm', MIPS: 'mips', MIPS64: 'mips64', X86_32: 'x86-32', X86_64: 'x86-64' },
              PlatformOs: { ANDROID: 'android', CROS: 'cros', LINUX: 'linux', MAC: 'mac', OPENBSD: 'openbsd', WIN: 'win' },
              connect: function() {},
              sendMessage: function() {}
            },
            loadTimes: function() {
              var t = window.performance && window.performance.timing;
              var start = t ? t.navigationStart : Date.now();
              return {
                requestTime: start / 1000,
                startLoadTime: (t ? t.fetchStart : start) / 1000,
                commitLoadTime: (t ? t.responseStart : start) / 1000,
                finishDocumentLoadTime: (t ? t.domContentLoadedEventEnd : start) / 1000,
                finishLoadTime: (t ? t.loadEventEnd : start) / 1000,
                firstPaintTime: (t ? t.responseEnd : start) / 1000,
                firstPaintAfterLoadTime: 0,
                navigationType: 'Other'
              };
            },
            csi: function() { return { startE: Date.now(), onloadT: Date.now(), pageT: 0, tran: 0 }; }
          };
        }

        // Auto-activate lazy iframes only for sites requiring it (e.g. Wispr Flow sales forms using data-src)
        function activateLazyIframes() {
          try {
            if (host.indexOf('wisprflow') === -1) return;
            var iframes = document.querySelectorAll('iframe[data-src]');
            for (var i = 0; i < iframes.length; i++) {
              var frame = iframes[i];
              if (!frame.src || frame.src === 'about:blank' || frame.src === window.location.href) {
                frame.src = frame.getAttribute('data-src');
                frame.style.display = 'block';
              }
            }
          } catch(e) {}
        }
        if (host.indexOf('wisprflow') !== -1) {
          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', activateLazyIframes);
          } else {
            activateLazyIframes();
          }
          setTimeout(activateLazyIframes, 1000);
        }
      })();
    )JS";
    static WKUserScript* sChromeScript = nil;
    if (!sChromeScript) {
      sChromeScript = [[WKUserScript alloc] initWithSource:chromeCompatJs
                                             injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                          forMainFrameOnly:YES];
    }
    [config.userContentController addUserScript:sChromeScript];

    // Create delegate
    delegate_ = [[SlateWebNavigationDelegate alloc] init];
    delegate_.events = &events_;
    delegate_.incognito = incognito_;

    // Passkey suppression: when passkeys are not offered/entitled, hide PublicKeyCredential
    // so sites smoothly fall back to standard username/password forms.
    if (!SlatePasswordServices.passkeysAvailable) {
      static WKUserScript* sPasskeyScript = nil;
      if (!sPasskeyScript) {
        NSString* passkeysJs = [SlateFormRelay withoutPasskeysScript];
        if (@available(macOS 11.0, *)) {
          sPasskeyScript = [[WKUserScript alloc] initWithSource:passkeysJs
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                               forMainFrameOnly:NO
                                                 inContentWorld:[WKContentWorld pageWorld]];
        } else {
          sPasskeyScript = [[WKUserScript alloc] initWithSource:passkeysJs
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                               forMainFrameOnly:NO];
        }
      }
      [config.userContentController addUserScript:sPasskeyScript];
    }

    // Attach FormRelay script (sign-in detection, framework-safe autofill, typing & fullscreen tracking)
    static WKUserScript* sFormScript = nil;
    if (!sFormScript) {
      NSString* formRelaySource = [SlateFormRelay formScript];
      if (@available(macOS 11.0, *)) {
        sFormScript = [[WKUserScript alloc] initWithSource:formRelaySource
                                             injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                          forMainFrameOnly:NO
                                            inContentWorld:[WKContentWorld defaultClientWorld]];
      } else {
        sFormScript = [[WKUserScript alloc] initWithSource:formRelaySource
                                             injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                          forMainFrameOnly:NO];
      }
    }
    [config.userContentController addUserScript:sFormScript];
    static WKUserScript* sDirtyWatchScript = nil;
    if (!sDirtyWatchScript) {
      if (@available(macOS 11.0, *)) {
        sDirtyWatchScript = [[WKUserScript alloc] initWithSource:kSlateDirtyFormWatchJs
                                                   injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                forMainFrameOnly:NO
                                                  inContentWorld:[WKContentWorld defaultClientWorld]];
      } else {
        sDirtyWatchScript = [[WKUserScript alloc] initWithSource:kSlateDirtyFormWatchJs
                                                   injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                forMainFrameOnly:NO];
      }
    }
    [config.userContentController addUserScript:sDirtyWatchScript];

    // Attach legacy autofill script (disabled in incognito for zero footprint; main frame only)
    if (!incognito_) {
      static WKUserScript* sAutofillScript = nil;
      if (!sAutofillScript) {
        NSString* autofillSource = [NSString stringWithUTF8String:slate::kAutofillJs];
        if (@available(macOS 11.0, *)) {
          sAutofillScript = [[WKUserScript alloc] initWithSource:autofillSource
                                                   injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                forMainFrameOnly:YES
                                                  inContentWorld:[WKContentWorld defaultClientWorld]];
        } else {
          sAutofillScript = [[WKUserScript alloc] initWithSource:autofillSource
                                                   injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                forMainFrameOnly:YES];
        }
      }
      [config.userContentController addUserScript:sAutofillScript];
    }

    static WKUserScript* sImageDownloadScript = nil;
    if (!sImageDownloadScript) {
      NSString* imageDownloadSource = [NSString stringWithUTF8String:kImageDownloadJs];
      if (@available(macOS 11.0, *)) {
        sImageDownloadScript = [[WKUserScript alloc] initWithSource:imageDownloadSource
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO
            inContentWorld:[WKContentWorld defaultClientWorld]];
      } else {
        sImageDownloadScript = [[WKUserScript alloc] initWithSource:imageDownloadSource
            injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO];
      }
    }
    [config.userContentController addUserScript:sImageDownloadScript];

    static WKUserScript* sPageThemeScript = nil;
    if (!sPageThemeScript) {
      NSString* pageThemeSource = [NSString stringWithUTF8String:kPageThemeJs];
      if (@available(macOS 11.0, *)) {
        sPageThemeScript = [[WKUserScript alloc] initWithSource:pageThemeSource
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                               forMainFrameOnly:YES
                                                 inContentWorld:[WKContentWorld defaultClientWorld]];
      } else {
        sPageThemeScript = [[WKUserScript alloc] initWithSource:pageThemeSource
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                               forMainFrameOnly:YES];
      }
    }
    [config.userContentController addUserScript:sPageThemeScript];

    if (@available(macOS 11.0, *)) {
      WKUserScript* swipeScript = [[WKUserScript alloc] initWithSource:SlateSwipeWatchScript()
                                                         injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                      forMainFrameOnly:NO
                                                        inContentWorld:[WKContentWorld defaultClientWorld]];
      [config.userContentController addUserScript:swipeScript];
      NSString* webStoreJs = @R"JS(
        (function() {
          const h = (location.hostname || '').toLowerCase();
          if (h !== 'chromewebstore.google.com' && h !== 'chrome.google.com') return;
          if (window.__slateWebStoreInit) return;
          window.__slateWebStoreInit = true;
          let bar = null, btn = null, subBtn = null, label = null, currentId = null;
          function extractId() {
            const parts = (location.pathname || '').split('/').filter(Boolean);
            for (let i = parts.length - 1; i >= 0; i--) {
              const s = parts[i].toLowerCase();
              if (/^[a-p]{32}$/.test(s)) return s;
            }
            return null;
          }
          function ensureBar() {
            if (bar && bar.isConnected) return bar;
            bar = document.createElement('div');
            bar.id = '__slate_cws_bar__';
            bar.style.cssText = 'position:fixed;right:20px;bottom:20px;z-index:2147483647;display:flex;align-items:center;gap:10px;padding:10px 14px;border-radius:12px;background:rgba(20,20,22,0.94);color:#f5f5f7;font:500 13px/1.2 -apple-system,BlinkMacSystemFont,sans-serif;box-shadow:0 10px 30px rgba(0,0,0,0.32);border:1px solid rgba(255,255,255,0.12);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);';
            label = document.createElement('span');
            label.style.cssText = 'opacity:0.78;font-weight:400;font-size:12px;max-width:200px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;';
            label.textContent = 'Slate Extensions';
            btn = document.createElement('button');
            btn.type = 'button';
            btn.style.cssText = 'border:0;border-radius:8px;padding:6px 12px;background:#ffffff;color:#111113;font:600 12px/1 -apple-system,BlinkMacSystemFont,sans-serif;cursor:pointer;';
            btn.textContent = 'Add to Slate';
            btn.addEventListener('click', function() {
              if (!currentId || btn.disabled) return;
              try { window.webkit.messageHandlers.slateWebStore.postMessage({ op: 'install', id: currentId }); } catch (e) {}
            });
            subBtn = document.createElement('button');
            subBtn.type = 'button';
            subBtn.style.cssText = 'display:none;border:1px solid rgba(255,255,255,0.22);border-radius:8px;padding:6px 10px;background:transparent;color:#f5f5f7;font:500 12px/1 -apple-system,BlinkMacSystemFont,sans-serif;cursor:pointer;';
            subBtn.textContent = 'Remove';
            subBtn.addEventListener('click', function() {
              if (!currentId) return;
              try { window.webkit.messageHandlers.slateWebStore.postMessage({ op: 'remove', id: currentId }); } catch (e) {}
            });
            bar.appendChild(label);
            bar.appendChild(btn);
            bar.appendChild(subBtn);
            (document.body || document.documentElement).appendChild(bar);
            return bar;
          }
          window.__slateWebStoreUpdate = function(info) {
            if (!info || info.id !== currentId || !bar) return;
            if (info.state === 'disabled') {
              bar.style.display = 'none';
              return;
            }
            bar.style.display = 'flex';
            if (info.state === 'installing') {
              btn.disabled = true; btn.textContent = 'Installing…'; subBtn.style.display = 'none';
              label.textContent = 'Downloading from Chrome Web Store';
            } else if (info.state === 'installed') {
              btn.disabled = true; btn.textContent = 'Added to Slate'; subBtn.style.display = 'inline-block';
              label.textContent = info.message || 'Installed in Slate';
            } else if (info.state === 'error') {
              btn.disabled = false; btn.textContent = 'Retry'; subBtn.style.display = 'none';
              label.textContent = info.message || 'Install failed';
            } else {
              btn.disabled = false; btn.textContent = 'Add to Slate'; subBtn.style.display = 'none';
              label.textContent = 'Slate Extensions';
            }
          };
          function sync() {
            const id = extractId();
            if (!id) {
              currentId = null;
              if (bar) bar.style.display = 'none';
              return;
            }
            ensureBar();
            bar.style.display = 'flex';
            if (id !== currentId) {
              currentId = id;
              btn.disabled = false; btn.textContent = 'Add to Slate'; subBtn.style.display = 'none';
              label.textContent = 'Slate Extensions';
              try { window.webkit.messageHandlers.slateWebStore.postMessage({ op: 'query', id: currentId }); } catch (e) {}
            }
          }
          let lastHref = location.href;
          setInterval(function() {
            if (document.hidden) return;
            if (location.href !== lastHref) { lastHref = location.href; sync(); }
          }, 2000);
          window.addEventListener('popstate', sync);
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', sync, { once: true });
          else sync();
        })();
      )JS";
      WKUserScript* webStoreScript = [[WKUserScript alloc] initWithSource:webStoreJs
                                                            injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                         forMainFrameOnly:YES
                                                           inContentWorld:[WKContentWorld defaultClientWorld]];
      [config.userContentController addUserScript:webStoreScript];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slateWebStore"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:kSlateSwipeScrollMessageName];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slateMedia"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slateTheme"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slateImageDownload"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slatePiP"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slateLinkContext"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slatePeek"];
      [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:[SlateFormRelay messageName]];
      SlateInstallPeekClickMonitor();
      WKUserScript* peekLinkScript = [[WKUserScript alloc] initWithSource:SlatePeekAndContextScriptSource(SlatePeekModifierSetting())
                                                            injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                         forMainFrameOnly:NO
                                                           inContentWorld:[WKContentWorld defaultClientWorld]];
      [config.userContentController addUserScript:peekLinkScript];
      if (!incognito_) {
        [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slateAutofill"];
        static WKUserScript* sHoverPreconnectScript = nil;
        if (!sHoverPreconnectScript) {
          sHoverPreconnectScript = [[WKUserScript alloc] initWithSource:kSlateHoverPreconnectJs
                                                          injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                       forMainFrameOnly:YES
                                                         inContentWorld:[WKContentWorld defaultClientWorld]];
        }
        [config.userContentController addUserScript:sHoverPreconnectScript];
        [config.userContentController addScriptMessageHandler:delegate_ contentWorld:[WKContentWorld defaultClientWorld] name:@"slatePreconnect"];
      }
    } else {
      WKUserScript* swipeScript = [[WKUserScript alloc] initWithSource:SlateSwipeWatchScript()
                                                         injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                      forMainFrameOnly:NO];
      [config.userContentController addUserScript:swipeScript];
      [config.userContentController addScriptMessageHandler:delegate_ name:kSlateSwipeScrollMessageName];
      [config.userContentController addScriptMessageHandler:delegate_ name:@"slateMedia"];
      [config.userContentController addScriptMessageHandler:delegate_ name:@"slateTheme"];
      [config.userContentController addScriptMessageHandler:delegate_ name:@"slateImageDownload"];
      [config.userContentController addScriptMessageHandler:delegate_ name:@"slatePiP"];
      [config.userContentController addScriptMessageHandler:delegate_ name:[SlateFormRelay messageName]];
      if (!incognito_) {
        [config.userContentController addScriptMessageHandler:delegate_ name:@"slateAutofill"];
      }
    }
    if (getenv("SLATE_DEBUG_CONSOLE")) {
      [config.userContentController addScriptMessageHandler:delegate_ name:@"slateConsole"];
    }
    [config.userContentController addScriptMessageHandler:delegate_ name:@"omidJsSessionService"];
    {
      NSString* extShimJs = [NSString stringWithUTF8String:slate::kExtensionShimsJs];
      WKUserScript* extShimScript = [[WKUserScript alloc] initWithSource:extShimJs
                                                           injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                        forMainFrameOnly:YES];
      [config.userContentController addUserScript:extShimScript];
      [config.userContentController addScriptMessageHandler:delegate_ name:@"slateExtShim"];
    }

    NSRect frame = parent.bounds;
    // Slate note: Construct the actual native page view after configuration; this is where a saved logical
    // tab becomes a rendering engine.
    SlateSwipeWebView* swipeWebView = [[SlateSwipeWebView alloc] initWithFrame:frame configuration:config];
    web_view_ = swipeWebView;
    web_view_.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    web_view_.allowsMagnification = YES;
    web_view_.magnification = 1.0;
    web_view_.allowsBackForwardNavigationGestures = NO;
    web_view_.navigationDelegate = delegate_;
    web_view_.UIDelegate = delegate_;
    delegate_.webView = web_view_;
    __weak SlateSwipeWebView* weakSwipeView = swipeWebView;
    __weak SlateWebNavigationDelegate* weakNavDel = delegate_;
    swipeWebView.onPeekContextLink = ^(NSString* peekUrl, NSPoint screenPt) {
      SlateWebNavigationDelegate* del = weakNavDel;
      if (del && del.events && del.events->peek_link_requested && peekUrl.length) {
        del.events->peek_link_requested(peekUrl.UTF8String, screenPt.x, screenPt.y);
      }
    };
    swipeWebView.onWillNavigate = ^{
      SlateSwipeWebView* strongView = weakSwipeView;
      if (!strongView) return;
      NSAppearance* cur = NSApp.effectiveAppearance;
      const BOOL dark = [cur.name isEqualToString:NSAppearanceNameDarkAqua] ||
        [[cur bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
      NSColor* bg = dark ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0]
                         : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
      if (@available(macOS 12.0, *)) strongView.underPageBackgroundColor = bg;
      strongView.layer.backgroundColor = bg.CGColor;
    };
    __weak SlateWebNavigationDelegate* passwordDelegate=delegate_;
    __weak WKWebView* weakPasswordWeb = web_view_;
    const BOOL passIncog = incognito_;
    dispatch_async(dispatch_get_main_queue(), ^{
      WKWebView* strongWeb = weakPasswordWeb;
      SlateWebNavigationDelegate* strongDel = passwordDelegate;
      if (!strongWeb || !strongDel || !strongDel.events) return;
      [SlatePasswordServices.shared configure:strongWeb privateTab:passIncog
        accounts:^NSArray<NSDictionary<NSString*,NSString*>*>*(NSURL* origin) {
          SlateWebNavigationDelegate* delegate=passwordDelegate;
          NSMutableArray* rows=[NSMutableArray array];
          if(delegate && !delegate.incognito && delegate.events && delegate.events->credential_accounts_query) {
            auto accounts=delegate.events->credential_accounts_query();
            if(!accounts) return nil;
            for(const auto& account:*accounts) {
              NSString* site=@(account.origin.c_str());
              if(![site containsString:@"://"])site=[@"https://" stringByAppendingString:site];
              [rows addObject:@{@"id":@(account.id.c_str()),@"user":@(account.username.c_str()),@"origin":site}];
            }
          }
          return rows;
        } unlock:^BOOL {
          SlateWebNavigationDelegate* delegate=passwordDelegate;
          return delegate && !delegate.incognito && delegate.events && delegate.events->credential_unlock_requested && delegate.events->credential_unlock_requested();
        } select:^NSDictionary<NSString*,NSString*>*(NSString* identifier,NSURL* origin) {
          SlateWebNavigationDelegate* delegate=passwordDelegate;
          if(!delegate || delegate.incognito || !delegate.events || !delegate.events->credential_selected_query) return nil;
          auto selected=delegate.events->credential_selected_query(identifier.UTF8String,origin.absoluteString.UTF8String);
          return selected ? @{@"user":@(selected->first.c_str()),@"password":@(selected->second.c_str())} : nil;
        }];
    });

    // Keep WKWebView opaque (drawsBackground = YES) so hardware-accelerated video layers
    // (Twitch, YouTube, etc.) never flash the underlying window/layer background white during
    // re-compositing; use underPageBackgroundColor for initial/overscroll background instead.
    web_view_.wantsLayer = YES;
    web_view_.layer.opaque = YES;
    web_view_.layer.masksToBounds = NO;

    NSAppearance* curApp = NSApp.effectiveAppearance;
    const BOOL isDarkApp = [curApp.name isEqualToString:NSAppearanceNameDarkAqua] ||
      [[curApp bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSColor* webBg = isDarkApp ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0] : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];

    if (@available(macOS 12.0, *)) {
      web_view_.underPageBackgroundColor = webBg;
    }
    web_view_.layer.backgroundColor = webBg.CGColor;
    if (parent) {
      parent.wantsLayer = YES;
      parent.layer.backgroundColor = webBg.CGColor;
    }

    // Observe KVO properties
    [web_view_ addObserver:delegate_ forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"title" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"URL" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"canGoBack" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"canGoForward" options:NSKeyValueObservingOptionNew context:nil];

    if (@available(macOS 12.0, *)) {
      [web_view_ addObserver:delegate_ forKeyPath:@"themeColor" options:NSKeyValueObservingOptionNew context:nil];
    }

    [parent addSubview:web_view_];
    [SlateLiveWebViews() addObject:web_view_];

    if (!popup_configuration && !url.empty() && url != "about:blank") {
      navigate(url);
    }
  }

  // Adopt an existing SlateSwipeWebView (Link Peek promotion or pre-warmed spare WKWebView).
  WebKitEngine(void* native_view, WKWebView* existing_web, EngineEvents events, ShieldController* shields, bool incognito, const std::string& initial_url = "")
      : events_(std::move(events)), web_view_(existing_web), incognito_(incognito) {
    (void)shields;
    SlateInstallPeekClickMonitor();
    NSView* parent = (__bridge NSView*)native_view;
    delegate_ = [[SlateWebNavigationDelegate alloc] init];
    delegate_.events = &events_;
    delegate_.incognito = incognito_;
    delegate_.webView = web_view_;
    if (web_view_.configuration && web_view_.configuration.preferences) {
      web_view_.configuration.preferences.javaScriptCanOpenWindowsAutomatically = YES;
      [SlateFrameRate applyToPreferences:web_view_.configuration.preferences];
    }

    WKUserContentController* ucc = web_view_.configuration.userContentController;
    if (@available(macOS 11.0, *)) {
      WKContentWorld* cw = [WKContentWorld defaultClientWorld];
      for (NSString* name in @[@"slateWebStore", kSlateSwipeScrollMessageName, @"slateMedia", @"slateTheme", @"slateImageDownload", @"slatePiP", @"slateLinkContext", @"slatePeek", [SlateFormRelay messageName], @"slateAutofill", @"slatePreconnect"]) {
        [ucc removeScriptMessageHandlerForName:name contentWorld:cw];
      }
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slateWebStore"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:kSlateSwipeScrollMessageName];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slateMedia"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slateTheme"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slateImageDownload"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slatePiP"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slateLinkContext"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slatePeek"];
      [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:[SlateFormRelay messageName]];
      if (!incognito_) {
        [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slateAutofill"];
        [ucc addScriptMessageHandler:delegate_ contentWorld:cw name:@"slatePreconnect"];
      }
    }
    [ucc removeScriptMessageHandlerForName:@"slateHistory"];
    [ucc addScriptMessageHandler:delegate_ name:@"slateHistory"];
    [ucc removeScriptMessageHandlerForName:@"omidJsSessionService"];
    [ucc addScriptMessageHandler:delegate_ name:@"omidJsSessionService"];
    [ucc removeScriptMessageHandlerForName:@"slateExtShim"];
    [ucc addScriptMessageHandler:delegate_ name:@"slateExtShim"];
    if (getenv("SLATE_DEBUG_CONSOLE")) {
      [ucc removeScriptMessageHandlerForName:@"slateConsole"];
      [ucc addScriptMessageHandler:delegate_ name:@"slateConsole"];
    }

    web_view_.navigationDelegate = delegate_;
    web_view_.UIDelegate = delegate_;
    if ([web_view_ isKindOfClass:[SlateSwipeWebView class]]) {
      SlateSwipeWebView* swv = (SlateSwipeWebView*)web_view_;
      swv.peekMode = NO;
      [swv calmHorizontalRubberBanding];
      __weak SlateWebNavigationDelegate* weakNavDel = delegate_;
      __weak SlateSwipeWebView* weakSwipeView = swv;
      swv.onPeekContextLink = ^(NSString* peekUrl, NSPoint screenPt) {
        SlateWebNavigationDelegate* del = weakNavDel;
        if (del && del.events && del.events->peek_link_requested && peekUrl.length) {
          del.events->peek_link_requested(peekUrl.UTF8String, screenPt.x, screenPt.y);
        }
      };
      swv.onWillNavigate = ^{
        SlateSwipeWebView* strongView = weakSwipeView;
        if (!strongView) return;
        NSAppearance* cur = NSApp.effectiveAppearance;
        const BOOL dark = [cur.name isEqualToString:NSAppearanceNameDarkAqua] ||
          [[cur bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
        NSColor* bg = dark ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0]
                           : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
        if (@available(macOS 12.0, *)) strongView.underPageBackgroundColor = bg;
        strongView.layer.backgroundColor = bg.CGColor;
      };
    }

    __weak SlateWebNavigationDelegate* passwordDelegate = delegate_;
    __weak WKWebView* weakPasswordWeb = web_view_;
    const BOOL passIncog = incognito_;
    dispatch_async(dispatch_get_main_queue(), ^{
      WKWebView* strongWeb = weakPasswordWeb;
      SlateWebNavigationDelegate* strongDel = passwordDelegate;
      if (!strongWeb || !strongDel || !strongDel.events) return;
      [SlatePasswordServices.shared configure:strongWeb privateTab:passIncog
        accounts:^NSArray<NSDictionary<NSString*,NSString*>*>*(NSURL* origin) {
          SlateWebNavigationDelegate* delegate = passwordDelegate;
          NSMutableArray* rows = [NSMutableArray array];
          if (delegate && !delegate.incognito && delegate.events && delegate.events->credential_accounts_query) {
            auto accounts = delegate.events->credential_accounts_query();
            if (!accounts) return nil;
            for (const auto& account : *accounts) {
              NSString* site = @(account.origin.c_str());
              if (![site containsString:@"://"]) site = [@"https://" stringByAppendingString:site];
              [rows addObject:@{@"id": @(account.id.c_str()), @"user": @(account.username.c_str()), @"origin": site}];
            }
          }
          return rows;
        } unlock:^BOOL {
          SlateWebNavigationDelegate* delegate = passwordDelegate;
          return delegate && !delegate.incognito && delegate.events && delegate.events->credential_unlock_requested && delegate.events->credential_unlock_requested();
        } select:^NSDictionary<NSString*,NSString*>*(NSString* identifier, NSURL* origin) {
          SlateWebNavigationDelegate* delegate = passwordDelegate;
          if (!delegate || delegate.incognito || !delegate.events || !delegate.events->credential_selected_query) return nil;
          auto selected = delegate.events->credential_selected_query(identifier.UTF8String, origin.absoluteString.UTF8String);
          return selected ? @{@"user": @(selected->first.c_str()), @"password": @(selected->second.c_str())} : nil;
        }];
    });

    [web_view_ addObserver:delegate_ forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"title" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"URL" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"canGoBack" options:NSKeyValueObservingOptionNew context:nil];
    [web_view_ addObserver:delegate_ forKeyPath:@"canGoForward" options:NSKeyValueObservingOptionNew context:nil];
    if (@available(macOS 12.0, *)) {
      [web_view_ addObserver:delegate_ forKeyPath:@"themeColor" options:NSKeyValueObservingOptionNew context:nil];
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    web_view_.hidden = NO;
    web_view_.wantsLayer = YES;
    web_view_.layer.opaque = YES;
    web_view_.layer.masksToBounds = NO;
    web_view_.translatesAutoresizingMaskIntoConstraints = YES;
    web_view_.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    web_view_.frame = parent.bounds;
    [parent addSubview:web_view_];
    [CATransaction commit];
    [SlateLiveWebViews() addObject:web_view_];
    SlatePushPeekConfigToWebView(web_view_);

    if (!initial_url.empty() && initial_url != "about:blank") {
      navigate(initial_url);
      return;
    }

    // Sync initial live URL, title, and navigation state immediately.
    if (events_.address_changed && web_view_.URL.absoluteString.length) {
      events_.address_changed(web_view_.URL.absoluteString.UTF8String);
    }
    if (events_.title_changed && web_view_.title.length) {
      events_.title_changed(web_view_.title.UTF8String);
    }
    if (events_.navigation_changed) {
      events_.navigation_changed(web_view_.canGoBack, web_view_.canGoForward);
    }
    if (events_.loading_changed) {
      events_.loading_changed(web_view_.isLoading, web_view_.estimatedProgress);
    }
  }

  ~WebKitEngine() override {
    close();
  }

  void sync_anti_flash_background() {
    if (!web_view_) return;
    NSAppearance* curApp = NSApp.effectiveAppearance;
    const BOOL isDarkApp = [curApp.name isEqualToString:NSAppearanceNameDarkAqua] ||
      [[curApp bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
    NSColor* webBg = isDarkApp ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0] : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
    if (@available(macOS 12.0, *)) {
      web_view_.underPageBackgroundColor = webBg;
    }
    web_view_.layer.backgroundColor = webBg.CGColor;
  }

  void navigate(const std::string& url) override {
    fprintf(stderr, "SLATE_ENGINE_NAVIGATE url=%s web_view_=%p\n", url.c_str(), (__bridge void*)web_view_);
    if (!web_view_) return;
    sync_anti_flash_background();
    if (url.empty() || url == "about:blank") {
      [web_view_ loadHTMLString:@"" baseURL:nil];
      return;
    }
    std::string effectiveUrl = (url == "about:history" || url == "ABOUT:HISTORY") ? "slate://history" : url;
    NSString* nsUrlStr = [NSString stringWithUTF8String:effectiveUrl.c_str()];
    NSURL* nsUrl = [NSURL URLWithString:nsUrlStr];
    if (!nsUrl || !nsUrl.scheme) {
      nsUrl = [NSURL URLWithString:[@"https://" stringByAppendingString:nsUrlStr]];
    }
    if (nsUrl) {
      if (!nsUrl.isFileURL) {
        nsUrl = [SlatePrivacySecurity sanitizedURLForNavigation:nsUrl];
      }
      if (nsUrl.isFileURL) {
        delegate_.typedFileURL=nsUrl;
        NSURL* readAccess = nsUrl;
        [web_view_ loadFileURL:nsUrl allowingReadAccessToURL:readAccess];
      } else {
        [web_view_ loadRequest:[NSURLRequest requestWithURL:nsUrl]];
      }
    }
  }

  void back() override {
    if (web_view_ && web_view_.canGoBack) {
      sync_anti_flash_background();
      [web_view_ goBack];
    }
  }

  void forward() override {
    if (web_view_ && web_view_.canGoForward) {
      sync_anti_flash_background();
      [web_view_ goForward];
    }
  }

  std::vector<HistoryStop> history_stops(bool back) override {
    std::vector<HistoryStop> stops;
    if (!web_view_) return stops;
    NSArray<WKBackForwardListItem*>* items = back ? web_view_.backForwardList.backList : web_view_.backForwardList.forwardList;
    if (!items.count) return stops;
    const NSUInteger maxStops = 12;
    if (back) {
      int idx = 0;
      for (NSInteger i = (NSInteger)items.count - 1; i >= 0 && stops.size() < maxStops; --i, ++idx) {
        WKBackForwardListItem* item = items[(NSUInteger)i];
        HistoryStop stop;
        stop.title = item.title.length ? item.title.UTF8String : (item.URL.host.length ? item.URL.host.UTF8String : "");
        stop.url = item.URL.absoluteString.length ? item.URL.absoluteString.UTF8String : "";
        stop.index = idx;
        stops.push_back(std::move(stop));
      }
    } else {
      for (NSUInteger i = 0; i < items.count && stops.size() < maxStops; ++i) {
        WKBackForwardListItem* item = items[i];
        HistoryStop stop;
        stop.title = item.title.length ? item.title.UTF8String : (item.URL.host.length ? item.URL.host.UTF8String : "");
        stop.url = item.URL.absoluteString.length ? item.URL.absoluteString.UTF8String : "";
        stop.index = (int)i;
        stops.push_back(std::move(stop));
      }
    }
    return stops;
  }

  void go_to_history_stop(bool back, int index) override {
    if (!web_view_ || index < 0) return;
    NSArray<WKBackForwardListItem*>* items = back ? web_view_.backForwardList.backList : web_view_.backForwardList.forwardList;
    if (!items.count) return;
    NSInteger target = back ? ((NSInteger)items.count - 1 - index) : (NSInteger)index;
    if (target < 0 || target >= (NSInteger)items.count) return;
    sync_anti_flash_background();
    [web_view_ goToBackForwardListItem:items[(NSUInteger)target]];
  }

  void wait_for_presentation(double timeout_seconds, std::function<void()> done) override {
    if (!done) return;
    if (web_view_ && [web_view_ isKindOfClass:[SlateSwipeWebView class]]) {
      auto sharedDone = std::make_shared<std::function<void()>>(std::move(done));
      [(SlateSwipeWebView*)web_view_ waitForNextPresentationWithin:timeout_seconds completion:^{
        if (sharedDone && *sharedDone) (*sharedDone)();
      }];
      return;
    }
    done();
  }

  void reload() override {
    if (web_view_) {
      sync_anti_flash_background();
      [web_view_ reload];
    }
  }

  void reload_ignore_cache() override {
    if (web_view_) {
      sync_anti_flash_background();
      [web_view_ reloadFromOrigin];
    }
  }

  void focus() override {
    if (web_view_ && web_view_.window) {
      [web_view_.window makeFirstResponder:web_view_];
    }
  }

  void blur() override {
    if (web_view_ && web_view_.window && web_view_.window.firstResponder == web_view_) {
      [web_view_.window makeFirstResponder:nil];
    }
  }

  void execute_script(const std::string& source) override {
    if (web_view_) {
      [web_view_ evaluateJavaScript:[NSString stringWithUTF8String:source.c_str()]
                  completionHandler:^(id result, NSError* error) {
        if (error) {
          fprintf(stderr, "SLATE_JS_ERROR: %s\n", error.localizedDescription.UTF8String);
        } else if (result) {
          fprintf(stderr, "SLATE_JS_RESULT: %s\n", [NSString stringWithFormat:@"%@", result].UTF8String);
        }
      }];
    }
  }

  void fill_credentials(const std::string& username, const std::string& password) override {
    if (!web_view_ || incognito_ || !SlatePasswordServices.autofillEnabled) return;
    NSURL* url = web_view_.URL;
    if (!url) return;
    NSString* scheme = url.scheme.lowercaseString;
    NSString* host = url.host.lowercaseString;
    if (![scheme isEqualToString:@"https"] && ![host isEqualToString:@"localhost"] && ![host isEqualToString:@"127.0.0.1"]) {
      fprintf(stderr, "SLATE_AUTOFILL_REJECT insecure origin: %s\n", url.absoluteString.UTF8String ?: "");
      return;
    }
    NSString* uStr = [NSString stringWithUTF8String:username.c_str()];
    NSString* pStr = [NSString stringWithUTF8String:password.c_str()];
    NSURLComponents* trusted=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    trusted.path=@"";trusted.query=nil;trusted.fragment=nil;
    if(trusted.port.integerValue==443) trusted.port=nil;
    NSData* data=[NSJSONSerialization dataWithJSONObject:@[trusted.string ?: @""] options:0 error:nil];
    NSString* encoded=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString* js=[NSString stringWithFormat:@"(()=>{if(location.origin!==%@ [0])return;%@})();",encoded,
      [SlateFormRelay fillScriptWithUser:uStr password:pStr]];

    if (@available(macOS 11.0, *)) {
      [web_view_ evaluateJavaScript:js inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:nil];
    } else {
      [web_view_ evaluateJavaScript:js completionHandler:nil];
    }
    fprintf(stderr, "SLATE_AUTOFILL_FILLED\n");
  }

  // Slate note: This adapter currently reports only a limited observation; it does not inspect all
  // DOM/application state. Automatic page destruction must not rely on it.
  void inspect_protection() override {
    if (delegate_ && web_view_ && !closed_) {
      [delegate_ inspectProtectionAsync];
    }
  }

  void host_geometry_changed() override {
    if (web_view_) {
      if (web_view_.superview) {
        [NSAnimationContext beginGrouping];
        NSAnimationContext.currentContext.duration = 0.0;
        NSAnimationContext.currentContext.allowsImplicitAnimation = NO;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        NSRect parentBounds = web_view_.superview.bounds;
        if (!NSEqualRects(web_view_.frame, parentBounds)) {
          web_view_.frame = parentBounds;
        }
        [CATransaction commit];
        [NSAnimationContext endGrouping];
      }
      [web_view_ setNeedsLayout:YES];
    }
  }

  void set_zoom(double level) override {
    if (@available(macOS 11.0, *)) {
      if (web_view_) {
        // Chromium zoom level: level = log(scale) / log(1.2).
        // For WebKit pageZoom, scale is linear (1.0 = 100%).
        double scale = std::pow(1.2, level);
        if (scale <= 0.01 || !std::isfinite(scale)) scale = 1.0;
        if (std::abs(web_view_.pageZoom - scale) > 1e-4) {
          [SlatePasswordServices.shared close:web_view_];
          web_view_.pageZoom = scale;
        }
      }
    }
  }

  void set_high_refresh_rate(bool fast) override {
    if (web_view_ && web_view_.configuration && web_view_.configuration.preferences) {
      const bool allowFast = fast && !occluded_ && app_active_;
      [SlateFrameRate setFeatureValue:!allowFast inPreferences:web_view_.configuration.preferences];
    }
  }

  void set_occluded(bool occluded) override {
    if (occluded && ((delegate_ && delegate_.inFullscreen) || SlateWebViewIsInFullscreen(web_view_))) {
      occluded = false;
    }
    if (occluded_ == occluded) return;
    occluded_ = occluded;
    if (!occluded_ && media_suspended_) {
      set_media_suspended(false);
    }
    if (web_view_ && web_view_.configuration && web_view_.configuration.preferences) {
      const bool allowFast = [SlateFrameRate isFast] && !occluded_ && app_active_;
      [SlateFrameRate setFeatureValue:!allowFast inPreferences:web_view_.configuration.preferences];
    }
    if (muted_ && web_view_) {
      SlateApplyNativePageMute(web_view_, YES);
    }
    if (occluded_ && web_view_) {
      // Drop suspended back/forward page snapshots when hidden to free SPA DOM/JS heaps.
      SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
      if ([web_view_ respondsToSelector:clearBfcSel]) {
        reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(web_view_, clearBfcSel);
      }
    }
  }

  void set_media_suspended(bool suspended) override {
    if (!web_view_ || closed_) return;
    // Never suspend media playback while the page/video is in native fullscreen.
    if (suspended && ((delegate_ && delegate_.inFullscreen) || SlateWebViewIsInFullscreen(web_view_))) {
      suspended = false;
    }
    if (media_suspended_ == suspended) return;
    if (@available(macOS 12.0, *)) {
      if (suspended &&
          (web_view_.cameraCaptureState != WKMediaCaptureStateNone ||
           web_view_.microphoneCaptureState != WKMediaCaptureStateNone)) {
        return;
      }
      media_suspended_ = suspended;
      __weak WKWebView* weakWeb = web_view_;
      const BOOL keepMuted = muted_;
      [web_view_ setAllMediaPlaybackSuspended:suspended completionHandler:^{
        if (keepMuted) SlateApplyNativePageMute(weakWeb, YES);
      }];
      if (keepMuted) SlateApplyNativePageMute(web_view_, YES);
    } else {
      media_suspended_ = suspended;
    }
  }

  void set_muted(bool muted) override {
    muted_ = muted;
    if (delegate_) delegate_.pageMuted = muted;
    if (!web_view_ || closed_) return;
    SEL setMutedSel = NSSelectorFromString(@"_setPageMuted:");
    if ([web_view_ respondsToSelector:setMutedSel]) {
      SlateApplyNativePageMute(web_view_, muted);
    } else {
      const std::string js = muted
        ? "document.querySelectorAll('video, audio').forEach(function(el){ el.muted = true; });"
        : "document.querySelectorAll('video, audio').forEach(function(el){ el.muted = false; });";
      execute_script(js);
    }
  }

  void inspect_element() override {
    if (!web_view_ || closed_) return;
    @try {
      [web_view_.configuration.preferences setValue:@YES forKey:@"developerExtrasEnabled"];
    } @catch (NSException*) {}
    if (@available(macOS 13.3, *)) {
      web_view_.inspectable = YES;
    }
    SEL inspSel = NSSelectorFromString(@"_inspector");
    if ([web_view_ respondsToSelector:inspSel]) {
      id inspector = reinterpret_cast<id (*)(id, SEL)>(objc_msgSend)(web_view_, inspSel);
      SEL showSel = NSSelectorFromString(@"show");
      if (inspector && [inspector respondsToSelector:showSel]) {
        reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(inspector, showSel);
      }
    }
  }

  void set_app_active(bool active) override {
    if (!active && ((delegate_ && delegate_.inFullscreen) || SlateWebViewIsInFullscreen(web_view_))) {
      return;
    }
    if (app_active_ == active) return;
    app_active_ = active;
    if (!web_view_ || closed_) return;
    if (web_view_.configuration && web_view_.configuration.preferences) {
      const bool allowFast = [SlateFrameRate isFast] && !occluded_ && app_active_;
      [SlateFrameRate setFeatureValue:!allowFast inPreferences:web_view_.configuration.preferences];
    }
    if (muted_) SlateApplyNativePageMute(web_view_, YES);
    if (@available(macOS 11.0, *)) {
      NSString* js = active
        ? @"(function(){try{if(typeof window.__slateSetAppFocused==='function'){window.__slateSetAppFocused(true);return;}var vs=document.getElementsByTagName('video');for(var i=0;i<vs.length;i++){var v=vs[i];if(v&&v.__slateAppPaused){v.__slateAppPaused=false;if(v.paused&&!v.ended){var p=v.play();if(p&&p.catch)p.catch(function(){});}}}}catch(e){}})();"
        : @"(function(){try{if(document.fullscreenElement||document.webkitFullscreenElement)return;if(typeof window.__slateSetAppFocused==='function'){window.__slateSetAppFocused(false);return;}var vs=document.getElementsByTagName('video');for(var i=0;i<vs.length;i++){var v=vs[i];if(!v||v.paused||v.ended)continue;if(document.pictureInPictureElement===v||v.webkitPresentationMode==='picture-in-picture'||v.webkitPresentationMode==='fullscreen'||v.webkitDisplayingFullscreen)continue;if(v.muted||v.volume===0){v.__slateAppPaused=true;v.pause();}}}catch(e){}})();";
      [web_view_ evaluateJavaScript:js
                           inFrame:nil
                    inContentWorld:[WKContentWorld defaultClientWorld]
                 completionHandler:nil];
    }
  }

  void trim_memory() override {
    if (!web_view_ || closed_) return;
    SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
    if ([web_view_ respondsToSelector:clearBfcSel]) {
      reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(web_view_, clearBfcSel);
    }
    if (@available(macOS 11.0, *)) {
      [web_view_ evaluateJavaScript:@"if (typeof window.__slateTrimPageMemory === 'function') window.__slateTrimPageMemory();"
                           inFrame:nil
                    inContentWorld:[WKContentWorld defaultClientWorld]
                 completionHandler:nil];
    }
  }

  void stop() override {
    if (web_view_) [web_view_ stopLoading];
  }

  // Slate note: Release native handlers and page-owned work through the engine close path, then notify the
  // application.
  void close() override {
    if (!closed_) {
      closed_ = true;
      [delegate_.faviconRequest cancel];
      delegate_.faviconRequest = nil;
      delegate_.events = nullptr;
      delegate_.webView = nil;
      [delegate_.mediaFrames removeAllObjects];
      if (web_view_) {
        @try {
          [web_view_ removeObserver:delegate_ forKeyPath:@"estimatedProgress"];
          [web_view_ removeObserver:delegate_ forKeyPath:@"title"];
          [web_view_ removeObserver:delegate_ forKeyPath:@"URL"];
          [web_view_ removeObserver:delegate_ forKeyPath:@"canGoBack"];
          [web_view_ removeObserver:delegate_ forKeyPath:@"canGoForward"];
          if (@available(macOS 12.0, *)) {
            [web_view_ removeObserver:delegate_ forKeyPath:@"themeColor"];
          }
        } @catch(id e) {}

        if (@available(macOS 12.0, *)) {
          [web_view_ pauseAllMediaPlaybackWithCompletionHandler:nil];
          [web_view_ closeAllMediaPresentationsWithCompletionHandler:nil];
        }
        {
          SEL clearBfcSel = NSSelectorFromString(@"_clearBackForwardCache");
          if ([web_view_ respondsToSelector:clearBfcSel]) {
            reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(web_view_, clearBfcSel);
          }
        }
        if (@available(macOS 11.0, *)) {
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateWebStore" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:kSlateSwipeScrollMessageName contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateMedia" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateTheme" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateImageDownload" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slatePiP" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateLinkContext" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slatePeek" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:[SlateFormRelay messageName] contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateAutofill" contentWorld:[WKContentWorld defaultClientWorld]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slatePreconnect" contentWorld:[WKContentWorld defaultClientWorld]];
        } else {
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:kSlateSwipeScrollMessageName];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateMedia"];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateTheme"];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateImageDownload"];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slatePiP"];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:[SlateFormRelay messageName]];
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateAutofill"];
        }
        [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"omidJsSessionService"];
        [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateExtShim"];
        [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateHistory"];
        if (getenv("SLATE_DEBUG_CONSOLE")) {
          [web_view_.configuration.userContentController removeScriptMessageHandlerForName:@"slateConsole"];
        }
        [web_view_ stopLoading];
        [web_view_.configuration.userContentController removeAllUserScripts];
        [web_view_.configuration.userContentController removeAllContentRuleLists];
        [web_view_ removeFromSuperview];
        web_view_.navigationDelegate = nil;
        web_view_.UIDelegate = nil;
        {
          SEL closeSel = NSSelectorFromString(@"_close");
          if ([web_view_ respondsToSelector:closeSel]) {
            reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(web_view_, closeSel);
          }
        }
        web_view_ = nil;
      }

      delegate_ = nil;
      if (events_.close_ready) events_.close_ready();
      if (events_.closed) events_.closed();
    }
  }

 private:
  EngineEvents events_;
  WKWebView* __strong web_view_ = nil;
  SlateWebNavigationDelegate* __strong delegate_ = nil;
  bool incognito_ = false;
  bool occluded_ = false;
  bool app_active_ = true;
  bool media_suspended_ = false;
  bool muted_ = false;
  bool closed_ = false;
};

static WKWebView* BuildSpareWebView(WKWebsiteDataStore* store) {
  if (!store) store = [WKWebsiteDataStore defaultDataStore];
  SlateInstallPeekClickMonitor();
  WKWebViewConfiguration* config = [[WKWebViewConfiguration alloc] init];
  config.processPool = GetSharedProcessPool(false);
  config.applicationNameForUserAgent = SlateSafariApplicationName();
  if (@available(macOS 15.4, *)) {
    WKWebExtensionController* extCtrl = [SlateExtensionsManager sharedManager].controller;
    if (extCtrl) config.webExtensionController = extCtrl;
  }
  config.websiteDataStore = store;
  [KnownDataStores() addObject:store];
  if (@available(macOS 11.3, *)) {
    config.upgradeKnownHostsToHTTPS = [SlatePrivacySecurity httpsOnlyEnabled];
  }
  config.allowsAirPlayForMediaPlayback = YES;
  config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAudio;
  if (@available(macOS 10.15, *)) {
    WKWebpagePreferences* prefs = [[WKWebpagePreferences alloc] init];
    prefs.allowsContentJavaScript = YES;
    prefs.preferredContentMode = WKContentModeDesktop;
    config.defaultWebpagePreferences = prefs;
    config.preferences.fraudulentWebsiteWarningEnabled = YES;
  }
  // Route all window.open() calls through our delegate gatekeeper.
  config.preferences.javaScriptCanOpenWindowsAutomatically = YES;
  if (@available(macOS 12.3, *)) {
    config.preferences.elementFullscreenEnabled = YES;
    config.preferences.siteSpecificQuirksModeEnabled = YES;
  }
  if (@available(macOS 14.0, *)) {
    config.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicySuspend;
  }
  for (NSString* selName in @[
    @"_setDOMTimersThrottlingEnabled:",
    @"_setHiddenPageDOMTimerThrottlingEnabled:",
    @"_setHiddenPageDOMTimerThrottlingAutoIncreases:",
    @"_setHiddenPageCSSAnimationSuspensionEnabled:",
    @"_setPageVisibilityBasedProcessSuppressionEnabled:",
    @"_setAnimatedImageAsyncDecodingEnabled:",
    @"_setLargeImageAsyncDecodingEnabled:",
    @"_setAllowsPictureInPictureMediaPlayback:",
    @"_setFullScreenEnabled:"
  ]) {
    SEL s = NSSelectorFromString(selName);
    if ([config.preferences respondsToSelector:s]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, s, YES);
    }
  }
  {
    SEL setBackspaceNavSel = NSSelectorFromString(@"_setBackspaceKeyNavigationEnabled:");
    if ([config.preferences respondsToSelector:setBackspaceNavSel]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, setBackspaceNavSel, NO);
    }
  }
  [SlateFrameRate applyToPreferences:config.preferences];
    @try { [config.preferences setValue:@YES forKey:@"developerExtrasEnabled"]; } @catch (NSException*) {}

  if (![config urlSchemeHandlerForURLScheme:@"slate"]) {
    static SlateInternalSchemeHandler* sSpareInternalScheme = nil;
    static dispatch_once_t onceSpareScheme;
    dispatch_once(&onceSpareScheme, ^{ sSpareInternalScheme = [[SlateInternalSchemeHandler alloc] init]; });
    [config setURLSchemeHandler:sSpareInternalScheme forURLScheme:@"slate"];
  }

  WebKitShields::Shared().ApplyToUserContentController(config.userContentController, false);
  NSString* hardeningJs = [SlatePrivacySecurity hardeningScriptForIncognito:NO];
  if (hardeningJs.length > 0) {
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:hardeningJs
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO]];
  }
  if (!SlatePasswordServices.passkeysAvailable) {
    NSString* passkeysJs = [SlateFormRelay withoutPasskeysScript];
    if (@available(macOS 11.0, *)) {
      [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:passkeysJs
                                                                         injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                      forMainFrameOnly:NO
                                                                        inContentWorld:[WKContentWorld pageWorld]]];
    }
  }
  {
    static WKUserScript* sSpareAntiFlash = nil;
    if (!sSpareAntiFlash) {
      NSString* antiFlashJs = @R"JS(
        (function() {
          try {
            if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {
              const style = document.createElement('style');
              style.id = '__slate_anti_flash__';
              style.textContent = '@media (prefers-color-scheme: dark) { html:not([data-slate-ready]) { background-color: #121214 !important; color-scheme: dark; } }';
              if (document.documentElement) document.documentElement.appendChild(style);
              const cleanup = function() {
                const el = document.getElementById('__slate_anti_flash__');
                if (el) el.remove();
                if (document.documentElement) document.documentElement.setAttribute('data-slate-ready', 'true');
              };
              if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', cleanup, { once: true });
                window.addEventListener('load', cleanup, { once: true });
              } else cleanup();
            }
          } catch(e) {}
        })();
      )JS";
      sSpareAntiFlash = [[WKUserScript alloc] initWithSource:antiFlashJs
                                               injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                            forMainFrameOnly:YES];
    }
    [config.userContentController addUserScript:sSpareAntiFlash];
  }
  if (@available(macOS 11.0, *)) {
    WKContentWorld* cw = [WKContentWorld defaultClientWorld];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kMediaMonitorJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    NSNumber* memOptPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateMemoryOptimizerEnabled"];
    if (!memOptPref || memOptPref.boolValue) {
      [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kMemoryOptimizerJs]
                                                                         injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                      forMainFrameOnly:YES
                                                                        inContentWorld:cw]];
    }
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[SlateFormRelay formScript]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:kSlateDirtyFormWatchJs
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kAutofillJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:YES
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:kImageDownloadJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:kPageThemeJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:YES
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:SlateSwipeWatchScript()
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:SlatePeekAndContextScriptSource(SlatePeekModifierSetting())
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:kSlateHoverPreconnectJs
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:YES
                                                                      inContentWorld:cw]];
  }
  [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kExtensionShimsJs]
                                                                     injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                  forMainFrameOnly:YES]];

  SlateSwipeWebView* wv = [[SlateSwipeWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600) configuration:config];
  wv.hidden = YES;
  wv.wantsLayer = YES;
  wv.layer.opaque = YES;
  wv.layer.masksToBounds = NO;
  wv.allowsMagnification = YES;
  wv.magnification = 1.0;
  wv.allowsBackForwardNavigationGestures = NO;
  NSAppearance* curApp = NSApp.effectiveAppearance;
  const BOOL isDarkApp = [curApp.name isEqualToString:NSAppearanceNameDarkAqua] ||
    [[curApp bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
  NSColor* webBg = isDarkApp ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0]
                             : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
  if (@available(macOS 12.0, *)) wv.underPageBackgroundColor = webBg;
  wv.layer.backgroundColor = webBg.CGColor;
  return wv;
}

static void CloseAndReleaseWebView(WKWebView* wv) {
  if (!wv) return;
  [wv stopLoading];
  [wv.configuration.userContentController removeAllUserScripts];
  [wv.configuration.userContentController removeAllContentRuleLists];
  SEL closeSel = NSSelectorFromString(@"_close");
  if ([wv respondsToSelector:closeSel]) {
    reinterpret_cast<void (*)(id, SEL)>(objc_msgSend)(wv, closeSel);
  }
}

static void ScheduleSpareRefill(WKWebsiteDataStore* store, double delaySec) {
  if (getenv("SLATE_DISABLE_SPARE_WEBVIEW") || getenv("SLATE_DEBUG_CONSOLE")) return;
  const uint64_t gen = ++g_spare.generation;
  __weak WKWebsiteDataStore* weakStore = store ?: [WKWebsiteDataStore defaultDataStore];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (g_spare.generation != gen || g_spare.webView != nil) return;
    WKWebsiteDataStore* targetStore = weakStore ?: [WKWebsiteDataStore defaultDataStore];
    WKProcessPool* pool = GetSharedProcessPool(false);
    if ([pool respondsToSelector:@selector(_warmInitialProcess)]) {
      [pool _warmInitialProcess];
    }
    NSNumber* memOptPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateMemoryOptimizerEnabled"];
    g_spare.webView = (SlateSwipeWebView*)BuildSpareWebView(targetStore);
    g_spare.store = targetStore;
    g_spare.httpsOnly = [SlatePrivacySecurity httpsOnlyEnabled];
    g_spare.memOpt = (!memOptPref || memOptPref.boolValue);
    g_spare.shieldsEnabled = WebKitShields::Shared().IsEnabledForIncognito(false);
    g_spare.peekModifier = [SlatePeekModifierSetting() copy];
    if (getenv("SLATE_PERF_TRACE")) {
      fprintf(stderr, "SLATE_PERF spare_webview_warmed=1\n");
    }
  });
}

static WKWebView* TakeSpareWebView(WKWebsiteDataStore* targetStore) {
  if (getenv("SLATE_DISABLE_SPARE_WEBVIEW") || getenv("SLATE_DEBUG_CONSOLE")) return nil;
  if (!g_spare.webView) return nil;
  WKWebsiteDataStore* desired = targetStore ?: [WKWebsiteDataStore defaultDataStore];
  NSNumber* memOptPref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateMemoryOptimizerEnabled"];
  const BOOL desiredMemOpt = (!memOptPref || memOptPref.boolValue);
  const BOOL desiredHttps = [SlatePrivacySecurity httpsOnlyEnabled];
  const BOOL desiredShields = WebKitShields::Shared().IsEnabledForIncognito(false);
  NSString* desiredPeek = SlatePeekModifierSetting();
  if (g_spare.store != desired ||
      g_spare.httpsOnly != desiredHttps ||
      g_spare.memOpt != desiredMemOpt ||
      g_spare.shieldsEnabled != desiredShields ||
      ![g_spare.peekModifier isEqualToString:desiredPeek]) {
    CloseAndReleaseWebView(g_spare.webView);
    g_spare.webView = nil;
    g_spare.store = nil;
    ScheduleSpareRefill(desired, 0.6);
    return nil;
  }
  WKWebView* wv = g_spare.webView;
  g_spare.webView = nil;
  g_spare.store = nil;
  ScheduleSpareRefill(desired, 0.6);
  if (getenv("SLATE_PERF_TRACE")) {
    fprintf(stderr, "SLATE_PERF spare_webview_hit=1\n");
  }
  return wv;
}

void WarmSpareWebView(void* website_data_store) {
  WKWebsiteDataStore* store = website_data_store
      ? (__bridge WKWebsiteDataStore*)website_data_store
      : [WKWebsiteDataStore defaultDataStore];
  auto run = ^{
    if (g_spare.webView && g_spare.store != store) {
      CloseAndReleaseWebView(g_spare.webView);
      g_spare.webView = nil;
      g_spare.store = nil;
    }
    if (!g_spare.webView) {
      ScheduleSpareRefill(store, 0.5);
    }
  };
  if ([NSThread isMainThread]) run();
  else dispatch_async(dispatch_get_main_queue(), run);
}

void DropSpareWebView() {
  auto run = ^{
    ++g_spare.generation;
    if (g_spare.webView) {
      CloseAndReleaseWebView(g_spare.webView);
      g_spare.webView = nil;
      g_spare.store = nil;
    }
  };
  if ([NSThread isMainThread]) run();
  else dispatch_async(dispatch_get_main_queue(), run);
}

void PreconnectOrigin(const std::string& url, bool incognito) {
  if (incognito || url.empty()) return;
  NSString* nsUrl = [NSString stringWithUTF8String:url.c_str()];
  if (!nsUrl.length) return;
  if ([NSThread isMainThread]) {
    RunPreconnectInternal(nil, nsUrl, false, /*httpsOnly=*/false);
  } else {
    dispatch_async(dispatch_get_main_queue(), ^{
      RunPreconnectInternal(nil, nsUrl, false, /*httpsOnly=*/false);
    });
  }
}

std::unique_ptr<BrowserEngine> make_webkit_engine(void* native_view, EngineEvents events,
                                                const std::string& url, ShieldController* shields,
                                                bool incognito, void* website_data_store, void* popup_configuration) {
  if (!incognito && !popup_configuration) {
    WKWebsiteDataStore* targetStore = website_data_store
        ? (__bridge WKWebsiteDataStore*)website_data_store
        : [WKWebsiteDataStore defaultDataStore];
    if (WKWebView* spare = TakeSpareWebView(targetStore)) {
      return std::make_unique<WebKitEngine>(native_view, spare, std::move(events), shields, false, url);
    }
    ScheduleSpareRefill(targetStore, 0.6);
  }
  return std::make_unique<WebKitEngine>(native_view, std::move(events), url, shields, incognito, website_data_store, popup_configuration);
}

void* create_peek_webview(void* website_data_store, bool incognito, ShieldController* shields, const std::string& url) {
  (void)shields;
  SlateInstallPeekClickMonitor();
  WKWebViewConfiguration* config = [[WKWebViewConfiguration alloc] init];
  config.processPool = GetSharedProcessPool(incognito);
  config.applicationNameForUserAgent = SlateSafariApplicationName();
  if (@available(macOS 15.4, *)) {
    WKWebExtensionController* extCtrl = [SlateExtensionsManager sharedManager].controller;
    if (extCtrl) config.webExtensionController = extCtrl;
  }
  if (incognito) {
    WKWebsiteDataStore* privateStore = [WKWebsiteDataStore nonPersistentDataStore];
    [SlatePrivacySecurity applyIncognitoProxyToDataStore:privateStore];
    config.websiteDataStore = privateStore;
  } else if (website_data_store) {
    config.websiteDataStore = (__bridge WKWebsiteDataStore*)website_data_store;
  } else {
    config.websiteDataStore = [WKWebsiteDataStore defaultDataStore];
  }
  if (config.websiteDataStore) {
    [KnownDataStores() addObject:config.websiteDataStore];
  }
  if (@available(macOS 11.3, *)) {
    config.upgradeKnownHostsToHTTPS = [SlatePrivacySecurity httpsOnlyEnabled];
  }
  if (@available(macOS 10.15, *)) {
    WKWebpagePreferences* prefs = [[WKWebpagePreferences alloc] init];
    prefs.allowsContentJavaScript = YES;
    prefs.preferredContentMode = WKContentModeDesktop;
    config.defaultWebpagePreferences = prefs;
    config.preferences.fraudulentWebsiteWarningEnabled = YES;
  }
  config.allowsAirPlayForMediaPlayback = YES;
  // Route all window.open() calls through our delegate gatekeeper.
  config.preferences.javaScriptCanOpenWindowsAutomatically = YES;
  config.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAudio;
  if (@available(macOS 12.3, *)) {
    config.preferences.elementFullscreenEnabled = YES;
    config.preferences.siteSpecificQuirksModeEnabled = YES;
  }
  if (@available(macOS 14.0, *)) {
    config.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicySuspend;
  }
  for (NSString* selName in @[
    @"_setDOMTimersThrottlingEnabled:",
    @"_setHiddenPageDOMTimerThrottlingEnabled:",
    @"_setHiddenPageDOMTimerThrottlingAutoIncreases:",
    @"_setHiddenPageCSSAnimationSuspensionEnabled:",
    @"_setPageVisibilityBasedProcessSuppressionEnabled:",
    @"_setAnimatedImageAsyncDecodingEnabled:",
    @"_setLargeImageAsyncDecodingEnabled:",
    @"_setAllowsPictureInPictureMediaPlayback:",
    @"_setFullScreenEnabled:"
  ]) {
    SEL s = NSSelectorFromString(selName);
    if ([config.preferences respondsToSelector:s]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, s, YES);
    }
  }
  {
    SEL setBackspaceNavSel = NSSelectorFromString(@"_setBackspaceKeyNavigationEnabled:");
    if ([config.preferences respondsToSelector:setBackspaceNavSel]) {
      reinterpret_cast<void (*)(id, SEL, BOOL)>(objc_msgSend)(config.preferences, setBackspaceNavSel, NO);
    }
  }
  [SlateFrameRate applyToPreferences:config.preferences];
    @try { [config.preferences setValue:@YES forKey:@"developerExtrasEnabled"]; } @catch (NSException*) {}

  if (![config urlSchemeHandlerForURLScheme:@"slate"]) {
    static SlateInternalSchemeHandler* sPeekInternalScheme = nil;
    static dispatch_once_t oncePeekScheme;
    dispatch_once(&oncePeekScheme, ^{ sPeekInternalScheme = [[SlateInternalSchemeHandler alloc] init]; });
    [config setURLSchemeHandler:sPeekInternalScheme forURLScheme:@"slate"];
  }

  // Attach full Shields + hardening + user scripts so Peek has adblock and promotes seamlessly into a full tab.
  WebKitShields::Shared().ApplyToUserContentController(config.userContentController, incognito);
  NSString* hardeningJs = [SlatePrivacySecurity hardeningScriptForIncognito:incognito];
  if (hardeningJs.length > 0) {
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:hardeningJs
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO]];
  }
  if (@available(macOS 11.0, *)) {
    WKContentWorld* cw = [WKContentWorld defaultClientWorld];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kMediaMonitorJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[SlateFormRelay formScript]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:kSlateDirtyFormWatchJs
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    if (!incognito) {
      [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kAutofillJs]
                                                                         injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                      forMainFrameOnly:YES
                                                                        inContentWorld:cw]];
    }
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:kImageDownloadJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:kPageThemeJs]
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                                    forMainFrameOnly:YES
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:SlateSwipeWatchScript()
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:SlatePeekAndContextScriptSource(SlatePeekModifierSetting())
                                                                       injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                    forMainFrameOnly:NO
                                                                      inContentWorld:cw]];
  }
  [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:[NSString stringWithUTF8String:slate::kExtensionShimsJs]
                                                                     injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                                  forMainFrameOnly:YES]];

  if (!url.empty()) {
    NSURL* u = [NSURL URLWithString:[NSString stringWithUTF8String:url.c_str()]];
    if (u) slate::WebKitShields::Shared().UpdateControllerForURL(config.userContentController, u);
  }
  SlateSwipeWebView* wv = [[SlateSwipeWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600) configuration:config];
  wv.peekMode = YES;
  wv.wantsLayer = YES;
  wv.allowsMagnification = YES;
  wv.magnification = 1.0;
  wv.allowsBackForwardNavigationGestures = NO;
  [wv calmHorizontalRubberBanding];
  NSAppearance* curApp = NSApp.effectiveAppearance;
  const BOOL isDarkApp = [curApp.name isEqualToString:NSAppearanceNameDarkAqua] ||
    [[curApp bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
  NSColor* webBg = isDarkApp ? [NSColor colorWithCalibratedRed:0.11 green:0.11 blue:0.12 alpha:1.0]
                             : [NSColor colorWithCalibratedRed:0.97 green:0.96 blue:0.95 alpha:1.0];
  if (@available(macOS 12.0, *)) wv.underPageBackgroundColor = webBg;
  wv.layer.backgroundColor = webBg.CGColor;
  [SlateLiveWebViews() addObject:wv];
  return (__bridge_retained void*)wv;
}

std::unique_ptr<BrowserEngine> adopt_webkit_engine(void* native_view, void* existing_web_view,
                                                   EngineEvents events, ShieldController* shields, bool incognito) {
  WKWebView* wv = (__bridge WKWebView*)existing_web_view;
  return std::make_unique<WebKitEngine>(native_view, wv, std::move(events), shields, incognito);
}

void* SharedWebKitProcessPool(bool incognito) {
  return (__bridge void*)GetSharedProcessPool(incognito);
}

void PurgeIncognitoStorage() {
  NSSet* websiteDataTypes = [WKWebsiteDataStore allWebsiteDataTypes];
  NSDate* epoch = [NSDate dateWithTimeIntervalSince1970:0];
  [[WKWebsiteDataStore nonPersistentDataStore] removeDataOfTypes:websiteDataTypes
                                                  modifiedSince:epoch
                                              completionHandler:^{}];
}

void PurgeWebKitMemoryCaches(bool aggressive) {
  auto run = ^{
    if (aggressive) {
      DropSpareWebView();
    }
    // Public Apple API: evict dead decoded images, scripts, stylesheets, and fonts from
    // WebCore::MemoryCache across all active WebContent processes without touching logins/cookies/playback.
    NSSet<NSString*>* memOnly = [NSSet setWithObject:WKWebsiteDataTypeMemoryCache];
    NSMutableSet<WKWebsiteDataStore*>* stores = [NSMutableSet set];
    WKWebsiteDataStore* def = [WKWebsiteDataStore defaultDataStore];
    if (def) [stores addObject:def];
    for (WKWebsiteDataStore* s in KnownDataStores()) {
      if (s) [stores addObject:s];
    }
    NSDate* past = [NSDate distantPast];
    for (WKWebsiteDataStore* store in stores) {
      [store removeDataOfTypes:memOnly modifiedSince:past completionHandler:^{}];
    }

    for (WKProcessPool* pool in @[g_sharedPool ?: (id)NSNull.null, g_incognitoPool ?: (id)NSNull.null]) {
      if (![pool isKindOfClass:[WKProcessPool class]]) continue;
      if ([pool respondsToSelector:@selector(_clearWebProcessCache)]) {
        [pool _clearWebProcessCache];
      }
      if (aggressive && [pool respondsToSelector:@selector(_garbageCollectJavaScriptObjectsForTesting)]) {
        [pool _garbageCollectJavaScriptObjectsForTesting];
      }
    }
  };
  if ([NSThread isMainThread]) {
    run();
  } else {
    dispatch_async(dispatch_get_main_queue(), run);
  }
}

} // namespace slate

// Add KVO implementation for SlateWebNavigationDelegate
@implementation SlateWebNavigationDelegate (KVO)

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
  if (!self.events || !self.webView) return;

  if ([keyPath isEqualToString:@"estimatedProgress"]) {
    if (self.events->loading_changed) {
      self.events->loading_changed(self.webView.loading, self.webView.estimatedProgress);
    }
  } else if ([keyPath isEqualToString:@"title"]) {
    if (self.events->title_changed && self.webView.title) {
      self.events->title_changed(self.webView.title.UTF8String ?: "");
    }
  } else if ([keyPath isEqualToString:@"URL"]) {
    if (self.events->address_changed && self.webView.URL) {
      self.events->address_changed(self.webView.URL.absoluteString.UTF8String ?: "");
    }
  } else if ([keyPath isEqualToString:@"canGoBack"] || [keyPath isEqualToString:@"canGoForward"]) {
    if (self.events->navigation_changed) {
      self.events->navigation_changed(self.webView.canGoBack, self.webView.canGoForward);
    }
  } else if ([keyPath isEqualToString:@"themeColor"]) {
    if (@available(macOS 12.0, *)) {
      if (!self.pageThemeReported && self.events->theme_color_changed && self.webView.themeColor) {
        NSColor* color = self.webView.themeColor;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [[color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] getRed:&r green:&g blue:&b alpha:&a];
        char hex[10];
        snprintf(hex, sizeof(hex), "#%02x%02x%02x", (int)(r * 255.0), (int)(g * 255.0), (int)(b * 255.0));
        self.events->theme_color_changed(hex);
      }
    }
  }
}

@end
