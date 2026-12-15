// File purpose: Starts Slate and coordinates native browser windows, tabs, split layouts, Spaces,
// navigation, media, and persistence. Objective-C++ lets this file manipulate C++ TabModel state
// and AppKit/WebKit objects together. The logical model and the runtimes collection have different
// ownership: metadata versus live engines/views.

#import "platform/macos/favicon_loader.h"
#import "platform/macos/interaction_feedback.h"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include "engine/webkit_engine.h"
#include "engine/webkit_shields.h"
#include "core/tab_model.h"
#include "core/navigation.h"
#include "core/shields.h"
#include "core/library.h"
#include "session_store.h"
#include "bookmark_store.h"
#import "platform/macos/bookmarks_panel.h"
#import "platform/macos/plate_components.h"
#include "platform/macos/active_browser_tab_shape.h"
#include "platform/macos/split_workspace.h"
#include "platform/macos/split_drag_intent.h"
#include "memory_monitor.h"
#include "core/credential_store.h"
#include "platform/macos/credential_persistence.h"
#include "platform/macos/browser_importer.h"
#import "platform/macos/passwords_panel.h"
#import "SlatePasswords-Swift.h"
#import "SlateSearch-Swift.h"
#import "window_chrome_layout.h"
#import "platform/macos/import_dialog.h"
#import "platform/macos/specs_panel.h"
#import "platform/macos/downloads_panel.h"
#import "platform/macos/download_manager.h"
#import "platform/macos/spaces_manager.h"
#import "platform/macos/settings_panel.h"
#import "platform/macos/extensions_manager.h"
#import "platform/macos/site_card_panel.h"
#import "platform/macos/float_window.h"
#import "platform/macos/form_relay.h"
#import "platform/macos/omnibox_overlay.h"
#import "platform/macos/peek_overlay.h"
#import "platform/macos/chat_panel.h"
#import "platform/macos/inspector_panel.h"
#import "platform/macos/find_bar.h"
#import "platform/macos/privacy_security.h"
#import "platform/macos/tab_switcher.h"
#import "platform/macos/app_updater.h"
#include "engine/floating_video_js.h"
#import <SecurityInterface/SFCertificatePanel.h>
#include <map>
#include <memory>
#include <set>
#include <vector>
#include <cmath>

using slate::TabId;
namespace {
constexpr CGFloat kTitlebarHeight=42;
constexpr CGFloat kToolbarHeight=52;
constexpr CGFloat kSidebarOpenWidth=260;
constexpr CGFloat kRailBubble=46;
constexpr CGFloat kRailMark=26;
CGFloat RailMarkForWidth(CGFloat width) {
 return MIN(30.0, MAX(kRailMark, round(width * 0.44)));
}
constexpr CGFloat kRailRow=52;
constexpr CGFloat kSidebarBubbleWidth=78;
constexpr CGFloat kSidebarLabelWidth=148;
constexpr CGFloat kSidebarMinWidth=kSidebarBubbleWidth;
constexpr CGFloat kSidebarHeaderHeight=36;

// Ardia sidebar motion curves & layout metrics (preserving Slate's theme palette)
constexpr CGFloat kArdiaRowHeight = 34.0;
constexpr CGFloat kArdiaRowGap = 3.0;
constexpr CGFloat kArdiaRowPitch = kArdiaRowHeight + kArdiaRowGap; // 37pt
constexpr CGFloat kArdiaRowRadius = 10.0;
constexpr CGFloat kArdiaPinnedHeight = 41.0;
constexpr CGFloat kArdiaPinnedGap = 6.0;
constexpr CGFloat kArdiaPinnedMinTile = 50.0;
constexpr int     kArdiaPinnedBalancedMaxCols = 4;
constexpr CGFloat kArdiaPinnedRadius = 10.0;
constexpr CGFloat kArdiaGroupRadius = 12.0;
constexpr CGFloat kArdiaGroupIndent = 16.0;
constexpr CGFloat kArdiaGroupInset = 3.0;
constexpr CGFloat kArdiaGroupBorder = 0.5;
constexpr NSTimeInterval kArdiaDockShowDuration   = 0.20; // DOCK_SLIDE (0.42, 0, 0.58, 1)
constexpr NSTimeInterval kArdiaDockHideDuration   = 0.10; // ARC_HIDE_MS easeOutCubic
constexpr NSTimeInterval kArdiaPeekInDuration     = 0.15; // PEEK_IN_MS easeOutCubic
constexpr NSTimeInterval kArdiaPeekOutDuration    = 0.15; // ARC_PEEK_OUT_MS easeInOutCubic
constexpr NSTimeInterval kArdiaPeekCloseDelay     = 0.20; // PEEK_CLOSE_DELAY_MS
constexpr NSTimeInterval kArdiaListSlideDuration  = 0.14; // SIDEBAR_MOTION.listSlide
constexpr NSTimeInterval kArdiaListFadeDuration   = 0.10; // SIDEBAR_MOTION.listFade
constexpr NSTimeInterval kArdiaListAppearDuration = 0.14; // SIDEBAR_MOTION.listAppear
constexpr NSTimeInterval kArdiaFoldDuration       = 0.15; // SIDEBAR_MOTION.fold
constexpr NSTimeInterval kArdiaHoverInDuration    = 0.05; // hoverFade.show
constexpr NSTimeInterval kArdiaHoverOutDuration   = 0.20; // hoverFade.hide

static inline BOOL ArdiaReduceMotion(void) {
 return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}
static inline CAMediaTimingFunction* ArdiaCurveEnter(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.33f :1.0f :0.68f :1.0f];
}
static inline CAMediaTimingFunction* ArdiaCurveDockSlide(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.42f :0.0f :0.58f :1.0f];
}
static inline CAMediaTimingFunction* ArdiaCurveInOutCubic(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.65f :0.0f :0.35f :1.0f];
}
static inline CAMediaTimingFunction* ArdiaCurveCssEase(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.25f :0.10f :0.25f :1.0f];
}
static inline CAMediaTimingFunction* ArdiaCurveCssEaseOut(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.0f :0.0f :0.58f :1.0f];
}
static inline CAMediaTimingFunction* ArdiaCurveHoverFade(void) {
 return [CAMediaTimingFunction functionWithControlPoints:0.25f :0.46f :0.45f :0.94f];
}
static CASpringAnimation* ArdiaSpringAnimation(NSString* keyPath, double response, double dampingRatio) {
 CASpringAnimation* anim = [CASpringAnimation animationWithKeyPath:keyPath];
 const double omega = (2.0 * M_PI) / MAX(0.05, response);
 anim.mass = 1.0;
 anim.stiffness = omega * omega;
 anim.damping = 2.0 * dampingRatio * omega;
 anim.duration = MIN(0.65, anim.settlingDuration);
 return anim;
}
static void ArdiaAnimatePressScale(CALayer* layer, CGFloat targetScale, BOOL pressing) {
 if(!layer || ArdiaReduceMotion()) return;
 const CGPoint center = CGPointMake(NSMidX(layer.bounds), NSMidY(layer.bounds));
 CATransform3D t = CATransform3DIdentity;
 if(fabs(targetScale - 1.0) > 0.001) {
  t = CATransform3DTranslate(t, center.x, center.y, 0);
  t = CATransform3DScale(t, targetScale, targetScale, 1.0);
  t = CATransform3DTranslate(t, -center.x, -center.y, 0);
 }
 CASpringAnimation* anim = ArdiaSpringAnimation(@"transform", pressing ? 0.12 : 0.24, pressing ? 1.0 : 0.78);
 CALayer* pres = layer.presentationLayer;
 anim.fromValue = [NSValue valueWithCATransform3D:pres ? pres.transform : layer.transform];
 anim.toValue = [NSValue valueWithCATransform3D:t];
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 layer.transform = t;
 [CATransaction commit];
 [layer addAnimation:anim forKey:@"ardiaPressScale"];
}
static NSImage* ArdiaSnapshotView(NSView* view) {
 if(!view || NSWidth(view.bounds) < 1 || NSHeight(view.bounds) < 1) return nil;
 NSBitmapImageRep* rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
 if(!rep) return nil;
 [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
 NSImage* img = [[NSImage alloc] initWithSize:view.bounds.size];
 [img addRepresentation:rep];
 return img;
}
constexpr CGFloat kCompactTabWidth=30;
constexpr CGFloat kTabHeight=38;
constexpr CGFloat kOmniboxWidth=860;
constexpr CGFloat kOmniboxHeight=38;
constexpr CGFloat kHomeSearchHeight=48;
constexpr CGFloat kPlateInset=6;
constexpr CGFloat kPlateGap=0;
constexpr CGFloat kPlateRadius=14;
constexpr CGFloat kBookmarksBarHeight=30;
const int kZoomStops[]={25,33,50,67,75,80,90,100,110,125,150,175,200,250,300,400,500};
int NextZoomPercent(int current, int delta) {
 const int count=(int)(sizeof(kZoomStops)/sizeof(kZoomStops[0]));
 if(delta>0) {
  for(int i=0;i<count;++i) if(kZoomStops[i]>current) return kZoomStops[i];
  return kZoomStops[count-1];
 }
 if(delta<0) {
  for(int i=count-1;i>=0;--i) if(kZoomStops[i]<current) return kZoomStops[i];
  return kZoomStops[0];
 }
 return 100;
}
double ZoomLevelForPercent(int percent) {
 return std::log(MAX(0.25, percent/100.0))/std::log(1.2);
}
CGFloat ClampSidebarWidth(CGFloat width, CGFloat windowWidth) {
 CGFloat maxW=MAX(kSidebarOpenWidth, windowWidth>1 ? windowWidth*0.72 : 560);
 return MAX(kSidebarBubbleWidth, MIN(maxW, width));
}
CGFloat SnapSidebarWidth(CGFloat width, CGFloat windowWidth) {
 width=ClampSidebarWidth(width, windowWidth);
 if(width<kSidebarLabelWidth) return kSidebarBubbleWidth;
 return width;
}
slate::NavigationDecision ResolveSearchAddress(std::string_view raw, BOOL committed=YES, NSString* siteTemplate=nil) {
 NSString* text=[[NSString alloc] initWithBytes:raw.data() length:raw.size() encoding:NSUTF8StringEncoding] ?: @"";
 NSDictionary* result=[SlateSearchServices resolve:text committed:committed siteTemplate:siteTemplate];
 slate::InputKind kind=slate::InputKind::Invalid;
 if([result[@"kind"] isEqual:@"url"]) kind=slate::InputKind::Url;
 if([result[@"kind"] isEqual:@"search"]) kind=slate::InputKind::Search;
 return {kind, std::string([result[@"url"] UTF8String] ?: "")};
}
void CollectOmniboxBookmarks(NSArray<SlateBookmark*>* nodes, NSString* query, NSMutableArray* results) {
 for(SlateBookmark* node in nodes) {
  if(results.count>=30) return;
  if(node.isFolder) { CollectOmniboxBookmarks(node.children,query,results); continue; }
  if([node.url rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound || [node.title rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound)
   [results addObject:@{@"url":node.url ?: @"",@"title":node.title ?: @""}];
 }
}
NSString* DataDirectory() {
 NSString* override=NSProcessInfo.processInfo.environment[@"SLATE_DATA_DIR"];
 if(override.length && override.isAbsolutePath) return override;
 NSString* support=NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
 return [support stringByAppendingPathComponent:@"Slate"];
}
NSString* Text(const std::string& value) {
 return [NSString stringWithUTF8String:value.c_str()] ?: @"";
}
NSString* PrefsPath() { return [DataDirectory() stringByAppendingPathComponent:@"ui.json"]; }
NSString* BookmarksPath() { return [DataDirectory() stringByAppendingPathComponent:@"bookmarks.json"]; }
NSString* PasswordsPath() { return [DataDirectory() stringByAppendingPathComponent:@"passwords.dat"]; }
static void InstallCrashHandler(void) {
 NSSetUncaughtExceptionHandler([](NSException* exception) {
  NSString* line = [NSString stringWithFormat:@"%@ — %@: %@\n%@\n\n",
   [NSDate date], exception.name, exception.reason ?: @"?",
   [exception.callStackSymbols componentsJoinedByString:@"\n"]];
  NSString* dataDir = DataDirectory();
  if (dataDir.length) {
   [NSFileManager.defaultManager createDirectoryAtPath:dataDir withIntermediateDirectories:YES attributes:nil error:nil];
   NSString* crashLog = [dataDir stringByAppendingPathComponent:@"crash.log"];
   NSFileHandle* handle = [NSFileHandle fileHandleForWritingAtPath:crashLog];
   if (handle) {
    [handle seekToEndOfFile];
    [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [handle closeFile];
   } else {
    [line writeToFile:crashLog atomically:YES encoding:NSUTF8StringEncoding error:nil];
   }
  }
 });
}
struct SideRow {
 enum class Kind { Tab, Group, NewTab } kind=Kind::Tab;
 TabId tab=0;
 std::string group;
};
struct UiPrefs { BOOL vertical=NO; BOOL collapsed=NO; BOOL allowHideIconSidebar=NO; CGFloat sidebarWidth=kSidebarOpenWidth; NSString* accent=@"graphite"; NSString* accentHex=@""; NSString* accentHex2=@""; BOOL showBookmarksBar=YES; CGFloat graniteIntensity=0.0; int themeMode=0; BOOL pages120Hz=YES; int tabStyle=1; TabId splitLeft=0; TabId splitRight=0; double splitRatio=0.5; BOOL splitRightActive=NO; std::vector<slate::SplitPair> splitGroups; };
NSColor* ColorSRGB(CGFloat r, CGFloat g, CGFloat b) {
 return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
}
NSColor* ColorFromHex(NSString* hex) {
 if(hex.length<7 || ![hex hasPrefix:@"#"]) return nil;
 unsigned int value=0;
 NSScanner* scanner=[NSScanner scannerWithString:[hex substringFromIndex:1]];
 if(![scanner scanHexInt:&value]) return nil;
 return ColorSRGB(((value>>16)&0xff)/255.0, ((value>>8)&0xff)/255.0, (value&0xff)/255.0);
}
CGFloat ColorLuma(NSColor* color) {
 if(!color) return 1;
 NSColor* rgb=[color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: color;
 auto lin=[](CGFloat x){ return x<=0.04045 ? x/12.92 : std::pow((x+0.055)/1.055, 2.4); };
 return 0.2126*lin(rgb.redComponent)+0.7152*lin(rgb.greenComponent)+0.0722*lin(rgb.blueComponent);
}
BOOL ColorIsDark(NSColor* color) { return ColorLuma(color)<0.42; }
NSColor* ChromeTabStripColor(NSColor* toolbarColor) {
 if(!toolbarColor) return NSColor.windowBackgroundColor;
 const BOOL dark=ColorIsDark(toolbarColor);
 return [toolbarColor blendedColorWithFraction:dark ? 0.06 : 0.04
  ofColor:dark ? NSColor.whiteColor : NSColor.blackColor] ?: toolbarColor;
}
BOOL ColorsEqual(NSColor* a, NSColor* b) {
 if(a==b) return YES;
 if(!a || !b) return NO;
 NSColor* left=[a colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: a;
 NSColor* right=[b colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: b;
 return fabs(left.redComponent-right.redComponent)<0.012 &&
        fabs(left.greenComponent-right.greenComponent)<0.012 &&
        fabs(left.blueComponent-right.blueComponent)<0.012 &&
        fabs(left.alphaComponent-right.alphaComponent)<0.012;
}
NSColor* InkOn(NSColor* bg) {
 return ColorIsDark(bg) ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.95] : [NSColor colorWithCalibratedWhite:0.11 alpha:0.92];
}
NSColor* MutedInkOn(NSColor* bg) {
 return ColorIsDark(bg) ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.60] : [NSColor colorWithCalibratedWhite:0.11 alpha:0.58];
}
NSString* HexFromColor(NSColor* color) {
 NSColor* rgb=[color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
 if(!rgb) return @"#E8E8EE";
 return [NSString stringWithFormat:@"#%02X%02X%02X",
  (int)llround(rgb.redComponent*255),(int)llround(rgb.greenComponent*255),(int)llround(rgb.blueComponent*255)];
}
NSColor* AdaptedCustomAccent(NSColor* base, BOOL dark) {
 if(!base) return nil;
 NSColor* srgb=[base colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: base;
 CGFloat h=0, s=0, b=0, a=1;
 [srgb getHue:&h saturation:&s brightness:&b alpha:&a];
 // Preserve true pitch black in Dark Mode and true pure white in Light Mode,
 // flipping cleanly between #000000 and #FFFFFF when switching Light/Dark appearance.
 if((b <= 0.08 && s <= 0.12) || (b >= 0.94 && s <= 0.08)) {
  return dark ? ColorSRGB(0.0, 0.0, 0.0) : ColorSRGB(1.0, 1.0, 1.0);
 }
 if(dark) {
  // Always produce a deep, rich dark-mode surface preserving the chosen hue.
  CGFloat darkS = MIN(s, 0.42);
  CGFloat darkB = 0.11 + MIN(b, 1.0) * 0.08; // 0.11 .. 0.19
  return [NSColor colorWithHue:h saturation:darkS brightness:darkB alpha:1.0];
 } else {
  // If the stored custom color is dark, lift it to a soft light-mode tint;
  // otherwise keep the user's light color cleanly.
  if(ColorIsDark(srgb)) {
   CGFloat lightS = MIN(s, 0.24);
   CGFloat lightB = 0.90 + MIN(b, 0.5) * 0.12;
   return [NSColor colorWithHue:h saturation:lightS brightness:MIN(lightB, 0.97) alpha:1.0];
  }
  return srgb;
 }
}
NSColor* ChromeAccent(NSString* ident, NSString* hex, BOOL dark) {
 if([ident isEqualToString:@"custom"]) {
  NSColor* custom=ColorFromHex(hex);
  if(custom) return AdaptedCustomAccent(custom, dark);
 }
 if([ident isEqualToString:@"slate"])
  return dark ? ColorSRGB(0.106,0.122,0.149) : ColorSRGB(0.914,0.929,0.949);
 if([ident isEqualToString:@"graphite"])
  return dark ? ColorSRGB(0.0,0.0,0.0) : ColorSRGB(1.0,1.0,1.0);
 if([ident isEqualToString:@"sand"])
  return dark ? ColorSRGB(0.133,0.122,0.106) : ColorSRGB(0.949,0.929,0.902);
 if([ident isEqualToString:@"sky"])
  return dark ? ColorSRGB(0.086,0.125,0.169) : ColorSRGB(0.902,0.937,0.969);
 if([ident isEqualToString:@"sage"])
  return dark ? ColorSRGB(0.090,0.133,0.114) : ColorSRGB(0.910,0.941,0.922);
 if([ident isEqualToString:@"rose"])
  return dark ? ColorSRGB(0.149,0.102,0.118) : ColorSRGB(0.957,0.914,0.925);
 if([ident isEqualToString:@"mauve"])
  return dark ? ColorSRGB(0.125,0.106,0.157) : ColorSRGB(0.937,0.922,0.957);
 if([ident isEqualToString:@"coral"])
  return dark ? ColorSRGB(0.153,0.110,0.098) : ColorSRGB(0.961,0.925,0.910);
 if([ident isEqualToString:@"peach"])
  return dark ? ColorSRGB(0.149,0.118,0.094) : ColorSRGB(0.965,0.937,0.902);
 if([ident isEqualToString:@"marigold"])
  return dark ? ColorSRGB(0.145,0.129,0.086) : ColorSRGB(0.961,0.945,0.894);
 return dark ? ColorSRGB(0.0,0.0,0.0) : ColorSRGB(1.0,1.0,1.0);
}
// Appearance-adapted outer border color derived directly from the user's chosen Settings accent.
NSColor* SplitAccentBorderColor(NSString* ident, NSString* hex, BOOL dark) {
 NSColor* raw = ([ident isEqualToString:@"custom"] && hex.length) ? ColorFromHex(hex) : nil;
 NSColor* base = raw ?: ChromeAccent(ident, hex, dark);
 NSColor* srgb = [base colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: base;
 CGFloat h = 0, s = 0, b = 0, a = 1;
 [srgb getHue:&h saturation:&s brightness:&b alpha:&a];
 const BOOL neutral = (s < 0.04);
 if (dark) {
  CGFloat outS = neutral ? s : std::clamp(MAX(s, 0.45), 0.35, 0.80);
  CGFloat outB = neutral ? 0.66 : std::clamp(MAX(b, 0.72), 0.65, 0.90);
  return [NSColor colorWithHue:h saturation:outS brightness:outB alpha:0.94];
 } else {
  CGFloat outS = neutral ? s : std::clamp(MAX(s, 0.50), 0.40, 0.85);
  CGFloat outB = neutral ? 0.40 : std::clamp(MIN(b, 0.56), 0.38, 0.62);
  return [NSColor colorWithHue:h saturation:outS brightness:outB alpha:0.90];
 }
}
NSArray<NSDictionary*>* AccentCatalog() {
 return @[
  @{@"id":@"slate",@"title":@"Slate"},
  @{@"id":@"graphite",@"title":@"Graphite"},
  @{@"id":@"sand",@"title":@"Warm Stone"},
  @{@"id":@"sky",@"title":@"Mist Blue"},
  @{@"id":@"sage",@"title":@"Eucalyptus"},
  @{@"id":@"rose",@"title":@"Blush"},
  @{@"id":@"mauve",@"title":@"Iris"},
  @{@"id":@"coral",@"title":@"Terracotta"},
  @{@"id":@"peach",@"title":@"Apricot"},
  @{@"id":@"marigold",@"title":@"Ochre"}
 ];
}
NSColor* HostColor(NSString* host) {
 NSUInteger hash=host.hash;
 const CGFloat hue=((hash>>8)&0xff)/255.0;
 const CGFloat sat=0.42+((hash>>16)&0x3f)/255.0;
 const CGFloat brt=0.62+((hash>>24)&0x3f)/400.0;
 return [NSColor colorWithHue:hue saturation:sat brightness:brt alpha:1];
}
static NSImage* SlateCachedSymbol(NSString* name, NSString* desc, CGFloat pt, NSFontWeight weight) {
 if(!name.length) return nil;
 static NSMutableDictionary<NSString*, NSImage*>* cache = nil;
 static dispatch_once_t once;
 dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
 NSString* key = [NSString stringWithFormat:@"%@|%.2f|%.3f", name, (double)pt, (double)weight];
 NSImage* hit = cache[key];
 if(hit) return hit;
 NSImage* img = nil;
 if(@available(macOS 11.0, *)) {
  img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:desc];
  if(img && pt > 0) {
   NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
   img = [img imageWithSymbolConfiguration:cfg] ?: img;
  }
 }
 if(img) {
  if(cache.count > 128) [cache removeAllObjects];
  cache[key] = img;
 }
 return img;
}

NSImage* LetterTile(NSString* letter, NSString* host, CGFloat size) {
 NSString* glyph=(letter.length ? [letter substringToIndex:1] : @"•").uppercaseString;
 NSString* key=[NSString stringWithFormat:@"%@|%@|%d", glyph, host ?: @"", (int)llround(size)];
 static NSCache<NSString*, NSImage*>* tileCache = nil;
 static dispatch_once_t once;
 dispatch_once(&once, ^{ tileCache = [[NSCache alloc] init]; tileCache.countLimit = 64; });
 NSImage* cached = [tileCache objectForKey:key];
 if(cached) return cached;
 NSColor* fill=HostColor(host.length ? host : glyph);
 NSImage* image=[NSImage imageWithSize:NSMakeSize(size,size) flipped:NO drawingHandler:^BOOL(NSRect rect) {
  NSBezierPath* path=[NSBezierPath bezierPathWithRoundedRect:rect xRadius:size/2.0 yRadius:size/2.0];
  [fill setFill];
  [path fill];
  NSMutableParagraphStyle* style=[NSMutableParagraphStyle new];
  style.alignment=NSTextAlignmentCenter;
  NSRect text=NSMakeRect(0, size*0.06, size, size*0.82);
  [glyph drawInRect:text withAttributes:@{
   NSFontAttributeName:[NSFont systemFontOfSize:size*0.56 weight:NSFontWeightSemibold],
   NSForegroundColorAttributeName:NSColor.whiteColor,
   NSParagraphStyleAttributeName:style
  }];
  return YES;
 }];
 [image setTemplate:NO];
 if(image) [tileCache setObject:image forKey:key];
 return image;
}
NSImage* ClipMark(NSImage* source, CGFloat size) {
 if(!source) return nil;
 static char kClipCacheKey;
 NSNumber* sizeKey = @((NSInteger)llround(size));
 NSMutableDictionary<NSNumber*, NSImage*>* perSource = objc_getAssociatedObject(source, &kClipCacheKey);
 NSImage* cached = perSource[sizeKey];
 if(cached) return cached;
 NSImage* image=[NSImage imageWithSize:NSMakeSize(size,size) flipped:NO drawingHandler:^BOOL(NSRect rect) {
  NSBezierPath* path=[NSBezierPath bezierPathWithRoundedRect:rect xRadius:4 yRadius:4];
  [path addClip];
  [source drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1
   respectFlipped:YES hints:@{NSImageHintInterpolation:@(NSImageInterpolationHigh)}];
  return YES;
 }];
 [image setTemplate:NO];
 if(image) {
  if(!perSource) {
   perSource = [NSMutableDictionary dictionaryWithCapacity:2];
   objc_setAssociatedObject(source, &kClipCacheKey, perSource, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if(perSource.count >= 4) [perSource removeAllObjects];
  perSource[sizeKey] = image;
 }
 return image;
}
NSImage* AccentSwatch(NSColor* color) {
 NSImage* image=[[NSImage alloc] initWithSize:NSMakeSize(12,12)];
 [image lockFocus];
 [color setFill];
 [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0.5,0.5,11,11) xRadius:3 yRadius:3] fill];
 [[color blendedColorWithFraction:0.25 ofColor:NSColor.blackColor] setStroke];
 NSBezierPath* stroke=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0.5,0.5,11,11) xRadius:3 yRadius:3];
 stroke.lineWidth=1;
 [stroke stroke];
 [image unlockFocus];
 [image setTemplate:NO];
 return image;
}
struct SlateGroupColorSpec {
 const char* id;
 const char* name;
 uint32_t hex;
};
static const SlateGroupColorSpec kSlateGroupColors[] = {
 {"grey",   "Grey",   0x8E8E93},
 {"blue",   "Blue",   0x4C8DF6},
 {"red",    "Red",    0xE5534B},
 {"yellow", "Yellow", 0xE3B341},
 {"green",  "Green",  0x3FB06C},
 {"pink",   "Pink",   0xDB61A2},
 {"purple", "Purple", 0x9B6CF0},
 {"cyan",   "Cyan",   0x35B8C6},
 {"orange", "Orange", 0xEE8434},
};
static NSColor* SlateGroupTintColor(const std::string& colorId) {
 if(colorId.empty() || colorId == "none") return nil;
 for(const auto& spec : kSlateGroupColors) {
  if(colorId == spec.id) {
   return [NSColor colorWithSRGBRed:((spec.hex >> 16) & 0xFF) / 255.0
                              green:((spec.hex >> 8) & 0xFF) / 255.0
                               blue:(spec.hex & 0xFF) / 255.0
                              alpha:1.0];
  }
 }
 return nil;
}
static NSImage* SlateGroupSwatchImage(const std::string& colorId, BOOL dark) {
 NSColor* tint = SlateGroupTintColor(colorId);
 NSImage* image = [NSImage imageWithSize:NSMakeSize(12, 12) flipped:NO drawingHandler:^BOOL(NSRect rect) {
  NSBezierPath* circle = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(rect, 1.0, 1.0)];
  if(colorId == "none") {
   [(dark ? [NSColor colorWithWhite:1.0 alpha:0.35] : [NSColor colorWithWhite:0.0 alpha:0.30]) setStroke];
   circle.lineWidth = 1.0;
   [circle stroke];
   NSBezierPath* slash = [NSBezierPath bezierPath];
   [slash moveToPoint:NSMakePoint(3.0, 3.0)];
   [slash lineToPoint:NSMakePoint(9.0, 9.0)];
   slash.lineWidth = 1.0;
   [slash stroke];
  } else if(tint) {
   [tint setFill];
   [circle fill];
  } else {
   [(dark ? [NSColor colorWithWhite:1.0 alpha:0.35] : [NSColor colorWithWhite:0.0 alpha:0.30]) setFill];
   [circle fill];
  }
  return YES;
 }];
 [image setTemplate:NO];
 return image;
}
static std::string SlateAutoGroupTitle(const std::vector<const slate::Tab*>& tabs) {
 auto tidyHost = [](const std::string& url) -> std::string {
  NSURL* parsed = [NSURL URLWithString:Text(url)];
  NSString* host = parsed.host.lowercaseString;
  if(!host.length) return "";
  if([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
  NSArray<NSString*>* parts = [host componentsSeparatedByString:@"."];
  NSString* label = host;
  if(parts.count >= 2) {
   NSString* second = parts[parts.count - 2];
   NSString* tld = parts.lastObject;
   if(parts.count >= 3 && second.length <= 3 && tld.length <= 2) {
    label = parts[parts.count - 3];
   } else {
    label = second;
   }
  }
  if(!label.length) return "";
  if([label isEqualToString:@"chatgpt"]) return "ChatGPT";
  if([label isEqualToString:@"github"]) return "GitHub";
  if([label isEqualToString:@"youtube"]) return "YouTube";
  if([label isEqualToString:@"linkedin"]) return "LinkedIn";
  if([label isEqualToString:@"openai"]) return "OpenAI";
  NSString* cap = [[label substringToIndex:1].uppercaseString stringByAppendingString:[label substringFromIndex:1]];
  return cap.UTF8String ?: "";
 };
 for(const auto* t : tabs) {
  if(!t || t->url.empty() || t->url == "about:blank") continue;
  std::string h = tidyHost(t->url);
  if(!h.empty()) return h;
 }
 for(const auto* t : tabs) {
  if(!t || t->title.empty() || t->title == "New tab" || t->title == "New Tab") continue;
  std::string title = t->title;
  if(title.size() > 28) title.resize(28);
  return title;
 }
 return "New Group";
}
UiPrefs LoadUiPrefs() {
 UiPrefs prefs;
 NSData* data=[NSData dataWithContentsOfFile:PrefsPath()];
 if(!data) return prefs;
 id root=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
 if(![root isKindOfClass:NSDictionary.class]) return prefs;
 NSDictionary* dict=root;
 if([dict[@"vertical_tabs"] isKindOfClass:NSNumber.class]) prefs.vertical=[dict[@"vertical_tabs"] boolValue];
 if([dict[@"sidebar_collapsed"] isKindOfClass:NSNumber.class]) prefs.collapsed=[dict[@"sidebar_collapsed"] boolValue];
 if([dict[@"tabs_collapsed"] isKindOfClass:NSNumber.class]) prefs.collapsed=[dict[@"tabs_collapsed"] boolValue];
 if([dict[@"allow_hide_icon_sidebar"] isKindOfClass:NSNumber.class]) prefs.allowHideIconSidebar=[dict[@"allow_hide_icon_sidebar"] boolValue];
 if([dict[@"sidebar_width"] isKindOfClass:NSNumber.class])
  prefs.sidebarWidth=ClampSidebarWidth([dict[@"sidebar_width"] doubleValue], 1200);
 if([dict[@"accent"] isKindOfClass:NSString.class] && [dict[@"accent"] length]) prefs.accent=dict[@"accent"];
 if([dict[@"accent_hex"] isKindOfClass:NSString.class]) prefs.accentHex=dict[@"accent_hex"];
 if([dict[@"accent_hex2"] isKindOfClass:NSString.class]) prefs.accentHex2=dict[@"accent_hex2"];
 if([dict[@"show_bookmarks_bar"] isKindOfClass:NSNumber.class]) prefs.showBookmarksBar=[dict[@"show_bookmarks_bar"] boolValue];
 if([dict[@"granite_intensity"] isKindOfClass:NSNumber.class]) prefs.graniteIntensity=[dict[@"granite_intensity"] doubleValue];
 if([dict[@"theme_mode"] isKindOfClass:NSNumber.class]) prefs.themeMode=[dict[@"theme_mode"] intValue];
 if([dict[@"pages_120hz"] isKindOfClass:NSNumber.class]) prefs.pages120Hz=[dict[@"pages_120hz"] boolValue];
 if([dict[@"tab_style"] isKindOfClass:NSNumber.class]) prefs.tabStyle=[dict[@"tab_style"] intValue];
 else if([dict[@"tab_style"] isKindOfClass:NSString.class]) prefs.tabStyle=[dict[@"tab_style"] isEqualToString:@"regular"] ? 1 : 0;
 if([dict[@"split_left"] isKindOfClass:NSNumber.class]) prefs.splitLeft=[dict[@"split_left"] unsignedLongLongValue];
 if([dict[@"split_right"] isKindOfClass:NSNumber.class]) prefs.splitRight=[dict[@"split_right"] unsignedLongLongValue];
 if([dict[@"split_ratio"] isKindOfClass:NSNumber.class]) prefs.splitRatio=std::clamp([dict[@"split_ratio"] doubleValue],0.25,0.75);
 if([dict[@"split_active_right"] isKindOfClass:NSNumber.class]) prefs.splitRightActive=[dict[@"split_active_right"] boolValue];
 if([dict[@"split_groups"] isKindOfClass:NSArray.class]) for(id entry in dict[@"split_groups"]) {
  if(![entry isKindOfClass:NSDictionary.class]) continue;
  NSDictionary* group=entry;
  if([group[@"tabs"] isKindOfClass:NSArray.class]) {
   std::vector<TabId> tabs;
   for(id tid in group[@"tabs"]) if([tid isKindOfClass:NSNumber.class]) {
    TabId v=[tid unsignedLongLongValue];
    if(v) tabs.push_back(v);
   }
   std::vector<double> sizes;
   if([group[@"sizes"] isKindOfClass:NSArray.class]) {
    for(id sz in group[@"sizes"]) if([sz isKindOfClass:NSNumber.class]) sizes.push_back([sz doubleValue]);
   }
   TabId focused=[group[@"focused"] isKindOfClass:NSNumber.class] ? [group[@"focused"] unsignedLongLongValue] : 0;
   if(tabs.size() >= 2) {
    prefs.splitGroups.emplace_back(std::move(tabs), std::move(sizes), focused);
    continue;
   }
  }
  if(![group[@"left"] isKindOfClass:NSNumber.class] || ![group[@"right"] isKindOfClass:NSNumber.class]) continue;
  const TabId left=[group[@"left"] unsignedLongLongValue], right=[group[@"right"] unsignedLongLongValue];
  if(!left || !right || left==right) continue;
  double ratio=[group[@"ratio"] isKindOfClass:NSNumber.class] ? [group[@"ratio"] doubleValue] : 0.5;
  if(!std::isfinite(ratio)) ratio=0.5;
  prefs.splitGroups.push_back({left,right,std::clamp(ratio,0.2,0.8),
   [group[@"active_right"] boolValue] ? slate::SplitSide::Right : slate::SplitSide::Left});
 }
 return prefs;
}
NSString* TabHost(const slate::Tab& tab);
NSImage* BrowserGlyphImage() {
 static NSImage* glyph=nil;
 static dispatch_once_t onceToken;
 dispatch_once(&onceToken, ^{
  glyph=[NSImage imageNamed:@"BrowserGlyph"];
  if(!glyph) {
   NSString* path=[[NSBundle mainBundle] pathForResource:@"BrowserGlyph" ofType:@"png"];
   if(path) glyph=[[NSImage alloc] initWithContentsOfFile:path];
  }
  [glyph setTemplate:YES];
 });
 return glyph;
}
NSString* TabInitial(const slate::Tab& tab) {
 if(tab.incognito) return @"🕶";
 if(tab.url=="about:blank") return @"N";

 NSString* host=TabHost(tab);
 if([host hasPrefix:@"www."]) host=[host substringFromIndex:4];
 else if([host hasPrefix:@"m."]) host=[host substringFromIndex:2];
 else if([host hasPrefix:@"mobile."]) host=[host substringFromIndex:7];

 NSString* hostLower=host.lowercaseString;
 if([hostLower containsString:@"youtube"]) return @"Y";
 if([hostLower containsString:@"wisprflow"]) return @"W";
 if([hostLower containsString:@"ecourses"] || [hostLower containsString:@"canvas"]) return @"C";
 if([hostLower containsString:@"pvplace"] || [hostLower containsString:@"pvamu"]) return @"P";
 if([hostLower containsString:@"google"]) return @"G";
 if([hostLower containsString:@"github"]) return @"G";

 NSString* title=tab.title.empty() ? host : Text(tab.title);

 static NSRegularExpression* badgeRegex=nil;
 static dispatch_once_t onceToken;
 dispatch_once(&onceToken, ^{
  badgeRegex=[NSRegularExpression regularExpressionWithPattern:@"^\\s*[\\[\\(\\{]\\s*[0-9+]+\\s*[\\]\\)\\}]\\s*" options:0 error:nil];
 });
 if(badgeRegex && title.length) {
  title=[badgeRegex stringByReplacingMatchesInString:title options:0 range:NSMakeRange(0, title.length) withTemplate:@""];
 }
 while(title.length > 0 && ([title hasPrefix:@"•"] || [title hasPrefix:@"*"] || [title hasPrefix:@"-"])) {
  title=[[title substringFromIndex:1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
 }

 for(NSUInteger i=0; i<title.length; ++i) {
  unichar c=[title characterAtIndex:i];
  if([[NSCharacterSet letterCharacterSet] characterIsMember:c]) {
   return [[title substringWithRange:NSMakeRange(i, 1)] uppercaseString];
  }
 }

 if(host.length > 0) {
  for(NSUInteger i=0; i<host.length; ++i) {
   unichar c=[host characterAtIndex:i];
   if([[NSCharacterSet letterCharacterSet] characterIsMember:c]) {
    return [[host substringWithRange:NSMakeRange(i, 1)] uppercaseString];
   }
  }
  for(NSUInteger i=0; i<host.length; ++i) {
   unichar c=[host characterAtIndex:i];
   if([[NSCharacterSet alphanumericCharacterSet] characterIsMember:c]) {
    return [[host substringWithRange:NSMakeRange(i, 1)] uppercaseString];
   }
  }
 }
 return @"•";
}
NSString* TabLabel(const slate::Tab& tab) {
 if(tab.url=="about:blank") return tab.incognito ? @"Incognito" : @"New Tab";
 NSString* title=tab.title.empty() ? Text(tab.url) : Text(tab.title);
 if([title hasPrefix:@"http://"] || [title hasPrefix:@"https://"]) {
  NSURL* url=[NSURL URLWithString:title];
  if(url.host.length) title=url.host;
 }
 if(title.length>18) title=[[title substringToIndex:16] stringByAppendingString:@"…"];
 return title;
}
// Full-fidelity title for the vertical sidebar — real page title, NSTextField truncates naturally
NSString* TabSidebarTitle(const slate::Tab& tab) {
 NSString* raw=@"New Tab";
 if(tab.url=="about:blank") raw=tab.incognito ? @"Incognito Tab" : @"New Tab";
 else if(!tab.title.empty()) raw=Text(tab.title);
 else {
  NSURL* url=[NSURL URLWithString:Text(tab.url)];
  raw=url.host.length ? url.host : Text(tab.url);
 }
 return tab.incognito ? [@"🕶 " stringByAppendingString:raw] : raw;
}
CGFloat TabFillWidth(NSString* title) {
 return MAX(110, MIN(180, title.length*7.4+66));
}
NSString* TabHost(const slate::Tab& tab) {
 NSURL* url=[NSURL URLWithString:Text(tab.url)];
 return url.host.lowercaseString ?: @"";
}
BOOL TabHasMedia(const slate::Tab& tab) { return tab.protection.media_elements; }
NSString* TabPeekLabel(const slate::Tab& tab, BOOL showUrl) {
 if(showUrl) {
  NSString* host=TabHost(tab);
  if(host.length) return host;
  if(tab.url=="about:blank") return @"New Tab";
  return Text(tab.url);
 }
 return TabLabel(tab);
}
}

struct RuntimeTab {
 std::unique_ptr<slate::BrowserEngine> engine;
 NSView* __strong host=nil;
 bool back=false;
 bool forward=false;
 bool audible=false;
 bool video_playing=false;
 bool user_started_media=false;
 std::string primary_media_frame;
 bool has_video=false;
 bool pip_active=false;
 int auto_pip_origin=0; // 0 manual, 1 tab switch, 2 app deactivation
 bool suppress_auto_pip=false;
 bool pip_returning=false;
 bool loading=false;
 double progress=1;
 double page_screens=0;
 bool hide_scheduled=false;
 std::string theme_hex;
 bool has_sign_in=false;
 bool typing=false;
 bool immersed=false;
 CGRect focus_rect=CGRectNull;
 std::string pending_sign_in_origin;
 std::string pending_sign_in_user;
 std::string pending_sign_in_password;
 int video_width=0;
 int video_height=0;
 std::string video_quality;
 bool is_hdr=false;
};
static slate::TabModel model;
static std::map<TabId,RuntimeTab> runtimes;
static std::unique_ptr<slate::SessionStore> session;
static std::unique_ptr<slate::BookmarkList> bookmarks;
static std::unique_ptr<slate::CredentialStore> credentials;
static std::vector<slate::HistoryItem> importedHistory;
static std::unique_ptr<slate::MemoryMonitor> memoryMonitor;
static std::unique_ptr<slate::ShieldController> shields;
static slate::MemorySample memorySample{slate::Pressure::Normal,0,false};

@class SlateNavButton;
@class SlateHomeBoard;
@class SlatePinnedGrid;
@class SlateSidebarFoot;
@interface SlateGraniteView : NSView
@end

@class SlateThemePanel;
@class SlateDetachedTabWindow;
@class SlateOmnibox;
@interface SlateAddressField : NSTextField
@property(copy) NSString* (^onPrepareForFocus)(void);
@property(copy) void (^onDidFocus)(void);
@property(nonatomic, assign) CFTimeInterval focusedAt;
- (void)selectEntireText;
- (void)shake;
@end
@interface SlateDelegate : NSObject <NSApplicationDelegate,NSWindowDelegate,NSTableViewDataSource,NSTableViewDelegate,NSTextFieldDelegate,NSMenuDelegate,SlateBookmarksOwner,SlateOmniboxDelegate,SlateTabSwitcherOwner,SlateExtensionHostDelegate> {
 slate::WorkspaceLayout workspace;
 slate::SplitDragIntent splitIntent;
}
@property(strong) NSMutableArray<NSURL*>* earlyURLs;
- (void)openExternalURL:(NSURL*)url;
+ (BOOL)isDefaultBrowser;
+ (void)becomeDefaultBrowser:(void(^)(BOOL success))completion;
@property(strong) SlatePinnedGrid* pinnedGrid;
@property(strong) SlateSidebarFoot* sidebarFoot;
@property(strong) SlateSpacesManager* spacesManager;
@property(strong) NSMenu* spacesMenu;
@property(strong) NSMenu* bookmarksMenu;
@property(strong) id spaceSwipeMonitor;
@property NSTimeInterval lastSpaceSwipeTime;
@property(strong) NSMutableSet<NSNumber*>* mutedTabIds;
@property(strong) NSView* savePasswordBanner;
@property(strong) NSString* pendingOrigin;
@property(strong) NSString* pendingUsername;
@property(strong) NSString* pendingPassword;
@property(strong) NSWindow* window;
@property(weak) NSWindow* actionWindow;
@property(strong) NSMutableDictionary<NSNumber*,SlateDetachedTabWindow*>* detachedTabs;
@property(strong) NSView* titlebar;
@property(strong) NSView* toolbar;
@property(strong) NSView* plateShadowView;
@property(strong) NSView* chromePlate;
@property(strong) NSView* stage;
@property(weak) SlateOmniboxCard* activeSearchCard;
@property BOOL summoning;
@property BOOL summonCycling;
@property(strong) id summonMonitor;
@property(copy) NSArray<NSString*>* engineWords;
@property(copy) NSString* engineWordsProfile;
@property TabId engineWordsTab;
@property(copy) NSString* omniboxCompletion;
@property(copy) NSArray<NSString*>* pendingRemoteWords;
@property(copy) NSString* pendingRemoteQuery;
@property(weak) NSTextField* pendingRemoteField;
@property(weak) SlateOmniboxCard* pendingRemoteCard;
@property(copy) NSString* addressTyped;
@property(copy) NSString* addressPrevField;
@property(copy) NSString* importedHistorySpace;
@property(copy) NSString* addressEnding;
@property BOOL addressDeleting;
@property BOOL addressPreventInline;
@property(strong) NSMutableDictionary<NSString*,NSDictionary*>* omniboxDrafts;
@property TabId omniboxDraftTab;
@property(strong) NSView* tabCluster;
@property(strong) NSView* tabStrip;
@property(strong) NSStackView* tabPills;
@property(strong) NSMutableArray<CAShapeLayer*>* splitTabShapeLayers;
@property(strong) NSMutableArray<CALayer*>* splitTabSeparatorLayers;
@property(strong) NSMutableArray<CALayer*>* groupTabRailLayers;
@property(strong) NSButton* addButton;
@property(strong) NSButton* sidebarAdd;
@property(strong) NSStackView* navCluster;
@property(strong) SlateNavButton* sidebarNavButton;
@property(strong) SlateNavButton* backButton;
@property(strong) SlateNavButton* forwardButton;
@property(strong) SlateNavButton* reloadButton;
@property(strong) NSLayoutConstraint* navLeadingTitle;
@property(strong) NSLayoutConstraint* navCenterTitle;
@property(strong) NSLayoutConstraint* tabLeadingTitle;
@property(strong) NSButton* extensionsButton;
@property(strong) NSButton* shieldsButton;
@property(strong) NSStackView* extensionsStack;
@property(strong) NSMutableDictionary<NSString*,NSButton*>* extensionButtons;
@property(strong) NSButton* bookmarkButton;
@property(strong) NSButton* chatPanelButton;
@property(strong) SlateChatPanel* chatPanel;
@property(strong) NSLayoutConstraint* chatPanelWidthConstraint;
@property(strong) NSLayoutConstraint* chatPanelFullLeadingConstraint;
@property(strong) NSLayoutConstraint* chatPanelTrailingConstraint;
@property(strong) NSMenuItem* chatPanelMenuItem;
@property BOOL chatPanelOpen;
@property BOOL chatPanelAnimating;
@property NSUInteger chatPanelAnimGen;
@property CGFloat chatPanelWidth;
@property(strong) NSView* homeView;
@property(strong) SlateHomeBoard* homeBoard;
@property(copy) NSString* homeSignature;
@property(strong) SlateDownloadButton* downloadButton;
@property(strong) NSLayoutConstraint* downloadTrailingTitle;
@property(strong) NSLayoutConstraint* downloadCenterTitle;
@property(strong) NSLayoutConstraint* shieldsTrailingTitle;
@property(strong) NSLayoutConstraint* shieldsTrailingNoDownload;
@property(strong) NSLayoutConstraint* shieldsCenterTitle;
@property(strong) NSPopover* shieldsPopover;
@property(strong) NSTextField* shieldsStatus;
@property(strong) NSTextField* shieldsCount;
@property(strong) NSSwitch* shieldsToggle;
@property(strong) NSButton* shieldsPause;
@property(strong) NSPanel* suggestPanel;
@property(strong) SlateOmniboxStack* suggestStack;
@property(strong) NSTextField* suggestQueryField;
@property(strong) NSView* suggestCard;
@property(strong) NSArray* suggestions;
@property(strong) NSURLSessionDataTask* suggestTask;
@property NSInteger suggestHighlight;
@property(strong) NSLayoutConstraint* titlebarFromRoot;
@property(strong) NSLayoutConstraint* titlebarFromSidebar;
@property(strong) NSLayoutConstraint* titlebarHeight;
@property(strong) NSLayoutConstraint* sidebarBelowChrome;
@property(strong) NSLayoutConstraint* sidebarFromTop;
@property(strong) NSLayoutConstraint* toolbarBelowTitlebar;
@property(strong) NSLayoutConstraint* toolbarFromTop;
@property(strong) NSLayoutConstraint* plateBelowTitlebar;
@property(strong) NSLayoutConstraint* plateFromTop;
@property(strong) NSLayoutConstraint* plateLeading;
@property(strong) NSLayoutConstraint* plateTrailing;
@property(strong) NSLayoutConstraint* plateBottom;
@property(strong) NSLayoutConstraint* plateFromTraffic;
@property(strong) NSLayoutConstraint* contentBelowToolbar;
@property(strong) NSLayoutConstraint* omniboxLeading;
@property(strong) NSLayoutConstraint* omniboxTrailing;
@property(strong) NSLayoutConstraint* omniboxPreferredWidth;
@property(strong) WKWebViewConfiguration* pendingPopupConfiguration;
@property(assign) TabId pendingPopupTab;
@property(strong) NSMutableDictionary<NSNumber*,NSImage*>* tabIcons;
@property(strong) NSMutableDictionary<NSString*,NSImage*>* hostIcons;
@property(strong) NSMutableSet<NSString*>* faviconFetchAttempted;
@property(copy) NSString* renamingGroupId;
@property(assign) BOOL groupDragStarted;
@property(copy) NSString* lastGroupToggleId;
@property(assign) NSTimeInterval lastGroupToggleTime;
@property(copy) NSString* dropHighlightGroupId;
@property(assign) TabId dropHighlightTabId;
@property(strong) SlateOmnibox* omnibox;
@property(strong) NSLayoutConstraint* sidebarWidth;
@property(strong) NSLayoutConstraint* sidebarLeading;
@property(strong) NSLayoutConstraint* plateFromRootLeading;
@property(strong) NSLayoutConstraint* sidebarAddLeading;
@property(strong) NSLayoutConstraint* sidebarHeaderHeight;
@property(strong) NSLayoutConstraint* sidebarAddHeight;
@property(strong) NSLayoutConstraint* sidebarAddWidth;
@property(strong) NSLayoutConstraint* tabListLeading;
@property(strong) NSLayoutConstraint* tabListTrailing;
@property(strong) NSLayoutConstraint* tabStripWidth;
@property(strong) NSLayoutConstraint* addWidth;
@property(strong) NSView* sidebar;
@property(strong) NSView* sidebarDrag;
@property(strong) NSView* resizeHandle;
@property(strong) SlateAddressField* address;
@property(strong) NSTextField* status;
@property(strong) NSButton* protectButton;
@property(strong) NSButton* unloadButton;
@property(strong) NSView* content;
@property(strong) NSView* placeholder;
@property(strong) NSView* splitLeftPane;
@property(strong) NSView* splitRightPane;
@property(strong) NSArray<NSView*>* splitPanes;
@property(strong) NSArray<CALayer*>* splitPaneShadows;
@property(strong) NSArray<NSView*>* splitDividers;
@property(strong) NSArray<NSTextField*>* splitHostPills;
@property(strong) NSView* splitFocusRing;
@property(strong) NSView* splitDivider;
@property(strong) NSView* splitOverlay;
@property(strong) NSView* splitHintOverlay;
@property(strong) NSView* splitHintLeft;
@property(strong) NSView* splitHintRight;
@property(strong) NSView* splitLeftTarget;
@property(strong) NSView* splitRightTarget;
@property(strong) NSArray<NSView*>* splitPreviewCards;
@property(strong) NSView* splitPreview;
@property(strong) NSImageView* splitPreviewIcon;
@property(strong) NSTextField* splitPreviewTitle;
@property(strong) NSView* splitBlankPicker;
@property(copy) NSString* displayedSplitSignature;
@property NSInteger splitHoveredPaneIndex;
@property BOOL splitDividerSnapped;
@property TabId splitDraggedTab;
@property TabId splitSourceTab;
@property TabId splitDragBaseTab;
@property TabId splitDragCandidateTab;
@property(strong) NSTimer* splitDragTimer;
@property(strong) id splitEscapeMonitor;
@property BOOL splitDragCancelled;
@property TabId splitPreviewTarget;
@property NSInteger splitDropSide;
@property TabId splitHoveredTab;
@property TabId displayedSplitLeft;
@property TabId displayedSplitRight;
@property BOOL splitInstalling;
@property(strong) NSTableView* tabList;
@property(strong) NSMenuItem* verticalMenuItem;
@property(strong) NSMenuItem* hideTabsMenuItem;
@property(strong) NSMenuItem* zoomMenuItem;
@property(strong) NSMenu* accentMenu;
@property BOOL verticalTabs;
@property BOOL tabsCollapsed;
@property int zoomPercent;
@property(strong) SlateZoomIndicator* zoomIndicator;
@property TabId zoomIndicatorTab;
@property BOOL quitting;
@property BOOL sessionWritable;
@property BOOL updatingList;
@property TabId displayedTab;
@property TabId hoveredTabId;
@property TabId bubbleTabId;
@property BOOL tabClusterHot;
@property BOOL addressDirty;
@property BOOL addressOpen;
@property CGFloat sidebarUserWidth;
// Hover-to-peek sidebar (Ardia dock & peek timing/arming): overlay slide-out near left edge
@property BOOL sidebarPeeking;
@property BOOL sidebarHidingPeek;
@property BOOL pointerWasInWindow;
@property BOOL sidebarEdgeArmed;
@property NSUInteger peekAnimGen;
@property NSUInteger foldTicket;
@property(strong) NSTimer* peekDismissTimer;
@property(strong) id mouseMovedMonitor;
@property(strong) id localMouseMovedMonitor;
@property(strong) NSScrollView* sidebarScrollView;
@property(strong) NSButton* sidebarSpacePill;
@property(strong) NSLayoutConstraint* sidebarSpacePillLeading;
@property(strong) WKWebView* introWebView;
@property(strong) NSWindow* introWindow;
@property BOOL allowHideIconSidebar;
@property(strong) NSLayoutConstraint* sidebarFootHeight;
@property(copy) NSString* hoveredGroupId;
@property(copy) NSString* pendingFoldGroupId;
@property BOOL suppressNextListMotion;
@property NSTimeInterval lastSpaceSwipeAt;
@property NSInteger spaceSwipeState;
@property CGFloat spaceSwipeAccumX;
@property CGFloat spaceSwipeAccumY;
@property CGFloat spaceSwipeOffset;
@property CGFloat spaceSwipeCommitOffset;
@property CGFloat spaceSwipeVelocity;
@property NSTimeInterval spaceSwipeLastTime;
@property BOOL spaceSwipeOwnMomentum;
@property NSTimeInterval spaceSwipeEndedAt;
@property(copy) NSString* accentId;
@property(copy) NSString* accentHex;
@property(copy) NSString* accentHex2;
@property(strong) CAGradientLayer* chromeGradientLayer;
@property(strong) CAGradientLayer* homePlateGradientLayer;
@property(strong) NSButton* stealthBadge;
@property(strong) NSLayoutConstraint* stealthBadgeWidth;
@property(strong) NSLayoutConstraint* stealthBadgeLeading;
@property(strong) NSButton* securityButton;
@property(strong) NSLayoutConstraint* securityButtonWidth;
@property(strong) NSLayoutConstraint* securityButtonLeading;
@property(strong) NSLayoutConstraint* addressLeading;
@property(strong) NSLayoutConstraint* addressTrailing;
@property(strong) NSButton* autofillButton;
@property(strong) NSLayoutConstraint* autofillButtonWidth;
@property(strong) NSLayoutConstraint* autofillButtonTrailing;
@property(strong) NSButton* pipButton;
@property(strong) NSLayoutConstraint* pipButtonWidth;
@property(strong) NSLayoutConstraint* pipButtonTrailing;
@property(assign) TabId floatingTabId;
@property(strong) SlateFloat* floatWindow;
@property(weak) WKWebView* floatingWebView;
@property(strong) SlateOmniboxOverlay* omniboxOverlay;
@property(strong) SlateFindBar* findBar;
@property(strong) SlateTabSwitcher* tabSwitcher;
@property(strong) SlatePeekStage* peekStage;
@property(strong) WKWebView* pendingAdoptedWebView;
@property TabId pendingAdoptedTab;
@property BOOL switcherCommitting;
- (void)startTabSwitcher:(NSEvent*)event;
- (void)rememberSwitcherTab:(TabId)identifier;
- (TabId)switcherRepresentative:(TabId)identifier;
- (const slate::Tab*)selectedTab;
- (IBAction)toggleFloatingVideo:(id)sender;
- (void)liftTab:(TabId)identifier;
- (void)enterNativePiPForTab:(TabId)identifier manual:(BOOL)manual;
- (void)exitNativePiPForTab:(TabId)identifier;
- (void)dropFloat;
- (void)requestAutoPiPForTab:(TabId)identifier origin:(int)origin;
- (void)autoPiPForVisibleWorkspace;
- (void)returnAutoPiPForVisibleWorkspace;
- (void)appDidResignActive:(NSNotification*)notification;
- (void)appDidBecomeActive:(NSNotification*)notification;
- (void)showSuggestionsForCard:(SlateOmniboxCard*)card query:(NSString*)query;
- (void)submitOmniboxCard:(SlateOmniboxCard*)card;
- (void)showSuggestionsForOverlay:(NSString*)query;
- (void)submitOverlay:(SlateOmniboxOverlay*)overlay;
- (void)dismissOmniboxOverlay;
- (IBAction)findInPage:(id)sender;
- (IBAction)findNext:(id)sender;
- (IBAction)findPrevious:(id)sender;
- (IBAction)useSelectionForFind:(id)sender;
- (void)updatePipButtonState;
- (void)updateAutofillButtonState;
- (IBAction)triggerAutofillAction:(id)sender;
- (IBAction)showSiteCard:(id)sender;
- (void)updateSecurityChrome;
- (WKWebView*)currentWebView;
@property(strong) NSMutableArray<NSDictionary*>* recentlyClosedTabs;
@property(strong) NSMutableSet<NSNumber*>* pendingSleepChecks;
@property(strong) NSColor* barColor;
@property(strong) NSColor* barInk;
@property(strong) NSColor* barMuted;
@property(strong) NSColor* accentInk;
@property(strong) NSColor* accentMuted;
@property(copy) NSString* tabListSignature;
@property(copy) NSString* tabPaintSignature;
@property(copy) NSString* tabStripIdentity;
@property BOOL syncingGeometry;
@property BOOL chromeAnimating;
@property BOOL lastAddRail;
@property BOOL addChromeInited;
@property NSUInteger sideRowsGen;
@property NSUInteger chromeLayoutGen;
@property BOOL refreshQueued;
@property NSTimeInterval lastGeometryAt;
@property NSTimeInterval lastLoadBarAt;
@property(strong) NSView* loadBar;
@property(strong) NSLayoutConstraint* loadBarWidth;
@property(strong) NSView* bookmarksBar;
@property(strong) NSLayoutConstraint* bookmarksBarHeight;
@property(strong) NSScrollView* bookmarksScroll;
@property(strong) NSStackView* bookmarksStack;
@property BOOL showBookmarksBar;
@property CGFloat graniteIntensity;
@property int themeMode;
@property int tabStyle;
@property(strong) SlateGraniteView* graniteView;
@property(strong) SlateGraniteView* toolbarGraniteView;
@property(strong) NSView* trafficCluster;
@property(strong) NSArray<NSButton*>* fullScreenTrafficButtons;
@property(strong) NSButton* spaceBadgeButton;
@property(strong) NSLayoutConstraint* trafficLeading;
@property(strong) NSLayoutConstraint* trafficTop;
@property NSInteger trafficMode;
@property BOOL pinningTraffic;
@property BOOL pages120Hz;
@property(strong) NSMenuItem* pages120HzMenuItem;
@property(strong) NSMenu* extensionsMenu;
@property(copy) NSString* pendingLoadError;
@property BOOL pendingInitialNeedsWeb;
@property BOOL pendingBenchClean;
@property BOOL chromeBuilt;
#if defined(SLATE_ENABLE_VERIFY)
@property NSUInteger verifyLine;
@property NSTimeInterval verifyDelay;
#endif
- (BOOL)isDarkAppearance;
- (void)applyTabStyle;
- (void)selectPillTabStyle:(id)sender;
- (void)selectRegularTabStyle:(id)sender;
- (void)createWindow;
- (void)finishCreateWindowChrome;
- (void)updateSpaceBadge;
- (void)spaceBadgeClicked:(id)sender;
- (void)togglePages120Hz:(id)sender;
- (void)requestClose;
- (void)refresh;
- (void)saveSession;
- (void)scheduleSave;
- (void)activateTab:(TabId)identifier;
- (void)summonTabs:(id)sender;
- (void)runAddressCommand:(NSString*)command;
- (void)showHistory:(id)sender;
- (void)pushHistoryToTab:(TabId)identifier;
- (void)handleHistoryPageMessage:(NSString*)op payload:(NSString*)payloadJson forTab:(TabId)identifier;
- (NSImage*)cachedOmniboxIcon:(NSString*)url;
- (void)rememberOmniboxDraft;
- (void)restoreOmniboxDraft:(TabId)identifier;
- (BOOL)openSplitWithTab:(TabId)identifier side:(slate::SplitSide)side base:(TabId)base;
- (BOOL)addTabToActiveSplit:(TabId)identifier neighbour:(TabId)neighbour before:(BOOL)before;
- (BOOL)replaceEmptySplitTab:(TabId)empty withTab:(TabId)identifier;
- (BOOL)isSplitPlaceholderTab:(TabId)identifier;
- (void)exitSplitView:(id)sender;
- (void)swapSplitSides:(id)sender;
- (void)evenSplitPanes:(id)sender;
- (void)detachSplitPane:(id)sender;
- (void)addBlankPaneToSplit:(id)sender;
- (void)addTabToSplitFromMenu:(NSMenuItem*)sender;
- (void)splitTabFromMenu:(NSMenuItem*)sender;
- (void)updateSplitDragAtScreenPoint:(NSPoint)screenPoint tab:(TabId)identifier base:(TabId)base;
- (BOOL)finishSplitDragAtScreenPoint:(NSPoint)screenPoint tab:(TabId)identifier base:(TabId)base;
- (void)hideSplitDrag;
- (void)beginSidebarTabGesture:(TabId)identifier;
- (TabId)sidebarTabAtRow:(NSInteger)row;
- (TabId)activeTabForSidebarDragExcluding:(TabId)identifier;
- (BOOL)reorderSidebarTab:(TabId)draggedTabId toRow:(NSInteger)row;
- (TabId)sidebarDraggedTab:(id<NSDraggingInfo>)info;
- (NSDragOperation)updateSidebarPageDrop:(id<NSDraggingInfo>)info;
- (void)endSidebarTabGesture:(TabId)identifier;
- (void)setSplitRatioAtWindowPoint:(NSPoint)point;
- (void)setSplitDivider:(NSInteger)dividerIndex atWindowPoint:(NSPoint)point;
- (void)finishSplitResize;
- (void)setupSplitViews;
- (NSInteger)splitSideForTab:(TabId)tab;
- (NSInteger)splitGroupPositionForTab:(TabId)tab;
- (NSInteger)splitGroupCountForTab:(TabId)tab;
- (BOOL)tabInVisibleSplit:(TabId)tab;
- (void)layoutSplitOverlay;
- (void)rebuildSplitBlankPicker;
- (void)finishClose:(TabId)identifier;
- (void)closeNextForQuit;
- (void)observePageEvent:(NSEvent*)event;
- (void)memoryChanged:(slate::MemorySample)sample;
- (void)sleepIdleTabsIfNeeded:(slate::Pressure)pressure;
- (void)completePendingSleepCheckForTab:(TabId)identifier;
- (IBAction)trimMemoryNow:(id)sender;
#if defined(SLATE_ENABLE_VERIFY)
- (void)startVerifyCommands;
- (void)runVerifyLoopInBackground;
- (void)runVerifyCommand:(NSString*)line;
#endif
- (NSMenu*)tabMenu;
- (NSMenu*)tabStripMenu;
- (void)tabClusterHover:(BOOL)inside;
- (void)hoverTab:(TabId)identifier;
- (void)showExtensions:(id)sender;
- (void)showShields:(id)sender;
- (void)toggleBookmark:(id)sender;
- (void)toggleGroupCollapsed:(NSString*)groupId;
- (NSMenu*)groupMenu:(NSString*)groupId;
- (void)newTabGroup:(id)sender;
- (void)beginInlineRenameForGroup:(NSString*)groupId;
- (void)commitInlineRenameForGroup:(NSString*)groupId title:(NSString*)title;
- (void)cancelInlineRenameForGroup:(NSString*)groupId;
- (void)newTabInGroup:(NSString*)groupId;
- (void)closeGroupWithId:(NSString*)groupId;
- (void)ungroupWithId:(NSString*)groupId;
- (void)duplicateGroupWithId:(NSString*)groupId;
- (void)copyGroupLinks:(NSString*)groupId;
- (void)setGroupColor:(NSString*)colorId forGroup:(NSString*)groupId;
- (std::string)groupColorIdForGroup:(NSString*)groupId;
- (NSUInteger)tabCountInGroup:(NSString*)groupId;
- (void)clearDropHighlights;
- (void)switchSpaceToId:(NSString*)newSpaceId;
- (void)switchNextSpace;
- (void)switchPreviousSpace;
- (void)showSpaceMenuForSpaceId:(NSString*)spaceId fromView:(NSView*)view;
- (void)refreshSpacesUI;
- (void)deleteSpaceWithId:(NSString*)spaceId;
- (void)moveTab:(TabId)tabId toSpaceId:(NSString*)targetSpaceId;
- (void)moveTabToSpaceMenuItem:(NSMenuItem*)sender;
- (NSString*)effectiveAccentId;
- (NSString*)effectiveAccentHex;
- (NSString*)effectiveAccentHex2;
- (void)syncCurrentSpaceAccentFromGlobal;
- (void)updateSidebarGroupHover:(NSString*)groupId;
- (void)updateSidebarSpacePill;
- (NSInteger)groupRowPositionForRow:(NSInteger)row outGroupId:(NSString* __autoreleasing *)outGroupId;
- (NSEvent*)handleSidebarScrollEvent:(NSEvent*)event;
- (void)applySpaceSwipeVisualOffset:(CGFloat)offset;
- (void)resetSpaceSwipeVisualsAnimated:(BOOL)animated;
- (void)rebuildHome;
- (void)openHomeURL:(id)sender;
- (void)openHomeAddress:(NSString*)url;
- (void)openHomeGroupIdent:(NSString*)ident;
- (void)submitHomeSearch:(id)sender;
- (NSTextField*)homeSearchField;
- (IBAction)showPasswordsPanel:(id)sender;
- (IBAction)showImportBrowserData:(id)sender;
- (IBAction)showAboutSlate:(id)sender;
- (IBAction)showSettings:(id)sender;
- (void)systemAppearanceDidChange:(id)sender;
- (void)toggleShields:(id)sender;
- (void)pauseShieldsSite:(id)sender;
- (void)updateShieldsChrome;
- (void)toggleDownloads:(id)sender;
- (void)fetchSuggestions;
- (void)hideSuggestions;
- (void)pickSuggestion:(id)item;
- (void)removeVisitedSuggestionURL:(NSString*)url;
- (void)applySuggestionHighlight;
- (void)goFromSuggestPanel:(id)sender;
- (void)moveSuggestion:(NSInteger)delta;
- (void)positionSuggestPanel;
- (void)positionSuggestPanelBelowHomeSearch;
- (void)showSuggestionList:(NSArray*)items;
- (void)showSuggestionList:(NSArray*)items fromHomeSearch:(BOOL)homeSearch;
- (void)fetchHomeSearchSuggestions;
- (void)selectTabAtIndex:(NSMenuItem*)sender;
- (void)newTab:(id)sender;
- (void)focusAddress:(id)sender;
- (void)handleTabClick:(TabId)identifier doubleClick:(BOOL)doubleClick;
- (void)setSidebarWidthLive:(CGFloat)width;
- (void)persistSidebarWidth;
- (void)syncTabListColumnWidth;
- (void)scheduleRefresh;
- (void)presentWorkspacePages;
- (BOOL)sidebarRevealed;
- (BOOL)sidebarIconRail;
- (BOOL)stripRevealed;
- (CGFloat)sidebarLayoutWidth;
- (void)toggleTabsReveal:(id)sender;
- (void)setAllowHideIconSidebarEnabled:(BOOL)enabled;
- (void)syncPageGeometry;
- (void)setTrafficLightsHidden:(BOOL)hidden;
- (void)layoutTrafficLights;
- (TabId)activeBrowserTab;
- (void)applyPageZoom;
- (void)downloadStarted:(NSNotification*)notification;
- (void)zoomIn:(id)sender;
- (void)zoomOut:(id)sender;
- (void)resetZoom:(id)sender;
- (void)updateZoomMenu;
- (void)placeWindowChrome;
- (void)applyPlateChrome;
- (void)applyChromeInk;
- (void)persistUiPrefs;
- (void)setAccent:(id)sender;
- (void)chooseCustomAccent:(id)sender;
- (void)customAccentChanged:(NSColorPanel*)panel;
- (void)rebuildAccentMenu;
- (BOOL)tabIsAudible:(TabId)identifier;
- (void)updateNavChrome;
- (void)updateLoadChrome;
- (void)layoutOmnibox;
- (void)syncAddressDisplay;
- (void)dismissOmnibox;
- (void)dismissOmniboxIfClickOutside:(NSEvent*)event;
- (BOOL)routeChromeClick:(NSEvent*)event;
- (void)syncBrowserOcclusion;
- (NSImage*)iconForTab:(const slate::Tab&)tab;
- (void)paintTabStripAnimated:(BOOL)animated;
- (void)rebuildTabStrip;
- (void)updateSplitTabShape;
- (void)updateGroupTabShape;
- (void)rebuildBookmarksBar;
- (void)syncBookmarksBarAppearance;
- (void)rebuildBookmarksMenu;
- (void)toggleBookmarksBar:(id)sender;
- (void)toggleBookmarksDropdown:(id)sender;
- (void)showBookmarksPanel:(id)sender;
- (void)removeBookmarkWithId:(NSString*)bId;
- (void)openUrl:(NSString*)url;
- (void)openUrl:(NSString*)url incognito:(BOOL)incognito;
- (void)openPeekForURL:(NSString*)url atScreenPoint:(NSPoint)screenPt sourceTab:(TabId)sourceTab;
- (void)openSplitForURL:(NSString*)url sourceTab:(TabId)sourceTab;
- (void)dismissPeekIfActive;
- (IBAction)toggleChatPanel:(id)sender;
- (void)ensureChatPanel;
- (void)beginClose:(TabId)identifier reason:(slate::CloseReason)reason;
- (void)goBack:(id)sender;
- (void)goForward:(id)sender;
- (void)reload:(id)sender;
- (void)hardReload:(id)sender;
- (void)reopenClosedTab:(id)sender;
- (void)selectNextTab:(id)sender;
- (void)selectPreviousTab:(id)sender;
- (void)selectLastTab:(id)sender;
- (void)closeAllTabs:(id)sender;
- (void)closeTabWithId:(TabId)identifier;
- (void)unloadTabWithId:(TabId)identifier;
- (void)toggleTabMute:(TabId)identifier;
- (BOOL)tabIsMuted:(TabId)identifier;
- (BOOL)tabHasAudioState:(TabId)identifier;
- (NSMenu*)tabMenuForTab:(TabId)identifier;
- (void)togglePinTabItem:(id)sender;
- (void)toggleProtectionTabItem:(id)sender;
- (void)closeTabMenuItem:(id)sender;
- (void)toggleTabMuteItem:(id)sender;
- (void)switchSpaceToId:(NSString*)newSpaceId;
- (void)switchSpaceAtIndex:(NSInteger)index;
- (void)switchNextSpace;
- (void)switchPreviousSpace;
- (void)selectSpaceItem:(NSMenuItem*)sender;
- (void)rebuildSpacesMenu;
- (void)showSpaceMenuForButton:(NSView*)button;
- (void)askNewSpace:(id)sender;
- (void)renameCurrentSpace:(id)sender;
- (void)selectSpaceIconItem:(NSMenuItem*)sender;
- (void)moveCurrentSpaceLeft:(id)sender;
- (void)moveCurrentSpaceRight:(id)sender;
- (void)chooseSpaceDownloads:(id)sender;
- (void)resetSpaceDownloads:(id)sender;
- (void)deleteCurrentSpace:(id)sender;
- (void)cleanUpTabs:(id)sender;
- (void)copyCurrentUrl:(id)sender;
- (void)copyCurrentUrlAsMarkdown:(id)sender;
- (void)printPage:(id)sender;
- (void)sharePage:(id)sender;
- (void)findInPage:(id)sender;
- (void)findNext:(id)sender;
- (void)findPrevious:(id)sender;
- (void)viewSource:(id)sender;
- (void)inspectElement:(id)sender;
- (void)newWindow:(id)sender;
- (void)newIncognitoWindow:(id)sender;
- (void)newIncognitoTab:(id)sender;
- (void)showStealthInfo:(id)sender;
- (void)openNewWindowWithUrl:(NSString*)url;
- (WKWebView*)openPopupTabWithConfiguration:(WKWebViewConfiguration*)configuration url:(NSString*)url incognito:(BOOL)incognito sourceTab:(TabId)sourceTab background:(BOOL)background;
- (void)openLinkFromTab:(TabId)sourceTab url:(NSString*)url background:(BOOL)background;
- (BOOL)ensureRuntimeForTab:(TabId)identifier;
- (void)tearOffTab:(TabId)tabId atScreenPoint:(NSPoint)screenPoint;
- (BOOL)reattachTab:(TabId)tabId atScreenPoint:(NSPoint)screenPoint;
- (BOOL)dropTab:(TabId)tabId atScreenPoint:(NSPoint)point;
- (BOOL)moveTab:(TabId)tabId toWindow:(SlateDetachedTabWindow*)target before:(TabId)before;
- (void)ensureDetachedRuntime:(TabId)identifier;
- (TabId)addTabInWindow:(SlateDetachedTabWindow*)window url:(const std::string&)url incognito:(BOOL)incognito;
- (SlateDetachedTabWindow*)activeDetachedWindow;
- (void)repairMainSelectionAfterMoving:(TabId)identifier survivor:(TabId)survivor;
- (void)reattachAllDetachedTabs;
- (SlateDetachedTabWindow*)detachedTabForWindow:(NSWindow*)window;
- (BOOL)handleDetachedKeyEvent:(NSEvent*)event;
- (void)observeDetachedPageEvent:(NSEvent*)event;
- (BOOL)routeDetachedTabEvent:(NSEvent*)event;
- (void)navigateDetachedTab:(TabId)tabId toURL:(const std::string&)url;
- (void)dragMoveTab:(TabId)tabId toPoint:(NSPoint)localPoint;
- (void)dragMoveGroup:(NSString*)groupId toPoint:(NSPoint)localPoint;
- (NSPoint)splitDragPointer;
- (void)stopSplitDragTracking;
- (BOOL)extractSplitTab:(TabId)identifier before:(TabId)before;
- (TabId)splitTargetTabAtWindowPoint:(NSPoint)windowPoint excluding:(TabId)source side:(slate::SplitSide*)side;
- (BOOL)updateTabSplitIntent:(TabId)source target:(TabId)target side:(slate::SplitSide)side atWindowPoint:(NSPoint)point;
- (CGFloat)availableTabStripWidth;
- (void)layoutTabPillsWithAvailableWidth:(CGFloat)availW;
@end
@interface SlateSidebarTable : NSTableView
@property(weak) SlateDelegate* owner;
@end
@implementation SlateSidebarTable
- (void)mouseDown:(NSEvent*)event {
 const NSPoint startLocal = [self convertPoint:event.locationInWindow fromView:nil];
 const NSInteger startRow = [self rowAtPoint:startLocal];
 const TabId tab = [self.owner sidebarTabAtRow:startRow];
 if(!tab || !self.owner) {
  [super mouseDown:event];
  return;
 }
 SlateDelegate* delegate = self.owner;
 NSWindow* dragWindow = self.window;
 const NSPoint startScreen = [dragWindow convertPointToScreen:event.locationInWindow];
 const TabId baseTab = [delegate activeTabForSidebarDragExcluding:tab];
 BOOL isDragging = NO;
 BOOL cancelled = NO;
 NSInteger lastReorderRow = startRow;

 while(YES) {
  NSEvent* nextEvent = [dragWindow nextEventMatchingMask:(NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskKeyDown)];
  if(!nextEvent) break;
  if(nextEvent.type == NSEventTypeKeyDown) {
   if(nextEvent.keyCode == 53) { // Escape cancels drag
    cancelled = YES;
    break;
   }
   continue;
  }
  const NSPoint curScreen = [dragWindow convertPointToScreen:nextEvent.locationInWindow];
  if(nextEvent.type == NSEventTypeLeftMouseDragged) {
   if(!isDragging && hypot(curScreen.x - startScreen.x, curScreen.y - startScreen.y) > 5.0) {
    isDragging = YES;
    delegate.splitSourceTab = tab;
    delegate.splitDragBaseTab = baseTab;
    delegate.splitDragCancelled = NO;
    [NSCursor.closedHandCursor push];
   }
   if(!isDragging) continue;

   const NSPoint winPt = [dragWindow convertPointFromScreen:curScreen];
   const NSPoint listPt = [self convertPoint:winPt fromView:nil];
   const NSPoint sidePt = [delegate.sidebar convertPoint:winPt fromView:nil];
   const BOOL overSidebar = delegate.sidebar && NSPointInRect(sidePt, delegate.sidebar.bounds);
   const NSPoint pagePt = [delegate.content convertPoint:winPt fromView:nil];
   const BOOL overPage = delegate.content && NSPointInRect(pagePt, delegate.content.bounds);

   if(overSidebar) {
    [delegate hideSplitDrag];
    const NSInteger hoverRow = [self rowAtPoint:listPt];
    if(hoverRow >= 0 && hoverRow != lastReorderRow) {
     if([delegate reorderSidebarTab:tab toRow:hoverRow]) {
      lastReorderRow = hoverRow;
     }
    }
   } else if(overPage) {
    [delegate updateSplitDragAtScreenPoint:curScreen tab:tab base:baseTab];
   } else {
    [delegate hideSplitDrag];
   }
  } else if(nextEvent.type == NSEventTypeLeftMouseUp) {
   if(isDragging) [NSCursor pop];
   if(!isDragging) {
    [delegate handleTabClick:tab doubleClick:event.clickCount >= 2];
   } else if(!cancelled) {
    const NSPoint winPt = [dragWindow convertPointFromScreen:curScreen];
    const NSPoint pagePt = [delegate.content convertPoint:winPt fromView:nil];
    const BOOL overPage = delegate.content && NSPointInRect(pagePt, delegate.content.bounds);
    BOOL handled = NO;
    if(overPage) {
     handled = [delegate finishSplitDragAtScreenPoint:curScreen tab:tab base:baseTab];
    } else if([delegate dropTab:tab atScreenPoint:curScreen]) {
     handled = YES;
    } else {
     const BOOL outsideWindow = !NSPointInRect(curScreen, NSInsetRect(dragWindow.frame, -16, -16));
     if(outsideWindow) {
      [delegate hideSplitDrag];
      [delegate tearOffTab:tab atScreenPoint:curScreen];
      handled = YES;
     }
    }
    if(!handled) [delegate hideSplitDrag];
   }
   break;
  }
 }
 if(cancelled && isDragging) [NSCursor pop];
 delegate.splitSourceTab = 0;
 delegate.splitDragBaseTab = 0;
 delegate.splitDragCandidateTab = 0;
 [delegate hideSplitDrag];
}
@end
#if defined(SLATE_ENABLE_VERIFY)
// Native drag payload and script-message fixtures exercise the same delegate
// methods AppKit/WebKit call, without touching the user's pasteboard or session.
@interface SlateVerifyDrag : NSObject
@property(strong) NSPasteboard* draggingPasteboard;
@property(strong) id draggingSource;
@property NSPoint draggingLocation;
@end
@implementation SlateVerifyDrag
@end
@interface SlateVerifyMessage : NSObject
@property(strong) NSString* name;
@property(strong) NSDictionary* body;
@end
@implementation SlateVerifyMessage
@end
#endif
@interface SlatePageSlot : NSView
@property(weak) SlateDelegate* owner;
@end
@class SlateTabPill;
@interface SlateAddTabButton : NSButton
@property(strong) NSColor* hoverInk;
@end
@interface SlateTabCloseButton : NSButton
@property(strong) NSColor* hoverInk;
@property(weak) SlateTabPill* pill;
@end
@interface SlateBookmarkButton : NSButton
@property(strong) NSString* bookmarkId;
@property(strong) NSString* urlString;
@property(strong) SlateBookmark* node;
@property(weak) SlateDelegate* owner;
@end
@interface SlateTabPill : NSButton
@property TabId tabId;
@property(strong) NSLayoutConstraint* widthConstraint;
@property BOOL expanded;
@property BOOL selectedTab;
@property BOOL incognitoTab;
@property BOOL hovered;
@property BOOL splitPartner;
@property BOOL splitConnected;
@property(copy) NSString* groupId;
@property(copy) NSString* groupColorId;
@property(strong) NSColor* groupColor;
@property(strong) CAShapeLayer* tabShapeLayer;
@property(strong) SlateTabCloseButton* closeButton;
@property(strong) NSImageView* faviconView;
@property(strong) NSTextField* titleLabel;
- (void)ensureSubviews;
- (void)layoutTabSubviews;
- (void)applySelected:(BOOL)selected filled:(BOOL)filled hovered:(BOOL)hovered title:(NSString*)title incognito:(BOOL)incognito;
- (void)applySelected:(BOOL)selected filled:(BOOL)filled hovered:(BOOL)hovered title:(NSString*)title;
- (void)applySelected:(BOOL)selected filled:(BOOL)filled title:(NSString*)title;
- (void)applyFilled:(BOOL)filled title:(NSString*)title;
- (void)updateTabShape;
- (void)animateInactiveHover;
- (void)animateClose:(void(^)(void))completion;
@end
@interface SlateTabGroupPill : NSButton <NSTextFieldDelegate>
@property(weak) SlateDelegate* owner;
@property(copy) NSString* groupId;
@property(copy) NSString* groupTitle;
@property(copy) NSString* groupColorId;
@property(strong) NSColor* groupColor;
@property BOOL collapsed;
@property NSInteger tabCount;
@property BOOL hovered;
@property BOOL renaming;
@property BOOL renameHandled;
@property CGFloat preferredWidth;
@property(strong) NSImageView* iconView;
@property(strong) NSTextField* titleLabel;
@property(strong) NSTextField* countLabel;
@property(strong) NSImageView* chevronView;
@property(strong) NSView* renameBox;
@property(strong) NSTextField* renameField;
@property(strong) NSTrackingArea* trackingArea;
@property(strong) NSLayoutConstraint* widthConstraint;
- (void)updateStyle;
- (void)focusInlineRename;
@end
typedef NS_ENUM(NSInteger, SlateNavMotion) { SlateNavMotionNone=0, SlateNavMotionBack=-1, SlateNavMotionForward=1, SlateNavMotionReload=2 };
@interface SlateNavButton : NSButton
@property SlateNavMotion navMotion;
@property(strong) NSImageView* glyph;
@property(strong) NSColor* hoverInk;
@property(nonatomic, copy, nullable) NSMenu* (^historyMenuProvider)(void);
- (void)playMotion;
- (void)setBusy:(BOOL)busy;
@end
@implementation SlateNavButton
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect
  owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event {
 if(!self.enabled) return;
 NSColor* ink=self.hoverInk ?: NSColor.labelColor;
 self.layer.backgroundColor=[ink colorWithAlphaComponent:0.12].CGColor;
}
- (void)mouseExited:(NSEvent*)event {
 self.layer.backgroundColor=NSColor.clearColor.CGColor;
}
- (void)showHistoryMenu {
 if(!self.enabled || !self.historyMenuProvider) return;
 NSMenu* menu=self.historyMenuProvider();
 if(!menu || menu.numberOfItems==0) return;
 [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, -4) inView:self];
}
- (void)rightMouseDown:(NSEvent*)event {
 if(self.enabled && self.historyMenuProvider) {
  NSMenu* menu=self.historyMenuProvider();
  if(menu && menu.numberOfItems>0) {
   [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, -4) inView:self];
   return;
  }
 }
 [super rightMouseDown:event];
}
- (void)mouseDown:(NSEvent*)event {
 if(!self.enabled) return;
 const CGFloat previous=self.alphaValue;
 self.alphaValue=MAX(0.45, previous*0.7);
 if(self.historyMenuProvider) {
  NSDate* deadline=[NSDate dateWithTimeIntervalSinceNow:0.32];
  BOOL openedMenu=NO;
  BOOL keepTracking=YES;
  while(keepTracking) {
   NSEvent* next=[self.window nextEventMatchingMask:(NSEventMaskLeftMouseUp|NSEventMaskLeftMouseDragged)
                                          untilDate:deadline
                                             inMode:NSEventTrackingRunLoopMode
                                            dequeue:YES];
   if(!next) {
    openedMenu=YES;
    keepTracking=NO;
   } else if(next.type==NSEventTypeLeftMouseUp) {
    NSPoint local=[self convertPoint:next.locationInWindow fromView:nil];
    if(NSPointInRect(local, self.bounds) && self.action) {
     [NSApp sendAction:self.action to:self.target from:self];
    }
    keepTracking=NO;
   }
  }
  self.alphaValue=self.enabled ? 1 : 0.28;
  if(openedMenu) {
   [self showHistoryMenu];
  }
  return;
 }
 [super mouseDown:event];
 self.alphaValue=self.enabled ? 1 : 0.28;
}
- (void)layout {
 [super layout];
 if(self.glyph) {
  self.glyph.wantsLayer=YES;
  self.glyph.layer.anchorPoint=CGPointMake(0.5, 0.5);
  self.glyph.layer.position=CGPointMake(NSMidX(self.glyph.frame), NSMidY(self.glyph.frame));
 }
}
- (CALayer*)motionLayer {
 if(!self.glyph) return self.layer;
 self.glyph.wantsLayer=YES;
 self.glyph.layer.masksToBounds=NO;
 return self.glyph.layer;
}
- (void)playMotion {
 CALayer* layer=[self motionLayer];
 [layer removeAnimationForKey:@"nav"];
 if(self.navMotion==SlateNavMotionReload) {
  if(self.glyph) {
   self.glyph.wantsLayer=YES;
   self.glyph.layer.anchorPoint=CGPointMake(0.5, 0.5);
   self.glyph.layer.position=CGPointMake(NSMidX(self.glyph.frame), NSMidY(self.glyph.frame));
  }
  CABasicAnimation* spin=[CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
  spin.fromValue=@0; spin.toValue=@(M_PI*-2);
  spin.duration=0.48;
  spin.timingFunction=[CAMediaTimingFunction functionWithControlPoints:0.18 :0.8 :0.22 :1];
  [layer addAnimation:spin forKey:@"nav"];
  return;
 }
 if(self.navMotion==SlateNavMotionNone) return;
 const CGFloat delta=self.navMotion==SlateNavMotionForward ? 4 : -4;
 CAKeyframeAnimation* slide=[CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
 slide.values=@[@0, @(delta), @0];
 slide.keyTimes=@[@0, @0.4, @1];
 slide.duration=0.38;
 slide.timingFunctions=@[
  [CAMediaTimingFunction functionWithControlPoints:0.2 :0.95 :0.28 :1],
  [CAMediaTimingFunction functionWithControlPoints:0.16 :1.15 :0.3 :1]
 ];
 [layer addAnimation:slide forKey:@"nav"];
}
- (void)setBusy:(BOOL)busy {
 CALayer* layer=[self motionLayer];
 const BOOL spinning=[layer animationForKey:@"busy"]!=nil;
 if(busy==spinning) return;
 [layer removeAnimationForKey:@"busy"];
 if(!busy) {
  layer.transform=CATransform3DIdentity;
  return;
 }
 if(self.glyph) {
  self.glyph.wantsLayer=YES;
  self.glyph.layer.anchorPoint=CGPointMake(0.5, 0.5);
  self.glyph.layer.position=CGPointMake(NSMidX(self.glyph.frame), NSMidY(self.glyph.frame));
 }
 CABasicAnimation* spin=[CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
 spin.fromValue=@0; spin.toValue=@(M_PI*-2);
 spin.duration=0.72;
 spin.repeatCount=HUGE_VALF;
 [layer addAnimation:spin forKey:@"busy"];
}
@end
@implementation SlateAddTabButton
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* a in [self.trackingAreas copy]) [self removeTrackingArea:a];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event {
 self.alphaValue=1.0;
 NSColor* ink=self.hoverInk ?: NSColor.labelColor;
 self.layer.backgroundColor=[ink colorWithAlphaComponent:0.09].CGColor;
}
- (void)mouseExited:(NSEvent*)event {
 self.alphaValue=0.72;
 self.layer.backgroundColor=NSColor.clearColor.CGColor;
}
@end
@implementation SlateTabCloseButton
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* a in [self.trackingAreas copy]) [self removeTrackingArea:a];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event {
 NSColor* ink=self.hoverInk ?: NSColor.labelColor;
 self.layer.backgroundColor=[ink colorWithAlphaComponent:0.22].CGColor;
}
- (void)mouseExited:(NSEvent*)event {
 self.layer.backgroundColor=NSColor.clearColor.CGColor;
}
- (void)mouseDown:(NSEvent*)event { [self closeTab:nil]; }
- (void)closeTab:(id)sender {
 SlateDelegate* delegate=[self.pill.target isKindOfClass:SlateDelegate.class] ? (SlateDelegate*)self.pill.target : nil;
 if(delegate && self.pill.tabId) {
  if (([NSApp currentEvent].modifierFlags & NSEventModifierFlagOption) != 0) {
   [delegate unloadTabWithId:self.pill.tabId];
  } else {
   [delegate closeTabWithId:self.pill.tabId];
  }
 }
}
@end

@implementation SlateBookmarkButton
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* a in [self.trackingAreas copy]) [self removeTrackingArea:a];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event {
 NSColor* ink = self.owner.barInk ?: NSColor.labelColor;
 self.layer.backgroundColor = [ink colorWithAlphaComponent:0.11].CGColor;
}
- (void)mouseExited:(NSEvent*)event {
 self.layer.backgroundColor = NSColor.clearColor.CGColor;
}
- (void)mouseDown:(NSEvent*)event {
 if(self.node && self.node.isFolder) {
  [SlateBookmarkMenu popUpFolder:self.node forView:self owner:self.owner];
  return;
 }
 if(event.modifierFlags & NSEventModifierFlagCommand) {
  if(self.urlString.length && self.owner) [self.owner openUrl:self.urlString];
  return;
 }
 [super mouseDown:event];
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 if(self.node && self.node.isFolder) {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:self.node.title ?: @"Folder"];
  NSMenuItem* openAll = [menu addItemWithTitle:@"Open All in Tabs" action:@selector(openAllInTabs:) keyEquivalent:@""];
  openAll.target = self;
  [menu addItem:[NSMenuItem separatorItem]];
  NSMenuItem* del = [menu addItemWithTitle:@"Delete Folder" action:@selector(deleteBookmark:) keyEquivalent:@""];
  del.target = self;
  return menu;
 }
 NSMenu* menu=[[NSMenu alloc] initWithTitle:@"Bookmark"];
 NSMenuItem* openNew=[menu addItemWithTitle:@"Open in New Tab" action:@selector(openInNewTab:) keyEquivalent:@""];
 openNew.target=self;
 NSMenuItem* openIncog=[menu addItemWithTitle:@"Open in New Incognito Tab" action:@selector(openInNewIncognitoTab:) keyEquivalent:@""];
 openIncog.target=self;
 NSMenuItem* copyLink=[menu addItemWithTitle:@"Copy Link Address" action:@selector(copyLink:) keyEquivalent:@""];
 copyLink.target=self;
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* del=[menu addItemWithTitle:@"Delete Bookmark" action:@selector(deleteBookmark:) keyEquivalent:@""];
 del.target=self;
 return menu;
}
- (void)openAllInTabs:(id)sender {
 if(self.node && self.node.isFolder && self.owner) {
  for(NSString* url in [SlateBookmarks urlsForNodes:self.node.children]) {
   [self.owner openUrl:url];
  }
 }
}
- (void)openInNewTab:(id)sender {
 if(self.urlString.length && self.owner) [self.owner openUrl:self.urlString];
}
- (void)openInNewIncognitoTab:(id)sender {
 if(self.urlString.length && self.owner) [self.owner openUrl:self.urlString incognito:YES];
}
- (void)copyLink:(id)sender {
 if(!self.urlString.length) return;
 NSPasteboard* pb=[NSPasteboard generalPasteboard];
 [pb clearContents];
 [pb setString:self.urlString forType:NSPasteboardTypeString];
}
- (void)deleteBookmark:(id)sender {
 if(self.bookmarkId.length && self.owner) [self.owner removeBookmarkWithId:self.bookmarkId];
}
@end

@implementation SlateTabPill
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect
  owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered=YES;
 if(!self.selectedTab) [self animateInactiveHover];
 if(self.closeButton) {
  SlateDelegate* delegate=[self.target isKindOfClass:SlateDelegate.class] ? (SlateDelegate*)self.target : nil;
  const BOOL regularTabs = (delegate && delegate.tabStyle == 1);
  self.closeButton.hidden = regularTabs ? (!self.selectedTab && !self.hovered) : !(self.expanded && (self.hovered || self.selectedTab));
  [self layoutTabSubviews];
 }
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered=NO;
 if(!self.selectedTab) [self animateInactiveHover];
 if(self.closeButton) {
  SlateDelegate* delegate=[self.target isKindOfClass:SlateDelegate.class] ? (SlateDelegate*)self.target : nil;
  const BOOL regularTabs = (delegate && delegate.tabStyle == 1);
  self.closeButton.hidden = regularTabs ? (!self.selectedTab && !self.hovered) : !(self.expanded && (self.hovered || self.selectedTab));
  [self layoutTabSubviews];
 }
}
- (NSView*)hitTest:(NSPoint)point {
 if(self.hidden || self.alphaValue<0.05) return nil;
 NSPoint local=[self convertPoint:point fromView:self.superview];
 if(!NSPointInRect(local, self.bounds)) return nil;
 if(self.closeButton && !self.closeButton.hidden) {
  NSPoint closeLocal=[self.closeButton convertPoint:point fromView:self.superview];
  if(NSPointInRect(closeLocal, self.closeButton.bounds)) return self.closeButton;
 }
 return self;
}
- (void)mouseDown:(NSEvent*)event {
 SlateDelegate* delegate=[self.target isKindOfClass:SlateDelegate.class] ? (SlateDelegate*)self.target : nil;
 if(self.closeButton && !self.closeButton.hidden) {
  NSPoint closePt=[self.closeButton convertPoint:event.locationInWindow fromView:nil];
  if(NSPointInRect(closePt, NSInsetRect(self.closeButton.bounds, -4, -4))) {
   if(delegate) [delegate beginClose:self.tabId reason:slate::CloseReason::Remove];
   return;
  }
 }
 if(event.clickCount > 1) {
  if(delegate) [delegate handleTabClick:self.tabId doubleClick:YES];
  return;
 }
 if(!delegate) return;

 NSWindow* dragWindow=self.window;
 const NSPoint startLocInWindow = event.locationInWindow;
 const NSPoint startLocInScreen = [dragWindow convertPointToScreen:startLocInWindow];
 const TabId baseTab=model.selected();
 BOOL isDragging = NO;
 BOOL isTearOffCandidate = NO;
 NSPoint lastDragPoint=startLocInScreen;
 delegate.splitDragCancelled=NO;
 [delegate hideSplitDrag];

 while (YES) {
  NSEvent* nextEvent = [dragWindow nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskKeyDown
                                                untilDate:isDragging ? [NSDate dateWithTimeIntervalSinceNow:1.0/30.0] : [NSDate distantFuture]
                                                   inMode:NSEventTrackingRunLoopMode
                                                  dequeue:YES];
  if (!nextEvent) {
   if(isDragging) {
    const NSPoint local=[dragWindow convertPointFromScreen:lastDragPoint];
    slate::SplitSide side=slate::SplitSide::Right;
    const TabId target=[delegate splitTargetTabAtWindowPoint:local excluding:self.tabId side:&side];
    if(target) [delegate updateTabSplitIntent:self.tabId target:target side:side atWindowPoint:local];
    else [delegate updateSplitDragAtScreenPoint:lastDragPoint tab:self.tabId base:baseTab];
   }
   continue;
  }
#if defined(SLATE_ENABLE_VERIFY)
  if([NSProcessInfo.processInfo.environment[@"SLATE_AUTOMATED_INPUT_ONLY"] boolValue] && nextEvent.timestamp>0) continue;
#endif
  if(nextEvent.type==NSEventTypeKeyDown) {
   if(nextEvent.keyCode==53) { [NSCursor.arrowCursor set]; self.alphaValue=1; break; }
   continue;
  }

  if (nextEvent.type == NSEventTypeLeftMouseDragged) {
   NSPoint curLocInWindow = nextEvent.locationInWindow;
   NSPoint curLocInScreen = [dragWindow convertPointToScreen:curLocInWindow];
   lastDragPoint=curLocInScreen;
   CGFloat dx = curLocInScreen.x - startLocInScreen.x;
   CGFloat dy = curLocInScreen.y - startLocInScreen.y;
   CGFloat dist = hypot(dx, dy);

   if (!isDragging && dist > 6.0) {
    isDragging = YES;
   }

   if (isDragging) {
    NSRect winFrame = dragWindow.frame;
    NSRect tabClusterScreenRect = [dragWindow convertRectToScreen:[delegate.tabCluster convertRect:delegate.tabCluster.bounds toView:nil]];

    BOOL outsideTabBar = (fabs(dy) > 32.0) || !NSPointInRect(curLocInScreen, NSInsetRect(tabClusterScreenRect, -20, -12));
    BOOL outsideWindow = !NSPointInRect(curLocInScreen, winFrame);

    NSRect contentScreenRect=[dragWindow convertRectToScreen:[delegate.content convertRect:delegate.content.bounds toView:nil]];
    const BOOL overContent=NSPointInRect(curLocInScreen,contentScreenRect);
    isTearOffCandidate = outsideTabBar || outsideWindow;
    if(overContent) {
     [NSCursor.arrowCursor set];
     self.alphaValue=0.75;
     [delegate updateSplitDragAtScreenPoint:curLocInScreen tab:self.tabId base:baseTab];
    } else if (isTearOffCandidate) {
     [delegate hideSplitDrag];
     [NSCursor.closedHandCursor set];
     self.alphaValue = 0.5;
    } else {
     [NSCursor.arrowCursor set];
     self.alphaValue = 1.0;
     // The strip only reorders; page-edge previews belong to the existing drag.
     slate::SplitSide side=slate::SplitSide::Right;
     const TabId target=[delegate splitTargetTabAtWindowPoint:curLocInWindow excluding:self.tabId side:&side];
     if(target) [delegate updateTabSplitIntent:self.tabId target:target side:side atWindowPoint:curLocInWindow];
     else { [delegate hideSplitDrag];

      NSPoint localInCluster = [delegate.tabCluster convertPoint:curLocInWindow fromView:nil];
      [delegate dragMoveTab:self.tabId toPoint:localInCluster];
     }
    }
   }
  } else if (nextEvent.type == NSEventTypeLeftMouseUp) {
   [NSCursor.arrowCursor set];
   self.alphaValue = 1.0;
   NSPoint endLocInScreen=[dragWindow convertPointToScreen:nextEvent.locationInWindow];
   const BOOL didTransfer=isDragging && [delegate dropTab:self.tabId atScreenPoint:endLocInScreen];
   BOOL didSplit=didTransfer;
   if(isDragging && !didSplit) {
    slate::SplitSide side=slate::SplitSide::Right;
    const TabId target=[delegate splitTargetTabAtWindowPoint:nextEvent.locationInWindow excluding:self.tabId side:&side];
    if(target) {
     if([delegate updateTabSplitIntent:self.tabId target:target side:side atWindowPoint:nextEvent.locationInWindow])
      didSplit=[delegate isSplitPlaceholderTab:target] ? [delegate replaceEmptySplitTab:target withTab:self.tabId]
       : [delegate openSplitWithTab:self.tabId side:side base:target];
     else [delegate dragMoveTab:self.tabId toPoint:[delegate.tabCluster convertPoint:nextEvent.locationInWindow fromView:nil]];
    } else didSplit=[delegate finishSplitDragAtScreenPoint:endLocInScreen tab:self.tabId base:baseTab];
   }
   const BOOL releasedOutsideWindow = !NSPointInRect(endLocInScreen, NSInsetRect(dragWindow.frame, -16, -16));
   if(isDragging && !didSplit && releasedOutsideWindow)
    [delegate tearOffTab:self.tabId atScreenPoint:endLocInScreen];
   else if(!isDragging) [delegate handleTabClick:self.tabId doubleClick:NO];
   break;
  }
 }
 [delegate hideSplitDrag];
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 SlateDelegate* delegate=(SlateDelegate*)self.target;
 return [delegate tabMenuForTab:self.tabId];
}
- (void)ensureSubviews {
 if(!self.faviconView) {
  self.faviconView=[[NSImageView alloc] initWithFrame:NSMakeRect(0,0,16,16)];
  self.faviconView.imageScaling=NSImageScaleProportionallyUpOrDown;
  self.faviconView.wantsLayer=YES;
  [self addSubview:self.faviconView];
 }
 if(!self.titleLabel) {
  self.titleLabel=[NSTextField labelWithString:@""];
  self.titleLabel.font=[NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
  self.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
  self.titleLabel.maximumNumberOfLines=1;
  self.titleLabel.usesSingleLineMode=YES;
  self.titleLabel.cell.wraps=NO;
  self.titleLabel.cell.scrollable=NO;
  self.titleLabel.cell.truncatesLastVisibleLine=YES;
  self.titleLabel.wantsLayer=YES;
  self.titleLabel.bezeled=NO;
  self.titleLabel.drawsBackground=NO;
  self.titleLabel.editable=NO;
  self.titleLabel.selectable=NO;
  [self addSubview:self.titleLabel];
 }
 [self ensureCloseButton];
}
- (void)setImage:(NSImage*)image {
 [self ensureSubviews];
 self.faviconView.image=image;
 [super setImage:nil];
 [self setNeedsLayout:YES];
}
- (NSImage*)image {
 return self.faviconView.image;
}
- (void)setTitle:(NSString*)title {
 [self ensureSubviews];
 self.titleLabel.stringValue=title ?: @"";
 [super setTitle:@""];
}
- (NSString*)title {
 return self.titleLabel.stringValue ?: @"";
}
- (void)layout {
 [super layout];
 [self updateTabShape];
 [self layoutTabSubviews];
}
- (void)setFrame:(NSRect)frame {
 [super setFrame:frame];
 [self updateTabShape];
 [self layoutTabSubviews];
}
- (void)layoutTabSubviews {
 [self ensureSubviews];
 const NSRect b=self.bounds;
 const CGFloat w=b.size.width;
 const CGFloat h=b.size.height;
 if(w<=0 || h<=0) return;

 const CGFloat iconSize=16.0;
 const BOOL compact=(w<=36.0) || !self.expanded;

 if(compact) {
  const CGFloat iconX=round((w-iconSize)/2.0);
  const CGFloat iconY=round((h-iconSize)/2.0);
  self.faviconView.frame=NSMakeRect(iconX, iconY, iconSize, iconSize);
  self.faviconView.hidden=(self.faviconView.image==nil);
  self.titleLabel.hidden=YES;
  if(self.closeButton) self.closeButton.hidden=YES;
  return;
 }

 const CGFloat leftPadding=9.0;
 const CGFloat iconX=leftPadding;
 const CGFloat iconY=round((h-iconSize)/2.0);
 self.faviconView.frame=NSMakeRect(iconX, iconY, iconSize, iconSize);
 self.faviconView.hidden=(self.faviconView.image==nil);

 const CGFloat closeSize=16.0;
 const CGFloat rightMargin=6.0;
 const CGFloat closeX=w-rightMargin-closeSize;
 const CGFloat closeY=round((h-closeSize)/2.0);
 if(self.closeButton) {
  self.closeButton.frame=NSMakeRect(closeX, closeY, closeSize, closeSize);
 }

 const CGFloat iconSpacing=8.0;
 const CGFloat titleX=(self.faviconView.image!=nil) ? (iconX+iconSize+iconSpacing) : leftPadding;
 CGFloat maxTitleRight=w-rightMargin;
 if(self.closeButton && !self.closeButton.hidden) {
  maxTitleRight=closeX-4.0;
 }
 const CGFloat titleW=MAX(0.0, maxTitleRight-titleX);
 const CGFloat titleH=16.0;
 const CGFloat titleY=round((h-titleH)/2.0);
 self.titleLabel.frame=NSMakeRect(titleX, titleY, titleW, titleH);
 self.titleLabel.hidden=(titleW<10.0 || self.titleLabel.stringValue.length==0);
}
- (void)animateInactiveHover {
 CGColorRef previous=self.layer.backgroundColor ? CGColorRetain(self.layer.backgroundColor) : nullptr;
 [self updateTabShape];
 if(previous && self.layer.backgroundColor && !CGColorEqualToColor(previous, self.layer.backgroundColor)) {
  CABasicAnimation* fade=[CABasicAnimation animationWithKeyPath:@"backgroundColor"];
  fade.fromValue=(__bridge id)previous;
  fade.toValue=(__bridge id)self.layer.backgroundColor;
  fade.duration=0.15;
  fade.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
  [self.layer addAnimation:fade forKey:@"inactiveHover"];
 }
 if(previous) CGColorRelease(previous);
}
static NSColor* SlateHorizontalGroupInk(NSColor* tint, BOOL chromeIsDark) {
 if(!tint) {
  return chromeIsDark
   ? [NSColor colorWithCalibratedWhite:0.94 alpha:0.90]
   : [NSColor colorWithCalibratedWhite:0.14 alpha:0.86];
 }
 NSColor* srgb = [tint colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: tint;
 if(chromeIsDark) {
  return [srgb blendedColorWithFraction:0.30 ofColor:NSColor.whiteColor] ?: srgb;
 }
 return [srgb blendedColorWithFraction:0.26 ofColor:NSColor.blackColor] ?: srgb;
}

- (void)updateTabShape {
 if(!self.layer) return;
 SlateDelegate* delegate=[self.target isKindOfClass:SlateDelegate.class] ? (SlateDelegate*)self.target : nil;
 BOOL isDark = delegate ? [delegate isDarkAppearance] : YES;
 if(!delegate && self.window) {
  NSAppearanceName appearanceName = [self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
  isDark = [appearanceName isEqualToString:NSAppearanceNameDarkAqua];
 }
 const BOOL regularTabs = (delegate && delegate.tabStyle == 1);
 const BOOL selected=self.selectedTab;
 self.layer.cornerCurve=kCACornerCurveContinuous;
 self.layer.zPosition=selected ? 10 : 0;
 self.layer.cornerRadius=selected ? 0 : (regularTabs ? 9.0 : 8.0);
 self.layer.masksToBounds=!selected;

 const BOOL hasGroup = (self.groupId.length > 0);
 const BOOL explicitNoColor = [self.groupColorId isEqualToString:@"none"];
 NSColor* chromeBg = delegate.window.backgroundColor
  ?: (isDark ? [NSColor colorWithCalibratedWhite:0.18 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.93 alpha:1.0]);
 const BOOL chromeIsDark = ColorIsDark(chromeBg);

 if(self.splitConnected) {
  if(self.tabShapeLayer) self.tabShapeLayer.hidden=YES;
  const BOOL inActiveSplit = (delegate && [delegate tabInVisibleSplit:self.tabId]);
  const BOOL activeDark = delegate.barColor ? ColorIsDark(delegate.barColor) : isDark;
  if(selected && delegate) {
   NSColor* accentOuter = SplitAccentBorderColor(delegate.accentId, delegate.accentHex, isDark);
   self.layer.cornerRadius = 7.0;
   self.layer.masksToBounds = YES;
   self.layer.backgroundColor = [accentOuter colorWithAlphaComponent:activeDark ? 0.24 : 0.16].CGColor;
   self.layer.borderWidth = 0;
  } else if(self.hovered) {
   self.layer.cornerRadius = 7.0;
   self.layer.masksToBounds = YES;
   NSColor* hoverTone = (inActiveSplit ? activeDark : chromeIsDark)
    ? [NSColor colorWithCalibratedWhite:1.0 alpha:0.08]
    : [NSColor colorWithCalibratedWhite:0.0 alpha:0.06];
   self.layer.backgroundColor = hoverTone.CGColor;
   self.layer.borderWidth = 0;
  } else {
   self.layer.backgroundColor = NSColor.clearColor.CGColor;
   self.layer.borderWidth = 0;
  }
  return;
 }
 if(selected) {
  NSColor* selectedColor=delegate.barColor
   ?: (isDark ? [NSColor colorWithCalibratedWhite:0.12 alpha:1.0] : NSColor.whiteColor);
  if(!self.tabShapeLayer) {
   self.tabShapeLayer=[CAShapeLayer layer];
   self.tabShapeLayer.masksToBounds=NO;
   [self.layer insertSublayer:self.tabShapeLayer atIndex:0];
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.tabShapeLayer.hidden=NO;
  self.tabShapeLayer.frame=self.bounds;
  const auto* activeTab=model.find(self.tabId);
  const bool joinsToolbar=!activeTab || activeTab->url!="about:blank";
  CGPathRef path=CreateActiveBrowserTabPath(self.bounds, self.isFlipped, joinsToolbar);
  self.tabShapeLayer.path=path;
  CGPathRelease(path);
  self.tabShapeLayer.fillColor=selectedColor.CGColor;
  self.layer.backgroundColor=NSColor.clearColor.CGColor;
  self.layer.borderWidth=0;
  [CATransaction commit];
  return;
 }
 if(self.tabShapeLayer) self.tabShapeLayer.hidden=YES;

 NSColor* hoverInk = chromeIsDark ? NSColor.whiteColor : NSColor.blackColor;
 if(hasGroup && !explicitNoColor) {
  if(self.groupColor) {
   self.layer.borderWidth = self.hovered ? 0.75 : 0.0;
   self.layer.borderColor = [self.groupColor colorWithAlphaComponent:0.35].CGColor;
   self.layer.backgroundColor = [self.groupColor colorWithAlphaComponent:self.hovered ? (chromeIsDark ? 0.17 : 0.13) : (chromeIsDark ? 0.07 : 0.055)].CGColor;
  } else {
   self.layer.borderWidth = self.hovered ? 0.5 : 0.0;
   self.layer.borderColor = [hoverInk colorWithAlphaComponent:0.14].CGColor;
   self.layer.backgroundColor = [hoverInk colorWithAlphaComponent:self.hovered ? 0.10 : 0.035].CGColor;
  }
  return;
 }

 self.layer.borderWidth = self.splitPartner ? 1.0 : ((self.hovered && !regularTabs) ? 0.5 : 0.0);
 self.layer.borderColor = chromeIsDark ? [NSColor colorWithCalibratedWhite:1.0 alpha:0.10].CGColor : [NSColor colorWithCalibratedWhite:0.0 alpha:0.06].CGColor;
 if(self.splitPartner && delegate) self.layer.borderColor=[ChromeAccent([delegate effectiveAccentId],[delegate effectiveAccentHex],isDark) colorWithAlphaComponent:0.7].CGColor;

 if(self.splitPartner && delegate) {
  self.layer.backgroundColor=[ChromeAccent([delegate effectiveAccentId],[delegate effectiveAccentHex],isDark) colorWithAlphaComponent:0.16].CGColor;
 } else if(!self.hovered) {
  self.layer.backgroundColor=NSColor.clearColor.CGColor;
 } else {
  self.layer.backgroundColor=[hoverInk colorWithAlphaComponent:0.08].CGColor;
 }
}
- (void)ensureCloseButton {
 if(self.closeButton) return;
 self.closeButton=[[SlateTabCloseButton alloc] initWithFrame:NSMakeRect(0,0,16,16)];
 self.closeButton.pill=self;
 self.closeButton.target=self.closeButton;
 self.closeButton.action=@selector(closeTab:);
 self.closeButton.bordered=NO;
 self.closeButton.bezelStyle=NSBezelStyleInline;
 self.closeButton.imagePosition=NSImageOnly;
 self.closeButton.wantsLayer=YES;
 self.closeButton.layer.cornerCurve=kCACornerCurveContinuous;
 self.closeButton.layer.cornerRadius=4.0;
 self.closeButton.layer.masksToBounds=YES;
 self.closeButton.toolTip=@"Close tab";
 NSImage* xImage=nil;
 if(@available(macOS 11.0, *)) {
  NSImageSymbolConfiguration* cfg=[NSImageSymbolConfiguration configurationWithPointSize:8.5 weight:NSFontWeightMedium];
  xImage=[[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close tab"] imageWithSymbolConfiguration:cfg];
 }
 if(!xImage) {
  xImage=[NSImage imageNamed:NSImageNameStopProgressTemplate];
 }
 self.closeButton.image=xImage;
 [self addSubview:self.closeButton];
}
- (void)applySelected:(BOOL)selected filled:(BOOL)filled hovered:(BOOL)hovered title:(NSString*)title incognito:(BOOL)incognito {
 SlateDelegate* delegate=[self.target isKindOfClass:SlateDelegate.class] ? (SlateDelegate*)self.target : nil;
 BOOL isDark = delegate ? [delegate isDarkAppearance] : YES;
 if(!delegate && self.window) {
  NSAppearanceName appearanceName = [self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
  isDark = [appearanceName isEqualToString:NSAppearanceNameDarkAqua];
 }
 const BOOL regularTabs = (delegate && delegate.tabStyle == 1);
 const BOOL isFilled = regularTabs || filled;
 const CGFloat width=isFilled ? TabFillWidth(title) : kCompactTabWidth;
 self.selectedTab=selected;
 self.expanded=isFilled;
 self.incognitoTab=incognito;
 self.hovered=hovered;

 NSColor* chromeBg = delegate.window.backgroundColor
  ?: (isDark ? [NSColor colorWithCalibratedWhite:0.18 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.93 alpha:1.0]);
 const BOOL chromeIsDark = ColorIsDark(chromeBg);

 NSColor* ink = nil;
 NSColor* textInk = nil;
 const BOOL inActiveSplit = (delegate && [delegate tabInVisibleSplit:self.tabId]);
 if(selected || inActiveSplit) {
  const BOOL activeDark = delegate.barColor ? ColorIsDark(delegate.barColor) : isDark;
  const CGFloat textAlpha = selected ? (activeDark ? 0.96 : 0.92) : (hovered ? 0.90 : 0.68);
  ink = activeDark ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.95] : [NSColor colorWithCalibratedWhite:0.11 alpha:0.92];
  textInk = activeDark
   ? [NSColor colorWithCalibratedWhite:0.96 alpha:textAlpha]
   : [NSColor colorWithCalibratedWhite:0.11 alpha:textAlpha];
 } else {
  const BOOL inactiveDark = chromeIsDark;
  ink = inactiveDark ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.95] : [NSColor colorWithCalibratedWhite:0.11 alpha:0.92];
  textInk = inactiveDark
   ? [NSColor colorWithCalibratedWhite:0.96 alpha:hovered ? 0.98 : 0.82]
   : [NSColor colorWithCalibratedWhite:0.11 alpha:hovered ? 0.95 : 0.78];
 }

 self.contentTintColor=ink;

 [self ensureSubviews];
 self.faviconView.contentTintColor=self.faviconView.image.isTemplate
  ? (selected ? (delegate.barInk ?: NSColor.labelColor) : ink)
  : nil;
 self.titleLabel.font=[NSFont systemFontOfSize:11.5 weight:selected ? NSFontWeightMedium : NSFontWeightRegular];
 self.titleLabel.textColor=textInk;
 self.titleLabel.stringValue=title ?: @"";

 [super setTitle:@""];
 [super setAttributedTitle:[[NSAttributedString alloc] initWithString:@""]];

 if(self.widthConstraint && !regularTabs) {
  self.widthConstraint.constant=width;
 }
 [self ensureCloseButton];
 self.closeButton.hoverInk=ink;
 self.closeButton.contentTintColor=ink;
 self.closeButton.hidden = regularTabs ? (!selected && !hovered) : !(isFilled && (hovered || selected));
 [self updateTabShape];
 [self layoutTabSubviews];
}
- (void)applySelected:(BOOL)selected filled:(BOOL)filled hovered:(BOOL)hovered title:(NSString*)title {
 [self applySelected:selected filled:filled hovered:hovered title:title incognito:self.incognitoTab];
}
- (void)applySelected:(BOOL)selected filled:(BOOL)filled title:(NSString*)title {
 [self applySelected:selected filled:filled hovered:NO title:title incognito:self.incognitoTab];
}
- (void)applyFilled:(BOOL)filled title:(NSString*)title {
 [self applySelected:self.selectedTab filled:filled hovered:NO title:title incognito:self.incognitoTab];
}
- (void)animateClose:(void(^)(void))completion {
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
  context.duration=0.2;
  context.timingFunction=[CAMediaTimingFunction functionWithControlPoints:0.3 :0 :1 :1];
  self.animator.alphaValue=0;
  self.widthConstraint.animator.constant=0;
 } completionHandler:completion];
}
@end

@implementation SlateTabGroupPill
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.bordered = NO;
  self.bezelStyle = NSBezelStyleRegularSquare;
  self.imagePosition = NSNoImage;
  self.title = @"";
  self.refusesFirstResponder = YES;
  self.translatesAutoresizingMaskIntoConstraints = NO;
  self.preferredWidth = 72.0;
  self.widthConstraint = [self.widthAnchor constraintEqualToConstant:72.0];
  self.widthConstraint.priority = NSLayoutPriorityDefaultLow;
  self.widthConstraint.active = YES;
  [self.heightAnchor constraintEqualToConstant:kTabHeight].active = YES;
  [self setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
  [self setContentCompressionResistancePriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];

  self.iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 12, 12)];
  self.iconView.imageScaling = NSImageScaleProportionallyDown;
  [self addSubview:self.iconView];

  self.titleLabel = [NSTextField labelWithString:@"Group"];
  self.titleLabel.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
  self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  self.titleLabel.maximumNumberOfLines = 1;
  self.titleLabel.usesSingleLineMode = YES;
  self.titleLabel.cell.wraps = NO;
  self.titleLabel.cell.scrollable = NO;
  self.titleLabel.cell.truncatesLastVisibleLine = YES;
  self.titleLabel.drawsBackground = NO;
  self.titleLabel.bezeled = NO;
  self.titleLabel.editable = NO;
  self.titleLabel.selectable = NO;
  [self addSubview:self.titleLabel];

  self.countLabel = [NSTextField labelWithString:@""];
  self.countLabel.font = [NSFont monospacedDigitSystemFontOfSize:10.0 weight:NSFontWeightSemibold];
  self.countLabel.alignment = NSTextAlignmentCenter;
  self.countLabel.drawsBackground = NO;
  self.countLabel.bezeled = NO;
  self.countLabel.editable = NO;
  self.countLabel.selectable = NO;
  self.countLabel.wantsLayer = YES;
  self.countLabel.layer.cornerRadius = 4.5;
  self.countLabel.hidden = YES;
  [self addSubview:self.countLabel];

  self.chevronView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 8, 8)];
  self.chevronView.imageScaling = NSImageScaleProportionallyDown;
  [self addSubview:self.chevronView];

  self.renameBox = [[NSView alloc] initWithFrame:NSZeroRect];
  self.renameBox.wantsLayer = YES;
  self.renameBox.layer.cornerRadius = 6.0;
  if(@available(macOS 11.0, *)) self.renameBox.layer.cornerCurve = kCACornerCurveContinuous;
  self.renameBox.layer.borderWidth = 1.5;
  self.renameBox.hidden = YES;
  [self addSubview:self.renameBox];

  self.renameField = [[NSTextField alloc] initWithFrame:NSZeroRect];
  self.renameField.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
  self.renameField.editable = YES;
  self.renameField.selectable = YES;
  self.renameField.bezeled = NO;
  self.renameField.bordered = NO;
  self.renameField.drawsBackground = NO;
  self.renameField.focusRingType = NSFocusRingTypeNone;
  self.renameField.usesSingleLineMode = YES;
  self.renameField.lineBreakMode = NSLineBreakByClipping;
  self.renameField.cell.scrollable = YES;
  self.renameField.cell.wraps = NO;
  self.renameField.placeholderString = @"Group";
  self.renameField.delegate = self;
  [self.renameBox addSubview:self.renameField];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }
- (NSView*)hitTest:(NSPoint)point {
 if(self.hidden || self.alphaValue <= 0.01) return nil;
 if(self.renaming && !self.renameBox.hidden) return [super hitTest:point];
 return NSPointInRect(point, self.frame) ? self : nil;
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 (void)event;
 self.hovered = YES;
 [self updateStyle];
}
- (void)mouseExited:(NSEvent*)event {
 (void)event;
 self.hovered = NO;
 [self updateStyle];
}
- (BOOL)chromeIsDark {
 BOOL isDark = self.owner ? [self.owner isDarkAppearance] : YES;
 NSColor* chromeBg = self.owner.window.backgroundColor
  ?: (isDark ? [NSColor colorWithCalibratedWhite:0.18 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.93 alpha:1.0]);
 return ColorIsDark(chromeBg);
}
- (void)applyRenameEditorStyle {
 const BOOL dark = [self chromeIsDark];
 NSColor* textColor = dark ? NSColor.whiteColor : NSColor.blackColor;
 NSAppearance* app = [NSAppearance appearanceNamed:(dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
 self.renameBox.appearance = app;
 self.renameField.appearance = app;
 self.renameField.textColor = textColor;
 NSTextView* editor = (NSTextView*)self.renameField.currentEditor;
 if([editor isKindOfClass:NSTextView.class]) {
  editor.appearance = app;
  editor.textColor = textColor;
  editor.insertionPointColor = textColor;
  editor.font = self.renameField.font;
  editor.drawsBackground = NO;
  editor.typingAttributes = @{
   NSForegroundColorAttributeName: textColor,
   NSFontAttributeName: self.renameField.font
  };
  [editor setNeedsDisplay:YES];
 }
}
- (void)focusInlineRename {
 if(!self.renaming || self.renameBox.hidden || !self.window) return;
 self.renameHandled = NO;
 [self applyRenameEditorStyle];
 if(self.window.firstResponder != self.renameField.currentEditor) {
  [self.window makeFirstResponder:self.renameField];
  [self.renameField selectText:nil];
 }
 [self applyRenameEditorStyle];
 NSTextView* editor = (NSTextView*)self.renameField.currentEditor;
 if([editor isKindOfClass:NSTextView.class]) {
  editor.selectedRange = NSMakeRange(0, editor.string.length);
  [editor setNeedsDisplay:YES];
 }
}
- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)commandSelector {
 (void)control; (void)textView;
 if(commandSelector == @selector(insertNewline:)) {
  self.renameHandled = YES;
  [self.owner commitInlineRenameForGroup:self.groupId title:self.renameField.stringValue];
  return YES;
 }
 if(commandSelector == @selector(cancelOperation:)) {
  self.renameHandled = YES;
  [self.owner cancelInlineRenameForGroup:self.groupId];
  return YES;
 }
 return NO;
}
- (void)controlTextDidEndEditing:(NSNotification*)notification {
 (void)notification;
 if(self.renameHandled || !self.renaming) return;
 self.renameHandled = YES;
 [self.owner commitInlineRenameForGroup:self.groupId title:self.renameField.stringValue];
}
- (void)mouseDown:(NSEvent*)event {
 if(self.renaming) {
  [super mouseDown:event];
  return;
 }
 SlateDelegate* owner = self.owner;
 NSString* gid = [self.groupId copy];
 if(!owner || !gid.length) return;
 if(event.modifierFlags & NSEventModifierFlagOption) {
  [owner beginInlineRenameForGroup:gid];
  return;
 }
 NSWindow* dragWindow = self.window;
 if(!dragWindow) {
  [owner toggleGroupCollapsed:gid];
  return;
 }
 const NSPoint startScreen = [dragWindow convertPointToScreen:event.locationInWindow];
 BOOL dragging = NO;
 while(YES) {
  NSEvent* next = [dragWindow nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskKeyDown
                                          untilDate:[NSDate distantFuture]
                                             inMode:NSEventTrackingRunLoopMode
                                            dequeue:YES];
  if(!next) break;
  if(next.type == NSEventTypeKeyDown) {
   if(next.keyCode == 53) break;
   continue;
  }
  if(next.type == NSEventTypeLeftMouseDragged) {
   const NSPoint curScreen = [dragWindow convertPointToScreen:next.locationInWindow];
   if(!dragging && hypot(curScreen.x - startScreen.x, curScreen.y - startScreen.y) > 6.0) {
    dragging = YES;
   }
   if(dragging) {
    self.alphaValue = 0.72;
    NSPoint localInCluster = [owner.tabCluster convertPoint:next.locationInWindow fromView:nil];
    [owner dragMoveGroup:gid toPoint:localInCluster];
   }
  } else if(next.type == NSEventTypeLeftMouseUp) {
   self.alphaValue = 1.0;
   if(!dragging) {
    [owner toggleGroupCollapsed:gid];
   }
   break;
  }
 }
 self.alphaValue = 1.0;
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 (void)event;
 if(self.owner && self.groupId.length) {
  return [self.owner groupMenu:self.groupId];
 }
 return nil;
}
- (void)layout {
 [super layout];
 const CGFloat w = NSWidth(self.bounds);
 const CGFloat h = NSHeight(self.bounds);
 if(w <= 0 || h <= 0) return;

 if(self.renaming) {
  self.iconView.hidden = YES;
  self.titleLabel.hidden = YES;
  self.countLabel.hidden = YES;
  self.chevronView.hidden = YES;
  self.renameBox.hidden = NO;
  self.renameBox.frame = NSMakeRect(2.0, 4.0, MAX(24.0, w - 4.0), MAX(18.0, h - 8.0));
  const CGFloat fh = 16.0;
  self.renameField.frame = NSMakeRect(6.0, round((NSHeight(self.renameBox.bounds) - fh) * 0.5), MAX(12.0, NSWidth(self.renameBox.bounds) - 12.0), fh);
  return;
 }

 self.renameBox.hidden = YES;
 const CGFloat padL = 8.0;
 const CGFloat padR = 7.0;
 const CGFloat iconSize = 11.0;
 const CGFloat iconGap = 5.0;
 const CGFloat chevSize = 8.0;
 const BOOL showCount = self.collapsed && self.tabCount > 0 && w >= 60.0;
 const BOOL showChevron = w >= 48.0;

 self.iconView.hidden = NO;
 self.iconView.frame = NSMakeRect(padL, round((h - iconSize) * 0.5), iconSize, iconSize);

 CGFloat rightX = w - padR;
 self.chevronView.hidden = !showChevron;
 if(showChevron) {
  self.chevronView.frame = NSMakeRect(rightX - chevSize, round((h - chevSize) * 0.5), chevSize, chevSize);
  rightX -= (chevSize + 4.0);
 }

 self.countLabel.hidden = !showCount;
 if(showCount) {
  const CGFloat cw = MAX(15.0, ceil([self.countLabel.stringValue sizeWithAttributes:@{NSFontAttributeName: self.countLabel.font}].width) + 7.0);
  const CGFloat ch = 15.0;
  self.countLabel.frame = NSMakeRect(rightX - cw, round((h - ch) * 0.5), cw, ch);
  rightX -= (cw + 4.0);
 }

 const CGFloat titleX = padL + iconSize + iconGap;
 const CGFloat titleW = MAX(0.0, rightX - titleX);
 const CGFloat titleH = 15.0;
 self.titleLabel.frame = NSMakeRect(titleX, round((h - titleH) * 0.5), titleW, titleH);
 self.titleLabel.hidden = (titleW < 8.0);
}
- (void)updateStyle {
 if(!self.layer) return;
 const BOOL chromeDark = [self chromeIsDark];
 const BOOL explicitNone = [self.groupColorId isEqualToString:@"none"];
 NSColor* tint = self.groupColor;
 NSColor* textInk = SlateHorizontalGroupInk(tint, chromeDark);
 NSColor* chromeInk = chromeDark ? NSColor.whiteColor : NSColor.blackColor;

 self.layer.cornerCurve = kCACornerCurveContinuous;
 self.layer.cornerRadius = 8.0;
 self.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
 self.layer.masksToBounds = YES;

 if(tint) {
  const CGFloat bgAlpha = self.hovered
   ? (chromeDark ? 0.28 : 0.22)
   : (self.collapsed ? (chromeDark ? 0.22 : 0.16) : (chromeDark ? 0.16 : 0.12));
  self.layer.backgroundColor = [tint colorWithAlphaComponent:bgAlpha].CGColor;
  self.layer.borderWidth = 1.0;
  self.layer.borderColor = [tint colorWithAlphaComponent:self.hovered ? 0.65 : 0.42].CGColor;
 } else if(explicitNone) {
  self.layer.backgroundColor = [chromeInk colorWithAlphaComponent:self.hovered ? 0.10 : 0.04].CGColor;
  self.layer.borderWidth = self.hovered ? 0.75 : 0.5;
  self.layer.borderColor = [chromeInk colorWithAlphaComponent:self.hovered ? 0.22 : 0.12].CGColor;
 } else {
  const CGFloat bgAlpha = self.hovered
   ? (chromeDark ? 0.15 : 0.10)
   : (self.collapsed ? (chromeDark ? 0.11 : 0.08) : (chromeDark ? 0.08 : 0.055));
  self.layer.backgroundColor = [chromeInk colorWithAlphaComponent:bgAlpha].CGColor;
  self.layer.borderWidth = 0.75;
  self.layer.borderColor = [chromeInk colorWithAlphaComponent:self.hovered ? 0.28 : 0.16].CGColor;
 }

 NSString* title = self.groupTitle.length ? self.groupTitle : @"Group";
 self.titleLabel.stringValue = title;
 self.titleLabel.textColor = textInk;

 NSString* folderSym = self.collapsed ? @"folder.fill" : @"folder";
 self.iconView.image = SlateCachedSymbol(folderSym, nil, 10.5, NSFontWeightSemibold);
 self.iconView.contentTintColor = tint ?: [textInk colorWithAlphaComponent:0.85];

 NSString* chevSym = self.collapsed ? @"chevron.right" : @"chevron.down";
 self.chevronView.image = SlateCachedSymbol(chevSym, nil, 8.0, NSFontWeightBold);
 self.chevronView.contentTintColor = [textInk colorWithAlphaComponent:0.65];

 if(self.collapsed && self.tabCount > 0) {
  self.countLabel.stringValue = [NSString stringWithFormat:@"%ld", (long)self.tabCount];
  self.countLabel.textColor = textInk;
  self.countLabel.layer.backgroundColor = [(tint ?: chromeInk) colorWithAlphaComponent:chromeDark ? 0.22 : 0.13].CGColor;
 } else {
  self.countLabel.stringValue = @"";
 }

 if(self.renaming) {
  const BOOL editorActive = self.window && self.renameField.currentEditor && self.window.firstResponder == self.renameField.currentEditor;
  if(!editorActive) {
   self.renameField.stringValue = self.groupTitle.length ? self.groupTitle : @"";
  }
  self.renameBox.layer.backgroundColor = chromeDark
   ? [NSColor colorWithWhite:0.0 alpha:0.42].CGColor
   : [NSColor colorWithWhite:1.0 alpha:0.94].CGColor;
  self.renameBox.layer.borderColor = [(tint ?: (chromeDark ? [NSColor colorWithWhite:1.0 alpha:0.75] : NSColor.controlAccentColor)) colorWithAlphaComponent:0.88].CGColor;
  [self applyRenameEditorStyle];
  self.preferredWidth = 132.0;
 } else {
  NSDictionary* attrs = @{ NSFontAttributeName: self.titleLabel.font };
  const CGFloat textW = ceil([title sizeWithAttributes:attrs].width);
  CGFloat extra = 8.0 + 11.0 + 5.0 + 4.0 + 8.0 + 7.0; // padL + icon + gap + chevGap + chev + padR
  if(self.collapsed && self.tabCount > 0) {
   const CGFloat cw = MAX(15.0, ceil([self.countLabel.stringValue sizeWithAttributes:@{NSFontAttributeName: self.countLabel.font}].width) + 7.0);
   extra += cw + 4.0;
  }
  self.preferredWidth = MIN(156.0, MAX(50.0, textW + extra + 2.0));
 }

 self.widthConstraint.constant = self.preferredWidth;
 self.toolTip = [NSString stringWithFormat:@"%@ (%ld %@) — Click to %@, Option-click to rename, drag to reorder",
  title, (long)self.tabCount, self.tabCount == 1 ? @"tab" : @"tabs", self.collapsed ? @"expand" : @"collapse"];
 [self setNeedsLayout:YES];
}
@end
namespace {
void FreezeWebLayer(NSView* view) {
 if(!view) return;
 // Keep WKWebView containers unmasked so macOS WindowServer does not oscillate
 // hardware-decoded AVSampleBufferDisplayLayer video planes into offscreen masking.
 view.clipsToBounds=NO;
 if(!view.layer) return;
 view.layer.masksToBounds=NO;
 static NSDictionary* actions;
 static dispatch_once_t once;
 dispatch_once(&once, ^{
  NSNull* n=[NSNull null];
  actions=@{@"bounds":n,@"position":n,@"frame":n,@"contents":n,@"transform":n,
            @"sublayerTransform":n,@"contentsScale":n};
 });
 view.layer.actions=actions;
 view.layer.shouldRasterize=NO;
 view.layer.transform=CATransform3DIdentity;
 view.layer.sublayerTransform=CATransform3DIdentity;
}
NSRect WebFillRect(NSView* parent) {
 NSSize size=parent.bounds.size;
 if(parent.window) {
  NSSize backing=[parent convertSizeToBacking:size];
  backing.width=MAX(1, floor(backing.width));
  backing.height=MAX(1, floor(backing.height));
  size=[parent convertSizeFromBacking:backing];
 } else {
  size.width=MAX(1, floor(size.width));
  size.height=MAX(1, floor(size.height));
 }
 return NSMakeRect(0,0,size.width,size.height);
}
NSView* SplitChild(NSView* parent, NSString* identifier) {
 for(NSView* child in parent.subviews) if([child.identifier isEqualToString:identifier]) return child;
 return nil;
}
} // namespace
@implementation SlatePageSlot
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return [self.owner updateSidebarPageDrop:info]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return [self.owner updateSidebarPageDrop:info]; }
- (void)draggingExited:(id<NSDraggingInfo>)info {
 NSPoint local = [self convertPoint:info.draggingLocation fromView:nil];
 if(!NSPointInRect(local, self.bounds)) [self.owner hideSplitDrag];
}
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)info { return [self.owner updateSidebarPageDrop:info]!=NSDragOperationNone; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
 const TabId tab=[self.owner sidebarDraggedTab:info];
 if(!tab) return NO;
 return [self.owner finishSplitDragAtScreenPoint:[self.window convertPointToScreen:info.draggingLocation]
  tab:tab base:self.owner.splitDragBaseTab ?: model.selected()];
}
- (void)layout {
 [super layout];
 [self pinPageHosts];
}
- (void)setFrameSize:(NSSize)size {
 [super setFrameSize:size];
 [self pinPageHosts];
}
- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
 // Never let AppKit's incremental autoresizingMask math accumulate width deltas on page hosts
 // during animated sidebar toggles; syncPageGeometry pins every subview directly from self.bounds.
 if(!self.owner) {
  [super resizeSubviewsWithOldSize:oldSize];
  return;
 }
 [self pinPageHosts];
}
- (void)pinPageHosts {
 if(!self.owner || self.owner.syncingGeometry) return;
 [self.owner syncPageGeometry];
}
@end
@interface SlateSplitDivider : NSView
@property(weak) SlateDelegate* owner;
@property NSInteger dividerIndex;
@property BOOL hovered;
@property BOOL dragging;
@end
@implementation SlateSplitDivider
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)resetCursorRects {
 [super resetCursorRects];
 [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor];
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect
  owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent*)event { self.hovered=YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent*)event { self.hovered=NO; [self setNeedsDisplay:YES]; }
- (void)drawRect:(NSRect)dirtyRect {
 [super drawRect:dirtyRect];
 const BOOL dark = [self.owner isDarkAppearance];
 const CGFloat midX = floor(NSMidX(self.bounds));
 if(self.hovered || self.dragging) {
  NSColor* accent = SplitAccentBorderColor(self.owner.accentId, self.owner.accentHex, dark);
  [[accent colorWithAlphaComponent:self.dragging ? 0.92 : 0.72] setFill];
  NSBezierPath* pill = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(midX - 1.5, 16, 3, MAX(0, NSHeight(self.bounds) - 32))
                                                       xRadius:1.5 yRadius:1.5];
  [pill fill];
 } else {
  // Subtle grab handle in the 7pt gutter between cards (lovesea PaneStage).
  NSColor* subtle = [NSColor.labelColor colorWithAlphaComponent:dark ? 0.16 : 0.12];
  [subtle setFill];
  const CGFloat handleH = MIN(42, MAX(0, NSHeight(self.bounds) - 24));
  NSBezierPath* grip = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(midX - 1, floor((NSHeight(self.bounds) - handleH) / 2), 2, handleH)
                                                       xRadius:1 yRadius:1];
  [grip fill];
 }
}
- (void)mouseDown:(NSEvent*)event {
 [self.window makeFirstResponder:self];
 if(event.clickCount >= 2) {
  [self.owner evenSplitPanes:self];
  return;
 }
 self.dragging = YES;
 self.owner.splitDividerSnapped = NO;
 [self setNeedsDisplay:YES];
}
- (void)mouseDragged:(NSEvent*)event {
 [self.owner setSplitDivider:self.dividerIndex atWindowPoint:event.locationInWindow];
}
- (void)mouseUp:(NSEvent*)event {
 self.dragging = NO;
 self.owner.splitDividerSnapped = NO;
 [self setNeedsDisplay:YES];
 [self.owner finishSplitResize];
}
- (void)keyDown:(NSEvent*)event {
 if(event.keyCode!=123 && event.keyCode!=124) { [super keyDown:event]; return; }
 NSPoint point=[self.owner.content convertPoint:NSMakePoint(NSMidX(self.frame)+(event.keyCode==123?-12:12),0) toView:nil];
 [self.owner setSplitDivider:self.dividerIndex atWindowPoint:point];
 [self.owner finishSplitResize];
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 NSMenu* menu=[[NSMenu alloc] init];
 NSMenuItem* swap=[menu addItemWithTitle:@"Swap Split Sides" action:@selector(swapSplitSides:) keyEquivalent:@""];
 swap.target=self.owner;
 NSMenuItem* even=[menu addItemWithTitle:@"Make Panes Even" action:@selector(evenSplitPanes:) keyEquivalent:@""];
 even.target=self.owner;
 NSMenuItem* add=[menu addItemWithTitle:@"Add Blank Pane to Split" action:@selector(addBlankPaneToSplit:) keyEquivalent:@""];
 add.target=self.owner;
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* detach=[menu addItemWithTitle:@"Separate Focused Pane" action:@selector(detachSplitPane:) keyEquivalent:@""];
 detach.target=self.owner;
 NSMenuItem* close=[menu addItemWithTitle:@"Exit Split View" action:@selector(exitSplitView:) keyEquivalent:@""];
 close.target=self.owner;
 return menu;
}
@end
@interface SlateSplitOverlay : NSView
@end
@implementation SlateSplitOverlay
- (NSView*)hitTest:(NSPoint)point { return nil; }
@end
@interface SlateTabPills : NSStackView
@property(weak) SlateDelegate* owner;
@end
@implementation SlateTabPills
- (void)layout {
 [super layout];
 [self.owner updateSplitTabShape];
}
@end
@interface SlateTabCluster : NSView
@property(weak) SlateDelegate* owner;
@end
@implementation SlateTabCluster
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (NSView*)hitTest:(NSPoint)point {
 if(self.hidden || self.alphaValue<0.05) return nil;
 NSPoint local=[self convertPoint:point fromView:self.superview];
 if(!NSPointInRect(local, NSInsetRect(self.bounds,0,-6))) return nil;
 NSView* hit=[super hitTest:point];
 return hit ?: self;
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 for(NSTrackingArea* area in [self.trackingAreas copy]) [self removeTrackingArea:area];
 [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect
  owner:self userInfo:nil]];
}
- (TabId)tabIdAtPoint:(NSPoint)point {
 for(NSView* view in self.owner.tabPills.arrangedSubviews) {
  SlateTabPill* pill=(SlateTabPill*)view;
  NSRect frame=[self convertRect:pill.frame fromView:pill.superview];
  if(NSPointInRect(point,NSInsetRect(frame,-4,-8))) return pill.tabId;
 }
 return 0;
}
- (void)mouseDown:(NSEvent*)event {
 NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
 for(NSView* view in self.owner.tabPills.arrangedSubviews) {
  if(![view isKindOfClass:SlateTabPill.class]) continue;
  SlateTabPill* pill=(SlateTabPill*)view;
  NSRect frame=[self convertRect:pill.frame fromView:pill.superview];
  if(NSPointInRect(point, NSInsetRect(frame,-4,-8))) {
   [pill mouseDown:event];
   return;
  }
 }
 if(self.owner.addButton.alphaValue>0.4 && NSPointInRect(point,self.owner.addButton.frame))
  [self.owner newTab:self.owner.addButton];
}
- (void)rightMouseDown:(NSEvent*)event {
 NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
 TabId hit=[self tabIdAtPoint:point];
 if(!hit) {
  NSMenu* menu=[self.owner tabStripMenu];
  if(menu) [NSMenu popUpContextMenu:menu withEvent:event forView:self];
  return;
 }
 [NSMenu popUpContextMenu:[self.owner tabMenuForTab:hit] withEvent:event forView:self];
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
 TabId hit=[self tabIdAtPoint:point];
 if(!hit) return [self.owner tabStripMenu];
 return [self.owner tabMenuForTab:hit];
}
- (void)mouseEntered:(NSEvent*)event { [self.owner tabClusterHover:YES]; [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent*)event { [self.owner tabClusterHover:NO]; }
- (void)mouseMoved:(NSEvent*)event {
 [self.owner hoverTab:[self tabIdAtPoint:[self convertPoint:event.locationInWindow fromView:nil]]];
}
- (void)otherMouseDown:(NSEvent*)event {
 if(event.buttonNumber==2) {
  NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
  TabId hit=[self tabIdAtPoint:point];
  if(hit) [self.owner beginClose:hit reason:slate::CloseReason::Remove];
 }
}
@end
typedef NS_ENUM(NSInteger, SlateRowPillStyle) {
 SlateRowPillNone,
 SlateRowPillSingleTab, // Selected tab outside group
 SlateRowPillGroupCollapsed,
 SlateRowPillGroupTop,
 SlateRowPillGroupMiddle,
 SlateRowPillGroupBottom
};

@interface SlateTabBubble : NSView
@property(weak) SlateDelegate* owner;
@property TabId tabId;
@property BOOL selectedTab;
@property BOOL loading;
@property BOOL asleep;
@property(strong) NSImage* mark;
@property(strong) CALayer* iconLayer;
@end
@implementation SlateTabBubble
- (instancetype)initWithFrame:(NSRect)frame {
 if(self=[super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
  self.iconLayer = [CALayer layer];
  self.iconLayer.contentsGravity = kCAGravityResizeAspect;
  [self.layer addSublayer:self.iconLayer];
 }
 return self;
}
- (BOOL)isFlipped { return NO; }
- (BOOL)wantsUpdateLayer { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)mouseDown:(NSEvent*)event {
 [self.superview mouseDown:event];
}
- (void)updateLayer {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];

 // The row cell owns the visible mark size and centers this view in the rail.
 self.iconLayer.frame = self.bounds;

 if(self.mark) {
  id contents = [self.mark layerContentsForContentsScale:self.window.backingScaleFactor ?: 2.0];
  if(self.mark.isTemplate) {
   CALayer* mask=self.iconLayer.mask ?: [CALayer layer];
   mask.frame=self.iconLayer.bounds;
   mask.contentsGravity=kCAGravityResizeAspect;
   mask.contents=contents;
   self.iconLayer.mask=mask;
   self.iconLayer.contents=nil;
   self.iconLayer.backgroundColor=(self.selectedTab ? NSColor.labelColor : NSColor.secondaryLabelColor).CGColor;
  } else {
   self.iconLayer.mask=nil;
   self.iconLayer.backgroundColor=nil;
   self.iconLayer.contents=contents;
  }
  self.iconLayer.opacity = self.asleep ? 0.42 : (self.loading ? 0.60 : 1.0);
 } else {
  self.iconLayer.mask=nil;
  self.iconLayer.backgroundColor=nil;
  self.iconLayer.contents = nil;
 }

 [CATransaction commit];
}
@end

@interface SlateTabActionButton : NSButton
@property BOOL circularBg;
@property BOOL hovered;
@property(strong) NSTrackingArea* trackingArea;
@end

@implementation SlateTabActionButton
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.bordered = NO;
  self.bezelStyle = NSBezelStyleRegularSquare;
  self.title = @"";
  self.imagePosition = NSImageOnly;
  self.imageScaling = NSImageScaleProportionallyDown;
  self.refusesFirstResponder = YES;
  self.wantsLayer = YES;
  self.layer.cornerRadius = round(frame.size.width / 2.0);
  if(@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveCircular;
 }
 return self;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered = YES;
 [self updateLayer];
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered = NO;
 [self updateLayer];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 if(self.hovered || self.circularBg) {
  self.layer.backgroundColor = [[NSColor.labelColor colorWithAlphaComponent:0.07] CGColor];
 } else {
  self.layer.backgroundColor = NSColor.clearColor.CGColor;
 }
 [CATransaction commit];
}
@end

@interface SlateSideRowCell : NSView
@property(weak) SlateDelegate* owner;
@property TabId tabId;
@property(strong) SlateTabBubble* bubble;
@property(strong) NSTextField* label;
@property(strong) SlateTabActionButton* closeButton;
@property(strong) SlateTabActionButton* speakerButton;
@property(strong) NSImageView* pipBadge;
@property BOOL hovering;
@property BOOL isLoading;
@property BOOL inGroup;
@property(strong) NSTrackingArea* trackingArea;
- (void)configureWithTab:(const slate::Tab&)tab isRail:(BOOL)rail;
- (void)updateLayoutForHover;
@end

@implementation SlateSideRowCell
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.bubble = [[SlateTabBubble alloc] initWithFrame:NSZeroRect];
  [self addSubview:self.bubble];

  self.label = [NSTextField labelWithString:@""];
  self.label.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
  self.label.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:self.label];

  self.speakerButton = [[SlateTabActionButton alloc] initWithFrame:NSMakeRect(0, 0, 15, 15)];
  self.speakerButton.target = self;
  self.speakerButton.action = @selector(speakerClicked:);
  self.speakerButton.hidden = YES;
  [self addSubview:self.speakerButton];

  self.closeButton = [[SlateTabActionButton alloc] initWithFrame:NSMakeRect(0, 0, 15, 15)];
  self.closeButton.image = SlateCachedSymbol(@"xmark", @"Close Tab", 8, NSFontWeightSemibold);
  self.closeButton.target = self;
  self.closeButton.action = @selector(closeClicked:);
  self.closeButton.toolTip = @"Close Tab (⌘W)";
  self.closeButton.hidden = YES;
  [self addSubview:self.closeButton];

  self.pipBadge = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 15, 15)];
  self.pipBadge.image = SlateCachedSymbol(@"pip.fill", @"Picture in Picture", 9, NSFontWeightSemibold);
  self.pipBadge.contentTintColor = [NSColor systemBlueColor];
  self.pipBadge.toolTip = @"Picture in Picture active";
  self.pipBadge.hidden = YES;
  [self addSubview:self.pipBadge];
 }
 return self;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (NSView*)hitTest:(NSPoint)point {
 if(self.hidden) return nil;
 NSPoint local=[self convertPoint:point fromView:self.superview];
 if(!NSPointInRect(local,self.bounds)) return nil;
 for(NSButton* button in @[self.closeButton,self.speakerButton]) {
  if(button.hidden) continue;
  NSPoint buttonPoint=[button convertPoint:point fromView:self.superview];
  if(NSPointInRect(buttonPoint,button.bounds)) return button;
 }
 // Route favicon and title drags through the row's drag-aware mouse handler.
 return self;
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovering = YES;
 [self updateLayoutForHover];
}
- (void)mouseExited:(NSEvent*)event {
 self.hovering = NO;
 [self updateLayoutForHover];
}
- (void)mouseDown:(NSEvent*)event {
 if(self.owner && self.tabId && self.superview)
  [self.superview mouseDown:event];
}
- (void)otherMouseDown:(NSEvent*)event {
 if(event.buttonNumber == 2 && self.owner && self.tabId) {
  [self.owner closeTabWithId:self.tabId];
 } else {
  [super otherMouseDown:event];
 }
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 if(self.owner && self.tabId) {
  return [self.owner tabMenuForTab:self.tabId];
 }
 return [super menuForEvent:event];
}
- (void)closeClicked:(id)sender {
 if(self.owner && self.tabId) {
  if (([NSApp currentEvent].modifierFlags & NSEventModifierFlagOption) != 0) {
   [self.owner unloadTabWithId:self.tabId];
  } else {
   [self.owner closeTabWithId:self.tabId];
  }
 }
}
- (void)speakerClicked:(id)sender {
 if(self.owner && self.tabId) {
  [self.owner toggleTabMute:self.tabId];
 }
}
- (void)configureWithTab:(const slate::Tab&)tab isRail:(BOOL)rail {
 self.tabId = tab.id;
 self.inGroup = !tab.group_id.empty() && !tab.pinned;
 self.bubble.owner = self.owner;
 self.bubble.tabId = tab.id;
 self.bubble.selectedTab = tab.selected;
 auto loadIt = runtimes.find(tab.id);
 self.isLoading = (loadIt != runtimes.end() && loadIt->second.loading);
 self.bubble.loading = self.isLoading;
 const BOOL isAsleep = !model.live(tab.id) && !tab.selected && tab.url != "about:blank";
 self.bubble.asleep = isAsleep;
 self.bubble.mark = [self.owner iconForTab:tab];

 NSString* title = TabSidebarTitle(tab);
 self.label.stringValue = title;
 self.label.alphaValue = isAsleep ? 0.60 : 1.0; // Ardia SLEEPING_TITLE_OPACITY
 self.toolTip = title;

 const BOOL isMuted = [self.owner tabIsMuted:tab.id];
 const BOOL isAudible = [self.owner tabIsAudible:tab.id];
 if(isMuted) {
  self.speakerButton.image = SlateCachedSymbol(@"speaker.slash.fill", @"Unmute Tab", 9, NSFontWeightRegular);
  self.speakerButton.toolTip = @"Unmute Tab";
 } else if(isAudible) {
  self.speakerButton.image = SlateCachedSymbol(@"speaker.wave.2.fill", @"Mute Tab", 9, NSFontWeightRegular);
  self.speakerButton.toolTip = @"Mute Tab";
 }
 self.speakerButton.contentTintColor = self.owner.accentMuted ?: NSColor.secondaryLabelColor;
 self.pipBadge.hidden = !tab.pip_active;
 [self.bubble setNeedsDisplay:YES];
 [self updateLayoutForHover];
}
- (void)layout {
 [super layout];
 [self updateLayoutForHover];
}
- (void)updateLayoutForHover {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || NSWidth(self.bounds) <= 100;
 if(rail) {
  const CGFloat markSize=RailMarkForWidth(NSWidth(self.bounds));
  self.bubble.frame = NSMakeRect(round((NSWidth(self.bounds)-markSize)/2.0),
    round((NSHeight(self.bounds)-markSize)/2.0), markSize, markSize);
  self.label.hidden = YES;
  self.closeButton.hidden = YES;
  self.speakerButton.hidden = YES;
  self.pipBadge.hidden = YES;
  [CATransaction commit];
  return;
 }

 const CGFloat width = NSWidth(self.bounds);
 const CGFloat fullH = NSHeight(self.bounds) > 0 ? NSHeight(self.bounds) : kArdiaRowPitch;
 const BOOL isLastInGroup = self.inGroup && (fullH > kArdiaRowPitch + 1.0);
 const CGFloat rowH = isLastInGroup ? (fullH - 4.0) : fullH;
 const CGFloat indent = self.inGroup ? 20.0 : 9.0;
 const CGFloat iconSide = 16.0;

 self.label.hidden = NO;
 self.bubble.frame = NSMakeRect(indent, round((rowH - iconSide) / 2.0), iconSide, iconSide);

 const BOOL isAudible = [self.owner tabIsAudible:self.tabId];
 const BOOL isMuted = [self.owner tabIsMuted:self.tabId];
 const BOOL hasAudio = isAudible || isMuted;
 const auto* tab = model.find(self.tabId);
 const BOOL live = tab && tab->selected;
 const BOOL isPip = tab && tab->pip_active;

 CGFloat rightOffset = width - (self.inGroup ? 24.0 : 22.0);
 if(self.hovering) {
  self.closeButton.hidden = NO;
  self.closeButton.frame = NSMakeRect(rightOffset, round((rowH - 16.0) / 2.0), 16.0, 16.0);
  rightOffset -= 21.0;
 } else {
  self.closeButton.hidden = YES;
 }

 if(hasAudio) {
  self.speakerButton.hidden = NO;
  self.speakerButton.frame = NSMakeRect(rightOffset, round((rowH - 16.0) / 2.0), 16.0, 16.0);
  rightOffset -= 20.0;
 } else {
  self.speakerButton.hidden = YES;
 }

 if(isPip) {
  self.pipBadge.hidden = NO;
  self.pipBadge.frame = NSMakeRect(rightOffset, round((rowH - 16.0) / 2.0), 16.0, 16.0);
  rightOffset -= 19.0;
 } else {
  self.pipBadge.hidden = YES;
 }

 CGFloat trailingLimit = rightOffset + (self.hovering || hasAudio || isPip ? 0.0 : 14.0);
 const CGFloat labelX = indent + iconSide + 8.0;
 self.label.frame = NSMakeRect(labelX, round((rowH - 16.0) / 2.0), MAX(0, trailingLimit - labelX), 16.0);

 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 if(live) {
  self.label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
  self.label.textColor = ink;
 } else if(self.hovering) {
  self.label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
  self.label.textColor = [ink colorWithAlphaComponent:0.90];
 } else {
  self.label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
  self.label.textColor = [ink colorWithAlphaComponent:0.78];
 }
 [CATransaction commit];
}
@end

@class SlateGroupHeader;
@interface SlateCapsuleRow : NSTableRowView
@property(weak) SlateDelegate* owner;
@property TabId tabId;
@property(strong) NSString* groupId;
@property(copy) NSString* containerGroupId;
@property NSInteger groupPos; // 0=none, 1=expanded header, 2=middle member, 3=last member, 4=collapsed/solo header
@property BOOL isNewTabRow;
@property BOOL hovered;
@property BOOL hoverTransitioning;
@property(strong) NSTrackingArea* trackingArea;
@property(strong) CALayer* groupLayer;
@property(strong) CALayer* groupBorderLeft;
@property(strong) CALayer* groupBorderRight;
@property(strong) CALayer* groupBorderTop;
@property(strong) CALayer* groupBorderBottom;
@property(strong) CALayer* pillLayer;
@end

@implementation SlateCapsuleRow
- (instancetype)initWithFrame:(NSRect)frame {
 if(self=[super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.clipsToBounds = YES;
  self.layer.masksToBounds = YES;
  self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
  self.groupLayer = [CALayer layer];
  self.groupLayer.masksToBounds = YES;
  [self.layer addSublayer:self.groupLayer];
  self.pillLayer = [CALayer layer];
  [self.layer addSublayer:self.pillLayer];
 }
 return self;
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered = YES;
 self.hoverTransitioning = YES;
 if(self.owner && self.containerGroupId.length) [self.owner updateSidebarGroupHover:self.containerGroupId];
 [self updateLayer];
 self.hoverTransitioning = NO;
 for(NSView* sub in self.subviews) {
  if([sub isKindOfClass:SlateSideRowCell.class]) {
   [(SlateSideRowCell*)sub setHovering:YES];
   [(SlateSideRowCell*)sub updateLayoutForHover];
  } else if([sub respondsToSelector:@selector(setHeaderHovering:)]) {
   [(id)sub performSelector:@selector(setHeaderHovering:) withObject:@YES];
  }
 }
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered = NO;
 self.hoverTransitioning = YES;
 if(self.owner && self.containerGroupId.length && [self.owner.hoveredGroupId isEqualToString:self.containerGroupId]) {
  [self.owner updateSidebarGroupHover:nil];
 }
 [self updateLayer];
 self.hoverTransitioning = NO;
 for(NSView* sub in self.subviews) {
  if([sub isKindOfClass:SlateSideRowCell.class]) {
   [(SlateSideRowCell*)sub setHovering:NO];
   [(SlateSideRowCell*)sub updateLayoutForHover];
  } else if([sub respondsToSelector:@selector(setHeaderHovering:)]) {
   [(id)sub performSelector:@selector(setHeaderHovering:) withObject:@NO];
  }
 }
}
- (void)updatePillGeometry {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 const NSRect b = self.bounds;
 const CGFloat bW = NSWidth(b);
 const CGFloat bH = NSHeight(b);
 const BOOL inGroupBox = (self.groupPos > 0);
 if(inGroupBox) {
  const CGFloat radius = 11.0;
  const CGFloat bleed = 14.0;
  const CGFloat edgePad = 2.0;
  NSRect gRect = NSZeroRect;
  if(self.groupPos == 4) {
   gRect = NSMakeRect(0, edgePad, bW, MAX(0, bH - edgePad * 2.0));
   self.groupLayer.cornerRadius = radius;
   self.groupLayer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  } else if(self.groupPos == 1) {
   gRect = NSMakeRect(0, edgePad, bW, MAX(0, bH - edgePad + bleed));
   self.groupLayer.cornerRadius = radius;
   self.groupLayer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  } else if(self.groupPos == 3) {
   gRect = NSMakeRect(0, -bleed, bW, MAX(0, bH - edgePad + bleed));
   self.groupLayer.cornerRadius = radius;
   self.groupLayer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  } else {
   gRect = NSMakeRect(0, -bleed, bW, bH + bleed * 2.0);
   self.groupLayer.cornerRadius = 0;
   self.groupLayer.maskedCorners = 0;
  }
  self.groupLayer.hidden = NO;
  self.groupLayer.frame = gRect;
  self.groupLayer.borderWidth = 0.75;
  if(@available(macOS 11.0, *)) self.groupLayer.cornerCurve = kCACornerCurveContinuous;
 } else {
  self.groupLayer.hidden = YES;
 }

 if(self.isNewTabRow) {
  self.pillLayer.frame = NSZeroRect;
 } else if(self.groupId) {
  self.pillLayer.frame = NSInsetRect(b, 3.0, 3.0);
 } else {
  const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || bW <= 100.0;
  const CGFloat pad = kArdiaRowGap * 0.5;
  const CGFloat xInset = (self.groupPos == 2 || self.groupPos == 3) ? 4.0 : 0.0;
  const CGFloat botExtra = (self.groupPos == 3) ? 4.0 : 0.0;
  const NSInteger splitPos = self.owner ? [self.owner splitGroupPositionForTab:self.tabId] : 0;
  if(rail && splitPos == 0) {
   const CGFloat side = MIN(kRailBubble, MIN(bW, bH - 4.0));
   self.pillLayer.frame = NSMakeRect(round((bW - side) * 0.5), round((bH - side) * 0.5), side, side);
  } else if(splitPos == 1) {
   self.pillLayer.frame = NSMakeRect(xInset, pad, MAX(0, bW - 2 * xInset), MAX(0, bH - pad));
  } else if(splitPos == 2) {
   self.pillLayer.frame = NSMakeRect(xInset, 0, MAX(0, bW - 2 * xInset), bH);
  } else if(splitPos == 3) {
   self.pillLayer.frame = NSMakeRect(xInset, 0, MAX(0, bW - 2 * xInset), MAX(0, bH - pad - botExtra));
  } else {
   self.pillLayer.frame = NSMakeRect(xInset, pad, MAX(0, bW - 2 * xInset), MAX(0, bH - 2 * pad - botExtra));
  }
 }
 [CATransaction commit];
}
- (void)drawSelectionInRect:(NSRect)dirtyRect {}
- (void)drawBackgroundInRect:(NSRect)dirtyRect {}
- (void)layout {
 [super layout];
 [self updatePillGeometry];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
 [self updatePillGeometry];
 [CATransaction begin];
 const BOOL animateHover = self.hoverTransitioning && !ArdiaReduceMotion();
 [CATransaction setDisableActions:!animateHover];
 if(animateHover) {
  [CATransaction setAnimationDuration:self.hovered ? kArdiaHoverInDuration : kArdiaHoverOutDuration];
  [CATransaction setAnimationTimingFunction:ArdiaCurveHoverFade()];
 }

 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 const BOOL dark = self.owner ? [self.owner isDarkAppearance] : YES;

 if(self.groupPos > 0) {
  const BOOL groupHot = self.hovered || (self.owner && self.containerGroupId.length && [self.owner.hoveredGroupId isEqualToString:self.containerGroupId]);
  const BOOL dropHot = self.owner && self.containerGroupId.length && [self.owner.dropHighlightGroupId isEqualToString:self.containerGroupId];
  const BOOL expanded = (self.groupPos == 1 || self.groupPos == 2 || self.groupPos == 3);
  const std::string colorId = (self.owner && self.containerGroupId.length) ? [self.owner groupColorIdForGroup:self.containerGroupId] : std::string();
  NSColor* tint = SlateGroupTintColor(colorId);
  const BOOL explicitNone = (colorId == "none");
  NSColor* baseColor = tint ?: ink;
  CGFloat fillAlpha = 0.0;
  CGFloat strokeAlpha = 0.0;
  if(dropHot) {
   fillAlpha = tint ? (dark ? 0.24 : 0.18) : (dark ? 0.14 : 0.09);
   strokeAlpha = tint ? 0.58 : 0.34;
  } else if(tint) {
   // Colored groups keep a soft tinted container box at rest (expanded or collapsed).
   fillAlpha = dark ? (groupHot ? 0.19 : (expanded ? 0.14 : 0.12)) : (groupHot ? 0.15 : (expanded ? 0.11 : 0.095));
   strokeAlpha = dark ? (groupHot ? 0.42 : 0.28) : (groupHot ? 0.34 : 0.22);
  } else if(explicitNone) {
   if(groupHot) {
    fillAlpha = dark ? 0.07 : 0.045;
    strokeAlpha = 0.11;
   }
  } else if(expanded) {
   fillAlpha = dark ? (groupHot ? 0.095 : 0.065) : (groupHot ? 0.065 : 0.042);
   strokeAlpha = groupHot ? 0.14 : 0.095;
  } else if(groupHot) {
   fillAlpha = dark ? 0.08 : 0.055;
   strokeAlpha = 0.11;
  }
  CGColorRef strokeCG = strokeAlpha > 0 ? [baseColor colorWithAlphaComponent:strokeAlpha].CGColor : NSColor.clearColor.CGColor;
  self.groupLayer.backgroundColor = fillAlpha > 0 ? [baseColor colorWithAlphaComponent:fillAlpha].CGColor : NSColor.clearColor.CGColor;
  self.groupLayer.borderColor = strokeCG;
 }

 if(self.isNewTabRow) {
  self.pillLayer.backgroundColor = NSColor.clearColor.CGColor;
  self.pillLayer.cornerRadius = 0;
  [CATransaction commit];
  return;
 }

 if(self.groupId) {
  const BOOL dropHot = self.owner && [self.owner.dropHighlightGroupId isEqualToString:self.groupId];
  const std::string colorId = self.owner ? [self.owner groupColorIdForGroup:self.groupId] : std::string();
  NSColor* tint = SlateGroupTintColor(colorId);
  if(dropHot) {
   self.pillLayer.backgroundColor = [[(tint ?: ink) colorWithAlphaComponent:dark ? 0.16 : 0.12] CGColor];
   self.pillLayer.cornerRadius = MAX(0, kArdiaGroupRadius - kArdiaGroupInset);
   if(@available(macOS 11.0, *)) self.pillLayer.cornerCurve = kCACornerCurveContinuous;
  } else if(self.hovered) {
   self.pillLayer.backgroundColor = [[(tint ?: ink) colorWithAlphaComponent:dark ? 0.10 : 0.07] CGColor];
   self.pillLayer.cornerRadius = MAX(0, kArdiaGroupRadius - kArdiaGroupInset);
   if(@available(macOS 11.0, *)) self.pillLayer.cornerCurve = kCACornerCurveContinuous;
  } else {
   self.pillLayer.backgroundColor = NSColor.clearColor.CGColor;
   self.pillLayer.cornerRadius = 0;
  }
  [CATransaction commit];
  return;
 }

 const NSInteger splitPos = self.owner ? [self.owner splitGroupPositionForTab:self.tabId] : 0;
 const BOOL inActiveSplit = self.owner && [self.owner tabInVisibleSplit:self.tabId];
 if(@available(macOS 11.0, *)) self.pillLayer.cornerCurve = kCACornerCurveContinuous;

 if(splitPos > 0) {
  // Stacked vertical card for Split View panes
  NSColor* accentOuter = SplitAccentBorderColor(self.owner.accentId, self.owner.accentHex, dark);
  if(splitPos == 1) {
   self.pillLayer.cornerRadius = kArdiaRowRadius;
   self.pillLayer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  } else if(splitPos == 3) {
   self.pillLayer.cornerRadius = kArdiaRowRadius;
   self.pillLayer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  } else {
   self.pillLayer.cornerRadius = 0;
   self.pillLayer.maskedCorners = 0;
  }
  self.pillLayer.borderWidth = inActiveSplit ? 1.25 : 0.75;
  self.pillLayer.borderColor = inActiveSplit
   ? [accentOuter colorWithAlphaComponent:0.85].CGColor
   : [ink colorWithAlphaComponent:0.18].CGColor;
  if(self.selected) {
   self.pillLayer.backgroundColor = [accentOuter colorWithAlphaComponent:dark ? 0.24 : 0.16].CGColor;
  } else if(inActiveSplit) {
   self.pillLayer.backgroundColor = [ink colorWithAlphaComponent:self.hovered ? 0.14 : 0.08].CGColor;
  } else if(self.hovered) {
   self.pillLayer.backgroundColor = [ink colorWithAlphaComponent:0.10].CGColor;
  } else {
   self.pillLayer.backgroundColor = [ink colorWithAlphaComponent:0.04].CGColor;
  }
 } else {
  const CGFloat innerRadius = (self.groupPos == 2 || self.groupPos == 3) ? MAX(7.0, kArdiaGroupRadius - kArdiaGroupInset) : kArdiaRowRadius;
  self.pillLayer.cornerRadius = innerRadius;
  self.pillLayer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  if(self.selected) {
   self.pillLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.15 : 0.12] CGColor];
   self.pillLayer.borderWidth = 0.5;
   self.pillLayer.borderColor = [[ink colorWithAlphaComponent:dark ? 0.14 : 0.10] CGColor];
  } else if(self.hovered) {
   self.pillLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.075 : 0.06] CGColor];
   self.pillLayer.borderWidth = 0;
   self.pillLayer.borderColor = nil;
  } else {
   self.pillLayer.backgroundColor = NSColor.clearColor.CGColor;
   self.pillLayer.borderWidth = 0;
   self.pillLayer.borderColor = nil;
  }
 }
 if(self.owner && self.tabId && self.owner.dropHighlightTabId == self.tabId) {
  self.pillLayer.cornerRadius = (self.groupPos == 2 || self.groupPos == 3) ? MAX(7.0, kArdiaGroupRadius - kArdiaGroupInset) : kArdiaRowRadius;
  self.pillLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.16 : 0.11] CGColor];
  self.pillLayer.borderWidth = 1.25;
  self.pillLayer.borderColor = [[ink colorWithAlphaComponent:dark ? 0.45 : 0.32] CGColor];
 }

 [CATransaction commit];
}
- (void)mouseDown:(NSEvent*)event {
 if(self.owner && self.groupId && !self.tabId) {
  if([self.owner.renamingGroupId isEqualToString:self.groupId]) {
   [super mouseDown:event];
   return;
  }
  if(event.clickCount >= 2) {
   const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
   if([self.owner.lastGroupToggleId isEqualToString:self.groupId] && (now - self.owner.lastGroupToggleTime) < 0.45) {
    // Undo the click-1 collapse silently without fold motion before entering inline rename.
    self.owner.lastGroupToggleId = nil;
    self.owner.suppressNextListMotion = YES;
    [self.owner toggleGroupCollapsed:self.groupId];
    self.owner.suppressNextListMotion = NO;
   }
   [self.owner beginInlineRenameForGroup:self.groupId];
   return;
  }
  self.owner.groupDragStarted = NO;
  [super mouseDown:event];
  if(!self.owner.groupDragStarted && ![self.owner.renamingGroupId isEqualToString:self.groupId]) {
   ArdiaAnimatePressScale(self.layer, 0.975, YES);
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    ArdiaAnimatePressScale(self.layer, 1.0, NO);
   });
   self.owner.lastGroupToggleId = self.groupId;
   self.owner.lastGroupToggleTime = [NSDate timeIntervalSinceReferenceDate];
   [self.owner toggleGroupCollapsed:self.groupId];
  }
  return;
 }
 [super mouseDown:event];
}
@end

@interface SlatePinSquare : NSView
@property(weak) SlateDelegate* owner;
@property TabId tabId;
@property BOOL live;
@property BOOL hovered;
@property BOOL pressed;
@property BOOL asleep;
@property BOOL audible;
@property BOOL muted;
@property BOOL pipActive;
@property(strong) NSImage* mark;
@property(strong) NSTrackingArea* trackingArea;
@property(strong) CALayer* bgLayer;
@property(strong) CALayer* rimLayer;
@property(strong) CALayer* iconLayer;
@property(strong) NSImageView* statusBadge;
@property NSPoint startLocation;
@property BOOL dragStarted;
- (void)updateStyle;
- (void)updateStyleAnimated:(BOOL)animated;
@end

@interface SlatePinnedGrid : NSView
@property(weak) SlateDelegate* owner;
@property(strong) NSMutableArray<SlatePinSquare*>* squares;
@property(strong) NSLayoutConstraint* heightConstraint;
@property std::vector<TabId> pinnedIds;
- (void)rebuildWithTabs:(const std::vector<slate::Tab>&)tabs selectedId:(TabId)selectedId;
- (void)updateLayoutForWidth:(CGFloat)width;
- (void)handleDragFromSquare:(SlatePinSquare*)square atPoint:(NSPoint)pt;
- (void)finishDrag;
@end

static inline void ArdiaPinGridMetrics(int count, CGFloat sidebarW, BOOL rail, int& outCols, CGFloat& outTileW, CGFloat& outTileH, CGFloat& outGap) {
 outGap = kArdiaPinnedGap;
 if(rail) {
  outCols = 1;
  outTileW = kRailBubble;
  outTileH = kRailBubble;
  return;
 }
 const CGFloat innerW = MAX(40.0, sidebarW - 20.0);
 const int fit = std::max(1, (int)floor((innerW + outGap) / (kArdiaPinnedMinTile + outGap)));
 const int maxCols = std::min(kArdiaPinnedBalancedMaxCols, fit);
 const int rows = std::max(1, (std::max(1, count) + maxCols - 1) / maxCols);
 outCols = std::max(1, (std::max(1, count) + rows - 1) / rows);
 outTileW = std::max(28.0, floor(((innerW - outGap * (outCols - 1)) / (CGFloat)outCols) * 2.0) / 2.0);
 outTileH = kArdiaPinnedHeight;
}

@implementation SlatePinSquare
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.layer.masksToBounds = NO;
  self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
  self.bgLayer = [CALayer layer];
  self.rimLayer = [CALayer layer];
  self.iconLayer = [CALayer layer];
  self.iconLayer.contentsGravity = kCAGravityResizeAspect;
  [self.layer addSublayer:self.bgLayer];
  [self.layer addSublayer:self.rimLayer];
  [self.layer addSublayer:self.iconLayer];
  self.statusBadge = [[NSImageView alloc] initWithFrame:NSZeroRect];
  self.statusBadge.imageScaling = NSImageScaleProportionallyDown;
  self.statusBadge.hidden = YES;
  [self addSubview:self.statusBadge];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered = YES;
 [self updateStyleAnimated:YES];
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered = NO;
 [self updateStyleAnimated:YES];
}
- (void)mouseDown:(NSEvent*)event {
 self.dragStarted = NO;
 self.pressed = YES;
 self.startLocation = [self.superview convertPoint:event.locationInWindow fromView:nil];
 ArdiaAnimatePressScale(self.layer, 0.94, YES); // Ardia bouncePressMotion.tilePressScale
 [self updateStyleAnimated:YES];
 if(event.clickCount >= 2) {
  if(self.owner) {
   [self.owner.address selectText:nil];
   [self.owner.window makeFirstResponder:self.owner.address];
  }
  return;
 }
 if(self.owner) [self.owner activateTab:self.tabId];
}
- (void)mouseDragged:(NSEvent*)event {
 NSPoint pt = [self.superview convertPoint:event.locationInWindow fromView:nil];
 CGFloat dx = pt.x - self.startLocation.x;
 CGFloat dy = pt.y - self.startLocation.y;
 if(hypot(dx, dy) > 6.0) {
  self.dragStarted = YES;
  if([self.superview isKindOfClass:SlatePinnedGrid.class]) {
   [(SlatePinnedGrid*)self.superview handleDragFromSquare:self atPoint:pt];
  }
 }
}
- (void)mouseUp:(NSEvent*)event {
 self.pressed = NO;
 ArdiaAnimatePressScale(self.layer, 1.0, NO);
 [self updateStyleAnimated:YES];
 if(self.dragStarted) {
  self.dragStarted = NO;
  if([self.superview isKindOfClass:SlatePinnedGrid.class]) {
   [(SlatePinnedGrid*)self.superview finishDrag];
  }
 }
}
- (void)otherMouseDown:(NSEvent*)event {
 if(event.buttonNumber == 2 && self.owner && self.tabId) {
  [self.owner closeTabWithId:self.tabId];
 } else {
  [super otherMouseDown:event];
 }
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 if(self.owner && self.tabId) {
  return [self.owner tabMenuForTab:self.tabId];
 }
 return [super menuForEvent:event];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
 [self updateStyleAnimated:NO];
}
- (void)layout {
 [super layout];
 [self updateStyleAnimated:NO];
}
- (void)updateStyle {
 [self updateStyleAnimated:NO];
}
- (void)updateStyleAnimated:(BOOL)animated {
 const CGFloat width = NSWidth(self.bounds);
 const CGFloat height = NSHeight(self.bounds);
 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || width < 40.0;
 const CGFloat tileRadius = rail ? 9.0 : kArdiaPinnedRadius;

 // Geometry always updates without animation so resize/relayout never lags.
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 self.bgLayer.frame = self.bounds;
 self.bgLayer.cornerRadius = tileRadius;
 self.rimLayer.frame = NSInsetRect(self.bounds, 1.0, 1.0); // Ardia TILE_RIM = 1
 self.rimLayer.cornerRadius = MAX(0, tileRadius - 1.0);
 if(@available(macOS 11.0, *)) {
  self.bgLayer.cornerCurve = kCACornerCurveContinuous;
  self.rimLayer.cornerCurve = kCACornerCurveContinuous;
 }
 const CGFloat iconSize = rail ? RailMarkForWidth([self.owner sidebarLayoutWidth]) : 18.0;
 self.iconLayer.frame = NSMakeRect(round((width - iconSize) / 2.0), round((height - iconSize) / 2.0), iconSize, iconSize);
 if(self.pipActive || self.audible || self.muted) {
  // Ardia TILE_STATUS: inset x:5, y:4, box 14x12
  self.statusBadge.hidden = NO;
  self.statusBadge.frame = NSMakeRect(MAX(0, width - 14.0 - 4.0), 4.0, 14.0, 12.0);
  if(self.pipActive) {
   self.statusBadge.image = SlateCachedSymbol(@"pip.fill", @"Picture in Picture", 8.0, NSFontWeightSemibold);
   self.statusBadge.contentTintColor = [NSColor systemBlueColor];
  } else if(self.muted) {
   self.statusBadge.image = SlateCachedSymbol(@"speaker.slash.fill", @"Muted", 9.0, NSFontWeightSemibold);
   self.statusBadge.contentTintColor = [self.owner.accentInk ?: NSColor.labelColor colorWithAlphaComponent:0.55];
  } else {
   self.statusBadge.image = SlateCachedSymbol(@"speaker.wave.2.fill", @"Playing Audio", 9.5, NSFontWeightSemibold);
   self.statusBadge.contentTintColor = [self.owner.accentInk ?: NSColor.labelColor colorWithAlphaComponent:0.85];
  }
 } else {
  self.statusBadge.hidden = YES;
 }
 [CATransaction commit];

 // Color/glow transitions use Ardia hoverFade (50ms in / 200ms out)
 const BOOL runFade = animated && !ArdiaReduceMotion();
 [CATransaction begin];
 [CATransaction setDisableActions:!runFade];
 if(runFade) {
  [CATransaction setAnimationDuration:(self.hovered || self.pressed) ? kArdiaHoverInDuration : kArdiaHoverOutDuration];
  [CATransaction setAnimationTimingFunction:ArdiaCurveHoverFade()];
 }

 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 const BOOL dark = self.owner ? [self.owner isDarkAppearance] : YES;
 if(self.live) {
  // Ardia active tile: elevated fill + 1px rim + TILE_GLOW shadow (in Slate's theme colors)
  self.bgLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.19 : 0.14] CGColor];
  self.bgLayer.borderWidth = 1.0;
  self.bgLayer.borderColor = [[ink colorWithAlphaComponent:dark ? 0.22 : 0.16] CGColor];
  self.bgLayer.shadowColor = (dark ? NSColor.whiteColor : NSColor.blackColor).CGColor;
  self.bgLayer.shadowOpacity = dark ? 0.15f : 0.12f; // Ardia TILE_GLOW
  self.bgLayer.shadowRadius = 1.5;
  self.bgLayer.shadowOffset = CGSizeMake(0.0, 0.5);
  self.rimLayer.hidden = NO;
  self.rimLayer.borderWidth = 0.5;
  self.rimLayer.borderColor = [[ink colorWithAlphaComponent:dark ? 0.12 : 0.08] CGColor];
 } else {
  self.bgLayer.shadowOpacity = 0.0f;
  self.rimLayer.hidden = YES;
  if(self.pressed) {
   self.bgLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.14 : 0.11] CGColor];
   self.bgLayer.borderWidth = 0.5;
   self.bgLayer.borderColor = [[ink colorWithAlphaComponent:0.16] CGColor];
  } else if(self.hovered) {
   self.bgLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.105 : 0.08] CGColor];
   self.bgLayer.borderWidth = 0.5;
   self.bgLayer.borderColor = [[ink colorWithAlphaComponent:0.13] CGColor];
  } else {
   self.bgLayer.backgroundColor = [[ink colorWithAlphaComponent:dark ? 0.055 : 0.04] CGColor];
   self.bgLayer.borderWidth = 0.5;
   self.bgLayer.borderColor = [[ink colorWithAlphaComponent:dark ? 0.095 : 0.075] CGColor];
  }
 }

 if(self.mark) {
  id contents=[self.mark layerContentsForContentsScale:self.window.backingScaleFactor ?: 2.0];
  if(self.mark.isTemplate) {
   CALayer* mask=self.iconLayer.mask ?: [CALayer layer];
   mask.frame=self.iconLayer.bounds;
   mask.contentsGravity=kCAGravityResizeAspect;
   mask.contents=contents;
   self.iconLayer.mask=mask;
   self.iconLayer.contents=nil;
   self.iconLayer.backgroundColor=(self.live ? ink : [ink colorWithAlphaComponent:0.75]).CGColor;
  } else {
   self.iconLayer.mask=nil;
   self.iconLayer.backgroundColor=nil;
   self.iconLayer.contents=contents;
  }
  self.iconLayer.opacity = (self.asleep && !self.live) ? 0.45f : 1.0f; // Ardia ASLEEP_LETTER
 } else {
  self.iconLayer.mask=nil;
  self.iconLayer.backgroundColor=nil;
  self.iconLayer.contents = nil;
 }
 [CATransaction commit];
}
@end

@implementation SlatePinnedGrid
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.squares = [NSMutableArray array];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (void)rebuildWithTabs:(const std::vector<slate::Tab>&)tabs selectedId:(TabId)selectedId {
 std::unordered_map<TabId, NSRect> prevFrames;
 for(SlatePinSquare* sq in self.squares) {
  if(sq.tabId) prevFrames[sq.tabId] = sq.frame;
 }

 self.pinnedIds.clear();
 std::vector<slate::Tab> pinned;
 for(const auto& t : tabs) {
  if(t.pinned) {
   pinned.push_back(t);
   self.pinnedIds.push_back(t.id);
  }
 }

 if(pinned.empty()) {
  self.hidden = YES;
  self.heightConstraint.constant = 0;
  for(SlatePinSquare* sq in self.squares) [sq removeFromSuperview];
  [self.squares removeAllObjects];
  return;
 }

 self.hidden = NO;
 CGFloat sidebarW = NSWidth(self.bounds);
 if(sidebarW <= 0 && self.owner) sidebarW = [self.owner sidebarLayoutWidth];
 if(sidebarW <= 0) sidebarW = kSidebarOpenWidth;

 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || sidebarW < 100;
 const int count = (int)pinned.size();
 int cols = 1;
 CGFloat pinWidth = 34.0, pinHeight = 34.0, pinGap = kArdiaPinnedGap;
 ArdiaPinGridMetrics(count, sidebarW, rail, cols, pinWidth, pinHeight, pinGap);
 const int numRows = (count + cols - 1) / cols;
 const CGFloat totalH = numRows * pinHeight + std::max(0, numRows - 1) * pinGap + 12.0;
 self.heightConstraint.constant = totalH;

 while(self.squares.count > pinned.size()) {
  [self.squares.lastObject removeFromSuperview];
  [self.squares removeLastObject];
 }
 while(self.squares.count < pinned.size()) {
  SlatePinSquare* sq = [[SlatePinSquare alloc] initWithFrame:NSZeroRect];
  sq.owner = self.owner;
  [self addSubview:sq];
  [self.squares addObject:sq];
 }

 const BOOL canAnimate = !prevFrames.empty() && !ArdiaReduceMotion();
 for(size_t i = 0; i < pinned.size(); ++i) {
  const auto& tab = pinned[i];
  SlatePinSquare* sq = self.squares[i];
  sq.owner = self.owner;
  sq.tabId = tab.id;
  sq.live = (tab.id == selectedId);
  sq.asleep = !model.live(tab.id);
  sq.audible = self.owner && [self.owner tabIsAudible:tab.id];
  sq.muted = self.owner && [self.owner tabIsMuted:tab.id];
  sq.pipActive = tab.pip_active;
  sq.mark = [self.owner iconForTab:tab];
  sq.toolTip = TabSidebarTitle(tab);

  const int row = (int)i / cols;
  const int col = (int)i % cols;
  const CGFloat x = rail ? round((sidebarW - pinWidth) / 2.0) : (10.0 + col * (pinWidth + pinGap));
  const CGFloat y = row * (pinHeight + pinGap);
  const NSRect target = NSMakeRect(x, y, pinWidth, pinHeight);
  sq.frame = target;
  [sq updateStyleAnimated:NO];

  if(canAnimate) {
   auto it = prevFrames.find(tab.id);
   if(it != prevFrames.end()) {
    const CGFloat dx = NSMinX(it->second) - NSMinX(target);
    const CGFloat dy = NSMinY(it->second) - NSMinY(target);
    if(fabs(dx) > 0.5 || fabs(dy) > 0.5) {
     CABasicAnimation* slide = [CABasicAnimation animationWithKeyPath:@"transform"];
     slide.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(dx, dy, 0)];
     slide.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
     slide.duration = kArdiaListSlideDuration;
     slide.timingFunction = ArdiaCurveCssEase();
     [sq.layer addAnimation:slide forKey:@"ardiaPinSlotSlide"];
    }
   } else {
    CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.0;
    fade.toValue = @1.0;
    fade.duration = kArdiaListAppearDuration;
    fade.timingFunction = ArdiaCurveCssEaseOut();
    [sq.layer addAnimation:fade forKey:@"ardiaPinAppear"];
   }
  }
 }
}
- (void)updateLayoutForWidth:(CGFloat)width {
 if(self.squares.count == 0) return;
 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || width < 100;
 const int count = (int)self.squares.count;
 int cols = 1;
 CGFloat pinWidth = 34.0, pinHeight = 34.0, pinGap = kArdiaPinnedGap;
 ArdiaPinGridMetrics(count, width, rail, cols, pinWidth, pinHeight, pinGap);
 const int numRows = (count + cols - 1) / cols;
 const CGFloat totalH = numRows * pinHeight + std::max(0, numRows - 1) * pinGap + 12.0;
 self.heightConstraint.constant = totalH;

 for(size_t i = 0; i < self.squares.count; ++i) {
  SlatePinSquare* sq = self.squares[i];
  const int row = (int)i / cols;
  const int col = (int)i % cols;
  const CGFloat x = rail ? round((width - pinWidth) / 2.0) : (10.0 + col * (pinWidth + pinGap));
  const CGFloat y = row * (pinHeight + pinGap);
  sq.frame = NSMakeRect(x, y, pinWidth, pinHeight);
  [sq updateStyleAnimated:NO];
 }
}
- (void)handleDragFromSquare:(SlatePinSquare*)square atPoint:(NSPoint)pt {
 NSInteger fromIdx = [self.squares indexOfObject:square];
 if(fromIdx == NSNotFound) return;
 CGFloat sidebarW = NSWidth(self.bounds);
 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || sidebarW < 100;
 const int count = (int)self.squares.count;
 int cols = 1;
 CGFloat pinWidth = 34.0, pinHeight = 34.0, pinGap = kArdiaPinnedGap;
 ArdiaPinGridMetrics(count, sidebarW, rail, cols, pinWidth, pinHeight, pinGap);

 int col = rail ? 0 : (int)floor((pt.x - 10.0 + pinGap * 0.5) / (pinWidth + pinGap));
 int row = (int)floor((pt.y + pinGap * 0.5) / (pinHeight + pinGap));
 if(col < 0) col = 0; if(col >= cols) col = cols - 1;
 if(row < 0) row = 0;
 int toIdx = row * cols + col;
 if(toIdx >= count) toIdx = count - 1;
 if(toIdx >= 0 && toIdx < count && toIdx != fromIdx) {
  std::vector<TabId> order;
  for(const auto& t : model.tabs()) order.push_back(t.id);
  TabId moveId = square.tabId;
  auto it = std::find(order.begin(), order.end(), moveId);
  if(it != order.end()) {
   order.erase(it);
   size_t pinnedSeen = 0;
   size_t insertAt = 0;
   for(size_t i = 0; i < order.size(); ++i) {
    const auto* t = model.find(order[i]);
    if(t && t->pinned) {
     if(pinnedSeen == (size_t)toIdx) { insertAt = i; break; }
     pinnedSeen++;
     insertAt = i + 1;
    }
   }
   order.insert(order.begin() + insertAt, moveId);
   model.reorder_tabs(order);
   [self.owner refresh];
   [self.owner scheduleSave];
  }
 }
}
- (void)finishDrag {
 [self.owner scheduleSave];
}
@end

@interface SlateDoorButton : NSButton
@property(weak) SlateDelegate* owner;
@property BOOL on;
@property BOOL hovered;
@property(strong) NSTrackingArea* trackingArea;
@property(copy, nonatomic) NSString* symbolName;
- (void)updateStyle;
@end

@implementation SlateDoorButton
- (instancetype)initWithSymbol:(NSString*)symbol help:(NSString*)help target:(id)target action:(SEL)action {
 if(self = [super initWithFrame:NSMakeRect(0, 0, 26, 26)]) {
  self.symbolName = symbol;
  self.target = target;
  self.action = action;
  self.toolTip = help;
  self.bordered = NO;
  self.bezelStyle = NSBezelStyleRegularSquare;
  self.refusesFirstResponder = YES;
  self.wantsLayer = YES;
  self.layer.cornerRadius = 8.0;
  if(@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
  self.image = SlateCachedSymbol(symbol, help, 11, NSFontWeightMedium);
  self.imagePosition = NSImageOnly;
  self.imageScaling = NSImageScaleProportionallyDown;
 }
 return self;
}
- (void)setSymbolName:(NSString*)symbolName {
 if([_symbolName isEqualToString:symbolName]) return;
 _symbolName = [symbolName copy];
 self.image = SlateCachedSymbol(_symbolName, self.toolTip, 11, NSFontWeightMedium);
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered = YES;
 [self updateStyle];
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered = NO;
 [self updateStyle];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
 [self updateStyle];
}
- (void)updateStyle {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 if(self.on) {
  self.contentTintColor = ink;
  self.layer.backgroundColor = [[ink colorWithAlphaComponent:0.14] CGColor];
 } else if(self.hovered) {
  self.contentTintColor = [ink colorWithAlphaComponent:0.70];
  self.layer.backgroundColor = [[ink colorWithAlphaComponent:0.07] CGColor];
 } else {
  self.contentTintColor = [ink colorWithAlphaComponent:0.55];
  self.layer.backgroundColor = NSColor.clearColor.CGColor;
 }
 [CATransaction commit];
}
@end

@interface SlateSpaceDotButton : NSView <NSDraggingDestination>
@property(weak) SlateDelegate* owner;
@property(copy) NSString* spaceId;
@property(copy) NSString* symbolName;
@property(copy) NSString* spaceName;
@property(strong) NSColor* accentColor;
@property BOOL selectedSpace;
@property BOOL useDotMode;
@property BOOL hovered;
@property BOOL dropTargeted;
@property(strong) NSTrackingArea* trackingArea;
@property(strong) CALayer* plateLayer;
@property(strong) CALayer* dotLayer;
@property(strong) NSImageView* iconView;
@property NSPoint dragOrigin;
@property BOOL draggingSpace;
- (void)updateStyleAnimated:(BOOL)animated;
@end

@implementation SlateSpaceDotButton
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.layer.masksToBounds = NO;
  self.plateLayer = [CALayer layer];
  self.dotLayer = [CALayer layer];
  [self.layer addSublayer:self.plateLayer];
  [self.layer addSublayer:self.dotLayer];
  self.iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
  self.iconView.imageScaling = NSImageScaleProportionallyDown;
  self.iconView.wantsLayer = YES;
  [self addSubview:self.iconView];
  [self registerForDraggedTypes:@[@"slate.tab.id", @"slate.tab.drag"]];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered = YES;
 [self updateStyleAnimated:YES];
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered = NO;
 [self updateStyleAnimated:YES];
}
- (void)mouseDown:(NSEvent*)event {
 self.dragOrigin = [self.superview convertPoint:event.locationInWindow fromView:nil];
 self.draggingSpace = NO;
 ArdiaAnimatePressScale(self.layer, 0.96, YES);
}
- (void)mouseDragged:(NSEvent*)event {
 if(!self.owner || !self.spaceId.length || self.owner.spacesManager.spaces.count < 2) return;
 NSPoint pt = [self.superview convertPoint:event.locationInWindow fromView:nil];
 if(!self.draggingSpace && fabs(pt.x - self.dragOrigin.x) >= 8.0) {
  self.draggingSpace = YES;
 }
 if(!self.draggingSpace) return;
 NSInteger curIdx = [self.owner.spacesManager indexOfSpace:self.spaceId];
 if(curIdx == NSNotFound) return;
 NSMutableArray<SlateSpaceDotButton*>* dots = [NSMutableArray array];
 for(NSView* v in self.superview.subviews) {
  if([v isKindOfClass:SlateSpaceDotButton.class] && !v.hidden) [dots addObject:(SlateSpaceDotButton*)v];
 }
 [dots sortUsingComparator:^NSComparisonResult(SlateSpaceDotButton* a, SlateSpaceDotButton* b) {
  const CGFloat ax = NSMinX(a.frame), bx = NSMinX(b.frame);
  return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
 }];
 if(dots.count < 2) return;
 NSInteger targetIdx = curIdx;
 for(NSUInteger i = 0; i < dots.count; ++i) {
  SlateSpaceDotButton* sibling = dots[i];
  if(pt.x >= NSMinX(sibling.frame) && pt.x <= NSMaxX(sibling.frame)) {
   targetIdx = (NSInteger)i;
   break;
  }
 }
 if(targetIdx != curIdx) {
  [self.owner.spacesManager moveSpace:self.spaceId toIndex:targetIdx];
  [self.owner refreshSpacesUI];
  self.dragOrigin = pt;
 }
}
- (void)mouseUp:(NSEvent*)event {
 (void)event;
 ArdiaAnimatePressScale(self.layer, 1.0, NO);
 const BOOL wasDragging = self.draggingSpace;
 self.draggingSpace = NO;
 if(wasDragging) return;
 if(self.owner && self.spaceId.length) {
  if(self.selectedSpace) {
   [self.owner showSpaceMenuForSpaceId:self.spaceId fromView:self];
  } else {
   [self.owner switchSpaceToId:self.spaceId];
  }
 }
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 (void)event;
 if(self.owner && self.spaceId.length) {
  [self.owner showSpaceMenuForSpaceId:self.spaceId fromView:self];
  return nil;
 }
 return [super menuForEvent:event];
}
- (TabId)draggedTabIdFromInfo:(id<NSDraggingInfo>)sender {
 NSPasteboard* pb = sender.draggingPasteboard;
 NSString* idStr = [pb stringForType:@"slate.tab.id"];
 if(idStr.length) {
  unsigned long long v = strtoull(idStr.UTF8String, nullptr, 10);
  if(v > 0) return (TabId)v;
 }
 return 0;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
 if(!self.owner || !self.spaceId.length || self.selectedSpace) return NSDragOperationNone;
 if(![self draggedTabIdFromInfo:sender]) return NSDragOperationNone;
 self.dropTargeted = YES;
 [self updateStyleAnimated:YES];
 return NSDragOperationMove;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
 if(!self.owner || !self.spaceId.length || self.selectedSpace) return NSDragOperationNone;
 if(![self draggedTabIdFromInfo:sender]) return NSDragOperationNone;
 return NSDragOperationMove;
}
- (void)draggingExited:(id<NSDraggingInfo>)sender {
 (void)sender;
 self.dropTargeted = NO;
 [self updateStyleAnimated:YES];
}
- (void)draggingEnded:(id<NSDraggingInfo>)sender {
 (void)sender;
 self.dropTargeted = NO;
 [self updateStyleAnimated:YES];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
 self.dropTargeted = NO;
 [self updateStyleAnimated:YES];
 if(!self.owner || !self.spaceId.length || self.selectedSpace) return NO;
 TabId tid = [self draggedTabIdFromInfo:sender];
 if(!tid) return NO;
 [self.owner moveTab:tid toSpaceId:self.spaceId];
 return YES;
}
- (void)layout {
 [super layout];
 [self updateStyleAnimated:NO];
}
- (void)updateStyleAnimated:(BOOL)animated {
 const CGFloat w = NSWidth(self.bounds);
 const CGFloat h = NSHeight(self.bounds);
 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 NSColor* spaceTint = self.accentColor ?: ink;

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 const CGFloat plateW = self.useDotMode ? 16.0 : 24.0;
 const CGFloat plateH = self.useDotMode ? 16.0 : 24.0;
 self.plateLayer.frame = NSMakeRect(round((w - plateW) / 2.0), round((h - plateH) / 2.0), plateW, plateH);
 self.plateLayer.cornerRadius = self.useDotMode ? 8.0 : 7.0;
 if(@available(macOS 11.0, *)) self.plateLayer.cornerCurve = kCACornerCurveContinuous;

 if(self.useDotMode) {
  self.iconView.hidden = YES;
  self.dotLayer.hidden = NO;
  const CGFloat dotSize = self.selectedSpace ? 7.0 : 6.0;
  self.dotLayer.frame = NSMakeRect(round((w - dotSize) / 2.0), round((h - dotSize) / 2.0), dotSize, dotSize);
  self.dotLayer.cornerRadius = dotSize * 0.5;
 } else {
  self.dotLayer.hidden = YES;
  self.iconView.hidden = NO;
  self.iconView.frame = NSMakeRect(round((w - 18.0) / 2.0), round((h - 18.0) / 2.0), 18.0, 18.0);
  NSString* sym = self.symbolName.length ? self.symbolName : @"house";
  self.iconView.image = SlateCachedSymbol(sym, self.spaceName ?: @"Space", 11.0, NSFontWeightSemibold);
  self.iconView.contentTintColor = ink;
 }
 [CATransaction commit];

 const BOOL runFade = animated && !ArdiaReduceMotion();
 [CATransaction begin];
 [CATransaction setDisableActions:!runFade];
 if(runFade) {
  [CATransaction setAnimationDuration:self.hovered ? kArdiaHoverInDuration : kArdiaHoverOutDuration];
  [CATransaction setAnimationTimingFunction:ArdiaCurveHoverFade()];
 }
 const CGFloat alpha = self.useDotMode
  ? (self.selectedSpace ? 0.92 : (self.hovered ? 0.55 : 0.28))
  : (self.selectedSpace ? 1.00 : (self.hovered ? 0.78 : 0.44));
 self.dotLayer.backgroundColor = (self.selectedSpace ? spaceTint : [ink colorWithAlphaComponent:alpha]).CGColor;
 self.iconView.alphaValue = alpha;
 if(self.dropTargeted) {
  self.plateLayer.backgroundColor = [spaceTint colorWithAlphaComponent:0.24].CGColor;
  self.plateLayer.borderWidth = 1.5;
  self.plateLayer.borderColor = [spaceTint colorWithAlphaComponent:0.85].CGColor;
 } else if(self.selectedSpace) {
  self.plateLayer.backgroundColor = [spaceTint colorWithAlphaComponent:0.18].CGColor;
  self.plateLayer.borderWidth = 0.75;
  self.plateLayer.borderColor = [ink colorWithAlphaComponent:0.12].CGColor;
 } else if(self.hovered) {
  self.plateLayer.backgroundColor = [ink colorWithAlphaComponent:0.08].CGColor;
  self.plateLayer.borderWidth = 0.0;
  self.plateLayer.borderColor = NSColor.clearColor.CGColor;
 } else {
  self.plateLayer.backgroundColor = NSColor.clearColor.CGColor;
  self.plateLayer.borderWidth = 0.0;
  self.plateLayer.borderColor = NSColor.clearColor.CGColor;
 }
 [CATransaction commit];
}
@end

@interface SlateSpacePillButton : NSButton
@property(weak) SlateDelegate* owner;
@property(strong) NSView* dotView;
@property(strong) NSImageView* iconView;
@property(strong) NSTextField* nameLabel;
@property(strong) NSImageView* chevronView;
@property(strong) NSColor* inkColor;
@property(strong) NSTrackingArea* hoverArea;
@property CGFloat fullTextWidth;
@property BOOL hovered;
- (void)configureWithName:(NSString*)name icon:(NSString*)iconName dotColor:(NSColor*)dotColor ink:(NSColor*)ink;
@end

@implementation SlateSpacePillButton
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.bordered = NO;
  self.bezelStyle = NSBezelStyleRegularSquare;
  self.imagePosition = NSNoImage;
  self.title = @"";
  self.refusesFirstResponder = YES;
  self.layer.cornerRadius = 7.0;
  if(@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

  self.dotView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 7.0, 7.0)];
  self.dotView.wantsLayer = YES;
  self.dotView.layer.cornerRadius = 3.5;
  [self addSubview:self.dotView];

  self.iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 14.0, 14.0)];
  self.iconView.imageScaling = NSImageScaleProportionallyDown;
  self.iconView.hidden = YES;
  [self addSubview:self.iconView];

  self.nameLabel = [NSTextField labelWithString:@""];
  self.nameLabel.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
  self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  self.nameLabel.maximumNumberOfLines = 1;
  self.nameLabel.usesSingleLineMode = YES;
  self.nameLabel.cell.wraps = NO;
  self.nameLabel.cell.scrollable = NO;
  self.nameLabel.cell.truncatesLastVisibleLine = YES;
  self.nameLabel.drawsBackground = NO;
  self.nameLabel.bezeled = NO;
  self.nameLabel.editable = NO;
  self.nameLabel.selectable = NO;
  [self addSubview:self.nameLabel];

  self.chevronView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 9.0, 9.0)];
  self.chevronView.image = SlateCachedSymbol(@"chevron.up.chevron.down", nil, 8.5, NSFontWeightSemibold);
  self.chevronView.imageScaling = NSImageScaleProportionallyDown;
  [self addSubview:self.chevronView];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }
- (NSView*)hitTest:(NSPoint)point {
 if(self.hidden || self.alphaValue <= 0.01) return nil;
 return NSPointInRect(point, self.frame) ? self : nil;
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.hoverArea) [self removeTrackingArea:self.hoverArea];
 self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.hoverArea];
}
- (void)mouseEntered:(NSEvent*)event {
 (void)event;
 self.hovered = YES;
 [self updateHoverAppearance];
}
- (void)mouseExited:(NSEvent*)event {
 (void)event;
 self.hovered = NO;
 [self updateHoverAppearance];
}
- (void)updateHoverAppearance {
 if(!self.layer) return;
 NSColor* ink = self.inkColor ?: NSColor.labelColor;
 self.layer.backgroundColor = self.hovered
  ? [ink colorWithAlphaComponent:0.09].CGColor
  : NSColor.clearColor.CGColor;
}
- (void)configureWithName:(NSString*)name icon:(NSString*)iconName dotColor:(NSColor*)dotColor ink:(NSColor*)ink {
 self.inkColor = ink ?: NSColor.labelColor;
 self.dotView.layer.backgroundColor = (dotColor ?: NSColor.controlAccentColor).CGColor;
 NSString* label = name.length ? name : @"Space";
 self.nameLabel.stringValue = label;
 self.nameLabel.textColor = [self.inkColor colorWithAlphaComponent:0.92];
 NSDictionary* attrs = @{ NSFontAttributeName: self.nameLabel.font ?: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold] };
 self.fullTextWidth = ceil([label sizeWithAttributes:attrs].width);
 NSString* sym = iconName.length ? iconName : @"square.stack.3d.up.fill";
 NSImage* symImg = SlateCachedSymbol(sym, label, 12.5, NSFontWeightMedium) ?: SlateCachedSymbol(@"square.stack.3d.up.fill", label, 12.5, NSFontWeightMedium);
 self.iconView.image = symImg;
 self.iconView.contentTintColor = [self.inkColor colorWithAlphaComponent:0.88];
 self.chevronView.contentTintColor = [self.inkColor colorWithAlphaComponent:0.45];
 [self updateHoverAppearance];
 [self invalidateIntrinsicContentSize];
 [self setNeedsLayout:YES];
}
- (NSSize)intrinsicContentSize {
 const CGFloat textW = self.fullTextWidth > 0 ? self.fullTextWidth : 38.0;
 // padL(6) + dot(7) + gap(6) + text + gap(4) + chevron(9) + padR(6) + safety(2)
 return NSMakeSize(MAX(40.0, 6.0 + 7.0 + 6.0 + textW + 4.0 + 9.0 + 6.0 + 2.0), 24.0);
}
- (void)layout {
 [super layout];
 const CGFloat w = NSWidth(self.bounds);
 const CGFloat h = NSHeight(self.bounds);
 if(w <= 0 || h <= 0) return;

 const CGFloat padL = 6.0;
 const CGFloat padR = 6.0;
 const CGFloat dotSize = 7.0;
 const CGFloat dotGap = 6.0;
 const CGFloat chevronW = 9.0;
 const CGFloat chevronGap = 4.0;
 const CGFloat fullNeeded = padL + dotSize + dotGap + self.fullTextWidth + chevronGap + chevronW + padR;
 const BOOL compactIconOnly = (w + 2.0 < fullNeeded);

 if(compactIconOnly) {
  // Never show ugly truncated names like "Per..." — switch cleanly to the Space icon + chevron.
  self.dotView.hidden = YES;
  self.nameLabel.hidden = YES;
  self.iconView.hidden = NO;
  const CGFloat iconSize = 14.0;
  const BOOL showChevron = (w >= 34.0);
  self.chevronView.hidden = !showChevron;
  if(showChevron) {
   const CGFloat groupW = iconSize + 3.0 + chevronW;
   const CGFloat startX = round((w - groupW) * 0.5);
   self.iconView.frame = NSMakeRect(startX, round((h - iconSize) * 0.5), iconSize, iconSize);
   self.chevronView.frame = NSMakeRect(startX + iconSize + 3.0, round((h - 10.0) * 0.5), chevronW, 10.0);
  } else {
   self.iconView.frame = NSMakeRect(round((w - iconSize) * 0.5), round((h - iconSize) * 0.5), iconSize, iconSize);
  }
  return;
 }

 self.iconView.hidden = YES;
 self.dotView.hidden = NO;
 self.nameLabel.hidden = NO;
 self.chevronView.hidden = NO;
 self.dotView.frame = NSMakeRect(padL, round((h - dotSize) * 0.5), dotSize, dotSize);
 self.chevronView.frame = NSMakeRect(w - padR - chevronW, round((h - 10.0) * 0.5), chevronW, 10.0);

 const CGFloat titleX = padL + dotSize + dotGap;
 const CGFloat rightLimit = w - padR - chevronW - chevronGap;
 const CGFloat titleW = MAX(0.0, rightLimit - titleX);
 const CGFloat titleH = 17.0;
 self.nameLabel.frame = NSMakeRect(titleX, round((h - titleH) * 0.5), titleW, titleH);
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 (void)event;
 if(self.owner && self.owner.spacesManager.currentSpace) {
  [self.owner showSpaceMenuForSpaceId:self.owner.spacesManager.currentSpace.identifier fromView:self];
  return nil;
 }
 return [super menuForEvent:event];
}
@end

@interface SlateSidebarFoot : NSView
@property(weak, nonatomic) SlateDelegate* owner;
@property(strong) SlateDoorButton* spaceDoor;
@property(strong) SlateDoorButton* addSpaceDoor;
@property(strong) SlateDoorButton* bookmarksDoor;
@property(strong) SlateDoorButton* downloadsDoor;
@property(strong) SlateDoorButton* passwordsDoor;
@property(strong) SlateDoorButton* settingsDoor;
@property(strong) NSMutableArray<SlateSpaceDotButton*>* spaceDots;
@property(strong) CALayer* dividerLayer;
- (void)updateDoors;
- (CGFloat)preferredHeightForRail:(BOOL)rail;
@end

@implementation SlateSidebarFoot
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.dividerLayer = [CALayer layer];
  [self.layer addSublayer:self.dividerLayer];
  self.spaceDots = [NSMutableArray array];
  self.spaceDoor = [[SlateDoorButton alloc] initWithSymbol:@"house" help:@"Spaces (⌃1–⌃9)" target:self action:@selector(spaceClicked:)];
  self.addSpaceDoor = [[SlateDoorButton alloc] initWithSymbol:@"plus" help:@"New Space (⌃N)" target:self action:@selector(addSpaceClicked:)];
  self.bookmarksDoor = [[SlateDoorButton alloc] initWithSymbol:@"bookmark" help:@"Bookmarks" target:self action:@selector(bookmarksClicked:)];
  self.downloadsDoor = [[SlateDoorButton alloc] initWithSymbol:@"arrow.down.circle" help:@"Downloads" target:self action:@selector(downloadsClicked:)];
  self.passwordsDoor = [[SlateDoorButton alloc] initWithSymbol:@"key" help:@"Passwords" target:self action:@selector(passwordsClicked:)];
  self.settingsDoor = [[SlateDoorButton alloc] initWithSymbol:@"gearshape" help:@"Settings" target:self action:@selector(settingsClicked:)];

  [self addSubview:self.spaceDoor];
  [self addSubview:self.addSpaceDoor];
  [self addSubview:self.bookmarksDoor];
  [self addSubview:self.downloadsDoor];
  [self addSubview:self.passwordsDoor];
  [self addSubview:self.settingsDoor];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (void)setOwner:(SlateDelegate*)owner {
 _owner = owner;
 self.spaceDoor.owner = owner;
 self.addSpaceDoor.owner = owner;
 self.bookmarksDoor.owner = owner;
 self.downloadsDoor.owner = owner;
 self.passwordsDoor.owner = owner;
 self.settingsDoor.owner = owner;
 for(SlateSpaceDotButton* d in self.spaceDots) d.owner = owner;
}
- (BOOL)showsSwitcherRowForRail:(BOOL)rail {
 if(rail) return NO;
 if(!self.owner.spacesManager.showSpaceSwitcher) return NO;
 return self.owner.spacesManager.spaces.count >= 2;
}
- (CGFloat)preferredHeightForRail:(BOOL)rail {
 if(rail) return 36.0;
 return [self showsSwitcherRowForRail:rail] ? 64.0 : 41.0;
}
- (void)layout {
 [super layout];
 const CGFloat w = NSWidth(self.bounds);
 const CGFloat doorSize = 26.0;
 const CGFloat spacing = 2.0;
 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || w < 100;
 const BOOL showDotsRow = [self showsSwitcherRowForRail:rail];

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 self.dividerLayer.hidden = rail;
 self.dividerLayer.backgroundColor = [ink colorWithAlphaComponent:0.08].CGColor;
 self.dividerLayer.frame = NSMakeRect(10.0, 0.0, MAX(0, w - 20.0), 0.5);
 [CATransaction commit];

 if(rail) {
  for(SlateSpaceDotButton* d in self.spaceDots) d.hidden = YES;
  self.addSpaceDoor.hidden = YES;
  self.spaceDoor.hidden = NO;
  const CGFloat railDoor = 32.0;
  self.spaceDoor.frame = NSMakeRect(round((w - railDoor) / 2.0), 4.0, railDoor, railDoor);
  self.bookmarksDoor.hidden = YES;
  self.downloadsDoor.hidden = YES;
  self.passwordsDoor.hidden = YES;
  self.settingsDoor.hidden = YES;
  return;
 }

 self.bookmarksDoor.hidden = NO;
 self.downloadsDoor.hidden = NO;
 self.passwordsDoor.hidden = NO;
 self.settingsDoor.hidden = NO;

 if(showDotsRow) {
  self.spaceDoor.hidden = YES;
  self.addSpaceDoor.hidden = NO;
  const CGFloat addW = 22.0;
  const CGFloat gapToAdd = 4.0;
  const CGFloat room = MAX(20.0, w - 20.0 - addW - gapToAdd);
  const BOOL useDots = ((CGFloat)self.spaceDots.count * 26.0) > room;
  const CGFloat cellW = useDots ? 14.0 : 26.0;
  const CGFloat rowW = cellW * (CGFloat)self.spaceDots.count + gapToAdd + addW;
  CGFloat dx = round((w - rowW) / 2.0);
  for(SlateSpaceDotButton* btn in self.spaceDots) {
   btn.hidden = NO;
   btn.useDotMode = useDots;
   btn.frame = NSMakeRect(dx, 3.0, cellW, 28.0);
   [btn updateStyleAnimated:NO];
   dx += cellW;
  }
  self.addSpaceDoor.frame = NSMakeRect(dx + gapToAdd, 6.0, addW, 22.0);
  const CGFloat utilW = doorSize * 4.0 + spacing * 3.0;
  CGFloat ux = round((w - utilW) / 2.0);
  const CGFloat uy = 34.0;
  self.bookmarksDoor.frame = NSMakeRect(ux, uy, doorSize, doorSize); ux += doorSize + spacing;
  self.downloadsDoor.frame = NSMakeRect(ux, uy, doorSize, doorSize); ux += doorSize + spacing;
  self.passwordsDoor.frame = NSMakeRect(ux, uy, doorSize, doorSize); ux += doorSize + spacing;
  self.settingsDoor.frame  = NSMakeRect(ux, uy, doorSize, doorSize);
 } else {
  for(SlateSpaceDotButton* d in self.spaceDots) d.hidden = YES;
  self.addSpaceDoor.hidden = YES;
  self.spaceDoor.hidden = NO;
  const CGFloat y = 7.0;
  CGFloat x = 10.0;
  self.spaceDoor.frame = NSMakeRect(x, y, doorSize, doorSize);
  x += doorSize + 6.0;
  self.bookmarksDoor.frame = NSMakeRect(x, y, doorSize, doorSize); x += doorSize + spacing;
  self.downloadsDoor.frame = NSMakeRect(x, y, doorSize, doorSize); x += doorSize + spacing;
  self.passwordsDoor.frame = NSMakeRect(x, y, doorSize, doorSize); x += doorSize + spacing;
  self.settingsDoor.frame  = NSMakeRect(x, y, doorSize, doorSize);
 }
}
- (void)spaceClicked:(id)sender {
 (void)sender;
 if(self.owner) [self.owner showSpaceMenuForButton:self.spaceDoor];
}
- (void)addSpaceClicked:(id)sender {
 if(self.owner) [self.owner askNewSpace:sender];
}
- (void)bookmarksClicked:(id)sender {
 if(self.owner) [self.owner toggleBookmarksBar:sender];
 [self updateDoors];
}
- (void)downloadsClicked:(id)sender {
 if(self.owner) [[SlateDownloadsPanel sharedPanel] toggleForButton:self.downloadsDoor inWindow:self.owner.window];
 [self updateDoors];
}
- (void)passwordsClicked:(id)sender {
 if(self.owner) [self.owner showPasswordsPanel:sender];
}
- (void)settingsClicked:(id)sender {
 if(self.owner) [self.owner showSettings:sender];
}
- (void)updateDoors {
 SlateSpace* curSpace = [self.owner.spacesManager currentSpace];
 if(curSpace) {
  self.spaceDoor.symbolName = curSpace.symbol;
  self.spaceDoor.toolTip = [NSString stringWithFormat:@"%@ — ⌃1–⌃9 to switch", curSpace.name];
 }
 NSArray<SlateSpace*>* spaces = self.owner.spacesManager.spaces;
 NSString* curId = self.owner.spacesManager.currentSpaceId;
 while(self.spaceDots.count > spaces.count) {
  [self.spaceDots.lastObject removeFromSuperview];
  [self.spaceDots removeLastObject];
 }
 while(self.spaceDots.count < spaces.count) {
  SlateSpaceDotButton* btn = [[SlateSpaceDotButton alloc] initWithFrame:NSZeroRect];
  btn.owner = self.owner;
  [self addSubview:btn];
  [self.spaceDots addObject:btn];
 }
 for(NSUInteger i = 0; i < spaces.count; ++i) {
  SlateSpace* sp = spaces[i];
  SlateSpaceDotButton* btn = self.spaceDots[i];
  btn.owner = self.owner;
  btn.spaceId = sp.identifier;
  btn.symbolName = sp.symbol;
  btn.spaceName = sp.name;
  btn.accentColor = [SlateSpacesManager swatchColorForAccentId:sp.accentId hex:sp.accentHex];
  btn.selectedSpace = [sp.identifier isEqualToString:curId];
  btn.toolTip = (i < 9)
   ? [NSString stringWithFormat:@"%@ (⌃%lu) — drag to reorder, drop tabs to move", sp.name, (unsigned long)(i + 1)]
   : [NSString stringWithFormat:@"%@ — drag to reorder, drop tabs to move", sp.name];
 }
 const BOOL rail = (self.owner && [self.owner sidebarIconRail]) || NSWidth(self.bounds) < 100;
 if(self.owner.sidebarFootHeight) {
  self.owner.sidebarFootHeight.constant = [self preferredHeightForRail:rail];
 }
 [self.spaceDoor updateStyle];
 [self.addSpaceDoor updateStyle];
 self.bookmarksDoor.on = self.owner.showBookmarksBar;
 self.downloadsDoor.on = [SlateDownloadsPanel sharedPanel].isVisible;
 [self.bookmarksDoor updateStyle];
 [self.downloadsDoor updateStyle];
 [self.passwordsDoor updateStyle];
 [self.settingsDoor updateStyle];
 [self setNeedsLayout:YES];
 [self layoutSubtreeIfNeeded];
}
@end

@interface SlateNewSpaceSheet : NSPanel <NSTextFieldDelegate>
@property(copy) void (^onCreate)(NSString* name, NSString* icon, NSString* accentId, BOOL sharesSignIns, NSString* shareSpaceId);
@property(strong) NSTextField* nameField;
@property(strong) NSImageView* previewIcon;
@property(strong) NSView* previewBadge;
@property(strong) NSTextField* previewTitle;
@property(strong) NSTextField* previewSub;
@property(strong) NSSwitch* isolateSwitch;
@property(strong) NSPopUpButton* sharePopup;
@property(strong) NSTextField* shareLabel;
@property(strong) NSMutableArray<NSButton*>* iconButtons;
@property(strong) NSMutableArray<NSButton*>* swatchButtons;
@property(copy) NSString* chosenIcon;
@property(copy) NSString* chosenAccentId;
@property(strong) NSArray<SlateSpace*>* donorSpaces;
- (instancetype)initWithSpacesManager:(SlateSpacesManager*)mgr;
@end

@implementation SlateNewSpaceSheet
- (instancetype)initWithSpacesManager:(SlateSpacesManager*)mgr {
 NSRect frame = NSMakeRect(0, 0, 396, 434);
 if(self = [super initWithContentRect:frame
                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                              backing:NSBackingStoreBuffered
                                defer:NO]) {
  self.titleVisibility = NSWindowTitleHidden;
  self.titlebarAppearsTransparent = YES;
  self.movableByWindowBackground = YES;
  self.chosenIcon = [mgr freeIcon] ?: @"briefcase";
  self.chosenAccentId = [mgr unusedAccentId] ?: @"sky";
  self.iconButtons = [NSMutableArray array];
  self.swatchButtons = [NSMutableArray array];

  // Collect one representative Space per distinct data store for the optional share picker.
  NSMutableArray<SlateSpace*>* donors = [NSMutableArray array];
  NSMutableSet<NSString*>* seenKeys = [NSMutableSet set];
  for(SlateSpace* sp in mgr.spaces) {
   NSString* k = [sp resolvedDataStoreKey] ?: @"";
   if(![seenKeys containsObject:k]) {
    [seenKeys addObject:k];
    [donors addObject:sp];
   }
  }
  self.donorSpaces = donors;

  NSVisualEffectView* vfx = [[NSVisualEffectView alloc] initWithFrame:frame];
  vfx.material = NSVisualEffectMaterialWindowBackground;
  vfx.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  vfx.state = NSVisualEffectStateActive;
  vfx.wantsLayer = YES;
  self.contentView = vfx;

  const CGFloat pad = 22.0;
  const CGFloat innerW = frame.size.width - pad * 2.0;
  CGFloat y = frame.size.height - 26.0;

  // Header
  NSTextField* heading = [NSTextField labelWithString:@"New Space"];
  heading.font = [NSFont systemFontOfSize:16.0 weight:NSFontWeightSemibold];
  heading.textColor = NSColor.labelColor;
  heading.frame = NSMakeRect(pad, y - 20.0, innerW, 22.0);
  [vfx addSubview:heading];
  y -= 28.0;

  // Live preview pill card
  const CGFloat cardH = 58.0;
  NSView* card = [[NSView alloc] initWithFrame:NSMakeRect(pad, y - cardH, innerW, cardH)];
  card.wantsLayer = YES;
  card.layer.cornerRadius = 12.0;
  if(@available(macOS 11.0, *)) card.layer.cornerCurve = kCACornerCurveContinuous;
  card.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.04].CGColor;
  card.layer.borderWidth = 0.5;
  card.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:0.08].CGColor;
  [vfx addSubview:card];

  self.previewBadge = [[NSView alloc] initWithFrame:NSMakeRect(12.0, 11.0, 36.0, 36.0)];
  self.previewBadge.wantsLayer = YES;
  self.previewBadge.layer.cornerRadius = 9.0;
  if(@available(macOS 11.0, *)) self.previewBadge.layer.cornerCurve = kCACornerCurveContinuous;
  [card addSubview:self.previewBadge];

  self.previewIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(8.0, 8.0, 20.0, 20.0)];
  self.previewIcon.imageScaling = NSImageScaleProportionallyDown;
  [self.previewBadge addSubview:self.previewIcon];

  self.previewTitle = [NSTextField labelWithString:@"Work"];
  self.previewTitle.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
  self.previewTitle.textColor = NSColor.labelColor;
  self.previewTitle.lineBreakMode = NSLineBreakByTruncatingTail;
  self.previewTitle.frame = NSMakeRect(58.0, 29.0, innerW - 70.0, 18.0);
  [card addSubview:self.previewTitle];

  self.previewSub = [NSTextField labelWithString:@"Shares cookies & sign-ins"];
  self.previewSub.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
  self.previewSub.textColor = NSColor.secondaryLabelColor;
  self.previewSub.lineBreakMode = NSLineBreakByTruncatingTail;
  self.previewSub.frame = NSMakeRect(58.0, 12.0, innerW - 70.0, 15.0);
  [card addSubview:self.previewSub];
  y -= cardH + 16.0;

  // Name input
  NSTextField* nameLbl = [NSTextField labelWithString:@"NAME"];
  nameLbl.font = [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold];
  nameLbl.textColor = NSColor.tertiaryLabelColor;
  nameLbl.frame = NSMakeRect(pad, y - 13.0, innerW, 13.0);
  [vfx addSubview:nameLbl];
  y -= 17.0;

  self.nameField = [[NSTextField alloc] initWithFrame:NSMakeRect(pad, y - 28.0, innerW, 28.0)];
  self.nameField.placeholderString = @"Work, Study, Research…";
  self.nameField.stringValue = @"";
  self.nameField.font = [NSFont systemFontOfSize:13.0];
  self.nameField.bezelStyle = NSTextFieldRoundedBezel;
  self.nameField.delegate = self;
  [vfx addSubview:self.nameField];
  y -= 42.0;

  // Icon strip
  NSTextField* iconLbl = [NSTextField labelWithString:@"ICON"];
  iconLbl.font = [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold];
  iconLbl.textColor = NSColor.tertiaryLabelColor;
  iconLbl.frame = NSMakeRect(pad, y - 13.0, innerW, 13.0);
  [vfx addSubview:iconLbl];
  y -= 18.0;

  NSArray<NSString*>* icons = [SlateSpacesManager availableIcons];
  const CGFloat iconSz = 26.0;
  const CGFloat iconGap = 3.5;
  for(NSUInteger i = 0; i < icons.count; ++i) {
   NSString* sym = icons[i];
   NSButton* b = [[NSButton alloc] initWithFrame:NSMakeRect(pad + i * (iconSz + iconGap), y - iconSz, iconSz, iconSz)];
   b.bordered = NO;
   b.title = @"";
   b.wantsLayer = YES;
   b.layer.cornerRadius = 7.0;
   if(@available(macOS 11.0, *)) b.layer.cornerCurve = kCACornerCurveContinuous;
   b.image = SlateCachedSymbol(sym, sym, 12.5, NSFontWeightMedium);
   b.imagePosition = NSImageOnly;
   b.tag = (NSInteger)i;
   b.target = self;
   b.action = @selector(iconPicked:);
   [vfx addSubview:b];
   [self.iconButtons addObject:b];
  }
  y -= iconSz + 16.0;

  // Color strip (Slate's 10 signature quiet accents)
  NSTextField* colorLbl = [NSTextField labelWithString:@"ACCENT"];
  colorLbl.font = [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold];
  colorLbl.textColor = NSColor.tertiaryLabelColor;
  colorLbl.frame = NSMakeRect(pad, y - 13.0, innerW, 13.0);
  [vfx addSubview:colorLbl];
  y -= 18.0;

  NSArray<NSDictionary*>* presets = [SlateSpacesManager accentPresets];
  const CGFloat swSz = 24.0;
  const CGFloat swGap = 11.0;
  for(NSUInteger i = 0; i < presets.count; ++i) {
   NSDictionary* p = presets[i];
   NSColor* col = p[@"color"] ?: NSColor.systemGrayColor;
   NSButton* sb = [[NSButton alloc] initWithFrame:NSMakeRect(pad + i * (swSz + swGap), y - swSz, swSz, swSz)];
   sb.bordered = NO;
   sb.title = @"";
   sb.toolTip = p[@"title"];
   sb.wantsLayer = YES;
   sb.layer.cornerRadius = swSz * 0.5;
   sb.layer.backgroundColor = col.CGColor;
   sb.tag = (NSInteger)i;
   sb.target = self;
   sb.action = @selector(swatchPicked:);
   [vfx addSubview:sb];
   [self.swatchButtons addObject:sb];
  }
  y -= swSz + 18.0;

  // Data isolation card
  NSTextField* dataLbl = [NSTextField labelWithString:@"COOKIES & SIGN-INS"];
  dataLbl.font = [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold];
  dataLbl.textColor = NSColor.tertiaryLabelColor;
  dataLbl.frame = NSMakeRect(pad, y - 13.0, innerW, 13.0);
  [vfx addSubview:dataLbl];
  y -= 17.0;

  const BOOL hasMultiDonors = (self.donorSpaces.count >= 2);
  const CGFloat dataCardH = hasMultiDonors ? 78.0 : 44.0;
  NSView* dataCard = [[NSView alloc] initWithFrame:NSMakeRect(pad, y - dataCardH, innerW, dataCardH)];
  dataCard.wantsLayer = YES;
  dataCard.layer.cornerRadius = 10.0;
  if(@available(macOS 11.0, *)) dataCard.layer.cornerCurve = kCACornerCurveContinuous;
  dataCard.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.04].CGColor;
  dataCard.layer.borderWidth = 0.5;
  dataCard.layer.borderColor = [NSColor.labelColor colorWithAlphaComponent:0.08].CGColor;
  [vfx addSubview:dataCard];

  NSTextField* isoLbl = [NSTextField labelWithString:@"Start signed out with separate cookies"];
  isoLbl.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
  isoLbl.textColor = NSColor.labelColor;
  isoLbl.frame = NSMakeRect(12.0, dataCardH - 30.0, innerW - 68.0, 18.0);
  [dataCard addSubview:isoLbl];

  self.isolateSwitch = [[NSSwitch alloc] initWithFrame:NSMakeRect(innerW - 50.0, dataCardH - 33.0, 40.0, 22.0)];
  self.isolateSwitch.controlSize = NSControlSizeSmall;
  self.isolateSwitch.state = NSControlStateValueOff;
  self.isolateSwitch.target = self;
  self.isolateSwitch.action = @selector(storageToggled:);
  [dataCard addSubview:self.isolateSwitch];

  if(hasMultiDonors) {
   NSView* sep = [[NSView alloc] initWithFrame:NSMakeRect(12.0, 36.0, innerW - 24.0, 0.5)];
   sep.wantsLayer = YES;
   sep.layer.backgroundColor = [NSColor.separatorColor colorWithAlphaComponent:0.45].CGColor;
   [dataCard addSubview:sep];

   self.shareLabel = [NSTextField labelWithString:@"Share sign-ins with"];
   self.shareLabel.font = [NSFont systemFontOfSize:12.0];
   self.shareLabel.textColor = NSColor.secondaryLabelColor;
   self.shareLabel.frame = NSMakeRect(12.0, 9.0, 145.0, 18.0);
   [dataCard addSubview:self.shareLabel];

   self.sharePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(innerW - 156.0, 6.0, 144.0, 24.0) pullsDown:NO];
   self.sharePopup.controlSize = NSControlSizeSmall;
   self.sharePopup.font = [NSFont systemFontOfSize:12.0];
   for(SlateSpace* d in self.donorSpaces) {
    [self.sharePopup addItemWithTitle:d.name ?: @"Space"];
    self.sharePopup.lastItem.representedObject = d.identifier;
   }
   self.sharePopup.target = self;
   self.sharePopup.action = @selector(storageToggled:);
   [dataCard addSubview:self.sharePopup];
  }

  // Action buttons
  NSButton* createBtn = [NSButton buttonWithTitle:@"Create Space" target:self action:@selector(createClicked:)];
  createBtn.bezelStyle = NSBezelStyleRounded;
  createBtn.keyEquivalent = @"\r";
  createBtn.frame = NSMakeRect(frame.size.width - pad - 114.0, 18.0, 114.0, 30.0);
  [vfx addSubview:createBtn];

  NSButton* cancelBtn = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelClicked:)];
  cancelBtn.bezelStyle = NSBezelStyleRounded;
  cancelBtn.keyEquivalent = @"\033";
  cancelBtn.frame = NSMakeRect(frame.size.width - pad - 114.0 - 82.0, 18.0, 74.0, 30.0);
  [vfx addSubview:cancelBtn];

  self.initialFirstResponder = self.nameField;
  [self refreshPreview];
 }
 return self;
}
- (void)controlTextDidChange:(NSNotification*)obj {
 (void)obj;
 [self refreshPreview];
}
- (void)iconPicked:(NSButton*)sender {
 NSArray<NSString*>* icons = [SlateSpacesManager availableIcons];
 if(sender.tag >= 0 && (NSUInteger)sender.tag < icons.count) {
  self.chosenIcon = icons[(NSUInteger)sender.tag];
  [self refreshPreview];
 }
}
- (void)swatchPicked:(NSButton*)sender {
 NSArray<NSDictionary*>* presets = [SlateSpacesManager accentPresets];
 if(sender.tag >= 0 && (NSUInteger)sender.tag < presets.count) {
  self.chosenAccentId = presets[(NSUInteger)sender.tag][@"id"];
  [self refreshPreview];
 }
}
- (void)storageToggled:(id)sender {
 (void)sender;
 const BOOL isolated = (self.isolateSwitch.state == NSControlStateValueOn);
 self.sharePopup.enabled = !isolated;
 self.shareLabel.textColor = isolated ? NSColor.tertiaryLabelColor : NSColor.secondaryLabelColor;
 [self refreshPreview];
}
- (void)refreshPreview {
 NSColor* tint = [SlateSpacesManager swatchColorForAccentId:self.chosenAccentId hex:nil];
 NSString* rawName = [self.nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 self.previewTitle.stringValue = rawName.length ? rawName : @"Work";
 self.previewBadge.layer.backgroundColor = [tint colorWithAlphaComponent:0.18].CGColor;
 self.previewBadge.layer.borderWidth = 0.75;
 self.previewBadge.layer.borderColor = [tint colorWithAlphaComponent:0.35].CGColor;
 self.previewIcon.image = SlateCachedSymbol(self.chosenIcon ?: @"briefcase", @"Space", 16.0, NSFontWeightSemibold);
 self.previewIcon.contentTintColor = tint;

 const BOOL isolated = (self.isolateSwitch.state == NSControlStateValueOn);
 if(isolated) {
  self.previewSub.stringValue = @"Isolated cookies & sign-ins";
 } else if(self.sharePopup && self.sharePopup.selectedItem.title.length) {
  self.previewSub.stringValue = [NSString stringWithFormat:@"Shares sign-ins with %@", self.sharePopup.selectedItem.title];
 } else {
  self.previewSub.stringValue = @"Shares cookies & sign-ins";
 }

 NSArray<NSString*>* icons = [SlateSpacesManager availableIcons];
 for(NSUInteger i = 0; i < self.iconButtons.count && i < icons.count; ++i) {
  NSButton* b = self.iconButtons[i];
  const BOOL sel = [icons[i] isEqualToString:self.chosenIcon];
  b.contentTintColor = sel ? tint : NSColor.secondaryLabelColor;
  b.layer.backgroundColor = sel ? [tint colorWithAlphaComponent:0.16].CGColor : NSColor.clearColor.CGColor;
  b.layer.borderWidth = sel ? 1.0 : 0.0;
  b.layer.borderColor = sel ? [tint colorWithAlphaComponent:0.45].CGColor : NSColor.clearColor.CGColor;
 }

 NSArray<NSDictionary*>* presets = [SlateSpacesManager accentPresets];
 for(NSUInteger i = 0; i < self.swatchButtons.count && i < presets.count; ++i) {
  NSButton* sb = self.swatchButtons[i];
  const BOOL sel = [presets[i][@"id"] isEqualToString:self.chosenAccentId];
  sb.layer.borderWidth = sel ? 2.5 : 0.75;
  sb.layer.borderColor = sel ? NSColor.labelColor.CGColor : [NSColor.labelColor colorWithAlphaComponent:0.15].CGColor;
 }
}
- (void)createClicked:(id)sender {
 (void)sender;
 NSString* name = [self.nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(!name.length) name = @"Work";
 const BOOL shares = (self.isolateSwitch.state != NSControlStateValueOn);
 NSString* shareWithId = (shares && self.sharePopup) ? self.sharePopup.selectedItem.representedObject : nil;
 if(self.onCreate) {
  self.onCreate(name, self.chosenIcon, self.chosenAccentId, shares, shareWithId);
 }
 [self.sheetParent endSheet:self returnCode:NSModalResponseOK];
}
- (void)cancelClicked:(id)sender {
 (void)sender;
 [self.sheetParent endSheet:self returnCode:NSModalResponseCancel];
}
@end

@interface SlateGroupRenameBox : NSView
@end
@implementation SlateGroupRenameBox
- (BOOL)isFlipped { return YES; }
@end

@interface SlateGroupHeader : NSView <NSTextFieldDelegate>
@property(weak) SlateDelegate* owner;
@property(copy) NSString* groupId;
@property BOOL collapsed;
@property BOOL isRail;
@property BOOL hovering;
@property BOOL renaming;
@property BOOL renameHandled;
@property NSUInteger tabCount;
@property(strong) NSImageView* folderIcon;
@property(strong) NSTextField* titleLabel;
@property(strong) NSView* renameBox;
@property(strong) NSTextField* renameField;
@property(strong) NSView* chevronBox;
@property(strong) NSImageView* chevronView;
@property(strong) NSTextField* countLabel;
@property(strong) SlateTabActionButton* addButton;
@property(strong) SlateTabActionButton* closeButton;
@property(strong) NSView* railDot;
- (void)configureWithGroup:(const slate::TabGroup&)group isRail:(BOOL)rail animateChevron:(BOOL)animateChevron;
- (void)setHeaderHovering:(NSNumber*)flag;
- (void)focusInlineRename;
@end

@implementation SlateGroupHeader
- (instancetype)initWithFrame:(NSRect)frame {
 if(self=[super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.folderIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
  self.folderIcon.imageScaling = NSImageScaleProportionallyDown;
  [self addSubview:self.folderIcon];

  self.titleLabel = [NSTextField labelWithString:@"Group"];
  self.titleLabel.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
  self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
  [self addSubview:self.titleLabel];

  self.renameBox = [[SlateGroupRenameBox alloc] initWithFrame:NSZeroRect];
  self.renameBox.wantsLayer = YES;
  self.renameBox.layer.cornerRadius = 6.0;
  if(@available(macOS 11.0, *)) self.renameBox.layer.cornerCurve = kCACornerCurveContinuous;
  self.renameBox.layer.borderWidth = 1.5;
  self.renameBox.hidden = YES;
  [self addSubview:self.renameBox];

  self.renameField = [[NSTextField alloc] initWithFrame:NSZeroRect];
  self.renameField.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
  self.renameField.editable = YES;
  self.renameField.selectable = YES;
  self.renameField.bezeled = NO;
  self.renameField.bordered = NO;
  self.renameField.drawsBackground = NO;
  self.renameField.focusRingType = NSFocusRingTypeNone;
  self.renameField.usesSingleLineMode = YES;
  self.renameField.lineBreakMode = NSLineBreakByClipping;
  self.renameField.cell.scrollable = YES;
  self.renameField.cell.wraps = NO;
  self.renameField.placeholderString = @"Group name";
  self.renameField.delegate = self;
  [self.renameBox addSubview:self.renameField];

  self.chevronBox = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
  self.chevronBox.wantsLayer = YES;
  self.chevronView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
  self.chevronView.image = SlateCachedSymbol(@"chevron.down", nil, 9.0, NSFontWeightSemibold);
  self.chevronView.imageScaling = NSImageScaleProportionallyDown;
  [self.chevronBox addSubview:self.chevronView];
  [self addSubview:self.chevronBox];

  self.countLabel = [NSTextField labelWithString:@""];
  self.countLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
  self.countLabel.alignment = NSTextAlignmentRight;
  self.countLabel.hidden = YES;
  [self addSubview:self.countLabel];

  self.addButton = [[SlateTabActionButton alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
  self.addButton.image = SlateCachedSymbol(@"plus", @"New Tab in Group", 10.0, NSFontWeightSemibold);
  self.addButton.target = self;
  self.addButton.action = @selector(addTabClicked:);
  self.addButton.toolTip = @"New Tab in Group";
  self.addButton.hidden = YES;
  [self addSubview:self.addButton];

  self.closeButton = [[SlateTabActionButton alloc] initWithFrame:NSMakeRect(0, 0, 18, 18)];
  self.closeButton.image = SlateCachedSymbol(@"xmark", @"Close Group", 8.5, NSFontWeightSemibold);
  self.closeButton.target = self;
  self.closeButton.action = @selector(closeGroupClicked:);
  self.closeButton.toolTip = @"Close Group (Option-click to Ungroup)";
  self.closeButton.hidden = YES;
  [self addSubview:self.closeButton];

  self.railDot = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 6, 6)];
  self.railDot.wantsLayer = YES;
  self.railDot.layer.cornerRadius = 3.0;
  [self addSubview:self.railDot];
 }
 return self;
}
- (BOOL)isFlipped { return YES; }
- (void)addTabClicked:(id)sender {
 (void)sender;
 if(self.owner && self.groupId.length) [self.owner newTabInGroup:self.groupId];
}
- (void)closeGroupClicked:(id)sender {
 (void)sender;
 if(!self.owner || !self.groupId.length) return;
 if(NSEvent.modifierFlags & NSEventModifierFlagOption) {
  [self.owner ungroupWithId:self.groupId];
 } else {
  [self.owner closeGroupWithId:self.groupId];
 }
}
- (void)setHeaderHovering:(NSNumber*)flag {
 self.hovering = flag.boolValue;
 [self layout];
}
- (BOOL)sidebarUsesLightInk {
 NSColor* ink = [self.owner.accentInk colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
 if(ink) {
  const CGFloat lum = 0.2126 * ink.redComponent + 0.7152 * ink.greenComponent + 0.0722 * ink.blueComponent;
  return lum > 0.55;
 }
 return self.owner ? [self.owner isDarkAppearance] : YES;
}
- (void)applyRenameEditorStyle {
 const BOOL lightInk = [self sidebarUsesLightInk];
 NSColor* textColor = lightInk ? NSColor.whiteColor : NSColor.blackColor;
 NSAppearance* app = [NSAppearance appearanceNamed:(lightInk ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua)];
 self.renameBox.appearance = app;
 self.renameField.appearance = app;
 self.renameField.textColor = textColor;
 NSTextView* editor = (NSTextView*)self.renameField.currentEditor;
 if([editor isKindOfClass:NSTextView.class]) {
  editor.appearance = app;
  editor.textColor = textColor;
  editor.insertionPointColor = textColor;
  editor.font = self.renameField.font;
  editor.drawsBackground = NO;
  editor.typingAttributes = @{
   NSForegroundColorAttributeName: textColor,
   NSFontAttributeName: self.renameField.font
  };
  [editor setNeedsDisplay:YES];
 }
}
- (void)focusInlineRename {
 if(!self.renaming || self.renameBox.hidden || !self.window) return;
 self.renameHandled = NO;
 [self applyRenameEditorStyle];
 if(self.window.firstResponder != self.renameField.currentEditor) {
  [self.window makeFirstResponder:self.renameField];
  [self.renameField selectText:nil];
 }
 [self applyRenameEditorStyle];
 NSTextView* editor = (NSTextView*)self.renameField.currentEditor;
 if([editor isKindOfClass:NSTextView.class]) {
  editor.selectedRange = NSMakeRange(0, editor.string.length);
  [editor setNeedsDisplay:YES];
 }
}
- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)commandSelector {
 (void)control; (void)textView;
 if(commandSelector == @selector(insertNewline:)) {
  self.renameHandled = YES;
  [self.owner commitInlineRenameForGroup:self.groupId title:self.renameField.stringValue];
  return YES;
 }
 if(commandSelector == @selector(cancelOperation:)) {
  self.renameHandled = YES;
  [self.owner cancelInlineRenameForGroup:self.groupId];
  return YES;
 }
 return NO;
}
- (void)controlTextDidEndEditing:(NSNotification*)notification {
 (void)notification;
 if(self.renameHandled || !self.renaming) return;
 self.renameHandled = YES;
 [self.owner commitInlineRenameForGroup:self.groupId title:self.renameField.stringValue];
}
- (void)configureWithGroup:(const slate::TabGroup&)group isRail:(BOOL)rail animateChevron:(BOOL)animateChevron {
 const BOOL wasCollapsed = self.collapsed;
 const BOOL sameGroup = [self.groupId isEqualToString:Text(group.id)];
 self.groupId = Text(group.id);
 self.collapsed = group.collapsed;
 self.isRail = rail;
 self.renaming = !rail && self.owner.renamingGroupId.length && [self.owner.renamingGroupId isEqualToString:self.groupId];
 self.tabCount = self.owner ? [self.owner tabCountInGroup:self.groupId] : 0;

 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 NSColor* tint = SlateGroupTintColor(group.color);
 NSString* title = Text(group.title);
 self.titleLabel.stringValue = title.length ? title : @"Group";
 self.titleLabel.textColor = ink;
 self.toolTip = self.titleLabel.stringValue;

 if(self.renaming) {
  const BOOL editorActive = self.window && self.renameField.currentEditor && self.window.firstResponder == self.renameField.currentEditor;
  if(!editorActive) {
   self.renameField.stringValue = title.length ? title : @"";
  }
  const BOOL lightInk = [self sidebarUsesLightInk];
  self.renameBox.layer.backgroundColor = lightInk
   ? [NSColor colorWithWhite:0.0 alpha:0.38].CGColor
   : [NSColor colorWithWhite:1.0 alpha:0.92].CGColor;
  self.renameBox.layer.borderColor = [(tint ?: (lightInk ? [NSColor colorWithWhite:1.0 alpha:0.75] : NSColor.controlAccentColor)) colorWithAlphaComponent:0.85].CGColor;
  [self applyRenameEditorStyle];
 }

 NSString* folderSym = group.collapsed ? @"folder.fill" : @"folder";
 self.folderIcon.image = SlateCachedSymbol(folderSym, nil, 13.0, NSFontWeightMedium);
 self.folderIcon.contentTintColor = tint ?: [ink colorWithAlphaComponent:group.collapsed ? 0.78 : 0.90];
 self.chevronView.contentTintColor = [ink colorWithAlphaComponent:0.50];
 self.countLabel.stringValue = self.tabCount > 0 ? [NSString stringWithFormat:@"%lu", (unsigned long)self.tabCount] : @"";
 self.countLabel.textColor = [ink colorWithAlphaComponent:0.45];
 self.addButton.contentTintColor = [ink colorWithAlphaComponent:0.65];
 self.closeButton.contentTintColor = [ink colorWithAlphaComponent:0.60];
 self.railDot.layer.backgroundColor = (tint ?: [ink colorWithAlphaComponent:0.65]).CGColor;

 [self layout];

 const CGFloat targetAngle = group.collapsed ? (CGFloat)(-M_PI_2) : 0.0;
 const CGPoint mid = CGPointMake(NSMidX(self.chevronBox.bounds), NSMidY(self.chevronBox.bounds));
 auto makeRot = [&](CGFloat rad) {
  CATransform3D t = CATransform3DTranslate(CATransform3DIdentity, mid.x, mid.y, 0);
  t = CATransform3DRotate(t, rad, 0, 0, 1);
  return CATransform3DTranslate(t, -mid.x, -mid.y, 0);
 };
 CATransform3D targetT = makeRot(targetAngle);
 if(animateChevron && !ArdiaReduceMotion() && (!sameGroup || wasCollapsed != group.collapsed)) {
  const CGFloat fromAngle = group.collapsed ? 0.0 : (CGFloat)(-M_PI_2);
  CABasicAnimation* rot = [CABasicAnimation animationWithKeyPath:@"transform"];
  rot.fromValue = [NSValue valueWithCATransform3D:makeRot(fromAngle)];
  rot.toValue = [NSValue valueWithCATransform3D:targetT];
  rot.duration = kArdiaFoldDuration;
  rot.timingFunction = ArdiaCurveEnter();
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.chevronBox.layer.transform = targetT;
  [CATransaction commit];
  [self.chevronBox.layer addAnimation:rot forKey:@"slateGroupChevronTurn"];
 } else {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self.chevronBox.layer removeAnimationForKey:@"slateGroupChevronTurn"];
  self.chevronBox.layer.transform = targetT;
  [CATransaction commit];
 }
 if(self.renaming) {
  dispatch_async(dispatch_get_main_queue(), ^{ [self focusInlineRename]; });
 }
}
- (void)layout {
 [super layout];
 const CGFloat w = NSWidth(self.bounds);
 const CGFloat h = NSHeight(self.bounds);
 if(self.isRail || w <= 100) {
  self.folderIcon.hidden = YES;
  self.titleLabel.hidden = YES;
  self.renameBox.hidden = YES;
  self.chevronBox.hidden = YES;
  self.countLabel.hidden = YES;
  self.addButton.hidden = YES;
  self.closeButton.hidden = YES;
  self.railDot.hidden = NO;
  self.railDot.frame = NSMakeRect(round((w - 6.0) / 2.0), round((h - 6.0) / 2.0), 6.0, 6.0);
  return;
 }
 self.railDot.hidden = YES;
 self.folderIcon.hidden = NO;

 const CGFloat iconX = 9.0;
 const CGFloat iconSize = 16.0;
 self.folderIcon.frame = NSMakeRect(iconX, round((h - iconSize) / 2.0), iconSize, iconSize);
 const CGFloat titleX = iconX + iconSize + 8.0;

 if(self.renaming) {
  self.titleLabel.hidden = YES;
  self.chevronBox.hidden = YES;
  self.countLabel.hidden = YES;
  self.addButton.hidden = YES;
  self.closeButton.hidden = YES;
  self.renameBox.hidden = NO;
  const CGFloat boxH = 24.0;
  const CGFloat boxW = MAX(48.0, w - titleX - 4.0);
  self.renameBox.frame = NSMakeRect(titleX - 5.0, round((h - boxH) / 2.0), boxW, boxH);
  self.renameField.frame = NSMakeRect(5.0, 3.0, MAX(20.0, boxW - 10.0), 18.0);
  return;
 }

 self.renameBox.hidden = YES;
 self.titleLabel.hidden = NO;
 self.chevronBox.hidden = NO;

 const BOOL showActions = self.hovering;
 const BOOL showCount = !showActions && self.collapsed && self.tabCount > 0;
 self.addButton.hidden = !showActions;
 self.closeButton.hidden = !showActions;
 self.countLabel.hidden = !showCount;

 CGFloat trailingReserve = 24.0;
 if(showActions) {
  const CGFloat btnSize = 18.0;
  const CGFloat btnY = round((h - btnSize) / 2.0);
  self.closeButton.frame = NSMakeRect(w - btnSize - 6.0, btnY, btnSize, btnSize);
  self.addButton.frame = NSMakeRect(w - btnSize * 2.0 - 9.0, btnY, btnSize, btnSize);
  trailingReserve = btnSize * 2.0 + 28.0;
 } else if(showCount) {
  self.countLabel.frame = NSMakeRect(w - 30.0, round((h - 14.0) / 2.0), 22.0, 14.0);
  trailingReserve = 40.0;
 }

 const CGFloat maxTitleW = MAX(20.0, w - titleX - trailingReserve);
 const NSSize fitSize = [self.titleLabel sizeThatFits:NSMakeSize(maxTitleW, 16.0)];
 const CGFloat titleW = MIN(maxTitleW, ceil(fitSize.width));
 self.titleLabel.frame = NSMakeRect(titleX, round((h - 16.0) / 2.0), titleW, 16.0);
 self.chevronBox.frame = NSMakeRect(titleX + titleW + 5.0, round((h - 10.0) / 2.0) + 0.5, 10.0, 10.0);
 self.chevronView.frame = self.chevronBox.bounds;
}
@end

@interface SlateInlineAddRow : NSView
@property(weak) SlateDelegate* owner;
@property BOOL isRail;
@property BOOL hovered;
@property BOOL hoverTransitioning;
@property(strong) NSTrackingArea* trackingArea;
@property(strong) CALayer* pillLayer;
@property(strong) NSImageView* plusIcon;
@property(strong) NSTextField* label;
@end

@implementation SlateInlineAddRow
- (instancetype)initWithFrame:(NSRect)frame {
 if(self=[super initWithFrame:frame]) {
  self.wantsLayer=YES;
  self.pillLayer=[CALayer layer];
  [self.layer addSublayer:self.pillLayer];

  self.plusIcon=[[NSImageView alloc] initWithFrame:NSZeroRect];
  self.plusIcon.imageScaling=NSImageScaleProportionallyDown;
  self.plusIcon.image = SlateCachedSymbol(@"plus", @"New tab", 12, NSFontWeightMedium) ?: [NSImage imageNamed:@"TabIconTemplate"];
  [self addSubview:self.plusIcon];

  self.label=[NSTextField labelWithString:@"New Tab"];
  self.label.font=[NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
  [self addSubview:self.label];
 }
 return self;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea=[[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.hovered=YES;
 self.hoverTransitioning=YES;
 [self updateLayer];
 self.hoverTransitioning=NO;
}
- (void)mouseExited:(NSEvent*)event {
 self.hovered=NO;
 self.hoverTransitioning=YES;
 [self updateLayer];
 self.hoverTransitioning=NO;
}
- (void)mouseDown:(NSEvent*)event {
 ArdiaAnimatePressScale(self.layer, 0.975, YES);
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
  ArdiaAnimatePressScale(self.layer, 1.0, NO);
 });
 if(self.owner) [self.owner newTab:self];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 self.pillLayer.frame = NSInsetRect(self.bounds, 0, kArdiaRowGap * 0.5);
 self.pillLayer.cornerRadius = kArdiaRowRadius;
 if(@available(macOS 11.0, *)) self.pillLayer.cornerCurve = kCACornerCurveContinuous;
 [CATransaction commit];

 const BOOL runFade = self.hoverTransitioning && !ArdiaReduceMotion();
 [CATransaction begin];
 [CATransaction setDisableActions:!runFade];
 if(runFade) {
  [CATransaction setAnimationDuration:self.hovered ? kArdiaHoverInDuration : kArdiaHoverOutDuration];
  [CATransaction setAnimationTimingFunction:ArdiaCurveHoverFade()];
 }
 NSColor* ink=self.owner.accentInk ?: NSColor.labelColor;
 if(self.hovered) {
  self.plusIcon.contentTintColor=[ink colorWithAlphaComponent:0.75];
  self.label.textColor=[ink colorWithAlphaComponent:0.78];
  self.pillLayer.backgroundColor=[[ink colorWithAlphaComponent:0.075] CGColor];
 } else {
  self.plusIcon.contentTintColor=[ink colorWithAlphaComponent:0.42];
  self.label.textColor=[ink colorWithAlphaComponent:0.52];
  self.pillLayer.backgroundColor=NSColor.clearColor.CGColor;
 }
 [CATransaction commit];
}
- (void)layout {
 [super layout];
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 const BOOL isRail = self.isRail || NSWidth(self.bounds) <= 100;
 self.label.hidden=isRail;
 self.pillLayer.frame = NSInsetRect(self.bounds, 0, kArdiaRowGap * 0.5);
 if(isRail) {
  self.plusIcon.frame=NSMakeRect(round((NSWidth(self.bounds)-16)/2.0), round((NSHeight(self.bounds)-16)/2.0), 16, 16);
 } else {
  self.plusIcon.frame=NSMakeRect(9, round((NSHeight(self.bounds)-16)/2.0), 16, 16);
  self.label.frame=NSMakeRect(32, round((NSHeight(self.bounds)-18)/2.0), MAX(0, NSWidth(self.bounds)-40), 18);
 }
 [self updateLayer];
 [CATransaction commit];
}
@end

@interface SlateDragRegion : NSView
@property(strong) NSEvent* pressedEvent;
@property BOOL hasDragged;
@end

@implementation SlateDragRegion
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

- (NSView*)hitTest:(NSPoint)point {
 if(self.window) {
  NSPoint winPt = [self convertPoint:point toView:nil];
  for(NSWindowButton kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
   NSButton* button=[self.window standardWindowButton:kind];
   if(button && button.superview && !button.hidden && button.alphaValue>0) {
    NSRect buttonInWin=[button.superview convertRect:button.frame toView:nil];
    if(NSPointInRect(winPt, NSInsetRect(buttonInWin,-4,-4))) return nil;
   }
  }
 }
 NSView* hit=[super hitTest:point];
 if(hit && hit!=self) return hit;
 NSPoint local=[self convertPoint:point fromView:self.superview];
 for(NSView* sub in self.subviews.reverseObjectEnumerator) {
  if(sub.hidden || sub.alphaValue<0.05) continue;
  NSPoint inSub=[sub convertPoint:local fromView:self];
  if(NSPointInRect(inSub, NSInsetRect(sub.bounds,-2,-6))) {
   NSView* inner=[sub hitTest:local];
   return inner ?: sub;
  }
 }
 return hit;
}

- (void)mouseDown:(NSEvent*)event {
 if(event.clickCount >= 2) {
  NSString* action = [[NSUserDefaults standardUserDefaults] stringForKey:@"AppleActionOnDoubleClick"];
  if([@"Minimize" isEqualToString:action]) {
   [self.window performMiniaturize:nil];
  } else {
   [self.window zoom:nil];
  }
  return;
 }
 self.pressedEvent = event;
 self.hasDragged = NO;
}

- (void)mouseDragged:(NSEvent*)event {
 if(!self.window || !self.pressedEvent || self.hasDragged) return;
 const CGFloat dx = event.locationInWindow.x - self.pressedEvent.locationInWindow.x;
 const CGFloat dy = event.locationInWindow.y - self.pressedEvent.locationInWindow.y;
 if(fabs(dx) < 3.0 && fabs(dy) < 3.0) return;
 self.hasDragged = YES;
 [self.window performWindowDragWithEvent:self.pressedEvent];
}

- (void)mouseUp:(NSEvent*)event {
 self.pressedEvent = nil;
 self.hasDragged = NO;
}
- (NSMenu*)menuForEvent:(NSEvent*)event {
 if([self.window.delegate isKindOfClass:NSClassFromString(@"SlateDelegate")]) {
  return [(SlateDelegate*)self.window.delegate tabStripMenu];
 }
 return [super menuForEvent:event];
}
- (void)rightMouseDown:(NSEvent*)event {
 if([self.window.delegate isKindOfClass:NSClassFromString(@"SlateDelegate")]) {
  NSMenu* menu = [(SlateDelegate*)self.window.delegate tabStripMenu];
  if(menu) {
   [NSMenu popUpContextMenu:menu withEvent:event forView:self];
   return;
  }
 }
 [super rightMouseDown:event];
}
@end
// Ardia-grade native NSThemeFrame traffic lights controller (ArdiaTrafficLights.mm architecture):
// Places the real AppKit close/miniaturize/zoom buttons directly via NSThemeFrame's
// _closeButtonOrigin & _currentTitlebarContainerViewFrame, slides them on GPU CALayers in lockstep
// with sidebar dock/peek animations, and tucks them off-window when the sidebar is hidden.
static const void* kSlateArdiaLightsKey = &kSlateArdiaLightsKey;
static const void* kSlateLightsCenterKey = &kSlateLightsCenterKey;
static const void* kSlateLightsTuckedKey = &kSlateLightsTuckedKey;
static const void* kSlateLightsAnimatingKey = &kSlateLightsAnimatingKey;
static const void* kSlateLightsAnimGenKey = &kSlateLightsAnimGenKey;
static const void* kSlateSharingTuckedKey = &kSlateSharingTuckedKey;
static uint64_t gSlateLightsAnimGen = 0;
static CFTimeInterval gSlateLaunchStartTime = 0;

static constexpr NSPoint kArdiaLightsSidebarCenter = {25.0, 24.0};     // ARC_LIGHTS_CENTER
static constexpr NSPoint kArdiaLightsTopStripCenter = {20.75, 20.75};  // TOP_STRIP_LIGHTS_CENTER

#define SLATE_TRACE_MS(label) do { \
 if(gSlateLaunchStartTime > 0 && getenv("SLATE_PERF_TRACE")) \
  fprintf(stderr, "SLATE_TRACE %s=%.1f\n", label, (CACurrentMediaTime() - gSlateLaunchStartTime) * 1000.0); \
} while(0)

static NSArray<NSButton*>* SlateNativeTrafficButtons(NSWindow* window) {
 NSMutableArray<NSButton*>* out = [NSMutableArray arrayWithCapacity:3];
 for(NSWindowButton kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
  NSButton* b = [window standardWindowButton:kind];
  if(b) [out addObject:b];
 }
 return out;
}

static NSPoint SlateLightsTargetCenter(NSWindow* window) {
 NSValue* val = window ? objc_getAssociatedObject(window, kSlateLightsCenterKey) : nil;
 return val ? val.pointValue : kArdiaLightsSidebarCenter;
}

static BOOL SlateLightsAreOutsideWindow(NSWindow* window) {
 if(!window || !objc_getAssociatedObject(window, kSlateArdiaLightsKey)) return NO;
 if((window.styleMask & NSWindowStyleMaskFullScreen) != 0) return NO;
 NSArray<NSButton*>* buttons = SlateNativeTrafficButtons(window);
 if(!buttons.count) return NO;
 const NSSize size = buttons.firstObject.frame.size;
 const NSPoint c = SlateLightsTargetCenter(window);
 const CGFloat left = c.x - size.width * 0.5;
 const CGFloat actualSpan = NSMaxX(buttons.lastObject.frame) - NSMinX(buttons.firstObject.frame);
 const CGFloat span = MAX(80.0, actualSpan); // Ardia LIGHTS_REACH = 80
 return (left + span <= 0.0) || (left >= NSWidth(window.frame)) || (c.y + size.height * 0.5 <= 0.0);
}

static void SlateKeepSharingIndicatorInWindow(NSView* frameView, CGFloat dx) {
 if(!frameView) return;
 const SEL sel = NSSelectorFromString(@"sharingIndicator");
 if(![frameView respondsToSelector:sel]) return;
 NSView* indicator = ((NSView* (*)(id, SEL))objc_msgSend)(frameView, sel);
 if(![indicator isKindOfClass:NSView.class]) return;
 if(indicator.layer && (dx != 0.0 || indicator.layer.affineTransform.tx != 0.0)) {
  indicator.layer.affineTransform = CGAffineTransformMakeTranslation(dx, 0.0);
 }
 const NSRect shown = NSOffsetRect([indicator convertRect:indicator.bounds toView:frameView], dx, 0.0);
 const BOOL outside = !NSContainsRect(frameView.bounds, shown);
 if(outside == (objc_getAssociatedObject(indicator, kSlateSharingTuckedKey) != nil)) return;
 objc_setAssociatedObject(indicator, kSlateSharingTuckedKey, outside ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 indicator.hidden = outside;
}

static void SlateTuckTrafficLightsIfOutside(NSWindow* window) {
 if(!window || !objc_getAssociatedObject(window, kSlateArdiaLightsKey)) return;
 if((window.styleMask & NSWindowStyleMaskFullScreen) != 0) return;
 if(objc_getAssociatedObject(window, kSlateLightsAnimatingKey)) return;
 const BOOL tucked = SlateLightsAreOutsideWindow(window);
 for(NSButton* b in SlateNativeTrafficButtons(window)) {
  if(b.hidden != tucked) b.hidden = tucked;
  const CGFloat wantAlpha = tucked ? 0.0 : 1.0;
  if(fabs(b.alphaValue - wantAlpha) > 0.01) b.alphaValue = wantAlpha;
 }
}

static void SlateRetileTrafficLights(NSWindow* window) {
 NSView* frameView = window.contentView.superview;
 if(!frameView) return;
 for(NSString* name in @[@"_updateTitlebarContainerViewFrameIfNecessary", @"_updateButtonPositions", @"_updateMouseTracking", @"_positionSharingIndicator"]) {
  const SEL sel = NSSelectorFromString(name);
  if([frameView respondsToSelector:sel]) {
   ((void (*)(id, SEL))objc_msgSend)(frameView, sel);
  }
 }
 SlateTuckTrafficLightsIfOutside(window);
}

static void SlateInstallArdiaTrafficLightsHooks(Class frameClass) {
 if(!frameClass) return;
 static NSMutableSet<Class>* installed = nil;
 static dispatch_once_t once;
 dispatch_once(&once, ^{ installed = [NSMutableSet set]; });
 if([installed containsObject:frameClass]) return;
 [installed addObject:frameClass];

 // 1. _closeButtonOrigin: place native traffic lights at our exact (x, y) center
 {
  const SEL sel = NSSelectorFromString(@"_closeButtonOrigin");
  Method m = class_getInstanceMethod(frameClass, sel);
  if(m) {
   IMP orig = method_getImplementation(m);
   IMP rep = imp_implementationWithBlock(^NSPoint(NSView* frameView) {
    NSWindow* win = frameView.window;
    if(!win || !objc_getAssociatedObject(win, kSlateArdiaLightsKey) || (win.styleMask & NSWindowStyleMaskFullScreen)) {
     return ((NSPoint (*)(id, SEL))orig)(frameView, sel);
    }
    NSButton* closeBtn = [win standardWindowButton:NSWindowCloseButton];
    const NSSize sz = (closeBtn && NSWidth(closeBtn.frame) > 0) ? closeBtn.frame.size : NSMakeSize(14, 14);
    const NSPoint c = SlateLightsTargetCenter(win);
    return NSMakePoint(c.x - sz.width * 0.5, NSHeight(frameView.bounds) - c.y - sz.height * 0.5);
   });
   method_setImplementation(m, rep);
  }
 }

 // 2. _currentTitlebarContainerViewFrame: extend titlebar hit/hover container to reach our lights
 {
  const SEL sel = NSSelectorFromString(@"_currentTitlebarContainerViewFrame");
  Method m = class_getInstanceMethod(frameClass, sel);
  if(m) {
   IMP orig = method_getImplementation(m);
   IMP rep = imp_implementationWithBlock(^NSRect(NSView* frameView) {
    NSRect frame = ((NSRect (*)(id, SEL))orig)(frameView, sel);
    NSWindow* win = frameView.window;
    if(!win || !objc_getAssociatedObject(win, kSlateArdiaLightsKey) || (win.styleMask & NSWindowStyleMaskFullScreen)) {
     return frame;
    }
    NSButton* closeBtn = [win standardWindowButton:NSWindowCloseButton];
    const NSSize sz = (closeBtn && NSWidth(closeBtn.frame) > 0) ? closeBtn.frame.size : NSMakeSize(14, 14);
    const NSPoint c = SlateLightsTargetCenter(win);
    const CGFloat reach = ceil(c.y + sz.height * 0.5 + 2.0);
    const CGFloat top = frameView.isFlipped ? NSMinY(frame) : NSHeight(frameView.bounds) - NSMaxY(frame);
    const CGFloat grow = reach - top - NSHeight(frame);
    if(grow > 0) {
     frame.size.height += grow;
     if(!frameView.isFlipped) frame.origin.y -= grow;
    }
    return frame;
   });
   method_setImplementation(m, rep);
  }
 }

 // 3. _updateButtonPositions: auto-tuck buttons whenever center is off-window
 {
  const SEL sel = NSSelectorFromString(@"_updateButtonPositions");
  Method m = class_getInstanceMethod(frameClass, sel);
  if(m) {
   IMP orig = method_getImplementation(m);
   IMP rep = imp_implementationWithBlock(^(NSView* frameView) {
    ((void (*)(id, SEL))orig)(frameView, sel);
    NSWindow* win = frameView.window;
    if(win && objc_getAssociatedObject(win, kSlateArdiaLightsKey)) {
     SlateTuckTrafficLightsIfOutside(win);
    }
   });
   method_setImplementation(m, rep);
  }
 }

 // 4. _positionSharingIndicator: keep macOS sharing indicator synced with traffic light slide
 {
  const SEL sel = NSSelectorFromString(@"_positionSharingIndicator");
  Method m = class_getInstanceMethod(frameClass, sel);
  if(m) {
   IMP orig = method_getImplementation(m);
   IMP rep = imp_implementationWithBlock(^(NSView* frameView) {
    ((void (*)(id, SEL))orig)(frameView, sel);
    NSWindow* win = frameView.window;
    if(win && objc_getAssociatedObject(win, kSlateArdiaLightsKey)) {
     NSButton* closeBtn = [win standardWindowButton:NSWindowCloseButton];
     SlateKeepSharingIndicatorInWindow(frameView, closeBtn.layer ? closeBtn.layer.affineTransform.tx : 0.0);
    }
   });
   method_setImplementation(m, rep);
  }
 }
}

static void SlateConfigureArdiaTrafficLights(NSWindow* window) {
 if(!window || !window.contentView.superview) return;
 objc_setAssociatedObject(window, kSlateArdiaLightsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 objc_setAssociatedObject(window, kSlateLightsCenterKey, [NSValue valueWithPoint:kArdiaLightsSidebarCenter], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 SlateInstallArdiaTrafficLightsHooks([window.contentView.superview class]);
 SlateRetileTrafficLights(window);
}

static void SlateSetArdiaTrafficLightsCenter(NSWindow* window, NSPoint target, NSTimeInterval duration, CAMediaTimingFunction* timing) {
 if(!window || !objc_getAssociatedObject(window, kSlateArdiaLightsKey)) return;
 if((window.styleMask & NSWindowStyleMaskFullScreen) != 0) return;

 const NSPoint prev = SlateLightsTargetCenter(window);
 const CGFloat dx = target.x - prev.x;
 const CGFloat dy = target.y - prev.y;
 NSArray<NSButton*>* buttons = SlateNativeTrafficButtons(window);
 if(fabs(dx) < 0.25 && fabs(dy) < 0.25) {
  if(!SlateLightsAreOutsideWindow(window) && objc_getAssociatedObject(window, kSlateLightsAnimatingKey)) {
   const uint64_t gen = ++gSlateLightsAnimGen;
   objc_setAssociatedObject(window, kSlateLightsAnimGenKey, @(gen), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   objc_setAssociatedObject(window, kSlateLightsAnimatingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   [CATransaction begin];
   [CATransaction setDisableActions:YES];
   for(NSButton* b in buttons) {
    b.wantsLayer = YES;
    [b.layer removeAnimationForKey:@"slateLightsSlide"];
    b.layer.affineTransform = CGAffineTransformIdentity;
   }
   SlateRetileTrafficLights(window);
   [CATransaction commit];
  } else {
   SlateTuckTrafficLightsIfOutside(window);
  }
  return;
 }

 const uint64_t gen = ++gSlateLightsAnimGen;
 objc_setAssociatedObject(window, kSlateLightsAnimGenKey, @(gen), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 const BOOL animate = (duration > 0.001 && !ArdiaReduceMotion() && buttons.count > 0);
 objc_setAssociatedObject(window, kSlateLightsCenterKey, [NSValue valueWithPoint:target], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

 if(!animate) {
  objc_setAssociatedObject(window, kSlateLightsAnimatingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for(NSButton* b in buttons) {
   b.wantsLayer = YES;
   [b.layer removeAnimationForKey:@"slateLightsSlide"];
   b.layer.affineTransform = CGAffineTransformIdentity;
  }
  SlateRetileTrafficLights(window);
  [CATransaction commit];
  return;
 }

 const BOOL targetTucked = SlateLightsAreOutsideWindow(window);
 if(!targetTucked) {
  objc_setAssociatedObject(window, kSlateLightsAnimatingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  // Moving ON-SCREEN: retile immediately to target center, then slide layer from (-dx, -dy) -> (0, 0).
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  SlateRetileTrafficLights(window);
  for(NSButton* b in buttons) {
   b.wantsLayer = YES;
   b.hidden = NO;
   b.alphaValue = 1.0;
   [b.layer removeAnimationForKey:@"slateLightsSlide"];
   b.layer.affineTransform = CGAffineTransformIdentity;
   CABasicAnimation* anim = [CABasicAnimation animationWithKeyPath:@"transform"];
   anim.fromValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(-dx, dy, 0.0)];
   anim.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
   anim.duration = duration;
   anim.timingFunction = timing ?: ArdiaCurveDockSlide();
   [b.layer addAnimation:anim forKey:@"slateLightsSlide"];
  }
  [CATransaction commit];
 } else {
  // Moving OFF-SCREEN: keep visible during the GPU slide to (dx, -dy), then retile & tuck on completion.
  objc_setAssociatedObject(window, kSlateLightsAnimatingKey, @(gen), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  __weak NSWindow* weakWin = window;
  [CATransaction begin];
  [CATransaction setAnimationDuration:duration];
  [CATransaction setAnimationTimingFunction:timing ?: ArdiaCurveEnter()];
  [CATransaction setCompletionBlock:^{
   NSWindow* w = weakWin;
   if(!w) return;
   NSNumber* curGen = objc_getAssociatedObject(w, kSlateLightsAnimGenKey);
   if(!curGen || curGen.unsignedLongLongValue != gen) return;
   objc_setAssociatedObject(w, kSlateLightsAnimatingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
   [CATransaction begin];
   [CATransaction setDisableActions:YES];
   for(NSButton* b in SlateNativeTrafficButtons(w)) {
    [b.layer removeAnimationForKey:@"slateLightsSlide"];
    b.layer.affineTransform = CGAffineTransformIdentity;
   }
   SlateRetileTrafficLights(w);
   [CATransaction commit];
  }];
  for(NSButton* b in buttons) {
   b.wantsLayer = YES;
   b.hidden = NO;
   b.alphaValue = 1.0;
   CABasicAnimation* anim = [CABasicAnimation animationWithKeyPath:@"transform"];
   anim.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
   anim.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeTranslation(dx, -dy, 0.0)];
   anim.duration = duration;
   anim.timingFunction = timing ?: ArdiaCurveEnter();
   anim.fillMode = kCAFillModeForwards;
   anim.removedOnCompletion = NO;
   [b.layer addAnimation:anim forKey:@"slateLightsSlide"];
  }
  [CATransaction commit];
 }
}

static void InstallThemeFrameSwizzle(void) {
 // Installed per-window via SlateConfigureArdiaTrafficLights once NSWindow is created.
}

@interface SlateTrafficCluster : NSView
@property(weak) SlateDelegate* owner;
@end
@implementation SlateTrafficCluster
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }
- (NSView*)hitTest:(NSPoint)point {
 NSView* hit=[super hitTest:point];
 return hit==self ? nil : hit;
}
- (void)layout {
 [super layout];
}
@end
@interface SlateResizeHandle : NSView
@property(weak) SlateDelegate* owner;
@property CGFloat startWidth;
@property CGFloat startX;
@property BOOL onEdge;
@property(strong) NSTrackingArea* trackingArea;
@property(strong) CALayer* hairlineLayer;
- (void)updateHairline;
@end

@implementation SlateResizeHandle
- (instancetype)initWithFrame:(NSRect)frame {
 if(self = [super initWithFrame:frame]) {
  self.wantsLayer = YES;
  self.hairlineLayer = [CALayer layer];
  [self.layer addSublayer:self.hairlineLayer];
 }
 return self;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)resetCursorRects {
 [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor];
}
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(self.trackingArea) [self removeTrackingArea:self.trackingArea];
 self.trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
  owner:self userInfo:nil];
 [self addTrackingArea:self.trackingArea];
}
- (void)mouseEntered:(NSEvent*)event {
 self.onEdge = YES;
 [self updateHairline];
}
- (void)mouseExited:(NSEvent*)event {
 self.onEdge = NO;
 [self updateHairline];
}
- (void)mouseDown:(NSEvent*)event {
 if(event.clickCount >= 2) {
  [self.owner setSidebarWidthLive:kSidebarOpenWidth];
  [self.owner persistSidebarWidth];
  return;
 }
 self.startX=event.locationInWindow.x;
 self.startWidth=self.owner.sidebarWidth.constant;
 [self updateHairline];
}
- (void)mouseDragged:(NSEvent*)event {
 [self.owner setSidebarWidthLive:self.startWidth+(event.locationInWindow.x-self.startX)];
 [self updateHairline];
}
- (void)mouseUp:(NSEvent*)event {
 [self.owner persistSidebarWidth];
 [self updateHairline];
}
- (void)layout {
 [super layout];
 [self updateHairline];
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer {
 [self updateHairline];
}
- (void)updateHairline {
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 const BOOL active = self.onEdge || (NSEvent.pressedMouseButtons & 1);
 const CGFloat hlWidth = active ? 2.0 : 0.0;
 const CGFloat x = round(NSMidX(self.bounds) - hlWidth / 2.0);
 self.hairlineLayer.frame = NSMakeRect(x, 0, hlWidth, NSHeight(self.bounds));
 NSColor* ink = self.owner.accentInk ?: NSColor.labelColor;
 if(active) {
  self.hairlineLayer.backgroundColor = [[ink colorWithAlphaComponent:0.18] CGColor];
 } else {
  self.hairlineLayer.backgroundColor = NSColor.clearColor.CGColor;
 }
 [CATransaction commit];
}
@end
@interface SlateChromeView : NSView
@end
@implementation SlateChromeView
- (BOOL)mouseDownCanMoveWindow { return NO; }
@end
typedef NS_ENUM(NSInteger, SlateSuggestionKind) {
 SlateSuggestionKindSearch=0,   // magnifying glass icon
 SlateSuggestionKindURL=1,      // globe icon
 SlateSuggestionKindHistory=2,  // clock / globe icon
 SlateSuggestionKindSite=4,
 SlateSuggestionKindBookmark=5,
 SlateSuggestionKindCommand=6,
 SlateSuggestionKindSuggested=7,
 SlateSuggestionKindOpen=3,     // open tab dot icon (5px circle)
 SlateSuggestionKindCalc=8,     // calculator / unit conversion
 SlateSuggestionKindCreate=9,   // quick create shortcut (docs.new, etc.)
 SlateSuggestionKindBang=10,    // !bang search shortcut
};
@interface SlateSuggestion : NSObject
@property(copy) NSString* title;
@property(copy) NSString* subtitle;  // domain or URL shown muted after "—"
@property(copy) NSString* query;
@property SlateSuggestionKind kind;
@property(copy) NSDictionary* site;
@property(copy) NSDictionary<NSString*,NSString*>* payload;
@property(copy) NSString* command;
@property TabId tabId;
+ (instancetype)offer:(NSDictionary<NSString*,NSString*>*)offer;
+ (instancetype)search:(NSString*)title query:(NSString*)query;
+ (instancetype)url:(NSString*)title subtitle:(NSString*)subtitle query:(NSString*)query;
+ (instancetype)history:(NSString*)title subtitle:(NSString*)subtitle query:(NSString*)query;
+ (instancetype)open:(NSString*)title subtitle:(NSString*)subtitle query:(NSString*)query tabId:(TabId)tabId;
@end
@implementation SlateSuggestion
+ (instancetype)offer:(NSDictionary<NSString*,NSString*>*)offer {
 SlateSuggestion* item=[self new]; item.payload=offer;
 NSString* kind=offer[@"kind"];
 NSDictionary* kindMap=@{
  @"visited":@(SlateSuggestionKindHistory),
  @"seed":@(SlateSuggestionKindURL),
  @"url":@(SlateSuggestionKindURL),
  @"bookmark":@(SlateSuggestionKindBookmark),
  @"search":@(SlateSuggestionKindSearch),
  @"suggested":@(SlateSuggestionKindSuggested),
  @"command":@(SlateSuggestionKindCommand),
  @"open":@(SlateSuggestionKindOpen),
  @"calc":@(SlateSuggestionKindCalc),
  @"create":@(SlateSuggestionKindCreate),
  @"bang":@(SlateSuggestionKindBang),
 };
 item.kind=(SlateSuggestionKind)[kindMap[kind] integerValue];
 NSString* key=offer[@"key"] ?: @"";
 item.title=(![kind isEqual:@"suggested"] && ![kind isEqual:@"calc"] && [key.lowercaseString hasPrefix:@"www."]) ? [key substringFromIndex:4] : key;
 item.subtitle=offer[@"title"] ?: @"";
 if([kind isEqual:@"command"]) {
  item.subtitle=@"";
 }
 item.query=([kind isEqual:@"search"] || [kind isEqual:@"suggested"] || [kind isEqual:@"bang"]) ? key : (offer[@"url"] ?: @"");
 item.command=offer[@"command"];
 if(offer[@"tabId"].length) item.tabId=(TabId)strtoull(offer[@"tabId"].UTF8String, NULL, 10);
 return item;
}
+ (instancetype)search:(NSString*)title query:(NSString*)query {
 SlateSuggestion* item=[self new];
 item.title=title; item.subtitle=@""; item.query=query; item.kind=SlateSuggestionKindSearch;
 return item;
}
+ (instancetype)url:(NSString*)title subtitle:(NSString*)subtitle query:(NSString*)query {
 SlateSuggestion* item=[self new];
 item.title=title; item.subtitle=subtitle ?: @""; item.query=query; item.kind=SlateSuggestionKindURL;
 return item;
}
+ (instancetype)history:(NSString*)title subtitle:(NSString*)subtitle query:(NSString*)query {
 SlateSuggestion* item=[self new];
 item.title=title; item.subtitle=subtitle ?: @""; item.query=query; item.kind=SlateSuggestionKindHistory;
 return item;
}
+ (instancetype)open:(NSString*)title subtitle:(NSString*)subtitle query:(NSString*)query tabId:(TabId)tabId {
 SlateSuggestion* item=[self new];
 item.title=title; item.subtitle=subtitle ?: @""; item.query=query; item.kind=SlateSuggestionKindOpen; item.tabId=tabId;
 return item;
}
// Legacy factory kept for binary compat
+ (instancetype)title:(NSString*)title query:(NSString*)query {
 return [self search:title query:query];
}
@end
@interface SlateSuggestPanel : NSPanel
@end
@implementation SlateSuggestPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end
@interface SlateSuggestRow : SlateOmniboxRow
@property(weak) SlateDelegate* owner;
@property(strong) SlateSuggestion* item;
@end
@implementation SlateSuggestRow
- (instancetype)initWithItem:(SlateSuggestion*)item owner:(SlateDelegate*)owner {
 NSString* kind=item.kind==SlateSuggestionKindSite ? @"site"
  : item.kind==SlateSuggestionKindOpen ? @"open"
  : item.kind==SlateSuggestionKindCalc ? @"calc"
  : item.kind==SlateSuggestionKindCreate ? @"create"
  : item.kind==SlateSuggestionKindBang ? @"bang"
  : (item.payload[@"kind"] ?: (item.kind==SlateSuggestionKindSearch ? @"search" : @"visited"));
 __weak SlateDelegate* weakOwner=owner;
 NSImage* icon=([kind isEqual:@"search"] || [kind isEqual:@"site"] || [kind isEqual:@"open"] || [kind isEqual:@"visited"] || [kind isEqual:@"bookmark"] || [kind isEqual:@"url"])
  ? [owner cachedOmniboxIcon:item.payload[@"url"] ?: item.site[@"host"]] : nil;
 self=[super initWithTitle:item.title detail:item.subtitle kind:kind image:icon action:^{ [weakOwner pickSuggestion:item]; }];
 if(self) {
  _owner=owner; _item=item;
  if(item.payload[@"badge"].length) self.badgeText=item.payload[@"badge"];
  else if(item.kind==SlateSuggestionKindCommand && item.payload[@"title"].length) self.badgeText=item.payload[@"title"];
  if([item.payload[@"visited"] isEqual:@"1"] && item.kind!=SlateSuggestionKindOpen && item.payload[@"url"].length) {
   NSString* url=item.payload[@"url"];
   self.removeAction=^{ [weakOwner removeVisitedSuggestionURL:url]; };
  }
 }
 return self;
}
@end

static NSImage* g_graniteTile = nil;
static NSImage* GranitePatternImage() {
 if(g_graniteTile) return g_graniteTile;
 const int size = 128;
 NSBitmapImageRep* rep = [[NSBitmapImageRep alloc]
     initWithBitmapDataPlanes:NULL
     pixelsWide:size
     pixelsHigh:size
     bitsPerSample:8
     samplesPerPixel:4
     hasAlpha:YES
     isPlanar:NO
     colorSpaceName:NSDeviceRGBColorSpace
     bytesPerRow:size * 4
     bitsPerPixel:32];
 unsigned char* p = [rep bitmapData];
 uint32_t s = 0x85ebca6b;
 auto rnd = [&s]() -> uint32_t {
  s ^= s << 13; s ^= s >> 17; s ^= s << 5;
  return s;
 };
 for(int y = 0; y < size; ++y) {
  for(int x = 0; x < size; ++x) {
   int idx = (y * size + x) * 4;
   uint32_t val = rnd();
   int prob = (val & 0xFF);
   if(prob < 38) {
    int darkAlpha = 35 + ((val >> 8) & 0x3F);
    p[idx + 0] = 18; p[idx + 1] = 18; p[idx + 2] = 22; p[idx + 3] = (unsigned char)darkAlpha;
   } else if(prob > 218) {
    int lightAlpha = 40 + ((val >> 8) & 0x4F);
    p[idx + 0] = 250; p[idx + 1] = 252; p[idx + 2] = 255; p[idx + 3] = (unsigned char)lightAlpha;
   } else if(prob >= 100 && prob < 125) {
    int midAlpha = 15 + ((val >> 8) & 0x1F);
    p[idx + 0] = 70; p[idx + 1] = 72; p[idx + 2] = 80; p[idx + 3] = (unsigned char)midAlpha;
   } else {
    p[idx + 0] = 0; p[idx + 1] = 0; p[idx + 2] = 0; p[idx + 3] = 0;
   }
  }
 }
 [rep setSize:NSMakeSize(64, 64)];
 g_graniteTile = [[NSImage alloc] initWithSize:NSMakeSize(64, 64)];
 [g_graniteTile addRepresentation:rep];
 return g_graniteTile;
}

@implementation SlateGraniteView
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
 NSImage* tile = GranitePatternImage();
 if(!tile) return;
 [NSGraphicsContext saveGraphicsState];
 [NSGraphicsContext currentContext].imageInterpolation = NSImageInterpolationNone;
 CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
 CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
 [[NSColor colorWithPatternImage:tile] setFill];
 NSRectFillUsingOperation(dirtyRect, NSCompositingOperationSourceOver);
 [NSGraphicsContext restoreGraphicsState];
}
@end

@interface SlateWavySlider : NSControl
@property(nonatomic) CGFloat value;
@property(nonatomic, copy) void (^onValueChanged)(CGFloat val);
@end
@implementation SlateWavySlider
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)setValue:(CGFloat)value {
 _value = std::max(0.0, std::min(1.0, (double)value));
 [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
 const NSRect bounds = self.bounds;
 const CGFloat pad = 12.0;
 const CGFloat trackW = bounds.size.width - pad * 2.0;
 if(trackW <= 0) return;
 const CGFloat midY = bounds.size.height / 2.0;

 NSRect barRect = NSMakeRect(pad, midY - 1.5, trackW, 3.0);
 NSBezierPath* bar = [NSBezierPath bezierPathWithRoundedRect:barRect xRadius:1.5 yRadius:1.5];
 [[NSColor.quaternaryLabelColor colorWithAlphaComponent:0.25] setFill];
 [bar fill];

 const CGFloat thumbX = pad + _value * trackW;
 const CGFloat cycles = 6.0;
 const CGFloat amp = 5.5;
 const int steps = (int)trackW;

 NSBezierPath* fullWave = [NSBezierPath bezierPath];
 for(int i = 0; i <= steps; ++i) {
  CGFloat x = pad + i;
  CGFloat t = (CGFloat)i / trackW;
  CGFloat y = midY + amp * std::sin(t * cycles * 2.0 * M_PI);
  if(i == 0) [fullWave moveToPoint:NSMakePoint(x, y)];
  else [fullWave lineToPoint:NSMakePoint(x, y)];
 }
 fullWave.lineWidth = 2.4;
 fullWave.lineCapStyle = NSLineCapStyleRound;
 fullWave.lineJoinStyle = NSLineJoinStyleRound;

 [NSGraphicsContext saveGraphicsState];
 [NSBezierPath clipRect:NSMakeRect(0, 0, thumbX, bounds.size.height)];
 [[NSColor.labelColor colorWithAlphaComponent:0.65] setStroke];
 [fullWave stroke];
 [NSGraphicsContext restoreGraphicsState];

 [NSGraphicsContext saveGraphicsState];
 [NSBezierPath clipRect:NSMakeRect(thumbX, 0, bounds.size.width - thumbX, bounds.size.height)];
 [[NSColor.tertiaryLabelColor colorWithAlphaComponent:0.35] setStroke];
 [fullWave stroke];
 [NSGraphicsContext restoreGraphicsState];

 const CGFloat thumbW = 15.0;
 const CGFloat thumbH = 30.0;
 const NSRect thumbRect = NSMakeRect(thumbX - thumbW / 2.0, midY - thumbH / 2.0, thumbW, thumbH);

 [NSGraphicsContext saveGraphicsState];
 NSShadow* shadow = [NSShadow new];
 shadow.shadowBlurRadius = 3.5;
 shadow.shadowOffset = NSMakeSize(0, -1);
 shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:0.22];
 [shadow set];

 NSBezierPath* pill = [NSBezierPath bezierPathWithRoundedRect:thumbRect xRadius:thumbW/2.0 yRadius:thumbW/2.0];
 [NSColor.whiteColor setFill];
 [pill fill];
 [NSGraphicsContext restoreGraphicsState];

 [[NSColor.blackColor colorWithAlphaComponent:0.08] setStroke];
 pill.lineWidth = 0.5;
 [pill stroke];
}
- (void)updateValueWithEvent:(NSEvent *)event {
 NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
 const CGFloat pad = 12.0;
 const CGFloat trackW = self.bounds.size.width - pad * 2.0;
 if(trackW <= 0) return;
 CGFloat val = (p.x - pad) / trackW;
 self.value = std::max(0.0, std::min(1.0, (double)val));
 if(self.onValueChanged) self.onValueChanged(self.value);
}
- (void)mouseDown:(NSEvent *)event {
 [self updateValueWithEvent:event];
}
- (void)mouseDragged:(NSEvent *)event {
 [self updateValueWithEvent:event];
}
@end

@interface SlateGranitePreviewView : NSView
@property(nonatomic) CGFloat intensity;
@property(nonatomic, copy) void (^onToggle)(void);
@end
@implementation SlateGranitePreviewView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)setIntensity:(CGFloat)intensity {
 _intensity = intensity;
 [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)event {
 if(self.onToggle) self.onToggle();
}
- (void)drawRect:(NSRect)dirtyRect {
 const NSRect bounds = self.bounds;
 const NSPoint center = NSMakePoint(NSMidX(bounds), NSMidY(bounds));
 const CGFloat diskR = 19.0;
 const CGFloat haloR = 25.5;
 const int dotCount = 18;

 const CGFloat dotAlpha = 0.20 + 0.55 * _intensity;
 NSColor* dotColor = [NSColor.labelColor colorWithAlphaComponent:dotAlpha];
 [dotColor setFill];
 for(int i = 0; i < dotCount; ++i) {
  CGFloat angle = i * (2.0 * M_PI / dotCount);
  CGFloat dx = center.x + haloR * std::cos(angle);
  CGFloat dy = center.y + haloR * std::sin(angle);
  NSRect dotRect = NSMakeRect(dx - 1.25, dy - 1.25, 2.5, 2.5);
  NSBezierPath* dot = [NSBezierPath bezierPathWithOvalInRect:dotRect];
  [dot fill];
 }

 NSRect diskRect = NSMakeRect(center.x - diskR, center.y - diskR, diskR * 2.0, diskR * 2.0);
 NSBezierPath* diskPath = [NSBezierPath bezierPathWithOvalInRect:diskRect];

 [NSGraphicsContext saveGraphicsState];
 NSShadow* shadow = [NSShadow new];
 shadow.shadowBlurRadius = 3.0;
 shadow.shadowOffset = NSMakeSize(0, -1);
 shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:0.18];
 [shadow set];
 [NSColor.whiteColor setFill];
 [diskPath fill];
 [NSGraphicsContext restoreGraphicsState];

 [NSGraphicsContext saveGraphicsState];
 [diskPath addClip];

 NSGradient* grad = [[NSGradient alloc] initWithStartingColor:ColorSRGB(0.92, 0.92, 0.94)
                                                  endingColor:ColorSRGB(0.68, 0.69, 0.72)];
 [grad drawInBezierPath:diskPath angle:-45.0];

 NSImage* tile = GranitePatternImage();
 if(tile) {
  [NSGraphicsContext saveGraphicsState];
  [NSGraphicsContext currentContext].imageInterpolation = NSImageInterpolationNone;
  CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
  CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
  [[NSColor colorWithPatternImage:tile] setFill];
  CGContextSetAlpha(ctx, MIN(1.0, 0.15 + _intensity * 0.85));
  NSRectFillUsingOperation(diskRect, NSCompositingOperationSourceOver);
  [NSGraphicsContext restoreGraphicsState];
 }
 [NSGraphicsContext restoreGraphicsState];

 [[NSColor.whiteColor colorWithAlphaComponent:0.40] setStroke];
 diskPath.lineWidth = 1.0;
 [diskPath stroke];
}
@end

@interface SlateSwatchRowView : NSView
@property(nonatomic, copy) NSString* selectedHex;
@property(nonatomic, copy) void (^onSelectHex)(NSString* hex);
@end
@implementation SlateSwatchRowView {
 NSArray<NSString*>* _palette;
}
- (instancetype)initWithFrame:(NSRect)frame {
 self = [super initWithFrame:frame];
 if(self) {
  _palette = @[
   @"#EBE8E1", @"#F2A2B0", @"#A37FB7", @"#E26D6D", @"#EE9E70",
   @"#ECC86E", @"#8ED8B0", @"#7BB8DC", @"#586B8A", @"#4A4B52"
  ];
 }
 return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)setSelectedHex:(NSString *)selectedHex {
 _selectedHex = [selectedHex copy];
 [self setNeedsDisplay:YES];
}
- (NSRect)chevronLeftRect {
 return NSMakeRect(2, (self.bounds.size.height - 20) / 2.0, 16, 20);
}
- (NSRect)chevronRightRect {
 return NSMakeRect(self.bounds.size.width - 18, (self.bounds.size.height - 20) / 2.0, 16, 20);
}
- (NSRect)swatchRectAtIndex:(NSUInteger)idx {
 const CGFloat padL = 20.0;
 const CGFloat padR = 20.0;
 const CGFloat availW = self.bounds.size.width - padL - padR;
 const NSUInteger count = _palette.count;
 const CGFloat swatchD = 16.0;
 const CGFloat gap = (count > 1) ? (availW - count * swatchD) / (count - 1) : 0;
 const CGFloat x = padL + idx * (swatchD + gap);
 const CGFloat y = (self.bounds.size.height - swatchD) / 2.0;
 return NSMakeRect(x, y, swatchD, swatchD);
}
- (void)stepSelection:(NSInteger)delta {
 NSUInteger currentIdx = 0;
 BOOL found = NO;
 for(NSUInteger i = 0; i < _palette.count; ++i) {
  if([_palette[i] caseInsensitiveCompare:self.selectedHex ?: @""] == NSOrderedSame) {
   currentIdx = i;
   found = YES;
   break;
  }
 }
 NSInteger nextIdx = found ? ((NSInteger)currentIdx + delta) : 0;
 if(nextIdx < 0) nextIdx = _palette.count - 1;
 else if(nextIdx >= (NSInteger)_palette.count) nextIdx = 0;
 NSString* hex = _palette[nextIdx];
 self.selectedHex = hex;
 if(self.onSelectHex) self.onSelectHex(hex);
}
- (void)mouseDown:(NSEvent *)event {
 NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
 if(NSPointInRect(p, [self chevronLeftRect])) {
  [self stepSelection:-1];
  return;
 }
 if(NSPointInRect(p, [self chevronRightRect])) {
  [self stepSelection:1];
  return;
 }
 for(NSUInteger i = 0; i < _palette.count; ++i) {
  NSRect r = [self swatchRectAtIndex:i];
  if(NSPointInRect(p, NSInsetRect(r, -2, -4))) {
   NSString* hex = _palette[i];
   self.selectedHex = hex;
   if(self.onSelectHex) self.onSelectHex(hex);
   return;
  }
 }
}
- (void)drawRect:(NSRect)dirtyRect {
 NSDictionary* arrowAttr = @{
  NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
  NSForegroundColorAttributeName: [NSColor.labelColor colorWithAlphaComponent:0.40]
 };
 [@"‹" drawInRect:NSOffsetRect([self chevronLeftRect], 3, -1) withAttributes:arrowAttr];
 [@"›" drawInRect:NSOffsetRect([self chevronRightRect], 4, -1) withAttributes:arrowAttr];

 for(NSUInteger i = 0; i < _palette.count; ++i) {
  NSString* hex = _palette[i];
  NSRect r = [self swatchRectAtIndex:i];
  NSColor* col = ColorFromHex(hex) ?: NSColor.grayColor;
  BOOL isSel = [hex caseInsensitiveCompare:self.selectedHex ?: @""] == NSOrderedSame;

  if(isSel) {
   NSRect ringRect = NSInsetRect(r, -2.5, -2.5);
   NSBezierPath* ring = [NSBezierPath bezierPathWithOvalInRect:ringRect];
   [[NSColor.labelColor colorWithAlphaComponent:0.55] setStroke];
   ring.lineWidth = 1.5;
   [ring stroke];
  }

  NSBezierPath* circle = [NSBezierPath bezierPathWithOvalInRect:r];
  [col setFill];
  [circle fill];

  [[NSColor.blackColor colorWithAlphaComponent:0.10] setStroke];
  circle.lineWidth = 0.5;
  [circle stroke];
 }
}
@end

struct SlateThemeBubblePoint {
 NSPoint normCenter;
 CGFloat radius;
 NSString* __strong hex;
};

@interface SlateThemePreviewCanvas : NSView
@property(strong) NSColor* accentColor;
@property(nonatomic) CGFloat graniteIntensity;
@property(nonatomic) int themeMode;
@property(nonatomic) int selectedBubbleIndex;
@property(nonatomic, copy) void (^onModeChanged)(int newMode);
@property(nonatomic, copy) void (^onColorAdjusted)(NSString* hex);
@property(nonatomic, copy) void (^onBubbleSelected)(int index, NSString* hex);
- (void)setSelectedBubbleHex:(NSString*)hex;
- (NSString*)selectedBubbleHex;
- (NSString*)primaryHex;
- (NSString*)secondaryHex;
- (void)setPrimaryHex:(NSString*)h1 secondaryHex:(NSString*)h2;
@end

@implementation SlateThemePreviewCanvas {
 std::vector<SlateThemeBubblePoint> _bubbles;
 int _dragIndex;
}
- (instancetype)initWithFrame:(NSRect)frame {
 self = [super initWithFrame:frame];
 if(self) {
  _dragIndex = -1;
  _selectedBubbleIndex = 1;
  _themeMode = 0;
  _graniteIntensity = 0.0;
  _accentColor = ColorSRGB(0.925, 0.845, 0.835);
  _bubbles.push_back({NSMakePoint(0.70, 0.72), 9.0, @"#F2A2B0"});
  _bubbles.push_back({NSMakePoint(0.74, 0.44), 21.0, @"#EE9E70"});
  _bubbles.push_back({NSMakePoint(0.55, 0.28), 12.0, @"#ECC86E"});
 }
 return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (NSRect)modeClusterRect {
 const CGFloat w = 84.0;
 const CGFloat h = 24.0;
 return NSMakeRect((self.bounds.size.width - w) / 2.0, self.bounds.size.height - h - 10.0, w, h);
}
- (NSRect)modeItemRectAtIndex:(int)idx {
 NSRect cluster = [self modeClusterRect];
 CGFloat itemW = cluster.size.width / 3.0;
 return NSMakeRect(cluster.origin.x + idx * itemW, cluster.origin.y, itemW, cluster.size.height);
}
- (NSRect)stepperRect {
 const CGFloat w = 48.0;
 const CGFloat h = 20.0;
 return NSMakeRect((self.bounds.size.width - w) / 2.0, 10.0, w, h);
}
- (NSRect)minusRect {
 NSRect st = [self stepperRect];
 return NSMakeRect(st.origin.x, st.origin.y, st.size.width / 2.0, st.size.height);
}
- (NSRect)plusRect {
 NSRect st = [self stepperRect];
 return NSMakeRect(st.origin.x + st.size.width / 2.0, st.origin.y, st.size.width / 2.0, st.size.height);
}
- (NSPoint)pointForBubble:(const SlateThemeBubblePoint&)b {
 return NSMakePoint(b.normCenter.x * self.bounds.size.width, b.normCenter.y * self.bounds.size.height);
}
- (NSString*)selectedBubbleHex {
 if(_selectedBubbleIndex >= 0 && _selectedBubbleIndex < (int)_bubbles.size()) {
  return _bubbles[_selectedBubbleIndex].hex ?: @"";
 }
 return @"";
}
- (void)setSelectedBubbleHex:(NSString*)hex {
 if(!hex.length) return;
 if(_selectedBubbleIndex >= 0 && _selectedBubbleIndex < (int)_bubbles.size()) {
  _bubbles[_selectedBubbleIndex].hex = [hex copy];
  [self setNeedsDisplay:YES];
 }
}
- (NSString*)primaryHex {
 if(_bubbles.size() > 1) return _bubbles[1].hex ?: @"";
 if(_bubbles.size() > 0) return _bubbles[0].hex ?: @"";
 return @"";
}
- (NSString*)secondaryHex {
 if(_bubbles.size() > 1 && ![_bubbles[0].hex isEqualToString:_bubbles[1].hex]) return _bubbles[0].hex ?: @"";
 if(_bubbles.size() > 2 && ![_bubbles[2].hex isEqualToString:_bubbles[1].hex]) return _bubbles[2].hex ?: @"";
 return @"";
}
- (void)setPrimaryHex:(NSString*)h1 secondaryHex:(NSString*)h2 {
 if(_bubbles.size() > 1) {
  if(h1.length) _bubbles[1].hex = [h1 copy];
  if(h2.length) _bubbles[0].hex = [h2 copy];
 } else if(_bubbles.size() > 0 && h1.length) {
  _bubbles[0].hex = [h1 copy];
 }
 [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)event {
 NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
 for(int i = 0; i < 3; ++i) {
  if(NSPointInRect(p, [self modeItemRectAtIndex:i])) {
   self.themeMode = i;
   [self setNeedsDisplay:YES];
   if(self.onModeChanged) self.onModeChanged(i);
   return;
  }
 }
 if(NSPointInRect(p, [self minusRect])) {
  if(_bubbles.size() > 1) {
   _bubbles.pop_back();
   if(_selectedBubbleIndex >= (int)_bubbles.size()) {
    _selectedBubbleIndex = (int)_bubbles.size() - 1;
   }
   [self setNeedsDisplay:YES];
   if(self.onBubbleSelected) self.onBubbleSelected(_selectedBubbleIndex, [self selectedBubbleHex]);
   if(self.onColorAdjusted) self.onColorAdjusted([self selectedBubbleHex]);
  }
  return;
 }
 if(NSPointInRect(p, [self plusRect])) {
  if(_bubbles.size() < 5) {
   CGFloat r = 14.0;
   CGFloat x = 0.35 + (_bubbles.size() % 2) * 0.25;
   CGFloat y = 0.45 + (_bubbles.size() % 3) * 0.15;
   NSArray<NSString*>* fallbackColors = @[@"#8ED8B0", @"#7BB8DC", @"#A37FB7"];
   NSString* addHex = fallbackColors[(_bubbles.size() - 3) % fallbackColors.count];
   _bubbles.push_back({NSMakePoint(x, y), r, addHex});
   _selectedBubbleIndex = (int)_bubbles.size() - 1;
   [self setNeedsDisplay:YES];
   if(self.onBubbleSelected) self.onBubbleSelected(_selectedBubbleIndex, addHex);
   if(self.onColorAdjusted) self.onColorAdjusted(addHex);
  }
  return;
 }
 _dragIndex = -1;
 for(int i = (int)_bubbles.size() - 1; i >= 0; --i) {
  NSPoint bp = [self pointForBubble:_bubbles[i]];
  CGFloat dist = std::hypot(p.x - bp.x, p.y - bp.y);
  if(dist <= _bubbles[i].radius + 8.0) {
   _dragIndex = i;
   _selectedBubbleIndex = i;
   [self setNeedsDisplay:YES];
   if(self.onBubbleSelected) self.onBubbleSelected(i, _bubbles[i].hex);
   break;
  }
 }
}
- (void)mouseDragged:(NSEvent *)event {
 if(_dragIndex >= 0 && _dragIndex < (int)_bubbles.size()) {
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  CGFloat nx = std::max(0.12, std::min(0.88, p.x / self.bounds.size.width));
  CGFloat ny = std::max(0.12, std::min(0.88, p.y / self.bounds.size.height));
  _bubbles[_dragIndex].normCenter = NSMakePoint(nx, ny);

  NSString* currentHex = _bubbles[_dragIndex].hex;
  NSColor* base = (currentHex.length ? ColorFromHex(currentHex) : nil) ?: self.accentColor ?: ColorSRGB(0.925, 0.845, 0.835);
  NSColor* rgb = [base colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: base;
  CGFloat h = 0, s = 0, b = 0, a = 0;
  [rgb getHue:&h saturation:&s brightness:&b alpha:&a];
  CGFloat newSat = std::max(0.15, std::min(0.85, (double)nx));
  CGFloat newBrt = std::max(0.35, std::min(0.98, (double)ny));
  NSColor* adjusted = [NSColor colorWithHue:h saturation:newSat brightness:newBrt alpha:1.0];
  _bubbles[_dragIndex].hex = HexFromColor(adjusted);

  [self setNeedsDisplay:YES];
  if(self.onColorAdjusted) self.onColorAdjusted(_bubbles[_dragIndex].hex);
 }
}
- (void)mouseUp:(NSEvent *)event {
 _dragIndex = -1;
}
- (void)drawRect:(NSRect)dirtyRect {
 const NSRect bounds = self.bounds;
 NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:14.0 yRadius:14.0];

 [NSGraphicsContext saveGraphicsState];
 [clip addClip];

 NSColor* c1 = (_bubbles.size() > 1 && _bubbles[1].hex.length) ? ColorFromHex(_bubbles[1].hex) : (self.accentColor ?: ColorSRGB(0.92, 0.92, 0.94));
 NSColor* c0 = (_bubbles.size() > 0 && _bubbles[0].hex.length) ? ColorFromHex(_bubbles[0].hex) : c1;
 if(!c1) c1 = ColorSRGB(0.92, 0.92, 0.94);
 if(!c0) c0 = c1;

 NSColor* fill1 = [c1 blendedColorWithFraction:0.55 ofColor:ColorSRGB(0.94, 0.94, 0.95)];
 NSColor* fill0 = [c0 blendedColorWithFraction:0.55 ofColor:ColorSRGB(0.94, 0.94, 0.95)];

 if([_bubbles[0].hex isEqualToString:_bubbles[1].hex] || _bubbles.size() <= 1) {
  [fill1 setFill];
  [clip fill];
 } else {
  NSGradient* bgGrad = [[NSGradient alloc] initWithStartingColor:fill0 endingColor:fill1];
  [bgGrad drawInBezierPath:clip angle:-45.0];
 }

 if(_bubbles.size() > 1) {
  NSPoint mainPt = [self pointForBubble:_bubbles[1]];
  NSGradient* radial = [[NSGradient alloc] initWithStartingColor:[c1 colorWithAlphaComponent:0.35]
                                                     endingColor:[c1 colorWithAlphaComponent:0.0]];
  [radial drawFromCenter:mainPt radius:10.0 toCenter:mainPt radius:120.0 options:0];
 }

 if(_graniteIntensity > 0.005) {
  NSImage* tile = GranitePatternImage();
  if(tile) {
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext currentContext].imageInterpolation = NSImageInterpolationNone;
   CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
   CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
   [[NSColor colorWithPatternImage:tile] setFill];
   CGContextSetAlpha(ctx, MIN(1.0, _graniteIntensity * 0.40));
   NSRectFillUsingOperation(bounds, NSCompositingOperationSourceOver);
   [NSGraphicsContext restoreGraphicsState];
  }
 }

 for(int i = 0; i < 3; ++i) {
  NSRect ir = [self modeItemRectAtIndex:i];
  BOOL isActive = (self.themeMode == i);
  if(isActive) {
   NSRect pillRect = NSInsetRect(ir, 3, 2);
   NSBezierPath* pill = [NSBezierPath bezierPathWithRoundedRect:pillRect xRadius:6 yRadius:6];
   [[NSColor.whiteColor colorWithAlphaComponent:0.55] setFill];
   [pill fill];
  }
  NSString* sym = (i == 0) ? @"✦" : ((i == 1) ? @"☼" : @"☾");
  CGFloat fontSize = (i == 0) ? 12.0 : ((i == 1) ? 14.0 : 13.0);
  NSColor* symColor = isActive ? NSColor.labelColor : [NSColor.labelColor colorWithAlphaComponent:0.45];
  NSMutableParagraphStyle* ps = [NSMutableParagraphStyle new];
  ps.alignment = NSTextAlignmentCenter;
  NSRect textRect = NSOffsetRect(ir, 0, (i == 1 ? -1 : 0));
  [sym drawInRect:textRect withAttributes:@{
   NSFontAttributeName: [NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium],
   NSForegroundColorAttributeName: symColor,
   NSParagraphStyleAttributeName: ps
  }];
 }

 for(size_t i = 0; i < _bubbles.size(); ++i) {
  NSPoint bp = [self pointForBubble:_bubbles[i]];
  CGFloat r = _bubbles[i].radius;
  NSRect bRect = NSMakeRect(bp.x - r, bp.y - r, r * 2.0, r * 2.0);
  NSBezierPath* bPath = [NSBezierPath bezierPathWithOvalInRect:bRect];

  [NSGraphicsContext saveGraphicsState];
  NSShadow* sh = [NSShadow new];
  sh.shadowBlurRadius = 4.0;
  sh.shadowOffset = NSMakeSize(0, -2);
  sh.shadowColor = [NSColor.blackColor colorWithAlphaComponent:0.16];
  [sh set];
  [NSColor.whiteColor setFill];
  [bPath fill];
  [NSGraphicsContext restoreGraphicsState];

  NSColor* bubbleCol = ColorFromHex(_bubbles[i].hex) ?: (self.accentColor ?: ColorSRGB(0.95, 0.65, 0.72));
  [bubbleCol setFill];
  [bPath fill];

  [NSColor.whiteColor setStroke];
  bPath.lineWidth = 2.4;
  [bPath stroke];

  // Active selection ring around selected bubble
  if((int)i == _selectedBubbleIndex) {
   NSRect selRect = NSInsetRect(bRect, -3.5, -3.5);
   NSBezierPath* selRing = [NSBezierPath bezierPathWithOvalInRect:selRect];
   [[NSColor.whiteColor colorWithAlphaComponent:0.95] setStroke];
   selRing.lineWidth = 2.0;
   [selRing stroke];
  }
 }

 NSMutableParagraphStyle* stPs = [NSMutableParagraphStyle new];
 stPs.alignment = NSTextAlignmentCenter;
 NSDictionary* stAttr = @{
  NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
  NSForegroundColorAttributeName: [NSColor.labelColor colorWithAlphaComponent:0.40],
  NSParagraphStyleAttributeName: stPs
 };
 [@"–" drawInRect:[self minusRect] withAttributes:stAttr];
 [@"+" drawInRect:[self plusRect] withAttributes:stAttr];

 [NSGraphicsContext restoreGraphicsState];

 [[NSColor.blackColor colorWithAlphaComponent:0.06] setStroke];
 clip.lineWidth = 1.0;
 [clip stroke];
}
@end

@interface SlateThemeCardView : NSVisualEffectView
@property(strong) SlateThemePreviewCanvas* canvas;
@property(strong) SlateSwatchRowView* swatchRow;
@property(strong) SlateWavySlider* wavySlider;
@property(strong) SlateGranitePreviewView* granitePreview;
@end
@implementation SlateThemeCardView
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return YES; }
- (instancetype)initWithFrame:(NSRect)frame {
 self = [super initWithFrame:frame];
 if(self) {
  self.material = NSVisualEffectMaterialPopover;
  self.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  self.state = NSVisualEffectStateActive;
  self.wantsLayer = YES;
  self.layer.cornerRadius = 18.0;
  self.layer.masksToBounds = YES;
  self.layer.borderWidth = 1.0;
  self.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:0.25].CGColor;

  _canvas = [[SlateThemePreviewCanvas alloc] initWithFrame:NSMakeRect(10, 10, 236, 194)];
  [self addSubview:_canvas];

  _swatchRow = [[SlateSwatchRowView alloc] initWithFrame:NSMakeRect(10, 212, 236, 32)];
  [self addSubview:_swatchRow];

  _wavySlider = [[SlateWavySlider alloc] initWithFrame:NSMakeRect(10, 252, 172, 60)];
  [self addSubview:_wavySlider];

  _granitePreview = [[SlateGranitePreviewView alloc] initWithFrame:NSMakeRect(190, 255, 54, 54)];
  [self addSubview:_granitePreview];
 }
 return self;
}
@end

@interface SlateThemePanel : NSPanel
@property(weak) SlateDelegate* slateDelegate;
@property(readonly) SlateThemeCardView* card;
+ (instancetype)sharedPanel;
- (void)showForSlateDelegate:(SlateDelegate*)delegate;
- (void)updateFromDelegate;
@end
@implementation SlateThemePanel {
 SlateThemeCardView* _card;
}
- (SlateThemeCardView*)card { return _card; }
static SlateThemePanel* s_sharedThemePanel = nil;
+ (instancetype)sharedPanel {
 if(!s_sharedThemePanel) {
  s_sharedThemePanel = [[SlateThemePanel alloc] initWithContentRect:NSMakeRect(0, 0, 256, 324)
      styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
      backing:NSBackingStoreBuffered defer:NO];
  s_sharedThemePanel.opaque = NO;
  s_sharedThemePanel.backgroundColor = NSColor.clearColor;
  s_sharedThemePanel.hasShadow = YES;
  s_sharedThemePanel.hidesOnDeactivate = YES;
  s_sharedThemePanel.floatingPanel = YES;
  s_sharedThemePanel.becomesKeyOnlyIfNeeded = YES;
  s_sharedThemePanel.releasedWhenClosed = NO;
  s_sharedThemePanel.level = NSPopUpMenuWindowLevel;

  SlateThemeCardView* card = [[SlateThemeCardView alloc] initWithFrame:NSMakeRect(0, 0, 256, 324)];
  s_sharedThemePanel.contentView = card;
  s_sharedThemePanel->_card = card;

  __weak SlateThemePanel* weakPanel = s_sharedThemePanel;

  card.canvas.onModeChanged = ^(int newMode) {
   SlateThemePanel* strongPanel = weakPanel;
   if(!strongPanel || !strongPanel.slateDelegate) return;
   strongPanel.slateDelegate.themeMode = newMode;
   [strongPanel.slateDelegate applyPlateChrome];
   [strongPanel.slateDelegate persistUiPrefs];
   [strongPanel updateFromDelegate];
  };

  card.canvas.onBubbleSelected = ^(int idx, NSString* hex) {
   SlateThemePanel* strongPanel = weakPanel;
   if(!strongPanel) return;
   strongPanel->_card.swatchRow.selectedHex = hex;
  };

  card.canvas.onColorAdjusted = ^(NSString* hex) {
   SlateThemePanel* strongPanel = weakPanel;
   if(!strongPanel || !strongPanel.slateDelegate) return;
   strongPanel.slateDelegate.accentId = @"custom";
   strongPanel.slateDelegate.accentHex = [strongPanel->_card.canvas primaryHex];
   strongPanel.slateDelegate.accentHex2 = [strongPanel->_card.canvas secondaryHex];
   [strongPanel.slateDelegate syncCurrentSpaceAccentFromGlobal];
   [strongPanel.slateDelegate applyPlateChrome];
   [strongPanel.slateDelegate persistUiPrefs];
   [strongPanel.slateDelegate rebuildAccentMenu];
   strongPanel->_card.swatchRow.selectedHex = hex;
  };

  card.swatchRow.onSelectHex = ^(NSString* hex) {
   SlateThemePanel* strongPanel = weakPanel;
   if(!strongPanel || !strongPanel.slateDelegate) return;
   [strongPanel->_card.canvas setSelectedBubbleHex:hex];
   strongPanel.slateDelegate.accentId = @"custom";
   strongPanel.slateDelegate.accentHex = [strongPanel->_card.canvas primaryHex];
   strongPanel.slateDelegate.accentHex2 = [strongPanel->_card.canvas secondaryHex];
   [strongPanel.slateDelegate syncCurrentSpaceAccentFromGlobal];
   [strongPanel.slateDelegate applyPlateChrome];
   [strongPanel.slateDelegate persistUiPrefs];
   [strongPanel.slateDelegate rebuildAccentMenu];
  };

  card.wavySlider.onValueChanged = ^(CGFloat val) {
   SlateThemePanel* strongPanel = weakPanel;
   if(!strongPanel || !strongPanel.slateDelegate) return;
   strongPanel.slateDelegate.graniteIntensity = val;
   strongPanel->_card.granitePreview.intensity = val;
   strongPanel->_card.canvas.graniteIntensity = val;
   [strongPanel->_card.canvas setNeedsDisplay:YES];
   [strongPanel.slateDelegate applyPlateChrome];
   [strongPanel.slateDelegate persistUiPrefs];
  };

  card.granitePreview.onToggle = ^{
   SlateThemePanel* strongPanel = weakPanel;
   if(!strongPanel || !strongPanel.slateDelegate) return;
   CGFloat nextVal = (strongPanel.slateDelegate.graniteIntensity > 0.05) ? 0.0 : 0.45;
   strongPanel.slateDelegate.graniteIntensity = nextVal;
   strongPanel->_card.wavySlider.value = nextVal;
   strongPanel->_card.granitePreview.intensity = nextVal;
   strongPanel->_card.canvas.graniteIntensity = nextVal;
   [strongPanel->_card.canvas setNeedsDisplay:YES];
   [strongPanel.slateDelegate applyPlateChrome];
   [strongPanel.slateDelegate persistUiPrefs];
  };
 }
 return s_sharedThemePanel;
}
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)cancelOperation:(id)sender {
 [self orderOut:nil];
}
- (void)updateFromDelegate {
 if(!self.slateDelegate) return;
 const BOOL systemDark = [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
 const BOOL isDark = (self.slateDelegate.themeMode == 1) ? NO : ((self.slateDelegate.themeMode == 2) ? YES : systemDark);

 NSString* effId = [self.slateDelegate effectiveAccentId];
 NSString* effHex = [self.slateDelegate effectiveAccentHex];
 NSString* effHex2 = [self.slateDelegate effectiveAccentHex2];
 NSColor* col = ChromeAccent(effId, effHex, isDark);
 _card.canvas.accentColor = col;
 _card.canvas.graniteIntensity = self.slateDelegate.graniteIntensity;
 _card.canvas.themeMode = self.slateDelegate.themeMode;
 if(effHex.length) {
  [_card.canvas setPrimaryHex:effHex secondaryHex:effHex2 ?: @""];
 }
 [_card.canvas setNeedsDisplay:YES];

 NSString* currentSelHex = [_card.canvas selectedBubbleHex];
 _card.swatchRow.selectedHex = currentSelHex.length ? currentSelHex : (effHex.length ? effHex : HexFromColor(col));

 _card.wavySlider.value = self.slateDelegate.graniteIntensity;
 _card.granitePreview.intensity = self.slateDelegate.graniteIntensity;
}
- (void)showForSlateDelegate:(SlateDelegate*)delegate {
 if(self.isVisible && self.slateDelegate == delegate) {
  [self orderOut:nil];
  return;
 }
 self.slateDelegate = delegate;
 [self updateFromDelegate];

 NSRect winFrame = delegate.window.frame;
 const CGFloat w = 256.0;
 const CGFloat h = 324.0;
 CGFloat x = NSMaxX(winFrame) - w - 24.0;
 CGFloat y = NSMaxY(winFrame) - h - 54.0;
 [self setFrame:NSMakeRect(x, y, w, h) display:YES];

 [delegate.window addChildWindow:self ordered:NSWindowAbove];
 [self makeKeyAndOrderFront:nil];
}
@end

static NSString* SimplifiedDisplayURL(NSString* raw) {
 if(!raw.length || [raw isEqualToString:@"about:blank"] || [raw isEqualToString:@"about:blank#popup"]) return @"";
 NSURL* u = [NSURL URLWithString:raw];
 if(!u) return raw;
 NSString* scheme = u.scheme.lowercaseString;
 if([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
  NSString* host = u.host;
  if(!host.length) return raw;
  if([host.lowercaseString hasPrefix:@"www."]) host = [host substringFromIndex:4];
  if(u.port && u.port.integerValue != 80 && u.port.integerValue != 443) {
   return [NSString stringWithFormat:@"%@:%@", host, u.port];
  }
  return host;
 }
 if(u.isFileURL && u.lastPathComponent.length) return u.lastPathComponent;
 return raw;
}
static NSString* DisplayURLForOmnibox(NSString* raw, BOOL revealFull) {
 if(!raw.length || [raw isEqualToString:@"about:blank"] || [raw isEqualToString:@"about:blank#popup"]) return @"";
 return revealFull ? raw : SimplifiedDisplayURL(raw);
}

@interface SlateOmnibox : NSView
@property(strong) NSView* surface;
@property(strong) NSTrackingArea* hoverTrackingArea;
@property(strong) NSColor* barColor;
@property(nonatomic, assign) BOOL hovered;
@property(nonatomic, assign) BOOL focused;
@property(copy) void (^onHoverChanged)(BOOL hovered);
- (void)applyContrast;
- (void)shake;
@end
@implementation SlateAddressField
- (void)shake {
 CAKeyframeAnimation* anim=[CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
 anim.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
 anim.duration=0.45;
 anim.values=@[ @(0), @(-9), @(9), @(-7), @(7), @(-4), @(4), @(-1), @(1), @(0) ];
 [self.layer addAnimation:anim forKey:@"shake"];
 if(self.superview && [self.superview respondsToSelector:@selector(shake)]) {
  [(id)self.superview shake];
 }
}
- (void)selectEntireText {
 NSTextView* editor = (NSTextView*)self.currentEditor;
 if (!editor || ![editor isKindOfClass:NSTextView.class]) return;
 NSColor* ink = NSColor.labelColor;
 if([self.delegate respondsToSelector:@selector(barInk)]) {
  NSColor* bi = [(id)self.delegate barInk];
  if(bi) ink = bi;
 }
 editor.selectedTextAttributes = @{
  NSBackgroundColorAttributeName: [ink colorWithAlphaComponent:0.16],
  NSForegroundColorAttributeName: ink
 };
 editor.selectedRange = NSMakeRange(0, editor.string.length);
}
- (BOOL)becomeFirstResponder {
 // Expand simplified display host (e.g. "cnn.com") to the full URL synchronously BEFORE the
 // field editor attaches so the very first keystroke, Cmd+C, or Cmd+V acts on the full URL
 // immediately without ever being overwritten or swallowed.
 if (self.onPrepareForFocus) {
  NSString* full = self.onPrepareForFocus();
  if (full != nil && ![self.stringValue isEqualToString:full]) {
   self.stringValue = full;
  }
 }
 BOOL ok = [super becomeFirstResponder];
 if (ok) {
  self.focusedAt = CACurrentMediaTime();
  if ([self.superview isKindOfClass:SlateOmnibox.class]) ((SlateOmnibox*)self.superview).focused=YES;
  [self selectEntireText];
  if (self.onDidFocus) self.onDidFocus();
 }
 return ok;
}
- (void)mouseDown:(NSEvent*)event {
 if (!self.currentEditor) {
  [self.window makeFirstResponder:self];
  [self selectEntireText];
  return;
 }
 if (event.clickCount >= 3 ||
     (event.clickCount == 2 && (CACurrentMediaTime() - self.focusedAt) < 0.45)) {
  [self selectEntireText];
  return;
 }
 [super mouseDown:event];
}
- (BOOL)resignFirstResponder {
 BOOL ok=[super resignFirstResponder];
 if(ok && [self.superview isKindOfClass:SlateOmnibox.class]) ((SlateOmnibox*)self.superview).focused=NO;
 return ok;
}
@end
@implementation SlateOmnibox
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent*)event {
 SlateAddressField* field = nil;
 for (NSView* sub in self.subviews) {
  if ([sub isKindOfClass:SlateAddressField.class]) { field = (SlateAddressField*)sub; break; }
 }
 if (field) {
  if (!field.currentEditor) {
   [self.window makeFirstResponder:field];
   [field selectEntireText];
  } else if (event.clickCount >= 2) {
   [field selectEntireText];
  }
  return;
 }
 [super mouseDown:event];
}
- (instancetype)initWithFrame:(NSRect)frame {
 self=[super initWithFrame:frame];
 if(self) {
  self.wantsLayer=YES;
  self.layer.cornerRadius=kOmniboxHeight/2.0;
  if(@available(macOS 11.0, *)) {
   self.layer.cornerCurve=kCACornerCurveContinuous;
  }
  self.layer.masksToBounds=NO;
  self.layer.borderWidth=1.0;
  self.layer.shadowColor=NSColor.blackColor.CGColor;
  self.layer.shadowRadius=6.0;
  self.layer.shadowOffset=CGSizeMake(0,-2);
  _surface=[[NSView alloc] initWithFrame:self.bounds];
  _surface.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
  _surface.wantsLayer=YES;
  _surface.layer.cornerRadius=kOmniboxHeight/2.0;
  _surface.layer.masksToBounds=YES;
  [self addSubview:_surface positioned:NSWindowBelow relativeTo:nil];
  [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(accessibilityDisplayChanged:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
  [self applyContrast];
 }
 return self;
}
- (void)dealloc {
 [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
}
- (void)accessibilityDisplayChanged:(NSNotification*)notification { [self applyContrast]; }
- (void)setHovered:(BOOL)hovered {
 if(_hovered!=hovered) {
  _hovered=hovered;
  [self applyContrast];
  if(self.onHoverChanged) self.onHoverChanged(hovered);
 }
}
- (void)setFocused:(BOOL)focused { if(_focused!=focused) { _focused=focused; [self applyContrast]; } }
- (void)updateTrackingAreas {
 [super updateTrackingAreas];
 if(_hoverTrackingArea) [self removeTrackingArea:_hoverTrackingArea];
 _hoverTrackingArea=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingInVisibleRect|NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow owner:self userInfo:nil];
 [self addTrackingArea:_hoverTrackingArea];
}
- (void)mouseEntered:(NSEvent*)event { self.hovered=YES; }
- (void)mouseExited:(NSEvent*)event { self.hovered=NO; }
- (void)layout {
 [super layout];
 const CGFloat h=NSHeight(self.bounds);
 const CGFloat r=round(h/2.0);
 self.layer.cornerRadius=r;
 _surface.layer.cornerRadius=r;
 if(@available(macOS 11.0, *)) {
  self.layer.cornerCurve=kCACornerCurveContinuous;
  _surface.layer.cornerCurve=kCACornerCurveContinuous;
 }
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 CGPathRef path=CGPathCreateWithRoundedRect(self.bounds, r, r, NULL);
 self.layer.shadowPath=path;
 CGPathRelease(path);
 [CATransaction commit];
}
- (void)viewDidChangeEffectiveAppearance { [self applyContrast]; }
- (void)applyContrast {
 NSWorkspace* workspace=[NSWorkspace sharedWorkspace];
 const BOOL opaque=workspace.accessibilityDisplayShouldReduceTransparency;
 const BOOL contrast=workspace.accessibilityDisplayShouldIncreaseContrast;
 const BOOL dark=self.barColor ? ColorIsDark(self.barColor)
  : [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
 // Keep the pill whisper-translucent and hue-matched to the toolbar background rather than
 // washing dark/colored toolbars out with heavy neutral gray.
 NSColor* neutralTint=dark ? NSColor.whiteColor : NSColor.blackColor;
 NSColor* baseSrgb=self.barColor ? [self.barColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace] : nil;
 NSColor* adaptiveTint=baseSrgb
  ? ([baseSrgb blendedColorWithFraction:dark ? 0.55 : 0.65 ofColor:neutralTint] ?: neutralTint)
  : neutralTint;
 CGFloat fillAlpha=dark
  ? (self.focused ? 0.125 : (self.hovered ? 0.085 : 0.045))
  : (self.focused ? 0.095 : (self.hovered ? 0.065 : 0.035));
 CGFloat edgeAlpha=contrast ? 0.28 : (self.focused ? 0.20 : (self.hovered ? 0.12 : 0.065));
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 _surface.layer.backgroundColor=(opaque ? NSColor.controlBackgroundColor : [adaptiveTint colorWithAlphaComponent:fillAlpha]).CGColor;
 self.layer.borderWidth=contrast ? 1.0 : 0.75;
 self.layer.borderColor=[adaptiveTint colorWithAlphaComponent:edgeAlpha].CGColor;
 self.layer.shadowOpacity=(opaque || !self.focused) ? 0.0 : 0.04;
 [CATransaction commit];
}
- (void)shake {
 CAKeyframeAnimation* anim=[CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
 anim.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
 anim.duration=0.45;
 anim.values=@[ @(0), @(-9), @(9), @(-7), @(7), @(-4), @(4), @(-1), @(1), @(0) ];
 [self.layer addAnimation:anim forKey:@"shake"];

 CGColorRef origBorder=self.layer.borderColor;
 if(origBorder) CGColorRetain(origBorder);
 NSColor* alertRed=[NSColor colorWithCalibratedRed:0.92 green:0.26 blue:0.26 alpha:0.45];
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
  ctx.duration=0.15;
  self.layer.borderColor=alertRed.CGColor;
 } completionHandler:^{
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
   [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx2) {
    ctx2.duration=0.25;
    self.layer.borderColor=origBorder;
   } completionHandler:^{
    if(origBorder) CGColorRelease(origBorder);
   }];
  });
 }];
}
@end
@interface SlateHomeOrb : NSView
@property(weak) SlateDelegate* owner;
@property(copy) NSString* ident;
@property(copy) NSString* caption;
@property(copy) NSString* detail;
@property(strong) NSImage* glyph;
@property BOOL folder;
@property BOOL pressed;
@end
@implementation SlateHomeOrb
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)drawRect:(NSRect)dirty {
 NSColor* ink=self.owner.barInk ?: NSColor.labelColor;
 NSColor* muted=self.owner.barMuted ?: NSColor.secondaryLabelColor;
 const CGFloat side=48;
 NSRect bubble=NSMakeRect(NSMidX(self.bounds)-side/2.0, 6, side, side);
 NSBezierPath* path=[NSBezierPath bezierPathWithRoundedRect:bubble xRadius:side/2.0 yRadius:side/2.0];
 [[ink colorWithAlphaComponent:self.pressed?0.20:0.10] setFill];
 [path fill];
 if(self.glyph) {
  NSRect icon=NSInsetRect(bubble, 12, 12);
  [self.glyph drawInRect:icon fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
 }
 NSMutableParagraphStyle* style=[NSMutableParagraphStyle new];
 style.alignment=NSTextAlignmentCenter;
 style.lineBreakMode=NSLineBreakByTruncatingTail;
 NSRect title=NSMakeRect(2, 58, NSWidth(self.bounds)-4, 16);
 [(self.caption ?: @"") drawInRect:title withAttributes:@{
  NSFontAttributeName:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
  NSForegroundColorAttributeName:ink,
  NSParagraphStyleAttributeName:style
 }];
 NSRect host=NSMakeRect(2, 74, NSWidth(self.bounds)-4, 14);
 [(self.detail ?: @"") drawInRect:host withAttributes:@{
  NSFontAttributeName:[NSFont systemFontOfSize:10 weight:NSFontWeightRegular],
  NSForegroundColorAttributeName:muted,
  NSParagraphStyleAttributeName:style
 }];
}
- (void)mouseDown:(NSEvent*)event { self.pressed=YES; self.needsDisplay=YES; }
- (void)mouseUp:(NSEvent*)event {
 self.pressed=NO; self.needsDisplay=YES;
 NSPoint local=[self convertPoint:event.locationInWindow fromView:nil];
 if(!NSPointInRect(local, self.bounds)) return;
 if(self.folder) [self.owner openHomeGroupIdent:self.ident];
 else [self.owner openHomeAddress:self.ident];
}
@end
@interface SlateHomeBoard : NSView
@property(weak) SlateDelegate* owner;
@property(nonatomic, strong) NSColor* wash;
@property(strong) NSTextField* greeting;
@property(strong) NSView* brandGroup;
@property(strong) NSImageView* brandGlyph;
@property(strong) SlateOmniboxCard* omniboxCard;
@property(strong) NSMutableArray<SlateHomeOrb*>* orbs;
@property(strong) NSTimer* greetingTimer;
@property(strong) CALayer* customBgLayer;
@property(strong) CALayer* customBgScrimLayer;
@property(strong) NSButton* bgPickerButton;
- (void)startGreetingTimer;
- (void)stopGreetingTimer;
- (void)updateGreetingMessage;
- (void)reloadCustomBackground;
@end
@implementation SlateHomeBoard
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (instancetype)initWithFrame:(NSRect)frame {
 self=[super initWithFrame:frame];
 if(self) {
  self.wantsLayer=YES;
  self.layerContentsRedrawPolicy=NSViewLayerContentsRedrawOnSetNeedsDisplay;
  _orbs=[NSMutableArray array];
  _greeting=[NSTextField labelWithString:@""];
  _greeting.drawsBackground=NO;
  _greeting.selectable=NO;
  NSFontDescriptor* serif=[[NSFont systemFontOfSize:40 weight:NSFontWeightLight].fontDescriptor
   fontDescriptorWithDesign:NSFontDescriptorSystemDesignSerif];
  _greeting.font=[NSFont fontWithDescriptor:serif size:40] ?: [NSFont systemFontOfSize:40 weight:NSFontWeightLight];
  _greeting.translatesAutoresizingMaskIntoConstraints=YES;
  [self addSubview:_greeting];
  _brandGroup=[[NSView alloc] initWithFrame:NSZeroRect];
  [self addSubview:_brandGroup];
  _brandGlyph=[[NSImageView alloc] initWithFrame:NSZeroRect];
  _brandGlyph.image=BrowserGlyphImage();
  _brandGlyph.imageScaling=NSImageScaleProportionallyUpOrDown;
  _brandGlyph.translatesAutoresizingMaskIntoConstraints=YES;
  _brandGlyph.accessibilityLabel=@"Slate";
  [self addSubview:_brandGlyph];
  _omniboxCard=[[SlateOmniboxCard alloc] initWithDelegate:nil];
  _omniboxCard.translatesAutoresizingMaskIntoConstraints=NO;
  [_brandGroup addSubview:_omniboxCard];
  [NSLayoutConstraint activateConstraints:@[
   [_omniboxCard.leadingAnchor constraintEqualToAnchor:_brandGroup.leadingAnchor],
   [_omniboxCard.trailingAnchor constraintEqualToAnchor:_brandGroup.trailingAnchor],
   [_omniboxCard.topAnchor constraintEqualToAnchor:_brandGroup.topAnchor],
   [_omniboxCard.bottomAnchor constraintEqualToAnchor:_brandGroup.bottomAnchor]
  ]];
  _brandGlyph.alphaValue=0.14;
  _brandGlyph.hidden=NO;
  _greeting.hidden=YES;

  // Custom New Tab background photo layer + subtle protective scrim (0% idle CPU)
  _customBgLayer = [CALayer layer];
  _customBgLayer.contentsGravity = kCAGravityResizeAspectFill;
  _customBgLayer.masksToBounds = YES;
  _customBgLayer.hidden = YES;
  [self.layer insertSublayer:_customBgLayer atIndex:0];

  _customBgScrimLayer = [CALayer layer];
  _customBgScrimLayer.hidden = YES;
  [self.layer insertSublayer:_customBgScrimLayer above:_customBgLayer];

  // Minimalist bottom-right New Tab background picker button
  _bgPickerButton = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
  _bgPickerButton.bordered = NO;
  _bgPickerButton.bezelStyle = NSBezelStyleRegularSquare;
  _bgPickerButton.imagePosition = NSImageOnly;
  _bgPickerButton.image = SlateCachedSymbol(@"photo", @"New Tab Background", 13.0, NSFontWeightMedium);
  _bgPickerButton.toolTip = @"Customize New Tab Background";
  _bgPickerButton.wantsLayer = YES;
  _bgPickerButton.layer.cornerRadius = 14.0;
  _bgPickerButton.alphaValue = 0.42;
  _bgPickerButton.target = self;
  _bgPickerButton.action = @selector(bgPickerClicked:);
  [self addSubview:_bgPickerButton];

  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(reloadCustomBackground)
                                               name:@"SlateNewTabBackgroundDidChange"
                                             object:nil];
  [self reloadCustomBackground];
 }
 return self;
}
- (void)setWash:(NSColor*)wash {
 _wash=wash;
 if(self.customBgLayer && !self.customBgLayer.hidden) return;
 NSColor* ink = wash ? InkOn(wash) : NSColor.labelColor;
 self.brandGlyph.contentTintColor = ink;
 self.bgPickerButton.contentTintColor = ink;
}
- (void)reloadCustomBackground {
 NSString* path = [NSUserDefaults.standardUserDefaults stringForKey:@"SlateNewTabBackgroundPath"];
 if(path.length && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
  NSImage* img = [[NSImage alloc] initWithContentsOfFile:path];
  if(img && img.isValid) {
   // Sample average center luminance (8x8 downsample, <0.2ms once on load) to adapt icon & omnibox contrast.
   BOOL photoIsDark = YES;
   CGImageRef cgImg = [img CGImageForProposedRect:NULL context:nil hints:nil];
   if(cgImg) {
    unsigned char px[8 * 8 * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 8, 8, 8, 8 * 4, cs, kCGImageAlphaPremultipliedLast);
    if(ctx) {
     CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
     CGContextDrawImage(ctx, CGRectMake(0, 0, 8, 8), cgImg);
     double lumaSum = 0.0;
     int count = 0;
     for(int y = 2; y <= 5; y++) {
      for(int x = 2; x <= 5; x++) {
       int off = (y * 8 + x) * 4;
       lumaSum += (0.2126 * px[off] + 0.7152 * px[off + 1] + 0.0722 * px[off + 2]) / 255.0;
       count++;
      }
     }
     photoIsDark = (count > 0 ? (lumaSum / count) : 0.4) < 0.56;
     CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
   }
   [CATransaction begin];
   [CATransaction setDisableActions:YES];
   self.customBgLayer.contents = img;
   self.customBgLayer.hidden = NO;
   self.customBgScrimLayer.hidden = NO;
   self.customBgScrimLayer.backgroundColor = [NSColor colorWithCalibratedWhite:(photoIsDark ? 0.0 : 1.0) alpha:(photoIsDark ? 0.22 : 0.16)].CGColor;
   [CATransaction commit];
   NSColor* adaptiveInk = photoIsDark ? NSColor.whiteColor : [NSColor colorWithCalibratedWhite:0.08 alpha:1.0];
   self.brandGlyph.contentTintColor = adaptiveInk;
   self.brandGlyph.alphaValue = 0.62;
   self.brandGlyph.wantsLayer = YES;
   self.brandGlyph.layer.shadowColor = (photoIsDark ? NSColor.blackColor : NSColor.whiteColor).CGColor;
   self.brandGlyph.layer.shadowOpacity = 0.45f;
   self.brandGlyph.layer.shadowRadius = 10.0;
   self.brandGlyph.layer.shadowOffset = CGSizeMake(0, -1);
   self.bgPickerButton.contentTintColor = adaptiveInk;
   self.bgPickerButton.alphaValue = 0.72;
   [self.omniboxCard setOverPhotoBackground:YES photoDark:photoIsDark];
   [self setNeedsDisplay:YES];
   return;
  }
 }
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 self.customBgLayer.contents = nil;
 self.customBgLayer.hidden = YES;
 self.customBgScrimLayer.hidden = YES;
 [CATransaction commit];
 self.brandGlyph.alphaValue = 0.14;
 if(self.brandGlyph.layer) self.brandGlyph.layer.shadowOpacity = 0.0f;
 self.bgPickerButton.alphaValue = 0.42;
 [self.omniboxCard setOverPhotoBackground:NO photoDark:YES];
 if(self.wash) self.wash = self.wash;
 [self setNeedsDisplay:YES];
}
- (void)bgPickerClicked:(id)sender {
 (void)sender;
 NSMenu* menu = [[NSMenu alloc] initWithTitle:@"New Tab Background"];
 NSMenuItem* choose = [menu addItemWithTitle:@"Choose Background Image…" action:@selector(chooseNewTabBackground:) keyEquivalent:@""];
 choose.target = self;
 NSString* cur = [NSUserDefaults.standardUserDefaults stringForKey:@"SlateNewTabBackgroundPath"];
 if(cur.length) {
  NSMenuItem* clear = [menu addItemWithTitle:@"Remove Background" action:@selector(clearNewTabBackground:) keyEquivalent:@""];
  clear.target = self;
 }
 [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(self.bgPickerButton.bounds) + 4) inView:self.bgPickerButton];
}
- (void)chooseNewTabBackground:(id)sender {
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
 [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
  if(result != NSModalResponseOK || !panel.URL) return;
  NSString* support = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
  NSString* dir = [support stringByAppendingPathComponent:@"Slate"];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  NSString* ext = panel.URL.pathExtension.length ? panel.URL.pathExtension.lowercaseString : @"png";
  NSString* dest = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"newtab_background.%@", ext]];
  [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
  NSError* copyErr = nil;
  if([[NSFileManager defaultManager] copyItemAtPath:panel.URL.path toPath:dest error:&copyErr]) {
   [NSUserDefaults.standardUserDefaults setObject:dest forKey:@"SlateNewTabBackgroundPath"];
   [[NSNotificationCenter defaultCenter] postNotificationName:@"SlateNewTabBackgroundDidChange" object:nil];
  }
 }];
}
- (void)clearNewTabBackground:(id)sender {
 (void)sender;
 NSString* cur = [NSUserDefaults.standardUserDefaults stringForKey:@"SlateNewTabBackgroundPath"];
 if(cur.length) [[NSFileManager defaultManager] removeItemAtPath:cur error:nil];
 [NSUserDefaults.standardUserDefaults removeObjectForKey:@"SlateNewTabBackgroundPath"];
 [[NSNotificationCenter defaultCenter] postNotificationName:@"SlateNewTabBackgroundDidChange" object:nil];
}
- (void)dealloc {
 [[NSNotificationCenter defaultCenter] removeObserver:self];
 [self stopGreetingTimer];
}
- (void)startGreetingTimer {
 [self stopGreetingTimer];
 [self updateGreetingMessage];
}
- (void)stopGreetingTimer {
 if(_greetingTimer) { [_greetingTimer invalidate]; _greetingTimer=nil; }
 [[NSNotificationCenter defaultCenter] removeObserver:self name:NSSystemClockDidChangeNotification object:nil];
 [[NSNotificationCenter defaultCenter] removeObserver:self name:NSCalendarDayChangedNotification object:nil];
}
- (void)onClockChanged:(NSNotification*)note {
 [self updateGreetingMessage];
}
- (void)viewWillMoveToWindow:(NSWindow*)newWindow {
 [super viewWillMoveToWindow:newWindow];
 [self stopGreetingTimer];
}
- (void)updateGreetingMessage {
  const auto* curTab=self.owner ? [self.owner selectedTab] : nullptr;
  const BOOL isIncog=curTab && curTab->incognito;
  if(isIncog) {
   const BOOL vpnOn = [SlatePrivacySecurity isIncognitoTunnelActive];
   self.greeting.stringValue = vpnOn ? @"Private Browsing · VPN" : @"Private Browsing";
   self.greeting.font = [NSFont systemFontOfSize:26 weight:NSFontWeightMedium];
   self.greeting.hidden = NO;
   self.omniboxCard.placeholder = @"Search or enter address privately";
  } else {
   self.greeting.stringValue=@"";
   self.greeting.hidden=YES;
   self.omniboxCard.placeholder=@"Go anywhere…";
  }
  self.greeting.textColor=isIncog ? [NSColor colorWithCalibratedRed:0.86 green:0.82 blue:1.0 alpha:0.95] : (self.owner.barInk ?: NSColor.labelColor);
  [self setNeedsLayout:YES];
  [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirty {
  CGContextRef ctx = (CGContextRef)[[NSGraphicsContext currentContext] CGContext];
  if (!ctx) return;

  const CGFloat w = NSWidth(self.bounds);
  const CGFloat h = NSHeight(self.bounds);
  if (w <= 0 || h <= 0) return;

  const auto* curTab = self.owner ? [self.owner selectedTab] : nullptr;
  const BOOL isIncog = curTab && curTab->incognito;
  if (!isIncog && self.customBgLayer && !self.customBgLayer.hidden) return;
  const BOOL isDark = isIncog ? YES
    : ((self.owner && self.owner.themeMode == 1) ? NO
    : ((self.owner && self.owner.themeMode == 2) ? YES
    : [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua]));

  NSColor* accent = isIncog ? ColorSRGB(0.45, 0.34, 0.85) : ChromeAccent([self.owner effectiveAccentId], [self.owner effectiveAccentHex], isDark);
  NSColor* srgb = [accent colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: accent;
  CGFloat r = 0, g = 0, b = 0, a = 1;
  [srgb getRed:&r green:&g blue:&b alpha:&a];
  CGFloat hue = 0, sat = 0, bri = 0;
  [srgb getHue:&hue saturation:&sat brightness:&bri alpha:&a];

  CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();

  // Base Canvas Vertical Background Gradient is provided seamlessly by root chromeGradientLayer across the entire window.

  // 2. Progressive Blurred Thermal Heat Map in bottom-right corner (Adaptive to Accent, Dimmed & Ultra-Blurred)
  const int bw = (int)ceil(w * 0.5);
  const int bh = (int)ceil(h * 0.5);
  if (bw > 10 && bh > 10) {
    CGContextRef bctx = CGBitmapContextCreate(NULL, bw, bh, 8, bw * 4, colorSpace, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (bctx) {
      const CGPoint hc = CGPointMake(bw * 0.90, bh * 0.82);
      const CGFloat sc = 0.5;

      auto WrapHue = [](CGFloat h_val) -> CGFloat {
        while (h_val < 0.0) h_val += 1.0;
        while (h_val >= 1.0) h_val -= 1.0;
        return h_val;
      };

      auto SetZoneColor = [&](CGFloat h_offset, CGFloat s_mult, CGFloat s_add, CGFloat b_val, CGFloat a_val) {
        CGFloat zh = WrapHue(hue + h_offset);
        CGFloat zs = MAX(0.12, MIN(1.0, sat * s_mult + s_add));
        NSColor* c = [NSColor colorWithHue:zh saturation:zs brightness:b_val alpha:a_val];
        NSColor* rgb = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: c;
        CGFloat zr = 0, zg = 0, zb = 0, za = 1;
        [rgb getRed:&zr green:&zg blue:&zb alpha:&za];
        CGContextSetRGBFillColor(bctx, zr, zg, zb, za);
      };

      if (!isDark) {
        // Light mode adaptive thermal heat zones (Dimmed, Muffled & Soft)
        // Zone 1: Broad atmospheric aura (flaring up-left)
        SetZoneColor(-0.070, 1.10, 0.15, 0.85, 0.48);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 240 * sc, hc.y - 280 * sc, 460 * sc, 480 * sc));

        // Zone 2: Outer thermal plume (flaring up-left)
        SetZoneColor(-0.035, 1.15, 0.20, 0.94, 0.60);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 200 * sc, hc.y - 210 * sc, 380 * sc, 390 * sc));

        // Zone 3: Solar body
        SetZoneColor(0.030, 1.05, 0.15, 0.98, 0.70);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 150 * sc, hc.y - 150 * sc, 290 * sc, 290 * sc));

        // Zone 4: Vibrant warm transition
        SetZoneColor(0.075, 0.80, 0.22, 1.00, 0.78);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 95 * sc, hc.y - 95 * sc, 180 * sc, 180 * sc));

        // Zone 5: Incandescent core nucleus
        SetZoneColor(0.110, 0.40, 0.15, 1.00, 0.82);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 50 * sc, hc.y - 50 * sc, 95 * sc, 95 * sc));
      } else {
        // Dark mode adaptive thermal cosmic zones (Dimmed, Muffled & Soft)
        // Zone 1: Broad cosmic aura
        SetZoneColor(-0.070, 1.00, 0.10, 0.60, 0.40);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 280 * sc, hc.y - 300 * sc, 520 * sc, 540 * sc));

        // Zone 2: Thermal plume
        SetZoneColor(-0.035, 1.10, 0.15, 0.80, 0.55);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 210 * sc, hc.y - 220 * sc, 390 * sc, 410 * sc));

        // Zone 3: Solar body
        SetZoneColor(0.030, 1.05, 0.12, 0.90, 0.65);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 150 * sc, hc.y - 150 * sc, 290 * sc, 290 * sc));

        // Zone 4: Warm transition
        SetZoneColor(0.075, 0.75, 0.18, 1.00, 0.72);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 95 * sc, hc.y - 95 * sc, 180 * sc, 180 * sc));

        // Zone 5: Incandescent core
        SetZoneColor(0.110, 0.35, 0.12, 1.00, 0.80);
        CGContextFillEllipseInRect(bctx, CGRectMake(hc.x - 50 * sc, hc.y - 50 * sc, 95 * sc, 95 * sc));
      }

      CGImageRef rawImg = CGBitmapContextCreateImage(bctx);
      CGContextRelease(bctx);

      if (rawImg) {
        CIImage* ciInput = [CIImage imageWithCGImage:rawImg];
        CIFilter* filter = [CIFilter filterWithName:@"CIGaussianBlur"];
        [filter setValue:ciInput forKey:kCIInputImageKey];
        [filter setValue:@(55.0) forKey:kCIInputRadiusKey]; // 55.0 in 0.5x context = 110px blur radius
        CIImage* ciOutput = [filter valueForKey:kCIOutputImageKey];
        static CIContext* s_ciContext = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
          s_ciContext = [CIContext contextWithOptions:nil];
        });
        CGRect cropRect = CGRectMake(0, 0, bw, bh);
        CGImageRef blurredImg = [s_ciContext createCGImage:ciOutput fromRect:cropRect];
        if (blurredImg) {
          NSImage* img = [[NSImage alloc] initWithCGImage:blurredImg size:self.bounds.size];
          [img drawInRect:self.bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.92];
          CGImageRelease(blurredImg);
        }
        CGImageRelease(rawImg);
      }
    }
  }

  CGColorSpaceRelease(colorSpace);
}
- (void)layout {
  [super layout];
  const CGFloat w=NSWidth(self.bounds);
  const CGFloat visibleHeight=(self.enclosingScrollView && self.enclosingScrollView.contentView.bounds.size.height > 10)
   ? self.enclosingScrollView.contentView.bounds.size.height
   : NSHeight(self.bounds);

  const CGFloat cardW=MIN(kFieldWidth, MAX(0.0, w-28.0));
  const CGFloat glyphWidth=44.0;
  const NSSize glyphSize=self.brandGlyph.image.size;
  const CGFloat glyphHeight=glyphSize.width>0 ? round(glyphWidth*glyphSize.height/glyphSize.width) : 58.0;
  const CGFloat groupH=kFieldHeight;
  const CGFloat maxY=MAX(48.0, visibleHeight-groupH-32.0);
  const CGFloat groupY=MIN(maxY, MAX(48.0, round((visibleHeight-groupH)/2.0-30.0)));
  self.brandGroup.frame=NSMakeRect((w-cardW)/2.0,groupY,cardW,groupH);
  [self.brandGroup layoutSubtreeIfNeeded];
  [self.omniboxCard layoutSubtreeIfNeeded];
  if(self.customBgLayer) {
   [CATransaction begin];
   [CATransaction setDisableActions:YES];
   self.customBgLayer.frame = self.bounds;
   self.customBgScrimLayer.frame = self.bounds;
   [CATransaction commit];
  }
  if(self.bgPickerButton) {
   const auto* curTab = self.owner ? [self.owner selectedTab] : nullptr;
   const BOOL isIncog = curTab && curTab->incognito;
   self.bgPickerButton.hidden = isIncog;
   self.bgPickerButton.frame = NSMakeRect(MAX(12.0, w - 44.0), MAX(12.0, visibleHeight - 44.0), 28.0, 28.0);
  }
  if(self.brandGlyph) {
   const BOOL hasGreeting = (self.greeting && !self.greeting.hidden && self.greeting.stringValue.length > 0);
   self.brandGlyph.hidden = hasGreeting;
   if(!hasGreeting) {
    self.brandGlyph.frame = NSMakeRect(round((w - glyphWidth) / 2.0) - 12.0, round(groupY - glyphHeight - 24.0), glyphWidth, glyphHeight);
   }
  }
  if(self.greeting && !self.greeting.hidden && self.greeting.stringValue.length>0) {
   [self.greeting sizeToFit];
   NSRect greet=self.greeting.frame;
   greet.origin.x=round((w-NSWidth(greet))/2.0);
   greet.origin.y=MAX(8.0, groupY-NSHeight(greet)-16.0);
   self.greeting.frame=greet;
  }
}
@end
@interface SlateStageView : NSView
@property(weak) SlateDelegate* owner;
@end
@interface SlatePlateShadowView : NSView
@property(assign) CGFloat shadowCornerRadius;
@end
@implementation SlatePlateShadowView
- (NSView*)hitTest:(NSPoint)point { (void)point; return nil; }
- (void)syncShadowPath {
 if(!self.layer) return;
 const NSRect b = self.bounds;
 if(NSWidth(b) <= 2 || NSHeight(b) <= 2) {
  self.layer.shadowPath = NULL;
  return;
 }
 const CGFloat r = MIN(self.shadowCornerRadius, MIN(NSWidth(b), NSHeight(b)) * 0.5);
 CGPathRef path = r > 0.5
  ? CGPathCreateWithRoundedRect(b, r, r, nullptr)
  : CGPathCreateWithRect(b, nullptr);
 self.layer.shadowPath = path;
 CGPathRelease(path);
}
- (void)layout {
 [super layout];
 [self syncShadowPath];
}
- (void)setFrameSize:(NSSize)newSize {
 [super setFrameSize:newSize];
 [self syncShadowPath];
}
@end

@implementation SlateStageView
- (void)layout {
 [super layout];
 if(self.owner && self.owner.homePlateGradientLayer && !self.owner.homePlateGradientLayer.hidden) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.owner.homePlateGradientLayer.frame = self.bounds;
  [CATransaction commit];
 }
}
@end
// A tab-layout switch resizes the clip view without resizing the window.
// Keep the start page centered in the available page area in both orientations.
@interface SlateHomeScroll : NSScrollView
@end
@implementation SlateHomeScroll
- (void)layout {
 [super layout];
 SlateHomeBoard* board=(SlateHomeBoard*)self.documentView;
 if(![board isKindOfClass:SlateHomeBoard.class]) return;
 const NSSize available=self.contentView.bounds.size;
 const NSRect frame=NSMakeRect(0,0,MAX(1,available.width),MAX(available.height, 400));
 if(!NSEqualRects(board.frame,frame)) {
  board.frame=frame;
 }
 [board setNeedsLayout:YES];
 [board layoutSubtreeIfNeeded];
 [board setNeedsDisplay:YES];
}
@end
@interface SlateApplication : NSApplication
@property(nonatomic) BOOL handlingSendEvent;
@end
@implementation SlateApplication
- (BOOL)isHandlingSendEvent { return self.handlingSendEvent; }
- (void)sendEvent:(NSEvent*)event {
#if defined(SLATE_ENABLE_VERIFY)
 // Deterministic isolated regressions dispatch their own timestamp-zero events.
 // Physical input must not change a synthetic profile mid-check.
 static const BOOL automated=[NSProcessInfo.processInfo.environment[@"SLATE_AUTOMATED_INPUT_ONLY"] boolValue];
 const NSEventMask input=NSEventMaskLeftMouseDown|NSEventMaskLeftMouseUp|NSEventMaskLeftMouseDragged|NSEventMaskRightMouseDown|NSEventMaskRightMouseUp|NSEventMaskRightMouseDragged|NSEventMaskKeyDown|NSEventMaskKeyUp|NSEventMaskFlagsChanged;
 if(automated && event.timestamp>0 && (NSEventMaskFromType(event.type)&input)) return;
#endif
 SlateDelegate* delegate=(SlateDelegate*)self.delegate;
 NSWindow* previousActionWindow=delegate.actionWindow;
 delegate.actionWindow=event.window ?: previousActionWindow;
 @try {
 if([delegate.tabSwitcher handleEvent:event]) return;
 if(event.type==NSEventTypeKeyDown && event.keyCode==48 &&
    (event.modifierFlags&NSEventModifierFlagControl) &&
    !(event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagOption))) {
  [delegate startTabSwitcher:event]; return;
 }
 if([delegate detachedTabForWindow:event.window]) {
  if(event.type==NSEventTypeKeyDown && [delegate handleDetachedKeyEvent:event]) return;
  if((event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeRightMouseDown) && [delegate routeDetachedTabEvent:event]) return;
  [delegate observeDetachedPageEvent:event];
  [super sendEvent:event];
  return;
 }
 if(event.type==NSEventTypeKeyDown) {
  NSEventModifierFlags flags = (event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask);
  id responder = [event.window firstResponder];
  BOOL isEditingText = [responder isKindOfClass:[NSTextView class]] || [responder isKindOfClass:[NSTextField class]];

  // Link Peek keyboard shortcuts (Esc / ⌘W close, ⌘O open as tab, ⌥⌘O open in split, ⌘[/⌘]/⌘←/⌘→/⌘R)
  if(delegate.peekStage && delegate.peekStage.isActive && (!event.window || event.window == delegate.window)) {
   if(event.keyCode == 53) { // Esc
    [delegate.peekStage dismissAnimated:YES];
    return;
   }
   const BOOL cmdOnly = (flags & NSEventModifierFlagCommand) && !(flags & (NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift));
   const BOOL cmdOpt = (flags & (NSEventModifierFlagCommand | NSEventModifierFlagOption)) == (NSEventModifierFlagCommand | NSEventModifierFlagOption) && !(flags & (NSEventModifierFlagControl | NSEventModifierFlagShift));
   NSString* lowChars = event.charactersIgnoringModifiers.lowercaseString;
   if(cmdOnly && [lowChars isEqualToString:@"w"]) {
    [delegate.peekStage dismissAnimated:YES];
    return;
   }
   if(cmdOnly && [lowChars isEqualToString:@"o"]) {
    [delegate.peekStage promoteToTab];
    return;
   }
   if(cmdOpt && [lowChars isEqualToString:@"o"]) {
    [delegate.peekStage promoteToSplit];
    return;
   }
   if(cmdOnly && ([lowChars isEqualToString:@"["] || (!isEditingText && event.keyCode == 123))) {
    [delegate.peekStage goBack];
    return;
   }
   if(cmdOnly && ([lowChars isEqualToString:@"]"] || (!isEditingText && event.keyCode == 124))) {
    [delegate.peekStage goForward];
    return;
   }
   if(cmdOnly && [lowChars isEqualToString:@"r"]) {
    [delegate.peekStage reloadPage];
    return;
   }
  }

  // Back & Forward keyboard shortcuts: Command + Left/Right Arrow
  if(!isEditingText && (flags & NSEventModifierFlagCommand) && !(flags & (NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift))) {
   if(event.keyCode == 123) { // Left arrow
    [delegate goBack:nil];
    return;
   }
   if(event.keyCode == 124) { // Right arrow
    [delegate goForward:nil];
    return;
   }
  }

  // Escape to dismiss find bar
  if(event.keyCode == 53 && delegate.findBar && delegate.findBar.isVisible) {
   [delegate.findBar hideAnimated];
   return;
  }

  // Control + 1..9 for Spaces switching
  if((flags & NSEventModifierFlagControl) && !(flags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagShift))) {
   NSString* chars = event.charactersIgnoringModifiers;
   if(chars.length == 1) {
    unichar ch = [chars characterAtIndex:0];
    if(ch >= '1' && ch <= '9') {
     [delegate switchSpaceAtIndex:(ch - '1')];
     return;
    }
   }
  }

  // Intercept key equivalents before CEF absorbs them:
  if(flags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) {
   BOOL isBasicEdit = (event.keyCode == 0 || event.keyCode == 6 || event.keyCode == 7 || event.keyCode == 8 || event.keyCode == 9); // a, z, x, c, v
   if(!isEditingText || !isBasicEdit) {
    if([NSApp.mainMenu performKeyEquivalent:event]) {
     return;
    }
   }
  }
 }
 if(event.type==NSEventTypeLeftMouseDown && event.window==delegate.window && delegate.address && delegate.address.currentEditor) {
  NSPoint inAddress=[delegate.address convertPoint:event.locationInWindow fromView:nil];
  if(NSPointInRect(inAddress, delegate.address.bounds)) {
   if(event.clickCount>=3 || (event.clickCount==2 && (CACurrentMediaTime()-delegate.address.focusedAt)<0.45)) {
    [delegate.address selectEntireText];
    return;
   }
  }
 }
 if(event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeRightMouseDown)
  [delegate dismissOmniboxIfClickOutside:event];
 if((event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeRightMouseDown) &&
    [delegate routeChromeClick:event]) {
  [delegate observePageEvent:event];
  return;
 }
 [delegate observePageEvent:event];
 [super sendEvent:event];
 } @finally { delegate.actionWindow=previousActionWindow; }
}
- (void)terminate:(id)sender { [(SlateDelegate*)self.delegate requestClose]; }
@end

@class SlateDetachedTabWindow;
@interface SlateDetachedTabPill : SlateTabPill
@property(weak) SlateDetachedTabWindow* controller;
@end
@interface SlateDetachedTabWindow : NSObject <NSWindowDelegate, SlateOmniboxDelegate>
@property(weak) SlateDelegate* owner;
@property TabId tabId;
@property(strong) NSWindow* window;
@property(strong) NSView* titlebar;
@property(strong) NSView* toolbar;
@property(strong) NSView* bookmarksBar;
@property(strong) NSView* pageContainer;
@property(strong) SlateHomeScroll* homeView;
@property(strong) SlateHomeBoard* homeBoard;
@property(strong) NSMutableArray<NSNumber*>* tabIds;
@property(strong) NSMutableDictionary<NSNumber*,SlateDetachedTabPill*>* tabPills;
@property(strong) NSScrollView* tabScroll;
@property(strong) NSView* tabCanvas;
@property(strong) NSButton* addButton;
@property BOOL closingWindow;
@property(strong) SlateOmnibox* omnibox;
@property(strong) SlateAddressField* address;
@property(strong) SlateNavButton* backButton;
@property(strong) SlateNavButton* forwardButton;
@property(strong) SlateNavButton* reloadButton;
@property(strong) NSButton* securityButton;
@property(strong) NSButton* bookmarkButton;
@property(strong) NSButton* shieldsButton;
@property(strong) NSStackView* extensionsStack;
@property(strong) NSMutableDictionary<NSString*,NSButton*>* extensionButtons;
@property(strong) NSButton* downloadButton;
- (instancetype)initWithOwner:(SlateDelegate*)owner tab:(TabId)tabId atScreenPoint:(NSPoint)point;
- (void)refresh;
- (void)showNewTabPage;
- (void)dismissWithoutClosingTab;
- (void)selectTab:(TabId)identifier;
- (void)removeTab:(TabId)identifier;
- (void)layoutTabs;
- (TabId)insertionBeforeAtScreenPoint:(NSPoint)point excluding:(TabId)identifier;
- (void)newTab:(id)sender;
- (void)focusAddress;
@end
@implementation SlateDetachedTabPill
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent*)event {
 SlateDetachedTabWindow* controller=self.controller;
 if(!controller || controller.closingWindow) return;
 const TabId identifier=self.tabId;
 NSWindow* sourceWindow=controller.window;
 const NSPoint start=[sourceWindow convertPointToScreen:event.locationInWindow];
 [controller selectTab:identifier];
 BOOL dragging=NO;
 while(YES) {
  NSEvent* next=[sourceWindow nextEventMatchingMask:NSEventMaskLeftMouseDragged|NSEventMaskLeftMouseUp|NSEventMaskKeyDown
   untilDate:NSDate.distantFuture inMode:NSEventTrackingRunLoopMode dequeue:YES];
  if(!next) break;
#if defined(SLATE_ENABLE_VERIFY)
  if([NSProcessInfo.processInfo.environment[@"SLATE_AUTOMATED_INPUT_ONLY"] boolValue] && next.timestamp>0) continue;
#endif
  if(next.type==NSEventTypeKeyDown) { if(next.keyCode==53) { break; } continue; }
  NSPoint point=[sourceWindow convertPointToScreen:next.locationInWindow];
  if(next.type==NSEventTypeLeftMouseDragged) {
   if(!dragging && hypot(point.x-start.x,point.y-start.y)>6) dragging=YES;
   if(dragging) { self.alphaValue=0.6; [NSCursor.closedHandCursor set]; }
  } else {
   if(dragging && ![controller.owner dropTab:identifier atScreenPoint:point]) {
    NSRect bar=[sourceWindow convertRectToScreen:[controller.tabScroll convertRect:controller.tabScroll.bounds toView:nil]];
    if(!NSPointInRect(point,NSInsetRect(bar,-8,-8))) [controller.owner tearOffTab:identifier atScreenPoint:point];
   }
   break;
  }
 }
 self.alphaValue=1;
 [NSCursor.arrowCursor set];
}
@end
@implementation SlateDetachedTabWindow
- (SlateNavButton*)navigationButton:(NSString*)symbol description:(NSString*)description
                                  frame:(NSRect)frame action:(SEL)action {
 SlateNavButton* button=[[SlateNavButton alloc] initWithFrame:frame];
 button.image=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:description];
 button.bordered=NO;
 button.imagePosition=NSImageOnly;
 button.target=self;
 button.action=action;
 button.wantsLayer=YES;
 button.layer.cornerRadius=8;
 [self.toolbar addSubview:button];
 return button;
}
- (NSButton*)toolbarButton:(NSString*)symbol description:(NSString*)description
                          frame:(NSRect)frame action:(SEL)action {
 NSButton* button=[NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:description]
                                     target:self action:action];
 button.frame=frame;
 button.bordered=NO;
 button.imagePosition=NSImageOnly;
 button.toolTip=description;
 [self.toolbar addSubview:button];
 return button;
}
- (void)layoutChrome {
 [self layoutTabs];
 const CGFloat width=NSWidth(self.toolbar.bounds);
 const CGFloat omniboxWidth=MIN(1100,MAX(180,MIN(width*0.64,width-330)));
 self.omnibox.frame=NSMakeRect((width-omniboxWidth)/2,7,omniboxWidth,kOmniboxHeight);
 self.securityButton.frame=NSMakeRect(13,9,16,18);
 self.address.frame=NSMakeRect(38,4,omniboxWidth-50,30);
 self.bookmarkButton.frame=NSMakeRect(width-112,14,22,22);
 self.shieldsButton.frame=NSMakeRect(width-80,14,22,22);
 self.downloadButton.frame=NSMakeRect(width-48,14,22,22);
 self.bookmarksBar.hidden=!self.owner.showBookmarksBar;
 const CGFloat bookmarksHeight=self.owner.showBookmarksBar ? kBookmarksBarHeight : 0;
 self.bookmarksBar.frame=NSMakeRect(0,NSMinY(self.toolbar.frame)-bookmarksHeight,width,bookmarksHeight);
 self.pageContainer.frame=NSMakeRect(0,0,width,NSMinY(self.bookmarksBar.frame));
}
- (instancetype)initWithOwner:(SlateDelegate*)owner tab:(TabId)tabId atScreenPoint:(NSPoint)point {
 if(!(self=[super init])) return nil;
 self.owner=owner;
 self.tabId=tabId;
 self.tabIds=[NSMutableArray arrayWithObject:@(tabId)];
 self.tabPills=[NSMutableDictionary dictionary];
 const NSSize size=NSMakeSize(MIN(1200,MAX(800,NSWidth(owner.window.frame)*0.85)),MIN(800,MAX(600,NSHeight(owner.window.frame)*0.85)));
 NSScreen* screen=owner.window.screen ?: NSScreen.mainScreen;
 const NSRect visible=screen.visibleFrame;
 const CGFloat x=MIN(MAX(NSMinX(visible),point.x-220),MAX(NSMinX(visible),NSMaxX(visible)-size.width));
 const CGFloat y=MIN(MAX(NSMinY(visible),point.y-size.height+48),MAX(NSMinY(visible),NSMaxY(visible)-size.height));
 self.window=[[NSWindow alloc] initWithContentRect:NSMakeRect(x,y,size.width,size.height)
  styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|
            NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView
  backing:NSBackingStoreBuffered defer:NO];
 self.window.title=@"Slate";
 self.window.titleVisibility=NSWindowTitleHidden;
 self.window.titlebarAppearsTransparent=YES;
 self.window.titlebarSeparatorStyle=NSTitlebarSeparatorStyleNone;
 self.window.tabbingMode=NSWindowTabbingModeDisallowed;
 self.window.releasedWhenClosed=NO;
 self.window.minSize=owner.window.minSize;
 self.window.collectionBehavior=NSWindowCollectionBehaviorFullScreenPrimary|NSWindowCollectionBehaviorFullScreenAllowsTiling;
 self.window.delegate=self;
 NSView* root=self.window.contentView;
 root.wantsLayer=YES;
 self.titlebar=[[SlateDragRegion alloc] initWithFrame:NSMakeRect(0,size.height-kTitlebarHeight,size.width,kTitlebarHeight)];
 self.titlebar.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;
 self.titlebar.wantsLayer=YES;
 [root addSubview:self.titlebar];
 self.toolbar=[[SlateDragRegion alloc] initWithFrame:NSMakeRect(0,size.height-kTitlebarHeight-kToolbarHeight,size.width,kToolbarHeight)];
 self.toolbar.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;
 self.toolbar.wantsLayer=YES;
 [root addSubview:self.toolbar];
 const CGFloat bookmarksHeight=owner.showBookmarksBar ? kBookmarksBarHeight : 0;
 self.bookmarksBar=[[NSView alloc] initWithFrame:NSMakeRect(0,size.height-kTitlebarHeight-kToolbarHeight-bookmarksHeight,size.width,bookmarksHeight)];
 self.bookmarksBar.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;
 self.bookmarksBar.wantsLayer=YES;
 self.bookmarksBar.hidden=!owner.showBookmarksBar;
 [root addSubview:self.bookmarksBar];
 self.pageContainer=[[NSView alloc] initWithFrame:NSMakeRect(0,0,size.width,size.height-kTitlebarHeight-kToolbarHeight-bookmarksHeight)];
 self.pageContainer.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 self.pageContainer.wantsLayer=YES;
 [root addSubview:self.pageContainer];
 self.tabScroll=[[NSScrollView alloc] initWithFrame:NSZeroRect];
 self.tabScroll.drawsBackground=NO;
 self.tabScroll.borderType=NSNoBorder;
 self.tabScroll.horizontalScrollElasticity=NSScrollElasticityNone;
 self.tabCanvas=[[NSView alloc] initWithFrame:NSZeroRect];
 self.tabScroll.documentView=self.tabCanvas;
 [self.titlebar addSubview:self.tabScroll];
 self.addButton=[NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New tab"] target:self action:@selector(newTab:)];
 self.addButton.bordered=NO; self.addButton.toolTip=@"New tab (⌘T)";
 self.addButton.accessibilityLabel=@"New tab";
 [self.tabCanvas addSubview:self.addButton];
 self.backButton=[self navigationButton:@"chevron.left" description:@"Back"
                                     frame:NSMakeRect(46,10,30,30) action:@selector(goBack:)];
 self.forwardButton=[self navigationButton:@"chevron.right" description:@"Forward"
                                        frame:NSMakeRect(80,10,30,30) action:@selector(goForward:)];
 self.reloadButton=[self navigationButton:@"arrow.clockwise" description:@"Reload"
                                       frame:NSMakeRect(114,10,30,30) action:@selector(reload:)];
 [self navigationButton:@"sidebar.left" description:@"Show tabs"
                  frame:NSMakeRect(12,10,30,30) action:@selector(showMainTabs:)];
 self.omnibox=[[SlateOmnibox alloc] initWithFrame:NSZeroRect];
 {
  __weak SlateDetachedTabWindow* weakDetached=self;
  self.omnibox.onHoverChanged=^(BOOL hovered) {
   (void)hovered;
   [weakDetached refresh];
  };
 }
 [self.toolbar addSubview:self.omnibox];
 self.securityButton=[NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"lock.fill" accessibilityDescription:@"Secure Connection"]
                                             target:self action:@selector(showSiteInformation:)];
 self.securityButton.bordered=NO;
 [self.omnibox addSubview:self.securityButton];
 self.address=[[SlateAddressField alloc] initWithFrame:NSZeroRect];
 self.address.font=[NSFont systemFontOfSize:14];
 self.address.usesSingleLineMode=YES;
 self.address.cell.scrollable=YES;
 self.address.cell.wraps=NO;
 self.address.bezeled=NO;
 self.address.bordered=NO;
 self.address.drawsBackground=NO;
 self.address.focusRingType=NSFocusRingTypeNone;
 self.address.placeholderString=@"Search Google or enter address";
 self.address.accessibilityLabel=@"Website address";
 self.address.target=self;
 self.address.action=@selector(navigate:);
 {
  __weak SlateDetachedTabWindow* weakDet = self;
  self.address.onPrepareForFocus = ^NSString* {
   SlateDetachedTabWindow* det = weakDet;
   if(!det) return nil;
   const auto* t = model.find(det.tabId);
   if(!t || t->url=="about:blank" || t->url=="about:blank#popup") return @"";
   return Text(t->url);
  };
 }
 [self.omnibox addSubview:self.address];
 self.bookmarkButton=[self toolbarButton:@"star" description:@"Bookmark"
                                  frame:NSZeroRect action:@selector(toggleBookmark:)];
 self.shieldsButton=[self toolbarButton:@"checkmark.shield" description:@"Slate Shields"
                                 frame:NSZeroRect action:@selector(showShields:)];
 self.downloadButton=[self toolbarButton:@"arrow.down" description:@"Downloads"
                                  frame:NSZeroRect action:@selector(showDownloads:)];
 [self rebuildBookmarksBar];
 [self layoutChrome];
 [self refresh];
 [self.window makeKeyAndOrderFront:nil];
 return self;
}
- (void)refresh {
 const auto* tab=model.find(self.tabId);
 if(!tab) return;
 self.window.title=[@"Slate — " stringByAppendingString:TabLabel(*tab)];
 [self layoutChrome];
 self.omnibox.hidden=tab->url=="about:blank";
 if(self.address.currentEditor==nil) self.address.stringValue=DisplayURLForOmnibox(Text(tab->url), self.omnibox.hovered);
 self.backButton.enabled=runtimes.contains(self.tabId) && runtimes.at(self.tabId).back;
 self.forwardButton.enabled=runtimes.contains(self.tabId) && runtimes.at(self.tabId).forward;
 NSColor* chrome=self.owner.barColor ?: NSColor.windowBackgroundColor;
 self.toolbar.layer.backgroundColor=chrome.CGColor;
 self.bookmarksBar.layer.backgroundColor=chrome.CGColor;
 self.titlebar.layer.backgroundColor=(self.owner.window.backgroundColor ?: chrome).CGColor;
 self.window.backgroundColor=self.owner.window.backgroundColor ?: chrome;
 self.omnibox.barColor=chrome;
 [self.omnibox applyContrast];
 if(self.homeBoard) {
  self.homeBoard.wash=chrome;
  self.homeBoard.omniboxCard.accentColor=chrome;
  self.homeBoard.omniboxCard.inkColor=self.owner.barInk;
  [self.homeBoard.omniboxCard applyTheme];
  [self.homeBoard setNeedsDisplay:YES];
 }
 NSColor* ink=self.owner.barInk ?: NSColor.labelColor;
 self.address.textColor=ink;
 self.securityButton.contentTintColor=ink;
 self.bookmarkButton.contentTintColor=ink;
 self.shieldsButton.contentTintColor=ink;
 self.downloadButton.contentTintColor=ink;
 self.backButton.hoverInk=ink;
 self.forwardButton.hoverInk=ink;
 self.reloadButton.hoverInk=ink;
 self.backButton.contentTintColor=ink;
 self.forwardButton.contentTintColor=ink;
 self.reloadButton.contentTintColor=ink;
 self.securityButton.hidden=tab->url.rfind("https:",0)!=0;
 const BOOL saved=[[SlateBookmarks sharedStore] containsURL:Text(tab->url)];
 self.bookmarkButton.image=[NSImage imageWithSystemSymbolName:saved ? @"star.fill" : @"star" accessibilityDescription:@"Bookmark"];
 self.bookmarkButton.enabled=tab->url.rfind("http",0)==0;
 const auto host=slate::host_from_url(tab->url);
 const BOOL blocking=slate::WebKitShields::Shared().IsEnabledForIncognito(tab->incognito) &&
  (host.empty() || slate::WebKitShields::Shared().IsSiteEnabled(host));
 self.shieldsButton.image=[NSImage imageWithSystemSymbolName:blocking ? @"checkmark.shield" : @"shield.slash"
                                    accessibilityDescription:@"Slate Shields"];
 for(NSView* view in self.bookmarksBar.subviews)
  if([view isKindOfClass:NSButton.class]) ((NSButton*)view).contentTintColor=ink;
}
- (void)layoutTabs {
 if(!self.tabScroll || !self.window) return;
 const CGFloat available=MAX(120,NSWidth(self.titlebar.bounds)-104);
 self.tabScroll.frame=NSMakeRect(92,0,available,kTitlebarHeight);
 const CGFloat gap=self.owner.tabStyle==1 ? 3 : 8;
 const CGFloat width=MIN(220,MAX(96,(available-36)/MAX((NSUInteger)1,self.tabIds.count)-gap));
 CGFloat x=4;
 for(NSNumber* key in [self.tabPills.allKeys copy]) if(![self.tabIds containsObject:key]) {
  [self.tabPills[key] removeFromSuperview]; [self.tabPills removeObjectForKey:key];
 }
 for(NSNumber* key in self.tabIds) {
  const auto* tab=model.find(key.unsignedLongLongValue); if(!tab) continue;
  SlateDetachedTabPill* pill=self.tabPills[key];
  if(!pill) {
   pill=[[SlateDetachedTabPill alloc] initWithFrame:NSZeroRect];
   pill.controller=self; pill.tabId=tab->id; pill.target=self.owner; pill.action=@selector(selectPill:); pill.bordered=NO; pill.wantsLayer=YES;
   pill.accessibilityLabel=TabLabel(*tab);
   self.tabPills[key]=pill; [self.tabCanvas addSubview:pill];
  }
  pill.image=[self.owner iconForTab:*tab];
  pill.frame=NSMakeRect(x,0,width,kTabHeight);
  [pill applySelected:tab->id==self.tabId filled:YES hovered:pill.hovered title:TabLabel(*tab) incognito:tab->incognito];
  pill.toolTip=Text(tab->url); pill.accessibilityLabel=TabLabel(*tab);
  x+=width+gap;
 }
 self.addButton.frame=NSMakeRect(x+3,6,26,26);
 self.addButton.contentTintColor=self.owner.barInk ?: NSColor.labelColor;
 self.tabCanvas.frame=NSMakeRect(0,0,MAX(available,x+35),kTitlebarHeight);
}
- (TabId)insertionBeforeAtScreenPoint:(NSPoint)point excluding:(TabId)identifier {
 const NSPoint local=[self.tabCanvas convertPoint:[self.window convertPointFromScreen:point] fromView:nil];
 for(NSNumber* key in self.tabIds) {
  if(key.unsignedLongLongValue==identifier) continue;
  if(local.x<NSMidX(self.tabPills[key].frame)) return key.unsignedLongLongValue;
 }
 return 0;
}
- (void)selectTab:(TabId)identifier {
 if(self.closingWindow || ![self.tabIds containsObject:@(identifier)] || model.closing(identifier)) return;
 if(self.tabId!=identifier) [self.owner rememberSwitcherTab:self.tabId];
 [self.owner.zoomIndicator dismiss];
 [SlateSiteCardPanel hide];
 self.tabId=identifier;
 const auto* tab=model.find(identifier); if(!tab) return;
 if(tab->url!="about:blank") [self.owner ensureDetachedRuntime:identifier];
 for(NSNumber* key in self.tabIds) if(auto it=runtimes.find(key.unsignedLongLongValue);it!=runtimes.end()) {
  const BOOL selected=key.unsignedLongLongValue==identifier;
  if(it->second.host.superview!=self.pageContainer) {
   [it->second.host removeFromSuperview]; [self.pageContainer addSubview:it->second.host];
  }
  it->second.host.frame=WebFillRect(self.pageContainer);
  it->second.host.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
  it->second.host.hidden=!selected; it->second.hide_scheduled=false;
  if(it->second.engine) {
   it->second.engine->set_occluded(!selected);
   it->second.engine->host_geometry_changed();
   if(selected) it->second.engine->focus(); else it->second.engine->blur();
  }
 }
 if(tab->url=="about:blank") [self showNewTabPage];
 self.homeView.hidden=tab->url!="about:blank";
 [self refresh];
 [self.tabCanvas scrollRectToVisible:self.tabPills[@(identifier)].frame];
 [self.owner updateZoomMenu];
 [self.owner scheduleSave];
}
- (void)removeTab:(TabId)identifier {
 const NSUInteger index=[self.tabIds indexOfObject:@(identifier)];
 if(index==NSNotFound) return;
 if(auto it=runtimes.find(identifier);it!=runtimes.end()) [it->second.host removeFromSuperview];
 [self.tabIds removeObjectAtIndex:index];
 [self.tabPills[@(identifier)] removeFromSuperview]; [self.tabPills removeObjectForKey:@(identifier)];
 if(!self.tabIds.count) { [self dismissWithoutClosingTab]; return; }
 if(self.tabId==identifier && !self.closingWindow) {
  for(NSUInteger offset=0;offset<self.tabIds.count;++offset) {
   const TabId next=self.tabIds[(MIN(index,self.tabIds.count-1)+offset)%self.tabIds.count].unsignedLongLongValue;
   if(!model.closing(next)) { [self selectTab:next]; break; }
  }
 } else [self refresh];
}
- (void)newTab:(id)sender {
 if(self.closingWindow) return;
 [self.owner addTabInWindow:self url:"about:blank" incognito:NO];
 [self focusAddress];
}
- (void)focusAddress {
 const auto* tab=model.find(self.tabId);
 NSTextField* field=tab && tab->url=="about:blank" ? self.homeBoard.omniboxCard.field : self.address;
 [self.window makeFirstResponder:field]; [field selectText:nil];
}
- (void)goBack:(id)sender { auto it=runtimes.find(self.tabId); if(it!=runtimes.end() && it->second.engine) it->second.engine->back(); }
- (void)goForward:(id)sender { auto it=runtimes.find(self.tabId); if(it!=runtimes.end() && it->second.engine) it->second.engine->forward(); }
- (void)reload:(id)sender { auto it=runtimes.find(self.tabId); if(it!=runtimes.end() && it->second.engine) it->second.engine->reload(); }
- (void)navigate:(id)sender {
 NSString* text=[self.address.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(!text.length) return;
 const auto target=ResolveSearchAddress(text.UTF8String ?: "");
 [self.owner navigateDetachedTab:self.tabId toURL:target.url];
 [self.window makeFirstResponder:self.pageContainer];
}
- (void)showMainTabs:(id)sender { [self.tabCanvas scrollRectToVisible:self.tabPills[@(self.tabId)].frame]; [self.window makeFirstResponder:self.tabPills[@(self.tabId)]]; }
- (void)rebuildBookmarksBar {
 for(NSView* view in [self.bookmarksBar.subviews copy]) [view removeFromSuperview];
 CGFloat x=16;
 const CGFloat maxWidth=NSWidth(self.bookmarksBar.bounds)-16;
 for(SlateBookmark* node in [SlateBookmarks sharedStore].roots) {
  if(x>=maxWidth) break;
  NSString* title=node.title.length ? node.title : (node.url ?: @"Untitled");
  if(title.length>24) title=[[title substringToIndex:22] stringByAppendingString:@"…"];
  SlateBookmarkButton* button=[SlateBookmarkButton buttonWithTitle:title target:self action:@selector(openBookmark:)];
  button.node=node;
  button.bookmarkId=node.identifier;
  button.urlString=node.url ?: @"";
  button.owner=self.owner;
  button.bordered=NO;
  button.bezelStyle=NSBezelStyleInline;
  button.imagePosition=NSImageLeading;
  button.image=[NSImage imageWithSystemSymbolName:node.isFolder ? @"folder" : @"globe"
                             accessibilityDescription:node.isFolder ? @"Folder" : @"Bookmark"];
  button.font=[NSFont systemFontOfSize:12];
  button.contentTintColor=self.owner.barInk ?: NSColor.labelColor;
  [button sizeToFit];
  const CGFloat width=MIN(NSWidth(button.frame)+18,maxWidth-x);
  button.frame=NSMakeRect(x,3,width,24);
  [self.bookmarksBar addSubview:button];
  x+=width+10;
 }
}
- (void)openBookmark:(SlateBookmarkButton*)button {
 if(button.node.isFolder) { [SlateBookmarkMenu popUpFolder:button.node forView:button owner:self.owner]; return; }
 NSString* url=button.urlString;
 if(url.length) [self.owner navigateDetachedTab:self.tabId toURL:ResolveSearchAddress(url.UTF8String).url];
}
- (void)showNewTabPage {
 if(self.homeView) return;
 self.homeView=[[SlateHomeScroll alloc] initWithFrame:self.pageContainer.bounds];
 self.homeView.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 self.homeView.drawsBackground=NO;
 self.homeView.hasVerticalScroller=YES;
 self.homeBoard=[[SlateHomeBoard alloc] initWithFrame:self.homeView.bounds];
 self.homeBoard.owner=self.owner;
 self.homeBoard.wash=self.owner.barColor;
 self.homeBoard.omniboxCard.accentColor=self.owner.barColor;
 self.homeBoard.omniboxCard.inkColor=self.owner.barInk;
 self.homeBoard.omniboxCard.delegate=self;
 [self.homeBoard.omniboxCard applyTheme];
 self.homeView.documentView=self.homeBoard;
 [self.pageContainer addSubview:self.homeView];
}
- (void)showSuggestionsForCard:(SlateOmniboxCard*)card query:(NSString*)query { [self.owner showSuggestionsForCard:card query:query]; }
- (NSString*)completionForCard:(SlateOmniboxCard*)card query:(NSString*)query { return [self.owner completionForCard:card query:query]; }
- (NSDictionary<NSString*,NSString*>*)exactSiteScopeForCard:(SlateOmniboxCard*)card query:(NSString*)query { return [self.owner exactSiteScopeForCard:card query:query]; }
- (void)moveSuggestionDelta:(NSInteger)delta { [self.owner moveSuggestionDelta:delta]; }
- (void)jumpSuggestionToEdge:(BOOL)toEnd { [self.owner jumpSuggestionToEdge:toEnd]; }
- (BOOL)deleteSelectedSuggestion { return [self.owner deleteSelectedSuggestion]; }
- (NSString*)sanitizeOmniboxPaste:(NSString*)text { return [self.owner sanitizeOmniboxPaste:text]; }
- (NSDictionary<NSString*,NSString*>*)classifyOmniboxPaste:(NSString*)text { return [self.owner classifyOmniboxPaste:text]; }
- (void)performOmniboxPasteAction:(NSDictionary<NSString*,NSString*>*)action card:(SlateOmniboxCard*)card { [self.owner performOmniboxPasteAction:action card:card]; }
- (void)hideSuggestions { [self.owner hideSuggestions]; }
- (void)submitOmniboxCard:(SlateOmniboxCard*)card { [self.owner submitOmniboxCard:card]; }
- (void)showSiteInformation:(id)sender {
 (void)sender;
 const auto* tab=model.find(self.tabId);
 if(!tab || tab->url.empty() || tab->url=="about:blank") return;
 WKWebView* webView=nil;
 auto runtime=runtimes.find(self.tabId);
 if(runtime!=runtimes.end()) for(NSView* view in runtime->second.host.subviews)
  if([view isKindOfClass:WKWebView.class]) { webView=(WKWebView*)view; break; }
 [[SlateSiteCardPanel sharedPanel] updateWithURL:[NSURL URLWithString:Text(tab->url)]
                                          trust:webView ? webView.serverTrust : NULL
                                  secureContent:webView ? webView.hasOnlySecureContent : YES
                                           zoom:self.owner.zoomPercent];
 [SlateSiteCardPanel sharedPanel].owner=self.owner;
 [[SlateSiteCardPanel sharedPanel] toggleForAnchor:self.securityButton inWindow:self.window];
}
- (void)toggleBookmark:(id)sender {
 (void)sender;
 const auto* tab=model.find(self.tabId);
 if(!tab || tab->url.rfind("http",0)!=0) return;
 SlateBookmarks* store=[SlateBookmarks sharedStore];
 NSString* url=Text(tab->url);
 SlateBookmark* existing=[store findURL:url];
 if(existing) [store removeWithIdentifier:existing.identifier];
 else [store addURL:url title:TabLabel(*tab)];
 [self refresh];
 [self.owner rebuildBookmarksBar];
 [self.owner rebuildBookmarksMenu];
 [self.owner scheduleSave];
}
- (void)showShields:(id)sender { (void)sender; [self.owner showShields:self.shieldsButton]; }
- (void)showDownloads:(id)sender {
 (void)sender;
 [[SlateDownloadsPanel sharedPanel] toggleForButton:self.downloadButton inWindow:self.window];
}
- (BOOL)windowShouldClose:(NSWindow*)sender {
 self.closingWindow=YES;
 for(NSNumber* key in [self.tabIds copy]) [self.owner closeTabWithId:key.unsignedLongLongValue];
 return NO;
}
- (void)windowDidResize:(NSNotification*)notification {
 [self layoutChrome];
 auto it=runtimes.find(self.tabId);
 if(it!=runtimes.end() && it->second.engine) it->second.engine->host_geometry_changed();
}
- (void)windowDidBecomeKey:(NSNotification*)notification {
 [self.owner.zoomIndicator dismiss];
 [self.owner updateZoomMenu];
 auto it=runtimes.find(self.tabId);
 if(it!=runtimes.end() && it->second.engine) { it->second.engine->set_occluded(NO); it->second.engine->focus(); }
}
- (void)windowDidChangeOcclusionState:(NSNotification*)notification { [self.owner syncBrowserOcclusion]; }
- (void)windowDidMiniaturize:(NSNotification*)notification { [self.owner syncBrowserOcclusion]; }
- (void)windowDidDeminiaturize:(NSNotification*)notification { [self.owner syncBrowserOcclusion]; }
- (void)dismissWithoutClosingTab {
 self.window.delegate=nil;
 [self.window close];
 self.window=nil;
}
@end

@implementation SlateDelegate {
 NSTimeInterval _spaceSwipeHistTime[24];
 CGFloat _spaceSwipeHistOffset[24];
 int _spaceSwipeHistCount;
 int _spaceSwipeDetent;
}

- (void)ensureTabSwitcher {
 if(!self.tabSwitcher) {
  self.tabSwitcher=[SlateTabSwitcher new]; self.tabSwitcher.owner=self;
 }
 [self.tabSwitcher useSpace:self.spacesManager.currentSpaceId ?: @"default"];
}
- (TabId)switcherRepresentative:(TabId)identifier {
 if(self.detachedTabs[@(identifier)]) return identifier;
 const auto pair=workspace.pair_for(identifier);
 return pair ? pair->left : identifier;
}
- (void)rememberSwitcherTab:(TabId)identifier {
 if(!identifier || self.splitInstalling || self.switcherCommitting || self.quitting) return;
 [self ensureTabSwitcher];
 NSMutableArray<NSNumber*>* alive=[NSMutableArray array];
 for(const auto& tab:model.tabs()) if(!model.closing(tab.id)) [alive addObject:@([self switcherRepresentative:tab.id])];
 [self.tabSwitcher leftTab:[self switcherRepresentative:identifier] alive:alive];
}
- (void)startTabSwitcher:(NSEvent*)event {
 if(self.quitting) return;
 [self ensureTabSwitcher];
 NSMutableArray<NSNumber*>* cards=[NSMutableArray array];
 for(TabId id:[self orderedIds]) {
  if(model.closing(id)) continue;
  NSNumber* key=@([self switcherRepresentative:id]);
  if(![cards containsObject:key]) [cards addObject:key];
 }
 NSMutableArray<NSNumber*>* moons=[NSMutableArray array];
 // Retain every tab in multi-tab detached windows; each remains reachable.
 for(NSWindow* window in NSApp.orderedWindows) {
  SlateDetachedTabWindow* detached=[self detachedTabForWindow:window];
  if(!detached || detached.closingWindow) continue;
  for(NSNumber* key in [@[ @(detached.tabId) ] arrayByAddingObjectsFromArray:detached.tabIds])
   if(!model.closing(key.unsignedLongLongValue) && ![moons containsObject:key]) [moons addObject:key];
 }
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:event.window];
 TabId current=detached ? detached.tabId : [self switcherRepresentative:model.selected()];
 [self dismissOmniboxOverlay]; [self hideSuggestions];
 [self.tabSwitcher beginInWindow:event.window ?: self.window cards:cards moons:moons current:current fromMoon:detached!=nil backwards:(event.modifierFlags&NSEventModifierFlagShift)!=0];
}
- (SlateTabPreview*)switcherTab:(TabId)identifier {
 const auto* tab=model.find(identifier);
 if(!tab || model.closing(identifier)) return nil;
 SlateTabPreview* result=[SlateTabPreview new];
 result.identifier=identifier; result.address=Text(tab->url);
 result.title=TabLabel(*tab); result.icon=[self iconForTab:*tab];
 result.muted=[self tabIsMuted:identifier]; result.moon=self.detachedTabs[@(identifier)]!=nil;
 if(auto it=runtimes.find(identifier);it!=runtimes.end()) result.screens=it->second.page_screens;
 if(!result.moon) if(const auto pair=workspace.pair_for(identifier); pair && pair->left==identifier) {
  const auto* other=model.find(pair->right);
  if(other && !model.closing(other->id)) {
   result.partner=other->id;
   result.title=[result.title stringByAppendingFormat:@" · %@",TabLabel(*other)];
   result.muted=result.muted || [self tabIsMuted:other->id];
  }
 }
 return result;
}
- (void)switcherPreview:(TabId)identifier completion:(void(^)(NSImage*))completion {
 // webViewForTab only inspects an existing runtime; never build or wake one here.
 WKWebView* web=[self webViewForTab:identifier];
 if(!web || NSWidth(web.bounds)<1 || NSHeight(web.bounds)<1) { completion(nil); return; }
 WKSnapshotConfiguration* config=[WKSnapshotConfiguration new]; config.snapshotWidth=@180;
 if(self.detachedTabs[@(identifier)]) {
  NSString* address=web.URL.absoluteString;
  [web evaluateJavaScript:@"Math.max(1, document.documentElement.scrollHeight / Math.max(1, innerHeight))" completionHandler:^(id value,NSError* error) {
   if(!error && [value respondsToSelector:@selector(doubleValue)] && [web.URL.absoluteString isEqual:address])
    if(auto it=runtimes.find(identifier);it!=runtimes.end()) it->second.page_screens=[value doubleValue];
   [web takeSnapshotWithConfiguration:config completionHandler:^(NSImage* image,NSError* error) { completion(error ? nil : image); }];
  }];
 } else [web takeSnapshotWithConfiguration:config completionHandler:^(NSImage* image,NSError* error) { completion(error ? nil : image); }];
}
- (void)switcherPick:(TabId)identifier {
 [self rememberSwitcherTab:[self activeBrowserTab]];
 if(!self.detachedTabs[@(identifier)]) if(const auto pair=workspace.pair_for(identifier))
  identifier=pair->active==slate::SplitSide::Left ? pair->left : pair->right;
 self.switcherCommitting=YES;
 [self activateTab:identifier];
 self.switcherCommitting=NO;
 if(!self.detachedTabs[@(identifier)]) [self.window makeKeyAndOrderFront:nil];
}
- (void)switcherAction:(unichar)action tab:(TabId)identifier {
 if(!model.find(identifier)) return;
 if(action=='w') { [self closeTabWithId:identifier]; return; }
 if(action=='m') {
  [self toggleTabMute:identifier];
  if(const auto pair=workspace.pair_for(identifier)) {
   TabId partner=identifier==pair->left ? pair->right : pair->left;
   if([self tabIsMuted:partner]!=[self tabIsMuted:identifier]) [self toggleTabMute:partner];
  }
 }
 if(action=='r') {
  if(auto it=runtimes.find(identifier);it!=runtimes.end() && it->second.engine) it->second.engine->reload();
 }
 if(action=='o' && self.detachedTabs[@(identifier)]) [self moveTab:identifier toWindow:nil before:0];
}
- (instancetype)init {
 if(self = [super init]) {
  self.spacesManager = [SlateSpacesManager sharedManager];
  self.tabIcons = [NSMutableDictionary dictionary];
  self.detachedTabs=[NSMutableDictionary dictionary];
 }
 return self;
}
- (NSButton*)button:(NSString*)title action:(SEL)action {
 NSButton* button=[NSButton buttonWithTitle:title target:self action:action];
 button.bezelStyle=NSBezelStyleRounded; button.font=[NSFont systemFontOfSize:11];
 return button;
}
- (NSImage*)navSymbol:(NSString*)name fallback:(NSString*)fallback label:(NSString*)label {
 NSImage* image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:label]
  ?: [NSImage imageWithSystemSymbolName:fallback accessibilityDescription:label];
 NSImageSymbolConfiguration* config=[NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
 return [image imageWithSymbolConfiguration:config] ?: image;
}
- (SlateNavButton*)navButton:(NSString*)symbol fallback:(NSString*)fallback label:(NSString*)label
                     action:(SEL)action motion:(SlateNavMotion)motion {
 SlateNavButton* button=[[SlateNavButton alloc] initWithFrame:NSZeroRect];
 button.target=self; button.action=action; button.navMotion=motion;
 button.bezelStyle=NSBezelStyleInline; button.bordered=NO; button.imagePosition=NSImageOnly;
 button.translatesAutoresizingMaskIntoConstraints=NO; button.toolTip=label;
 button.refusesFirstResponder=YES; button.keyEquivalent=@"";
 button.wantsLayer=YES; button.layer.cornerRadius=7; button.layer.masksToBounds=YES;
 button.glyph=[[NSImageView alloc] initWithFrame:NSZeroRect];
 button.glyph.image=[self navSymbol:symbol fallback:fallback label:label];
 button.glyph.imageScaling=NSImageScaleProportionallyDown;
 button.glyph.contentTintColor=NSColor.labelColor;
 button.glyph.wantsLayer=YES;
 button.glyph.translatesAutoresizingMaskIntoConstraints=NO;
 [button addSubview:button.glyph];
 [NSLayoutConstraint activateConstraints:@[
  [button.widthAnchor constraintEqualToConstant:28],
  [button.heightAnchor constraintEqualToConstant:28],
  [button.glyph.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
  [button.glyph.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
  [button.glyph.widthAnchor constraintEqualToConstant:14],
  [button.glyph.heightAnchor constraintEqualToConstant:14]
 ]];
 return button;
}
- (NSTextField*)label:(NSString*)value size:(CGFloat)size color:(NSColor*)color {
 NSTextField* field=[NSTextField labelWithString:value];
 field.font=[NSFont systemFontOfSize:size]; field.textColor=color;
 field.drawsBackground=NO; return field;
}
- (std::vector<TabId>)orderedIds {
 std::vector<TabId> pinned, body;
 std::set<TabId> seen;
 std::set<std::string> emittedGroups;
 for(const auto& tab:model.tabs()) if(tab.pinned && !self.detachedTabs[@(tab.id)]) { pinned.push_back(tab.id); seen.insert(tab.id); }
 for(const auto& tab:model.tabs()) {
  if(self.detachedTabs[@(tab.id)] || seen.contains(tab.id)) continue;
  if(!tab.group_id.empty() && model.find_group(tab.group_id)) {
   if(emittedGroups.insert(tab.group_id).second) {
    for(const auto& member:model.tabs()) {
     if(!self.detachedTabs[@(member.id)] && !member.pinned && !seen.contains(member.id) && member.group_id==tab.group_id) {
      body.push_back(member.id);
      seen.insert(member.id);
     }
    }
   }
  } else {
   body.push_back(tab.id);
   seen.insert(tab.id);
  }
 }
 pinned.insert(pinned.end(), body.begin(), body.end());
 return pinned;
}
- (std::vector<SideRow>)buildSidebarRows {
 std::vector<SideRow> rows;
 const BOOL rail=[self sidebarIconRail];
 std::set<TabId> placed;
 std::set<std::string> emittedGroups;
 const TabId activeId = model.selected();
 const auto activePair = workspace.pair_for(activeId);
 for(const auto& tab:model.tabs()) {
  if(tab.pinned && !self.detachedTabs[@(tab.id)]) placed.insert(tab.id);
 }
 for(const auto& tab:model.tabs()) {
  if(self.detachedTabs[@(tab.id)] || placed.contains(tab.id)) continue;
  const auto* group = !tab.group_id.empty() ? model.find_group(tab.group_id) : nullptr;
  if(group) {
   if(!emittedGroups.insert(group->id).second) continue;
   if(!rail) rows.push_back({SideRow::Kind::Group,0,group->id});
   std::vector<TabId> members;
   for(const auto& m:model.tabs()) {
    if(!self.detachedTabs[@(m.id)] && !m.pinned && !placed.contains(m.id) && m.group_id==group->id) {
     members.push_back(m.id);
     placed.insert(m.id);
    }
   }
   if(group->collapsed && !rail) {
    // Keep the active tab (and its visible split partner if in this group) visible beneath a collapsed header.
    for(TabId mid : members) {
     const BOOL isShownActive = (mid == activeId) || (activePair && activePair->contains(mid));
     if(isShownActive) rows.push_back({SideRow::Kind::Tab,mid,{}});
    }
   } else {
    for(TabId mid : members) rows.push_back({SideRow::Kind::Tab,mid,{}});
   }
  } else {
   rows.push_back({SideRow::Kind::Tab,tab.id,{}});
   placed.insert(tab.id);
  }
 }
 // Preserve any newly-created empty group headers (e.g., while inline renaming).
 if(!rail) {
  for(const auto& group:model.groups()) {
   if(!emittedGroups.contains(group.id)) rows.push_back({SideRow::Kind::Group,0,group.id});
  }
 }
 rows.push_back({SideRow::Kind::NewTab,0,{}});
 return rows;
}
- (const std::vector<SideRow>&)sidebarRows {
 static std::vector<SideRow> cache;
 static NSUInteger built=~0u;
 if(built!=self.sideRowsGen) {
  built=self.sideRowsGen;
  cache=[self buildSidebarRows];
 }
 return cache;
}
- (void)pinEdges:(NSView*)view to:(NSView*)parent top:(CGFloat)top {
 view.translatesAutoresizingMaskIntoConstraints=NO;
 [NSLayoutConstraint activateConstraints:@[
  [view.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor],
  [view.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor],
  [view.topAnchor constraintEqualToAnchor:parent.topAnchor constant:top],
  [view.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor]
 ]];
}
- (BOOL)sidebarRevealed {
 return self.verticalTabs && (!self.tabsCollapsed || self.sidebarPeeking);
}
- (BOOL)sidebarIconRail {
 return [self sidebarRevealed] && [self sidebarLayoutWidth] < kSidebarLabelWidth;
}
- (BOOL)stripRevealed {
 return !self.verticalTabs && !self.tabsCollapsed;
}
- (CGFloat)sidebarLayoutWidth {
 if(![self sidebarRevealed]) return 0;
 CGFloat width=ClampSidebarWidth(self.sidebarUserWidth, self.window.frame.size.width);
 // The native traffic lights can require more room than the minimum icon rail.
 // Give that protected titlebar space to the rail instead of leaving a dead gap.
 if(width<kSidebarLabelWidth && self.plateFromTraffic.constant>0)
  width=MAX(width,self.plateFromTraffic.constant-kPlateInset);
 return width;
}
- (BOOL)isDarkAppearance {
 const BOOL systemDark=[[self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
 return (self.themeMode==1) ? NO : ((self.themeMode==2) ? YES : systemDark);
}
 - (void)createWindow {
 InstallThemeFrameSwizzle();
 self.sessionWritable=YES;
 const BOOL benchClean = [NSProcessInfo.processInfo.environment[@"SLATE_BENCH_CLEAN"] boolValue];
 NSString* loadError=nil;
 if(benchClean) {
  self.sessionWritable=NO;
  model=slate::TabModel();
  if(self.earlyURLs.count) {
   for(NSURL* u in self.earlyURLs) {
    NSString* s=u.absoluteString;
    if(s.length) model.add(s.UTF8String);
   }
   [self.earlyURLs removeAllObjects];
  } else {
   model.add("about:blank");
  }
 } else {
  session=slate::make_session_store([DataDirectory() stringByAppendingPathComponent:@"session.json"].UTF8String);
  try { model=slate::TabModel(session->load(), session->last_groups()); }
  catch(const std::exception&) { self.sessionWritable=NO; loadError=@"The saved session could not be read. The original file is preserved; this window will not overwrite it."; }
  if(model.tabs().empty()) model.add("about:blank");
 }
 UiPrefs prefs=LoadUiPrefs();
 self.showBookmarksBar=prefs.showBookmarksBar;
 if(self.showBookmarksBar && !benchClean) {
  try { bookmarks=slate::load_bookmarks(BookmarksPath().UTF8String); }
  catch(const std::exception&) { bookmarks=std::make_unique<slate::BookmarkList>(); }
 } else {
  bookmarks=std::make_unique<slate::BookmarkList>();
  if(!benchClean) {
   NSString* bmPath=BookmarksPath();
   dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    std::unique_ptr<slate::BookmarkList> loaded;
    try { loaded=slate::load_bookmarks(bmPath.UTF8String); }
    catch(const std::exception&) { return; }
    auto sharedLoaded=std::shared_ptr<slate::BookmarkList>(std::move(loaded));
    dispatch_async(dispatch_get_main_queue(), ^{
     if(bookmarks && bookmarks->items().empty() && sharedLoaded && !sharedLoaded->items().empty()) {
      *bookmarks = *sharedLoaded;
     }
    });
   });
  }
 }
 self.verticalTabs=prefs.vertical;
 self.allowHideIconSidebar=prefs.allowHideIconSidebar;
 self.sidebarUserWidth=ClampSidebarWidth(prefs.sidebarWidth, 1200);
 self.tabsCollapsed=prefs.collapsed;
 if(self.verticalTabs && self.sidebarUserWidth < kSidebarLabelWidth && !self.allowHideIconSidebar) {
  self.tabsCollapsed=NO;
 }
 self.sidebarEdgeArmed=YES;
 self.zoomPercent=100; // Legacy global zoom no longer controls independent tabs.
 self.accentId=prefs.accent.length ? prefs.accent : @"rose";
 self.accentHex=prefs.accentHex ?: @"";
 self.accentHex2=prefs.accentHex2 ?: @"";
 self.recentlyClosedTabs=[NSMutableArray array];
 self.graniteIntensity=prefs.graniteIntensity;
 self.themeMode=prefs.themeMode;
 self.pages120Hz=prefs.pages120Hz;
 self.tabStyle=prefs.tabStyle;
 auto savedPairs=prefs.splitGroups;
 if(savedPairs.empty() && prefs.splitLeft && prefs.splitRight && prefs.splitLeft!=prefs.splitRight)
  savedPairs.push_back({prefs.splitLeft,prefs.splitRight,prefs.splitRatio,
   prefs.splitRightActive ? slate::SplitSide::Right : slate::SplitSide::Left});
 for(const auto& pair:savedPairs) {
  if(pair.tabs.size() >= 2) {
   std::vector<TabId> liveTabs;
   std::vector<double> liveSizes;
   for(size_t i=0;i<pair.tabs.size();++i) {
    if(model.find(pair.tabs[i])) {
     liveTabs.push_back(pair.tabs[i]);
     liveSizes.push_back(i < pair.sizes.size() ? pair.sizes[i] : 1.0);
    }
   }
   if(liveTabs.size() >= 2) workspace.open_group(liveTabs, liveSizes, pair.focused);
  } else if(model.find(pair.left) && model.find(pair.right)) {
   workspace.open(pair.left,pair.right,slate::SplitSide::Right);
   workspace.ratio=pair.ratio;
   workspace.active=pair.active;
  }
 }
 workspace.select(model.selected());
 [SlateFrameRate setFast:self.pages120Hz];
 self.floatingTabId=0;
 self.window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1200,800)
  styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|
            NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView
  backing:NSBackingStoreBuffered defer:NO];
 self.window.title=@"Slate"; self.window.delegate=self; self.window.releasedWhenClosed=NO;
 self.window.minSize=NSMakeSize(480,360); self.window.titlebarAppearsTransparent=YES;
 self.window.titleVisibility=NSWindowTitleHidden; self.window.tabbingMode=NSWindowTabbingModeDisallowed;
 self.window.titlebarSeparatorStyle=NSTitlebarSeparatorStyleNone;
 {
  const BOOL systemDark=[[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
  const BOOL isDark=(self.themeMode==1) ? NO : ((self.themeMode==2) ? YES : systemDark);
  self.window.backgroundColor=ChromeAccent([self effectiveAccentId], [self effectiveAccentHex], isDark);
 }
 [self.window setFrameAutosaveName:@"SlateMainWindow"];
 if(self.window.frame.size.width < 600 || self.window.frame.size.height < 400) {
  [self.window setFrame:NSMakeRect(100, 100, 1200, 800) display:NO];
  [self.window center];
 }
 self.window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary | NSWindowCollectionBehaviorFullScreenAllowsTiling;
 self.window.defaultButtonCell=nil;
 SlateConfigureArdiaTrafficLights(self.window);
 SLATE_TRACE_MS("win_created");
 // Ardia early-window pattern: put the themed window on screen immediately (~145ms)
 // before building secondary chrome views, eliminating perceived cold-launch lag.
 [self.window makeKeyAndOrderFront:nil];
 [NSApp activateIgnoringOtherApps:YES];
 if(gSlateLaunchStartTime > 0) {
  fprintf(stderr, "SLATE_PERF window_on_screen_ms=%.1f\n", (CACurrentMediaTime() - gSlateLaunchStartTime) * 1000.0);
 }
 NSView* root=self.window.contentView;
 root.wantsLayer=YES;
 // Keep AppKit in charge of the content view's window-sized frame.
 root.translatesAutoresizingMaskIntoConstraints=YES;
 root.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 // Create chromePlate -> stage -> content at their exact final frame and attach to root
 // IMMEDIATELY so the first tab's WKWebView attaches to the live NSWindow and kicks off
 // WebKit XPC + loadRequest BEFORE [NSApp finishLaunching] / secondary chrome construction.
 const CGFloat initialSideW = (self.verticalTabs && !self.tabsCollapsed) ? ClampSidebarWidth(self.sidebarUserWidth, NSWidth(root.bounds)) : 0.0;
 const CGFloat initialTitleH = (self.verticalTabs || self.tabsCollapsed) ? 0.0 : kTitlebarHeight;
 const CGFloat plateX = initialSideW + kPlateInset;
 const CGFloat plateY = kPlateInset;
 const CGFloat plateW = MAX(120.0, NSWidth(root.bounds) - plateX - kPlateInset);
 const CGFloat plateH = MAX(120.0, NSHeight(root.bounds) - initialTitleH - 2.0 * kPlateInset);
 self.plateShadowView=[[SlatePlateShadowView alloc] initWithFrame:NSMakeRect(plateX, plateY, plateW, plateH)];
 ((SlatePlateShadowView*)self.plateShadowView).shadowCornerRadius = kPlateRadius;
 self.plateShadowView.translatesAutoresizingMaskIntoConstraints=NO;
 self.plateShadowView.wantsLayer=YES;
 self.plateShadowView.layer.masksToBounds=NO;
 [root addSubview:self.plateShadowView];
 self.chromePlate=[[NSView alloc] initWithFrame:NSMakeRect(plateX, plateY, plateW, plateH)];
 self.chromePlate.translatesAutoresizingMaskIntoConstraints=NO;
 self.chromePlate.wantsLayer=YES;
 self.chromePlate.layer.masksToBounds=NO;
 self.chromePlate.layer.shadowOpacity=0;
 [root addSubview:self.chromePlate];
 self.stage=[[SlateStageView alloc] initWithFrame:self.chromePlate.bounds];
 ((SlateStageView*)self.stage).owner=self;
 self.stage.translatesAutoresizingMaskIntoConstraints=NO;
 self.stage.wantsLayer=YES;
 self.stage.layer.masksToBounds=NO;
 [self.chromePlate addSubview:self.stage];
 const CGFloat topBarH = kToolbarHeight + (self.showBookmarksBar ? kBookmarksBarHeight : 0.0);
 const NSRect initContentRect = NSMakeRect(0, 0, plateW, MAX(60.0, plateH - topBarH));
 self.content=[[SlatePageSlot alloc] initWithFrame:initContentRect];
 ((SlatePageSlot*)self.content).owner=self;
 [self.content registerForDraggedTypes:@[@"slate.tab.drag"]];
 self.content.translatesAutoresizingMaskIntoConstraints=NO;
 self.content.wantsLayer=YES;
 self.content.clipsToBounds=NO;
 self.content.layer.masksToBounds=NO;
 [self.stage addSubview:self.content];
 self.tabIcons=[NSMutableDictionary dictionary];
 shields=std::make_unique<slate::ShieldController>();
 if(!slate::WebKitShields::Shared().IsEnabled()) shields->set_mode(slate::ShieldMode::Off);
 for(const auto& site:slate::WebKitShields::Shared().DisabledSites()) shields->pause_site(site);
 const BOOL initialNeedsWeb = (!workspace.visible_for(model.selected()) && model.find(model.selected()) && model.find(model.selected())->url != "about:blank");
 self.pendingLoadError = loadError;
 self.pendingInitialNeedsWeb = initialNeedsWeb;
 self.pendingBenchClean = benchClean;
 if(initialNeedsWeb) {
  [self activateTab:model.selected()];
  SLATE_TRACE_MS("first_tab_activated");
 }
}
- (void)finishCreateWindowChrome {
 if(self.chromeBuilt || !self.window) return;
 self.chromeBuilt = YES;
 NSView* root=self.window.contentView;
 NSString* loadError = self.pendingLoadError;
 const BOOL initialNeedsWeb = self.pendingInitialNeedsWeb;
 const BOOL benchClean = self.pendingBenchClean;
 [NSDistributedNotificationCenter.defaultCenter addObserver:self
  selector:@selector(systemAppearanceDidChange:)
  name:@"AppleInterfaceThemeChangedNotification"
  object:nil];
 [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionNew context:nil];
 [NSNotificationCenter.defaultCenter addObserver:self
  selector:@selector(onBookmarksChangedNotification:)
  name:SlateBookmarksChangedNotification
  object:nil];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appDidResignActive:)
  name:NSApplicationDidResignActiveNotification object:NSApp];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(appDidBecomeActive:)
  name:NSApplicationDidBecomeActiveNotification object:NSApp];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(downloadStarted:)
  name:SlateDownloadStartedNotification object:SlateDownloadManager.sharedManager];
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(askChatGPTFromPage:)
  name:SlateAskChatGPTFromPageNotification object:nil];
 self.titlebar=[[SlateDragRegion alloc] initWithFrame:NSZeroRect];
 self.titlebar.translatesAutoresizingMaskIntoConstraints=NO;
 self.titlebar.wantsLayer=YES;
 self.titlebar.clipsToBounds=NO;
 self.titlebarHeight=[self.titlebar.heightAnchor constraintEqualToConstant:self.verticalTabs || self.tabsCollapsed ? 0 : kTitlebarHeight];
 self.tabCluster=[[SlateTabCluster alloc] initWithFrame:NSZeroRect];
 ((SlateTabCluster*)self.tabCluster).owner=self;
 self.tabCluster.translatesAutoresizingMaskIntoConstraints=NO;
 self.tabCluster.clipsToBounds=NO;
 [self.tabCluster setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.tabCluster setContentCompressionResistancePriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.titlebar addSubview:self.tabCluster];
 self.sidebarNavButton=[self navButton:@"sidebar.left" fallback:@"rectangle.split.1x2" label:@"Sidebar"
  action:@selector(toggleTabsReveal:) motion:SlateNavMotionNone];
 self.backButton=[self navButton:@"chevron.left" fallback:@"chevron.left" label:@"Back"
  action:@selector(goBack:) motion:SlateNavMotionBack];
 self.forwardButton=[self navButton:@"chevron.right" fallback:@"chevron.right" label:@"Forward"
  action:@selector(goForward:) motion:SlateNavMotionForward];
 {
  __weak SlateDelegate* weakNavSelf=self;
  self.backButton.historyMenuProvider=^NSMenu*{ return [weakNavSelf historyMenuForBack:YES]; };
  self.forwardButton.historyMenuProvider=^NSMenu*{ return [weakNavSelf historyMenuForBack:NO]; };
 }
 self.reloadButton=[self navButton:@"arrow.clockwise" fallback:@"arrow.clockwise" label:@"Reload"
  action:@selector(reload:) motion:SlateNavMotionReload];
 self.navCluster=[NSStackView stackViewWithViews:@[self.sidebarNavButton,self.backButton,self.forwardButton,self.reloadButton]];
 self.navCluster.orientation=NSUserInterfaceLayoutOrientationHorizontal;
 self.navCluster.spacing=4; self.navCluster.alignment=NSLayoutAttributeCenterY;
 self.navCluster.translatesAutoresizingMaskIntoConstraints=NO;
 SlateTabPills* tabPills=[[SlateTabPills alloc] initWithFrame:NSZeroRect];
 tabPills.owner=self;
 self.tabPills=tabPills;
 self.tabPills.orientation=NSUserInterfaceLayoutOrientationHorizontal;
 self.tabPills.spacing=(self.tabStyle == 1) ? 3.0 : 8.0;
 self.tabPills.alignment=NSLayoutAttributeBottom;
 self.tabPills.edgeInsets=NSEdgeInsetsMake(0,0,0,2);
 self.tabPills.translatesAutoresizingMaskIntoConstraints=NO;
 self.tabPills.wantsLayer=YES;
 self.tabPills.clipsToBounds=NO;
 self.tabPills.layer.masksToBounds=NO;
 self.splitTabShapeLayers=[NSMutableArray array];
 self.splitTabSeparatorLayers=[NSMutableArray array];
 self.groupTabRailLayers=[NSMutableArray array];
 [self.tabPills setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.tabPills setContentCompressionResistancePriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.tabCluster addSubview:self.tabPills];
 NSImage* newTabIcon=nil;
 if(@available(macOS 11.0, *)) {
  NSImageSymbolConfiguration* cfg=[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium];
  newTabIcon=[[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New tab"] imageWithSymbolConfiguration:cfg];
 }
 if(!newTabIcon) {
  newTabIcon=[NSImage imageNamed:@"TabIconTemplate"];
  newTabIcon.size=NSMakeSize(14, 14);
 }
 self.addButton=[[SlateAddTabButton alloc] initWithFrame:NSMakeRect(0,0,26,26)];
 self.addButton.image=newTabIcon;
 self.addButton.target=self; self.addButton.action=@selector(newTab:);
 self.addButton.bezelStyle=NSBezelStyleInline; self.addButton.bordered=NO; self.addButton.imagePosition=NSImageOnly;
 self.addButton.translatesAutoresizingMaskIntoConstraints=NO; self.addButton.toolTip=@"New tab (⌘T)";
 self.addButton.refusesFirstResponder=YES; self.addButton.keyEquivalent=@"";
 self.addButton.wantsLayer=YES; self.addButton.alphaValue=0.72;
 self.addButton.layer.cornerCurve=kCACornerCurveContinuous;
 self.addButton.layer.cornerRadius=7.0;
 [self.tabCluster addSubview:self.addButton];
 self.tabStripWidth=[self.tabPills.widthAnchor constraintEqualToConstant:96];
 self.tabStripWidth.priority=NSLayoutPriorityDefaultLow;
 self.addWidth=[self.addButton.widthAnchor constraintEqualToConstant:26];
 self.spaceBadgeButton=[[NSButton alloc] initWithFrame:NSMakeRect(0,0,20,20)];
 self.spaceBadgeButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.spaceBadgeButton.bordered=NO;
 self.spaceBadgeButton.bezelStyle=NSBezelStyleInline;
 self.spaceBadgeButton.wantsLayer=YES;
 self.spaceBadgeButton.layer.cornerRadius=10.0;
 self.spaceBadgeButton.layer.masksToBounds=YES;
 if(@available(macOS 11.0, *)) self.spaceBadgeButton.layer.cornerCurve=kCACornerCurveContinuous;
 self.spaceBadgeButton.target=self;
 self.spaceBadgeButton.action=@selector(spaceBadgeClicked:);
 self.spaceBadgeButton.refusesFirstResponder=YES;
 [self.titlebar addSubview:self.spaceBadgeButton];
 self.tabLeadingTitle=[self.tabCluster.leadingAnchor constraintEqualToAnchor:self.titlebar.leadingAnchor constant:112];
 [NSLayoutConstraint activateConstraints:@[
  [self.spaceBadgeButton.trailingAnchor constraintEqualToAnchor:self.titlebar.trailingAnchor constant:-14],
  [self.spaceBadgeButton.centerYAnchor constraintEqualToAnchor:self.titlebar.centerYAnchor],
  [self.spaceBadgeButton.widthAnchor constraintEqualToConstant:20],
  [self.spaceBadgeButton.heightAnchor constraintEqualToConstant:20],
  self.tabLeadingTitle,
  [self.tabCluster.bottomAnchor constraintEqualToAnchor:self.titlebar.bottomAnchor],
  [self.tabCluster.topAnchor constraintEqualToAnchor:self.titlebar.topAnchor constant:4],
  [self.tabCluster.trailingAnchor constraintLessThanOrEqualToAnchor:self.spaceBadgeButton.leadingAnchor constant:-8],
  [self.tabPills.leadingAnchor constraintEqualToAnchor:self.tabCluster.leadingAnchor],
  [self.tabPills.bottomAnchor constraintEqualToAnchor:self.tabCluster.bottomAnchor],
  [self.tabPills.topAnchor constraintEqualToAnchor:self.tabCluster.topAnchor],
  self.tabStripWidth,
  [self.addButton.leadingAnchor constraintEqualToAnchor:self.tabPills.trailingAnchor constant:4],
  [self.addButton.centerYAnchor constraintEqualToAnchor:self.tabCluster.centerYAnchor],
  [self.addButton.heightAnchor constraintEqualToConstant:26],
  [self.addButton.trailingAnchor constraintEqualToAnchor:self.tabCluster.trailingAnchor],
  self.addWidth
 ]];
 NSImage* shieldsIcon=[NSImage imageWithSystemSymbolName:@"checkmark.shield" accessibilityDescription:@"Slate Shields"]
  ?: [NSImage imageWithSystemSymbolName:@"shield" accessibilityDescription:@"Slate Shields"];
 self.shieldsButton=[NSButton buttonWithImage:shieldsIcon target:self action:@selector(showShields:)];
 self.shieldsButton.bezelStyle=NSBezelStyleInline; self.shieldsButton.bordered=NO;
 self.shieldsButton.imagePosition=NSImageOnly;
 self.shieldsButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.shieldsButton.toolTip=@"Slate Shields";
 self.shieldsButton.refusesFirstResponder=YES;
 NSImage* bookmarkIcon=[NSImage imageWithSystemSymbolName:@"star" accessibilityDescription:@"Bookmark"]
  ?: [NSImage imageWithSystemSymbolName:@"bookmark" accessibilityDescription:@"Bookmark"];
 self.bookmarkButton=[NSButton buttonWithImage:bookmarkIcon target:self action:@selector(toggleBookmarksDropdown:)];
 self.bookmarkButton.bezelStyle=NSBezelStyleInline; self.bookmarkButton.bordered=NO;
 self.bookmarkButton.imagePosition=NSImageOnly;
 self.bookmarkButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.bookmarkButton.toolTip=@"Bookmarks (⌘D to toggle, click for dropdown)";
 self.bookmarkButton.refusesFirstResponder=YES;
 NSImage* chatIcon=nil;
 if(@available(macOS 11.0, *)) {
  NSImageSymbolConfiguration* cfg=[NSImageSymbolConfiguration configurationWithPointSize:13.0 weight:NSFontWeightRegular];
  chatIcon=[[NSImage imageWithSystemSymbolName:@"bubble.left" accessibilityDescription:@"Assistant"] imageWithSymbolConfiguration:cfg];
 }
 if(!chatIcon) {
  chatIcon=[NSImage imageWithSystemSymbolName:@"message" accessibilityDescription:@"Assistant"];
 }
 self.chatPanelButton=[NSButton buttonWithImage:chatIcon target:self action:@selector(toggleChatPanel:)];
 self.chatPanelButton.bezelStyle=NSBezelStyleInline; self.chatPanelButton.bordered=NO;
 self.chatPanelButton.imagePosition=NSImageOnly;
 self.chatPanelButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.chatPanelButton.toolTip=@"Assistant (⌘⇧A)";
 self.chatPanelButton.refusesFirstResponder=YES;
 NSNumber* savedChatW = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateChatPanelWidth"];
 self.chatPanelWidth = savedChatW ? MIN(MAX(savedChatW.doubleValue, 320.0), 620.0) : 400.0;
 self.downloadButton=[[SlateDownloadButton alloc] initWithFrame:NSMakeRect(0,0,22,22)];
 self.downloadButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.downloadButton.owner=self;
 [NSLayoutConstraint activateConstraints:@[
  [self.chatPanelButton.widthAnchor constraintEqualToConstant:22],
  [self.chatPanelButton.heightAnchor constraintEqualToConstant:22],
  [self.downloadButton.widthAnchor constraintEqualToConstant:22],
  [self.downloadButton.heightAnchor constraintEqualToConstant:22],
  [self.shieldsButton.widthAnchor constraintEqualToConstant:22],
  [self.shieldsButton.heightAnchor constraintEqualToConstant:22],
  [self.bookmarkButton.widthAnchor constraintEqualToConstant:22],
  [self.bookmarkButton.heightAnchor constraintEqualToConstant:22],
  [self.navCluster.heightAnchor constraintEqualToConstant:kTabHeight]
 ]];
 self.omnibox=[[SlateOmnibox alloc] initWithFrame:NSZeroRect];
 {
  __weak SlateDelegate* weakOmniSelf=self;
  self.omnibox.onHoverChanged=^(BOOL hovered) {
   (void)hovered;
   [weakOmniSelf syncAddressDisplay];
  };
 }
 self.omnibox.translatesAutoresizingMaskIntoConstraints=NO;
 self.omnibox.wantsLayer=YES; self.omnibox.layerContentsRedrawPolicy=NSViewLayerContentsRedrawOnSetNeedsDisplay;
 self.securityButton=[[NSButton alloc] initWithFrame:NSZeroRect];
 self.securityButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.securityButton.bordered=NO;
 self.securityButton.imagePosition=NSImageOnly;
 self.securityButton.image=[NSImage imageWithSystemSymbolName:@"lock.fill" accessibilityDescription:@"Site Information"] ?: [NSImage imageWithSystemSymbolName:@"lock" accessibilityDescription:@"Site Information"];
 self.securityButton.target=self;
 self.securityButton.action=@selector(showSiteCard:);
 self.securityButton.toolTip=@"Site Information";
 self.securityButton.refusesFirstResponder=YES;
 self.securityButton.hidden=YES;
 [self.omnibox addSubview:self.securityButton];
  self.stealthBadge=[[NSButton alloc] initWithFrame:NSZeroRect];
  self.stealthBadge.translatesAutoresizingMaskIntoConstraints=NO;
  self.stealthBadge.bordered=NO;
  self.stealthBadge.bezelStyle=NSBezelStyleInline;
  self.stealthBadge.wantsLayer=YES;
  self.stealthBadge.layer.cornerRadius=10.0;
  self.stealthBadge.layer.masksToBounds=YES;
  self.stealthBadge.layer.backgroundColor=[NSColor colorWithCalibratedWhite:0.12 alpha:0.95].CGColor;
  self.stealthBadge.layer.borderWidth=0.5;
  self.stealthBadge.layer.borderColor=[NSColor colorWithCalibratedWhite:0.35 alpha:0.75].CGColor;
  NSMutableAttributedString* badgeTitle=[[NSMutableAttributedString alloc] initWithString:@"🕶 Untrackable" attributes:@{
   NSFontAttributeName:[NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
   NSForegroundColorAttributeName:[NSColor colorWithCalibratedWhite:0.92 alpha:1.0]
  }];
  self.stealthBadge.attributedTitle=badgeTitle;
  self.stealthBadge.target=self;
  self.stealthBadge.action=@selector(showStealthInfo:);
  self.stealthBadge.toolTip=@"Untrackable Session Active\n• In-memory only (zero disk traces)\n• Anti-fingerprinting defenses active\n• WebRTC UDP leaks prevented\n• Trackers and pings blocked\n(Click for details)";
  self.stealthBadge.hidden=YES;
  [self.omnibox addSubview:self.stealthBadge];
 self.address=[[SlateAddressField alloc] initWithFrame:NSZeroRect];
 self.address.placeholderString=@"Search Google or enter address";
 self.address.font=[NSFont systemFontOfSize:14]; self.address.alignment=NSTextAlignmentLeft;
 self.address.usesSingleLineMode=YES;
 self.address.cell.scrollable=YES;
 self.address.cell.wraps=NO;
 self.address.textColor=NSColor.labelColor;
 self.address.bezeled=NO; self.address.bordered=NO; self.address.drawsBackground=NO;
 self.address.focusRingType=NSFocusRingTypeNone;
 self.address.target=self; self.address.action=@selector(navigate:); self.address.delegate=self;
 self.address.translatesAutoresizingMaskIntoConstraints=NO;
 self.address.accessibilityLabel=@"Website address";
 {
  __weak SlateDelegate* weakAddrSelf = self;
  self.address.onPrepareForFocus = ^NSString* {
   SlateDelegate* s = weakAddrSelf;
   if(!s) return nil;
   const auto* activeTab = model.find(model.selected());
   if(activeTab && activeTab->url != "about:blank" && activeTab->url != "about:blank#popup") {
    return Text(activeTab->url);
   }
   return s.address.stringValue ?: @"";
  };
  self.address.onDidFocus = ^{
   SlateDelegate* s = weakAddrSelf;
   if(!s) return;
   s.addressOpen = YES;
   s.addressDirty = NO;
   s.addressTyped = s.address.stringValue ?: @"";
   s.addressPrevField = s.addressTyped;
   s.addressEnding = nil;
   [s layoutOmnibox];
  };
 }
 [self.address setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.address setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.omnibox addSubview:self.address];
 self.autofillButton=[[NSButton alloc] initWithFrame:NSZeroRect];
 self.autofillButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.autofillButton.bordered=NO;
 self.autofillButton.bezelStyle=NSBezelStyleRegularSquare;
 self.autofillButton.buttonType=NSButtonTypeMomentaryChange;
 self.autofillButton.imagePosition=NSImageOnly;
 self.autofillButton.imageScaling=NSImageScaleProportionallyDown;
 self.autofillButton.refusesFirstResponder=YES;
 if (@available(macOS 11.0, *)) {
  NSImageSymbolConfiguration* keyCfg=[NSImageSymbolConfiguration configurationWithPointSize:12.0 weight:NSFontWeightRegular];
  self.autofillButton.image=[[NSImage imageWithSystemSymbolName:@"key" accessibilityDescription:@"Autofill Password"] imageWithSymbolConfiguration:keyCfg];
 }
 self.autofillButton.contentTintColor=self.barMuted ?: NSColor.secondaryLabelColor;
 self.autofillButton.toolTip=@"Autofill saved password for this site";
 self.autofillButton.target=self;
 self.autofillButton.action=@selector(triggerAutofillAction:);
 self.autofillButton.hidden=YES;
 [self.omnibox addSubview:self.autofillButton];
 self.pipButton=[[NSButton alloc] initWithFrame:NSZeroRect];
 self.pipButton.translatesAutoresizingMaskIntoConstraints=NO;
 self.pipButton.bordered=NO;
 self.pipButton.bezelStyle=NSBezelStyleRegularSquare;
 self.pipButton.buttonType=NSButtonTypeMomentaryChange;
 self.pipButton.imagePosition=NSImageOnly;
 self.pipButton.imageScaling=NSImageScaleProportionallyDown;
 self.pipButton.refusesFirstResponder=YES;
 if (@available(macOS 11.0, *)) {
  NSImageSymbolConfiguration* pipCfg=[NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:NSFontWeightRegular];
  self.pipButton.image=[[NSImage imageWithSystemSymbolName:@"pip.enter" accessibilityDescription:@"Picture in Picture"] imageWithSymbolConfiguration:pipCfg];
 }
 self.pipButton.contentTintColor=self.barMuted ?: NSColor.secondaryLabelColor;
 self.pipButton.toolTip=@"Picture in Picture (⌥⌘P)";
 self.pipButton.target=self;
 self.pipButton.action=@selector(toggleFloatingVideo:);
 self.pipButton.hidden=YES;
 [self.omnibox addSubview:self.pipButton];

 self.sidebar=[[NSView alloc] initWithFrame:NSZeroRect];
 self.sidebar.translatesAutoresizingMaskIntoConstraints=NO; self.sidebar.wantsLayer=YES;
 self.sidebar.clipsToBounds=YES;
 self.sidebar.layer.masksToBounds=YES;
 [root addSubview:self.sidebar positioned:NSWindowBelow relativeTo:self.chromePlate];
 self.sidebarWidth=[self.sidebar.widthAnchor constraintEqualToConstant:[self sidebarLayoutWidth]];
 self.sidebarLeading=[self.sidebar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:0];
 self.sidebarBelowChrome=[self.sidebar.topAnchor constraintEqualToAnchor:root.topAnchor];
 self.sidebarFromTop=[self.sidebar.topAnchor constraintEqualToAnchor:root.topAnchor];
 self.sidebarBelowChrome.active=NO;
 self.sidebarFromTop.active=YES;
 [NSLayoutConstraint activateConstraints:@[
  self.sidebarLeading,
  [self.sidebar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
  self.sidebarWidth
 ]];
 NSScrollView* scroll=[[NSScrollView alloc] initWithFrame:NSZeroRect];
 scroll.wantsLayer=YES;
 scroll.drawsBackground=NO;
 scroll.hasVerticalScroller=NO;
 scroll.hasHorizontalScroller=NO;
 scroll.autohidesScrollers=YES;
 scroll.scrollerStyle=NSScrollerStyleOverlay;
 if(scroll.verticalScroller) scroll.verticalScroller.hidden=YES;
 if(scroll.horizontalScroller) scroll.horizontalScroller.hidden=YES;
 scroll.borderType=NSNoBorder;
 scroll.translatesAutoresizingMaskIntoConstraints=NO;
 self.sidebarScrollView=scroll;
 self.tabList=[[SlateSidebarTable alloc] initWithFrame:NSZeroRect];
 ((SlateSidebarTable*)self.tabList).owner=self;
 self.tabList.autoresizingMask=NSViewWidthSizable;
 NSTableColumn* column=[[NSTableColumn alloc] initWithIdentifier:@"tab"];
 column.minWidth=24; column.maxWidth=4000; column.width=[self sidebarLayoutWidth] > 0 ? [self sidebarLayoutWidth] : (kSidebarOpenWidth-12);
 column.resizingMask=NSTableColumnAutoresizingMask;
 [self.tabList addTableColumn:column]; self.tabList.headerView=nil;
 if(@available(macOS 11.0, *)) self.tabList.style=NSTableViewStylePlain;
 self.tabList.columnAutoresizingStyle=NSTableViewUniformColumnAutoresizingStyle;
 self.tabList.backgroundColor=NSColor.clearColor; self.tabList.rowHeight=kArdiaRowPitch;
 self.tabList.selectionHighlightStyle=NSTableViewSelectionHighlightStyleNone;
 self.tabList.intercellSpacing=NSMakeSize(0,0);
 self.tabList.delegate=self; self.tabList.dataSource=self;
 self.tabList.allowsEmptySelection=YES; self.tabList.accessibilityLabel=@"Tabs";
 scroll.hasHorizontalScroller=NO;
 scroll.horizontalScrollElasticity=NSScrollElasticityNone;
 [self.tabList registerForDraggedTypes:@[@"slate.tab.drag", @"slate.tab.id", @"slate.group.id"]];
 [self.tabList setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
 self.tabList.menu=[[NSMenu alloc] init]; self.tabList.menu.delegate=self;
 scroll.documentView=self.tabList; [self.sidebar addSubview:scroll];
 self.sidebarAdd=[NSButton buttonWithTitle:@"New Tab" target:self action:@selector(newTab:)];
 NSImage* sidebarNewTabIcon = nil;
 if (@available(macOS 11.0, *)) {
  NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightMedium];
  sidebarNewTabIcon = [[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New tab"] imageWithSymbolConfiguration:cfg];
 }
 if (!sidebarNewTabIcon) {
  sidebarNewTabIcon = [NSImage imageNamed:@"TabIconTemplate"];
  sidebarNewTabIcon.size = NSMakeSize(12, 12);
 }
 self.sidebarAdd.image=sidebarNewTabIcon;
 self.sidebarAdd.imagePosition=NSImageLeading;
 self.sidebarAdd.bezelStyle=NSBezelStyleRegularSquare; self.sidebarAdd.bordered=NO;
 self.sidebarAdd.font=[NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
 self.sidebarAdd.contentTintColor=NSColor.secondaryLabelColor;
 self.sidebarAdd.alignment=NSTextAlignmentLeft;
 self.sidebarAdd.translatesAutoresizingMaskIntoConstraints=NO;
 self.sidebarAdd.refusesFirstResponder=YES;
 [self.sidebar addSubview:self.sidebarAdd];
 self.sidebarDrag=[[SlateDragRegion alloc] initWithFrame:NSZeroRect];
 self.sidebarDrag.translatesAutoresizingMaskIntoConstraints=NO;
 self.sidebarDrag.clipsToBounds=YES;
 [self.sidebar addSubview:self.sidebarDrag];
 // Space name pill in sidebar header (right of traffic lights)
 SlateSpacePillButton* spacePill=[[SlateSpacePillButton alloc] initWithFrame:NSZeroRect];
 spacePill.owner=self;
 self.sidebarSpacePill=spacePill;
 self.sidebarSpacePill.translatesAutoresizingMaskIntoConstraints=NO;
 [self.sidebarSpacePill setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.sidebarSpacePill setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
 self.sidebarSpacePill.target=self;
 self.sidebarSpacePill.action=@selector(sidebarSpacePillClicked:);
 self.sidebarSpacePill.toolTip=@"Switch between Spaces (⌃1–⌃9)";
 self.sidebarSpacePill.hidden=YES;
 [self.sidebarDrag addSubview:self.sidebarSpacePill];
 self.sidebarSpacePillLeading=[self.sidebarSpacePill.leadingAnchor constraintEqualToAnchor:self.sidebarDrag.leadingAnchor constant:78.0];
 [NSLayoutConstraint activateConstraints:@[
  self.sidebarSpacePillLeading,
  [self.sidebarSpacePill.trailingAnchor constraintLessThanOrEqualToAnchor:self.sidebarDrag.trailingAnchor constant:-8.0],
  [self.sidebarSpacePill.topAnchor constraintEqualToAnchor:self.sidebarDrag.topAnchor constant:12.0],
  [self.sidebarSpacePill.heightAnchor constraintEqualToConstant:24.0]
 ]];
 self.pinnedGrid=[[SlatePinnedGrid alloc] initWithFrame:NSZeroRect];
 self.pinnedGrid.translatesAutoresizingMaskIntoConstraints=NO;
 self.pinnedGrid.owner=self;
 [self.sidebar addSubview:self.pinnedGrid];
 NSLayoutConstraint* pinnedH=[self.pinnedGrid.heightAnchor constraintEqualToConstant:0];
 self.pinnedGrid.heightConstraint=pinnedH;
 self.sidebarFoot=[[SlateSidebarFoot alloc] initWithFrame:NSZeroRect];
 self.sidebarFoot.translatesAutoresizingMaskIntoConstraints=NO;
 self.sidebarFoot.owner=self;
 [self.sidebar addSubview:self.sidebarFoot];
 self.sidebarFootHeight=[self.sidebarFoot.heightAnchor constraintEqualToConstant:41.0];
 self.protectButton=[NSButton checkboxWithTitle:@"Keep loaded" target:self action:@selector(toggleProtection:)];
 self.protectButton.font=[NSFont systemFontOfSize:11];
 self.unloadButton=[self button:@"Unload" action:@selector(unloadTab:)];
 self.sidebarAddLeading=[self.sidebarAdd.leadingAnchor constraintEqualToAnchor:self.sidebar.leadingAnchor constant:18];
 NSLayoutConstraint* addCenter=[self.sidebarAdd.centerXAnchor constraintEqualToAnchor:self.sidebar.centerXAnchor];
 addCenter.priority=NSLayoutPriorityDefaultHigh;
 self.sidebarHeaderHeight=[self.sidebarDrag.heightAnchor constraintEqualToConstant:kSidebarHeaderHeight];
 self.tabListLeading=[scroll.leadingAnchor constraintEqualToAnchor:self.sidebar.leadingAnchor constant:10];
 self.tabListTrailing=[scroll.trailingAnchor constraintEqualToAnchor:self.sidebar.trailingAnchor constant:-10];
 self.tabListTrailing.priority=NSLayoutPriorityDefaultHigh;
 self.sidebarAddHeight=[self.sidebarAdd.heightAnchor constraintEqualToConstant:kRailBubble];
 self.sidebarAddWidth=[self.sidebarAdd.widthAnchor constraintEqualToConstant:kRailBubble];
 self.sidebarAddWidth.active=NO;
 self.sidebarAdd.hidden=YES;
 [NSLayoutConstraint activateConstraints:@[
  [self.sidebarDrag.leadingAnchor constraintEqualToAnchor:self.sidebar.leadingAnchor],
  [self.sidebarDrag.trailingAnchor constraintEqualToAnchor:self.sidebar.trailingAnchor],
  [self.sidebarDrag.topAnchor constraintEqualToAnchor:self.sidebar.topAnchor],
  self.sidebarHeaderHeight,
  [self.pinnedGrid.leadingAnchor constraintEqualToAnchor:self.sidebar.leadingAnchor],
  [self.pinnedGrid.trailingAnchor constraintEqualToAnchor:self.sidebar.trailingAnchor],
  [self.pinnedGrid.topAnchor constraintEqualToAnchor:self.sidebarDrag.bottomAnchor],
  pinnedH,
  self.tabListLeading,
  self.tabListTrailing,
  [scroll.topAnchor constraintEqualToAnchor:self.pinnedGrid.bottomAnchor constant:2],
  [scroll.bottomAnchor constraintEqualToAnchor:self.sidebarFoot.topAnchor constant:-4],
  [self.sidebarFoot.leadingAnchor constraintEqualToAnchor:self.sidebar.leadingAnchor],
  [self.sidebarFoot.trailingAnchor constraintEqualToAnchor:self.sidebar.trailingAnchor],
  [self.sidebarFoot.bottomAnchor constraintEqualToAnchor:self.sidebar.bottomAnchor],
  self.sidebarFootHeight
 ]];
 self.toolbar=[[SlateDragRegion alloc] initWithFrame:NSZeroRect];
 self.toolbar.translatesAutoresizingMaskIntoConstraints=NO;
 self.graniteView=[[SlateGraniteView alloc] initWithFrame:NSZeroRect];
 self.graniteView.translatesAutoresizingMaskIntoConstraints=NO;
 self.graniteView.wantsLayer=YES;
 [root addSubview:self.graniteView positioned:NSWindowBelow relativeTo:nil];
 [NSLayoutConstraint activateConstraints:@[
  [self.graniteView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
  [self.graniteView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
  [self.graniteView.topAnchor constraintEqualToAnchor:root.topAnchor],
  [self.graniteView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]
 ]];
 [root addSubview:self.titlebar];
 [self.stage addSubview:self.toolbar];
 self.plateFromTop=[self.chromePlate.topAnchor constraintEqualToAnchor:self.titlebar.bottomAnchor constant:kPlateInset];
 self.plateFromTop.active=YES;
 self.plateLeading=[self.chromePlate.leadingAnchor constraintEqualToAnchor:self.sidebar.trailingAnchor constant:kPlateInset];
 self.plateFromRootLeading=[self.chromePlate.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kPlateInset];
 self.plateTrailing=[self.chromePlate.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-kPlateInset];
 self.plateBottom=[self.chromePlate.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-kPlateInset];
 self.plateFromTraffic=[self.chromePlate.leadingAnchor constraintGreaterThanOrEqualToAnchor:root.leadingAnchor constant:0];
 self.plateLeading.priority=NSLayoutPriorityDefaultHigh;
 self.plateFromRootLeading.priority=NSLayoutPriorityDefaultHigh;
 self.plateFromTraffic.active=NO;
 const BOOL startCollapsedOverlay=(self.verticalTabs && self.tabsCollapsed);
 self.plateLeading.active=!startCollapsedOverlay;
 self.plateFromRootLeading.active=startCollapsedOverlay;
 [NSLayoutConstraint activateConstraints:@[
  self.plateFromTop,
  self.plateTrailing,
  self.plateBottom,
  [self.plateShadowView.leadingAnchor constraintEqualToAnchor:self.chromePlate.leadingAnchor],
  [self.plateShadowView.trailingAnchor constraintEqualToAnchor:self.chromePlate.trailingAnchor],
  [self.plateShadowView.topAnchor constraintEqualToAnchor:self.chromePlate.topAnchor],
  [self.plateShadowView.bottomAnchor constraintEqualToAnchor:self.chromePlate.bottomAnchor],
  [self.stage.leadingAnchor constraintEqualToAnchor:self.chromePlate.leadingAnchor],
  [self.stage.trailingAnchor constraintEqualToAnchor:self.chromePlate.trailingAnchor],
  [self.stage.topAnchor constraintEqualToAnchor:self.chromePlate.topAnchor],
  [self.stage.bottomAnchor constraintEqualToAnchor:self.chromePlate.bottomAnchor],
  [self.titlebar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
  [self.titlebar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
  [self.titlebar.topAnchor constraintEqualToAnchor:root.topAnchor],
  self.titlebarHeight,
  [self.toolbar.leadingAnchor constraintEqualToAnchor:self.stage.leadingAnchor],
  [self.toolbar.trailingAnchor constraintEqualToAnchor:self.stage.trailingAnchor],
  [self.toolbar.topAnchor constraintEqualToAnchor:self.stage.topAnchor],
  [self.toolbar.heightAnchor constraintEqualToConstant:kToolbarHeight]
 ]];
 self.toolbarGraniteView=[[SlateGraniteView alloc] initWithFrame:NSZeroRect];
 self.toolbarGraniteView.translatesAutoresizingMaskIntoConstraints=NO;
 self.toolbarGraniteView.wantsLayer=YES;
 [self.toolbar addSubview:self.toolbarGraniteView positioned:NSWindowBelow relativeTo:nil];
 [NSLayoutConstraint activateConstraints:@[
  [self.toolbarGraniteView.leadingAnchor constraintEqualToAnchor:self.toolbar.leadingAnchor],
  [self.toolbarGraniteView.trailingAnchor constraintEqualToAnchor:self.toolbar.trailingAnchor],
  [self.toolbarGraniteView.topAnchor constraintEqualToAnchor:self.toolbar.topAnchor],
  [self.toolbarGraniteView.bottomAnchor constraintEqualToAnchor:self.toolbar.bottomAnchor]
 ]];
 [self.toolbar addSubview:self.navCluster];
 [self.toolbar addSubview:self.chatPanelButton];
 [self.toolbar addSubview:self.downloadButton];
 [self.toolbar addSubview:self.shieldsButton];
 [self.toolbar addSubview:self.bookmarkButton];
 self.extensionsStack=[[NSStackView alloc] initWithFrame:NSZeroRect];
 self.extensionsStack.orientation=NSUserInterfaceLayoutOrientationHorizontal;
 self.extensionsStack.alignment=NSLayoutAttributeCenterY;
 self.extensionsStack.spacing=4;
 self.extensionsStack.translatesAutoresizingMaskIntoConstraints=NO;
 self.extensionButtons=[NSMutableDictionary dictionary];
 [self.toolbar addSubview:self.extensionsStack];
 [NSLayoutConstraint activateConstraints:@[
  [self.extensionsStack.trailingAnchor constraintEqualToAnchor:self.bookmarkButton.leadingAnchor constant:-6],
  [self.extensionsStack.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1],
  [self.extensionsStack.heightAnchor constraintEqualToConstant:24]
 ]];
 self.loadBar=[[NSView alloc] initWithFrame:NSZeroRect];
 self.loadBar.translatesAutoresizingMaskIntoConstraints=NO;
 self.loadBar.wantsLayer=YES;
 self.loadBar.hidden=YES;
 [self.toolbar addSubview:self.loadBar];
 self.loadBarWidth=[self.loadBar.widthAnchor constraintEqualToConstant:0];
 self.navLeadingTitle=[self.navCluster.leadingAnchor constraintEqualToAnchor:self.toolbar.leadingAnchor constant:16];
 self.navCenterTitle=[self.navCluster.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1];
 self.downloadTrailingTitle=[self.downloadButton.trailingAnchor constraintEqualToAnchor:self.chatPanelButton.leadingAnchor constant:-8];
 self.downloadCenterTitle=[self.downloadButton.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1];
 self.shieldsTrailingTitle=[self.shieldsButton.trailingAnchor constraintEqualToAnchor:self.downloadButton.leadingAnchor constant:-8];
 self.shieldsTrailingNoDownload=[self.shieldsButton.trailingAnchor constraintEqualToAnchor:self.chatPanelButton.leadingAnchor constant:-8];
 self.shieldsCenterTitle=[self.shieldsButton.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1];
 [NSLayoutConstraint activateConstraints:@[
  self.navLeadingTitle, self.navCenterTitle,
  [self.chatPanelButton.trailingAnchor constraintEqualToAnchor:self.toolbar.trailingAnchor constant:-14],
  [self.chatPanelButton.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1],
  self.downloadTrailingTitle, self.downloadCenterTitle,
  self.shieldsTrailingTitle, self.shieldsCenterTitle,
  [self.bookmarkButton.trailingAnchor constraintEqualToAnchor:self.shieldsButton.leadingAnchor constant:-8],
  [self.bookmarkButton.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1],
  [self.loadBar.leadingAnchor constraintEqualToAnchor:self.toolbar.leadingAnchor],
  [self.loadBar.bottomAnchor constraintEqualToAnchor:self.toolbar.bottomAnchor],
  [self.loadBar.heightAnchor constraintEqualToConstant:2],
  self.loadBarWidth
 ]];
  self.bookmarksBar=[[NSView alloc] initWithFrame:NSZeroRect];
  self.bookmarksBar.translatesAutoresizingMaskIntoConstraints=NO;
  self.bookmarksBar.wantsLayer=YES;
  [self.stage addSubview:self.bookmarksBar];

  self.bookmarksScroll=[[NSScrollView alloc] initWithFrame:NSZeroRect];
  self.bookmarksScroll.translatesAutoresizingMaskIntoConstraints=NO;
  self.bookmarksScroll.drawsBackground=NO;
  self.bookmarksScroll.backgroundColor=NSColor.clearColor;
  self.bookmarksScroll.contentView.drawsBackground=NO;
  self.bookmarksScroll.hasHorizontalScroller=NO;
  self.bookmarksScroll.hasVerticalScroller=NO;
  self.bookmarksScroll.horizontalScrollElasticity=NSScrollElasticityAutomatic;
  [self.bookmarksBar addSubview:self.bookmarksScroll];

  self.bookmarksStack=[NSStackView stackViewWithViews:@[]];
  self.bookmarksStack.orientation=NSUserInterfaceLayoutOrientationHorizontal;
  self.bookmarksStack.spacing=4;
  self.bookmarksStack.alignment=NSLayoutAttributeCenterY;
  self.bookmarksStack.edgeInsets=NSEdgeInsetsMake(0, 10, 0, 10);
  self.bookmarksStack.translatesAutoresizingMaskIntoConstraints=NO;
  self.bookmarksStack.wantsLayer=YES;
  self.bookmarksStack.layer.backgroundColor=NSColor.clearColor.CGColor;
  self.bookmarksScroll.documentView=self.bookmarksStack;

  self.bookmarksBarHeight=[self.bookmarksBar.heightAnchor constraintEqualToConstant:self.showBookmarksBar ? kBookmarksBarHeight : 0];
  self.bookmarksBar.hidden=!self.showBookmarksBar;

  [NSLayoutConstraint activateConstraints:@[
   [self.bookmarksBar.leadingAnchor constraintEqualToAnchor:self.stage.leadingAnchor],
   [self.bookmarksBar.trailingAnchor constraintEqualToAnchor:self.stage.trailingAnchor],
   [self.bookmarksBar.topAnchor constraintEqualToAnchor:self.toolbar.bottomAnchor],
   self.bookmarksBarHeight,
   [self.bookmarksScroll.leadingAnchor constraintEqualToAnchor:self.bookmarksBar.leadingAnchor],
   [self.bookmarksScroll.trailingAnchor constraintEqualToAnchor:self.bookmarksBar.trailingAnchor],
   [self.bookmarksScroll.topAnchor constraintEqualToAnchor:self.bookmarksBar.topAnchor],
   [self.bookmarksScroll.bottomAnchor constraintEqualToAnchor:self.bookmarksBar.bottomAnchor],
   [self.bookmarksStack.leadingAnchor constraintEqualToAnchor:self.bookmarksScroll.contentView.leadingAnchor],
   [self.bookmarksStack.topAnchor constraintEqualToAnchor:self.bookmarksScroll.contentView.topAnchor],
   [self.bookmarksStack.heightAnchor constraintEqualToAnchor:self.bookmarksBar.heightAnchor]
  ]];

 if(self.content.superview!=self.stage) [self.stage addSubview:self.content];
 [NSLayoutConstraint activateConstraints:@[
  [self.content.topAnchor constraintEqualToAnchor:self.bookmarksBar.bottomAnchor],
  [self.content.leadingAnchor constraintEqualToAnchor:self.stage.leadingAnchor],
  [self.content.trailingAnchor constraintEqualToAnchor:self.stage.trailingAnchor],
  [self.content.bottomAnchor constraintEqualToAnchor:self.stage.bottomAnchor]
 ]];
 self.resizeHandle=[[SlateResizeHandle alloc] initWithFrame:NSZeroRect];
 ((SlateResizeHandle*)self.resizeHandle).owner=self;
 self.resizeHandle.translatesAutoresizingMaskIntoConstraints=NO;
 [root addSubview:self.resizeHandle];
 [NSLayoutConstraint activateConstraints:@[
  [self.resizeHandle.leadingAnchor constraintEqualToAnchor:self.sidebar.trailingAnchor constant:-4],
  [self.resizeHandle.widthAnchor constraintEqualToConstant:9],
  [self.resizeHandle.topAnchor constraintEqualToAnchor:self.sidebar.topAnchor],
  [self.resizeHandle.bottomAnchor constraintEqualToAnchor:self.sidebar.bottomAnchor]
 ]];
 self.placeholder=[[NSView alloc] initWithFrame:NSZeroRect];
 [self.content addSubview:self.placeholder];
 self.placeholder.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 NSTextField* empty=[self label:@"This tab is unloaded. Restore reloads its address." size:13 color:NSColor.secondaryLabelColor];
 empty.translatesAutoresizingMaskIntoConstraints=NO; [self.placeholder addSubview:empty];
 NSButton* restore=[self button:@"Restore tab" action:@selector(restoreTab:)];
 restore.translatesAutoresizingMaskIntoConstraints=NO; [self.placeholder addSubview:restore];
 // Home view is lazily created via ensureHomeView when an about:blank tab is shown,
 // avoiding 40pt serif font + omnibox card allocation during cold URL launches.
 [self setupSplitViews];
 [self.toolbar addSubview:self.omnibox];
 [self.omnibox setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
 [self.omnibox setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
 self.omniboxLeading=[self.omnibox.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.navCluster.trailingAnchor constant:12];
 self.omniboxTrailing=[self.omnibox.trailingAnchor constraintLessThanOrEqualToAnchor:self.bookmarkButton.leadingAnchor constant:-12];
 // Keep omnibox sizing/centering priorities strictly below NSLayoutPriorityWindowSizeStayPut (500)
 // so hiding/unhiding the sidebar can never widen the browser window.
 NSLayoutConstraint* omniboxCenter=[self.omnibox.centerXAnchor constraintEqualToAnchor:self.toolbar.centerXAnchor];
 omniboxCenter.priority=495;
 NSLayoutConstraint* omniboxMaxW=[self.omnibox.widthAnchor constraintLessThanOrEqualToConstant:1100];
 NSLayoutConstraint* omniboxMinW=[self.omnibox.widthAnchor constraintGreaterThanOrEqualToConstant:620];
 omniboxMinW.priority=490;
 // Compute the capped preferred width without tying window width to the cap.
 self.omniboxPreferredWidth=[self.omnibox.widthAnchor constraintEqualToConstant:MIN(1100,NSWidth(root.bounds)*0.64)];
 self.omniboxPreferredWidth.priority=480;
 [NSLayoutConstraint activateConstraints:@[
  [empty.centerXAnchor constraintEqualToAnchor:self.placeholder.centerXAnchor],
  [empty.centerYAnchor constraintEqualToAnchor:self.placeholder.centerYAnchor constant:-18],
  [restore.centerXAnchor constraintEqualToAnchor:self.placeholder.centerXAnchor],
  [restore.topAnchor constraintEqualToAnchor:empty.bottomAnchor constant:12],
  self.omniboxLeading, self.omniboxTrailing,
  omniboxCenter, omniboxMaxW, omniboxMinW, self.omniboxPreferredWidth,
  [self.omnibox.centerYAnchor constraintEqualToAnchor:self.toolbar.centerYAnchor constant:1],
  [self.omnibox.heightAnchor constraintEqualToConstant:kOmniboxHeight],
  [self.omnibox.widthAnchor constraintGreaterThanOrEqualToConstant:180],
  self.securityButtonLeading=[self.securityButton.leadingAnchor constraintEqualToAnchor:self.omnibox.leadingAnchor constant:0],
  self.securityButtonWidth=[self.securityButton.widthAnchor constraintEqualToConstant:0],
  [self.securityButton.centerYAnchor constraintEqualToAnchor:self.omnibox.centerYAnchor],
  [self.securityButton.heightAnchor constraintEqualToConstant:18],
  self.stealthBadgeLeading=[self.stealthBadge.leadingAnchor constraintEqualToAnchor:self.securityButton.trailingAnchor constant:2],
  self.stealthBadgeWidth=[self.stealthBadge.widthAnchor constraintEqualToConstant:0],
  [self.stealthBadge.centerYAnchor constraintEqualToAnchor:self.omnibox.centerYAnchor],
  [self.stealthBadge.heightAnchor constraintEqualToConstant:20],
  self.addressLeading=[self.address.leadingAnchor constraintEqualToAnchor:self.stealthBadge.trailingAnchor constant:6],
  self.pipButtonTrailing=[self.pipButton.trailingAnchor constraintEqualToAnchor:self.omnibox.trailingAnchor constant:-6],
  self.pipButtonWidth=[self.pipButton.widthAnchor constraintEqualToConstant:0],
  [self.pipButton.centerYAnchor constraintEqualToAnchor:self.omnibox.centerYAnchor],
  [self.pipButton.heightAnchor constraintEqualToConstant:22],
  self.autofillButtonTrailing=[self.autofillButton.trailingAnchor constraintEqualToAnchor:self.pipButton.leadingAnchor constant:-2],
  self.autofillButtonWidth=[self.autofillButton.widthAnchor constraintEqualToConstant:0],
  [self.autofillButton.centerYAnchor constraintEqualToAnchor:self.omnibox.centerYAnchor],
  [self.autofillButton.heightAnchor constraintEqualToConstant:18],
  self.addressTrailing=[self.address.trailingAnchor constraintEqualToAnchor:self.autofillButton.leadingAnchor constant:-4],
  [self.address.centerYAnchor constraintEqualToAnchor:self.omnibox.centerYAnchor]
 ]];
 // Suggest panel is lazily allocated on first omnibox query (zero second NSWindow at cold launch).
 __weak SlateDelegate* summonOwner=self;
 self.summonMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent*(NSEvent* event) {
  if(summonOwner.summoning && summonOwner.summonCycling && !(event.modifierFlags & NSEventModifierFlagCommand)) {
   summonOwner.summonCycling=NO; [summonOwner submitOmniboxCard:summonOwner.omniboxOverlay.card];
  }
  return event;
 }];
 self.status=[self label:@"" size:11 color:NSColor.tertiaryLabelColor];
 self.status.translatesAutoresizingMaskIntoConstraints=NO; self.status.hidden=YES;
 [root addSubview:self.status];
 self.trafficCluster=[[SlateTrafficCluster alloc] initWithFrame:NSZeroRect];
 ((SlateTrafficCluster*)self.trafficCluster).owner=self;
 self.trafficCluster.translatesAutoresizingMaskIntoConstraints=NO;
 self.trafficCluster.wantsLayer=YES;
 [root addSubview:self.trafficCluster];
 self.trafficCluster.hidden=YES;
 // AppKit-created toolbar controls are lazily allocated in layoutTrafficLights only
 // when fullscreen or collapsed-horizontal-strip actually needs them.
 self.trafficMode=-1;
 [NSLayoutConstraint activateConstraints:@[
  self.trafficLeading=[self.trafficCluster.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:14],
  self.trafficTop=[self.trafficCluster.topAnchor constraintEqualToAnchor:root.topAnchor constant:12],
  [self.trafficCluster.widthAnchor constraintEqualToConstant:68],
  [self.trafficCluster.heightAnchor constraintEqualToConstant:18]
 ]];
 [self applyPlateChrome];
 [self applyTabLayout:NO];
 [self updateSpaceBadge];
 [self updateZoomMenu];
 if(self.showBookmarksBar) [self rebuildBookmarksBar];
 if(self.window.isMiniaturized) [self.window deminiaturize:nil];
 // If the initial tab wasn't already started early (e.g. Split View or about:blank), activate now.
 if(workspace.visible_for(model.selected())) {
  const TabId focused=model.selected();
  const TabId other=workspace.left==focused ? workspace.right : workspace.left;
  workspace.select(focused);
  self.splitInstalling=YES;
  [self activateTab:other];
  [self activateTab:focused];
  self.splitInstalling=NO;
  SLATE_TRACE_MS("first_tab_activated");
 } else if(!initialNeedsWeb) {
  [self activateTab:model.selected()];
  SLATE_TRACE_MS("first_tab_activated");
 } else {
  [self presentWorkspacePages];
 }
 [self syncTabListColumnWidth];
 if([self sidebarLayoutWidth]>0 && self.tabList) [self.tabList reloadData];
 [self refresh];
 SLATE_TRACE_MS("chrome_built");
 fprintf(stderr,"SLATE_SHIELDS native_rules=%zu\n",slate::WebKitShields::Shared().CompiledRuleCount());
 __weak SlateDelegate* weakSelf=self;
 // Keep immediate visual hooks on tick 1; defer disk-backed managers (extensions, search,
 // downloads, memory monitor) past first paint so WebKit DECIDE_POLICY has zero contention.
 dispatch_async(dispatch_get_main_queue(), ^{
  SlateDelegate* s = weakSelf;
  if(!s || s.quitting) return;
  [s syncSidebarPeekMonitors];
  [s.sidebarFoot updateDoors];
  [s updateSidebarSpacePill];
 });
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(450LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
  SlateDelegate* s = weakSelf;
  if(!s || s.quitting) return;
  SlateExtensionsManager* extMgr = [SlateExtensionsManager sharedManager];
  extMgr.hostDelegate = s;
  [[NSNotificationCenter defaultCenter] addObserver:s selector:@selector(rebuildExtensionButtons) name:SlateExtensionsDidChangeNotification object:nil];
  [s rebuildExtensionButtons];
  if(!benchClean) {
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2000LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    if (!weakSelf || weakSelf.quitting) return;
    [extMgr startIfNeeded];
    [extMgr notifyWindowOpened];
   });
   [SlateSearchServices configureWithDirectory:DataDirectory()];
  }
  SlateSpace* initialSpace = [s.spacesManager currentSpace];
  if(initialSpace.downloads.length) {
   [SlateDownloadManager sharedManager].downloadsDirectory = initialSpace.downloads;
  }
  if(!benchClean) {
   WKWebsiteDataStore* warmStore = [s.spacesManager dataStoreForSpace:initialSpace];
   slate::WarmSpareWebView((__bridge void*)warmStore);
  }
 });
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1500LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
  if(!weakSelf || weakSelf.quitting) return;
  memoryMonitor=slate::monitor_memory([weakSelf](slate::MemorySample sample) { [weakSelf memoryChanged:sample]; });
 });
 if(benchClean && [NSProcessInfo.processInfo.environment[@"SLATE_BENCH_NEWWIN"] boolValue]) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(900LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
   if(!weakSelf || weakSelf.quitting) return;
   for(int k = 0; k < 5; ++k) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(k * 260LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
     if(!weakSelf || weakSelf.quitting) return;
     const CFTimeInterval nwStart = CACurrentMediaTime();
     [weakSelf openNewWindowWithUrl:@"about:blank"];
     [CATransaction flush];
     fprintf(stderr, "SLATE_PERF new_window_paint_ms=%.2f\n", (CACurrentMediaTime() - nwStart) * 1000.0);
    });
   }
  });
 }
 if(benchClean && [NSProcessInfo.processInfo.environment[@"SLATE_BENCH_SWITCH"] boolValue] && model.tabs().size() >= 2) {
  const TabId t1 = model.tabs()[0].id;
  const TabId t2 = model.tabs()[1].id;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(800LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
   if(!weakSelf || weakSelf.quitting) return;
   [weakSelf activateTab:t2];
   for(int k = 0; k < 5; ++k) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((500LL + k * 250LL) * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
     if(!weakSelf || weakSelf.quitting) return;
     [weakSelf activateTab:(k % 2 == 0) ? t1 : t2];
    });
   }
  });
 }
 if(self.earlyURLs.count) {
  NSArray<NSURL*>* early=[self.earlyURLs copy];
  [self.earlyURLs removeAllObjects];
  for(NSUInteger idx=0; idx<early.count; ++idx) {
   NSURL* u=early[idx];
   if(idx==0) {
    [self openExternalURL:u];
   } else {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((idx*0.15)*NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
     [weakSelf openExternalURL:u];
    });
   }
  }
 }
 fprintf(stderr,"SLATE_SESSION_RESTORED tabs=%zu loaded=%zu selected=%llu\n",
  model.tabs().size(),runtimes.size(),static_cast<unsigned long long>(model.selected()));
 if(loadError) {
  NSAlert* alert=[[NSAlert alloc] init]; alert.messageText=@"Session recovery"; alert.informativeText=loadError;
  [alert beginSheetModalForWindow:self.window completionHandler:nil];
 }

 // Horizontal trackpad swipe (two-finger scroll or three-finger swipe) across the sidebar
 // (or horizontal tab bar) switches Spaces with live finger tracking and momentum absorption.
 self.spaceSwipeMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskScrollWheel | NSEventMaskSwipe) handler:^NSEvent*(NSEvent *event) {
  SlateDelegate* s = weakSelf;
  if(!s || s.quitting || !s.spacesManager || s.spacesManager.spaces.count < 2) return event;
  if(!s.window || !s.window.isVisible) return event;
  NSWindow* evWin = event.window;
  if(evWin && evWin != s.window) return event;
  const NSPoint winPt = evWin ? event.locationInWindow : [s.window mouseLocationOutsideOfEventStream];
  BOOL insideTarget = NO;
  if([s sidebarRevealed] && s.sidebar) {
   NSPoint pt = [s.sidebar convertPoint:winPt fromView:nil];
   insideTarget = NSPointInRect(pt, s.sidebar.bounds);
  } else if(!s.verticalTabs && [s stripRevealed] && s.titlebar) {
   NSPoint pt = [s.titlebar convertPoint:winPt fromView:nil];
   insideTarget = NSPointInRect(pt, s.titlebar.bounds);
  }
  if(event.type == NSEventTypeSwipe) {
   if(!insideTarget) return event;
   if(event.deltaX < 0) {
    NSInteger cur = [s.spacesManager indexOfSpace:s.spacesManager.currentSpaceId];
    if(cur != NSNotFound && cur + 1 < (NSInteger)s.spacesManager.spaces.count) {
     [s switchSpaceToId:s.spacesManager.spaces[cur + 1].identifier];
    }
    return nil;
   } else if(event.deltaX > 0) {
    [s switchPreviousSpace];
    return nil;
   }
   return event;
  }
  if(!insideTarget && s.spaceSwipeState != 2 && !s.spaceSwipeOwnMomentum) return event;
  return [s handleSidebarScrollEvent:event];
 }];
}
- (void)updateOmniboxPreferredWidth {
 const BOOL fullScreen=(self.window.styleMask & NSWindowStyleMaskFullScreen)!=0;
 const CGFloat inset=fullScreen ? 5.0 : kPlateInset;
 const CGFloat dockedSidebar=(self.verticalTabs && !self.tabsCollapsed) ? [self sidebarLayoutWidth] : 0;
 const CGFloat available=MAX(0,NSWidth(self.window.frame)-dockedSidebar-2*inset);
 self.omniboxPreferredWidth.constant=MIN(1100,MAX(180,available*0.64));
}
- (void)updateSidebarOverlayAppearance {
 NSView* root=self.window.contentView;
 if(!root || !self.sidebar || !self.chromePlate) return;
 const BOOL peekingOverlay=(self.verticalTabs && self.tabsCollapsed && (self.sidebarPeeking || self.sidebarHidingPeek));
 self.sidebar.wantsLayer=YES;
 const BOOL dark=[self isDarkAppearance];
 if(peekingOverlay) {
  [root addSubview:self.sidebar positioned:NSWindowAbove relativeTo:nil];
  if(self.resizeHandle && self.resizeHandle.superview==root) {
   [root addSubview:self.resizeHandle positioned:NSWindowAbove relativeTo:self.sidebar];
  }
  if(self.trafficCluster && self.trafficCluster.superview==root) {
   [root addSubview:self.trafficCluster positioned:NSWindowAbove relativeTo:self.sidebar];
  }
  NSColor* ground=self.window.backgroundColor ?: (dark ? ColorSRGB(0.11,0.11,0.12) : ColorSRGB(0.95,0.94,0.93));
  NSColor* ink=self.accentInk ?: NSColor.labelColor;
  self.sidebar.layer.backgroundColor=ground.CGColor;
  self.sidebar.layer.cornerRadius=12.0; // Ardia peek panel radius
  if(@available(macOS 11.0, *)) self.sidebar.layer.cornerCurve=kCACornerCurveContinuous;
  self.sidebar.layer.borderWidth=0.5;
  self.sidebar.layer.borderColor=[ink colorWithAlphaComponent:dark ? 0.14 : 0.10].CGColor;
  self.sidebar.layer.masksToBounds=NO;
  // Ardia shadow.peek: radius 20, offset [0, 6], opacity 0.50 dark / 0.22 light
  self.sidebar.layer.shadowColor=NSColor.blackColor.CGColor;
  self.sidebar.layer.shadowOpacity=dark ? 0.50f : 0.22f;
  self.sidebar.layer.shadowRadius=20.0;
  self.sidebar.layer.shadowOffset=CGSizeMake(0.0, -6.0);
 } else {
  [root addSubview:self.sidebar positioned:NSWindowBelow relativeTo:self.chromePlate];
  self.sidebar.layer.backgroundColor=NSColor.clearColor.CGColor;
  self.sidebar.layer.cornerRadius=0.0;
  self.sidebar.layer.borderWidth=0.0;
  self.sidebar.layer.borderColor=nil;
  self.sidebar.layer.masksToBounds=YES;
  self.sidebar.layer.shadowOpacity=0.0f;
 }
}
- (void)applyTabLayout:(BOOL)animate {
 [self updateOmniboxPreferredWidth];
 [self placeWindowChrome];
 const BOOL showStrip=[self stripRevealed];
 const BOOL collapsedOverlay=(self.verticalTabs && self.tabsCollapsed);
 const CGFloat width=[self sidebarLayoutWidth];
 const NSUInteger gen = ++self.chromeLayoutGen;
 const BOOL runAnim = animate && !ArdiaReduceMotion();
 self.chromeAnimating=runAnim;
 [CATransaction begin];
 [CATransaction setDisableActions:!runAnim];
 if(runAnim) {
  // Ardia DOCK_SLIDE (200ms 0.42,0,0.58,1) when showing; ARC_HIDE_MS (100ms easeOutCubic) when hiding
  [CATransaction setAnimationDuration:collapsedOverlay ? kArdiaDockHideDuration : kArdiaDockShowDuration];
  [CATransaction setAnimationTimingFunction:collapsedOverlay ? ArdiaCurveEnter() : ArdiaCurveDockSlide()];
 }
 self.sidebar.hidden=(width==0 && !self.sidebarHidingPeek);
 self.sidebar.alphaValue=1;
 self.sidebarWidth.constant=width;
 if(!collapsedOverlay) self.sidebarLeading.constant=0;
 self.titlebar.alphaValue=showStrip ? 1 : 0;
 self.titlebarHeight.constant=showStrip ? kTitlebarHeight : 0;
 self.tabCluster.hidden=!showStrip;
 self.tabCluster.alphaValue=showStrip ? 1 : 0;
 self.tabLeadingTitle.constant=showStrip ? 112 : 12;
 self.resizeHandle.hidden=(width==0 || collapsedOverlay);
 self.plateFromTraffic.active=NO;
 self.navLeadingTitle.constant=16;
 // The horizontal plate meets the tab strip without an exposed gap.
 // Its remaining edges keep the same inset as the vertical plate.
 const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
 const CGFloat fullscreenWebInset = 5.0;
 CGFloat inset = isFs ? fullscreenWebInset : kPlateInset;
 self.plateFromTop.constant = showStrip ? 0 : inset;
 if(collapsedOverlay) {
  self.plateLeading.active = NO;
  self.plateFromRootLeading.constant = inset;
  self.plateFromRootLeading.active = YES;
 } else {
  self.plateFromRootLeading.active = NO;
  self.plateLeading.constant = inset;
  self.plateLeading.active = YES;
 }
 const auto* activeTabForChat = model.find([self activeBrowserTab]);
 const BOOL fullPageChat = (activeTabForChat && activeTabForChat->url.rfind("slate://chat", 0) == 0);
 if(fullPageChat && !self.chatPanel) {
  [self ensureChatPanel];
 }
 const CGFloat chatGap = 8.0;
 const CGFloat contentW = NSWidth(self.window.contentView.bounds);
 const CGFloat maxChatW = MAX(320.0, floor(contentW * 0.45));
 const CGFloat effectiveChatW = MIN(MAX(self.chatPanelWidth, 320.0), MIN(620.0, maxChatW));
 if(!self.chatPanelAnimating) {
  self.plateTrailing.constant = (!fullPageChat && self.chatPanelOpen) ? -(inset + effectiveChatW + chatGap) : -inset;
 }
 self.plateBottom.constant = -inset;
 if(self.chatPanel) {
  self.chatPanel.fullPageMode = fullPageChat;
  if(fullPageChat) {
   self.chatPanelWidthConstraint.active = NO;
   self.chatPanelFullLeadingConstraint.active = YES;
  } else {
   self.chatPanelFullLeadingConstraint.active = NO;
   self.chatPanelWidthConstraint.constant = effectiveChatW;
   self.chatPanelWidthConstraint.active = YES;
  }
  if(!self.chatPanelAnimating) {
   self.chatPanelTrailingConstraint.constant = (fullPageChat || self.chatPanelOpen) ? -inset : (effectiveChatW + inset + 12.0);
   self.chatPanel.hidden = !(fullPageChat || self.chatPanelOpen);
   if(fullPageChat) self.chatPanel.alphaValue = 1.0;
  }
  self.chatPanel.plateCornerRadius = isFs ? 8.0 : kPlateRadius;
  [self.chatPanel updateChromeAppearance];
  [self.chatPanel setNeedsLayout:YES];
 }
 if(showStrip) {
  self.addWidth.constant=26;
  self.addButton.alphaValue=0.72;
  [self rebuildTabStrip];
 } else {
  self.tabStripWidth.constant=0;
  self.addWidth.constant=0;
  self.addButton.alphaValue=0;
 }
 [self applyPlateChrome];
 [self updateSidebarOverlayAppearance];
 const BOOL hideToolbarDownload = (self.verticalTabs && !collapsedOverlay && width > 0);
 self.downloadButton.hidden = hideToolbarDownload;
 if(hideToolbarDownload) {
  self.downloadTrailingTitle.active = NO;
  self.downloadCenterTitle.active = NO;
  self.shieldsTrailingTitle.active = NO;
  self.shieldsTrailingNoDownload.active = YES;
 } else {
  self.shieldsTrailingNoDownload.active = NO;
  self.downloadTrailingTitle.active = YES;
  self.downloadCenterTitle.active = YES;
  self.shieldsTrailingTitle.active = YES;
 }
 self.spaceBadgeButton.hidden=!showStrip;
 if(showStrip) [self updateSpaceBadge];
 [self layoutTrafficLights];
 [self.window.contentView layoutSubtreeIfNeeded];
 [self.content layoutSubtreeIfNeeded];
 if(self.homePlateGradientLayer && !self.homePlateGradientLayer.hidden) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.homePlateGradientLayer.frame = self.stage.bounds;
  [CATransaction commit];
 }
 if(self.chromeGradientLayer && !self.chromeGradientLayer.hidden) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.chromeGradientLayer.frame = self.window.contentView.bounds;
  [CATransaction commit];
 }
 if(self.homeView && !self.homeView.hidden && self.homeBoard) {
  NSSize clip = self.homeView.bounds.size;
  if(clip.width > 8) {
   NSRect frame = self.homeBoard.frame;
   frame.origin = NSZeroPoint;
   frame.size.width = clip.width;
   frame.size.height = MAX(clip.height, NSHeight(frame));
   self.homeBoard.frame = frame;
   [self.homeBoard setNeedsLayout:YES];
   [self.homeBoard layoutSubtreeIfNeeded];
   [self.homeBoard setNeedsDisplay:YES];
  }
 }
 [self syncTabListColumnWidth];
 if(width>0 && self.tabList) [self.tabList reloadData];
 if(animate) {
  __weak SlateDelegate* weakLayoutSelf = self;
  [CATransaction setCompletionBlock:^{
   SlateDelegate* s = weakLayoutSelf;
   if(!s || s.quitting || s.chromeLayoutGen != gen) return;
   s.chromeAnimating = NO;
   [s.window.contentView layoutSubtreeIfNeeded];
   [s.content layoutSubtreeIfNeeded];
   if(s.homePlateGradientLayer && !s.homePlateGradientLayer.hidden) {
    s.homePlateGradientLayer.frame = s.stage.bounds;
   }
   if(s.homeView && !s.homeView.hidden && s.homeBoard) {
    NSSize clip = s.homeView.bounds.size;
    if(clip.width > 8) {
     NSRect frame = s.homeBoard.frame;
     frame.origin = NSZeroPoint;
     frame.size.width = clip.width;
     frame.size.height = MAX(clip.height, NSHeight(frame));
     s.homeBoard.frame = frame;
     [s.homeBoard setNeedsLayout:YES];
     [s.homeBoard layoutSubtreeIfNeeded];
     [s.homeBoard setNeedsDisplay:YES];
    }
   }
   [s syncPageGeometry];
  }];
 } else {
  self.chromeAnimating = NO;
  [self syncPageGeometry];
 }
 [self notifyBrowserGeometry];
 [CATransaction commit];
}
- (void)toggleVerticalTabs:(id)sender {
 if(self.quitting) return;
 self.verticalTabs=!self.verticalTabs;
 self.tabsCollapsed=NO;
 [self persistUiPrefs];
 self.verticalMenuItem.state=self.verticalTabs ? NSControlStateValueOn : NSControlStateValueOff;
 fprintf(stderr,"SLATE_TAB_LAYOUT vertical=%d collapsed=%d\n",self.verticalTabs?1:0,self.tabsCollapsed?1:0);
 [self applyTabLayout:NO];
 [self syncSidebarPeekMonitors];
}
- (void)toggleTabsReveal:(id)sender {
 if(self.quitting) return;
 // By default, the vertical icon rail stays pinned visible instead of hiding;
 // users can opt in to hiding icon mode in Settings -> Tabs.
 if(self.verticalTabs && !self.tabsCollapsed && [self sidebarIconRail] && !self.allowHideIconSidebar) {
  return;
 }
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(revealSidebarPeek) object:nil];
 [self.peekDismissTimer invalidate]; self.peekDismissTimer=nil;
 self.peekAnimGen += 1;
 self.foldTicket += 1;
 // Ardia dockMove: if already peeking, pin cleanly in place ("jump" with zero re-slide)
 if(self.verticalTabs && self.tabsCollapsed && self.sidebarPeeking) {
  self.sidebarPeeking=NO;
  self.sidebarHidingPeek=NO;
  self.sidebarEdgeArmed=YES;
  self.sidebarLeading.constant=0;
  self.tabsCollapsed=NO;
  [self persistUiPrefs];
  [self syncSidebarPeekMonitors];
  fprintf(stderr,"SLATE_TAB_LAYOUT vertical=%d collapsed=%d\n",self.verticalTabs?1:0,self.tabsCollapsed?1:0);
  [self applyTabLayout:NO];
  [self syncTrafficLightsAnimated:0.12 timing:ArdiaCurveEnter()];
  return;
 }
 self.sidebarPeeking=NO;
 self.sidebarHidingPeek=NO;
 self.sidebarLeading.constant=0;
 const BOOL foldingAway = (self.verticalTabs && !self.tabsCollapsed);
 self.tabsCollapsed=!self.tabsCollapsed;
 // Ardia EDGE_DISARMED on hide so hovering near edge requires fresh entry
 if(self.tabsCollapsed) self.sidebarEdgeArmed=NO;
 [self persistUiPrefs];
 [self syncSidebarPeekMonitors];
 fprintf(stderr,"SLATE_TAB_LAYOUT vertical=%d collapsed=%d\n",self.verticalTabs?1:0,self.tabsCollapsed?1:0);
 if(foldingAway) {
  // Ardia ARC_HIDE_MS (100ms, easeOutCubic) — wait briefly for WebKit presentation to avoid edge flash
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end() && it->second.engine) {
   const NSUInteger ticket=self.foldTicket;
   __weak SlateDelegate* weakSelf=self;
   it->second.engine->wait_for_presentation(0.08, [weakSelf, ticket]() {
    SlateDelegate* strongSelf=weakSelf;
    if(!strongSelf || strongSelf.quitting || strongSelf.foldTicket!=ticket) return;
    if(ArdiaReduceMotion()) { [strongSelf applyTabLayout:NO]; return; }
    [strongSelf syncTrafficLightsAnimated:kArdiaDockHideDuration timing:ArdiaCurveEnter()];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
     ctx.duration=kArdiaDockHideDuration;
     ctx.allowsImplicitAnimation=YES;
     ctx.timingFunction=ArdiaCurveEnter();
     [strongSelf applyTabLayout:YES];
    } completionHandler:nil];
   });
   return;
  }
 }
 if(self.verticalTabs && !ArdiaReduceMotion()) {
  const NSTimeInterval dur = self.tabsCollapsed ? kArdiaDockHideDuration : kArdiaDockShowDuration;
  CAMediaTimingFunction* timing = self.tabsCollapsed ? ArdiaCurveEnter() : ArdiaCurveDockSlide();
  [self syncTrafficLightsAnimated:dur timing:timing];
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
   ctx.duration=dur;
   ctx.allowsImplicitAnimation=YES;
   ctx.timingFunction=timing;
   [self applyTabLayout:YES];
  } completionHandler:nil];
 } else {
  [self applyTabLayout:NO];
 }
}
- (void)togglePages120Hz:(id)sender {
 if(self.quitting) return;
 self.pages120Hz=!self.pages120Hz;
 [SlateFrameRate setFast:self.pages120Hz];
 for(auto& [identifier, item] : runtimes) {
  if(item.engine) item.engine->set_high_refresh_rate(self.pages120Hz);
 }
 self.pages120HzMenuItem.state=self.pages120Hz ? NSControlStateValueOn : NSControlStateValueOff;
 [self persistUiPrefs];
 fprintf(stderr,"SLATE_FRAMERATE fast=%d\n", self.pages120Hz ? 1 : 0);
}
- (void)syncSidebarPeekMonitors {
 const BOOL needed = (self.verticalTabs && self.tabsCollapsed && !self.quitting);
 // Only keep the global mouse-move monitor installed while Slate is active (or sidebar is peeking)
 // so moving the pointer in other apps never wakes Slate or blocks macOS App Nap.
 const BOOL needGlobal = needed && (NSApp.isActive || self.sidebarPeeking);
 if(!needGlobal && self.mouseMovedMonitor) {
  [NSEvent removeMonitor:self.mouseMovedMonitor];
  self.mouseMovedMonitor=nil;
 }
 if(!needed) {
  if(self.localMouseMovedMonitor) { [NSEvent removeMonitor:self.localMouseMovedMonitor]; self.localMouseMovedMonitor=nil; }
  return;
 }
 __weak SlateDelegate* weakSelf=self;
 if(needGlobal && !self.mouseMovedMonitor) {
  self.mouseMovedMonitor=[NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskMouseMoved handler:^(NSEvent *event) {
   [weakSelf checkSidebarPeek];
  }];
 }
 if(!self.localMouseMovedMonitor) {
  self.localMouseMovedMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved handler:^NSEvent*(NSEvent *event) {
   [weakSelf checkSidebarPeek];
   return event;
  }];
 }
}
- (void)checkSidebarPeek {
 if(!self.verticalTabs || !self.tabsCollapsed || self.quitting) return;
 if(!self.window || !self.window.isVisible || self.window.isMiniaturized) return;
 if(!NSApp.isActive && !self.sidebarPeeking) return;
 NSPoint loc = [NSEvent mouseLocation];
 NSRect windowRect = self.window.frame;
 CGFloat relX = loc.x - NSMinX(windowRect);
 CGFloat relY = loc.y - NSMinY(windowRect);
 const CGFloat topBarSafetyZone = 48.0;
 const CGFloat edge = 3.0; // Ardia PEEK_EDGE_STRIP = 3
 const CGFloat overshoot = 40.0; // Ardia PEEK_HOLD_SLACK = 40
 const BOOL inWindow = (relX >= 0 && relX <= NSWidth(windowRect) && relY >= 0 && relY <= NSHeight(windowRect));
 if(inWindow) {
  self.pointerWasInWindow = YES;
 } else if(relX < -(overshoot + 8.0) || relX > NSWidth(windowRect) + 8.0 || relY < -8.0 || relY > NSHeight(windowRect) + 8.0) {
  self.pointerWasInWindow = NO;
 }
 const BOOL inTopBar = (relY >= NSHeight(windowRect) - topBarSafetyZone);
 const BOOL atEdge = (relX >= 0 && relX <= edge);
 const BOOL overshotEdge = self.pointerWasInWindow && (relX >= -overshoot && relX < 0);
 const BOOL nearLeftEdge = !inTopBar && (atEdge || overshotEdge) && (relY >= 0 && relY < NSHeight(windowRect) - topBarSafetyZone);
 if(!nearLeftEdge && !self.sidebarPeeking) {
  self.sidebarEdgeArmed = YES; // Ardia edgeSeen: re-arm once pointer leaves edge strip
 }
 if(self.sidebarPeeking) {
  CGFloat peekWidth = ClampSidebarWidth(self.sidebarUserWidth, NSWidth(windowRect));
  // Ardia peekHoldWidth = peekLeft + sidebarWidth + PEEK_HOLD_SLACK (40)
  BOOL insideSidebar = (relX >= -overshoot && relX <= peekWidth + 40.0) && (relY >= -16.0 && relY <= NSHeight(windowRect) + 16.0);
  BOOL keepOpen = insideSidebar || (self.window.attachedSheet != nil) || ([NSEvent pressedMouseButtons] != 0);
  if(keepOpen) {
   [self.peekDismissTimer invalidate];
   self.peekDismissTimer = nil;
  } else {
   if(!self.peekDismissTimer) {
    self.peekDismissTimer = [NSTimer scheduledTimerWithTimeInterval:kArdiaPeekCloseDelay
     target:self selector:@selector(hideSidebarPeek) userInfo:nil repeats:NO];
   }
  }
 } else {
  if(nearLeftEdge && self.sidebarEdgeArmed && NSApp.isActive) {
   [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(revealSidebarPeek) object:nil];
   [self revealSidebarPeek];
  } else {
   [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(revealSidebarPeek) object:nil];
  }
 }
}
- (void)revealSidebarPeek {
 if(!self.verticalTabs || !self.tabsCollapsed || self.quitting) return;
 [self.peekDismissTimer invalidate];
 self.peekDismissTimer = nil;
 self.peekAnimGen += 1;
 const BOOL alreadyVisible = (self.sidebarPeeking || self.sidebarHidingPeek);
 self.sidebarHidingPeek = NO;
 self.sidebarPeeking = YES;
 CGFloat peekWidth = [self sidebarLayoutWidth];
 if(!alreadyVisible) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.sidebar.hidden = NO;
  self.sidebarWidth.constant = peekWidth;
  self.sidebarLeading.constant = -(peekWidth + 12.0); // Ardia peekIn starts -12px past edge
  [self updateSidebarOverlayAppearance];
  [self.window.contentView layoutSubtreeIfNeeded];
  [self syncTabListColumnWidth];
  if(self.tabList) [self.tabList reloadData];
  [CATransaction commit];
 }
 if(ArdiaReduceMotion()) {
  self.sidebarLeading.constant = 6.0;
  [self syncTrafficLightsAnimated:0.0 timing:nil];
  [self layoutTrafficLights];
  [self.window.contentView layoutSubtreeIfNeeded];
  return;
 }
 // Slide native traffic lights in lockstep with peeking sidebar and sync header clearance before animating.
 [self syncTrafficLightsAnimated:kArdiaPeekInDuration timing:ArdiaCurveEnter()];
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 [self layoutTrafficLights];
 [self.window.contentView layoutSubtreeIfNeeded];
 [CATransaction commit];
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
  context.duration = kArdiaPeekInDuration;
  context.allowsImplicitAnimation = YES;
  context.timingFunction = ArdiaCurveEnter();
  self.sidebarLeading.animator.constant = 6.0;
  [self.window.contentView layoutSubtreeIfNeeded];
 } completionHandler:nil];
}
- (void)hideSidebarPeek {
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(revealSidebarPeek) object:nil];
 [self.peekDismissTimer invalidate];
 self.peekDismissTimer = nil;
 if(!self.sidebarPeeking && !self.sidebarHidingPeek) return;
 self.sidebarPeeking = NO;
 self.sidebarHidingPeek = YES;
 self.sidebarEdgeArmed = NO;
 self.peekAnimGen += 1;
 const NSUInteger gen = self.peekAnimGen;
 CGFloat peekWidth = MAX(self.sidebarWidth.constant, ClampSidebarWidth(self.sidebarUserWidth, NSWidth(self.window.frame)));
 __weak SlateDelegate* weakSelf = self;
 auto finishHide = ^{
  SlateDelegate* strongSelf = weakSelf;
  if(!strongSelf || strongSelf.peekAnimGen != gen || strongSelf.sidebarPeeking) return;
  strongSelf.sidebarHidingPeek = NO;
  strongSelf.sidebar.hidden = YES;
  strongSelf.sidebarWidth.constant = 0;
  strongSelf.sidebarLeading.constant = 0;
  [strongSelf updateSidebarOverlayAppearance];
  [strongSelf layoutTrafficLights];
 };
 if(ArdiaReduceMotion()) { finishHide(); return; }
 // Ardia ARC_PEEK_OUT_MS (150ms, easeInOutCubic) — slide native traffic lights back off left edge
 [self syncTrafficLightsAnimated:kArdiaPeekOutDuration timing:ArdiaCurveInOutCubic()];
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
  context.duration = kArdiaPeekOutDuration;
  context.allowsImplicitAnimation = YES;
  context.timingFunction = ArdiaCurveInOutCubic();
  self.sidebarLeading.animator.constant = -(peekWidth + 12.0);
  [self.window.contentView layoutSubtreeIfNeeded];
 } completionHandler:finishHide];
}
- (void)placeWindowChrome {
 const BOOL revealed=![self tabsCollapsed];
 self.sidebarNavButton.toolTip=revealed ? @"Hide tabs" : @"Show tabs";
 NSColor* ink=self.barInk ?: NSColor.labelColor;
 self.sidebarNavButton.layer.backgroundColor=revealed ? [ink colorWithAlphaComponent:0.12].CGColor : NSColor.clearColor.CGColor;
 if(self.hideTabsMenuItem)
  self.hideTabsMenuItem.title=revealed ? @"Hide Tabs" : @"Show Tabs";
}
- (void)applyPlateChrome {
 const auto* tab=model.find(model.selected());
 const BOOL isIncog=tab && tab->incognito;
 // Apply app-wide appearance first so Settings, panels, and System mode match immediately.
 NSAppearance* appAppearance = (self.themeMode==1)
  ? [NSAppearance appearanceNamed:NSAppearanceNameAqua]
  : ((self.themeMode==2) ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : nil);
 if(NSApp.appearance != appAppearance) {
  NSApp.appearance = appAppearance;
 }
 const BOOL systemDark=[[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]]
  isEqualToString:NSAppearanceNameDarkAqua];
 const BOOL isDark=isIncog ? YES : ((self.themeMode==1) ? NO : ((self.themeMode==2) ? YES : systemDark));
 NSAppearance* targetAppearance = isIncog
  ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
  : appAppearance;
 if(self.window.appearance!=targetAppearance) {
  self.window.appearance=targetAppearance;
 }
 NSString* effAccentId = [self effectiveAccentId];
 NSString* effAccentHex = [self effectiveAccentHex];
 NSString* effAccentHex2 = [self effectiveAccentHex2];
 NSColor* fill=isIncog ? ColorSRGB(0.115,0.100,0.175) : ChromeAccent(effAccentId, effAccentHex, isDark);
 NSColor* plate=isIncog ? ColorSRGB(0.088,0.078,0.138) : (isDark ? ColorSRGB(0.11,0.11,0.12) : ColorSRGB(0.97,0.96,0.95));
 NSColor* bar=plate;
 const BOOL home=tab && tab->url=="about:blank";
 auto it=runtimes.find(model.selected());
 NSColor* fillSrgb=[fill colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: fill;
 CGFloat fh=0, fs=0, fb=0, fa=1;
 [fillSrgb getHue:&fh saturation:&fs brightness:&fb alpha:&fa];
 const BOOL pureExtreme = !isIncog && ((fb <= 0.04 && fs <= 0.12) || (fb >= 0.96 && fs <= 0.08));
 if(isIncog) {
  // Always keep the unmistakable Private Indigo toolbar in Incognito so pages can't disguise it.
  bar = ColorSRGB(0.095,0.084,0.148);
  self.barInk = [NSColor colorWithCalibratedRed:0.95 green:0.93 blue:1.0 alpha:0.96];
  self.barMuted = [NSColor colorWithCalibratedRed:0.84 green:0.80 blue:0.96 alpha:0.68];
 } else if(!home && it!=runtimes.end() && !it->second.theme_hex.empty()) {
  NSColor* site=ColorFromHex(Text(it->second.theme_hex));
  if(site) bar=site;
  self.barInk=InkOn(bar);
  self.barMuted=MutedInkOn(bar);
 } else {
  bar=pureExtreme ? fill : ([fill blendedColorWithFraction:isDark?0.35:0.20 ofColor:plate] ?: fill);
  self.barInk=InkOn(bar);
  self.barMuted=MutedInkOn(bar);
 }
 if(home) {
  // Clean, solid canvas for the home screen (no vertical gradient); the Aurora renders softly on top.
  bar = isIncog ? ColorSRGB(0.072,0.064,0.112) : (pureExtreme ? fill : (isDark ? ColorSRGB(0.075,0.077,0.088) : ColorSRGB(0.980,0.980,0.976)));
  self.barInk=InkOn(bar);
  self.barMuted=MutedInkOn(bar);
 }
 const BOOL showStrip=[self stripRevealed];
 self.accentInk = ColorIsDark(fill) ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.95] : [NSColor colorWithCalibratedWhite:0.11 alpha:0.92];
 self.accentMuted = ColorIsDark(fill) ? [NSColor colorWithCalibratedWhite:0.96 alpha:0.60] : [NSColor colorWithCalibratedWhite:0.11 alpha:0.58];
 const BOOL barChanged=!ColorsEqual(self.barColor, bar);
 static NSString* lastHex2 = @"";
 const BOOL hex2Changed = ![effAccentHex2 isEqualToString:lastHex2];
 lastHex2 = [effAccentHex2 copy];
 static BOOL lastHome = NO;
 const BOOL homeChanged = (home != lastHome);
 lastHome = home;
 static BOOL lastIncog = NO;
 const BOOL incogChanged = (isIncog != lastIncog);
 lastIncog = isIncog;
 static BOOL lastStrip = NO;
 const BOOL stripChanged = (showStrip != lastStrip);
 lastStrip = showStrip;
 const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
 static BOOL lastFs = NO;
 const BOOL fsChanged = (isFs != lastFs);
 lastFs = isFs;
 static BOOL lastDark = NO;
 const BOOL darkChanged = (isDark != lastDark);
 lastDark = isDark;
 NSView* rootCheck = self.window.contentView;
 const BOOL wantsGradient = (!home && effAccentHex2.length > 0 && ![effAccentHex2 isEqualToString:effAccentHex]);
 const BOOL rootLayerDrifted = wantsGradient
  ? (!self.chromeGradientLayer || self.chromeGradientLayer.hidden || self.chromeGradientLayer.superlayer != rootCheck.layer || rootCheck.layer.sublayers.firstObject != self.chromeGradientLayer)
  : (!rootCheck.layer.backgroundColor || !CGColorEqualToColor(rootCheck.layer.backgroundColor, fill.CGColor));
 const BOOL fillChanged=!self.window.backgroundColor || !ColorsEqual(self.window.backgroundColor, fill) || hex2Changed || homeChanged || incogChanged || stripChanged || fsChanged || darkChanged || rootLayerDrifted;
 self.barColor=bar;
 if(self.graniteIntensity<=0.005 || home) {
  self.graniteView.hidden=YES;
  self.toolbarGraniteView.hidden=YES;
 } else {
  self.graniteView.hidden=NO;
  self.graniteView.alphaValue=MIN(1.0, self.graniteIntensity*0.45);
  self.toolbarGraniteView.hidden=NO;
  self.toolbarGraniteView.alphaValue=MIN(1.0, self.graniteIntensity*0.35);
 }
 if(barChanged || fillChanged) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  NSView* root=self.window.contentView;
  root.wantsLayer=YES;
  if(home) {
   // Keep the accent on the outer shell and a clean, flat canvas inside the plate (Aurora renders on top).
   [CATransaction begin];
   [CATransaction setDisableActions:YES];
   self.chromeGradientLayer.hidden = YES;
   if(self.homePlateGradientLayer) self.homePlateGradientLayer.hidden = YES;
   [CATransaction commit];
   root.layer.backgroundColor = fill.CGColor;
   self.window.backgroundColor = fill;

   // The titlebar remains part of the colored shell; the toolbar sits seamlessly on the flat home canvas.
   const BOOL peekingOverlay = (self.verticalTabs && self.tabsCollapsed && (self.sidebarPeeking || self.sidebarHidingPeek));
   self.sidebar.layer.backgroundColor = peekingOverlay ? fill.CGColor : NSColor.clearColor.CGColor;
   self.titlebar.wantsLayer = YES;
   self.titlebar.layer.backgroundColor = fill.CGColor;
   self.toolbar.wantsLayer = YES;
   self.toolbar.layer.backgroundColor = NSColor.clearColor.CGColor;
   self.toolbar.layer.cornerRadius = 0;
   self.toolbar.layer.masksToBounds = NO;
   if(self.plateShadowView) {
    self.plateShadowView.hidden = YES;
    self.plateShadowView.layer.shadowOpacity = 0;
   }
   if(!self.chromePlate.layer) self.chromePlate.wantsLayer = YES;
   self.chromePlate.layer.masksToBounds = NO;
   self.chromePlate.layer.shadowOpacity = 0;
   const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
   const CGFloat fsRadius = 8.0;
   if(!self.stage.layer) self.stage.wantsLayer = YES;
   if(@available(macOS 11.0, *)) {
    self.stage.layer.cornerCurve = kCACornerCurveContinuous;
   }
   self.stage.layer.cornerRadius = isFs ? fsRadius : kPlateRadius;
   self.stage.layer.masksToBounds = YES;
   self.stage.layer.backgroundColor = bar.CGColor;
   self.stage.layer.borderWidth = isIncog ? 1.0 : 0;
   self.stage.layer.borderColor = isIncog ? [ColorSRGB(0.55,0.45,0.95) colorWithAlphaComponent:0.45].CGColor : NSColor.clearColor.CGColor;
   self.content.layer.backgroundColor = NSColor.clearColor.CGColor;
   self.content.layer.cornerRadius = 0;
   self.content.layer.masksToBounds = NO;
   self.content.clipsToBounds = NO;
   if(self.homeView) {
    if([self.homeView isKindOfClass:NSScrollView.class]) {
     NSScrollView* homeScroll = (NSScrollView*)self.homeView;
     homeScroll.drawsBackground = YES;
     homeScroll.backgroundColor = bar;
    }
    self.homeView.wantsLayer = YES;
    self.homeView.layer.backgroundColor = bar.CGColor;
   }
   for(auto& [identifier, item] : runtimes) {
    if(item.host) {
     item.host.layer.cornerRadius = 0;
     item.host.layer.masksToBounds = NO;
     item.host.clipsToBounds = NO;
    }
   }
   if(!self.bookmarksBar.layer) self.bookmarksBar.wantsLayer = YES;
   self.bookmarksBar.layer.backgroundColor = NSColor.clearColor.CGColor;
  } else {
   if(self.homePlateGradientLayer) self.homePlateGradientLayer.hidden = YES;
   // Both tab layouts use the same inset browser plate and page-colored chrome.
   NSColor* rawFill2 = (effAccentHex2.length > 0) ? ColorFromHex(effAccentHex2) : nil;
   NSColor* fill2 = rawFill2 ? AdaptedCustomAccent(rawFill2, isDark) : fill;
   if(effAccentHex2.length > 0 && ![effAccentHex2 isEqualToString:effAccentHex]) {
    if(!self.chromeGradientLayer) {
     self.chromeGradientLayer = [CAGradientLayer layer];
     self.chromeGradientLayer.startPoint = CGPointMake(0.0, 0.0);
     self.chromeGradientLayer.endPoint = CGPointMake(1.0, 1.0);
     [root.layer insertSublayer:self.chromeGradientLayer atIndex:0];
    } else if(self.chromeGradientLayer.superlayer != root.layer || root.layer.sublayers.firstObject != self.chromeGradientLayer) {
     [self.chromeGradientLayer removeFromSuperlayer];
     [root.layer insertSublayer:self.chromeGradientLayer atIndex:0];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.chromeGradientLayer.hidden = NO;
    self.chromeGradientLayer.frame = root.bounds;
    self.chromeGradientLayer.colors = @[ (id)fill2.CGColor, (id)fill.CGColor ];
    self.chromeGradientLayer.locations = nil;
    [CATransaction commit];
    root.layer.backgroundColor = NSColor.clearColor.CGColor;
   } else {
    if(self.chromeGradientLayer) {
     self.chromeGradientLayer.hidden = YES;
    }
    root.layer.backgroundColor = fill.CGColor;
   }
   self.window.backgroundColor = fill;

   const BOOL peekingOverlay = (self.verticalTabs && self.tabsCollapsed && (self.sidebarPeeking || self.sidebarHidingPeek));
   self.sidebar.layer.backgroundColor = peekingOverlay ? fill.CGColor : NSColor.clearColor.CGColor;
   self.titlebar.wantsLayer = YES;
   self.titlebar.layer.backgroundColor = showStrip ? fill.CGColor : bar.CGColor;
   self.toolbar.wantsLayer = YES;
   self.toolbar.layer.backgroundColor = bar.CGColor;
   const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
   const CGFloat fsRadius = 8.0;
   const CGFloat topRadius = showStrip ? 0.0 : (isFs ? fsRadius : kPlateRadius);
   if(@available(macOS 11.0, *)) {
    self.toolbar.layer.cornerCurve = kCACornerCurveContinuous;
   }
   self.toolbar.layer.cornerRadius = topRadius;
   self.toolbar.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
   self.toolbar.layer.masksToBounds = (topRadius > 0.0);

   // Keep ALL shadow & rounded-corner masking off WKWebView ancestors (chromePlate/stage/content/host).
   // On Apple Silicon macOS WindowServer, placing shadowOpacity (without shadowPath) or a continuous
   // rounded masksToBounds layer around a remote CALayerHost / AVSampleBufferDisplayLayer video surface
   // triggers Direct-to-Display hardware overlay promotion thrashing (visible video flickering).
   // The childless sibling plateShadowView renders the plate drop shadow & hairline behind chromePlate.
   if(self.plateShadowView) {
    const BOOL showShadow = !(showStrip || isFs);
    self.plateShadowView.hidden = !showShadow;
    if(showShadow) {
     ((SlatePlateShadowView*)self.plateShadowView).shadowCornerRadius = topRadius;
     if(@available(macOS 11.0, *)) {
      self.plateShadowView.layer.cornerCurve = kCACornerCurveContinuous;
     }
     self.plateShadowView.layer.backgroundColor = bar.CGColor;
     self.plateShadowView.layer.cornerRadius = topRadius;
     self.plateShadowView.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
     self.plateShadowView.layer.borderWidth = 1.0;
     self.plateShadowView.layer.borderColor = [InkOn(bar) colorWithAlphaComponent:ColorIsDark(bar)?0.10:0.06].CGColor;
     self.plateShadowView.layer.shadowColor = NSColor.blackColor.CGColor;
     self.plateShadowView.layer.shadowOpacity = isDark ? 0.18 : 0.08;
     self.plateShadowView.layer.shadowRadius = 8;
     self.plateShadowView.layer.shadowOffset = NSMakeSize(0,-1);
     [(SlatePlateShadowView*)self.plateShadowView syncShadowPath];
    } else {
     self.plateShadowView.layer.shadowOpacity = 0;
    }
   }
   if(!self.chromePlate.layer) self.chromePlate.wantsLayer = YES;
   self.chromePlate.layer.masksToBounds = NO;
   self.chromePlate.layer.shadowOpacity = 0;
   self.chromePlate.layer.shadowPath = NULL;
   if(!self.stage.layer) self.stage.wantsLayer = YES;
   self.stage.layer.cornerRadius = 0;
   self.stage.layer.masksToBounds = NO;
   self.stage.layer.backgroundColor = NSColor.clearColor.CGColor;
   self.stage.layer.borderWidth = 0;
   self.content.layer.backgroundColor = bar.CGColor;
   self.content.layer.cornerRadius = 0;
   self.content.layer.masksToBounds = NO;
   self.content.clipsToBounds = NO;
   for(auto& [identifier, item] : runtimes) {
    if(item.host) {
     item.host.layer.cornerRadius = 0;
     item.host.layer.masksToBounds = NO;
     item.host.clipsToBounds = NO;
    }
   }
   if(!self.bookmarksBar.layer) self.bookmarksBar.wantsLayer = YES;
   self.bookmarksBar.layer.backgroundColor = bar.CGColor;
  }
  for(NSView* b in self.bookmarksStack.arrangedSubviews) {
   if([b isKindOfClass:NSButton.class]) {
    NSButton* btn=(NSButton*)b;
    btn.contentTintColor=self.barInk ?: NSColor.labelColor;
    if(btn.attributedTitle.length>0) {
     NSMutableAttributedString* mas=[btn.attributedTitle mutableCopy];
     [mas addAttribute:NSForegroundColorAttributeName value:(self.barInk ?: NSColor.labelColor) range:NSMakeRange(0, mas.length)];
     btn.attributedTitle=mas;
    }
   } else if([b isKindOfClass:NSTextField.class]) {
    ((NSTextField*)b).textColor=[(self.barInk ?: NSColor.labelColor) colorWithAlphaComponent:0.48];
   }
  }
  [CATransaction commit];
 }
 [self syncBookmarksBarAppearance];
 if([self stripRevealed]) [self paintTabStripAnimated:NO];
 [self applyChromeInk];
 if(self.homeBoard) {
  self.homeBoard.wash=fill;
  self.homeBoard.appearance=isDark
   ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
   : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
  self.homeBoard.omniboxCard.accentColor=fill;
  self.homeBoard.omniboxCard.inkColor=isDark ? [NSColor colorWithCalibratedWhite:0.96 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.12 alpha:1.0];
  self.homeBoard.omniboxCard.isDarkTheme=isDark;
  [self.homeBoard.omniboxCard applyTheme];
  [self.homeBoard setNeedsDisplay:YES];
 }
 NSColor* webBg = isDark ? ColorSRGB(0.11,0.11,0.12) : ColorSRGB(0.97,0.96,0.95);
 for(auto& [identifier, item] : runtimes) {
  if(item.host) {
   item.host.wantsLayer = YES;
   item.host.layer.backgroundColor = webBg.CGColor;
   for(NSView* sub in item.host.subviews) {
    if([sub isKindOfClass:WKWebView.class]) {
     WKWebView* wv = (WKWebView*)sub;
     if(@available(macOS 12.0, *)) {
      wv.underPageBackgroundColor = webBg;
     }
     wv.wantsLayer = YES;
     wv.layer.backgroundColor = webBg.CGColor;
    }
   }
  }
 }
 if(home && !self.homeView.hidden) {
  if(barChanged || fillChanged) self.homeSignature=nil;
  [self rebuildHome];
 }
}
- (void)applyChromeInk {
 NSColor* ink=self.barInk ?: NSColor.labelColor;
 NSColor* muted=self.barMuted ?: NSColor.secondaryLabelColor;
 NSColor* sideInk=self.accentInk ?: ink;
 NSColor* sideMuted=self.accentMuted ?: muted;
 self.address.textColor=ink;
 self.address.placeholderAttributedString=[[NSAttributedString alloc] initWithString:@"Search Google or enter address"
  attributes:@{NSForegroundColorAttributeName:muted, NSFontAttributeName:[NSFont systemFontOfSize:13]}];
 if([self.omnibox isKindOfClass:SlateOmnibox.class]) {
  ((SlateOmnibox*)self.omnibox).barColor=self.barColor;
  [(SlateOmnibox*)self.omnibox applyContrast];
 }
 SlateNavButton* navButtons[] = {self.sidebarNavButton, self.backButton, self.forwardButton, self.reloadButton};
 for(SlateNavButton* button : navButtons) {
  if(!button) continue;
  button.hoverInk=ink;
  button.glyph.contentTintColor=button.enabled ? ink : muted;
 }
 self.extensionsButton.contentTintColor=ink;
 self.shieldsButton.contentTintColor=ink;
 self.bookmarkButton.contentTintColor=ink;
 if(self.chatPanelButton) {
  if(@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* cfg=[NSImageSymbolConfiguration configurationWithPointSize:13.0 weight:NSFontWeightRegular];
   NSString* sym = self.chatPanelOpen ? @"bubble.left.fill" : @"bubble.left";
   self.chatPanelButton.image = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:@"Assistant"] imageWithSymbolConfiguration:cfg];
  }
  NSColor* chatTint = self.chatPanelOpen
   ? ([SlateSpacesManager swatchColorForAccentId:[self effectiveAccentId] hex:[self effectiveAccentHex]] ?: NSColor.controlAccentColor)
   : ink;
  self.chatPanelButton.contentTintColor = chatTint;
 }
 if(self.chatPanel) {
  self.chatPanel.barColor = self.barColor;
  self.chatPanel.spaceSurfaceColor = self.window.backgroundColor;
  self.chatPanel.chromeAccentColor = [SlateSpacesManager swatchColorForAccentId:[self effectiveAccentId] hex:[self effectiveAccentHex]];
  [self.chatPanel updateChromeAppearance];
 }
 self.downloadButton.barInk=ink;
 [self updateAutofillButtonState];
 [self updatePipButtonState];
 self.downloadButton.barMuted=muted;
 self.downloadButton.accentInk=self.accentInk;
 [self.downloadButton setNeedsDisplay:YES];
 [SlateDownloadsPanel sharedPanel].barColor=self.barColor;
 [SlateDownloadsPanel sharedPanel].barInk=ink;
 [SlateDownloadsPanel sharedPanel].barMuted=muted;
 [SlateDownloadsPanel sharedPanel].accentInk=self.accentInk;
 NSColor* tabInk=sideInk;
 self.addButton.contentTintColor=tabInk;
 if([self.addButton isKindOfClass:SlateAddTabButton.class]) ((SlateAddTabButton*)self.addButton).hoverInk=tabInk;
 self.sidebarAdd.contentTintColor=sideInk;
 const BOOL rail=[self sidebarIconRail];
 const BOOL railChanged=!self.addChromeInited || self.lastAddRail!=rail;
 self.addChromeInited=YES;
 self.lastAddRail=rail;
 self.sidebarAdd.imagePosition=rail ? NSImageOnly : NSImageLeading;
 self.sidebarAdd.toolTip=@"New tab (⌘T)";
 if(railChanged) {
  self.sidebarAddLeading.constant=rail ? 0 : 18;
  self.sidebarAddLeading.priority=rail ? NSLayoutPriorityDefaultLow : NSLayoutPriorityRequired;
  if(self.tabListLeading) self.tabListLeading.constant=6;
  if(self.tabListTrailing) self.tabListTrailing.constant=-6;
  if(self.sidebarHeaderHeight) [self layoutTrafficLights];
  if(self.sidebarAddHeight) self.sidebarAddHeight.constant=rail ? kRailBubble : 28;
  if(self.sidebarAddWidth) self.sidebarAddWidth.active=rail;
  // layoutTrafficLights owns navigation clearance for hidden-tab layouts.
  self.sidebarAdd.wantsLayer=YES;
  self.sidebarAdd.layer.cornerRadius=rail ? 10 : 8;
  self.sidebarAdd.layer.masksToBounds=YES;
  self.sidebarAdd.imageScaling=NSImageScaleProportionallyDown;
  NSImage* plus=nil;
  if(@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* cfg=[NSImageSymbolConfiguration configurationWithPointSize:rail ? 13 : 11 weight:NSFontWeightMedium];
   plus=[[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New tab"] imageWithSymbolConfiguration:cfg];
  }
  if(!plus) {
   plus=[NSImage imageNamed:@"TabIconTemplate"];
   plus.size=NSMakeSize(rail?14:12, rail?14:12);
  }
  self.sidebarAdd.image=plus;
  self.tabList.rowHeight=rail ? kRailRow : kArdiaRowPitch;
  self.tabList.intercellSpacing=NSZeroSize;
  self.sideRowsGen++;
 }
 self.sidebarAdd.layer.backgroundColor=rail ? [sideInk colorWithAlphaComponent:0.10].CGColor : nil;
 if(rail) {
  if(self.sidebarAdd.title.length) self.sidebarAdd.title=@"";
 } else if(railChanged) {
  self.sidebarAdd.attributedTitle=[[NSAttributedString alloc] initWithString:@"New Tab"
   attributes:@{NSForegroundColorAttributeName:sideMuted,
                NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightRegular]}];
 }
 [self updateNavChrome];
 [self updateShieldsChrome];
 if(self.sidebarFoot) [self.sidebarFoot updateDoors];
 [self updateSidebarSpacePill];
 if(self.pinnedGrid) [self.pinnedGrid updateLayoutForWidth:self.sidebarUserWidth];
 if([self.resizeHandle isKindOfClass:SlateResizeHandle.class]) {
  [(SlateResizeHandle*)self.resizeHandle updateHairline];
 }
 static NSColor* lastBarInk;
 static NSColor* lastAccentInk;
 const BOOL stripInkChanged=!ColorsEqual(lastBarInk,self.barInk);
 const BOOL sideInkChanged=!ColorsEqual(lastAccentInk,self.accentInk);
 lastBarInk=self.barInk;
 lastAccentInk=self.accentInk;
 if(stripInkChanged && [self stripRevealed]) [self paintTabStripAnimated:NO];
 if(sideInkChanged && [self sidebarRevealed] && self.tabList) [self.tabList reloadData];
 if(workspace.visible_for(model.selected())) {
  [self syncPageGeometry];
  [self updateSplitTabShape];
 }
}
- (void)setAllowHideIconSidebarEnabled:(BOOL)enabled {
 self.allowHideIconSidebar = enabled;
 // If the user disabled hiding icon mode while the icon sidebar is currently hidden, reveal it cleanly.
 if(!enabled && self.verticalTabs && self.tabsCollapsed && self.sidebarUserWidth < kSidebarLabelWidth) {
  self.sidebarPeeking = NO;
  self.sidebarHidingPeek = NO;
  self.sidebarLeading.constant = 0;
  self.tabsCollapsed = NO;
  [self syncSidebarPeekMonitors];
  [self applyTabLayout:NO];
  [self syncTrafficLightsAnimated:kArdiaDockShowDuration timing:ArdiaCurveDockSlide()];
 }
 [self persistUiPrefs];
}
- (void)persistUiPrefs {
 NSMutableArray* splitGroups=[NSMutableArray array];
 for(const auto& pair:workspace.pairs()) {
  NSMutableArray* tabArr=[NSMutableArray arrayWithCapacity:pair.tabs.size()];
  for(TabId t : pair.tabs) [tabArr addObject:@(t)];
  NSMutableArray* sizeArr=[NSMutableArray arrayWithCapacity:pair.sizes.size()];
  for(double s : pair.sizes) [sizeArr addObject:@(s)];
  [splitGroups addObject:@{
   @"left":@(pair.left), @"right":@(pair.right), @"ratio":@(pair.ratio),
   @"active_right":@(pair.active==slate::SplitSide::Right),
   @"tabs":tabArr, @"sizes":sizeArr, @"focused":@(pair.focused)
  }];
 }
 NSMutableDictionary* root=[NSMutableDictionary dictionaryWithDictionary:@{
  @"version":@1,
  @"vertical_tabs":@(self.verticalTabs),
  @"tabs_collapsed":@(self.tabsCollapsed),
  @"allow_hide_icon_sidebar":@(self.allowHideIconSidebar),
  @"sidebar_width":@(ClampSidebarWidth(self.sidebarUserWidth, 1200)),
  @"accent":self.accentId ?: @"rose",
  @"show_bookmarks_bar":@(self.showBookmarksBar),
  @"granite_intensity":@(self.graniteIntensity),
  @"theme_mode":@(self.themeMode),
  @"pages_120hz":@(self.pages120Hz),
  @"tab_style":@(self.tabStyle),
  @"split_left":@(workspace.split() ? workspace.left : 0),
  @"split_right":@(workspace.split() ? workspace.right : 0),
  @"split_ratio":@(workspace.ratio),
  @"split_active_right":@(workspace.active==slate::SplitSide::Right),
  @"split_groups":splitGroups
 }];
 if(self.accentHex.length) root[@"accent_hex"]=self.accentHex;
 if(self.accentHex2.length) root[@"accent_hex2"]=self.accentHex2;
 NSData* data=[NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted error:nil];
 [[NSFileManager defaultManager] createDirectoryAtPath:DataDirectory() withIntermediateDirectories:YES attributes:nil error:nil];
 [data writeToFile:PrefsPath() options:NSDataWritingAtomic error:nil];
}
- (void)setTrafficLightsHidden:(BOOL)hidden {
 self.trafficCluster.hidden=hidden;
 for(NSWindowButton kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
  NSButton* button=[self.window standardWindowButton:kind];
  button.hidden=hidden;
  button.alphaValue=hidden ? 0 : 1;
 }
}
- (NSPoint)desiredTrafficLightsCenter {
 if([self stripRevealed]) return kArdiaLightsTopStripCenter;
 if(self.verticalTabs) {
  const BOOL rail = (ClampSidebarWidth(self.sidebarUserWidth, NSWidth(self.window.frame)) < kSidebarLabelWidth);
  const CGFloat dockX = rail ? 19.0 : kArdiaLightsSidebarCenter.x;
  if(!self.tabsCollapsed) return NSMakePoint(dockX, kArdiaLightsSidebarCenter.y);
  if(self.sidebarPeeking) return NSMakePoint(dockX + 6.0, kArdiaLightsSidebarCenter.y);
  // Collapsed & hidden: Ardia tucks traffic lights 100% off the left edge (x <= -135)
  // so no yellow/green button can ever stick out past the window edge regardless of sidebar width.
  const CGFloat w = MAX(ClampSidebarWidth(self.sidebarUserWidth, NSWidth(self.window.frame)), 160.0);
  return NSMakePoint(kArdiaLightsSidebarCenter.x - w, kArdiaLightsSidebarCenter.y);
 }
 // Horizontal-tabs mode with tab strip hidden: sit cleanly centered vertically with the toolbar nav row
 return NSMakePoint(25.0, kPlateInset + kToolbarHeight * 0.5 + 1.0);
}
- (void)syncTrafficLightsAnimated:(NSTimeInterval)duration timing:(CAMediaTimingFunction*)timing {
 if(!self.window || self.quitting) return;
 if((self.window.styleMask & NSWindowStyleMaskFullScreen) != 0) return;
 SlateSetArdiaTrafficLightsCenter(self.window, [self desiredTrafficLightsCenter], duration, timing);
}
- (NSInteger)trafficLayoutMode {
 if([self stripRevealed]) return 1;
 if(self.verticalTabs) return 2; // Ardia: vertical sidebar owns traffic lights (tucked when collapsed, slides in on peek)
 return 3; // Horizontal tabs collapsed: toolbar shares row with traffic lights
}
- (void)layoutTrafficLights {
 if(!self.window || self.quitting || !self.window.contentView) return;
 NSView* root=self.window.contentView;
 const BOOL fullScreen=(self.window.styleMask & NSWindowStyleMaskFullScreen)!=0;
 const BOOL sharesToolbar=(!self.verticalTabs && self.tabsCollapsed);
 // Only fullscreen uses the toolbar trafficCluster fallback; all windowed modes
 // (including hidden horizontal tabs) position the real native NSThemeFrame buttons directly
 // via Ardia hooks so duplicate stacked traffic lights can never appear.
 if(fullScreen && !self.fullScreenTrafficButtons.count && self.trafficCluster) {
  self.fullScreenTrafficButtons=SlateCreateToolbarWindowControls(self.window,self.trafficCluster);
 }
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 SlateConfigureToolbarWindowControls(self.window,self.trafficCluster,
  self.fullScreenTrafficButtons,NO,fullScreen);
 if(fullScreen) {
  const CGFloat top=[self stripRevealed] ? (kTitlebarHeight-18)/2 :
   [self sidebarRevealed] ? 14 : 5+(kToolbarHeight-18)/2;
  if(fabs(self.trafficTop.constant-top)>0.5) self.trafficTop.constant=top;
 } else {
  if(!objc_getAssociatedObject(self.window, kSlateLightsAnimatingKey)) {
   SlateSetArdiaTrafficLightsCenter(self.window, [self desiredTrafficLightsCenter], 0.0, nil);
  }
 }
 [CATransaction commit];
 CGFloat rightEdge=0;
 CGFloat bottomFromTop=0;
 if(fullScreen) {
  [root layoutSubtreeIfNeeded];
  NSRect controls=[self.trafficCluster convertRect:self.trafficCluster.bounds toView:root];
  rightEdge=NSMaxX(controls);
  bottomFromTop=NSMaxY(root.bounds)-NSMinY(controls);
 } else if(!SlateLightsAreOutsideWindow(self.window)) {
  for(NSWindowButton kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
   NSButton* button=[self.window standardWindowButton:kind];
   if(!button || !button.superview || button.hidden || button.hiddenOrHasHiddenAncestor || button.alphaValue<=0) continue;
   NSRect buttonInRoot=[button.superview convertRect:button.frame toView:root];
   rightEdge=MAX(rightEdge, NSMaxX(buttonInRoot));
   bottomFromTop=MAX(bottomFromTop, NSMaxY(root.bounds)-NSMinY(buttonInRoot));
  }
 }
 // Toolbar clearance only needed when traffic lights share the toolbar (fullscreen or hidden horizontal tabs).
 // In hidden vertical-sidebar mode, Ardia tucks the traffic lights off-window so the toolbar is 100% full-width!
 SlateApplyWindowControlClearance(self.plateFromTraffic,self.navLeadingTitle,
  (sharesToolbar || (fullScreen && ![self sidebarRevealed])),rightEdge,fullScreen ? 5.0 : kPlateInset);
 if(self.plateFromTraffic) {
  if(self.verticalTabs && [self sidebarRevealed] && self.sidebarWidth) {
   CGFloat railWidth=[self sidebarLayoutWidth];
   if(fabs(self.sidebarWidth.constant-railWidth)>0.5) {
    self.sidebarWidth.constant=railWidth;
    [self.pinnedGrid updateLayoutForWidth:railWidth];
    [root layoutSubtreeIfNeeded];
    [self syncTabListColumnWidth];
    [self.tabList reloadData];
   }
  }
 }
 if(self.sidebarHeaderHeight) {
  if(self.verticalTabs && bottomFromTop > 0) {
   CGFloat safeHeight = MAX(kSidebarHeaderHeight, ceil(bottomFromTop + 14.0));
   if(fabs(self.sidebarHeaderHeight.constant - safeHeight) > 0.5) self.sidebarHeaderHeight.constant = safeHeight;
  } else if(!self.verticalTabs) {
   if(fabs(self.sidebarHeaderHeight.constant - kSidebarHeaderHeight) > 0.5) self.sidebarHeaderHeight.constant = kSidebarHeaderHeight;
  }
 }
 // Keep full-page Slate AI top-left buttons clear of the macOS traffic lights in every layout
 // (collapsed horizontal tabs, collapsed/peeking vertical tabs, and fullscreen).
 if(self.chatPanel) {
  CGFloat chatClearance = 0.0;
  if(self.chatPanel.fullPageMode && !self.chatPanel.hidden) {
   if(fullScreen && self.trafficCluster && !self.trafficCluster.hidden) {
    NSRect r = [self.trafficCluster convertRect:self.trafficCluster.bounds toView:self.chatPanel];
    if(NSMinY(r) < 48.0 && NSMaxY(r) > 0.0 && NSMaxX(r) > 0.0) {
     chatClearance = MAX(chatClearance, ceil(NSMaxX(r) + 12.0));
    }
   } else if(!SlateLightsAreOutsideWindow(self.window)) {
    for(NSWindowButton kind : {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton}) {
     NSButton* button = [self.window standardWindowButton:kind];
     if(!button || !button.superview || button.hidden || button.hiddenOrHasHiddenAncestor || button.alphaValue <= 0.01) continue;
     NSRect r = [button.superview convertRect:button.frame toView:self.chatPanel];
     if(NSMinY(r) < 48.0 && NSMaxY(r) > 0.0 && NSMaxX(r) > 0.0) {
      chatClearance = MAX(chatClearance, ceil(NSMaxX(r) + 12.0));
     }
    }
    // Fallback when chatPanel hasn't completed its first frame pass yet
    if(chatClearance == 0.0 && rightEdge > 0.0 && bottomFromTop > 0.0 && bottomFromTop < 60.0) {
     const CGFloat plateLeft = self.chromePlate ? NSMinX(self.chromePlate.frame) : self.plateLeading.constant;
     const CGFloat overlap = rightEdge - plateLeft;
     if(overlap > 0.0 && ![self stripRevealed] && ![self sidebarRevealed]) {
      chatClearance = ceil(overlap + 12.0);
     }
    }
   }
  }
  if(fabs(self.chatPanel.topLeftInset - chatClearance) > 0.5) {
   self.chatPanel.topLeftInset = chatClearance;
   [self.chatPanel setNeedsLayout:YES];
  }
 }
 if(self.sidebarSpacePillLeading && self.verticalTabs && ![self sidebarIconRail]) {
  const BOOL lightsInHeader = (fullScreen || !SlateLightsAreOutsideWindow(self.window)) && rightEdge > 0;
  if(lightsInHeader) {
   const CGFloat sidebarTargetX = (self.tabsCollapsed && self.sidebarPeeking) ? 6.0 : 0.0;
   const CGFloat rightInSidebar = MAX(0.0, rightEdge - sidebarTargetX);
   const CGFloat pillLead = MAX(76.0, ceil(rightInSidebar) + 8.0);
   if(fabs(self.sidebarSpacePillLeading.constant - pillLead) > 0.5) self.sidebarSpacePillLeading.constant = pillLead;
  } else if(self.sidebarSpacePillLeading.constant < 84.0) {
   // Keep Space pill clear of the traffic lights zone while tucked so hiding/peeking never overlaps them.
   self.sidebarSpacePillLeading.constant = 84.0;
  }
 }
}
- (TabId)activeBrowserTab {
 SlateDetachedTabWindow* window=[self activeDetachedWindow];
 return window ? window.tabId : model.selected();
}
- (void)applyPageZoom {
 const TabId identifier=[self activeBrowserTab];
 const auto* tab=model.find(identifier);
 if(!tab) return;
 self.zoomPercent=tab->zoom_percent;
 NSView* host=nil;
 if(auto it=runtimes.find(identifier);it!=runtimes.end()) {
  if(it->second.engine) it->second.engine->set_zoom(ZoomLevelForPercent(tab->zoom_percent));
  host=it->second.host;
 }
 if(!host && tab->url=="about:blank") host=self.homeView;
 if(host && !host.hidden && host.window) {
  if(!self.zoomIndicator) self.zoomIndicator=[[SlateZoomIndicator alloc] init];
  self.zoomIndicatorTab=identifier;
  [self.zoomIndicator showPercent:tab->zoom_percent inView:host target:self action:@selector(resetZoom:)];
 }
 [self updateZoomMenu];
 [[SlateSiteCardPanel sharedPanel] updateZoomPercent:self.zoomPercent];
 [self scheduleSave];
}
- (void)zoomIn:(id)sender {
 const TabId identifier=[self activeBrowserTab];
 if(const auto* tab=model.find(identifier)) model.set_zoom(identifier,NextZoomPercent(tab->zoom_percent,1));
 [self applyPageZoom];
}
- (void)zoomOut:(id)sender {
 const TabId identifier=[self activeBrowserTab];
 if(const auto* tab=model.find(identifier)) model.set_zoom(identifier,NextZoomPercent(tab->zoom_percent,-1));
 [self applyPageZoom];
}
- (void)resetZoom:(id)sender {
 model.set_zoom([self activeBrowserTab],100);
 [self applyPageZoom];
}
- (void)updateZoomMenu {
 if(const auto* tab=model.find([self activeBrowserTab])) self.zoomPercent=tab->zoom_percent;
 self.zoomMenuItem.title=[NSString stringWithFormat:@"Page Zoom (%d%%)", self.zoomPercent];
}
- (void)downloadStarted:(NSNotification*)notification {
 SlateDownloadItem* item=notification.userInfo[@"item"];
 NSWindow* window=item.sourceWebView.window ?: (NSApp.mainWindow ?: self.window);
 if(!window.isVisible || window.isMiniaturized || self.quitting) return;
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:window];
 NSView* anchor=detached ? detached.downloadButton : (self.downloadButton.hidden ? self.sidebarFoot.downloadsDoor : self.downloadButton);
 NSView* source=item.sourceWebView;
 if(!source || source.isHiddenOrHasHiddenAncestor || source.window!=window) source=detached ? detached.pageContainer : self.content;
 [SlateDownloadArrival playInWindow:window fromView:source toIcon:anchor];
}
- (void)applyTabStyle {
 self.tabPills.spacing = (self.tabStyle == 1) ? 3.0 : 8.0;
 [self rebuildTabStrip];
 [self paintTabStripAnimated:NO];
}
- (void)selectPillTabStyle:(id)sender {
 (void)sender;
 self.tabStyle = 0;
 [self applyTabStyle];
 [self persistUiPrefs];
}
- (void)selectRegularTabStyle:(id)sender {
 (void)sender;
 self.tabStyle = 1;
 [self applyTabStyle];
 [self persistUiPrefs];
}
- (NSString*)effectiveAccentId {
 if(self.spacesManager && !self.spacesManager.spacesFollowAppearance) {
  SlateSpace* cur = self.spacesManager.currentSpace;
  if(cur && cur.accentId.length) return cur.accentId;
 }
 return self.accentId ?: @"graphite";
}
- (NSString*)effectiveAccentHex {
 if(self.spacesManager && !self.spacesManager.spacesFollowAppearance) {
  SlateSpace* cur = self.spacesManager.currentSpace;
  if(cur && cur.accentId.length) {
   return [cur.accentId isEqualToString:@"custom"] ? (cur.accentHex ?: @"") : @"";
  }
 }
 return self.accentHex ?: @"";
}
- (NSString*)effectiveAccentHex2 {
 if(self.spacesManager && !self.spacesManager.spacesFollowAppearance) {
  SlateSpace* cur = self.spacesManager.currentSpace;
  if(cur && cur.accentId.length) {
   return [cur.accentId isEqualToString:@"custom"] ? (cur.accentHex2 ?: @"") : @"";
  }
 }
 return self.accentHex2 ?: @"";
}
- (void)syncCurrentSpaceAccentFromGlobal {
 if(!self.spacesManager || self.spacesManager.spacesFollowAppearance) return;
 SlateSpace* cur = self.spacesManager.currentSpace;
 if(!cur) return;
 [self.spacesManager setSpaceAccent:cur.identifier
                           accentId:self.accentId ?: @"graphite"
                                hex:self.accentHex ?: @""
                               hex2:self.accentHex2 ?: @""];
}
- (void)setAccent:(id)sender {
 NSString* ident=[sender isKindOfClass:NSMenuItem.class] ? ((NSMenuItem*)sender).representedObject : nil;
 if(![ident isKindOfClass:NSString.class] || !ident.length) return;
 self.accentId=ident;
 if(![ident isEqualToString:@"custom"]) { self.accentHex=@""; self.accentHex2=@""; }
 [self syncCurrentSpaceAccentFromGlobal];
 [self persistUiPrefs];
 [self applyPlateChrome];
 [self rebuildAccentMenu];
}
- (void)chooseCustomAccent:(id)sender {
 [[SlateSettingsPanel sharedPanel] showForSlateDelegate:self selectedPage:@"appearance"];
}
- (void)customAccentChanged:(NSColorPanel*)panel {
 if(!panel || !panel.isVisible) return;
 if(!panel.isKeyWindow && [NSApp.keyWindow.firstResponder isKindOfClass:NSTextView.class]) return;
 self.accentId=@"custom";
 self.accentHex=HexFromColor(panel.color);
 self.accentHex2=@"";
 [self syncCurrentSpaceAccentFromGlobal];
 [self persistUiPrefs];
 [self applyPlateChrome];
 [self rebuildAccentMenu];
 [[SlateThemePanel sharedPanel] updateFromDelegate];
}
- (void)rebuildAccentMenu {
 if(!self.accentMenu) return;
 const BOOL dark=[[self.window.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]]
  isEqualToString:NSAppearanceNameDarkAqua];
 NSString* activeAccent = [self effectiveAccentId];
 NSString* activeHex = [self effectiveAccentHex];
 for(NSMenuItem* item in self.accentMenu.itemArray) {
  NSString* ident=item.representedObject;
  if(![ident isKindOfClass:NSString.class]) continue;
  item.state=[ident isEqualToString:activeAccent] ? NSControlStateValueOn : NSControlStateValueOff;
  NSString* hex=[ident isEqualToString:@"custom"] ? activeHex : @"";
  item.image=AccentSwatch(ChromeAccent(ident, hex, dark));
 }
}
- (BOOL)tabIsAudible:(TabId)identifier {
 auto it=runtimes.find(identifier);
 return it!=runtimes.end() && it->second.audible;
}
- (BOOL)tabIsMuted:(TabId)identifier {
 return [self.mutedTabIds containsObject:@(identifier)];
}
- (BOOL)tabHasAudioState:(TabId)identifier {
 return [self tabIsAudible:identifier] || [self tabIsMuted:identifier];
}
- (void)toggleTabMute:(TabId)identifier {
 if(!identifier) return;
 if(!self.mutedTabIds) self.mutedTabIds = [NSMutableSet set];
 const BOOL wasMuted = [self.mutedTabIds containsObject:@(identifier)];
 const BOOL nowMuted = !wasMuted;
 if(nowMuted) {
  [self.mutedTabIds addObject:@(identifier)];
 } else {
  [self.mutedTabIds removeObject:@(identifier)];
 }
 auto it = runtimes.find(identifier);
 if(it != runtimes.end() && it->second.engine) {
  it->second.engine->set_muted(nowMuted);
 }
 [self refresh];
}
- (void)closeTabWithId:(TabId)identifier {
 if(self.peekStage && self.peekStage.isActive && self.peekStage.sourceTabId == identifier) [self dismissPeekIfActive];
 if(!self.quitting && identifier) [self beginClose:identifier reason:slate::CloseReason::Remove];
}

// Slate note: Manual unloading asks for confirmation because only tab metadata survives; page state can be
// lost.
- (void)unloadTabWithId:(TabId)identifier {
 if(self.quitting || !identifier || !model.live(identifier) || model.closing(identifier) || model.find(identifier)->protected_content) return;
 NSAlert* alert=[[NSAlert alloc] init]; alert.messageText=@"Unload this tab?";
 alert.informativeText=@"The address and title stay in your tab list. Form entries, scrolling, playback and page history may be lost. Restoring reloads the page.";
 [alert addButtonWithTitle:@"Cancel"]; [alert addButtonWithTitle:@"Unload"];
 [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
  if(response==NSAlertSecondButtonReturn && !self.quitting) [self beginClose:identifier reason:slate::CloseReason::Discard];
 }];
}

- (void)unloadTabMenuItem:(id)sender {
 if([sender isKindOfClass:NSMenuItem.class]) {
  TabId tid = (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue];
  if(tid) [self unloadTabWithId:tid];
 }
}
- (void)togglePinTabItem:(id)sender {
 if([sender isKindOfClass:NSMenuItem.class]) {
  TabId tid = (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue];
  const auto* tab = model.find(tid);
  if(tab) {
   model.pin(tid, !tab->pinned);
   [self refresh];
   [self scheduleSave];
  }
 }
}
- (void)toggleProtectionTabItem:(id)sender {
 if([sender isKindOfClass:NSMenuItem.class]) {
  TabId tid = (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue];
  const auto* tab = model.find(tid);
  if(tab) {
   model.protect(tid, !tab->protected_content);
   [self refresh];
   [self scheduleSave];
  }
 }
}
- (void)toggleTabMuteItem:(id)sender {
 if([sender isKindOfClass:NSMenuItem.class]) {
  TabId tid = (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue];
  if(tid) [self toggleTabMute:tid];
 }
}
- (void)closeTabMenuItem:(id)sender {
 if([sender isKindOfClass:NSMenuItem.class]) {
  TabId tid = (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue];
  if(tid) [self closeTabWithId:tid];
 }
}
- (NSMenu*)tabMenuForTab:(TabId)identifier {
 const auto* tab = model.find(identifier);
 NSMenu* menu = [[NSMenu alloc] init];
 NSMenuItem* siteInfo = [menu addItemWithTitle:@"Site Information…" action:@selector(showSiteCard:) keyEquivalent:@"i"];
 siteInfo.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 siteInfo.target = self; siteInfo.representedObject = @(identifier);
 NSMenuItem* pin = [menu addItemWithTitle:(tab && tab->pinned) ? @"Unpin Tab" : @"Pin Tab" action:@selector(togglePinTabItem:) keyEquivalent:@""];
 pin.target = self; pin.representedObject = @(identifier);
 NSMenuItem* keep = [menu addItemWithTitle:@"Keep loaded" action:@selector(toggleProtectionTabItem:) keyEquivalent:@""];
 keep.target = self; keep.representedObject = @(identifier);
 keep.state = tab && tab->protected_content ? NSControlStateValueOn : NSControlStateValueOff;
 if([self tabIsMuted:identifier]) {
  NSMenuItem* mute = [menu addItemWithTitle:@"Unmute Tab" action:@selector(toggleTabMuteItem:) keyEquivalent:@""];
  mute.target = self; mute.representedObject = @(identifier);
 } else if([self tabIsAudible:identifier]) {
  NSMenuItem* mute = [menu addItemWithTitle:@"Mute Tab" action:@selector(toggleTabMuteItem:) keyEquivalent:@""];
  mute.target = self; mute.representedObject = @(identifier);
 }
 [menu addItem:[NSMenuItem separatorItem]];
 if(!workspace.member(identifier)) {
  if(workspace.visible_for(model.selected()) && !workspace.is_full()) {
   NSMenuItem* add=[menu addItemWithTitle:@"Add to Split View"
    action:@selector(addTabToSplitFromMenu:) keyEquivalent:@""];
   add.target=self; add.representedObject=@(identifier);
  }
  NSMenuItem* left=[menu addItemWithTitle:@"Open in New Left Split"
   action:@selector(splitTabFromMenu:) keyEquivalent:@""];
  left.target=self; left.representedObject=@(identifier); left.tag=0;
  NSMenuItem* right=[menu addItemWithTitle:@"Open in New Right Split"
   action:@selector(splitTabFromMenu:) keyEquivalent:@""];
  right.target=self; right.representedObject=@(identifier); right.tag=1;
 }
 if(workspace.member(identifier)) {
  const auto pair=workspace.pair_for(identifier);
  if(pair && !pair->is_full() && workspace.visible_for(model.selected()) && workspace.contains(identifier)) {
   NSMenuItem* addBlank=[menu addItemWithTitle:@"Add Blank Pane to Split" action:@selector(addBlankPaneToSplit:) keyEquivalent:@""];
   addBlank.target=self;
  }
  NSMenuItem* even=[menu addItemWithTitle:@"Make Panes Even" action:@selector(evenSplitPanes:) keyEquivalent:@""];
  even.target=self;
  NSMenuItem* swap=[menu addItemWithTitle:@"Swap Split Sides" action:@selector(swapSplitSides:) keyEquivalent:@""];
  swap.target=self; swap.representedObject=@(identifier);
  NSMenuItem* detach=[menu addItemWithTitle:@"Separate Pane from Split" action:@selector(detachSplitPane:) keyEquivalent:@""];
  detach.target=self; detach.representedObject=@(identifier);
  NSMenuItem* exit=[menu addItemWithTitle:@"Exit Split View" action:@selector(exitSplitView:) keyEquivalent:@""];
  exit.target=self; exit.representedObject=@(identifier);
 }
 if(tab && !tab->pinned) {
  [menu addItem:[NSMenuItem separatorItem]];
  const BOOL dark = [self isDarkAppearance];
  if(!tab->group_id.empty()) {
   NSMenuItem* removeGrp = [menu addItemWithTitle:@"Remove from Group" action:@selector(removeTabFromGroupMenuItem:) keyEquivalent:@""];
   removeGrp.target = self;
   removeGrp.representedObject = @(identifier);
   if(@available(macOS 11.0, *)) removeGrp.image = SlateCachedSymbol(@"folder.badge.minus", nil, 12.0, NSFontWeightMedium);
  } else {
   NSMenuItem* newGrp = [menu addItemWithTitle:@"Add to New Group" action:@selector(newGroupWithTabMenuItem:) keyEquivalent:@""];
   newGrp.target = self;
   newGrp.representedObject = @(identifier);
   if(@available(macOS 11.0, *)) newGrp.image = SlateCachedSymbol(@"folder.badge.plus", nil, 12.0, NSFontWeightMedium);
  }
  if(!model.groups().empty()) {
   NSMenu* moveSub = [[NSMenu alloc] initWithTitle:@"Move to Group"];
   for(const auto& g : model.groups()) {
    NSMenuItem* gItem = [moveSub addItemWithTitle:Text(g.title) action:@selector(moveTabToGroupMenuItem:) keyEquivalent:@""];
    gItem.target = self;
    gItem.representedObject = @{@"tab": @(identifier), @"group": Text(g.id)};
    gItem.image = SlateGroupSwatchImage(g.color, dark);
    gItem.state = (tab->group_id == g.id) ? NSControlStateValueOn : NSControlStateValueOff;
   }
   NSMenuItem* moveGrp = [menu addItemWithTitle:@"Move to Group" action:nil keyEquivalent:@""];
   if(@available(macOS 11.0, *)) moveGrp.image = SlateCachedSymbol(@"folder", nil, 12.0, NSFontWeightMedium);
   moveGrp.submenu = moveSub;
  }
 }
 if(self.spacesManager.spaces.count >= 2 && tab && !tab->incognito) {
  [menu addItem:[NSMenuItem separatorItem]];
  NSMenu* moveSub = [[NSMenu alloc] initWithTitle:@"Move Tab to Space"];
  NSString* curSpaceId = self.spacesManager.currentSpaceId;
  for(SlateSpace* sp in self.spacesManager.spaces) {
   if([sp.identifier isEqualToString:curSpaceId]) continue;
   NSMenuItem* sItem = [moveSub addItemWithTitle:sp.name ?: @"Space" action:@selector(moveTabToSpaceMenuItem:) keyEquivalent:@""];
   sItem.target = self;
   sItem.representedObject = @{@"tab": @(identifier), @"space": sp.identifier};
   if(@available(macOS 11.0, *)) {
    NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium];
    sItem.image = [[NSImage imageWithSystemSymbolName:sp.symbol accessibilityDescription:sp.name] imageWithSymbolConfiguration:cfg];
   }
  }
  NSMenuItem* moveItem = [menu addItemWithTitle:@"Move Tab to Space" action:nil keyEquivalent:@""];
  moveItem.submenu = moveSub;
 }
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* newTabItem = [menu addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
 newTabItem.target = self;
 NSMenuItem* reopen = [menu addItemWithTitle:@"Reopen Closed Tab" action:@selector(reopenClosedTab:) keyEquivalent:@"T"];
 reopen.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 reopen.target = self;
 reopen.enabled = (self.recentlyClosedTabs.count > 0);
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* unload = [menu addItemWithTitle:@"Unload Tab…" action:@selector(unloadTabMenuItem:) keyEquivalent:@"u"];
 unload.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 unload.target = self; unload.representedObject = @(identifier);
 NSMenuItem* close = [menu addItemWithTitle:@"Close Tab" action:@selector(closeTabMenuItem:) keyEquivalent:@"w"];
 close.target = self; close.representedObject = @(identifier);
 return menu;
}
// Slate note: A Space switch parks tab and group metadata and closes outgoing engines.
- (NSMutableArray<NSDictionary*>*)serializedCurrentSpaceTabs {
 NSMutableArray<NSDictionary*>* parked = [NSMutableArray array];
 for(const auto& t : model.tabs()) {
  if(t.incognito) continue;
  NSMutableDictionary* d = [NSMutableDictionary dictionary];
  d[@"id"] = @(t.id);
  d[@"url"] = Text(t.url);
  d[@"title"] = Text(t.title);
  d[@"pinned"] = @(t.pinned);
  d[@"protected"] = @(t.protected_content);
  d[@"selected"] = @(t.selected);
  d[@"zoom"] = @(t.zoom_percent);
  if(!t.group_id.empty()) d[@"group"] = Text(t.group_id);
  [parked addObject:d];
 }
 return parked;
}
- (NSMutableArray<NSDictionary*>*)serializedCurrentSpaceGroups {
 NSMutableArray<NSDictionary*>* groups = [NSMutableArray array];
 for(const auto& g : model.groups()) {
  NSMutableDictionary* d = [@{
   @"id": Text(g.id),
   @"title": Text(g.title),
   @"collapsed": @(g.collapsed)
  } mutableCopy];
  if(!g.color.empty()) d[@"color"] = Text(g.color);
  [groups addObject:d];
 }
 return groups;
}
- (void)syncDownloadsDirectoryForCurrentSpace {
 SlateSpace* curSpace = self.spacesManager.currentSpace;
 if(curSpace && curSpace.downloads.length) {
  [SlateDownloadManager sharedManager].downloadsDirectory = curSpace.downloads;
 } else {
  NSString* envDown = NSProcessInfo.processInfo.environment[@"SLATE_DOWNLOADS_DIR"];
  if(envDown.length && envDown.isAbsolutePath) {
   [SlateDownloadManager sharedManager].downloadsDirectory = envDown;
  } else {
   [SlateDownloadManager sharedManager].downloadsDirectory = NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask, YES).firstObject;
  }
 }
}
- (void)refreshSpacesUI {
 [self syncDownloadsDirectoryForCurrentSpace];
 [self.sidebarFoot updateDoors];
 [self rebuildSpacesMenu];
 [self updateSpaceBadge];
 [self updateSidebarSpacePill];
 [self applyPlateChrome];
 [self rebuildAccentMenu];
}
- (void)moveTabToSpaceMenuItem:(NSMenuItem*)sender {
 if(![sender isKindOfClass:NSMenuItem.class]) return;
 NSDictionary* info = [sender.representedObject isKindOfClass:NSDictionary.class] ? sender.representedObject : nil;
 if(!info) return;
 TabId tid = (TabId)[info[@"tab"] unsignedLongLongValue];
 NSString* targetSpaceId = info[@"space"];
 if(tid && targetSpaceId.length) [self moveTab:tid toSpaceId:targetSpaceId];
}
- (void)moveTab:(TabId)tabId toSpaceId:(NSString*)targetSpaceId {
 if(!self.spacesManager || !targetSpaceId.length) return;
 if([targetSpaceId isEqualToString:self.spacesManager.currentSpaceId]) return;
 if(![self.spacesManager spaceForIdentifier:targetSpaceId]) return;
 const auto* tab = model.find(tabId);
 if(!tab || tab->incognito || model.closing(tabId)) return;

 // Append a parked record into the destination Space.
 NSMutableArray<NSDictionary*>* destTabs = self.spacesManager.parkedTabs[targetSpaceId];
 if(![destTabs isKindOfClass:NSMutableArray.class]) {
  destTabs = destTabs ? [destTabs mutableCopy] : [NSMutableArray array];
  self.spacesManager.parkedTabs[targetSpaceId] = destTabs;
 }
 NSDictionary* record = @{
  @"url": Text(tab->url),
  @"title": Text(tab->title),
  @"pinned": @(tab->pinned),
  @"protected": @(tab->protected_content),
  @"selected": @(destTabs.count == 0),
  @"zoom": @(tab->zoom_percent)
 };
 [destTabs addObject:record];
 [self.spacesManager saveSpaces];

 // Remove the tab cleanly from the current Space without adding to recently closed.
 if(workspace.member(tabId)) {
  workspace.remove(tabId);
  self.displayedSplitLeft = 0;
  self.displayedSplitRight = 0;
  self.displayedSplitSignature = @"";
 }
 const BOOL wasSelected = (model.selected() == tabId);
 auto rt = runtimes.find(tabId);
 if(rt != runtimes.end()) {
  if(rt->second.engine) rt->second.engine->close();
  [rt->second.host removeFromSuperview];
  runtimes.erase(rt);
 }
 [self.tabIcons removeObjectForKey:@(tabId)];
 if(model.begin_close(tabId, slate::CloseReason::Remove)) {
  model.closed(tabId);
 }
 if(model.tabs().empty()) {
  TabId fresh = model.add("about:blank");
  model.select(fresh);
 } else if(wasSelected || !model.find(model.selected())) {
  model.select(model.tabs().front().id);
 }
 [self activateTab:model.selected()];
 [self refresh];
 [self scheduleSave];
}
- (void)switchSpaceToId:(NSString*)newSpaceId {
 [self dismissPeekIfActive];
 [self stopSplitDragTracking]; [self hideSplitDrag];
 [self.tabSwitcher cancel];
 [self.zoomIndicator dismiss];
 [self reattachAllDetachedTabs];
 if(!newSpaceId.length) return;
 if(!self.spacesManager) return;
 if([newSpaceId isEqualToString:self.spacesManager.currentSpaceId]) return;
 workspace.clear_all();
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 [self persistUiPrefs];

 NSString* oldSpaceId = self.spacesManager.currentSpaceId;
 const NSInteger oldIdx = [self.spacesManager indexOfSpace:oldSpaceId];
 const NSInteger newIdx = [self.spacesManager indexOfSpace:newSpaceId];
 const CGFloat slideDir = (oldIdx != NSNotFound && newIdx != NSNotFound && newIdx < oldIdx) ? -1.0 : 1.0;

 // Capture outgoing sidebar content snapshot for horizontal spring slide transition.
 NSImage* outgoingPinnedImg = nil;
 NSImage* outgoingScrollImg = nil;
 NSRect outgoingPinnedRect = NSZeroRect;
 NSRect outgoingScrollRect = NSZeroRect;
 const BOOL animatePager = [self sidebarRevealed] && !ArdiaReduceMotion() && self.sidebar && NSWidth(self.sidebar.bounds) > 20.0;
 if(animatePager) {
  if(self.pinnedGrid && !self.pinnedGrid.hidden && NSHeight(self.pinnedGrid.bounds) > 1.0) {
   outgoingPinnedImg = ArdiaSnapshotView(self.pinnedGrid);
   outgoingPinnedRect = self.pinnedGrid.frame;
  }
  if(self.sidebarScrollView && NSHeight(self.sidebarScrollView.bounds) > 1.0) {
   outgoingScrollImg = ArdiaSnapshotView(self.sidebarScrollView);
   outgoingScrollRect = self.sidebarScrollView.frame;
  }
 }

 // Step 1: Pause media and park outgoing Space tabs & tab groups.
 for(auto& [identifier, item] : runtimes) {
  if(item.engine) {
   item.engine->execute_script("document.querySelectorAll('video, audio').forEach(function(el){ el.pause(); });");
   item.engine->blur();
   item.engine->set_occluded(YES);
  }
  if(item.host) item.host.hidden = YES;
 }

 self.spacesManager.parkedTabs[oldSpaceId] = [self serializedCurrentSpaceTabs];
 self.spacesManager.parkedGroups[oldSpaceId] = [self serializedCurrentSpaceGroups];

 // Close runtimes from outgoing space.
 for(auto& [identifier, item] : runtimes) {
  if(item.engine) item.engine->close();
  [item.host removeFromSuperview];
 }
 runtimes.clear();
 [self.tabIcons removeAllObjects];

 // Step 2: Set current space ID and persist.
 [self rememberOmniboxDraft]; self.omniboxDraftTab=0;
 self.spacesManager.currentSpaceId = newSpaceId;
 [self.spacesManager saveSpaces];

 // Step 3: Restore incoming Space tab groups first, then tabs.
 model = slate::TabModel();
 std::map<std::string, std::string> groupIdMap;
 NSArray* incomingGroups = self.spacesManager.parkedGroups[newSpaceId];
 if([incomingGroups isKindOfClass:NSArray.class]) {
  for(NSDictionary* gd in incomingGroups) {
   if(![gd isKindOfClass:NSDictionary.class]) continue;
   NSString* oldGid = [gd[@"id"] isKindOfClass:NSString.class] ? gd[@"id"] : @"";
   NSString* gTitle = [gd[@"title"] isKindOfClass:NSString.class] ? gd[@"title"] : @"Group";
   NSString* gColor = [gd[@"color"] isKindOfClass:NSString.class] ? gd[@"color"] : @"";
   const BOOL collapsed = [gd[@"collapsed"] boolValue];
   try {
    std::string newGid = model.add_group(gTitle.UTF8String);
    if(collapsed) model.set_group_collapsed(newGid, true);
    if(gColor.length) model.set_group_color(newGid, gColor.UTF8String);
    if(oldGid.length) groupIdMap[oldGid.UTF8String] = newGid;
   } catch(...) {}
  }
 }

 NSArray* incoming = self.spacesManager.parkedTabs[newSpaceId];
 TabId selectedId = 0;
 if(incoming && incoming.count > 0) {
  for(NSDictionary* d in incoming) {
   NSString* u = d[@"url"] ?: @"about:blank";
   TabId tid = model.add(u.UTF8String);
   NSString* tit = d[@"title"];
   if(tit.length) model.update(tid, {}, tit.UTF8String);
   if([d[@"pinned"] boolValue]) model.pin(tid, true);
   if([d[@"protected"] boolValue]) model.protect(tid, true);
   if([d[@"zoom"] isKindOfClass:NSNumber.class]) model.set_zoom(tid,[d[@"zoom"] intValue]);
   if([d[@"group"] isKindOfClass:NSString.class]) {
    std::string oldGid = [d[@"group"] UTF8String];
    auto mapped = groupIdMap.find(oldGid);
    if(mapped != groupIdMap.end()) {
     model.set_tab_group(tid, mapped->second);
    }
   }
   if([d[@"selected"] boolValue]) selectedId = tid;
  }
  if(!selectedId && !model.tabs().empty()) selectedId = model.tabs().front().id;
 } else {
  selectedId = model.add("about:blank");
 }

 if(selectedId) model.select(selectedId);
 // Tab IDs are local to a space. Never carry a split pair into another model.
 workspace.clear_all();
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 {
  WKWebsiteDataStore* newStore=[self.spacesManager dataStoreForSpace:[self.spacesManager currentSpace]];
  slate::WarmSpareWebView((__bridge void*)newStore);
 }

 // Step 4 & 5: Sync downloads folder, per-space chrome accent, Space UI, and active tab.
 [self refreshSpacesUI];
 if(self.chatPanel) {
  SlateSpace* curSpace = [self.spacesManager currentSpace];
  [self.chatPanel syncDataStore:[self.spacesManager dataStoreForSpace:curSpace]];
 }
 [self activateTab:model.selected()];
 self.suppressNextListMotion = YES;
 [self refresh];
 self.suppressNextListMotion = NO;
 [self scheduleSave];

 // Horizontal spring slide transition on sidebar tab lists (continuing seamlessly from live swipe offset).
 const CGFloat commitOffset = self.spaceSwipeCommitOffset;
 self.spaceSwipeCommitOffset = 0.0;
 if(animatePager && self.sidebar.layer) {
  const CGFloat sideW = NSWidth(self.sidebar.bounds);
  const CGFloat dx = slideDir * sideW;
  auto animateIncoming = ^(NSView* view) {
   if(!view || !view.layer || view.hidden) return;
   [view.layer removeAnimationForKey:@"slateSpaceSnapBack"];
   view.layer.transform = CATransform3DIdentity;
   CASpringAnimation* anim = ArdiaSpringAnimation(@"transform.translation.x", 0.25, 0.92);
   anim.fromValue = @(commitOffset + dx);
   anim.toValue = @(0.0);
   [view.layer addAnimation:anim forKey:@"slateSpaceSlideIn"];
  };
  auto animateOutgoing = ^(NSImage* img, NSRect frame) {
   if(!img || NSWidth(frame) < 1 || NSHeight(frame) < 1) return;
   CALayer* ghost = [CALayer layer];
   ghost.frame = frame;
   ghost.contents = [img layerContentsForContentsScale:self.window.backingScaleFactor ?: 2.0];
   ghost.contentsGravity = kCAGravityResize;
   [self.sidebar.layer addSublayer:ghost];
   CASpringAnimation* move = ArdiaSpringAnimation(@"transform.translation.x", 0.25, 0.92);
   move.fromValue = @(commitOffset);
   move.toValue = @(-dx);
   move.fillMode = kCAFillModeForwards;
   move.removedOnCompletion = NO;
   CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
   fade.fromValue = @1.0;
   fade.toValue = @0.0;
   fade.duration = 0.20;
   fade.timingFunction = ArdiaCurveCssEaseOut();
   fade.fillMode = kCAFillModeForwards;
   fade.removedOnCompletion = NO;
   [ghost addAnimation:move forKey:@"slateSpaceSlideOut"];
   [ghost addAnimation:fade forKey:@"slateSpaceFadeOut"];
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(360LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    [ghost removeFromSuperlayer];
   });
  };
  animateOutgoing(outgoingPinnedImg, outgoingPinnedRect);
  animateOutgoing(outgoingScrollImg, outgoingScrollRect);
  animateIncoming(self.pinnedGrid);
  animateIncoming(self.sidebarScrollView);
 }
}
- (void)applySpaceSwipeVisualOffset:(CGFloat)offset {
 self.spaceSwipeOffset = offset;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 CATransform3D xform = (fabs(offset) > 0.01) ? CATransform3DMakeTranslation(offset, 0.0, 0.0) : CATransform3DIdentity;
 if(self.pinnedGrid && !self.pinnedGrid.hidden) {
  self.pinnedGrid.wantsLayer = YES;
  [self.pinnedGrid.layer removeAnimationForKey:@"slateSpaceSnapBack"];
  [self.pinnedGrid.layer removeAnimationForKey:@"slateSpaceSlideIn"];
  self.pinnedGrid.layer.transform = xform;
 }
 if(self.sidebarScrollView) {
  self.sidebarScrollView.wantsLayer = YES;
  [self.sidebarScrollView.layer removeAnimationForKey:@"slateSpaceSnapBack"];
  [self.sidebarScrollView.layer removeAnimationForKey:@"slateSpaceSlideIn"];
  self.sidebarScrollView.layer.transform = xform;
 }
 if(self.sidebarSpacePill && !self.sidebarSpacePill.hidden) {
  self.sidebarSpacePill.wantsLayer = YES;
  [self.sidebarSpacePill.layer removeAnimationForKey:@"slateSpaceSnapBack"];
  self.sidebarSpacePill.layer.transform = (fabs(offset) > 0.01)
   ? CATransform3DMakeTranslation(offset * 0.28, 0.0, 0.0)
   : CATransform3DIdentity;
 }
 if(!self.verticalTabs && self.tabCluster && !self.tabCluster.hidden) {
  self.tabCluster.wantsLayer = YES;
  [self.tabCluster.layer removeAnimationForKey:@"slateSpaceSnapBack"];
  self.tabCluster.layer.transform = xform;
 }
 [CATransaction commit];
}
- (void)resetSpaceSwipeVisualsAnimated:(BOOL)animated {
 const CGFloat fromOffset = self.spaceSwipeOffset;
 self.spaceSwipeState = 0;
 self.spaceSwipeAccumX = 0.0;
 self.spaceSwipeAccumY = 0.0;
 self.spaceSwipeOffset = 0.0;
 self.spaceSwipeVelocity = 0.0;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 if(self.pinnedGrid.layer) self.pinnedGrid.layer.transform = CATransform3DIdentity;
 if(self.sidebarScrollView.layer) self.sidebarScrollView.layer.transform = CATransform3DIdentity;
 if(self.sidebarSpacePill.layer) self.sidebarSpacePill.layer.transform = CATransform3DIdentity;
 if(self.tabCluster.layer) self.tabCluster.layer.transform = CATransform3DIdentity;
 [CATransaction commit];
 if(!animated || ArdiaReduceMotion() || fabs(fromOffset) < 0.5) return;
 auto snapBack = ^(NSView* v, CGFloat startX) {
  if(!v || !v.layer || v.hidden) return;
  CASpringAnimation* anim = ArdiaSpringAnimation(@"transform.translation.x", 0.24, 0.90);
  anim.fromValue = @(startX);
  anim.toValue = @(0.0);
  [v.layer addAnimation:anim forKey:@"slateSpaceSnapBack"];
 };
 snapBack(self.pinnedGrid, fromOffset);
 snapBack(self.sidebarScrollView, fromOffset);
 snapBack(self.sidebarSpacePill, fromOffset * 0.28);
 if(!self.verticalTabs) snapBack(self.tabCluster, fromOffset);
}
- (void)resetSpaceSwipeHistory {
 _spaceSwipeHistCount = 0;
 _spaceSwipeDetent = 0;
}
- (void)recordSpaceSwipeOffset:(CGFloat)offset atTime:(NSTimeInterval)timestamp {
 const NSTimeInterval t = (_spaceSwipeHistCount > 0 && timestamp < _spaceSwipeHistTime[_spaceSwipeHistCount - 1])
  ? _spaceSwipeHistTime[_spaceSwipeHistCount - 1]
  : timestamp;
 // Prune samples older than 100 ms.
 int keep = 0;
 for(int i = 0; i < _spaceSwipeHistCount; ++i) {
  if(t - _spaceSwipeHistTime[i] <= 0.10) {
   _spaceSwipeHistTime[keep] = _spaceSwipeHistTime[i];
   _spaceSwipeHistOffset[keep] = _spaceSwipeHistOffset[i];
   ++keep;
  }
 }
 if(keep >= 24) {
  memmove(_spaceSwipeHistTime, _spaceSwipeHistTime + 1, sizeof(NSTimeInterval) * 23);
  memmove(_spaceSwipeHistOffset, _spaceSwipeHistOffset + 1, sizeof(CGFloat) * 23);
  keep = 23;
 }
 _spaceSwipeHistTime[keep] = t;
 _spaceSwipeHistOffset[keep] = offset;
 _spaceSwipeHistCount = keep + 1;
}
- (CGFloat)spaceSwipeReleaseVelocityAtTime:(NSTimeInterval)timestamp {
 int first = -1;
 int last = -1;
 for(int i = 0; i < _spaceSwipeHistCount; ++i) {
  if(timestamp - _spaceSwipeHistTime[i] <= 0.10) {
   if(first < 0) first = i;
   last = i;
  }
 }
 if(first < 0) return 0.0;
 if(last <= first) {
  const NSTimeInterval dt = MAX(0.016, timestamp - _spaceSwipeHistTime[first]);
  return _spaceSwipeHistOffset[first] / dt;
 }
 const NSTimeInterval dt = _spaceSwipeHistTime[last] - _spaceSwipeHistTime[first];
 if(dt <= 0.002) {
  const NSTimeInterval span = MAX(0.016, timestamp - _spaceSwipeHistTime[first]);
  return (_spaceSwipeHistOffset[last] - _spaceSwipeHistOffset[first]) / span;
 }
 return (_spaceSwipeHistOffset[last] - _spaceSwipeHistOffset[first]) / dt;
}
- (NSEvent*)handleSidebarScrollEvent:(NSEvent*)event {
 if(self.quitting || !self.spacesManager || self.spacesManager.spaces.count < 2) return event;
 const NSEventPhase phase = event.phase;
 const NSEventPhase momentum = event.momentumPhase;

 // Discrete horizontal mouse wheel (no touch phase or momentum phase).
 if(phase == NSEventPhaseNone && momentum == NSEventPhaseNone) {
  const CGFloat dx = event.scrollingDeltaX;
  const CGFloat dy = event.scrollingDeltaY;
  if(fabs(dx) > fabs(dy) * 1.15 && fabs(dx) > 0.25) {
   const NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
   if(now - self.lastSpaceSwipeAt >= 0.25) {
    self.lastSpaceSwipeAt = now;
    NSInteger cur = [self.spacesManager indexOfSpace:self.spacesManager.currentSpaceId];
    if(dx < 0 && cur != NSNotFound && cur + 1 < (NSInteger)self.spacesManager.spaces.count) {
     [self switchSpaceToId:self.spacesManager.spaces[cur + 1].identifier];
    } else if(dx > 0 && cur != NSNotFound && cur > 0) {
     [self switchSpaceToId:self.spacesManager.spaces[cur - 1].identifier];
    }
   }
   return nil;
  }
  return event;
 }

 // Swallow post-swipe momentum events so vertical tab scrolling never jerks or re-triggers.
 if(phase == NSEventPhaseNone && momentum != NSEventPhaseNone) {
  if(self.spaceSwipeOwnMomentum) {
   if((momentum & (NSEventPhaseEnded | NSEventPhaseCancelled)) ||
      (event.timestamp - self.spaceSwipeEndedAt > 0.85)) {
    self.spaceSwipeOwnMomentum = NO;
   }
   return nil;
  }
  return event;
 }

 self.spaceSwipeOwnMomentum = NO;

 if(phase & NSEventPhaseMayBegin) {
  if(self.spaceSwipeState == 2) [self resetSpaceSwipeVisualsAnimated:YES];
  self.spaceSwipeState = 0;
  self.spaceSwipeAccumX = 0.0;
  self.spaceSwipeAccumY = 0.0;
  self.spaceSwipeVelocity = 0.0;
  [self resetSpaceSwipeHistory];
  return event;
 }

 if(phase & (NSEventPhaseEnded | NSEventPhaseCancelled)) {
  if(self.spaceSwipeState == 2) {
   self.spaceSwipeOwnMomentum = YES;
   self.spaceSwipeEndedAt = event.timestamp;
   const BOOL cancelled = (phase & NSEventPhaseCancelled) != 0;
   const CGFloat sideW = MAX(120.0, NSWidth(self.sidebar.bounds));
   const CGFloat offset = self.spaceSwipeOffset;
   const CGFloat vel = [self spaceSwipeReleaseVelocityAtTime:event.timestamp];
   const NSInteger curIdx = [self.spacesManager indexOfSpace:self.spacesManager.currentSpaceId];
   const NSInteger count = (NSInteger)self.spacesManager.spaces.count;

   NSInteger targetIdx = curIdx;
   if(!cancelled && curIdx != NSNotFound) {
    const BOOL isFlick = fabs(vel) >= 5.0;
    if(isFlick) {
     // Negative velocity/offset moves content left (revealing the next Space on the right).
     // Positive velocity/offset moves content right (revealing the previous Space on the left).
     if(vel < 0.0 && curIdx + 1 < count) targetIdx = curIdx + 1;
     else if(vel > 0.0 && curIdx > 0) targetIdx = curIdx - 1;
    } else if(fabs(offset) >= sideW * 0.35) {
     if(offset < 0.0 && curIdx + 1 < count) targetIdx = curIdx + 1;
     else if(offset > 0.0 && curIdx > 0) targetIdx = curIdx - 1;
    }
   }

   [self resetSpaceSwipeHistory];
   if(targetIdx != NSNotFound && targetIdx != curIdx && targetIdx >= 0 && targetIdx < count) {
    NSString* targetSpaceId = self.spacesManager.spaces[targetIdx].identifier;
    // Reset transform right before switchSpaceToId captures clean outgoing snapshots,
    // then continue the spring seamlessly from `offset`.
    self.spaceSwipeCommitOffset = offset;
    [self resetSpaceSwipeVisualsAnimated:NO];
    [self switchSpaceToId:targetSpaceId];
   } else {
    [self resetSpaceSwipeVisualsAnimated:YES];
   }
   return nil;
  }
  self.spaceSwipeState = 0;
  self.spaceSwipeAccumX = 0.0;
  self.spaceSwipeAccumY = 0.0;
  self.spaceSwipeVelocity = 0.0;
  [self resetSpaceSwipeHistory];
  return event;
 }

 // NSEventPhaseBegan / NSEventPhaseChanged / NSEventPhaseStationary
 if(phase & NSEventPhaseBegan) {
  self.spaceSwipeState = 1; // Pending axis lock
  self.spaceSwipeAccumX = 0.0;
  self.spaceSwipeAccumY = 0.0;
  self.spaceSwipeOffset = 0.0;
  self.spaceSwipeVelocity = 0.0;
  self.spaceSwipeLastTime = event.timestamp;
  [self resetSpaceSwipeHistory];
  if(event.scrollingDeltaX == 0.0 && event.scrollingDeltaY == 0.0) {
   return event;
  }
 }

 if(self.spaceSwipeState == 3) return event; // Vertical scroll owns this gesture
 if(self.spaceSwipeState == 0) {
  self.spaceSwipeState = 1;
  self.spaceSwipeAccumX = 0.0;
  self.spaceSwipeAccumY = 0.0;
  self.spaceSwipeOffset = 0.0;
  self.spaceSwipeVelocity = 0.0;
  self.spaceSwipeLastTime = event.timestamp;
  [self resetSpaceSwipeHistory];
 }

 const CGFloat dx = event.scrollingDeltaX;
 const CGFloat dy = event.scrollingDeltaY;
 self.spaceSwipeAccumX += dx;
 self.spaceSwipeAccumY += dy;
 self.spaceSwipeLastTime = event.timestamp;

 if(self.spaceSwipeState == 1) {
  // Reject into vertical scrolling if vertical motion clearly dominates.
  if(fabs(self.spaceSwipeAccumY) >= 12.0 && 2.0 * fabs(self.spaceSwipeAccumX) < fabs(self.spaceSwipeAccumY)) {
   self.spaceSwipeState = 3;
   return event;
  }
  // Lock into horizontal Space swipe on the first clear horizontal motion.
  if(self.spaceSwipeAccumX != 0.0 && 1.5 * fabs(self.spaceSwipeAccumX) >= fabs(self.spaceSwipeAccumY)) {
   self.spaceSwipeState = 2;
   [self recordSpaceSwipeOffset:0.0 atTime:event.timestamp];
  } else {
   return event;
  }
 }

 if(self.spaceSwipeState == 2) {
  const CGFloat sideW = MAX(120.0, NSWidth(self.sidebar.bounds));
  const NSInteger curIdx = [self.spacesManager indexOfSpace:self.spacesManager.currentSpaceId];
  const NSInteger count = (NSInteger)self.spacesManager.spaces.count;
  const BOOL canGoPrev = (curIdx != NSNotFound && curIdx > 0);
  const BOOL canGoNext = (curIdx != NSNotFound && curIdx + 1 < count);

  const CGFloat raw = self.spaceSwipeAccumX * 0.50;
  CGFloat visual = raw;
  const BOOL pastEdge = (raw > 0.0 && !canGoPrev) || (raw < 0.0 && !canGoNext);
  if(pastEdge) {
   const CGFloat dim = 255.0;
   const CGFloat absRaw = fabs(raw);
   const CGFloat band = (1.0 - 1.0 / (absRaw * 0.15 / dim + 1.0)) * dim;
   visual = (raw >= 0.0) ? band : -band;
  } else {
   const CGFloat maxDrag = sideW * 0.90;
   if(visual > maxDrag) visual = maxDrag;
   if(visual < -maxDrag) visual = -maxDrag;
  }

  [self recordSpaceSwipeOffset:visual atTime:event.timestamp];
  [self applySpaceSwipeVisualOffset:visual];

  // Subtle alignment haptic when crossing midpoint during a drag to a valid neighbor Space.
  int nextDetent = 0;
  if(!pastEdge && fabs(visual) >= sideW * 0.42) {
   nextDetent = (visual < 0.0) ? 1 : -1;
  }
  if(nextDetent != _spaceSwipeDetent) {
   _spaceSwipeDetent = nextDetent;
   [[NSHapticFeedbackManager defaultPerformer] performFeedbackPattern:NSHapticFeedbackPatternAlignment
                                                      performanceTime:NSHapticFeedbackPerformanceTimeNow];
  }
  return nil;
 }

 return event;
}
- (void)sidebarSpacePillClicked:(id)sender {
 (void)sender;
 if(self.sidebarSpacePill) [self showSpaceMenuForButton:self.sidebarSpacePill];
}
- (void)appendActionsForSpace:(SlateSpace*)target toMenu:(NSMenu*)menu {
 if(!target || !menu) return;
 NSString* targetId = target.identifier;
 NSArray<SlateSpace*>* spaces = self.spacesManager.spaces;

 NSString* renTitle = [NSString stringWithFormat:@"Rename “%@”…", target.name];
 NSMenuItem* renItem = [menu addItemWithTitle:renTitle action:@selector(renameSpaceItem:) keyEquivalent:@""];
 renItem.target = self;
 renItem.representedObject = targetId;

 NSMenu* iconSub = [[NSMenu alloc] initWithTitle:@"Icon"];
 NSArray<NSString*>* icons = [SlateSpacesManager availableIcons];
 NSArray<NSString*>* iconNames = [SlateSpacesManager availableIconNames];
 for(NSUInteger i = 0; i < icons.count; ++i) {
  NSString* sym = icons[i];
  NSString* symName = (i < iconNames.count) ? iconNames[i] : sym;
  NSMenuItem* iItem = [iconSub addItemWithTitle:symName action:@selector(selectSpaceIconItem:) keyEquivalent:@""];
  iItem.target = self;
  iItem.representedObject = @{@"space": targetId, @"icon": sym};
  if(@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
   iItem.image = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:symName] imageWithSymbolConfiguration:cfg];
  }
  iItem.state = [target.symbol isEqualToString:sym] ? NSControlStateValueOn : NSControlStateValueOff;
 }
 NSMenuItem* iconItem = [menu addItemWithTitle:@"Icon" action:nil keyEquivalent:@""];
 iconItem.submenu = iconSub;

 NSMenu* colorSub = [[NSMenu alloc] initWithTitle:@"Accent"];
 NSArray<NSDictionary*>* presets = [SlateSpacesManager accentPresets];
 for(NSDictionary* p in presets) {
  NSString* aid = p[@"id"];
  NSString* title = p[@"title"];
  NSColor* swatchCol = p[@"color"];
  NSMenuItem* cItem = [colorSub addItemWithTitle:title action:@selector(selectSpaceAccentItem:) keyEquivalent:@""];
  cItem.target = self;
  cItem.representedObject = @{@"space": targetId, @"accent": aid};
  cItem.image = AccentSwatch(swatchCol);
  cItem.state = [target.accentId isEqualToString:aid] ? NSControlStateValueOn : NSControlStateValueOff;
 }
 NSMenuItem* colorItem = [menu addItemWithTitle:@"Accent" action:nil keyEquivalent:@""];
 colorItem.submenu = colorSub;

 [menu addItem:[NSMenuItem separatorItem]];

 NSString* dlTitle = target.downloads.length
  ? [NSString stringWithFormat:@"Downloads to “%@”…", [NSURL fileURLWithPath:target.downloads].lastPathComponent]
  : @"Downloads Folder…";
 NSMenuItem* dlItem = [menu addItemWithTitle:dlTitle action:@selector(chooseSpaceDownloadsItem:) keyEquivalent:@""];
 dlItem.target = self;
 dlItem.representedObject = targetId;

 if(target.downloads.length) {
  NSMenuItem* resetDl = [menu addItemWithTitle:@"Use Default Downloads Folder" action:@selector(resetSpaceDownloadsItem:) keyEquivalent:@""];
  resetDl.target = self;
  resetDl.representedObject = targetId;
 }

 NSMenuItem* settingsItem = [menu addItemWithTitle:@"Space Settings…" action:@selector(openSpaceSettingsForItem:) keyEquivalent:@""];
 settingsItem.target = self;
 settingsItem.representedObject = targetId;

 NSInteger idx = [self.spacesManager indexOfSpace:targetId];
 if(idx > 0 || idx < (NSInteger)spaces.count - 1) {
  [menu addItem:[NSMenuItem separatorItem]];
 }
 if(idx > 0) {
  NSMenuItem* leftItem = [menu addItemWithTitle:@"Move Left" action:@selector(moveSpaceLeftItem:) keyEquivalent:@""];
  leftItem.target = self;
  leftItem.representedObject = targetId;
 }
 if(idx < (NSInteger)spaces.count - 1) {
  NSMenuItem* rightItem = [menu addItemWithTitle:@"Move Right" action:@selector(moveSpaceRightItem:) keyEquivalent:@""];
  rightItem.target = self;
  rightItem.representedObject = targetId;
 }

 if(!target.isFirst) {
  [menu addItem:[NSMenuItem separatorItem]];
  NSString* delTitle = [NSString stringWithFormat:@"Delete “%@”…", target.name];
  NSMenuItem* delItem = [menu addItemWithTitle:delTitle action:@selector(deleteSpaceItem:) keyEquivalent:@""];
  delItem.target = self;
  delItem.representedObject = targetId;
 }
}
- (void)showSpaceMenuForSpaceId:(NSString*)spaceId fromView:(NSView*)view {
 if(!view) return;
 SlateSpace* target = [self.spacesManager spaceForIdentifier:spaceId] ?: self.spacesManager.currentSpace;
 if(!target) {
  [self showSpaceMenuForButton:view];
  return;
 }
 NSMenu* menu = [[NSMenu alloc] initWithTitle:target.name ?: @"Space"];
 if(![target.identifier isEqualToString:self.spacesManager.currentSpaceId]) {
  NSString* swTitle = [NSString stringWithFormat:@"Switch to “%@”", target.name];
  NSMenuItem* swItem = [menu addItemWithTitle:swTitle action:@selector(selectSpaceItem:) keyEquivalent:@""];
  swItem.target = self;
  swItem.representedObject = target.identifier;
  [menu addItem:[NSMenuItem separatorItem]];
 }
 [self appendActionsForSpace:target toMenu:menu];
 NSPoint pt = [view convertPoint:NSMakePoint(0, NSHeight(view.bounds) + 4) toView:nil];
 [menu popUpMenuPositioningItem:nil atLocation:pt inView:view.window.contentView];
}
- (void)updateSidebarSpacePill {
 if(!self.sidebarSpacePill) return;
 const BOOL rail = [self sidebarIconRail];
 NSArray<SlateSpace*>* spaces = self.spacesManager.spaces;
 SlateSpace* cur = self.spacesManager.currentSpace;
 const BOOL show = !rail && spaces.count >= 2 && cur != nil;
 self.sidebarSpacePill.hidden = !show;
 if(!show) return;
 NSColor* ink = self.accentInk ?: NSColor.labelColor;
 NSColor* dotColor = [SlateSpacesManager swatchColorForAccentId:cur.accentId hex:cur.accentHex];
 if([self.sidebarSpacePill isKindOfClass:SlateSpacePillButton.class]) {
  [(SlateSpacePillButton*)self.sidebarSpacePill configureWithName:cur.name ?: @"Space" icon:cur.icon dotColor:dotColor ink:ink];
 }
 self.sidebarSpacePill.toolTip = [NSString stringWithFormat:@"%@ — click to switch Spaces (⌃1–⌃9), right-click to customize", cur.name ?: @"Space"];
}

- (void)switchSpaceAtIndex:(NSInteger)index {
 if(index >= 0 && index < (NSInteger)self.spacesManager.spaces.count) {
  [self switchSpaceToId:self.spacesManager.spaces[index].identifier];
 }
}

- (void)switchNextSpace {
 NSInteger cur = [self.spacesManager indexOfSpace:self.spacesManager.currentSpaceId];
 if(cur != NSNotFound) {
  if(cur + 1 < (NSInteger)self.spacesManager.spaces.count) {
   [self switchSpaceToId:self.spacesManager.spaces[cur + 1].identifier];
  } else {
   [self askNewSpace:nil];
  }
 }
}

- (void)switchPreviousSpace {
 NSInteger cur = [self.spacesManager indexOfSpace:self.spacesManager.currentSpaceId];
 if(cur != NSNotFound && cur > 0) {
  [self switchSpaceToId:self.spacesManager.spaces[cur - 1].identifier];
 }
}

- (void)selectSpaceItem:(NSMenuItem*)sender {
 if([sender isKindOfClass:NSMenuItem.class]) {
  NSString* sId = sender.representedObject;
  if([sId isKindOfClass:NSString.class]) {
   [self switchSpaceToId:sId];
  }
 }
}

- (void)rebuildSpacesMenu {
 if(!self.spacesMenu) return;
 [self.spacesMenu removeAllItems];
 NSArray<SlateSpace*>* spaces = self.spacesManager.spaces;
 NSString* curId = self.spacesManager.currentSpaceId;
 for(NSInteger i = 0; i < (NSInteger)spaces.count; ++i) {
  SlateSpace* s = spaces[i];
  NSString* key = (i < 9) ? [NSString stringWithFormat:@"%ld", (long)(i + 1)] : @"";
  NSMenuItem* item = [self.spacesMenu addItemWithTitle:s.name action:@selector(selectSpaceItem:) keyEquivalent:key];
  item.target = self;
  item.representedObject = s.identifier;
  if(key.length) item.keyEquivalentModifierMask = NSEventModifierFlagControl;
  if(@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium];
   item.image = [[NSImage imageWithSystemSymbolName:s.symbol accessibilityDescription:s.name] imageWithSymbolConfiguration:cfg];
  }
  item.state = [s.identifier isEqualToString:curId] ? NSControlStateValueOn : NSControlStateValueOff;
 }
 [self.spacesMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* nextSp = [self.spacesMenu addItemWithTitle:@"Next Space" action:@selector(switchNextSpace) keyEquivalent:@"}"];
 nextSp.keyEquivalentModifierMask = NSEventModifierFlagControl;
 nextSp.target = self;
 NSMenuItem* prevSp = [self.spacesMenu addItemWithTitle:@"Previous Space" action:@selector(switchPreviousSpace) keyEquivalent:@"{"];
 prevSp.keyEquivalentModifierMask = NSEventModifierFlagControl;
 prevSp.target = self;
 [self.spacesMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* newSp = [self.spacesMenu addItemWithTitle:@"New Space…" action:@selector(askNewSpace:) keyEquivalent:@"n"];
 newSp.keyEquivalentModifierMask = NSEventModifierFlagControl;
 newSp.target = self;
 NSMenuItem* manageSp = [self.spacesMenu addItemWithTitle:@"Manage Spaces…" action:@selector(openSpaceSettingsForItem:) keyEquivalent:@""];
 manageSp.target = self;
 manageSp.representedObject = curId;
}

- (void)showSpaceMenuForButton:(NSView*)button {
 NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Spaces"];
 NSArray<SlateSpace*>* spaces = self.spacesManager.spaces;
 NSString* curId = self.spacesManager.currentSpaceId;

 for(NSInteger i = 0; i < (NSInteger)spaces.count; ++i) {
  SlateSpace* s = spaces[i];
  NSString* key = (i < 9) ? [NSString stringWithFormat:@"%ld", (long)(i + 1)] : @"";
  NSMenuItem* item = [menu addItemWithTitle:s.name action:@selector(selectSpaceItem:) keyEquivalent:key];
  item.target = self;
  item.representedObject = s.identifier;
  if(key.length) item.keyEquivalentModifierMask = NSEventModifierFlagControl;
  if(@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightMedium];
   item.image = [[NSImage imageWithSystemSymbolName:s.symbol accessibilityDescription:s.name] imageWithSymbolConfiguration:cfg];
  }
  item.state = [s.identifier isEqualToString:curId] ? NSControlStateValueOn : NSControlStateValueOff;
 }

 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* newItem = [menu addItemWithTitle:@"New Space…" action:@selector(askNewSpace:) keyEquivalent:@""];
 newItem.target = self;

 SlateSpace* cur = self.spacesManager.currentSpace;
 if(cur) {
  [menu addItem:[NSMenuItem separatorItem]];
  [self appendActionsForSpace:cur toMenu:menu];
 }

 NSPoint pt = [button convertPoint:NSMakePoint(0, NSHeight(button.bounds) + 4) toView:nil];
 [menu popUpMenuPositioningItem:nil atLocation:pt inView:button.window.contentView];
}

- (void)spaceBadgeClicked:(id)sender {
 (void)sender;
 if(self.spaceBadgeButton) [self showSpaceMenuForButton:self.spaceBadgeButton];
}

- (void)updateSpaceBadge {
 if(!self.spaceBadgeButton) return;
 SlateSpace* curSpace = [self.spacesManager currentSpace];
 if(!curSpace) return;
 NSString* letter = curSpace.name.length ? [[curSpace.name substringToIndex:1] uppercaseString] : @"S";
 NSDictionary* attrs = @{
  NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightBold],
  NSForegroundColorAttributeName: NSColor.whiteColor
 };
 NSAttributedString* attrTitle = [[NSAttributedString alloc] initWithString:letter attributes:attrs];
 self.spaceBadgeButton.attributedTitle = attrTitle;
 self.spaceBadgeButton.toolTip = [NSString stringWithFormat:@"%@ — ⌃1–⌃9 to switch", curSpace.name];
 NSColor* bg = [SlateSpacesManager swatchColorForAccentId:curSpace.accentId hex:curSpace.accentHex];
 self.spaceBadgeButton.layer.backgroundColor = bg.CGColor;
}

- (void)askNewSpace:(id)sender {
 (void)sender;
 SlateNewSpaceSheet* sheet = [[SlateNewSpaceSheet alloc] initWithSpacesManager:self.spacesManager];
 __weak SlateDelegate* weakSelf = self;
 sheet.onCreate = ^(NSString* name, NSString* icon, NSString* accentId, BOOL sharesSignIns, NSString* shareSpaceId) {
  SlateDelegate* s = weakSelf;
  if(!s) return;
  SlateSpace* created = [s.spacesManager addSpaceNamed:name
                                                  icon:icon
                                              accentId:accentId
                                         sharesSignIns:sharesSignIns
                                  shareDataWithSpaceId:shareSpaceId];
  if(created) {
   [s switchSpaceToId:created.identifier];
  }
 };
 [self.window beginSheet:sheet completionHandler:^(NSModalResponse resp) {
  (void)resp;
 }];
}

- (void)renameSpaceWithId:(NSString*)spaceId {
 SlateSpace* target = [self.spacesManager spaceForIdentifier:spaceId] ?: self.spacesManager.currentSpace;
 if(!target) return;
 NSAlert* alert = [[NSAlert alloc] init];
 alert.messageText = @"Rename Space";
 NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)];
 field.stringValue = target.name ?: @"";
 alert.accessoryView = field;
 [alert addButtonWithTitle:@"Rename"];
 [alert addButtonWithTitle:@"Cancel"];
 alert.window.initialFirstResponder = field;

 [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse resp) {
  if(resp != NSAlertFirstButtonReturn) return;
  NSString* name = [field.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if(name.length) {
   [self.spacesManager renameSpace:target.identifier toName:name];
   [self refreshSpacesUI];
  }
 }];
}
- (void)renameSpaceItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 [self renameSpaceWithId:spaceId];
}
- (void)renameCurrentSpace:(id)sender {
 (void)sender;
 [self renameSpaceWithId:self.spacesManager.currentSpaceId];
}

- (void)selectSpaceIconItem:(NSMenuItem*)sender {
 NSString* spaceId = self.spacesManager.currentSpaceId;
 NSString* icon = nil;
 if([sender.representedObject isKindOfClass:NSDictionary.class]) {
  NSDictionary* info = sender.representedObject;
  spaceId = info[@"space"] ?: spaceId;
  icon = info[@"icon"];
 } else if([sender.representedObject isKindOfClass:NSString.class]) {
  icon = sender.representedObject;
 }
 if(spaceId.length && icon.length) {
  [self.spacesManager setSpaceIcon:spaceId icon:icon];
  [self refreshSpacesUI];
 }
}
- (void)selectSpaceAccentItem:(NSMenuItem*)sender {
 NSDictionary* info = [sender.representedObject isKindOfClass:NSDictionary.class] ? sender.representedObject : nil;
 NSString* spaceId = info[@"space"];
 NSString* accentId = info[@"accent"];
 if(spaceId.length && accentId.length) {
  [self.spacesManager setSpaceAccent:spaceId accentId:accentId hex:@"" hex2:@""];
  [self refreshSpacesUI];
 }
}
- (void)openSpaceSettingsForItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 [[SlateSettingsPanel sharedPanel] showForSlateDelegate:self spaceId:spaceId];
}

- (void)moveSpaceLeftItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 NSInteger idx = [self.spacesManager indexOfSpace:spaceId];
 if(idx > 0) {
  [self.spacesManager moveSpace:spaceId toIndex:idx - 1];
  [self refreshSpacesUI];
 }
}
- (void)moveSpaceRightItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 NSInteger idx = [self.spacesManager indexOfSpace:spaceId];
 if(idx != NSNotFound && idx < (NSInteger)self.spacesManager.spaces.count - 1) {
  [self.spacesManager moveSpace:spaceId toIndex:idx + 1];
  [self refreshSpacesUI];
 }
}
- (void)moveCurrentSpaceLeft:(id)sender {
 (void)sender;
 NSString* spaceId = self.spacesManager.currentSpaceId;
 NSInteger idx = [self.spacesManager indexOfSpace:spaceId];
 if(idx > 0) {
  [self.spacesManager moveSpace:spaceId toIndex:idx - 1];
  [self refreshSpacesUI];
 }
}
- (void)moveCurrentSpaceRight:(id)sender {
 (void)sender;
 NSString* spaceId = self.spacesManager.currentSpaceId;
 NSInteger idx = [self.spacesManager indexOfSpace:spaceId];
 if(idx != NSNotFound && idx < (NSInteger)self.spacesManager.spaces.count - 1) {
  [self.spacesManager moveSpace:spaceId toIndex:idx + 1];
  [self refreshSpacesUI];
 }
}

- (void)chooseSpaceDownloadsItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 SlateSpace* target = [self.spacesManager spaceForIdentifier:spaceId];
 if(!target) return;
 NSOpenPanel* panel = [NSOpenPanel openPanel];
 panel.canChooseDirectories = YES;
 panel.canChooseFiles = NO;
 panel.canCreateDirectories = YES;
 panel.prompt = @"Use for This Space";
 panel.message = [NSString stringWithFormat:@"Downloads in “%@” will save here.", target.name ?: @"Space"];
 [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse resp) {
  if(resp == NSModalResponseOK && panel.URL) {
   [self.spacesManager setSpaceDownloads:target.identifier folder:panel.URL.path];
   [self syncDownloadsDirectoryForCurrentSpace];
  }
 }];
}
- (void)chooseSpaceDownloads:(id)sender {
 (void)sender;
 NSMenuItem* dummy = [[NSMenuItem alloc] init];
 dummy.representedObject = self.spacesManager.currentSpaceId;
 [self chooseSpaceDownloadsItem:dummy];
}

- (void)resetSpaceDownloadsItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 if(!spaceId.length) return;
 [self.spacesManager setSpaceDownloads:spaceId folder:nil];
 [self syncDownloadsDirectoryForCurrentSpace];
}
- (void)resetSpaceDownloads:(id)sender {
 (void)sender;
 [self.spacesManager setSpaceDownloads:self.spacesManager.currentSpaceId folder:nil];
 [self syncDownloadsDirectoryForCurrentSpace];
}

- (void)deleteSpaceWithId:(NSString*)spaceId {
 SlateSpace* target = [self.spacesManager spaceForIdentifier:spaceId];
 if(!target || target.isFirst) return;
 NSAlert* alert = [[NSAlert alloc] init];
 alert.messageText = [NSString stringWithFormat:@"Delete “%@”?", target.name];
 NSArray<SlateSpace*>* sharing = [self.spacesManager spacesSharingDataWith:target.identifier];
 if([self.spacesManager spaceHasIsolatedStore:target] && sharing.count == 0) {
  alert.informativeText = @"Its tabs will close and its isolated cookies and sign-ins will be erased from this Mac. History and bookmarks stay.";
 } else {
  alert.informativeText = @"Its tabs will close. Shared cookies and sign-ins used by other Spaces stay intact.";
 }
 NSButton* delBtn = [alert addButtonWithTitle:@"Delete Space"];
 [delBtn setHasDestructiveAction:YES];
 [alert addButtonWithTitle:@"Cancel"];

 [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse resp) {
  if(resp == NSAlertFirstButtonReturn) {
   NSString* delId = target.identifier;
   if([delId isEqualToString:self.spacesManager.currentSpaceId]) {
    [self switchSpaceToId:[SlateSpace firstSpaceIdentifier]];
   }
   [self.spacesManager deleteSpace:delId];
   [self refreshSpacesUI];
  }
 }];
}
- (void)deleteSpaceItem:(NSMenuItem*)sender {
 NSString* spaceId = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : self.spacesManager.currentSpaceId;
 [self deleteSpaceWithId:spaceId];
}
- (void)deleteCurrentSpace:(id)sender {
 (void)sender;
 [self deleteSpaceWithId:self.spacesManager.currentSpaceId];
}
- (void)layoutOmnibox {
 const auto* tab=model.find(model.selected());
 const BOOL isIncog=tab && tab->incognito;
 // On the new tab page, the omnibox is always hidden — the center search bar is used instead.
 const BOOL show=!self.quitting && tab && tab->url!="about:blank" && !model.closing(tab->id);
 self.omnibox.hidden=!show;
 self.stealthBadge.hidden=!isIncog;
 if(isIncog) {
  const BOOL vpnOn = [SlatePrivacySecurity isIncognitoTunnelActive];
  NSString* label = vpnOn ? @"Private · VPN" : @"Private";
  self.stealthBadge.layer.backgroundColor = vpnOn
    ? [ColorSRGB(0.14, 0.34, 0.24) colorWithAlphaComponent:0.95].CGColor
    : [ColorSRGB(0.36, 0.26, 0.68) colorWithAlphaComponent:0.95].CGColor;
  self.stealthBadge.layer.borderColor = vpnOn
    ? [ColorSRGB(0.35, 0.80, 0.55) colorWithAlphaComponent:0.75].CGColor
    : [ColorSRGB(0.66, 0.56, 1.0) colorWithAlphaComponent:0.75].CGColor;
  self.stealthBadge.attributedTitle = [[NSAttributedString alloc] initWithString:label attributes:@{
   NSFontAttributeName:[NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold],
   NSForegroundColorAttributeName:[NSColor colorWithCalibratedWhite:0.98 alpha:1.0]
  }];
  self.stealthBadgeWidth.constant = vpnOn ? 92 : 58;
 } else {
  self.stealthBadgeWidth.constant = 0;
 }
 const BOOL showSecurity=show;
 self.securityButton.hidden=!showSecurity;
 self.securityButtonWidth.constant=showSecurity ? 18 : 0;
 self.securityButtonLeading.constant=showSecurity ? 16 : 0;
 [self updateSecurityChrome];
 if([self.omnibox isKindOfClass:SlateOmnibox.class]) [(SlateOmnibox*)self.omnibox applyContrast];
 if(!show || !self.addressOpen) [self hideSuggestions];
}
- (void)showStealthInfo:(id)sender {
 NSAlert* alert=[[NSAlert alloc] init];
 alert.messageText=@"🕶 Untrackable Mode Active";
 alert.informativeText=
  @"This tab is browsing in full stealth mode:\n\n"
  @"• In-Memory Only: No cookies, history, or cache will ever be saved to disk.\n"
  @"• Anti-Fingerprinting: Deterministic micro-entropy neutralizes canvas & audio tracking.\n"
  @"• WebRTC Protected: Non-proxied UDP is disabled to prevent local IP leaks.\n"
  @"• Tracking Blocked: Hyperlink auditing pings and third-party referrers are blocked.\n\n"
  @"All volatile session memory is immediately wiped when incognito tabs close.";
 [alert addButtonWithTitle:@"Dismiss"];
 [alert beginSheetModalForWindow:self.window completionHandler:nil];
}
- (BOOL)eventHitsOmnibox:(NSEvent*)event {
 if(!event) return NO;
 if(event.window==self.suggestPanel || event.window==[SlateSiteCardPanel sharedPanel]) return YES;
 if(self.suggestPanel.visible) {
  NSPoint panelPoint=[self.suggestPanel.contentView convertPoint:event.locationInWindow fromView:nil];
  if(event.window==self.suggestPanel && NSPointInRect(panelPoint, self.suggestPanel.contentView.bounds)) return YES;
 }
 if([SlateSiteCardPanel isShown]) {
  NSPoint cardPoint=[[SlateSiteCardPanel sharedPanel].contentView convertPoint:event.locationInWindow fromView:nil];
  if(event.window==[SlateSiteCardPanel sharedPanel] && NSPointInRect(cardPoint, [SlateSiteCardPanel sharedPanel].contentView.bounds)) return YES;
 }
 if(self.omnibox.hidden) return NO;
 NSPoint point=[self.omnibox convertPoint:event.locationInWindow fromView:nil];
 return NSPointInRect(point, NSInsetRect(self.omnibox.bounds,-10,-10));
}
- (void)syncAddressDisplay {
 if(self.quitting || !self.address) return;
 const auto* tab=model.find(model.selected());
 if(!tab) return;
 const BOOL editing=self.addressOpen || self.address.currentEditor!=nil;
 if(editing || self.addressDirty) return;
 NSString* shown=DisplayURLForOmnibox(Text(tab->url), self.omnibox.hovered);
 if(![self.address.stringValue isEqualToString:shown]) self.address.stringValue=shown;
}
- (void)dismissOmnibox {
 [self hideSuggestions];
 [SlateSiteCardPanel hide];
 const auto* tab=model.find(model.selected());
 if(tab && tab->url=="about:blank") return;
 if(!self.addressOpen) return;
 self.addressOpen=NO;
 NSResponder* responder=self.window.firstResponder;
 if(responder==self.address || ([responder isKindOfClass:NSView.class] && [(NSView*)responder isDescendantOf:self.address]))
  [self.window makeFirstResponder:self.content];
 if(tab && !self.addressDirty) {
  self.address.stringValue=DisplayURLForOmnibox(Text(tab->url), self.omnibox.hovered);
 }
 [self layoutOmnibox];
}
- (void)dismissOmniboxIfClickOutside:(NSEvent*)event {
 if(self.quitting || !self.addressOpen) return;
 if(event.window!=self.window && event.window!=self.suggestPanel && event.window!=[SlateSiteCardPanel sharedPanel]) { [self dismissOmnibox]; return; }
 if([self eventHitsOmnibox:event]) return;
 if(!self.tabCluster.hidden) {
  NSPoint tabs=[self.tabCluster convertPoint:event.locationInWindow fromView:nil];
  if(event.window==self.window && NSPointInRect(tabs,self.tabCluster.bounds)) return;
 }
 [self dismissOmnibox];
}
- (WKWebView*)currentWebView {
 auto it=runtimes.find(model.selected());
 if(it==runtimes.end() || !it->second.host) return nil;
 for(NSView* v in it->second.host.subviews) {
  if([v isKindOfClass:WKWebView.class]) return (WKWebView*)v;
 }
 return nil;
}
- (void)updateSecurityChrome {
 if(!self.securityButton) return;
 const auto* tab=model.find(model.selected());
 if(!tab || tab->url.empty() || tab->url=="about:blank") {
  self.securityButton.hidden=YES;
  return;
 }
 NSURL* url=[NSURL URLWithString:Text(tab->url)];
 WKWebView* webView=[self currentWebView];
 if([url.scheme.lowercaseString isEqualToString:@"https"]) {
  if(webView && !webView.hasOnlySecureContent) {
   self.securityButton.image=[NSImage imageWithSystemSymbolName:@"lock.trianglebadge.exclamationmark" accessibilityDescription:@"Mixed Content"];
   self.securityButton.contentTintColor=[NSColor colorWithCalibratedRed:0.95 green:0.60 blue:0.20 alpha:1.0];
  } else {
   self.securityButton.image=[NSImage imageWithSystemSymbolName:@"lock.fill" accessibilityDescription:@"Secure Connection"] ?: [NSImage imageWithSystemSymbolName:@"lock" accessibilityDescription:@"Secure Connection"];
   self.securityButton.contentTintColor=self.barMuted ?: NSColor.secondaryLabelColor;
  }
 } else if([url.scheme.lowercaseString isEqualToString:@"http"]) {
  self.securityButton.image=[NSImage imageWithSystemSymbolName:@"lock.open" accessibilityDescription:@"Not Secure"];
  self.securityButton.contentTintColor=[NSColor colorWithCalibratedRed:0.92 green:0.26 blue:0.26 alpha:1.0];
 } else {
  self.securityButton.image=[NSImage imageWithSystemSymbolName:@"doc.text" accessibilityDescription:@"Local Document"];
  self.securityButton.contentTintColor=self.barMuted ?: NSColor.secondaryLabelColor;
 }

 if([SlateSiteCardPanel isShown]) {
  [[SlateSiteCardPanel sharedPanel] updateWithURL:url
                                            trust:webView ? webView.serverTrust : NULL
                                    secureContent:webView ? webView.hasOnlySecureContent : YES
                                             zoom:self.zoomPercent];
 }
}
- (void)updateAutofillButtonState {
 if(!self.autofillButton) return;
 if(!credentials || !SlatePasswordServices.autofillEnabled) {
  self.autofillButton.hidden = YES;
  self.autofillButtonWidth.constant = 0;
  return;
 }
 const auto* tab = model.find(model.selected());
 if(!tab || tab->incognito || tab->url.empty() || tab->url == "about:blank") {
  self.autofillButton.hidden = YES;
  self.autofillButtonWidth.constant = 0;
  return;
 }
 NSURL* url = [NSURL URLWithString:Text(tab->url)];
 if(!url || (![url.scheme.lowercaseString isEqualToString:@"https"] && ![url.host.lowercaseString isEqualToString:@"localhost"] && ![url.host.lowercaseString isEqualToString:@"127.0.0.1"])) {
  self.autofillButton.hidden = YES;
  self.autofillButtonWidth.constant = 0;
  return;
 }
 NSString* portPart = (url.port && url.port.intValue != 443 && url.port.intValue != 80) ? [NSString stringWithFormat:@":%@", url.port] : @"";
 NSString* origin = [NSString stringWithFormat:@"%@://%@%@", url.scheme.lowercaseString, url.host.lowercaseString, portPart];
 auto matches = credentials->find_for_origin(origin.UTF8String);
 if(!matches.empty()) {
  self.autofillButton.hidden = NO;
  self.autofillButtonWidth.constant = 22;
  auto rIt = runtimes.find(model.selected());
  BOOL hasForm = (rIt != runtimes.end() && rIt->second.has_sign_in);
  NSColor* activeTint = self.barInk ?: NSColor.labelColor;
  NSColor* idleTint = self.barMuted ?: NSColor.secondaryLabelColor;
  if (@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* keyCfg = [NSImageSymbolConfiguration configurationWithPointSize:12.0 weight:hasForm ? NSFontWeightMedium : NSFontWeightRegular];
   NSString* sym = hasForm ? @"key.fill" : @"key";
   self.autofillButton.image = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:@"Autofill Password"] imageWithSymbolConfiguration:keyCfg];
  }
  self.autofillButton.contentTintColor = hasForm ? activeTint : idleTint;
  self.autofillButton.toolTip = [NSString stringWithFormat:@"Autofill saved password for %@ (%s)", origin, matches[0].username.c_str()];
 } else {
  self.autofillButton.hidden = YES;
  self.autofillButtonWidth.constant = 0;
 }
}
- (void)updatePipButtonState {
 if(!self.pipButton) return;
 const auto* tab = model.find(model.selected());
 if(!tab || tab->url.empty() || tab->url == "about:blank") {
  self.pipButton.hidden = YES;
  self.pipButtonWidth.constant = 0;
  return;
 }
 auto it = runtimes.find(model.selected());
 const BOOL hasVideo = (it != runtimes.end() && (it->second.has_video || it->second.video_playing));
 const BOOL isPip = (it != runtimes.end() && it->second.pip_active) || (self.floatWindow.showing && self.floatingTabId == model.selected());
 const BOOL knownSite = slate::KnownPlayers::knows(tab->url);

 if(hasVideo || isPip || knownSite) {
  self.pipButton.hidden = NO;
  self.pipButtonWidth.constant = 26;
  if (@available(macOS 11.0, *)) {
   NSImageSymbolConfiguration* pipCfg = [NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:isPip ? NSFontWeightMedium : NSFontWeightRegular];
   NSString* symbolName = isPip ? @"pip.exit" : @"pip.enter";
   NSImage* img = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:@"Picture in Picture"];
   if(!img) img = [NSImage imageWithSystemSymbolName:@"pictureinpicture" accessibilityDescription:@"Picture in Picture"];
   self.pipButton.image = [img imageWithSymbolConfiguration:pipCfg] ?: img;
   self.pipButton.contentTintColor = isPip ? (self.barInk ?: NSColor.labelColor) : (self.barMuted ?: NSColor.secondaryLabelColor);
  }
  NSString* qualityStr = (it != runtimes.end() && !it->second.video_quality.empty()) ? [NSString stringWithUTF8String:it->second.video_quality.c_str()] : nil;
  if(qualityStr.length) {
   self.pipButton.toolTip = [NSString stringWithFormat:@"Picture in Picture • %@%s (⌥⌘P)", qualityStr, (it->second.is_hdr ? " • HDR" : "")];
  } else {
   self.pipButton.toolTip = isPip ? @"Exit Picture in Picture (⌥⌘P)" : @"Picture in Picture (⌥⌘P)";
  }
 } else {
  self.pipButton.hidden = YES;
  self.pipButtonWidth.constant = 0;
 }
}
- (WKWebView*)webViewForTab:(TabId)identifier {
 auto it = runtimes.find(identifier);
 if(it == runtimes.end() || !it->second.host) return nil;
 for(NSView* v in it->second.host.subviews) {
  if([v isKindOfClass:WKWebView.class]) return (WKWebView*)v;
 }
 return nil;
}
- (IBAction)toggleFloatingVideo:(id)sender {
 (void)sender;
 [self toggleFloatingVideo];
}
- (void)toggleFloatingVideo {
 if(self.floatWindow.showing) {
  auto it=runtimes.find(self.floatingTabId);
  if(it!=runtimes.end()) it->second.suppress_auto_pip=true;
  [self dropFloat];
  return;
 }
 const TabId selected = model.selected();
 if(!selected) return;
 auto it=runtimes.find(selected);
 if(it==runtimes.end()) return;

 if(it->second.pip_active) {
  it->second.pip_returning=true;
  it->second.suppress_auto_pip=true;
  it->second.auto_pip_origin=0;
  [self exitNativePiPForTab:selected];
  // The media bridge reports the actual transition. Keep the tab protected
  // until WebKit confirms that the native PiP presentation has ended.
  return;
 }

 [self liftTab:selected];
}

/// Ensure the SlateFloat singleton exists and its callbacks are wired.
- (void)ensureFloat {
 if(self.floatWindow) return;
 self.floatWindow = [[SlateFloat alloc] init];
 __weak SlateDelegate* weakSelf = self;

 self.floatWindow.onClose = ^{
  auto it=runtimes.find(weakSelf.floatingTabId);
  if(it!=runtimes.end()) it->second.suppress_auto_pip=true;
  [weakSelf dropFloat];
 };
 self.floatWindow.onReturn = ^{
  SlateDelegate* s = weakSelf;
  if(!s) return;
  TabId tab = s.floatingTabId;
  [s dropFloat];
  if(tab && model.find(tab)) {
   [s activateTab:tab];
   [s.window makeKeyAndOrderFront:nil];
   [NSApp activateIgnoringOtherApps:YES];
  }
 };
 self.floatWindow.onPlayPause = ^(void (^reply)(BOOL)) {
  SlateDelegate* s = weakSelf;
  if(!s || !s.floatingWebView) { reply(YES); return; }
  [s.floatingWebView evaluateJavaScript:[SlateIsolate toggle] completionHandler:^(id result, NSError* err) {
   BOOL playing = [result respondsToSelector:@selector(boolValue)] ? [result boolValue] : YES;
   dispatch_async(dispatch_get_main_queue(), ^{ reply(playing); });
  }];
 };
 self.floatWindow.onSkip = ^(double seconds) {
  SlateDelegate* s = weakSelf;
  if(!s || !s.floatingWebView) return;
  [s.floatingWebView evaluateJavaScript:[SlateIsolate skip:seconds] completionHandler:nil];
 };
 self.floatWindow.onSeek = ^(double ratio) {
  SlateDelegate* s = weakSelf;
  if(!s || !s.floatingWebView) return;
  [s.floatingWebView evaluateJavaScript:[SlateIsolate seek:ratio] completionHandler:nil];
 };
 self.floatWindow.onProgress = ^(void (^reply)(double, BOOL)) {
  SlateDelegate* s = weakSelf;
  if(!s || !s.floatingWebView) { reply(0, YES); return; }
  [s.floatingWebView evaluateJavaScript:[SlateIsolate where_] completionHandler:^(id result, NSError* err) {
   double through = 0;
   BOOL playing = YES;
   if([result isKindOfClass:[NSArray class]] && [result count] >= 2) {
    through = [[result objectAtIndex:0] doubleValue];
    playing = [[result objectAtIndex:1] boolValue];
   }
   dispatch_async(dispatch_get_main_queue(), ^{ reply(through, playing); });
  }];
 };
}

/// Put a tab into native Picture-in-Picture with one entry request.
- (void)liftTab:(TabId)identifier {
 if(!identifier) return;
 if(self.floatWindow.showing) [self dropFloat];

 auto it = runtimes.find(identifier);
 if(it == runtimes.end() || !it->second.engine) return;

 it->second.suppress_auto_pip = false;
 it->second.auto_pip_origin = 0;
 [self enterNativePiPForTab:identifier manual:YES];
}
- (void)enterNativePiPForTab:(TabId)identifier manual:(BOOL)manual {
 auto it = runtimes.find(identifier);
 if(it == runtimes.end() || !it->second.engine) return;
 WKWebView* webView = [self webViewForTab:identifier];
 SEL canPipSel = NSSelectorFromString(@"_canTogglePictureInPicture");
 SEL togglePipSel = NSSelectorFromString(@"_togglePictureInPicture");
 if(webView && [webView respondsToSelector:canPipSel] && [webView respondsToSelector:togglePipSel] &&
    ((BOOL (*)(id, SEL))objc_msgSend)(webView, canPipSel)) {
  ((void (*)(id, SEL))objc_msgSend)(webView, togglePipSel);
  return;
 }
 // Direct defaultClientWorld call avoids the extra window.postMessage macrotask hop on the main frame.
 NSString* frameArg = it->second.primary_media_frame.empty()
  ? @"null"
  : [NSString stringWithFormat:@"'%s'", it->second.primary_media_frame.c_str()];
 NSString* directJs = [NSString stringWithFormat:
  @"if(window.__slateTriggerPiP)window.__slateTriggerPiP(%@,%@);else window.postMessage({type:'slatePiPEnter',manual:%@%@},'*');",
  manual ? @"true" : @"false", frameArg, manual ? @"true" : @"false",
  it->second.primary_media_frame.empty() ? @"" : [NSString stringWithFormat:@",frameId:'%s'", it->second.primary_media_frame.c_str()]];
 if(webView) {
  if(@available(macOS 11.0, *)) {
   [webView evaluateJavaScript:directJs inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:nil];
   return;
  }
 }
 std::string frameStr = it->second.primary_media_frame.empty() ? "" : ",frameId:'" + it->second.primary_media_frame + "'";
 it->second.engine->execute_script("window.postMessage({type:'slatePiPEnter',manual:" +
   std::string(manual ? "true" : "false") + frameStr + "}, '*')");
}
- (void)exitNativePiPForTab:(TabId)identifier {
 auto it = runtimes.find(identifier);
 if(it == runtimes.end()) return;
 WKWebView* webView = [self webViewForTab:identifier];
 if(@available(macOS 12.0, *)) {
  if(webView) {
   [webView closeAllMediaPresentationsWithCompletionHandler:nil];
   return;
  }
 }
 if(webView) {
  if(@available(macOS 11.0, *)) {
   NSString* frameArg = it->second.primary_media_frame.empty()
    ? @"null"
    : [NSString stringWithFormat:@"'%s'", it->second.primary_media_frame.c_str()];
   NSString* js = [NSString stringWithFormat:@"if(window.__slateExitPiP)window.__slateExitPiP(%@);", frameArg];
   [webView evaluateJavaScript:js inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:nil];
   return;
  }
 }
 if(it->second.engine) {
  std::string frameArg = it->second.primary_media_frame.empty() ? "" : ",frameId:'" + it->second.primary_media_frame + "'";
  it->second.engine->execute_script("window.postMessage({type:'slatePiPExit'" + frameArg + "}, '*')");
 }
}

/// Put the WKWebView back into its tab and close the float panel.
- (void)dropFloat {
 if(!self.floatWindow.showing) return;
 TabId tab = self.floatingTabId;
 WKWebView* webView = self.floatingWebView;

 [self.floatWindow drop];

 // webView has been removed from the panel; put it back in its tab's host.
 if(tab && webView) {
  auto it = runtimes.find(tab);
  if(it != runtimes.end()) {
   it->second.suppress_auto_pip = true;
   if(it->second.host) {
    [it->second.host addSubview:webView];
    webView.frame = it->second.host.bounds;
    webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
   }
   // Un-isolate: restore the page.
   [webView evaluateJavaScript:[SlateIsolate off] completionHandler:nil];
  }
 }

 // Clear state
 if(tab) {
  auto it = runtimes.find(tab);
  if(it != runtimes.end()) {
   it->second.pip_active = false;
   it->second.auto_pip_origin = 0;
   model.set_pip_active(tab, false);
  }
 }
 self.floatingTabId = 0;
 self.floatingWebView = nil;
 [self scheduleRefresh];
 [self updatePipButtonState];
}
// Slate note: Only request automatic PiP for user-started playback; clear the pending state if WebKit
// declines or times out.
- (void)requestAutoPiPForTab:(TabId)identifier origin:(int)origin {
 auto it = runtimes.find(identifier);
 if(it == runtimes.end() || !it->second.engine || !it->second.video_playing ||
    !it->second.user_started_media || it->second.pip_active ||
    it->second.suppress_auto_pip || it->second.auto_pip_origin != 0 ||
    self.floatWindow.showing) return;
 it->second.auto_pip_origin = origin;
 [self enterNativePiPForTab:identifier manual:NO];
 // If the site or WebKit declines PiP, resume normal tab occlusion.
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
  auto later = runtimes.find(identifier);
  if(later != runtimes.end() && !later->second.pip_active && later->second.auto_pip_origin == origin) {
   later->second.auto_pip_origin = 0;
   // Chrome may be unchanged, so a queued refresh can return early. Finish
   // hiding the outgoing surface independently of the tab-list repaint.
   [self presentWorkspacePages];
   [self scheduleRefresh];
  }
 });
}
- (void)autoPiPForVisibleWorkspace {
 const TabId selected=model.selected();
 auto playing=[&](TabId identifier) {
  auto it=runtimes.find(identifier);
  return it!=runtimes.end() && it->second.video_playing && it->second.user_started_media && !it->second.immersed;
 };
 if(playing(selected)) { [self requestAutoPiPForTab:selected origin:2]; return; }
 if(workspace.visible_for(selected)) {
  const TabId other=workspace.left==selected ? workspace.right : workspace.left;
  if(other!=selected && playing(other)) [self requestAutoPiPForTab:other origin:2];
 }
}
- (void)returnAutoPiPForVisibleWorkspace {
 for(TabId identifier : {model.selected(),workspace.visible_for(model.selected()) ? workspace.left : TabId(0),
                        workspace.visible_for(model.selected()) ? workspace.right : TabId(0)}) {
  if(!identifier) continue;
  auto it=runtimes.find(identifier);
  if(it!=runtimes.end() && it->second.auto_pip_origin==2 && it->second.pip_active) {
   it->second.pip_returning=true;
   [self exitNativePiPForTab:identifier];
  }
 }
}
- (void)appDidResignActive:(NSNotification*)notification {
 (void)notification;
 if(self.sidebarPeeking) [self hideSidebarPeek];
 [self syncSidebarPeekMonitors];
 [self autoPiPForVisibleWorkspace];
 // Throttle 120Hz ProMotion wakeups and muted autoplay videos while Slate is in the background.
 for(auto& [tid, rt] : runtimes) {
  if(rt.engine && !rt.pip_active && rt.auto_pip_origin == 0 && !rt.immersed) {
   rt.engine->set_app_active(false);
  }
 }
 [self syncBrowserOcclusion];
 // Only trim if browser footprint is genuinely high; avoid waking idle WebContent processes on every app switch.
 if(memorySample.browser_footprint_bytes > 160ULL * 1024ULL * 1024ULL) {
  __weak SlateDelegate* weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
   SlateDelegate* s = weakSelf;
   if(!s || s.quitting || [NSApp isActive]) return;
   dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    slate::trim_process_memory(false);
   });
  });
 }
}
- (void)appDidBecomeActive:(NSNotification*)notification {
 (void)notification;
 [self syncSidebarPeekMonitors];
 [self returnAutoPiPForVisibleWorkspace];
 for(auto& [tid, rt] : runtimes) {
  if(rt.engine) rt.engine->set_app_active(true);
 }
 [self syncBrowserOcclusion];
}
- (IBAction)triggerAutofillAction:(id)sender {
 if(!credentials) [self loadCredentialsWhenRequested];
 auto it = runtimes.find(model.selected());
 if(it == runtimes.end() || !it->second.engine || !credentials || !SlatePasswordServices.autofillEnabled) return;
 const auto* tab = model.find(model.selected());
 if(!tab || tab->incognito) return;
 NSURL* url = [NSURL URLWithString:Text(tab->url)];
 if(!url || !url.host.length) return;
 NSString* reqHost = url.host.lowercaseString;
 NSString* portPart = (url.port && url.port.intValue != 443 && url.port.intValue != 80) ? [NSString stringWithFormat:@":%@", url.port] : @"";
 NSString* origin = [NSString stringWithFormat:@"%@://%@%@", url.scheme.lowercaseString, reqHost, portPart];
 auto sameRegistrable = [](NSString* a, NSString* b) -> BOOL {
  if([a isEqualToString:b]) return YES;
  NSArray* pa=[a componentsSeparatedByString:@"."];
  NSArray* pb=[b componentsSeparatedByString:@"."];
  if(pa.count>=2 && pb.count>=2) {
   return [[NSString stringWithFormat:@"%@.%@", pa[pa.count-2], pa[pa.count-1]]
     isEqualToString:[NSString stringWithFormat:@"%@.%@", pb[pb.count-2], pb[pb.count-1]]];
  }
  return NO;
 };
 std::vector<slate::Credential> matches;
 for(const auto& c : credentials->items()) {
  NSString* s = @(c.origin.c_str());
  if(![s containsString:@"://"]) s = [@"https://" stringByAppendingString:s];
  NSString* h = [NSURL URLWithString:s].host.lowercaseString ?: @"";
  if(h.length && sameRegistrable(h, reqHost)) matches.push_back(c);
 }
 if(matches.empty()) return;

 if(matches.size() == 1) {
  it->second.engine->fill_credentials(matches[0].username, matches[0].password);
 } else {
  NSMenu* menu = [[NSMenu alloc] initWithTitle:@"Saved Logins"];
  for(const auto& c : matches) {
   NSString* title = [NSString stringWithFormat:@"%s (%@)", c.username.c_str(), reqHost];
   NSMenuItem* item = [menu addItemWithTitle:title action:@selector(selectAutofillCredential:) keyEquivalent:@""];
   item.representedObject = @{@"id": @(c.id.c_str()), @"origin":origin, @"tab":@(model.selected())};
   item.target = self;
  }
  NSRect frame = self.autofillButton.bounds;
  [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(frame) + 4) inView:self.autofillButton];
 }
}
- (void)selectAutofillCredential:(NSMenuItem*)sender {
 NSDictionary* dict = (NSDictionary*)sender.representedObject;
 if(!dict || !credentials || !SlatePasswordServices.autofillEnabled || [dict[@"tab"] unsignedLongLongValue]!=model.selected()) return;
 const auto* tab=model.find(model.selected());
 if(!tab || tab->incognito)return;
 auto it=runtimes.find(model.selected());
 if(it==runtimes.end() || !it->second.engine)return;
 auto found=credentials->find_by_id([dict[@"id"] UTF8String]);
 if(found) it->second.engine->fill_credentials(found->username, found->password);
}
- (IBAction)showSiteCard:(id)sender {
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [window showSiteInformation:sender]; return; }
 TabId targetId = 0;
 if([sender isKindOfClass:NSMenuItem.class] && [((NSMenuItem*)sender).representedObject isKindOfClass:NSNumber.class]) {
  targetId = (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue];
 }
 if(!targetId) targetId = model.selected();
 if(targetId && targetId != model.selected()) {
  [self activateTab:targetId];
 }
 const auto* tab=model.find(model.selected());
 if(!tab || tab->url.empty() || tab->url=="about:blank") return;
 NSURL* url=[NSURL URLWithString:Text(tab->url)];
 WKWebView* wv=[self currentWebView];

 NSView* anchor=nil;
 if([sender isKindOfClass:[NSView class]]) {
  anchor=(NSView*)sender;
 } else if(self.securityButton && !self.securityButton.hidden) {
  anchor=self.securityButton;
 } else if(self.address && !self.address.hidden) {
  anchor=self.address;
 } else {
  anchor=self.toolbar;
 }

 [[SlateSiteCardPanel sharedPanel] updateWithURL:url
                                           trust:wv ? wv.serverTrust : NULL
                                   secureContent:wv ? wv.hasOnlySecureContent : YES
                                            zoom:self.zoomPercent];
 [SlateSiteCardPanel sharedPanel].owner=self;
 [[SlateSiteCardPanel sharedPanel] toggleForAnchor:anchor inWindow:self.window];
}
- (BOOL)routeChromeClick:(NSEvent*)event {
 if(event.window!=self.window || self.quitting) return NO;
 if(self.tabCluster.hidden || self.tabCluster.alphaValue<0.05) return NO;
 NSPoint point=[self.tabCluster convertPoint:event.locationInWindow fromView:nil];
 if(!NSPointInRect(point, NSInsetRect(self.tabCluster.bounds,0,-8))) return NO;
 if(event.type==NSEventTypeRightMouseDown) {
  [(SlateTabCluster*)self.tabCluster rightMouseDown:event];
  return YES;
 }
 [(SlateTabCluster*)self.tabCluster mouseDown:event];
 return YES;
}
- (void)updateNavChrome {
 auto it=runtimes.find(model.selected());
 const BOOL live=it!=runtimes.end() && it->second.engine && !model.closing(it->first);
 const BOOL loading=live && it->second.loading;
 self.backButton.enabled=live && it->second.back;
 self.forwardButton.enabled=live && it->second.forward;
 self.reloadButton.enabled=live;
 self.backButton.alphaValue=self.backButton.enabled ? 1 : 0.28;
 self.forwardButton.alphaValue=self.forwardButton.enabled ? 1 : 0.28;
 self.reloadButton.alphaValue=self.reloadButton.enabled ? 1 : 0.28;
 self.backButton.glyph.contentTintColor=self.backButton.enabled ? (self.barInk ?: NSColor.labelColor) : (self.barMuted ?: NSColor.tertiaryLabelColor);
 self.forwardButton.glyph.contentTintColor=self.forwardButton.enabled ? (self.barInk ?: NSColor.labelColor) : (self.barMuted ?: NSColor.tertiaryLabelColor);
 self.reloadButton.glyph.contentTintColor=self.reloadButton.enabled ? (self.barInk ?: NSColor.labelColor) : (self.barMuted ?: NSColor.tertiaryLabelColor);
 [self.reloadButton setBusy:loading];
 [self updateLoadChrome];
 [self updateSecurityChrome];
 [self updateAutofillButtonState];
 [self updatePipButtonState];
}
- (void)updateLoadChrome {
 auto it=runtimes.find(model.selected());
 const BOOL loading=it!=runtimes.end() && it->second.loading;
 const CGFloat progress=loading ? MAX(0.06, MIN(1.0, it->second.progress)) : 0;
 if(!self.loadBar || !self.loadBarWidth) return;
 const NSTimeInterval now=CACurrentMediaTime();
 if(loading && fabs(progress-1.0)>0.001 && now-self.lastLoadBarAt<0.05) return;
 self.lastLoadBarAt=now;
 self.loadBar.hidden=!loading;
 NSColor* fill=self.window.backgroundColor ?: (self.barInk ?: NSColor.controlAccentColor);
 self.loadBar.layer.backgroundColor=[fill colorWithAlphaComponent:loading?0.95:0].CGColor;
 self.loadBarWidth.constant=round(NSWidth(self.toolbar.bounds)*progress);
}
- (void)syncTabListColumnWidth {
 if(!self.tabList) return;
 NSScrollView* scroll=self.tabList.enclosingScrollView;
 const BOOL rail=[self sidebarIconRail];
 if(scroll) {
  scroll.hasVerticalScroller=NO;
  scroll.hasHorizontalScroller=NO;
  scroll.autohidesScrollers=YES;
  scroll.scrollerStyle=NSScrollerStyleOverlay;
  if(scroll.verticalScroller) scroll.verticalScroller.hidden=YES;
  if(scroll.horizontalScroller) scroll.horizontalScroller.hidden=YES;
  scroll.horizontalScrollElasticity=NSScrollElasticityNone;
 }
 NSTableColumn* column=self.tabList.tableColumns.firstObject;
 if(!column) return;
 CGFloat targetW = 0;
 if(scroll && NSWidth(scroll.contentView.bounds) > 10) {
  targetW = NSWidth(scroll.contentView.bounds);
 } else {
  const CGFloat sideW = [self sidebarLayoutWidth];
  targetW = rail ? sideW : MAX(24, sideW - 12);
 }
 if(targetW < 8) targetW = rail ? kRailBubble : 24;
 self.tabList.autoresizingMask=NSViewWidthSizable;
 [self.tabList setFrameSize:NSMakeSize(targetW, NSHeight(self.tabList.frame))];
 column.minWidth=rail ? kRailBubble : 24;
 column.maxWidth=targetW;
 column.width=targetW;
 self.tabList.rowHeight=rail ? kRailRow : kArdiaRowPitch;
 self.tabList.intercellSpacing=NSZeroSize;
 [self.tabList sizeLastColumnToFit];
}
- (void)setSidebarWidthLive:(CGFloat)width {
 if(![self sidebarRevealed]) return;
 const BOOL wasRail=[self sidebarIconRail];
 self.sidebarUserWidth=ClampSidebarWidth(width, self.window.frame.size.width);
 self.sidebarWidth.constant=[self sidebarLayoutWidth];
 if(wasRail!=[self sidebarIconRail]) {
  self.sideRowsGen++;
  [self applyChromeInk];
  [self.tabList reloadData];
  [self layoutTrafficLights];
  [self updateSidebarSpacePill];
 }
 if(self.pinnedGrid) [self.pinnedGrid updateLayoutForWidth:self.sidebarWidth.constant];
 [self.window.contentView layoutSubtreeIfNeeded];
 [self syncTabListColumnWidth];
 [self syncPageGeometry];
 const NSTimeInterval now=CACurrentMediaTime();
 if(now-self.lastGeometryAt>1.0/12.0) {
  self.lastGeometryAt=now;
  [self.window invalidateCursorRectsForView:self.resizeHandle];
 }
}
- (void)persistSidebarWidth {
 self.sidebarUserWidth=SnapSidebarWidth(self.sidebarUserWidth, self.window.frame.size.width);
 self.sidebarWidth.constant=[self sidebarLayoutWidth];
 [self.window.contentView layoutSubtreeIfNeeded];
 [self syncPageGeometry];
 [self persistUiPrefs];
 [self applyChromeInk];
 [self.tabList reloadData];
 [self syncTabListColumnWidth];
 [self layoutTrafficLights];
 [self updateSidebarSpacePill];
 self.lastGeometryAt=0;
 [self notifyBrowserGeometry];
}
- (NSInteger)splitSideForTab:(TabId)tab {
 const auto pair=workspace.pair_for(tab);
 if(!pair) return 0;
 const int idx=pair->index_of(tab);
 return idx>=0 ? idx+1 : (pair->left==tab ? 1 : 2);
}
- (NSInteger)splitGroupPositionForTab:(TabId)tab {
 const auto pair=workspace.pair_for(tab);
 if(!pair || pair->tabs.size()<2) return 0;
 const int idx=pair->index_of(tab);
 if(idx<0) return 0;
 if(idx==0) return 1;
 if(static_cast<size_t>(idx+1)==pair->tabs.size()) return 3;
 return 2;
}
- (NSInteger)splitGroupCountForTab:(TabId)tab {
 const auto pair=workspace.pair_for(tab);
 return pair ? (NSInteger)pair->tabs.size() : 0;
}
- (BOOL)tabInVisibleSplit:(TabId)tab { return workspace.visible_for(model.selected()) && workspace.contains(tab); }
- (NSString*)currentSplitSignature {
 if(!workspace.split()) return @"";
 NSMutableString* sig=[NSMutableString string];
 for(TabId tid : workspace.active_tabs()) [sig appendFormat:@"%llu,",(unsigned long long)tid];
 return sig;
}
- (void)setupSplitViews {
 // Give each live WebKit surface its own rounded card pane (up to 4 panes, lovesea PaneStage parity).
 self.content.wantsLayer=YES;
 NSMutableArray<NSView*>* panes=[NSMutableArray arrayWithCapacity:slate::WorkspaceLayout::kMaxPanes];
 NSMutableArray<CALayer*>* shadows=[NSMutableArray arrayWithCapacity:slate::WorkspaceLayout::kMaxPanes];
 NSMutableArray<NSTextField*>* hostPills=[NSMutableArray arrayWithCapacity:slate::WorkspaceLayout::kMaxPanes];
 for(size_t i=0;i<slate::WorkspaceLayout::kMaxPanes;++i) {
  CALayer* shadow=[CALayer layer];
  shadow.cornerRadius=10;
  shadow.backgroundColor=NSColor.windowBackgroundColor.CGColor;
  shadow.shadowColor=NSColor.blackColor.CGColor;
  shadow.shadowOpacity=0.14;
  shadow.shadowRadius=6;
  shadow.shadowOffset=CGSizeMake(0,-2);
  shadow.hidden=YES;
  [self.content.layer insertSublayer:shadow atIndex:0];
  [shadows addObject:shadow];

  NSView* pane=[[NSView alloc] initWithFrame:NSZeroRect];
  pane.wantsLayer=YES;
  pane.clipsToBounds=YES;
  pane.layer.cornerRadius=0;
  pane.layer.masksToBounds=YES;
  pane.layer.borderWidth=0;
  pane.hidden=YES;
  [self.content addSubview:pane positioned:NSWindowBelow relativeTo:self.homeView];
  [panes addObject:pane];

  NSTextField* pill=[NSTextField labelWithString:@""];
  pill.wantsLayer=YES;
  pill.font=[NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
  pill.alignment=NSTextAlignmentCenter;
  pill.lineBreakMode=NSLineBreakByTruncatingTail;
  pill.layer.cornerRadius=11;
  pill.layer.masksToBounds=YES;
  pill.layer.borderWidth=1.0;
  pill.hidden=YES;
  [self.content addSubview:pill];
  [hostPills addObject:pill];
 }
 self.splitPanes=panes;
 self.splitPaneShadows=shadows;
 self.splitHostPills=hostPills;
 self.splitLeftPane=panes[0];
 self.splitRightPane=panes[1];
 self.splitHoveredPaneIndex=-1;

 NSMutableArray<NSView*>* dividers=[NSMutableArray arrayWithCapacity:slate::WorkspaceLayout::kMaxPanes - 1];
 for(size_t i=0;i<slate::WorkspaceLayout::kMaxPanes - 1;++i) {
  SlateSplitDivider* divider=[[SlateSplitDivider alloc] initWithFrame:NSZeroRect];
  divider.owner=self;
  divider.dividerIndex=(NSInteger)i;
  divider.hidden=YES;
  divider.accessibilityLabel=@"Split divider";
  [self.content addSubview:divider];
  [dividers addObject:divider];
 }
 self.splitDividers=dividers;
 self.splitDivider=dividers[0];

 // Outer focus ring colored with the user's chosen Settings accent adapted to Light/Dark appearance.
 // Positioned behind the opaque split panes (peeking 2pt into the gutter) so ZERO sibling layer
 // ever sits above hardware-decoded WKWebView video surfaces.
 self.splitFocusRing=[[SlateSplitOverlay alloc] initWithFrame:NSZeroRect];
 self.splitFocusRing.wantsLayer=YES;
 self.splitFocusRing.layer.cornerRadius=3;
 self.splitFocusRing.layer.borderWidth=2.0;
 self.splitFocusRing.hidden=YES;
 if(self.splitPanes.firstObject) {
  [self.content addSubview:self.splitFocusRing positioned:NSWindowBelow relativeTo:self.splitPanes.firstObject];
 } else {
  [self.content addSubview:self.splitFocusRing];
 }

 // Faint edge drop bands shown when carrying a tab over a page (lovesea SplitDropHint).
 self.splitHintOverlay=[[SlateSplitOverlay alloc] initWithFrame:NSZeroRect];
 self.splitHintOverlay.wantsLayer=YES;
 self.splitHintOverlay.hidden=YES;
 [self.content addSubview:self.splitHintOverlay];
 for(NSInteger side=0;side<2;++side) {
  NSView* band=[[NSView alloc] initWithFrame:NSZeroRect];
  band.wantsLayer=YES;
  band.layer.cornerRadius=10;
  band.layer.borderWidth=1.0;
  NSImageView* icon=[[NSImageView alloc] initWithFrame:NSZeroRect];
  icon.identifier=@"hint-icon";
  icon.image=[NSImage imageWithSystemSymbolName:@"rectangle.split.2x1" accessibilityDescription:nil];
  icon.imageScaling=NSImageScaleProportionallyDown;
  [band addSubview:icon];
  [self.splitHintOverlay addSubview:band];
  if(side==0) self.splitHintLeft=band;
  else self.splitHintRight=band;
 }

 // Multi-pane drop preview overlay (lovesea SplitDropPreview).
 self.splitOverlay=[[SlateSplitOverlay alloc] initWithFrame:NSZeroRect];
 self.splitOverlay.wantsLayer=YES;
 self.splitOverlay.hidden=YES;
 [self.content addSubview:self.splitOverlay];
 NSMutableArray<NSView*>* previewCards=[NSMutableArray arrayWithCapacity:slate::WorkspaceLayout::kMaxPanes];
 for(size_t i=0;i<slate::WorkspaceLayout::kMaxPanes;++i) {
  NSView* card=[[NSView alloc] initWithFrame:NSZeroRect];
  card.wantsLayer=YES;
  card.layer.cornerRadius=12;
  card.layer.masksToBounds=YES;
  card.layer.borderWidth=1.5;
  card.hidden=YES;
  NSImageView* icon=[[NSImageView alloc] initWithFrame:NSZeroRect];
  icon.identifier=@"split-icon";
  icon.image=[NSImage imageWithSystemSymbolName:@"rectangle.split.2x1" accessibilityDescription:nil];
  icon.imageScaling=NSImageScaleProportionallyDown;
  [card addSubview:icon];
  NSTextField* label=[NSTextField labelWithString:@""];
  label.identifier=@"split-label";
  label.font=[NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  label.alignment=NSTextAlignmentCenter;
  label.lineBreakMode=NSLineBreakByTruncatingTail;
  [card addSubview:label];
  [self.splitOverlay addSubview:card];
  [previewCards addObject:card];
 }
 self.splitPreviewCards=previewCards;
 self.splitLeftTarget=previewCards[0];
 self.splitRightTarget=previewCards[1];

 self.splitPreview=[[NSView alloc] initWithFrame:NSZeroRect];
 self.splitPreview.wantsLayer=YES;
 self.splitPreview.layer.cornerRadius=11;
 self.splitPreview.layer.backgroundColor=[NSColor.windowBackgroundColor colorWithAlphaComponent:0.96].CGColor;
 self.splitPreview.layer.shadowColor=NSColor.blackColor.CGColor;
 self.splitPreview.layer.shadowOpacity=0.14;
 self.splitPreview.layer.shadowRadius=8;
 self.splitPreview.layer.shadowOffset=CGSizeMake(0,-2);
 self.splitPreview.hidden=YES;
 [self.splitOverlay addSubview:self.splitPreview];
 self.splitPreviewIcon=[[NSImageView alloc] initWithFrame:NSZeroRect];
 self.splitPreviewIcon.imageScaling=NSImageScaleProportionallyDown;
 [self.splitPreview addSubview:self.splitPreviewIcon];
 self.splitPreviewTitle=[NSTextField labelWithString:@""];
 self.splitPreviewTitle.font=[NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
 self.splitPreviewTitle.lineBreakMode=NSLineBreakByTruncatingTail;
 [self.splitPreview addSubview:self.splitPreviewTitle];

 // Blank split pane "Or bring in an open tab" picker (lovesea OpenTabs).
 self.splitBlankPicker=[[NSView alloc] initWithFrame:NSZeroRect];
 self.splitBlankPicker.wantsLayer=YES;
 self.splitBlankPicker.layer.cornerRadius=14;
 self.splitBlankPicker.layer.borderWidth=1.0;
 self.splitBlankPicker.hidden=YES;
 [self.content addSubview:self.splitBlankPicker];
}
- (void)layoutSplitOverlay {
 if(!self.splitOverlay) return;
 const NSRect bounds=self.splitOverlay.bounds;
 const CGFloat width=NSWidth(bounds), height=NSHeight(bounds);
 if(self.splitHintOverlay) {
  self.splitHintOverlay.frame=bounds;
  const CGFloat band=MIN(width*0.5, MAX(64.0, width*0.18));
  const CGFloat pad=8.0;
  self.splitHintLeft.frame=NSMakeRect(pad, pad, MAX(0, band-pad), MAX(0, height-2*pad));
  self.splitHintRight.frame=NSMakeRect(width-band, pad, MAX(0, band-pad), MAX(0, height-2*pad));
  const BOOL dark=[self isDarkAppearance];
  NSColor* accent=SplitAccentBorderColor(self.accentId, self.accentHex, dark);
  for(NSView* b in @[self.splitHintLeft, self.splitHintRight]) {
   b.layer.backgroundColor=[(dark ? [NSColor colorWithCalibratedWhite:0.14 alpha:0.38] : [NSColor colorWithCalibratedWhite:1.0 alpha:0.42]) CGColor];
   b.layer.borderColor=[accent colorWithAlphaComponent:0.45].CGColor;
   NSImageView* ic=(NSImageView*)SplitChild(b,@"hint-icon");
   ic.frame=NSMakeRect(round((NSWidth(b.bounds)-20)/2), round((NSHeight(b.bounds)-20)/2), 20, 20);
   ic.contentTintColor=[accent colorWithAlphaComponent:0.75];
  }
 }
 self.splitPreviewIcon.frame=NSMakeRect(14,15,20,20);
 self.splitPreviewTitle.frame=NSMakeRect(44,15,155,20);
}
- (void)syncPageGeometry {
 if(self.syncingGeometry || self.quitting) return;
 self.syncingGeometry=YES;
 [NSAnimationContext beginGrouping];
 NSAnimationContext.currentContext.duration = 0.0;
 NSAnimationContext.currentContext.allowsImplicitAnimation = NO;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 FreezeWebLayer(self.content);
 const NSRect fill=WebFillRect(self.content);
 const BOOL isSplit=workspace.visible_for(model.selected());
 const BOOL dark=[self isDarkAppearance];
 const auto activeTabs=workspace.active_tabs();
 const size_t paneCount=isSplit ? activeTabs.size() : 0;
 const BOOL narrowCollapse=isSplit && workspace.collapsed_for_width(NSWidth(fill));
 const TabId selected=model.selected();
 const CGFloat gutter=7.0;
 const CGFloat inset=6.0;
 NSColor* accentOuter=SplitAccentBorderColor(self.accentId, self.accentHex, dark);
 NSColor* inactiveHairline=[NSColor.labelColor colorWithAlphaComponent:dark ? 0.16 : 0.12];

 std::vector<NSRect> paneRects(paneCount, NSZeroRect);
 if(isSplit && paneCount >= 2) {
  if(narrowCollapse) {
   for(size_t i=0;i<paneCount;++i) {
    paneRects[i]=(activeTabs[i]==selected) ? fill : NSZeroRect;
   }
  } else {
   const auto shares=workspace.clamped_sizes(NSWidth(fill));
   const CGFloat totalGutters=gutter * static_cast<CGFloat>(paneCount - 1);
   const CGFloat availW=MAX(0, NSWidth(fill) - 2*inset - totalGutters);
   const CGFloat cardH=MAX(0, NSHeight(fill) - 2*inset);
   CGFloat cursorX=inset;
   for(size_t i=0;i<paneCount;++i) {
    const CGFloat w=(i + 1 == paneCount)
     ? MAX(0, NSWidth(fill) - inset - cursorX)
     : round(availW * shares[i]);
    paneRects[i]=NSMakeRect(cursorX, inset, w, cardH);
    cursorX += w + gutter;
   }
  }
 }

 NSRect focusedRect=fill;
 NSRect blankPaneRect=fill;
 BOOL foundBlankPane=NO;
 for(size_t i=0;i<self.splitPanes.count;++i) {
  NSView* pane=self.splitPanes[i];
  CALayer* shadow=self.splitPaneShadows[i];
  NSTextField* pill=self.splitHostPills[i];
  const BOOL showPane=isSplit && i < paneCount && (!narrowCollapse || activeTabs[i]==selected);
  pane.hidden=!showPane;
  // Never place shadow layers or rounded masks on WKWebView containers: macOS WindowServer
  // forces offscreen compositing on remote CALayerHost video surfaces when masked, causing video glitches.
  shadow.hidden=YES;
  if(showPane) {
   const NSRect r=paneRects[i];
   if(!NSEqualRects(pane.frame, r)) pane.frame=r;
   if(pane.layer.cornerRadius != 0) pane.layer.cornerRadius=0;
   if(pane.layer.borderWidth != 0) pane.layer.borderWidth=0;
   const TabId tid=activeTabs[i];
   if(tid==selected) focusedRect=r;
   const auto* t=model.find(tid);
   if(t && t->url=="about:blank" && !foundBlankPane) { blankPaneRect=r; foundBlankPane=YES; }
   // Unfocused pane hover host pill (lovesea `whose`).
   const BOOL showPill=!narrowCollapse && tid!=selected && self.splitHoveredPaneIndex==(NSInteger)i && t && t->url!="about:blank";
   if(showPill) {
    NSURL* u=[NSURL URLWithString:Text(t->url)];
    NSString* host=u.host ?: @"";
    if([host hasPrefix:@"www."]) host=[host substringFromIndex:4];
    if(host.length) {
     pill.stringValue=host;
     pill.textColor=NSColor.secondaryLabelColor;
     pill.layer.backgroundColor=[(dark ? [NSColor colorWithCalibratedWhite:0.14 alpha:0.92] : [NSColor colorWithCalibratedWhite:0.98 alpha:0.94]) CGColor];
     pill.layer.borderColor=inactiveHairline.CGColor;
     const CGFloat pw=MIN(NSWidth(r)-24, MAX(64, [host sizeWithAttributes:@{NSFontAttributeName:pill.font}].width + 22));
     pill.frame=NSMakeRect(NSMaxX(r)-pw-10, NSMaxY(r)-32, pw, 22);
     pill.hidden=NO;
    } else { pill.hidden=YES; }
   } else {
    pill.hidden=YES;
   }
  } else {
   pill.hidden=YES;
  }
 }

 const NSRect homeFrame=(isSplit && foundBlankPane) ? blankPaneRect : fill;
 const NSRect placeholderFrame=isSplit ? focusedRect : fill;
 if(self.homeView && !NSEqualRects(self.homeView.frame,homeFrame)) {
  self.homeView.frame=homeFrame;
  if(self.homeBoard) {
   NSRect board=self.homeBoard.frame;
   board.size.width=NSWidth(homeFrame);
   board.size.height=MAX(NSHeight(homeFrame),NSHeight(board));
   self.homeBoard.frame=board;
   [self.homeBoard setNeedsLayout:YES];
  }
 }
 if(self.splitBlankPicker) {
  if(isSplit && foundBlankPane && !narrowCollapse) {
   const CGFloat pw=MIN(300, MAX(180, NSWidth(blankPaneRect) - 32));
   const CGFloat ph=NSHeight(self.splitBlankPicker.frame);
   if(ph > 10) {
    self.splitBlankPicker.frame=NSMakeRect(round(NSMidX(blankPaneRect) - pw/2),
                                           MAX(24, round(NSMinY(blankPaneRect) + 34)),
                                           pw, ph);
   }
  } else {
   self.splitBlankPicker.hidden=YES;
  }
 }
 if(self.placeholder && !NSEqualRects(self.placeholder.frame,placeholderFrame)) self.placeholder.frame=placeholderFrame;
 for(auto& [identifier,item]:runtimes) {
  if(!item.host || (!isSplit && identifier!=selected) ||
     (isSplit && !workspace.contains(identifier))) continue;
  FreezeWebLayer(item.host);
  const NSRect target=isSplit ? WebFillRect(item.host.superview ?: self.content) : fill;
  if(!NSEqualRects(item.host.frame,target)) item.host.frame=target;
  // Always reconcile the inner WKWebView frame with host.bounds so animated sidebar
  // toggles can never leave the web view narrower than its container.
  if(item.engine) item.engine->host_geometry_changed();
 }
 for(size_t i=0;i<self.splitDividers.count;++i) {
  NSView* div=self.splitDividers[i];
  const BOOL showDiv=isSplit && !narrowCollapse && (i + 1 < paneCount);
  div.hidden=!showDiv;
  if(showDiv) {
   const CGFloat divX=NSMaxX(paneRects[i]);
   div.frame=NSMakeRect(divX - 1, inset, gutter + 2, MAX(0, NSHeight(fill) - 2*inset));
   [div setNeedsDisplay:YES];
  }
 }
 if(self.splitFocusRing) {
  self.splitFocusRing.hidden=!isSplit || narrowCollapse;
  if(isSplit && !narrowCollapse) {
   const NSRect outerRing=NSInsetRect(focusedRect, -2, -2);
   if(!NSEqualRects(self.splitFocusRing.frame, outerRing)) self.splitFocusRing.frame=outerRing;
   self.splitFocusRing.layer.cornerRadius=3;
   self.splitFocusRing.layer.borderWidth=2.0;
   self.splitFocusRing.layer.borderColor=accentOuter.CGColor;
  }
 }
 if(self.splitOverlay && !NSEqualRects(self.splitOverlay.frame, fill)) {
  self.splitOverlay.frame=fill;
  [self layoutSplitOverlay];
 }
 [CATransaction commit];
 [NSAnimationContext endGrouping];
 self.syncingGeometry=NO;
}
- (void)notifyBrowserGeometry {
 [self syncPageGeometry];
}
- (void)windowDidResize:(NSNotification*)notification {
 [self updateOmniboxPreferredWidth];
 NSView* root = self.window.contentView;
 fprintf(stderr, "RESIZE win=%s root=%s sview=%s isFs=%d\n",
         NSStringFromRect(self.window.frame).UTF8String,
         root ? NSStringFromRect(root.frame).UTF8String : "none",
         root.superview ? NSStringFromRect(root.superview.frame).UTF8String : "none",
         (self.window.styleMask & NSWindowStyleMaskFullScreen) ? 1 : 0);
 if(self.chromeGradientLayer && !self.chromeGradientLayer.hidden) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.chromeGradientLayer.frame = self.window.contentView.bounds;
  [CATransaction commit];
 }
 if(self.homePlateGradientLayer && !self.homePlateGradientLayer.hidden) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.homePlateGradientLayer.frame = self.stage.bounds;
  [CATransaction commit];
 }
 if([self sidebarRevealed]) {
  self.sidebarUserWidth=ClampSidebarWidth(self.sidebarWidth.constant, self.window.frame.size.width);
  self.sidebarWidth.constant=self.sidebarUserWidth;
 }
 if([self stripRevealed]) {
  [self layoutTabPillsWithAvailableWidth:[self availableTabStripWidth]];
 }
 [self.window.contentView layoutSubtreeIfNeeded];
 [self layoutTrafficLights];
 const NSTimeInterval now=CACurrentMediaTime();
 if(now-self.lastGeometryAt>1.0/20.0) {
  self.lastGeometryAt=now;
  [self notifyBrowserGeometry];
 }
 if(self.homePlateGradientLayer && !self.homePlateGradientLayer.hidden) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.homePlateGradientLayer.frame = self.stage.bounds;
  [CATransaction commit];
 }
 if(self.homeView && !self.homeView.hidden && self.homeBoard) {
  NSSize clip=self.homeView.bounds.size;
  if(clip.width>8) {
   NSRect frame=self.homeBoard.frame;
   frame.origin=NSZeroPoint;
   frame.size.width=clip.width;
   frame.size.height=MAX(clip.height, NSHeight(frame));
   self.homeBoard.frame=frame;
   [self.homeBoard setNeedsLayout:YES];
   [self.homeBoard layoutSubtreeIfNeeded];
   [self.homeBoard setNeedsDisplay:YES];
  }
 }
 if(!self.window.inLiveResize) {
  [self positionSuggestPanel];
  [self updateLoadChrome];
 }
}
- (void)windowDidEndLiveResize:(NSNotification*)notification {
 self.lastGeometryAt=0;
 [self.window.contentView layoutSubtreeIfNeeded];
 for(auto& [identifier,item]:runtimes)
  if(item.engine && (workspace.visible_for(model.selected()) ? workspace.contains(identifier) : identifier==model.selected()))
   item.engine->host_geometry_changed();
 [self notifyBrowserGeometry];
 if([self stripRevealed]) {
  [self layoutTabPillsWithAvailableWidth:[self availableTabStripWidth]];
 }
 [self layoutTrafficLights];
 [self positionSuggestPanel];
 [self updateLoadChrome];
}
- (void)windowDidEnterFullScreen:(NSNotification*)notification {
 if(notification.object!=self.window) return;
 [self applyTabLayout:NO];
 [self layoutTrafficLights];
 [self.window.contentView layoutSubtreeIfNeeded];
 [self notifyBrowserGeometry];
}
- (void)windowDidExitFullScreen:(NSNotification*)notification {
 if(notification.object!=self.window) return;
 [self applyTabLayout:NO];
 [self layoutTrafficLights];
 [self.window.contentView layoutSubtreeIfNeeded];
 [self notifyBrowserGeometry];
}
- (void)windowDidMove:(NSNotification*)notification {
 [self positionSuggestPanel];
}
- (void)windowDidChangeBackingProperties:(NSNotification*)notification {
 [self applyPlateChrome];
 [self notifyBrowserGeometry];
}
- (void)windowDidResignKey:(NSNotification*)notification {
 (void)notification;
}
- (void)windowDidBecomeKey:(NSNotification*)notification {
 [self.zoomIndicator dismiss];
 [self updateZoomMenu];
 [[SlateExtensionsManager sharedManager] notifyWindowFocused];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView*)table {
 return (NSInteger)[self sidebarRows].size();
}
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
 const auto rows = [self sidebarRows];
 if (row < 0 || static_cast<size_t>(row) >= rows.size()) return nil;
 if (rows[row].kind == SideRow::Kind::Group) {
  if(self.renamingGroupId.length && [self.renamingGroupId isEqualToString:Text(rows[row].group)]) return nil;
  NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
  [item setString:Text(rows[row].group) forType:@"slate.group.id"];
  return item;
 }
 if (rows[row].kind != SideRow::Kind::Tab) return nil;
 NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
 [item setString:[NSString stringWithFormat:@"%ld", (long)row] forType:@"slate.tab.drag"];
 [item setString:[NSString stringWithFormat:@"%llu",(unsigned long long)rows[row].tab] forType:@"slate.tab.id"];
 return item;
}
- (NSString*)sidebarDraggedGroup:(id<NSDraggingInfo>)info {
 if(info.draggingSource!=self.tabList) return nil;
 NSString* gid=[info.draggingPasteboard stringForType:@"slate.group.id"];
 return (gid.length && model.find_group(gid.UTF8String)) ? gid : nil;
}
- (void)clearDropHighlights {
 if(!self.dropHighlightGroupId.length && !self.dropHighlightTabId) return;
 self.dropHighlightGroupId = nil;
 self.dropHighlightTabId = 0;
 if(!self.tabList) return;
 const NSInteger n = self.tabList.numberOfRows;
 for(NSInteger r = 0; r < n; ++r) {
  NSTableRowView* rv = [self.tabList rowViewAtRow:r makeIfNecessary:NO];
  if([rv isKindOfClass:SlateCapsuleRow.class]) [(SlateCapsuleRow*)rv updateLayer];
 }
}
- (void)setDropHighlightGroup:(NSString*)groupId tab:(TabId)tabId {
 const BOOL sameGroup = (!self.dropHighlightGroupId && !groupId) || [self.dropHighlightGroupId isEqualToString:groupId];
 if(sameGroup && self.dropHighlightTabId == tabId) return;
 self.dropHighlightGroupId = groupId;
 self.dropHighlightTabId = tabId;
 if(!self.tabList) return;
 const NSInteger n = self.tabList.numberOfRows;
 for(NSInteger r = 0; r < n; ++r) {
  NSTableRowView* rv = [self.tabList rowViewAtRow:r makeIfNecessary:NO];
  if([rv isKindOfClass:SlateCapsuleRow.class]) [(SlateCapsuleRow*)rv updateLayer];
 }
}
- (TabId)sidebarTabAtRow:(NSInteger)row {
 const auto rows=[self sidebarRows];
 return row>=0 && (size_t)row<rows.size() && rows[row].kind==SideRow::Kind::Tab ? rows[row].tab : 0;
}
- (TabId)activeTabForSidebarDragExcluding:(TabId)identifier {
 const TabId sel = model.selected();
 if(sel && sel != identifier && model.find(sel) && !model.closing(sel)) return sel;
 // If dragging the currently selected tab, pick the nearest non-closing partner tab if any.
 for(const auto& t : model.tabs()) {
  if(t.id != identifier && !model.closing(t.id)) return t.id;
 }
 return 0;
}
- (BOOL)reorderSidebarTab:(TabId)draggedTabId toRow:(NSInteger)row {
 const auto rows=[self sidebarRows];
 if(row < 0 || static_cast<size_t>(row) >= rows.size()) return NO;
 if(rows[row].kind == SideRow::Kind::Tab) {
  const TabId target = rows[row].tab;
  if(!target || target == draggedTabId) return NO;
  if(workspace.member(draggedTabId)) {
   if(workspace.same_pair(draggedTabId, target)) return NO;
   workspace.remove(draggedTabId);
   self.displayedSplitLeft = 0;
   self.displayedSplitRight = 0;
   self.displayedSplitSignature = @"";
  }
  const auto* targetTab = model.find(target);
  if(targetTab) model.set_tab_group(draggedTabId, targetTab->group_id);
  model.move_tab_before(draggedTabId, target);
  [self refresh];
  [self scheduleSave];
  return YES;
 }
 return NO;
}
- (TabId)sidebarDraggedTab:(id<NSDraggingInfo>)info {
 if(info.draggingSource!=self.tabList) return 0;
 const TabId tab=(TabId)[[info.draggingPasteboard stringForType:@"slate.tab.id"] longLongValue];
 return tab && model.find(tab) && !model.closing(tab) ? tab : 0;
}
- (NSDragOperation)updateSidebarPageDrop:(id<NSDraggingInfo>)info {
 const TabId tab=[self sidebarDraggedTab:info];
 if(!tab) { [self hideSplitDrag]; return NSDragOperationNone; }
 const NSPoint screen=[self.window convertPointToScreen:info.draggingLocation];
 const TabId base=self.splitDragBaseTab ?: model.selected();
 [self updateSplitDragAtScreenPoint:screen tab:tab base:base];
 if(self.splitDropSide) return NSDragOperationMove;
 return NSDragOperationNone;
}
- (void)beginSidebarTabGesture:(TabId)identifier {
 if(!identifier || self.splitSourceTab || self.splitDragCandidateTab==identifier) return;
 self.splitDragCandidateTab=identifier;
 self.splitDragBaseTab=model.selected()!=identifier ? model.selected() : 0;
}
- (void)endSidebarTabGesture:(TabId)identifier {
 if(self.splitSourceTab==identifier) return;
 if(self.splitDragCandidateTab==identifier) {
  self.splitDragCandidateTab=0;
  self.splitDragBaseTab=0;
 }
}
- (void)tableView:(NSTableView*)tableView draggingSession:(NSDraggingSession*)session
 willBeginAtPoint:(NSPoint)screenPoint forRowIndexes:(NSIndexSet*)rowIndexes {
 const auto rows=[self sidebarRows];
 const NSUInteger row=rowIndexes.firstIndex;
 if(row==NSNotFound || row>=rows.size()) return;
 if(rows[row].kind==SideRow::Kind::Group) {
  self.groupDragStarted=YES;
  [self hideSplitDrag];
  return;
 }
 if(rows[row].kind!=SideRow::Kind::Tab) return;
 [self hideSplitDrag];
 self.splitSourceTab=rows[row].tab;
 self.splitDragCancelled=NO;
 if(self.splitDragCandidateTab!=self.splitSourceTab ||
    self.splitDragBaseTab==self.splitSourceTab ||
    (self.splitDragBaseTab && !model.find(self.splitDragBaseTab)))
  self.splitDragBaseTab=0;
 self.splitDragCandidateTab=0;
 if(!self.splitDragBaseTab) self.splitDragBaseTab=model.selected();
 // NSTableView selects a row before beginning a drag. Restore the page that
 // was visible when the gesture began so the drop targets overlay that page.
 if(self.splitDragBaseTab && self.splitDragBaseTab!=self.splitSourceTab)
  [self activateTab:self.splitDragBaseTab];
 [self stopSplitDragTracking];
 __weak SlateDelegate* weakSelf=self;
 self.splitEscapeMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent*(NSEvent* event) {
  SlateDelegate* owner=weakSelf;
  if(!owner || !owner.splitSourceTab || !(NSEvent.pressedMouseButtons&1)) {
   [owner stopSplitDragTracking];
   if(owner.splitSourceTab) { owner.splitDragCancelled=YES; [owner hideSplitDrag]; }
   return event;
  }
  if(event.keyCode!=53) return event;
  [owner stopSplitDragTracking]; owner.splitDragCancelled=YES; [owner hideSplitDrag]; return nil;
 }];
 self.splitDragTimer=[NSTimer timerWithTimeInterval:1.0/30.0 repeats:YES block:^(NSTimer* timer) {
  SlateDelegate* owner=weakSelf;
  if(!owner || !owner.splitSourceTab || !model.find(owner.splitSourceTab)) { [timer invalidate]; [owner stopSplitDragTracking]; [owner hideSplitDrag]; return; }
  const NSPoint screen=[owner splitDragPointer];
  const NSPoint local=[owner.window convertPointFromScreen:screen];
  const NSPoint listPoint=[owner.tabList convertPoint:local fromView:nil];
  const TabId target=[owner sidebarTabAtRow:[owner.tabList rowAtPoint:listPoint]];
  if(NSPointInRect(listPoint,owner.tabList.visibleRect) && target && target!=owner.splitSourceTab)
   [owner updateTabSplitIntent:owner.splitSourceTab target:target side:slate::SplitSide::Right atWindowPoint:local];
  else [owner updateSplitDragAtScreenPoint:screen tab:owner.splitSourceTab base:owner.splitDragBaseTab];
 }];
 [NSRunLoop.mainRunLoop addTimer:self.splitDragTimer forMode:NSRunLoopCommonModes];
 [NSRunLoop.mainRunLoop addTimer:self.splitDragTimer forMode:NSEventTrackingRunLoopMode];
}
- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation {
 const auto rows=[self sidebarRows];
 // Clamp drops below the trailing "+ New Tab" row so nothing lands after it.
 const NSInteger maxDropRow = (!rows.empty() && rows.back().kind == SideRow::Kind::NewTab)
  ? static_cast<NSInteger>(rows.size()) - 1 : static_cast<NSInteger>(rows.size());
 if(NSString* draggedGroup=[self sidebarDraggedGroup:info]) {
  [self clearDropHighlights];
  [self hideSplitDrag];
  NSInteger clamped = MIN(MAX(0, row), maxDropRow);
  if(operation == NSTableViewDropOn) {
   [tableView setDropRow:clamped dropOperation:NSTableViewDropAbove];
  } else if(clamped != row) {
   [tableView setDropRow:clamped dropOperation:NSTableViewDropAbove];
  }
  // Disallow dropping a group inside itself.
  const std::string gId = draggedGroup.UTF8String;
  if(clamped > 0 && static_cast<size_t>(clamped) < rows.size()) {
   const auto& above = rows[clamped - 1];
   const auto& below = rows[clamped];
   auto rowGroup = [&](const SideRow& sr) -> std::string {
    if(sr.kind == SideRow::Kind::Group) return sr.group;
    if(sr.kind == SideRow::Kind::Tab) {
     const auto* t = model.find(sr.tab);
     return t ? t->group_id : "";
    }
    return "";
   };
   if(rowGroup(above) == gId && rowGroup(below) == gId) return NSDragOperationNone;
  }
  return NSDragOperationMove;
 }

 const TabId source=[self sidebarDraggedTab:info];
 if(!source) { [self clearDropHighlights]; return NSDragOperationNone; }
 if(self.splitDragCancelled) { [self clearDropHighlights]; return NSDragOperationNone; }
 if(operation==NSTableViewDropOn) {
  if(row<0 || (size_t)row>=rows.size()) { [self clearDropHighlights]; return NSDragOperationNone; }
  if(rows[row].kind==SideRow::Kind::NewTab) {
   [self clearDropHighlights];
   [tableView setDropRow:maxDropRow dropOperation:NSTableViewDropAbove];
   return NSDragOperationMove;
  }
  if(rows[row].kind==SideRow::Kind::Tab) {
   if(rows[row].tab == source) { [self clearDropHighlights]; return NSDragOperationNone; }
   const auto* targetTab = model.find(rows[row].tab);
   if(targetTab && !targetTab->group_id.empty()) {
    [self setDropHighlightGroup:Text(targetTab->group_id) tab:0];
   } else {
    [self setDropHighlightGroup:nil tab:rows[row].tab];
   }
   [self hideSplitDrag];
   return NSDragOperationMove;
  }
  if(rows[row].kind==SideRow::Kind::Group) {
   [self setDropHighlightGroup:Text(rows[row].group) tab:0];
   [self hideSplitDrag];
   return NSDragOperationMove;
  }
  [self clearDropHighlights];
  return NSDragOperationNone;
 }
 [self clearDropHighlights];
 if(row > maxDropRow) [tableView setDropRow:maxDropRow dropOperation:NSTableViewDropAbove];
 [self hideSplitDrag];
 return NSDragOperationMove;
}
- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation {
 [self clearDropHighlights];
 const auto rows=[self sidebarRows];
 auto firstTabAtOrAfterRow = [&](NSInteger startRow, const std::string& skipGroup) -> TabId {
  for(NSInteger i = MAX(0, startRow); static_cast<size_t>(i) < rows.size(); ++i) {
   if(rows[i].kind == SideRow::Kind::Tab) {
    const auto* t = model.find(rows[i].tab);
    if(t && (skipGroup.empty() || t->group_id != skipGroup)) return t->id;
   } else if(rows[i].kind == SideRow::Kind::Group) {
    if(!skipGroup.empty() && rows[i].group == skipGroup) continue;
    for(const auto& t : model.tabs()) {
     if(!t.pinned && !self.detachedTabs[@(t.id)] && t.group_id == rows[i].group) return t.id;
    }
   }
  }
  return 0;
 };

 // Case 1: Reordering an entire Group block.
 if(NSString* draggedGroup=[self sidebarDraggedGroup:info]) {
  const std::string gId = draggedGroup.UTF8String;
  const TabId beforeTabId = firstTabAtOrAfterRow(row, gId);
  if(model.move_group_before(gId, beforeTabId)) {
   [self refresh];
   [self scheduleSave];
   return YES;
  }
  return NO;
 }

 const TabId draggedTabId=[self sidebarDraggedTab:info];
 if(!draggedTabId || row<0) return NO;
 if(self.splitDragCancelled) return NO;

 auto detachFromSplitIfNeeded = [&]() {
  if(workspace.member(draggedTabId)) {
   workspace.remove(draggedTabId);
   self.displayedSplitLeft = 0;
   self.displayedSplitRight = 0;
   self.displayedSplitSignature = @"";
  }
 };

 // Case 2: Dragging a Tab ONTO another Tab -> join its group OR create a new group in-place!
 if(dropOperation==NSTableViewDropOn && (size_t)row<rows.size() && rows[row].kind==SideRow::Kind::Tab) {
  const TabId target=rows[row].tab;
  if(!target || target==draggedTabId) return NO;
  const auto* targetTab=model.find(target);
  const auto* sourceTab=model.find(draggedTabId);
  if(!targetTab || !sourceTab) return NO;
  detachFromSplitIfNeeded();

  // Find the tab right after target so dragged lands immediately after target.
  TabId afterTarget = 0;
  bool seenTarget = false;
  for(const auto& t : model.tabs()) {
   if(t.id == target) { seenTarget = true; continue; }
   if(seenTarget && t.id != draggedTabId) { afterTarget = t.id; break; }
  }

  if(!targetTab->group_id.empty()) {
   const std::string targetGroup = targetTab->group_id;
   model.set_tab_group(draggedTabId, targetGroup);
   model.move_tab_before(draggedTabId, afterTarget);
   model.place_group_contiguous(targetGroup);
   model.set_group_collapsed(targetGroup, false);
  } else {
   try {
    const std::string autoTitle = SlateAutoGroupTitle({targetTab, sourceTab});
    const std::string newGroupId = model.add_group(autoTitle);
    model.set_tab_group(target, newGroupId);
    model.set_tab_group(draggedTabId, newGroupId);
    model.move_tab_before(draggedTabId, afterTarget);
    model.place_group_contiguous(newGroupId);
   } catch(const std::exception&) {
    NSBeep();
    return NO;
   }
  }
  [self hideSplitDrag];
  [self refresh];
  [self scheduleSave];
  return YES;
 }

 // Case 3: Dragging a Tab ONTO a Group Header -> add tab to the end of that group.
 if(dropOperation == NSTableViewDropOn && static_cast<size_t>(row) < rows.size() && rows[row].kind == SideRow::Kind::Group) {
  const std::string targetGroupId = rows[row].group;
  if(!model.find_group(targetGroupId)) return NO;
  detachFromSplitIfNeeded();
  // Find the first tab AFTER all current members of targetGroupId so dragged lands at the group's end.
  TabId afterGroup = 0;
  bool inTarget = false;
  for(const auto& t : model.tabs()) {
   if(t.id == draggedTabId) continue;
   if(t.group_id == targetGroupId) { inTarget = true; continue; }
   if(inTarget) { afterGroup = t.id; break; }
  }
  model.set_tab_group(draggedTabId, targetGroupId);
  model.move_tab_before(draggedTabId, afterGroup);
  model.place_group_contiguous(targetGroupId);
  [self hideSplitDrag];
  [self refresh];
  [self scheduleSave];
  return YES;
 }

 // Case 4: Dragging a Tab BETWEEN rows -> enter/stay in group if between group rows, else ungroup in-place.
 std::string targetGroupId = "";
 TabId beforeTabId = firstTabAtOrAfterRow(row, "");

 const BOOL hasBelow = (static_cast<size_t>(row) < rows.size());
 const BOOL hasAbove = (row > 0 && static_cast<size_t>(row - 1) < rows.size());
 if(hasBelow && rows[row].kind == SideRow::Kind::Tab) {
  const auto* belowTab = model.find(rows[row].tab);
  if(belowTab && !belowTab->group_id.empty()) {
   // Only enter/stay in belowTab's group if the row above is part of the same group (header or member).
   if(hasAbove) {
    const auto& above = rows[row - 1];
    if(above.kind == SideRow::Kind::Group && above.group == belowTab->group_id) {
     targetGroupId = belowTab->group_id;
    } else if(above.kind == SideRow::Kind::Tab) {
     const auto* aboveTab = model.find(above.tab);
     if(aboveTab && aboveTab->group_id == belowTab->group_id) targetGroupId = belowTab->group_id;
    }
   }
  }
 }

 if(workspace.member(draggedTabId)) {
  if(beforeTabId && workspace.same_pair(draggedTabId,beforeTabId)) return NO;
  detachFromSplitIfNeeded();
 }
 model.set_tab_group(draggedTabId, targetGroupId);
 if(beforeTabId != draggedTabId) model.move_tab_before(draggedTabId, beforeTabId);
 if(!targetGroupId.empty()) model.place_group_contiguous(targetGroupId);
 [self hideSplitDrag];
 [self refresh];
 [self scheduleSave];
 return YES;
}
- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
 [self clearDropHighlights];
 [self stopSplitDragTracking];
 self.groupDragStarted = NO;
 const TabId draggedTabId=self.splitSourceTab;
 self.splitDragCandidateTab=0;
 if(self.splitDragCancelled || !draggedTabId || !model.find(draggedTabId)) {
  self.splitSourceTab=0;
  self.splitDragCancelled=NO;
  self.splitDragBaseTab=0;
  [self hideSplitDrag];
  return;
 }
 // Keep self.splitSourceTab alive during finishSplitDragAtScreenPoint: so sidebarLiveDrag stays YES!
 const TabId base=self.splitDragBaseTab ? self.splitDragBaseTab : model.selected();
 const NSPoint winPt=[self.window convertPointFromScreen:screenPoint];
 const NSPoint pagePt=[self.content convertPoint:winPt fromView:nil];
 const BOOL overPage=self.content && NSPointInRect(pagePt, self.content.bounds);
 if(overPage && self.splitDropSide != 0 && !self.splitOverlay.hidden) {
  const BOOL didSplit=[self finishSplitDragAtScreenPoint:screenPoint tab:draggedTabId base:base];
  self.splitSourceTab=0;
  self.splitDragBaseTab=0;
  if(didSplit) return;
 }
 // A native drop receiver (such as tabList reorder) already applied an accepted drop.
 if(operation!=NSDragOperationNone) {
  self.splitSourceTab=0; self.splitDragBaseTab=0; [self hideSplitDrag]; return;
 }
 const BOOL didSplit=[self dropTab:draggedTabId atScreenPoint:screenPoint] || [self finishSplitDragAtScreenPoint:screenPoint tab:draggedTabId base:base];
 self.splitSourceTab=0;
 self.splitDragBaseTab=0;
 if(didSplit) return;
 // Only tear off into a new window when released genuinely OUTSIDE the browser window.
 // Dropping in the middle of the page inside the window cleanly cancels instead of tearing off.
 const BOOL outsideWindow = !NSPointInRect(screenPoint, NSInsetRect(self.window.frame, -16, -16));
 [self hideSplitDrag];
 if(outsideWindow) [self tearOffTab:draggedTabId atScreenPoint:screenPoint];
}
- (NSInteger)groupRowPositionForRow:(NSInteger)row outGroupId:(NSString* __autoreleasing *)outGroupId {
 const auto& rows=[self sidebarRows];
 if(row<0 || static_cast<size_t>(row)>=rows.size() || [self sidebarIconRail]) {
  if(outGroupId) *outGroupId=nil;
  return 0;
 }
 const auto& cur=rows[row];
 if(cur.kind==SideRow::Kind::Group) {
  if(outGroupId) *outGroupId=Text(cur.group);
  const BOOL hasChild=(static_cast<size_t>(row+1)<rows.size() && rows[row+1].kind==SideRow::Kind::Tab);
  if(hasChild) {
   const auto* nextTab=model.find(rows[row+1].tab);
   if(nextTab && nextTab->group_id==cur.group) return 1; // expanded group header
  }
  return 4; // collapsed or empty group header
 }
 if(cur.kind==SideRow::Kind::Tab) {
  const auto* tab=model.find(cur.tab);
  if(tab && !tab->group_id.empty()) {
   if(outGroupId) *outGroupId=Text(tab->group_id);
   BOOL nextSame=NO;
   if(static_cast<size_t>(row+1)<rows.size() && rows[row+1].kind==SideRow::Kind::Tab) {
    const auto* nextTab=model.find(rows[row+1].tab);
    if(nextTab && nextTab->group_id==tab->group_id) nextSame=YES;
   }
   return nextSame ? 2 : 3; // 2=middle member, 3=last member
  }
 }
 if(outGroupId) *outGroupId=nil;
 return 0;
}
- (void)updateSidebarGroupHover:(NSString*)groupId {
 if((!self.hoveredGroupId && !groupId) || [self.hoveredGroupId isEqualToString:groupId]) return;
 NSString* oldGroup = self.hoveredGroupId;
 self.hoveredGroupId = groupId;
 if(!self.tabList) return;
 const NSInteger n = self.tabList.numberOfRows;
 for(NSInteger r = 0; r < n; ++r) {
  NSTableRowView* rv = [self.tabList rowViewAtRow:r makeIfNecessary:NO];
  if(![rv isKindOfClass:SlateCapsuleRow.class]) continue;
  SlateCapsuleRow* cap = (SlateCapsuleRow*)rv;
  if((oldGroup && [cap.containerGroupId isEqualToString:oldGroup]) ||
     (groupId && [cap.containerGroupId isEqualToString:groupId])) {
   cap.hoverTransitioning = YES;
   [cap updateLayer];
   cap.hoverTransitioning = NO;
  }
 }
}
- (CGFloat)tableView:(NSTableView*)table heightOfRow:(NSInteger)row {
 const auto& rows=[self sidebarRows];
 if([self sidebarIconRail]) return kRailRow;
 if(row<0 || static_cast<size_t>(row)>=rows.size()) return kArdiaRowPitch;
 if(rows[row].kind==SideRow::Kind::Group) return kArdiaRowPitch;
 if(rows[row].kind==SideRow::Kind::NewTab) return kArdiaRowPitch;
 NSString* gid=nil;
 const NSInteger gPos=[self groupRowPositionForRow:row outGroupId:&gid];
 return (gPos==3) ? (kArdiaRowPitch + 4.0) : kArdiaRowPitch;
}
- (NSTableRowView*)tableView:(NSTableView*)table rowViewForRow:(NSInteger)row {
 static NSUserInterfaceItemIdentifier const kRowReuseId = @"SlateCapsuleRow";
 SlateCapsuleRow* rowView = (SlateCapsuleRow*)[table makeViewWithIdentifier:kRowReuseId owner:self];
 if(![rowView isKindOfClass:SlateCapsuleRow.class]) {
  rowView=[[SlateCapsuleRow alloc] initWithFrame:NSZeroRect];
  rowView.identifier=kRowReuseId;
 }
 rowView.owner=self;
 rowView.tabId=0;
 rowView.groupId=nil;
 rowView.containerGroupId=nil;
 rowView.groupPos=0;
 rowView.isNewTabRow=NO;
 rowView.hovered=NO;
 const auto& rows=[self sidebarRows];
 if(row>=0 && static_cast<size_t>(row)<rows.size()) {
  NSString* gid=nil;
  rowView.groupPos=[self groupRowPositionForRow:row outGroupId:&gid];
  rowView.containerGroupId=gid;
  if(rows[row].kind==SideRow::Kind::Tab) rowView.tabId=rows[row].tab;
  else if(rows[row].kind==SideRow::Kind::Group) rowView.groupId=Text(rows[row].group);
  else if(rows[row].kind==SideRow::Kind::NewTab) rowView.isNewTabRow=YES;
 }
 return rowView;
}
- (void)tableView:(NSTableView*)table didAddRowView:(NSTableRowView*)rowView forRow:(NSInteger)row {
 if(![rowView isKindOfClass:SlateCapsuleRow.class]) return;
 SlateCapsuleRow* capsule = (SlateCapsuleRow*)rowView;
 capsule.owner=self;
 const auto& rows=[self sidebarRows];
 if(row<0 || static_cast<size_t>(row)>=rows.size()) return;
 NSString* gid=nil;
 capsule.groupPos=[self groupRowPositionForRow:row outGroupId:&gid];
 capsule.containerGroupId=gid;
 if(rows[row].kind==SideRow::Kind::Tab) {
  capsule.tabId=rows[row].tab;
  capsule.groupId=nil;
  capsule.isNewTabRow=NO;
 } else if(rows[row].kind==SideRow::Kind::Group) {
  capsule.tabId=0;
  capsule.groupId=Text(rows[row].group);
  capsule.isNewTabRow=NO;
 } else if(rows[row].kind==SideRow::Kind::NewTab) {
  capsule.tabId=0;
  capsule.groupId=nil;
  capsule.isNewTabRow=YES;
 }
 [capsule setNeedsDisplay:YES];
}
- (BOOL)tableView:(NSTableView*)table shouldSelectRow:(NSInteger)row {
 const auto rows=[self sidebarRows];
 if(row<0 || static_cast<size_t>(row)>=rows.size()) return NO;
 return rows[row].kind==SideRow::Kind::Tab;
}
- (NSView*)tableView:(NSTableView*)table viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
 const auto rows=[self sidebarRows];
 if(row<0 || static_cast<size_t>(row)>=rows.size()) return [NSTextField labelWithString:@""];
 if(rows[row].kind==SideRow::Kind::NewTab) {
  const BOOL rail=[self sidebarIconRail];
  static NSUserInterfaceItemIdentifier const kAddRowId = @"SlateInlineAddRow";
  SlateInlineAddRow* cell=(SlateInlineAddRow*)[table makeViewWithIdentifier:kAddRowId owner:self];
  if(![cell isKindOfClass:SlateInlineAddRow.class]) {
   cell=[[SlateInlineAddRow alloc] initWithFrame:NSZeroRect];
   cell.identifier=kAddRowId;
  }
  cell.owner=self;
  cell.isRail=rail;
  cell.autoresizingMask=NSViewWidthSizable | NSViewHeightSizable;
  return cell;
 }
 if(rows[row].kind==SideRow::Kind::Group) {
  const auto* group=model.find_group(rows[row].group);
  const BOOL rail=[self sidebarIconRail];
  static NSUserInterfaceItemIdentifier const kGroupCellId = @"SlateGroupHeader";
  SlateGroupHeader* cell=(SlateGroupHeader*)[table makeViewWithIdentifier:kGroupCellId owner:self];
  if(![cell isKindOfClass:SlateGroupHeader.class]) {
   cell=[[SlateGroupHeader alloc] initWithFrame:NSZeroRect];
   cell.identifier=kGroupCellId;
  }
  cell.owner=self;
  cell.hovering=NO;
  cell.autoresizingMask=NSViewWidthSizable | NSViewHeightSizable;
  if(group) {
   const BOOL animateChevron = self.pendingFoldGroupId.length && [self.pendingFoldGroupId isEqualToString:Text(group->id)];
   [cell configureWithGroup:*group isRail:rail animateChevron:animateChevron];
  }
  return cell;
 }
 const auto* tab=model.find(rows[row].tab); if(!tab) return [NSTextField labelWithString:@""];
 const BOOL rail=[self sidebarIconRail];
 static NSUserInterfaceItemIdentifier const kTabCellId = @"SlateSideRowCell";
 SlateSideRowCell* cell=(SlateSideRowCell*)[table makeViewWithIdentifier:kTabCellId owner:self];
 if(![cell isKindOfClass:SlateSideRowCell.class]) {
  cell=[[SlateSideRowCell alloc] initWithFrame:NSZeroRect];
  cell.identifier=kTabCellId;
 }
 cell.owner=self;
 cell.hovering=NO;
 cell.autoresizingMask=NSViewWidthSizable | NSViewHeightSizable;
 [cell configureWithTab:*tab isRail:rail];
 return cell;
}
- (void)tableViewSelectionDidChange:(NSNotification*)notification {
 if(self.updatingList || self.quitting || self.splitDragCandidateTab) return;
 const auto rows=[self sidebarRows];
 const NSInteger row=self.tabList.selectedRow;
 if(row>=0 && static_cast<size_t>(row)<rows.size() && rows[row].kind==SideRow::Kind::Tab && rows[row].tab!=model.selected())
  [self activateTab:rows[row].tab];
}
- (void)menuNeedsUpdate:(NSMenu*)menu {
 if(menu==self.extensionsMenu) {
  [self populateExtensionsMenu:menu];
  return;
 }
 if(menu!=self.tabList.menu) return;
 const auto rows=[self sidebarRows];
 const NSInteger row=self.tabList.clickedRow>=0 ? self.tabList.clickedRow : self.tabList.selectedRow;
 [menu removeAllItems];
 NSMenu* source=(row>=0 && static_cast<size_t>(row)<rows.size() && rows[row].kind==SideRow::Kind::Group)
  ? [self groupMenu:Text(rows[row].group)] :
    (row>=0 && static_cast<size_t>(row)<rows.size() && rows[row].kind==SideRow::Kind::Tab
      ? [self tabMenuForTab:rows[row].tab] : [self tabMenu]);
 while(source.numberOfItems) {
  NSMenuItem* item=[source itemAtIndex:0];
  [source removeItem:item];
  [menu addItem:item];
 }
}
- (NSMenu*)tabMenu {
 const auto* tab=model.find(model.selected());
 NSMenu* menu=[[NSMenu alloc] init];
 NSMenuItem* siteInfo = [menu addItemWithTitle:@"Site Information…" action:@selector(showSiteCard:) keyEquivalent:@"i"];
 siteInfo.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 siteInfo.target = self;
 if(tab) siteInfo.representedObject = @(tab->id);
 NSMenuItem* pin=[menu addItemWithTitle:(tab && tab->pinned) ? @"Unpin Tab" : @"Pin Tab" action:@selector(togglePin:) keyEquivalent:@""];
 pin.target=self;
 NSMenuItem* keep=[menu addItemWithTitle:@"Keep loaded" action:@selector(toggleProtection:) keyEquivalent:@""];
 keep.target=self; keep.state=tab && tab->protected_content ? NSControlStateValueOn : NSControlStateValueOff;
 NSMenuItem* groupItem=[menu addItemWithTitle:@"Move to Group" action:nil keyEquivalent:@""];
 groupItem.submenu=[self groupPickMenu];
 NSMenuItem* incogTab=[menu addItemWithTitle:@"New Incognito Tab" action:@selector(newIncognitoTab:) keyEquivalent:@"P"];
 incogTab.keyEquivalentModifierMask=NSEventModifierFlagCommand | NSEventModifierFlagShift;
 incogTab.target=self;
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* newTabItem=[menu addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
 newTabItem.target=self;
 NSMenuItem* reopenTab=[menu addItemWithTitle:@"Reopen Closed Tab" action:@selector(reopenClosedTab:) keyEquivalent:@"T"];
 reopenTab.keyEquivalentModifierMask=NSEventModifierFlagCommand | NSEventModifierFlagShift;
 reopenTab.target=self;
 reopenTab.enabled=(self.recentlyClosedTabs.count > 0);
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* unload=[menu addItemWithTitle:@"Unload Tab…" action:@selector(unloadTab:) keyEquivalent:@"u"];
 unload.keyEquivalentModifierMask=NSEventModifierFlagCommand | NSEventModifierFlagOption;
 unload.target=self;
 NSMenuItem* restore=[menu addItemWithTitle:@"Restore Tab" action:@selector(restoreTab:) keyEquivalent:@""];
 restore.target=self;
 NSMenuItem* close=[menu addItemWithTitle:@"Close Tab" action:@selector(closeTab:) keyEquivalent:@"w"];
 close.target=self;
 return menu;
}
- (NSMenu*)tabStripMenu {
 NSMenu* menu=[[NSMenu alloc] initWithTitle:@"Tab Strip"];
 NSMenuItem* newTabItem=[menu addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
 newTabItem.target=self;

 NSMenuItem* reopenTab=[menu addItemWithTitle:@"Reopen Closed Tab" action:@selector(reopenClosedTab:) keyEquivalent:@"T"];
 reopenTab.keyEquivalentModifierMask=NSEventModifierFlagCommand | NSEventModifierFlagShift;
 reopenTab.target=self;
 reopenTab.enabled=(self.recentlyClosedTabs.count > 0);

 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* bookmarkAll=[menu addItemWithTitle:@"Bookmark All Tabs…" action:@selector(bookmarkAllTabs:) keyEquivalent:@""];
 bookmarkAll.target=self;
 return menu;
}
- (NSMenu*)groupPickMenu {
 NSMenu* menu=[[NSMenu alloc] init];
 const BOOL dark=[self isDarkAppearance];
 NSMenuItem* none=[menu addItemWithTitle:@"None" action:@selector(assignTabGroup:) keyEquivalent:@""];
 none.target=self; none.representedObject=@"";
 const auto* tab=model.find(model.selected());
 none.state=tab && tab->group_id.empty() ? NSControlStateValueOn : NSControlStateValueOff;
 if(!model.groups().empty()) [menu addItem:[NSMenuItem separatorItem]];
 for(const auto& group:model.groups()) {
  NSMenuItem* item=[menu addItemWithTitle:Text(group.title) action:@selector(assignTabGroup:) keyEquivalent:@""];
  item.target=self; item.representedObject=Text(group.id);
  item.image=SlateGroupSwatchImage(group.color, dark);
  item.state=tab && tab->group_id==group.id ? NSControlStateValueOn : NSControlStateValueOff;
 }
 [menu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* create=[menu addItemWithTitle:@"New Group" action:@selector(newTabGroup:) keyEquivalent:@""];
 create.target=self;
 if(@available(macOS 11.0, *)) create.image=SlateCachedSymbol(@"folder.badge.plus", nil, 12.0, NSFontWeightMedium);
 return menu;
}
- (NSMenu*)groupColorSubmenuForGroup:(NSString*)groupId currentColor:(const std::string&)currentColor {
 NSMenu* menu=[[NSMenu alloc] initWithTitle:@"Color"];
 const BOOL dark=[self isDarkAppearance];
 auto addColorItem = [&](NSString* title, NSString* colorKey) {
  NSMenuItem* item=[menu addItemWithTitle:title action:@selector(setGroupColorMenuItem:) keyEquivalent:@""];
  item.target=self;
  item.representedObject=@{@"group": groupId ?: @"", @"color": colorKey ?: @""};
  item.image=SlateGroupSwatchImage(colorKey.UTF8String ?: "", dark);
  item.state=(currentColor == std::string(colorKey.UTF8String ?: "")) ? NSControlStateValueOn : NSControlStateValueOff;
 };
 addColorItem(@"None", @"none");
 addColorItem(@"Neutral", @"");
 [menu addItem:[NSMenuItem separatorItem]];
 for(const auto& spec : kSlateGroupColors) {
  addColorItem(Text(spec.name), Text(spec.id));
 }
 return menu;
}
- (NSMenu*)groupMenu:(NSString*)groupId {
 NSMenu* menu=[[NSMenu alloc] init];
 const auto* group=model.find_group(groupId.UTF8String ?: "");
 const std::string curColor = group ? group->color : "";

 NSMenuItem* newTab=[menu addItemWithTitle:@"New Tab in Group" action:@selector(newTabInGroupMenuItem:) keyEquivalent:@""];
 newTab.target=self; newTab.representedObject=groupId;
 if(@available(macOS 11.0, *)) newTab.image=SlateCachedSymbol(@"plus.app", nil, 12.0, NSFontWeightMedium);

 NSMenuItem* copyLinks=[menu addItemWithTitle:@"Copy All Links" action:@selector(copyGroupLinksMenuItem:) keyEquivalent:@""];
 copyLinks.target=self; copyLinks.representedObject=groupId;
 if(@available(macOS 11.0, *)) copyLinks.image=SlateCachedSymbol(@"link", nil, 12.0, NSFontWeightMedium);

 NSMenuItem* dup=[menu addItemWithTitle:@"Duplicate Group" action:@selector(duplicateGroupMenuItem:) keyEquivalent:@""];
 dup.target=self; dup.representedObject=groupId;
 if(@available(macOS 11.0, *)) dup.image=SlateCachedSymbol(@"plus.square.on.square", nil, 12.0, NSFontWeightMedium);

 [menu addItem:[NSMenuItem separatorItem]];

 NSMenuItem* rename=[menu addItemWithTitle:@"Rename" action:@selector(renameTabGroup:) keyEquivalent:@""];
 rename.target=self; rename.representedObject=groupId;
 if(@available(macOS 11.0, *)) rename.image=SlateCachedSymbol(@"pencil", nil, 12.0, NSFontWeightMedium);

 NSMenuItem* colorItem=[menu addItemWithTitle:@"Color" action:nil keyEquivalent:@""];
 colorItem.submenu=[self groupColorSubmenuForGroup:groupId currentColor:curColor];
 if(@available(macOS 11.0, *)) colorItem.image=SlateCachedSymbol(@"paintpalette", nil, 12.0, NSFontWeightMedium);

 NSMenuItem* fold=[menu addItemWithTitle:(group && group->collapsed) ? @"Expand Group" : @"Collapse Group" action:@selector(toggleNamedGroup:) keyEquivalent:@""];
 fold.target=self; fold.representedObject=groupId;
 if(@available(macOS 11.0, *)) fold.image=SlateCachedSymbol((group && group->collapsed) ? @"chevron.down" : @"chevron.up", nil, 11.0, NSFontWeightMedium);

 [menu addItem:[NSMenuItem separatorItem]];

 NSMenuItem* ungroup=[menu addItemWithTitle:@"Ungroup" action:@selector(ungroupTabGroup:) keyEquivalent:@""];
 ungroup.target=self; ungroup.representedObject=groupId;
 if(@available(macOS 11.0, *)) ungroup.image=SlateCachedSymbol(@"folder.badge.minus", nil, 12.0, NSFontWeightMedium);

 NSMenuItem* closeGrp=[menu addItemWithTitle:@"Close Group" action:@selector(closeTabGroupMenuItem:) keyEquivalent:@""];
 closeGrp.target=self; closeGrp.representedObject=groupId;
 if(@available(macOS 11.0, *)) closeGrp.image=SlateCachedSymbol(@"xmark", nil, 11.0, NSFontWeightMedium);

 return menu;
}
- (std::string)groupColorIdForGroup:(NSString*)groupId {
 if(!groupId.length) return {};
 const auto* g=model.find_group(groupId.UTF8String);
 return g ? g->color : std::string();
}
- (NSUInteger)tabCountInGroup:(NSString*)groupId {
 if(!groupId.length) return 0;
 const std::string gid = groupId.UTF8String;
 NSUInteger count = 0;
 for(const auto& t : model.tabs()) {
  if(!t.pinned && !self.detachedTabs[@(t.id)] && t.group_id == gid) ++count;
 }
 return count;
}
- (void)beginInlineRenameForGroup:(NSString*)groupId {
 if(!groupId.length || !model.find_group(groupId.UTF8String)) return;
 self.renamingGroupId = groupId;
 [self refresh];
 auto focusHeader = ^{
  if(![self.renamingGroupId isEqualToString:groupId]) return;
  if([self sidebarRevealed] && ![self sidebarIconRail] && self.tabList) {
   const auto& rows = [self sidebarRows];
   for(size_t i = 0; i < rows.size(); ++i) {
    if(rows[i].kind == SideRow::Kind::Group && [Text(rows[i].group) isEqualToString:groupId]) {
     [self.tabList scrollRowToVisible:static_cast<NSInteger>(i)];
     NSView* v = [self.tabList viewAtColumn:0 row:static_cast<NSInteger>(i) makeIfNecessary:YES];
     if([v isKindOfClass:SlateGroupHeader.class]) [(SlateGroupHeader*)v focusInlineRename];
     break;
    }
   }
  } else if([self stripRevealed] && self.tabPills) {
   for(NSView* v in self.tabPills.arrangedSubviews) {
    if([v isKindOfClass:SlateTabGroupPill.class] && [((SlateTabGroupPill*)v).groupId isEqualToString:groupId]) {
     [(SlateTabGroupPill*)v focusInlineRename];
     break;
    }
   }
  }
 };
 focusHeader();
 dispatch_async(dispatch_get_main_queue(), focusHeader);
}
- (void)commitInlineRenameForGroup:(NSString*)groupId title:(NSString*)title {
 if(self.renamingGroupId && [self.renamingGroupId isEqualToString:groupId]) self.renamingGroupId = nil;
 if(groupId.length && title.length) {
  model.rename_group(groupId.UTF8String, title.UTF8String);
 }
 [self refresh];
 [self scheduleSave];
}
- (void)cancelInlineRenameForGroup:(NSString*)groupId {
 (void)groupId;
 self.renamingGroupId = nil;
 [self refresh];
}
- (void)newTabInGroup:(NSString*)groupId {
 if(self.quitting || !groupId.length) return;
 const std::string gid = groupId.UTF8String;
 if(!model.find_group(gid)) return;
 try {
  [self rememberSwitcherTab:model.selected()];
  const TabId newId = model.add("about:blank", false);
  model.set_tab_group(newId, gid);
  model.place_group_contiguous(gid);
  model.set_group_collapsed(gid, false);
  [self activateTab:newId];
  [self refresh];
  [self scheduleSave];
  [self focusAddress:nil];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)newTabInGroupMenuItem:(NSMenuItem*)sender {
 NSString* gid = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 [self newTabInGroup:gid];
}
- (void)copyGroupLinks:(NSString*)groupId {
 if(!groupId.length) return;
 const std::string gid = groupId.UTF8String;
 NSMutableArray<NSString*>* urls = [NSMutableArray array];
 for(const auto& t : model.tabs()) {
  if(t.group_id == gid && !t.url.empty() && t.url != "about:blank") {
   [urls addObject:Text(t.url)];
  }
 }
 if(!urls.count) return;
 NSPasteboard* pb = [NSPasteboard generalPasteboard];
 [pb clearContents];
 [pb setString:[urls componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
}
- (void)copyGroupLinksMenuItem:(NSMenuItem*)sender {
 NSString* gid = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 [self copyGroupLinks:gid];
}
- (void)duplicateGroupWithId:(NSString*)groupId {
 if(self.quitting || !groupId.length) return;
 const std::string gid = groupId.UTF8String;
 const auto* srcGroup = model.find_group(gid);
 if(!srcGroup) return;
 const std::string titleCopy = srcGroup->title;
 const std::string colorCopy = srcGroup->color;
 std::vector<std::pair<std::string, std::string>> copies;
 for(const auto& t : model.tabs()) {
  if(t.group_id == gid && !t.pinned && !self.detachedTabs[@(t.id)]) {
   copies.emplace_back(t.url, t.title);
  }
 }
 if(copies.empty()) return;
 try {
  const std::string newGid = model.add_group(titleCopy);
  if(!colorCopy.empty()) model.set_group_color(newGid, colorCopy);
  TabId firstNew = 0;
  for(const auto& [url, title] : copies) {
   const TabId tid = model.add(url, false);
   if(!title.empty()) model.update(tid, {}, title);
   model.set_tab_group(tid, newGid);
   if(!firstNew) firstNew = tid;
  }
  model.place_group_contiguous(newGid);
  if(firstNew) [self activateTab:firstNew];
  [self refresh];
  [self scheduleSave];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)duplicateGroupMenuItem:(NSMenuItem*)sender {
 NSString* gid = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 [self duplicateGroupWithId:gid];
}
- (void)setGroupColor:(NSString*)colorId forGroup:(NSString*)groupId {
 if(!groupId.length) return;
 if(model.set_group_color(groupId.UTF8String, colorId.UTF8String ?: "")) {
  [self refresh];
  [self scheduleSave];
 }
}
- (void)setGroupColorMenuItem:(NSMenuItem*)sender {
 NSDictionary* info = [sender.representedObject isKindOfClass:NSDictionary.class] ? sender.representedObject : nil;
 if(!info) return;
 [self setGroupColor:info[@"color"] forGroup:info[@"group"]];
}
- (void)ungroupWithId:(NSString*)groupId {
 if(!groupId.length) return;
 if([self.renamingGroupId isEqualToString:groupId]) self.renamingGroupId = nil;
 if(model.remove_group(groupId.UTF8String)) {
  [self refresh];
  [self scheduleSave];
 }
}
- (void)ungroupTabGroup:(NSMenuItem*)sender {
 NSString* gid = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 [self ungroupWithId:gid];
}
- (void)closeGroupWithId:(NSString*)groupId {
 if(!groupId.length) return;
 const std::string gid = groupId.UTF8String;
 if([self.renamingGroupId isEqualToString:groupId]) self.renamingGroupId = nil;
 std::vector<TabId> members;
 for(const auto& t : model.tabs()) {
  if(t.group_id == gid) members.push_back(t.id);
 }
 if(members.empty()) {
  model.remove_group(gid);
  [self refresh];
  [self scheduleSave];
  return;
 }
 for(TabId tid : members) {
  [self closeTabWithId:tid];
 }
 // Remove group record if still present (e.g. closing tabs asynchronously or empty).
 bool anyLeft = false;
 for(const auto& t : model.tabs()) if(t.group_id == gid) { anyLeft = true; break; }
 if(!anyLeft) model.remove_group(gid);
 [self refresh];
 [self scheduleSave];
}
- (void)closeTabGroupMenuItem:(NSMenuItem*)sender {
 NSString* gid = [sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 [self closeGroupWithId:gid];
}
- (void)newGroupWithTabMenuItem:(NSMenuItem*)sender {
 const TabId tid = [sender.representedObject isKindOfClass:NSNumber.class]
  ? static_cast<TabId>([sender.representedObject unsignedLongLongValue]) : model.selected();
 const auto* tab = model.find(tid);
 if(!tab || tab->pinned) return;
 try {
  const std::string title = SlateAutoGroupTitle({tab});
  const std::string gid = model.add_group(title);
  model.set_tab_group(tid, gid);
  model.place_group_contiguous(gid);
  if((self.verticalTabs && !self.tabsCollapsed && ![self sidebarIconRail]) || [self stripRevealed]) {
   [self beginInlineRenameForGroup:Text(gid)];
  } else {
   [self refresh];
  }
  [self scheduleSave];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)removeTabFromGroupMenuItem:(NSMenuItem*)sender {
 const TabId tid = [sender.representedObject isKindOfClass:NSNumber.class]
  ? static_cast<TabId>([sender.representedObject unsignedLongLongValue]) : model.selected();
 if(model.set_tab_group(tid, "")) {
  [self refresh];
  [self scheduleSave];
 }
}
- (void)moveTabToGroupMenuItem:(NSMenuItem*)sender {
 NSDictionary* info = [sender.representedObject isKindOfClass:NSDictionary.class] ? sender.representedObject : nil;
 if(!info) return;
 const TabId tid = static_cast<TabId>([info[@"tab"] unsignedLongLongValue]);
 NSString* gid = [info[@"group"] isKindOfClass:NSString.class] ? info[@"group"] : @"";
 if(!tid || !gid.length) return;
 if(model.set_tab_group(tid, gid.UTF8String)) {
  model.place_group_contiguous(gid.UTF8String);
  model.set_group_collapsed(gid.UTF8String, false);
  [self refresh];
  [self scheduleSave];
 }
}
- (void)assignTabGroup:(NSMenuItem*)sender {
 NSString* groupId=[sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 const std::string gid = groupId.UTF8String ?: "";
 if(!model.set_tab_group(model.selected(), gid)) return;
 if(!gid.empty()) {
  model.place_group_contiguous(gid);
  model.set_group_collapsed(gid, false);
 }
 [self refresh]; [self scheduleSave];
}
- (void)toggleGroupCollapsed:(NSString*)groupId {
 if(!groupId.length) return;
 const auto* group=model.find_group(groupId.UTF8String);
 if(!group) return;
 self.pendingFoldGroupId = groupId;
 model.set_group_collapsed(groupId.UTF8String, !group->collapsed);
 [self refresh]; [self scheduleSave];
 self.pendingFoldGroupId = nil;
}
- (void)toggleNamedGroup:(NSMenuItem*)sender {
 [self toggleGroupCollapsed:[sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @""];
}
- (void)newTabGroup:(id)sender {
 (void)sender;
 const TabId tid = [self activeBrowserTab];
 const auto* tab = model.find(tid);
 if(!tab) return;
 try {
  const std::string title = SlateAutoGroupTitle({tab});
  const std::string gid = model.add_group(title);
  if(!tab->pinned) {
   model.set_tab_group(tid, gid);
   model.place_group_contiguous(gid);
  }
  if((self.verticalTabs && !self.tabsCollapsed && ![self sidebarIconRail]) || [self stripRevealed]) {
   [self beginInlineRenameForGroup:Text(gid)];
  } else {
   [self refresh];
  }
  [self scheduleSave];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)renameTabGroup:(NSMenuItem*)sender {
 NSString* groupId=[sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 if(!groupId.length || !model.find_group(groupId.UTF8String)) return;
 if((self.verticalTabs && !self.tabsCollapsed && ![self sidebarIconRail]) || [self stripRevealed]) {
  [self beginInlineRenameForGroup:groupId];
  return;
 }
 const auto* group=model.find_group(groupId.UTF8String);
 NSAlert* alert=[[NSAlert alloc] init];
 alert.messageText=@"Rename group";
 NSTextField* field=[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,220,24)];
 field.stringValue=Text(group->title);
 alert.accessoryView=field;
 [alert addButtonWithTitle:@"Rename"]; [alert addButtonWithTitle:@"Cancel"];
 [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
  if(response!=NSAlertFirstButtonReturn || self.quitting) return;
  if(model.rename_group(groupId.UTF8String ?: "", field.stringValue.UTF8String ?: "")) {
   [self refresh]; [self scheduleSave];
  }
 }];
}
- (void)deleteTabGroup:(NSMenuItem*)sender {
 NSString* groupId=[sender.representedObject isKindOfClass:NSString.class] ? sender.representedObject : @"";
 [self ungroupWithId:groupId];
}
- (void)updateBookmarkChrome {
 if(!self.bookmarkButton) return;
 const auto* tab=model.find(model.selected());
 const BOOL saved=tab && [[SlateBookmarks sharedStore] containsURL:Text(tab->url)];
 NSString* symbol=saved ? @"star.fill" : @"star";
 NSImage* image=SlateCachedSymbol(symbol, @"Bookmark", 0, NSFontWeightRegular)
  ?: SlateCachedSymbol(@"bookmark", @"Bookmark", 0, NSFontWeightRegular);
 self.bookmarkButton.image=image;
 self.bookmarkButton.toolTip=saved ? @"Bookmarks (⌘D to toggle)" : @"Bookmarks (⌘D to add)";
 self.bookmarkButton.enabled=tab && tab->url.rfind("http",0)==0;
 self.bookmarkButton.contentTintColor=saved ? [NSColor colorWithCalibratedRed:0.96 green:0.72 blue:0.18 alpha:1.0] : (self.barInk ?: NSColor.labelColor);
}
- (void)toggleBookmark:(id)sender {
 const auto* tab=model.find([self activeBrowserTab]);
 if(!tab || tab->url.rfind("http",0)!=0) { NSBeep(); return; }
 NSString* url = Text(tab->url);
 SlateBookmarks* store = [SlateBookmarks sharedStore];
 SlateBookmark* existing = [store findURL:url];
 if(existing) {
  [store removeWithIdentifier:existing.identifier];
 } else {
  NSString* title = tab->title.empty() ? Text(tab->url) : Text(tab->title);
  [store addURL:url title:title];
 }
 [self updateBookmarkChrome];
 [self rebuildBookmarksBar];
 [self rebuildBookmarksMenu];
 [self rebuildHome];
 [self scheduleSave];
}
- (void)toggleBookmarksDropdown:(id)sender {
 [[SlateBookmarksDropdown sharedDropdown] setOwner:self];
 [[SlateBookmarksDropdown sharedDropdown] toggleForAnchor:self.bookmarkButton inWindow:self.window];
}
- (void)showBookmarksPanel:(id)sender {
 [[SlateBookmarksPanel sharedPanel] setOwner:self];
 [[SlateBookmarksPanel sharedPanel] showBookmarksManager];
}
- (void)openBookmarkButton:(SlateBookmarkButton*)btn {
 if(!btn) return;
 if(btn.node && btn.node.isFolder) {
  [SlateBookmarkMenu popUpFolder:btn.node forView:btn owner:self];
  return;
 }
 if(!btn.urlString.length) return;
 [self openHomeAddress:btn.urlString];
}
- (void)removeBookmarkWithId:(NSString*)bId {
 if(!bId.length) return;
 [[SlateBookmarks sharedStore] removeWithIdentifier:bId];
 [self updateBookmarkChrome];
 [self rebuildBookmarksBar];
 [self rebuildBookmarksMenu];
 [self rebuildHome];
 [self scheduleSave];
}
- (void)syncBookmarksBarAppearance {
 if(!self.bookmarksBar) return;
 if(!self.bookmarksBar.layer) self.bookmarksBar.wantsLayer = YES;
 const auto* tab = model.find(model.selected());
 const BOOL isHome = tab && tab->url == "about:blank";
 NSColor* bg = isHome ? NSColor.clearColor : (self.barColor ?: NSColor.windowBackgroundColor);
 NSColor* ink = self.barInk ?: NSColor.labelColor;
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 self.bookmarksBar.layer.backgroundColor = bg.CGColor;
 if(self.bookmarksScroll) {
  self.bookmarksScroll.drawsBackground = NO;
  self.bookmarksScroll.backgroundColor = NSColor.clearColor;
  self.bookmarksScroll.contentView.drawsBackground = NO;
 }
 if(self.bookmarksStack) {
  if(!self.bookmarksStack.layer) self.bookmarksStack.wantsLayer = YES;
  self.bookmarksStack.layer.backgroundColor = NSColor.clearColor.CGColor;
  for(NSView* b in self.bookmarksStack.arrangedSubviews) {
   if([b isKindOfClass:NSButton.class]) {
    NSButton* btn = (NSButton*)b;
    btn.contentTintColor = ink;
    if(btn.attributedTitle.length > 0) {
     NSMutableAttributedString* mas = [btn.attributedTitle mutableCopy];
     [mas addAttribute:NSForegroundColorAttributeName value:ink range:NSMakeRange(0, mas.length)];
     btn.attributedTitle = mas;
    }
   } else if([b isKindOfClass:NSTextField.class]) {
    ((NSTextField*)b).textColor = [ink colorWithAlphaComponent:0.48];
   }
  }
 }
 [CATransaction commit];
}
- (void)toggleBookmarksBar:(id)sender {
 self.showBookmarksBar = !self.showBookmarksBar;
 [self persistUiPrefs];
 if(self.showBookmarksBar && self.bookmarksStack.arrangedSubviews.count == 0) {
  [self rebuildBookmarksBar];
 }
 // Snap layout in a single pass instead of animating the height constraint frame-by-frame
 // (animating height forces WKWebView to resize and reflow the active web page ~24 times).
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 [self syncBookmarksBarAppearance];
 self.bookmarksBarHeight.constant = self.showBookmarksBar ? kBookmarksBarHeight : 0;
 self.bookmarksBar.hidden = !self.showBookmarksBar;
 self.bookmarksBar.alphaValue = self.showBookmarksBar ? 0.0 : 1.0;
 [self.stage layoutSubtreeIfNeeded];
 [CATransaction commit];
 if(self.showBookmarksBar) {
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
   ctx.duration = 0.09;
   self.bookmarksBar.animator.alphaValue = 1.0;
  } completionHandler:nil];
 }
 for(SlateDetachedTabWindow* window in [NSSet setWithArray:self.detachedTabs.allValues]) {
  [window refresh];
  if(self.showBookmarksBar) [window rebuildBookmarksBar];
 }
 [self.sidebarFoot updateDoors];
}
- (void)rebuildBookmarksBar {
 if(!self.bookmarksStack) return;
 for(NSView* view in [self.bookmarksStack.arrangedSubviews copy]) {
  [self.bookmarksStack removeArrangedSubview:view];
  [view removeFromSuperview];
 }
 SlateBookmarks* store = [SlateBookmarks sharedStore];
 if(store.roots.count == 0) {
  NSTextField* empty = [NSTextField labelWithString:@"No bookmarks yet — press ⌘D to bookmark a page"];
  empty.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
  empty.textColor = [(self.barInk ?: NSColor.labelColor) colorWithAlphaComponent:0.48];
  empty.translatesAutoresizingMaskIntoConstraints = NO;
  [self.bookmarksStack addArrangedSubview:empty];
  [self.bookmarksBar layoutSubtreeIfNeeded];
  return;
 }
 for(SlateBookmark* node in store.roots) {
  NSString* title = node.title.length ? node.title : (node.url ?: @"Untitled");
  if(title.length > 24) {
   title = [[title substringToIndex:22] stringByAppendingString:@"…"];
  }
  SlateBookmarkButton* btn = [SlateBookmarkButton buttonWithTitle:@"" target:self action:@selector(openBookmarkButton:)];
  btn.node = node;
  btn.bookmarkId = node.identifier;
  btn.urlString = node.url ?: @"";
  btn.owner = self;
  btn.bezelStyle = NSBezelStyleRegularSquare;
  btn.bordered = NO;
  if([btn.cell isKindOfClass:NSButtonCell.class]) {
   ((NSButtonCell*)btn.cell).backgroundColor = NSColor.clearColor;
   ((NSButtonCell*)btn.cell).highlightsBy = NSNoCellMask;
  }
  btn.imagePosition = NSImageLeading;
  btn.imageHugsTitle = YES;
  btn.wantsLayer = YES;
  btn.layer.backgroundColor = NSColor.clearColor.CGColor;
  NSColor* ink = self.barInk ?: NSColor.labelColor;
  NSString* fullTitle = [NSString stringWithFormat:@" %@", title];
  btn.attributedTitle = [[NSAttributedString alloc] initWithString:fullTitle attributes:@{
   NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightRegular],
   NSForegroundColorAttributeName: ink
  }];
  btn.contentTintColor = ink;
  btn.wantsLayer = YES;
  btn.layer.cornerRadius = 6.0;
  if(@available(macOS 11.0, *)) {
   btn.layer.cornerCurve = kCACornerCurveContinuous;
  }
  btn.layer.masksToBounds = YES;
  btn.toolTip = node.isFolder ? [NSString stringWithFormat:@"Folder: %@ (%lu items)", node.title, (unsigned long)[SlateBookmarks countNodes:node.children]]
                              : [NSString stringWithFormat:@"%@\n%@", node.title, node.url];

  if(node.isFolder) {
   NSImage* fImg = [NSImage imageWithSystemSymbolName:@"folder" accessibilityDescription:@"Folder"];
   if(fImg) {
    NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:10.5 weight:NSFontWeightRegular];
    btn.image = [fImg imageWithSymbolConfiguration:cfg];
   }
  } else {
   NSImage* icon = nil;
   NSString* host = node.host.lowercaseString;
   if(host.length && self.hostIcons[host]) {
    icon = self.hostIcons[host];
   }
   if(!icon && host.length) {
    for(TabId tid : [self orderedIds]) {
     const auto* t = model.find(tid);
     NSString* tabHost = t ? [NSURL URLWithString:Text(t->url)].host.lowercaseString : nil;
     if(tabHost.length && [tabHost isEqualToString:host] && self.tabIcons[@(tid)]) {
      icon = self.tabIcons[@(tid)];
      break;
     }
    }
   }
   if(!icon) {
    if(@available(macOS 11.0, *)) {
     NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightRegular];
     icon = [[NSImage imageWithSystemSymbolName:@"globe" accessibilityDescription:@"Bookmark"] imageWithSymbolConfiguration:cfg];
    }
   }
   if(!icon) {
    icon = LetterTile(node.title.length ? [node.title substringToIndex:1] : @"B", host ?: @"", 14);
   }
   btn.image = icon;
  }
  btn.translatesAutoresizingMaskIntoConstraints = NO;
  [self.bookmarksStack addArrangedSubview:btn];
 }
}
- (void)rebuildBookmarksMenu {
 if(!self.bookmarksMenu) return;
 while(self.bookmarksMenu.numberOfItems > 5) {
  [self.bookmarksMenu removeItemAtIndex:self.bookmarksMenu.numberOfItems - 1];
 }
 [SlateBookmarkMenu populateMenu:self.bookmarksMenu withBookmarks:[SlateBookmarks sharedStore] owner:self];
}
- (void)onBookmarksChangedNotification:(NSNotification*)note {
 for(SlateDetachedTabWindow* window in [NSSet setWithArray:self.detachedTabs.allValues]) [window rebuildBookmarksBar];
 [self updateBookmarkChrome];
 [self rebuildBookmarksBar];
 [self rebuildBookmarksMenu];
 [self rebuildHome];
}
- (void)openHomeURL:(id)sender {
 NSString* url=[sender isKindOfClass:NSButton.class] ? ((NSButton*)sender).identifier : nil;
 if(!url.length && [sender isKindOfClass:NSButton.class]) url=((NSButton*)sender).toolTip;
 [self openHomeAddress:url];
}
- (void)openHomeAddress:(NSString*)url {
 if(!url.length) return;
 if([url hasPrefix:@"info:"]) {
  [self showStealthInfo:nil];
  return;
 }
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) {
  [self navigateDetachedTab:window.tabId toURL:ResolveSearchAddress(url.UTF8String).url]; return;
 }
 self.address.stringValue=url;
 self.addressDirty=YES;
 [self navigate:nil];
}
- (void)openHomeGroupIdent:(NSString*)ident {
 if(![ident hasPrefix:@"group:"]) return;
 std::string gid=[ident substringFromIndex:6].UTF8String;
 for(const auto& tab:model.tabs()) if(tab.group_id==gid) { [self activateTab:tab.id]; return; }
}
- (NSTextField*)homeSearchField {
 return self.homeBoard.omniboxCard.field;
}
- (void)submitHomeSearch:(id)sender {
 [self submitOmniboxCard:self.homeBoard.omniboxCard];
}
- (NSImage*)homeGlyph:(NSString*)symbol {
 NSImage* image=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:symbol];
 image.size=NSMakeSize(20,20);
 [image setTemplate:YES];
 return image;
}
- (void)rebuildHome {
 if(!self.homeBoard) return;
 [self restoreOmniboxDraft:model.selected()];
 const BOOL systemDark=[[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]]
  isEqualToString:NSAppearanceNameDarkAqua];
 const BOOL isDark=(self.themeMode==1) ? NO : ((self.themeMode==2) ? YES : systemDark);
 NSColor* fill=ChromeAccent(self.accentId, self.accentHex, isDark);

 const auto* curTab=model.find(model.selected());
 const BOOL isIncog=curTab && curTab->incognito;
 NSMutableString* sig=[NSMutableString string];
 [sig appendFormat:@"m%d|a%@|h%@|d%d|%@|%@\n", self.themeMode, self.accentId ?: @"rose", self.accentHex ?: @"", isDark ? 1 : 0, HexFromColor(self.barColor), HexFromColor(self.window.backgroundColor)];
 const NSInteger hour=[[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
 [sig appendFormat:@"h%ld\n",(long)hour];
 [sig appendFormat:@"incog%d\n", isIncog ? 1 : 0];
 if(!isIncog) {
  if(bookmarks) for(const auto& item:bookmarks->items())
   [sig appendFormat:@"b%@|%@\n",Text(item.id),Text(item.title)];
  for(const auto& group:model.groups()) [sig appendFormat:@"g%@|%@\n",Text(group.id),Text(group.title)];
 }
 if([sig isEqualToString:self.homeSignature]) {
  self.homeBoard.omniboxCard.isDarkTheme = isDark;
  [self.homeBoard.omniboxCard applyTheme];
  NSScrollView* scroll=self.homeBoard.enclosingScrollView;
  NSSize clip=scroll ? scroll.contentView.bounds.size : NSZeroSize;
  if(clip.width<8) clip=self.content.bounds.size;
  if(clip.width<8) clip=NSMakeSize(880,560);
  NSRect desiredFrame=NSMakeRect(0,0,MAX(1,clip.width),MAX(clip.height,400));
  if(!NSEqualRects(self.homeBoard.frame, desiredFrame)) {
   self.homeBoard.frame=desiredFrame;
   [self.homeBoard setNeedsLayout:YES];
   [self.homeBoard layoutSubtreeIfNeeded];
  }
  [self.homeBoard setNeedsDisplay:YES];
  return;
 }
 self.homeSignature=sig;
 [self.homeBoard updateGreetingMessage];
 self.homeBoard.wash=fill;
 self.homeBoard.appearance=isDark
  ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
  : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
 self.homeBoard.omniboxCard.accentColor=fill;
 self.homeBoard.omniboxCard.inkColor=isDark ? [NSColor colorWithCalibratedWhite:0.96 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.12 alpha:1.0];
 self.homeBoard.omniboxCard.isDarkTheme=isDark;
 self.homeBoard.omniboxCard.delegate=self;
 [self.homeBoard.omniboxCard applyTheme];
 for(SlateHomeOrb* orb in [self.homeBoard.orbs copy]) [orb removeFromSuperview];
 [self.homeBoard.orbs removeAllObjects];

 NSScrollView* scroll=self.homeBoard.enclosingScrollView;
 NSSize clip=scroll ? scroll.contentView.bounds.size : NSZeroSize;
 if(clip.width<8) clip=self.content.bounds.size;
 if(clip.width<8) clip=NSMakeSize(880,560);
 self.homeBoard.frame=NSMakeRect(0,0,MAX(1,clip.width),MAX(clip.height,400));
 [self.homeBoard setNeedsLayout:YES];
 [self.homeView setNeedsLayout:YES];
 [self.homeBoard setNeedsDisplay:YES];
}
static NSString* FaviconCachePathForHost(NSString* host) {
 if(!host.length) return nil;
 NSMutableString* safe=[NSMutableString string];
 for(NSUInteger i=0;i<host.length && safe.length<120;++i) {
  unichar c=[host characterAtIndex:i];
  if((c>='a' && c<='z') || (c>='0' && c<='9') || c=='.' || c=='-') [safe appendFormat:@"%C", c];
  else [safe appendString:@"_"];
 }
 if(!safe.length) return nil;
 NSString* dir=[DataDirectory() stringByAppendingPathComponent:@"favicons"];
 return [dir stringByAppendingPathComponent:[safe stringByAppendingString:@".png"]];
}
static void SaveHostFavicon(NSString* host, NSData* png) {
 if(!host.length || !png.length) return;
 NSString* path=FaviconCachePathForHost(host);
 if(!path) return;
 NSString* dir=[path stringByDeletingLastPathComponent];
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  [png writeToFile:path atomically:YES];
 });
}
static NSImage* LoadHostFaviconFromDisk(NSString* host) {
 NSString* path=FaviconCachePathForHost(host);
 if(!path) return nil;
 NSData* data=[NSData dataWithContentsOfFile:path];
 return data.length ? [[NSImage alloc] initWithData:data] : nil;
}

- (NSImage*)iconForTab:(const slate::Tab&)tab {
 if(tab.url=="about:blank") return BrowserGlyphImage();
 if(tab.incognito) {
  NSImage* sym = SlateCachedSymbol(@"eyeglasses", @"Incognito", 12, NSFontWeightMedium)
   ?: SlateCachedSymbol(@"eye.slash", @"Incognito", 12, NSFontWeightMedium);
  if(sym) return sym;
  return LetterTile(@"🕶", @"Incognito", kRailMark);
 }
 const CGFloat markSize=[self sidebarIconRail] ? RailMarkForWidth([self sidebarLayoutWidth]) : 16.0;
 NSImage* stored=self.tabIcons[@(tab.id)];
 if(stored) return ClipMark(stored, markSize);
 NSURL* parsed=[NSURL URLWithString:Text(tab.url)];
 NSString* host=parsed.host.lowercaseString;
 if(host.length) {
  if(!self.hostIcons) self.hostIcons=[NSMutableDictionary dictionary];
  NSImage* hostImg=self.hostIcons[host];
  if(!hostImg) {
   hostImg=LoadHostFaviconFromDisk(host);
   if(hostImg) self.hostIcons[host]=hostImg;
  }
  if(hostImg) return ClipMark(hostImg, markSize);
  // Lightweight disk/network favicon fetch for unloaded tabs (zero WebView / zero tab RAM).
  if(!self.faviconFetchAttempted) self.faviconFetchAttempted=[NSMutableSet set];
  if(![self.faviconFetchAttempted containsObject:host]) {
   [self.faviconFetchAttempted addObject:host];
   NSString* encodedHost=[host stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet] ?: host;
   NSMutableArray<NSURL*>* candidates=[NSMutableArray array];
   for(NSString* urlStr in @[
    [NSString stringWithFormat:@"https://%@/favicon.ico", host],
    [NSString stringWithFormat:@"https://%@/apple-touch-icon.png", host],
    [NSString stringWithFormat:@"https://%@/favicon-32x32.png", host],
    [NSString stringWithFormat:@"https://www.google.com/s2/favicons?domain=%@&sz=64", encodedHost]
   ]) {
    NSURL* u=[NSURL URLWithString:urlStr];
    if(u) [candidates addObject:u];
   }
   __weak SlateDelegate* weakSelf=self;
   [[SlateFaviconLoader sharedLoader] loadURLs:candidates private:NO completion:^(NSData* png) {
    if(!png.length || !weakSelf || weakSelf.quitting) return;
    NSImage* img=[[NSImage alloc] initWithData:png];
    if(!img) return;
    if(!weakSelf.hostIcons) weakSelf.hostIcons=[NSMutableDictionary dictionary];
    weakSelf.hostIcons[host]=img;
    SaveHostFavicon(host, png);
    [weakSelf scheduleRefresh];
   }];
  }
 }
 return LetterTile(TabInitial(tab), TabHost(tab), markSize);
}
- (NSButton*)pillForTab:(const slate::Tab&)tab filled:(BOOL)filled {
 const BOOL regularTabs = (self.tabStyle == 1);
 const BOOL isFilled = regularTabs || filled;
 const BOOL audible=[self tabIsAudible:tab.id];
 NSString* title=isFilled ? TabLabel(tab) : @"";
 SlateTabPill* pill=[SlateTabPill buttonWithTitle:@"" target:self action:@selector(selectPill:)];
 pill.tabId=tab.id;
 pill.bezelStyle=NSBezelStyleFlexiblePush; pill.bordered=NO;
 pill.wantsLayer=YES;
 pill.tag=(NSInteger)tab.id;
 pill.splitPartner=workspace.member(tab.id) && !tab.selected;
 pill.image=[self iconForTab:tab];
 [pill applySelected:tab.selected filled:isFilled hovered:NO title:title incognito:tab.incognito];
 const BOOL unloaded = !model.live(tab.id) && !tab.selected && tab.url != "about:blank";
 pill.faviconView.alphaValue = unloaded ? 0.45 : 1.0;
 pill.alphaValue = unloaded ? 0.78 : 1.0;
 pill.toolTip=Text(tab.url);
 pill.translatesAutoresizingMaskIntoConstraints=NO;
 const CGFloat width=isFilled ? TabFillWidth(title) : kCompactTabWidth;
 pill.widthConstraint=[pill.widthAnchor constraintEqualToConstant:width];
 pill.widthConstraint.priority=NSLayoutPriorityDefaultLow;
 pill.widthConstraint.active=YES;
 [pill.heightAnchor constraintEqualToConstant:kTabHeight].active=YES;
 [pill setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
 [pill setContentCompressionResistancePriority:NSLayoutPriorityFittingSizeCompression forOrientation:NSLayoutConstraintOrientationHorizontal];
 return pill;
}
- (CGFloat)availableTabStripWidth {
 CGFloat winW = self.window ? self.window.frame.size.width : 1200.0;
 if (winW <= 100.0) winW = 1200.0;
 CGFloat avail = winW - 112.0 - 42.0 - 30.0;
 return MAX(60.0, avail);
}
- (void)layoutTabPillsWithAvailableWidth:(CGFloat)availW {
 const BOOL regularTabs = (self.tabStyle == 1);
 NSArray<NSView*>* pills = self.tabPills.arrangedSubviews;
 if (pills.count == 0) return;

 const CGFloat defaultSpacing = self.tabPills.spacing;
 CGFloat totalSpacing = 0;
 for (NSUInteger i = 0; i + 1 < pills.count; ++i) {
  const CGFloat custom = [self.tabPills customSpacingAfterView:pills[i]];
  totalSpacing += (custom == NSStackViewSpacingUseDefault) ? defaultSpacing : custom;
 }
 totalSpacing += self.tabPills.edgeInsets.left + self.tabPills.edgeInsets.right;

 NSInteger unpinnedCount = 0;
 CGFloat pinnedWidth = 0;
 CGFloat groupPreferredTotal = 0;
 CGFloat groupRenamingFixed = 0;
 CGFloat groupShrinkableTotal = 0;

 for (NSView* view in pills) {
  if ([view isKindOfClass:SlateTabGroupPill.class]) {
   SlateTabGroupPill* gp = (SlateTabGroupPill*)view;
   const CGFloat pref = gp.preferredWidth > 0 ? gp.preferredWidth : gp.widthConstraint.constant;
   groupPreferredTotal += pref;
   if (gp.renaming) {
    groupRenamingFixed += pref;
   } else {
    groupShrinkableTotal += pref;
   }
  } else if ([view isKindOfClass:SlateTabPill.class]) {
   SlateTabPill* pill = (SlateTabPill*)view;
   const auto* tab = model.find(pill.tabId);
   if (tab && tab->pinned) {
    pinnedWidth += kCompactTabWidth;
   } else {
    unpinnedCount++;
   }
  }
 }

 // Gently compress non-renaming group pills only when the strip is genuinely crowded.
 const CGFloat minTabsNeeded = unpinnedCount * kCompactTabWidth;
 CGFloat groupScale = 1.0;
 if (groupShrinkableTotal > 0) {
  const CGFloat maxBudgetForShrinkableGroups = availW - totalSpacing - pinnedWidth - minTabsNeeded - groupRenamingFixed;
  if (groupShrinkableTotal > maxBudgetForShrinkableGroups && maxBudgetForShrinkableGroups > 0) {
   groupScale = maxBudgetForShrinkableGroups / groupShrinkableTotal;
  } else if (maxBudgetForShrinkableGroups <= 0) {
   groupScale = 0.0;
  }
 }

 CGFloat actualGroupTotal = 0;
 for (NSView* view in pills) {
  if ([view isKindOfClass:SlateTabGroupPill.class]) {
   SlateTabGroupPill* gp = (SlateTabGroupPill*)view;
   const CGFloat pref = gp.preferredWidth > 0 ? gp.preferredWidth : 72.0;
   const CGFloat gw = gp.renaming ? pref : MAX(44.0, floor(pref * groupScale));
   gp.widthConstraint.constant = gw;
   actualGroupTotal += gw;
  }
 }

 if (unpinnedCount == 0) {
  self.tabStripWidth.constant = MIN(availW, MAX(36.0, pinnedWidth + actualGroupTotal + totalSpacing));
  return;
 }

 const CGFloat availForUnpinned = MAX(0.0, availW - pinnedWidth - actualGroupTotal - totalSpacing);

 if (regularTabs) {
  CGFloat targetW = floor(availForUnpinned / (CGFloat)unpinnedCount);
  targetW = MAX(kCompactTabWidth, MIN(154.0, targetW));

  CGFloat calculatedTotal = totalSpacing;
  for (NSView* view in pills) {
   if ([view isKindOfClass:SlateTabPill.class]) {
    SlateTabPill* pill = (SlateTabPill*)view;
    const auto* tab = model.find(pill.tabId);
    if (tab && tab->pinned) {
     pill.widthConstraint.constant = kCompactTabWidth;
     calculatedTotal += kCompactTabWidth;
    } else {
     pill.widthConstraint.constant = targetW;
     calculatedTotal += targetW;
     if (pill.closeButton) {
      if (pill.selectedTab) {
       pill.closeButton.hidden = (targetW < 48.0);
      } else {
       pill.closeButton.hidden = !pill.hovered || (targetW < 54.0);
      }
     }
    }
   } else if ([view isKindOfClass:SlateTabGroupPill.class]) {
    calculatedTotal += ((SlateTabGroupPill*)view).widthConstraint.constant;
   }
  }
  self.tabStripWidth.constant = MIN(availW, MAX(36.0, calculatedTotal));
 } else {
  CGFloat naturalUnpinned = 0;
  for (NSView* view in pills) {
   if ([view isKindOfClass:SlateTabPill.class]) {
    SlateTabPill* pill = (SlateTabPill*)view;
    const auto* tab = model.find(pill.tabId);
    if (!tab || tab->pinned) continue;
    const BOOL hovered = (pill.tabId == self.hoveredTabId);
    const BOOL filled = tab->selected || hovered || workspace.member(tab->id) || TabHasMedia(*tab) || [self tabIsAudible:tab->id];
    NSString* title = filled ? (hovered && !tab->selected ? TabPeekLabel(*tab, YES) : TabLabel(*tab)) : @"";
    naturalUnpinned += filled ? TabFillWidth(title) : kCompactTabWidth;
   }
  }

  CGFloat scale = 1.0;
  if (naturalUnpinned > availForUnpinned && naturalUnpinned > 0) {
   scale = availForUnpinned / naturalUnpinned;
  }

  CGFloat calculatedTotal = totalSpacing;
  for (NSView* view in pills) {
   if ([view isKindOfClass:SlateTabPill.class]) {
    SlateTabPill* pill = (SlateTabPill*)view;
    const auto* tab = model.find(pill.tabId);
    if (!tab) continue;
    if (tab->pinned) {
     pill.widthConstraint.constant = kCompactTabWidth;
     calculatedTotal += kCompactTabWidth;
     if (pill.closeButton) pill.closeButton.hidden = YES;
     continue;
    }
    const BOOL hovered = (pill.tabId == self.hoveredTabId);
    const BOOL filled = tab->selected || hovered || workspace.member(tab->id) || TabHasMedia(*tab) || [self tabIsAudible:tab->id];
    NSString* title = filled ? (hovered && !tab->selected ? TabPeekLabel(*tab, YES) : TabLabel(*tab)) : @"";
    CGFloat naturalW = filled ? TabFillWidth(title) : kCompactTabWidth;
    CGFloat targetW = filled ? MAX(kCompactTabWidth, floor(naturalW * scale)) : kCompactTabWidth;
    pill.widthConstraint.constant = targetW;
    calculatedTotal += targetW;
    if (pill.closeButton) {
     pill.closeButton.hidden = !(filled && (hovered || tab->selected)) || (targetW < 45.0);
    }
   } else if ([view isKindOfClass:SlateTabGroupPill.class]) {
    calculatedTotal += ((SlateTabGroupPill*)view).widthConstraint.constant;
   }
  }
  self.tabStripWidth.constant = MIN(availW, MAX(36.0, calculatedTotal));
 }
}
- (CGFloat)stripWidthForPills {
 CGFloat width=4;
 for(NSView* view in self.tabPills.arrangedSubviews) {
  if([view isKindOfClass:SlateTabPill.class]) {
   width += ((SlateTabPill*)view).widthConstraint.constant + self.tabPills.spacing;
  } else if([view isKindOfClass:SlateTabGroupPill.class]) {
   width += ((SlateTabGroupPill*)view).widthConstraint.constant + self.tabPills.spacing;
  }
 }
 return MAX(36, MIN([self availableTabStripWidth], width));
}
- (void)animateBubble:(SlateTabPill*)pill {
 if(!pill) return;
 pill.alphaValue=0;
 CASpringAnimation* spring=[CASpringAnimation animationWithKeyPath:@"transform.scale"];
 spring.fromValue=@0.42; spring.toValue=@1;
 spring.mass=0.65; spring.stiffness=220; spring.damping=16;
 spring.duration=MAX(0.28,spring.settlingDuration);
 [pill.layer addAnimation:spring forKey:@"bubble"];
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
  context.duration=0.28;
  context.timingFunction=[CAMediaTimingFunction functionWithControlPoints:0.16 :1.05 :0.3 :1];
  pill.animator.alphaValue=1;
 }];
}
- (void)setPlusVisible:(BOOL)visible {
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
  context.duration=0.18;
  context.timingFunction=[CAMediaTimingFunction functionWithControlPoints:0.2 :0.9 :0.22 :1];
  context.allowsImplicitAnimation=YES;
  self.addWidth.animator.constant=26;
  self.addButton.animator.alphaValue=visible ? 1.0 : 0.72;
 }];
}
- (void)tabClusterHover:(BOOL)inside {
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideTabChrome) object:nil];
 if(inside) {
  self.tabClusterHot=YES;
  [self setPlusVisible:YES];
 } else {
  [self performSelector:@selector(hideTabChrome) withObject:nil afterDelay:0.22];
 }
}
- (void)hideTabChrome {
 self.tabClusterHot=NO;
 self.hoveredTabId=0;
 [self setPlusVisible:NO];
 [self applyHoverExpansion];
}
- (void)hoverTab:(TabId)identifier {
 if(self.hoveredTabId==identifier) return;
 self.hoveredTabId=identifier;
 [self applyHoverExpansion];
}
- (void)updateSplitTabShape {
 if(!self.tabPills) return;
 const auto* activeTab=model.find(model.selected());
 const bool joinsToolbar=!activeTab || activeTab->url!="about:blank";
 NSArray<NSView*>* views=self.tabPills.arrangedSubviews;
 // Group contiguous runs of 2..4 pills belonging to the same split (lovesea SplitTabItem).
 NSMutableArray<NSArray<SlateTabPill*>*>* groups=[NSMutableArray array];
 NSMutableSet<NSNumber*>* connectedIds=[NSMutableSet set];
 NSUInteger idx=0;
 while(idx < views.count) {
  if(![views[idx] isKindOfClass:SlateTabPill.class]) { ++idx; continue; }
  SlateTabPill* start=(SlateTabPill*)views[idx];
  NSMutableArray<SlateTabPill*>* run=[NSMutableArray arrayWithObject:start];
  NSUInteger j=idx+1;
  while(j < views.count && [views[j] isKindOfClass:SlateTabPill.class]) {
   SlateTabPill* next=(SlateTabPill*)views[j];
   if(!workspace.same_pair(start.tabId, next.tabId)) break;
   [run addObject:next];
   ++j;
  }
  if(run.count >= 2) {
   [groups addObject:run];
   for(SlateTabPill* p in run) [connectedIds addObject:@(p.tabId)];
  }
  idx = j;
 }
 for(NSView* view in views) if([view isKindOfClass:SlateTabPill.class]) {
  SlateTabPill* pill=(SlateTabPill*)view;
  const BOOL connected=[connectedIds containsObject:@(pill.tabId)];
  if(pill.splitConnected!=connected) {
   pill.splitConnected=connected;
   const auto* t=model.find(pill.tabId);
   [pill applySelected:pill.selectedTab filled:pill.expanded hovered:pill.hovered
                 title:t ? TabLabel(*t) : pill.titleLabel.stringValue incognito:pill.incognitoTab];
  } else if(connected) {
   [pill updateTabShape];
  }
 }
 const BOOL dark=[self isDarkAppearance];
 NSColor* accentOuter=SplitAccentBorderColor(self.accentId, self.accentHex, dark);
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 NSUInteger sepIdx=0;
 for(NSUInteger i=0;i<groups.count;++i) {
  if(i>=self.splitTabShapeLayers.count) {
   CAShapeLayer* shape=[CAShapeLayer layer];
   [self.tabPills.layer insertSublayer:shape atIndex:0];
   [self.splitTabShapeLayers addObject:shape];
  }
  NSArray<SlateTabPill*>* run=groups[i];
  SlateTabPill* first=run.firstObject;
  CAShapeLayer* shape=self.splitTabShapeLayers[i];
  BOOL anyEmpty=NO;
  NSRect groupFrame=first.frame;
  for(SlateTabPill* p in run) {
   if(NSWidth(p.frame)<1) { anyEmpty=YES; break; }
   groupFrame=NSUnionRect(groupFrame, p.frame);
  }
  if(anyEmpty) { shape.hidden=YES; continue; }
  const BOOL foreground=workspace.visible_for(model.selected()) && workspace.contains(first.tabId);
  shape.hidden=NO;
  shape.frame=groupFrame;
  const CGRect bounds=CGRectMake(0,0,NSWidth(groupFrame),NSHeight(groupFrame));
  // Clean floating rounded pill (lovesea SplitTabItem) so the accent outer line wraps cleanly on all sides.
  CGPathRef path=CGPathCreateWithRoundedRect(CGRectInset(bounds, 0.5, 2.5), 9, 9, nullptr);
  shape.path=path;
  CGPathRelease(path);
  NSColor* base=self.window.backgroundColor ?: NSColor.windowBackgroundColor;
  NSColor* surface=foreground ? (self.barColor ?: NSColor.windowBackgroundColor)
   : [base blendedColorWithFraction:0.10 ofColor:NSColor.labelColor];
  shape.fillColor=surface.CGColor;
  shape.lineWidth=foreground ? 1.5 : 1.0;
  shape.strokeColor=foreground ? [accentOuter colorWithAlphaComponent:0.90].CGColor
   : [InkOn(surface) colorWithAlphaComponent:0.16].CGColor;

  for(NSUInteger k=0;k + 1 < run.count;++k) {
   if(sepIdx >= self.splitTabSeparatorLayers.count) {
    CALayer* separator=[CALayer layer];
    [self.tabPills.layer insertSublayer:separator above:shape];
    [self.splitTabSeparatorLayers addObject:separator];
   }
   CALayer* separator=self.splitTabSeparatorLayers[sepIdx++];
   separator.hidden=NO;
   separator.frame=CGRectMake(NSMaxX(run[k].frame)-0.5, NSMidY(groupFrame)-9, 1, 18);
   separator.backgroundColor=[InkOn(surface) colorWithAlphaComponent:0.16].CGColor;
  }
 }
 while(self.splitTabShapeLayers.count>groups.count) {
  [self.splitTabShapeLayers.lastObject removeFromSuperlayer];
  [self.splitTabShapeLayers removeLastObject];
 }
 while(self.splitTabSeparatorLayers.count>sepIdx) {
  [self.splitTabSeparatorLayers.lastObject removeFromSuperlayer];
  [self.splitTabSeparatorLayers removeLastObject];
 }
 [CATransaction commit];
 [self updateGroupTabShape];
}
- (void)updateGroupTabShape {
 if(!self.tabPills || !self.tabPills.layer) return;
 NSArray<NSView*>* views = self.tabPills.arrangedSubviews;
 const BOOL dark = [self isDarkAppearance];
 NSColor* chromeBg = self.window.backgroundColor
  ?: (dark ? [NSColor colorWithCalibratedWhite:0.18 alpha:1.0] : [NSColor colorWithCalibratedWhite:0.93 alpha:1.0]);
 const BOOL chromeDark = ColorIsDark(chromeBg);
 NSColor* chromeInk = chromeDark ? NSColor.whiteColor : NSColor.blackColor;

 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 NSUInteger railIdx = 0;
 NSUInteger i = 0;
 while(i < views.count) {
  if(![views[i] isKindOfClass:SlateTabGroupPill.class]) { ++i; continue; }
  SlateTabGroupPill* gPill = (SlateTabGroupPill*)views[i];
  NSString* gid = gPill.groupId;
  NSRect runFrame = gPill.frame;
  BOOL anyEmpty = (NSWidth(runFrame) < 1.0);
  NSUInteger memberCount = 0;
  NSUInteger j = i + 1;
  while(j < views.count && [views[j] isKindOfClass:SlateTabPill.class]) {
   SlateTabPill* tp = (SlateTabPill*)views[j];
   if(![tp.groupId isEqualToString:gid]) break;
   if(NSWidth(tp.frame) < 1.0) { anyEmpty = YES; break; }
   runFrame = NSUnionRect(runFrame, tp.frame);
   ++memberCount;
   ++j;
  }
  const BOOL explicitNone = [gPill.groupColorId isEqualToString:@"none"];
  if(!anyEmpty && memberCount > 0 && !explicitNone) {
   if(railIdx >= self.groupTabRailLayers.count) {
    CALayer* rail = [CALayer layer];
    rail.zPosition = 20;
    rail.cornerRadius = 1.0;
    [self.tabPills.layer addSublayer:rail];
    [self.groupTabRailLayers addObject:rail];
   }
   CALayer* rail = self.groupTabRailLayers[railIdx++];
   rail.hidden = NO;
   const CGFloat railH = 2.0;
   const CGFloat railY = self.tabPills.isFlipped ? (NSMaxY(runFrame) - railH) : NSMinY(runFrame);
   rail.frame = CGRectMake(NSMinX(runFrame) + 2.0, railY, MAX(0.0, NSWidth(runFrame) - 4.0), railH);
   NSColor* railColor = gPill.groupColor
    ? [gPill.groupColor colorWithAlphaComponent:chromeDark ? 0.88 : 0.82]
    : [chromeInk colorWithAlphaComponent:chromeDark ? 0.28 : 0.22];
   rail.backgroundColor = railColor.CGColor;
  }
  i = j;
 }
 while(self.groupTabRailLayers.count > railIdx) {
  [self.groupTabRailLayers.lastObject removeFromSuperlayer];
  [self.groupTabRailLayers removeLastObject];
 }
 [CATransaction commit];
}
- (void)paintTabStripAnimated:(BOOL)animated {
 if(![self stripRevealed]) return;
 const BOOL regularTabs = (self.tabStyle == 1);
 void (^paint)(void)=^{
  for(NSView* view in self.tabPills.arrangedSubviews) {
   if([view isKindOfClass:SlateTabGroupPill.class]) {
    SlateTabGroupPill* gPill = (SlateTabGroupPill*)view;
    if(const auto* g = model.find_group(gPill.groupId.UTF8String ?: "")) {
     gPill.groupTitle = Text(g->title);
     gPill.groupColorId = Text(g->color);
     gPill.groupColor = SlateGroupTintColor(g->color);
     gPill.collapsed = g->collapsed;
     gPill.tabCount = [self tabCountInGroup:gPill.groupId];
     gPill.renaming = self.renamingGroupId.length && [self.renamingGroupId isEqualToString:gPill.groupId];
    }
    [gPill updateStyle];
    continue;
   }
   if(![view isKindOfClass:SlateTabPill.class]) continue;
   SlateTabPill* pill=(SlateTabPill*)view;
   const auto* tab=model.find(pill.tabId);
   if(!tab) continue;
   const BOOL hovered=pill.tabId==self.hoveredTabId;
   const BOOL filled=regularTabs || tab->selected || hovered || workspace.member(tab->id) || TabHasMedia(*tab) || [self tabIsAudible:tab->id];
   NSString* title=filled ? (hovered && !tab->selected && !regularTabs ? TabPeekLabel(*tab, YES) : TabLabel(*tab)) : @"";
   pill.image=[self iconForTab:*tab];
   pill.splitPartner=workspace.member(tab->id) && !tab->selected;
   [pill applySelected:tab->selected filled:filled hovered:hovered title:title incognito:tab->incognito];
   const BOOL unloaded = !model.live(tab->id) && !tab->selected && tab->url != "about:blank";
   pill.faviconView.alphaValue = unloaded ? 0.45 : 1.0;
   pill.alphaValue = unloaded ? 0.78 : 1.0;
   pill.toolTip=Text(tab->url);
  }
  [self layoutTabPillsWithAvailableWidth:[self availableTabStripWidth]];
  [self updateSplitTabShape];
 };
 [CATransaction begin];
 [CATransaction setDisableActions:YES];
 paint();
 [CATransaction commit];
 (void)animated;
}
- (void)applyHoverExpansion {
 [self paintTabStripAnimated:YES];
}
- (void)rebuildTabStrip {
 for(CAShapeLayer* layer in self.splitTabShapeLayers) layer.hidden=YES;
 for(CALayer* layer in self.splitTabSeparatorLayers) layer.hidden=YES;
 for(CALayer* layer in self.groupTabRailLayers) layer.hidden=YES;
 for(NSView* view in [self.tabPills.arrangedSubviews copy]) {
  [self.tabPills removeArrangedSubview:view]; [view removeFromSuperview];
 }
 if(![self stripRevealed]) {
  self.tabStripWidth.constant=0;
  self.addWidth.constant=0; self.addButton.alphaValue=0;
  return;
 }
 self.addWidth.constant=26; self.addButton.alphaValue=0.72;
 const TabId bubble=self.bubbleTabId; self.bubbleTabId=0;
 (void)bubble;

 std::set<TabId> placed;
 std::set<std::string> emittedGroups;
 const BOOL regularTabs = (self.tabStyle == 1);
 const TabId activeId = model.selected();
 const auto activePair = workspace.pair_for(activeId);

 auto appendTabPill = [&](const slate::Tab& tab, NSString* groupId, NSString* groupColorId, NSColor* groupColor, BOOL forceFilled) {
  const BOOL filled = forceFilled || regularTabs || tab.selected || tab.id==self.hoveredTabId || workspace.member(tab.id) || TabHasMedia(tab) || [self tabIsAudible:tab.id];
  SlateTabPill* pill=(SlateTabPill*)[self pillForTab:tab filled:filled];
  pill.groupId=groupId;
  pill.groupColorId=groupColorId;
  pill.groupColor=groupColor;
  [pill updateTabShape];
  [self.tabPills addArrangedSubview:pill];
  placed.insert(tab.id);
 };

 // 1. Pinned tabs first
 for(const auto& tab:model.tabs()) {
  if(!self.detachedTabs[@(tab.id)] && tab.pinned && !placed.contains(tab.id)) {
   appendTabPill(tab, nil, nil, nil, NO);
  }
 }

 // 2. Unpinned tabs & groups in-place (preserving exact tab/group order)
 for(const auto& tab:model.tabs()) {
  if(self.detachedTabs[@(tab.id)] || placed.contains(tab.id)) continue;
  const auto* group = !tab.group_id.empty() ? model.find_group(tab.group_id) : nullptr;
  if(group) {
   if(!emittedGroups.insert(group->id).second) continue;
   std::vector<TabId> members;
   for(const auto& m:model.tabs()) {
    if(!self.detachedTabs[@(m.id)] && !m.pinned && !placed.contains(m.id) && m.group_id==group->id) {
     members.push_back(m.id);
    }
   }
   NSString* gidStr = Text(group->id);
   NSString* colorIdStr = Text(group->color);
   NSColor* gColor = SlateGroupTintColor(group->color);
   SlateTabGroupPill* gPill = [[SlateTabGroupPill alloc] initWithFrame:NSMakeRect(0,0,72,kTabHeight)];
   gPill.owner = self;
   gPill.groupId = gidStr;
   gPill.groupTitle = Text(group->title);
   gPill.groupColorId = colorIdStr;
   gPill.groupColor = gColor;
   gPill.collapsed = group->collapsed;
   gPill.tabCount = (NSInteger)members.size();
   gPill.renaming = self.renamingGroupId.length && [self.renamingGroupId isEqualToString:gidStr];
   [gPill updateStyle];
   [self.tabPills addArrangedSubview:gPill];

   if(!group->collapsed) {
    for(TabId mid : members) {
     if(placed.contains(mid)) continue;
     const auto pair = workspace.pair_for(mid);
     if(pair && model.find(pair->left) && model.find(pair->right) &&
        !model.find(pair->left)->pinned && !model.find(pair->right)->pinned &&
        model.find(pair->left)->group_id == group->id && model.find(pair->right)->group_id == group->id) {
      for(TabId pid : {pair->left, pair->right}) {
       if(const auto* pt = model.find(pid); pt && !placed.contains(pid)) {
        appendTabPill(*pt, gidStr, colorIdStr, gColor, YES);
       }
      }
      continue;
     }
     if(const auto* mt = model.find(mid)) {
      appendTabPill(*mt, gidStr, colorIdStr, gColor, NO);
     }
    }
   } else {
    // Collapsed active-tab peek: keep active tab (and its visible split partner if in this group) visible beside the group pill.
    for(TabId mid : members) {
     const BOOL isShownActive = (mid == activeId) || (activePair && activePair->contains(mid));
     if(isShownActive && !placed.contains(mid)) {
      if(const auto* mt = model.find(mid)) {
       appendTabPill(*mt, gidStr, colorIdStr, gColor, activePair && activePair->contains(mid));
      }
     }
     placed.insert(mid);
    }
   }
   for(TabId mid : members) placed.insert(mid);
   continue;
  }

  // Ungrouped unpinned tab (or split pair)
  const auto pair=workspace.pair_for(tab.id);
  if(pair && model.find(pair->left) && model.find(pair->right) &&
     !model.find(pair->left)->pinned && !model.find(pair->right)->pinned) {
   for(TabId pairId : {pair->left, pair->right}) {
    if(const auto* paired=model.find(pairId); paired && !placed.contains(pairId)) {
     appendTabPill(*paired, nil, nil, nil, YES);
    }
   }
   continue;
  }
  appendTabPill(tab, nil, nil, nil, NO);
 }

 // 3. Preserve any newly-created empty group headers (e.g., while inline renaming).
 for(const auto& group:model.groups()) {
  if(emittedGroups.contains(group.id)) continue;
  NSString* gidStr = Text(group.id);
  SlateTabGroupPill* gPill = [[SlateTabGroupPill alloc] initWithFrame:NSMakeRect(0,0,72,kTabHeight)];
  gPill.owner = self;
  gPill.groupId = gidStr;
  gPill.groupTitle = Text(group.title);
  gPill.groupColorId = Text(group.color);
  gPill.groupColor = SlateGroupTintColor(group.color);
  gPill.collapsed = group.collapsed;
  gPill.tabCount = 0;
  gPill.renaming = self.renamingGroupId.length && [self.renamingGroupId isEqualToString:gidStr];
  [gPill updateStyle];
  [self.tabPills addArrangedSubview:gPill];
 }

 // Visual rhythm: split pairs touch cleanly (0pt), grouped items stay tight, group boundaries breathe.
 NSArray<NSView*>* stripViews=self.tabPills.arrangedSubviews;
 auto groupIdOfView = ^NSString*(NSView* v) {
  if([v isKindOfClass:SlateTabGroupPill.class]) return ((SlateTabGroupPill*)v).groupId;
  if([v isKindOfClass:SlateTabPill.class]) return ((SlateTabPill*)v).groupId;
  return (NSString*)nil;
 };
 for(NSUInteger i=1; i<stripViews.count; ++i) {
  NSView* previous=stripViews[i-1];
  NSView* current=stripViews[i];
  if([previous isKindOfClass:SlateTabPill.class] && [current isKindOfClass:SlateTabPill.class] &&
     workspace.same_pair(((SlateTabPill*)previous).tabId, ((SlateTabPill*)current).tabId)) {
   [self.tabPills setCustomSpacing:0 afterView:previous];
   continue;
  }
  NSString* prevG = groupIdOfView(previous);
  NSString* curG = groupIdOfView(current);
  if(prevG.length && curG.length && [prevG isEqualToString:curG]) {
   [self.tabPills setCustomSpacing:(regularTabs ? 2.0 : 4.0) afterView:previous];
  } else if(prevG.length || curG.length) {
   [self.tabPills setCustomSpacing:(regularTabs ? 7.0 : 10.0) afterView:previous];
  }
 }

 [self layoutTabPillsWithAvailableWidth:[self availableTabStripWidth]];
 [self.tabPills layoutSubtreeIfNeeded];
 [self updateSplitTabShape];
}
- (void)selectPill:(NSButton*)sender {
 TabId identifier=[sender isKindOfClass:SlateTabPill.class] ? ((SlateTabPill*)sender).tabId : (TabId)sender.tag;
 [self handleTabClick:identifier doubleClick:NO];
}
- (void)handleTabClick:(TabId)identifier doubleClick:(BOOL)doubleClick {
 if(!identifier || self.quitting) return;
 const BOOL already=identifier==model.selected();
 if(!already) [self activateTab:identifier];
 if(doubleClick) {
  [self focusAddress:nil];
 }
}
- (void)scheduleRefresh {
 if(self.refreshQueued || self.quitting) return;
 self.refreshQueued=YES;
 dispatch_async(dispatch_get_main_queue(), ^{
  self.refreshQueued=NO;
  if(!self.quitting) [self refresh];
 });
}
- (void)refresh {
 if(!self.toolbar) return;
 for(SlateDetachedTabWindow* detached in [NSSet setWithArray:self.detachedTabs.allValues]) [detached refresh];
 self.sideRowsGen++;
 NSMutableString* structure=[NSMutableString string];
 NSMutableString* paint=[NSMutableString string];
 NSMutableString* stripId=[NSMutableString string];
 [structure appendFormat:@"v%d c%d\n",self.verticalTabs,self.tabsCollapsed];
 [stripId appendFormat:@"v%d c%d\n",self.verticalTabs,self.tabsCollapsed];
 for(const auto& item:model.tabs()) {
  if(self.detachedTabs[@(item.id)]) continue;
  // Exclude item.selected from structure so switching tabs never triggers a full reloadData/snapshot pass!
  [structure appendFormat:@"%llu|%d|%d|%d|%d|%d|%@\n",
   static_cast<unsigned long long>(item.id),model.closing(item.id),static_cast<int>(item.state),item.pinned,
   item.protection.media_elements?1:0,[self tabIsAudible:item.id]?1:0,Text(item.group_id)];
  [paint appendFormat:@"%llu|%@|%@\n",static_cast<unsigned long long>(item.id),Text(item.title),Text(item.url)];
  [stripId appendFormat:@"%llu|%d|%d|%@\n",
   static_cast<unsigned long long>(item.id),model.closing(item.id),item.pinned,Text(item.group_id)];
 }
 for(const auto& group:model.groups()) {
  [structure appendFormat:@"g|%@|%d|%@|%@\n",Text(group.id),group.collapsed?1:0,Text(group.title),Text(group.color)];
  [stripId appendFormat:@"g|%@|%d|%@|%@\n",Text(group.id),group.collapsed?1:0,Text(group.title),Text(group.color)];
 }
 if(self.renamingGroupId.length) {
  [structure appendFormat:@"ren|%@\n",self.renamingGroupId];
  [stripId appendFormat:@"ren|%@\n",self.renamingGroupId];
 }
 {
  TabId collapsedPeekTab = 0;
  if(const auto* sel = model.find(model.selected()); sel && !sel->group_id.empty()) {
   if(const auto* g = model.find_group(sel->group_id); g && g->collapsed) collapsedPeekTab = sel->id;
  }
  [structure appendFormat:@"peek|%llu\n",static_cast<unsigned long long>(collapsedPeekTab)];
  [stripId appendFormat:@"peek|%llu\n",static_cast<unsigned long long>(collapsedPeekTab)];
 }
 auto stripPairs=workspace.pairs();
 std::sort(stripPairs.begin(),stripPairs.end(),[](const auto& a,const auto& b){
  return std::min(a.left,a.right)<std::min(b.left,b.right);
 });
 for(const auto& pair:stripPairs) {
  [stripId appendFormat:@"split|%llu|%llu\n",static_cast<unsigned long long>(pair.left),static_cast<unsigned long long>(pair.right)];
  [structure appendFormat:@"split|%llu|%llu\n",static_cast<unsigned long long>(pair.left),static_cast<unsigned long long>(pair.right)];
 }
 self.updatingList=YES;
 const BOOL listChanged=![self.tabListSignature isEqualToString:structure];
 const BOOL paintChanged=![self.tabPaintSignature isEqualToString:paint];
 const BOOL stripChanged=![self.tabStripIdentity isEqualToString:stripId];
 const BOOL selectChanged=self.displayedTab && self.displayedTab!=model.selected();
 if([self sidebarRevealed]) [self syncTabListColumnWidth];
 if(listChanged) {
  // Ardia ListMotion / Fold: snapshot visible rows before reload, then animate surviving slides,
  // newly inserted appear fades, and removed row ghost fades using exact Ardia curves/durations.
  const BOOL canMotion = [self sidebarRevealed] && self.tabList && self.tabList.numberOfRows > 0 && !self.suppressNextListMotion;
  NSMutableDictionary<NSString*, NSValue*>* prevFrames = nil;
  NSMutableDictionary<NSString*, NSImage*>* prevShots = nil;
  NSString* foldGroup = self.pendingFoldGroupId;
  if(canMotion) {
   prevFrames = [NSMutableDictionary dictionary];
   prevShots = [NSMutableDictionary dictionary];
   const NSRange visRange = [self.tabList rowsInRect:self.tabList.visibleRect];
   for(NSUInteger r = visRange.location; r < NSMaxRange(visRange); ++r) {
    NSTableRowView* rv = [self.tabList rowViewAtRow:(NSInteger)r makeIfNecessary:NO];
    if(![rv isKindOfClass:SlateCapsuleRow.class]) continue;
    SlateCapsuleRow* cap = (SlateCapsuleRow*)rv;
    NSString* key = cap.isNewTabRow ? @"new"
     : (cap.groupId.length ? [@"g:" stringByAppendingString:cap.groupId]
        : (cap.tabId ? [NSString stringWithFormat:@"t:%llu", (unsigned long long)cap.tabId] : nil));
    if(!key) continue;
    prevFrames[key] = [NSValue valueWithRect:rv.frame];
    if(prevShots.count < 8 && !ArdiaReduceMotion()) {
     NSImage* shot = ArdiaSnapshotView(rv);
     if(shot) prevShots[key] = shot;
    }
   }
  }

  self.tabListSignature=structure;
  [self.tabList reloadData];

  if(canMotion && prevFrames.count > 0) {
   [self.tabList layoutSubtreeIfNeeded];
   const BOOL reduced = ArdiaReduceMotion();
   const BOOL isFold = (foldGroup.length > 0);
   const NSTimeInterval slideDur = isFold ? kArdiaFoldDuration : kArdiaListSlideDuration;
   CAMediaTimingFunction* slideCurve = isFold ? ArdiaCurveEnter() : ArdiaCurveCssEase();
   const auto& newRows = [self sidebarRows];
   NSMutableSet<NSString*>* liveKeys = [NSMutableSet setWithCapacity:newRows.size()];
   CGFloat foldHeaderY = -1.0;
   if(isFold) {
    for(size_t i = 0; i < newRows.size(); ++i) {
     if(newRows[i].kind == SideRow::Kind::Group && [Text(newRows[i].group) isEqualToString:foldGroup]) {
      foldHeaderY = NSMinY([self.tabList rectOfRow:(NSInteger)i]);
      break;
     }
    }
   }
   const NSRange newVis = [self.tabList rowsInRect:self.tabList.visibleRect];
   for(size_t i = 0; i < newRows.size(); ++i) {
    NSString* key = (newRows[i].kind == SideRow::Kind::NewTab) ? @"new"
     : (newRows[i].kind == SideRow::Kind::Group ? [@"g:" stringByAppendingString:Text(newRows[i].group)]
        : [NSString stringWithFormat:@"t:%llu", (unsigned long long)newRows[i].tab]);
    [liveKeys addObject:key];
    if(i < newVis.location || i >= NSMaxRange(newVis)) continue;
    NSTableRowView* rv = [self.tabList rowViewAtRow:(NSInteger)i makeIfNecessary:NO];
    if(!rv || !rv.layer) continue;
    NSValue* oldVal = prevFrames[key];
    if(oldVal) {
     const CGFloat deltaY = NSMinY(oldVal.rectValue) - NSMinY(rv.frame);
     if(!reduced && fabs(deltaY) >= 0.5) {
      CABasicAnimation* slide = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
      slide.fromValue = @(deltaY);
      slide.toValue = @(0.0);
      slide.duration = slideDur;
      slide.timingFunction = slideCurve;
      [rv.layer addAnimation:slide forKey:@"ardiaListSlide"];
     }
    } else {
     // Newly inserted row (or newly expanded group child): fade in + optional fold glide
     CABasicAnimation* appear = [CABasicAnimation animationWithKeyPath:@"opacity"];
     appear.fromValue = @0.0;
     appear.toValue = @1.0;
     appear.duration = isFold ? kArdiaFoldDuration : kArdiaListAppearDuration;
     appear.timingFunction = ArdiaCurveCssEaseOut();
     [rv.layer addAnimation:appear forKey:@"ardiaListAppear"];
     if(!reduced && isFold && foldHeaderY >= 0) {
      const CGFloat fromDelta = (foldHeaderY - NSMinY(rv.frame)) * 0.55;
      CABasicAnimation* glide = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
      glide.fromValue = @(fromDelta);
      glide.toValue = @(0.0);
      glide.duration = kArdiaFoldDuration;
      glide.timingFunction = ArdiaCurveEnter();
      [rv.layer addAnimation:glide forKey:@"ardiaFoldGlide"];
     }
    }
   }
   // Removed row ghosts: Ardia FADE_MS (100ms, cssEaseOut) or fold collapse glide (150ms)
   NSInteger ghostCount = 0;
   for(NSString* oldKey in prevFrames) {
    if([liveKeys containsObject:oldKey] || ghostCount >= 6) continue;
    NSImage* shot = prevShots[oldKey];
    if(!shot || !self.tabList.layer) continue;
    ++ghostCount;
    const NSRect oldFrame = prevFrames[oldKey].rectValue;
    CALayer* ghost = [CALayer layer];
    ghost.frame = oldFrame;
    ghost.contents = [shot layerContentsForContentsScale:self.window.backingScaleFactor ?: 2.0];
    ghost.contentsGravity = kCAGravityResize;
    [self.tabList.layer addSublayer:ghost];
    const NSTimeInterval fadeDur = isFold ? kArdiaFoldDuration : kArdiaListFadeDuration;
    CABasicAnimation* fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @1.0;
    fade.toValue = @0.0;
    fade.duration = fadeDur;
    fade.timingFunction = ArdiaCurveCssEaseOut();
    fade.fillMode = kCAFillModeForwards;
    fade.removedOnCompletion = NO;
    [ghost addAnimation:fade forKey:@"ardiaGhostFade"];
    if(!reduced && isFold && foldHeaderY >= 0) {
     CABasicAnimation* up = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
     up.fromValue = @(0.0);
     up.toValue = @((foldHeaderY - NSMinY(oldFrame)) * 0.55);
     up.duration = kArdiaFoldDuration;
     up.timingFunction = ArdiaCurveEnter();
     up.fillMode = kCAFillModeForwards;
     up.removedOnCompletion = NO;
     [ghost addAnimation:up forKey:@"ardiaGhostFoldUp"];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((fadeDur + 0.05) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
     [ghost removeFromSuperlayer];
    });
   }
  }
 } else if(selectChanged && [self sidebarRevealed]) {
  // Fast-path selection update: repaint only the outgoing & incoming tab cells (<0.4ms, zero reloadData).
  const auto& curRows=[self sidebarRows];
  for(size_t i=0;i<curRows.size();++i) {
   if(curRows[i].kind!=SideRow::Kind::Tab) continue;
   if(curRows[i].tab!=self.displayedTab && curRows[i].tab!=model.selected()) continue;
   NSTableRowView* rv=[self.tabList rowViewAtRow:(NSInteger)i makeIfNecessary:NO];
   if([rv isKindOfClass:SlateCapsuleRow.class]) [(SlateCapsuleRow*)rv updateLayer];
   NSView* cv=[self.tabList viewAtColumn:0 row:(NSInteger)i makeIfNecessary:NO];
   if([cv isKindOfClass:SlateSideRowCell.class]) {
    if(const auto* t=model.find(curRows[i].tab)) [(SlateSideRowCell*)cv configureWithTab:*t isRail:[self sidebarIconRail]];
   }
  }
 } else if(paintChanged && [self sidebarRevealed] && ![self sidebarIconRail]) {
  const NSInteger n=self.tabList.numberOfRows;
  if(n>0) {
   NSMutableIndexSet* idxs=[NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(0,(NSUInteger)n)];
   if(self.renamingGroupId.length) {
    const auto& curRows=[self sidebarRows];
    for(size_t i=0;i<curRows.size() && i<(size_t)n;++i) {
     if(curRows[i].kind==SideRow::Kind::Group && [Text(curRows[i].group) isEqualToString:self.renamingGroupId]) {
      [idxs removeIndex:i];
     }
    }
   }
   if(idxs.count>0) {
    [self.tabList reloadDataForRowIndexes:idxs columnIndexes:[NSIndexSet indexSetWithIndex:0]];
   }
  }
 }
 self.tabPaintSignature=paint;
 if(stripChanged) { self.tabStripIdentity=stripId; [self rebuildTabStrip]; }
 else if(paintChanged || selectChanged) [self paintTabStripAnimated:selectChanged];
 const auto& rows=[self sidebarRows];
 BOOL foundSelectedRow=NO;
 for(size_t i=0;i<rows.size();++i) {
  if(rows[i].kind==SideRow::Kind::Tab && rows[i].tab==model.selected()) {
   foundSelectedRow=YES;
   if(self.tabList.selectedRow!=static_cast<NSInteger>(i))
    [self.tabList selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
   break;
  }
 }
 if(!foundSelectedRow && self.tabList.selectedRow >= 0) {
  [self.tabList deselectAll:nil];
 }
 self.updatingList=NO;
 if(self.pinnedGrid) {
  std::vector<slate::Tab> visibleTabs;
  for(const auto& item:model.tabs()) if(!self.detachedTabs[@(item.id)]) visibleTabs.push_back(item);
  [self.pinnedGrid rebuildWithTabs:visibleTabs selectedId:model.selected()];
 }
 if(self.sidebarFoot) [self.sidebarFoot updateDoors];
 [self updateSidebarSpacePill];
 const auto id=model.selected(); const auto* tab=model.find(id);
 if(tab) {
  SlateChatRecordBrowsingVisit(Text(tab->title), Text(tab->url), tab->incognito);
 }
 if(self.chatPanel) {
  if(tab) {
   [self.chatPanel updateActiveTabId:tab->id title:Text(tab->title) url:Text(tab->url) favicon:[self iconForTab:*tab] incognito:tab->incognito];
  } else {
   [self.chatPanel updateActiveTabId:0 title:@"" url:@"" favicon:nil incognito:NO];
  }
 }
 const BOOL tabChanged=self.displayedTab!=id;
 NSString* splitSig=[self currentSplitSignature];
 const BOOL splitChanged=self.displayedSplitLeft!=workspace.left || self.displayedSplitRight!=workspace.right ||
  ![(self.displayedSplitSignature ?: @"") isEqualToString:splitSig];
 const BOOL splitVisible=workspace.visible_for(id);
 BOOL anyBlankSplit=NO;
 if(splitVisible) {
  for(TabId pid : workspace.active_tabs()) {
   const auto* pt=model.find(pid);
   if(pt && pt->url=="about:blank") { anyBlankSplit=YES; break; }
  }
 }
 const BOOL anyHome=(tab && tab->url=="about:blank") || anyBlankSplit;
 const BOOL homeChanged=self.homeView.hidden==anyHome;
 if(!listChanged && !stripChanged && !tabChanged && !selectChanged && !homeChanged && !splitChanged) {
  if(tab) {
   // Keep window title static ("Slate") to prevent AppKit's -[NSThemeFrame _updateTitleProperties:animated:YES] from animating traffic lights on tab switch.
   const BOOL blank=tab->url=="about:blank";
   const BOOL editing=self.addressOpen || self.address.currentEditor!=nil;
   const BOOL keepTyped=self.addressDirty && (blank || editing);
   if(!keepTyped && !editing) {
    NSString* shown=DisplayURLForOmnibox(Text(tab->url), self.omnibox.hovered);
    if(![self.address.stringValue isEqualToString:shown]) self.address.stringValue=shown;
   }
  }
  if(paintChanged) [self updateBookmarkChrome];
  return;
 }
 self.address.enabled=!self.quitting && tab && !model.closing(id);
 self.protectButton.enabled=self.address.enabled;
 self.protectButton.state=tab && tab->protected_content ? NSControlStateValueOn : NSControlStateValueOff;
 self.unloadButton.enabled=self.address.enabled && model.live(id) && tab && !tab->protected_content;
 const BOOL home=tab && tab->url=="about:blank";
 self.placeholder.hidden=model.live(id) || home;
 self.homeView.hidden=!anyHome;
 if(anyHome) [self rebuildHome];
 [self layoutOmnibox];
 [self updateShieldsChrome];
 [self updateBookmarkChrome];
 [self updateNavChrome];
 [self presentWorkspacePages];
 if(tab) {
  const BOOL blank=tab->url=="about:blank";
  const BOOL editing=self.addressOpen || self.address.currentEditor!=nil;
  if(tabChanged) { self.addressDirty=NO; if(!blank) self.addressOpen=NO; }
  const BOOL keepTyped=!tabChanged && self.addressDirty && (blank || editing);
  if(!keepTyped && (tabChanged || !editing)) {
   self.address.stringValue=DisplayURLForOmnibox(Text(tab->url), self.omnibox.hovered);
   if(!blank) self.addressDirty=NO;
  }
 self.displayedTab=id;
  self.displayedSplitLeft=workspace.left;
  self.displayedSplitRight=workspace.right;
  self.displayedSplitSignature=splitSig;
  // Keep window title static ("Slate") to prevent AppKit's -[NSThemeFrame _updateTitleProperties:animated:YES] from animating traffic lights on tab switch.
 if(tabChanged || homeChanged) [self applyPlateChrome];
 }
 if(splitVisible && anyBlankSplit) [self rebuildSplitBlankPicker];
 else if(self.splitBlankPicker) self.splitBlankPicker.hidden=YES;
 [self syncPageGeometry];
 self.verticalMenuItem.state=self.verticalTabs ? NSControlStateValueOn : NSControlStateValueOff;
 if(self.hideTabsMenuItem)
  self.hideTabsMenuItem.title=self.tabsCollapsed ? @"Show Tabs" : @"Hide Tabs";
}
// Slate note: Show existing hosts for the selected tab or split pair; view reuse preserves state when
// switching loaded pages.
- (void)ensureHomeView {
 if(self.homeView) return;
 NSScrollView* homeScroll=[[SlateHomeScroll alloc] initWithFrame:self.content.bounds];
 homeScroll.drawsBackground=YES;
 homeScroll.backgroundColor=self.barColor ?: NSColor.windowBackgroundColor;
 homeScroll.borderType=NSNoBorder;
 homeScroll.wantsLayer=YES;
 homeScroll.layer.backgroundColor=(self.barColor ?: NSColor.windowBackgroundColor).CGColor;
 homeScroll.hasVerticalScroller=YES; homeScroll.hasHorizontalScroller=NO;
 homeScroll.translatesAutoresizingMaskIntoConstraints=YES;
 homeScroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 self.homeView=homeScroll;
 self.homeBoard=[[SlateHomeBoard alloc] initWithFrame:homeScroll.bounds];
 self.homeBoard.owner=self;
 self.homeBoard.omniboxCard.delegate=self;
 homeScroll.documentView=self.homeBoard;
 [self.content addSubview:self.homeView];
}
- (void)presentWorkspacePages {
 const TabId id=model.selected();
 const BOOL tabChanged=self.displayedTab!=id;
 const BOOL splitVisible=workspace.visible_for(id);
 const auto* tab=model.find(id);
 BOOL anyBlankSplit=NO;
 if(splitVisible) {
  for(TabId pid : workspace.active_tabs()) {
   const auto* pt=model.find(pid);
   if(pt && pt->url=="about:blank") { anyBlankSplit=YES; break; }
  }
 }
 const BOOL showHome = (tab && tab->url=="about:blank") || anyBlankSplit;
 if(showHome) {
  [self ensureHomeView];
  if(self.homeView) {
   if([self.homeView isKindOfClass:NSScrollView.class]) {
    NSScrollView* homeScroll=(NSScrollView*)self.homeView;
    homeScroll.drawsBackground=YES;
    if(self.barColor) homeScroll.backgroundColor=self.barColor;
   }
   self.homeView.wantsLayer=YES;
   if(self.barColor) self.homeView.layer.backgroundColor=self.barColor.CGColor;
   if(self.homeView.superview==self.content && self.content.subviews.lastObject!=self.homeView) {
    [self.content addSubview:self.homeView positioned:NSWindowAbove relativeTo:nil];
   }
  }
 }
 if(self.homeView) self.homeView.hidden=!showHome;
 self.placeholder.hidden=model.live(id) || (tab && tab->url=="about:blank");
 // Size the incoming pane containers before attaching/showing their WebKit
 // hosts. The chrome and tab-list repaint can run on the next main-loop turn.
 [self syncPageGeometry];
 for(auto& [identifier,item]:runtimes) {
  if(self.detachedTabs[@(identifier)]) continue;
  const auto* paneTab=model.find(identifier);
  const BOOL show=(splitVisible ? workspace.contains(identifier) : identifier==id) &&
   paneTab && paneTab->url!="about:blank";
  if(!item.host) continue;
  if(show) {
   item.hide_scheduled=false;
   NSView* pageParent=self.content;
   if(splitVisible) {
    const int pIdx=workspace.pane_index(identifier);
    if(pIdx>=0 && pIdx<(int)self.splitPanes.count) pageParent=self.splitPanes[pIdx];
   }
   if(pageParent && item.host.superview!=pageParent) {
    if(pageParent==self.content) [self.content addSubview:item.host positioned:NSWindowBelow relativeTo:self.homeView];
    else [pageParent addSubview:item.host];
    if(item.engine) item.engine->host_geometry_changed();
   }
   item.host.hidden=NO;
   if(item.engine) {
    item.engine->set_occluded(NO);
    item.engine->set_media_suspended(NO);
   }
 if(tabChanged && identifier==id && item.engine) item.engine->focus();
  } else if(!item.host.hidden && !item.hide_scheduled) {
   item.hide_scheduled=true;
   const TabId hid=identifier;
   if(tabChanged && item.video_playing && item.user_started_media)
    [self requestAutoPiPForTab:hid origin:1];
   if(!item.audible && !item.pip_active && item.auto_pip_origin == 0 && item.engine) item.engine->set_occluded(YES);
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if(self.quitting) return;
    auto later=runtimes.find(hid);
    if(later==runtimes.end() || self.detachedTabs[@(hid)] || hid==model.selected() ||
       (workspace.visible_for(model.selected()) && workspace.contains(hid))) {
     if(later!=runtimes.end()) later->second.hide_scheduled=false;
     return;
    }
    // Keep WebKit attached and visible behind the new tab until native PiP
    // either starts or the short entry attempt times out.
    if(later->second.auto_pip_origin != 0 && !later->second.pip_active) {
     later->second.hide_scheduled=false;
     return;
    }
    later->second.host.hidden=YES;
    later->second.hide_scheduled=false;
    if(later->second.engine && !later->second.pip_active) {
     later->second.engine->set_occluded(YES);
    }
    // Detach inactive background tabs from the window hierarchy unless actively
    // playing audible media, in PiP, or on a camera/microphone call. Silent/muted
    // autoplay feed videos (X, LinkedIn, Reddit, etc.) are suspended and detached so
    // IOSurface backing stores, GPU decode, and CVDisplayLink wakeups drop to zero.
    BOOL keepAttached = later->second.pip_active || later->second.auto_pip_origin != 0 ||
                        later->second.audible;
    if(!keepAttached && later->second.host) {
     if(@available(macOS 12.0, *)) {
      for(NSView* sub in later->second.host.subviews) {
       if([sub isKindOfClass:WKWebView.class]) {
        WKWebView* wv = (WKWebView*)sub;
        if(wv.cameraCaptureState != WKMediaCaptureStateNone ||
           wv.microphoneCaptureState != WKMediaCaptureStateNone) {
         keepAttached = YES;
         break;
        }
       }
      }
     }
    }
    if(!keepAttached) {
     if(later->second.engine) later->second.engine->set_media_suspended(YES);
     if(later->second.host.superview) [later->second.host removeFromSuperview];
    }
   });
  } else if(item.host.hidden && item.engine && !item.pip_active) {
   item.engine->set_occluded(YES);
   if(item.auto_pip_origin == 0 && !item.audible) {
    BOOL onCall = NO;
    if(@available(macOS 12.0, *)) {
     for(NSView* sub in item.host.subviews) {
      if([sub isKindOfClass:WKWebView.class]) {
       WKWebView* wv = (WKWebView*)sub;
       if(wv.cameraCaptureState != WKMediaCaptureStateNone ||
          wv.microphoneCaptureState != WKMediaCaptureStateNone) {
        onCall = YES;
        break;
       }
      }
     }
    }
    if(!onCall) {
     item.engine->set_media_suspended(YES);
     if(item.host.superview) [item.host removeFromSuperview];
    }
   }
  }
 }
 [self syncBrowserOcclusion];

 // A single-page host can remain visible briefly for native PiP. Put the
 // incoming slots above every outgoing surface, below home and split overlays.
 // Sorting preserves window attachment, unlike removing and re-adding pages.
 NSMutableArray<NSView*>* order=[self.content.subviews mutableCopy];
 NSMutableArray<NSView*>* slots=[NSMutableArray array];
 if(splitVisible) {
  const size_t n=MIN(workspace.pane_count(), self.splitPanes.count);
  for(size_t i=0;i<n;++i) [slots addObject:self.splitPanes[i]];
 }
 else if(auto it=runtimes.find(id);it!=runtimes.end() && it->second.host.superview==self.content)
  [slots addObject:it->second.host];
 for(NSView* slot in slots) {
  [order removeObjectIdenticalTo:slot];
  const NSUInteger home=[order indexOfObjectIdenticalTo:self.homeView];
  [order insertObject:slot atIndex:home==NSNotFound ? order.count : home];
 }
 if(self.splitFocusRing && [order containsObject:self.splitFocusRing]) {
  [order removeObjectIdenticalTo:self.splitFocusRing];
  [order insertObject:self.splitFocusRing atIndex:0];
 }
 if(![order isEqualToArray:self.content.subviews]) {
  [self.content sortSubviewsUsingFunction:[](__kindof NSView* _Nonnull a,__kindof NSView* _Nonnull b,void* _Nullable context) -> NSComparisonResult {
   NSArray<NSView*>* order=(__bridge NSArray<NSView*>*)context;
   const NSUInteger first=[order indexOfObjectIdenticalTo:a], second=[order indexOfObjectIdenticalTo:b];
   return first<second ? NSOrderedAscending : first>second ? NSOrderedDescending : NSOrderedSame;
  } context:(__bridge void*)order];
 }
 [self syncPageGeometry];
}
- (void)observePageEvent:(NSEvent*)event {
 if(self.quitting || event.window!=self.window || !self.content) return;
 if(event.type==NSEventTypeLeftMouseDown && self.tabList && !self.tabList.hiddenOrHasHiddenAncestor) {
  NSPoint point=[self.tabList convertPoint:event.locationInWindow fromView:nil];
  NSView* hit=[self.tabList hitTest:point];
  if(NSPointInRect(point,self.tabList.bounds) && ![hit isKindOfClass:NSButton.class]) {
   const TabId tab=[self sidebarTabAtRow:[self.tabList rowAtPoint:point]];
   if(tab) [self beginSidebarTabGesture:tab];
  }
 }
 BOOL interacts=NO;
 if(event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeRightMouseDown || event.type==NSEventTypeOtherMouseDown) {
  NSPoint point=[self.content convertPoint:event.locationInWindow fromView:nil];
  interacts=NSPointInRect(point,self.content.bounds);
  if(interacts && workspace.visible_for(model.selected()) && !workspace.collapsed_for_width(NSWidth(self.content.bounds))) {
   const auto tabs=workspace.active_tabs();
   TabId hitPane=0;
   for(size_t i=0;i<tabs.size() && i<self.splitPanes.count;++i) {
    NSView* paneView=self.splitPanes[i];
    if(!paneView.hidden && NSPointInRect(point, paneView.frame)) { hitPane=tabs[i]; break; }
   }
   if(hitPane && hitPane!=model.selected()) [self activateTab:hitPane];
  }
 } else if(event.type==NSEventTypeKeyDown) {
  NSResponder* responder=self.window.firstResponder;
  interacts=[responder isKindOfClass:NSView.class] && [(NSView*)responder isDescendantOf:self.content];
 }
 if(interacts && model.live(model.selected())) model.note_interaction(model.selected());
}
static BOOL SlateAnyWebFullscreenWindowVisible(NSWindow* mainWindow) {
 for(NSWindow* win in NSApp.windows) {
  if(!win.isVisible || win == mainWindow) continue;
  NSString* cls = NSStringFromClass(win.class);
  if([cls containsString:@"FullScreen"] || [cls containsString:@"Fullscreen"]) return YES;
 }
 return NO;
}
static BOOL SlateWebViewHasNativeFullscreen(WKWebView* wv) {
 if(!wv) return NO;
 SEL fsStateSel = NSSelectorFromString(@"fullscreenState");
 if([wv respondsToSelector:fsStateSel]) {
  if(reinterpret_cast<NSInteger(*)(id, SEL)>(objc_msgSend)(wv, fsStateSel) != 0) return YES;
 }
 for(NSString* selName in @[@"_isInFullscreen", @"isInFullscreen", @"_hasFullScreenWindow"]) {
  SEL s = NSSelectorFromString(selName);
  if([wv respondsToSelector:s] && reinterpret_cast<BOOL(*)(id, SEL)>(objc_msgSend)(wv, s)) return YES;
 }
 return NO;
}
- (void)syncBrowserOcclusion {
 const BOOL webFsWindowVisible = SlateAnyWebFullscreenWindowVisible(self.window);
 const BOOL windowVisible=self.window && !self.quitting && !self.window.miniaturized &&
  ((self.window.occlusionState & NSWindowOcclusionStateVisible)!=0 || webFsWindowVisible);
 if(self.chatPanel) [self.chatPanel setWindowOccluded:!windowVisible];
 const TabId selected=model.selected();
 for(auto& [identifier,item]:runtimes) {
  if(!item.engine) continue;
  WKWebView* itemWeb = nil;
  for(NSView* sub in item.host.subviews) {
   if([sub isKindOfClass:WKWebView.class]) { itemWeb = (WKWebView*)sub; break; }
  }
  const BOOL webInFullscreen = item.immersed || SlateWebViewHasNativeFullscreen(itemWeb);
  if(SlateDetachedTabWindow* detached=self.detachedTabs[@(identifier)]) {
   const BOOL visible=webInFullscreen || (identifier==detached.tabId && detached.window.visible && !detached.window.miniaturized &&
    (detached.window.occlusionState&NSWindowOcclusionStateVisible)!=0);
   item.engine->set_occluded(!visible);
   if(!visible && !item.audible && !item.pip_active) item.engine->set_media_suspended(YES);
   else if(visible) item.engine->set_media_suspended(NO);
   continue;
  }
  BOOL onCall = NO;
  if(@available(macOS 12.0, *)) {
   if(itemWeb && (itemWeb.cameraCaptureState != WKMediaCaptureStateNone ||
                  itemWeb.microphoneCaptureState != WKMediaCaptureStateNone)) {
    onCall = YES;
   }
  }
  const auto* paneTab=model.find(identifier);
  const BOOL show=(workspace.visible_for(selected) ? workspace.contains(identifier) : identifier==selected) &&
   paneTab && paneTab->url!="about:blank";
  const BOOL inFullscreen = webInFullscreen || (show && webFsWindowVisible);
  const BOOL keepMedia = inFullscreen || item.pip_active || item.auto_pip_origin != 0 || item.audible || onCall;
  if(inFullscreen || item.pip_active || item.auto_pip_origin != 0) {
   // Never un-hide a background PiP tab's host behind an active tab or the New Tab page;
   // keeping it attached with occluded=NO keeps native macOS PiP alive without leaking through.
   if(item.host && (show || inFullscreen) && item.host.hidden) item.host.hidden = NO;
   item.engine->set_occluded(NO);
   item.engine->set_media_suspended(NO);
   continue;
  }
  if(!windowVisible) {
   item.engine->set_occluded(YES);
   if(!keepMedia) {
    item.engine->set_media_suspended(YES);
    if(item.host && !item.host.hidden) item.host.hidden = YES;
   }
   continue;
  }
  if(show) {
   if(item.host && item.host.hidden) item.host.hidden = NO;
   item.engine->set_occluded(NO);
   item.engine->set_media_suspended(NO);
   continue;
  }
  if(item.hide_scheduled && item.video_playing) continue;
  item.engine->set_occluded(YES);
  if(!keepMedia) item.engine->set_media_suspended(YES);
 }
}
- (void)windowDidChangeOcclusionState:(NSNotification*)notification {
 (void)notification;
 [self syncBrowserOcclusion];
}
- (void)windowDidMiniaturize:(NSNotification*)notification {
 (void)notification;
 [self autoPiPForVisibleWorkspace];
 [self syncBrowserOcclusion];
}
- (void)windowDidDeminiaturize:(NSNotification*)notification {
 (void)notification;
 [self returnAutoPiPForVisibleWorkspace];
 [self syncBrowserOcclusion];
}
// Slate note: Memory pressure trims bounded app-owned caches. Automatic page destruction remains
// disconnected.
- (IBAction)trimMemoryNow:(id)sender {
 (void)sender;
 if(self.quitting) return;
 [[SlateFaviconLoader sharedLoader] trimCache];
 if(self.chatPanel) [self.chatPanel trimMemory];
 [self syncBrowserOcclusion];
 for(auto& [identifier,item]:runtimes) if(item.engine) item.engine->trim_memory();
 slate::PurgeWebKitMemoryCaches(true);
 slate::trim_process_memory(true);
}
- (void)sleepIdleTabsIfNeeded:(slate::Pressure)pressure {
 if(self.quitting || !memorySample.pressure_known) return;
 NSNumber* pref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateAutoSleepMinutes"];
 NSInteger minutes = pref ? pref.integerValue : 10; // Default: 10 minutes (Off = 0)
 if(minutes <= 0) return;
 if(pressure == slate::Pressure::Critical) minutes = MIN(minutes, 2);
 else if(pressure == slate::Pressure::Warning) minutes = MIN(minutes, 5);
 else if(runtimes.size() > 4) minutes = MIN(minutes, 5);

 const auto now = std::chrono::steady_clock::now();
 const auto threshold = std::chrono::minutes(minutes);
 const TabId selected = model.selected();
 if(!self.pendingSleepChecks) self.pendingSleepChecks = [NSMutableSet set];

 // Collect WKWebViews with active downloads so we never sleep a downloading tab.
 NSMutableSet<WKWebView*>* downloadingViews = [NSMutableSet set];
 for(SlateDownloadItem* dl in [SlateDownloadManager sharedManager].activeDownloads) {
  if(dl.sourceWebView) [downloadingViews addObject:dl.sourceWebView];
 }

 struct Candidate { TabId id; std::chrono::steady_clock::time_point last_used; };
 std::vector<Candidate> candidates;
 for(const auto& tab : model.tabs()) {
  if(!model.live(tab.id) || model.closing(tab.id)) continue;
  if([self.pendingSleepChecks containsObject:@(tab.id)]) continue;
  if(tab.selected || tab.id == selected || tab.pinned || tab.protected_content || tab.page_interacted) continue;
  if(tab.url == "about:blank" || tab.url == "about:blank#popup") continue;
  if(workspace.member(tab.id) || self.detachedTabs[@(tab.id)] || self.floatingTabId == tab.id) continue;
  if(tab.pip_active) continue;
  if(now - tab.last_used < threshold) continue;
  auto rtIt = runtimes.find(tab.id);
  if(rtIt == runtimes.end() || !rtIt->second.engine) continue;
  const auto& rt = rtIt->second;
  if(rt.audible || rt.pip_active || rt.loading) continue;
  if(rt.host) {
   BOOL busy = NO;
   for(NSView* sub in rt.host.subviews) {
    if([sub isKindOfClass:WKWebView.class]) {
     WKWebView* wv = (WKWebView*)sub;
     if([downloadingViews containsObject:wv]) { busy = YES; break; }
     if(@available(macOS 12.0, *)) {
      if(wv.cameraCaptureState != WKMediaCaptureStateNone ||
         wv.microphoneCaptureState != WKMediaCaptureStateNone) {
       busy = YES; break;
      }
     }
    }
   }
   if(busy) continue;
  }
  candidates.push_back({tab.id, tab.last_used});
 }
 if(candidates.empty()) return;
 // Oldest idle tabs first; probe at most 3 per tick to keep wakeups minimal.
 std::sort(candidates.begin(), candidates.end(), [](const Candidate& a, const Candidate& b) {
  return a.last_used < b.last_used;
 });
 const size_t limit = std::min<size_t>(candidates.size(), 3);
 for(size_t i = 0; i < limit; ++i) {
  const TabId tid = candidates[i].id;
  auto rtIt = runtimes.find(tid);
  if(rtIt == runtimes.end() || !rtIt->second.engine) continue;
  [self.pendingSleepChecks addObject:@(tid)];
  // Phase 1 -> Phase 2: asynchronously inspect live DOM/media/capture/download/dialog state
  // before permitting a cancellable Discard transition.
  rtIt->second.engine->inspect_protection();
 }
}
- (void)completePendingSleepCheckForTab:(TabId)identifier {
 if(!self.pendingSleepChecks || ![self.pendingSleepChecks containsObject:@(identifier)]) return;
 [self.pendingSleepChecks removeObject:@(identifier)];
 if(self.quitting || !memorySample.pressure_known) return;
 NSNumber* pref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlateAutoSleepMinutes"];
 NSInteger minutes = pref ? pref.integerValue : 10;
 if(minutes <= 0) return;
 if(memorySample.pressure == slate::Pressure::Critical) minutes = MIN(minutes, 2);
 else if(memorySample.pressure == slate::Pressure::Warning) minutes = MIN(minutes, 5);
 else if(runtimes.size() > 4) minutes = MIN(minutes, 5);

 const auto* tab = model.find(identifier);
 if(!tab || !model.live(identifier) || model.closing(identifier)) return;
 if(tab->selected || identifier == model.selected() || tab->pinned || tab->protected_content || tab->page_interacted || tab->pip_active) return;
 if(workspace.member(identifier) || self.detachedTabs[@(identifier)] || self.floatingTabId == identifier) return;
 auto rtIt = runtimes.find(identifier);
 if(rtIt == runtimes.end() || !rtIt->second.engine || rtIt->second.audible || rtIt->second.pip_active || rtIt->second.loading) return;

 const auto now = std::chrono::steady_clock::now();
 if(now - tab->last_used < std::chrono::minutes(minutes)) return;
 if(tab->is_protected(now)) {
  if(getenv("SLATE_PERF_TRACE")) {
   fprintf(stderr, "SLATE_AUTO_SLEEP_BLOCKED id=%llu reason=%s\n",
           static_cast<unsigned long long>(identifier), tab->protection_reason(now).c_str());
  }
  return;
 }
 fprintf(stderr, "SLATE_AUTO_SLEEP id=%llu idle_min=%ld\n",
         static_cast<unsigned long long>(identifier), (long)minutes);
 [self beginClose:identifier reason:slate::CloseReason::Discard];
}
- (void)memoryChanged:(slate::MemorySample)sample {
 const BOOL pressureChanged=sample.pressure!=memorySample.pressure || sample.pressure_known!=memorySample.pressure_known;
 memorySample=sample;
 if(self.quitting) return;

 if(sample.pressure==slate::Pressure::Warning || sample.pressure==slate::Pressure::Critical) {
  [[SlateFaviconLoader sharedLoader] trimCache];
  if(self.chatPanel) [self.chatPanel trimMemory];
  [self syncBrowserOcclusion];
  for(auto& [identifier,item]:runtimes) if(item.engine) item.engine->trim_memory();
  slate::PurgeWebKitMemoryCaches(true);
  slate::trim_process_memory(true);
 } else {
  if([NSApp isActive] && sample.browser_footprint_bytes > 180ULL * 1024ULL * 1024ULL) {
   // Reclaim empty malloc pages only when active and above 180 MB; avoid waking idle WebContent processes.
   slate::trim_process_memory(false);
  }
 }
 [self sleepIdleTabsIfNeeded:sample.pressure];
 if(pressureChanged)
  fprintf(stderr,"SLATE_MEMORY pressure=%s main_process_bytes=%llu\n",
   !sample.pressure_known ? "unknown" : sample.pressure==slate::Pressure::Critical ? "critical" : sample.pressure==slate::Pressure::Warning ? "warning" : "normal",
   static_cast<unsigned long long>(sample.browser_footprint_bytes));
}
- (void)scheduleSave {
 if(self.quitting) return;
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveSession) object:nil];
 [self performSelector:@selector(saveSession) withObject:nil afterDelay:0.3];
}
// Slate note: Persist metadata for regular tabs and Spaces, excluding private tabs; running page contents
// are not serialized.
- (void)saveSession {
 if(!self.sessionWritable || !session) return;
 try { session->save(model.tabs(), model.groups()); }
 catch(const std::exception&) { self.sessionWritable=NO; [self refresh]; }
 [self persistUiPrefs];
 if(bookmarks) {
  try { slate::save_bookmarks(BookmarksPath().UTF8String, *bookmarks); }
  catch(const std::exception&) {}
 }
 if(self.spacesManager && self.spacesManager.currentSpaceId) {
  self.spacesManager.parkedTabs[self.spacesManager.currentSpaceId] = [self serializedCurrentSpaceTabs];
  self.spacesManager.parkedGroups[self.spacesManager.currentSpaceId] = [self serializedCurrentSpaceGroups];
  [self.spacesManager saveSpaces];
 }
}
- (BOOL)openSplitWithTab:(TabId)identifier side:(slate::SplitSide)side base:(TabId)base {
 if(self.quitting || !model.find(identifier) || model.closing(identifier)) return NO;
 [self hideSplitDrag];
 const auto action=workspace.open_action(identifier,base);
 if(action==slate::SplitOpenAction::ShowExisting) {
  // A tab already in a split belongs to that pair. Showing it must never
  // silently dismantle the pair to reuse the tab in another split.
  [self activateTab:identifier];
  return YES;
 }
 // A split must use the tab that was actually targeted. Never manufacture a
 // blank New Tab when the drag loses its destination or targets an existing pair.
 if(action!=slate::SplitOpenAction::PairWithBase ||
    !model.find(base) || model.closing(base)) { NSBeep(); return NO; }
 if(!workspace.open(base,identifier,side)) { NSBeep(); return NO; }
 const auto* pairedLeft=model.find(workspace.left);
 const auto* pairedRight=model.find(workspace.right);
 if(pairedLeft && pairedRight && !pairedLeft->pinned && !pairedRight->pinned &&
    pairedLeft->group_id==pairedRight->group_id) {
  // Keep the visible pair adjacent in the existing tab order. No WebView is
  // recreated, and only one strip rebuild is needed after the split opens.
  TabId afterLeft=0;
  BOOL passedLeft=NO;
  for(const auto& tab:model.tabs()) {
   if(tab.id==workspace.left) { passedLeft=YES; continue; }
   if(passedLeft && tab.id!=workspace.right && !tab.pinned &&
      tab.group_id==pairedLeft->group_id) { afterLeft=tab.id; break; }
  }
  if(side==slate::SplitSide::Left) model.move_tab_before(workspace.left,workspace.right);
  else model.move_tab_before(workspace.right,afterLeft);
 }
 self.splitInstalling=YES;
 const TabId partner=identifier==workspace.left ? workspace.right : workspace.left;
 const auto* partnerTab=model.find(partner);
 if(partnerTab && partnerTab->url!="about:blank" && !model.closing(partner) &&
    !runtimes.contains(partner)) [self activateTab:partner];
 [self activateTab:identifier];
 self.splitInstalling=NO;
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 [self refresh];
 [self scheduleSave];
 return YES;
}
- (BOOL)addTabToActiveSplit:(TabId)identifier neighbour:(TabId)neighbour before:(BOOL)before {
 if(self.quitting || !model.find(identifier) || model.closing(identifier)) return NO;
 [self hideSplitDrag];
 if(!workspace.visible_for(model.selected()) || workspace.is_full() || workspace.member(identifier)) {
  NSBeep(); return NO;
 }
 if(!workspace.add_pane(identifier, neighbour, before)) { NSBeep(); return NO; }
 // Keep split members adjacent in the tab strip order.
 const auto tabs=workspace.active_tabs();
 const auto* firstTab=model.find(tabs.front());
 const auto* addedTab=model.find(identifier);
 if(firstTab && addedTab && !firstTab->pinned && !addedTab->pinned && firstTab->group_id==addedTab->group_id) {
  const int idx=workspace.pane_index(identifier);
  if(idx>=0 && static_cast<size_t>(idx+1)<tabs.size()) {
   model.move_tab_before(identifier, tabs[idx+1]);
  } else if(idx>0) {
   TabId afterPrev=0;
   BOOL passedPrev=NO;
   for(const auto& t : model.tabs()) {
    if(t.id==tabs[idx-1]) { passedPrev=YES; continue; }
    if(passedPrev && t.id!=identifier && !t.pinned && t.group_id==firstTab->group_id) { afterPrev=t.id; break; }
   }
   model.move_tab_before(identifier, afterPrev);
  }
 }
 self.splitInstalling=YES;
 for(TabId pid : tabs) {
  const auto* pt=model.find(pid);
  if(pt && pt->url!="about:blank" && !model.closing(pid) && !runtimes.contains(pid)) {
   [self activateTab:pid];
  }
 }
 [self activateTab:identifier];
 self.splitInstalling=NO;
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 self.displayedSplitSignature=@"";
 [self refresh];
 [self scheduleSave];
 return YES;
}
- (BOOL)isSplitPlaceholderTab:(TabId)identifier {
 const auto* tab=model.find(identifier);
 return tab && tab->url=="about:blank" && workspace.member(identifier);
}
- (BOOL)replaceEmptySplitTab:(TabId)empty withTab:(TabId)identifier {
 const auto* placeholder=model.find(empty);
 if(self.quitting || !placeholder || placeholder->url!="about:blank" ||
    !model.find(identifier) || model.closing(identifier) || workspace.member(identifier) ||
    !workspace.member(empty)) return NO;
 workspace.select(empty);
 workspace.replace_tab(empty, identifier);
 self.splitInstalling=YES;
 [self activateTab:identifier];
 self.splitInstalling=NO;
 [self performClose:empty reason:slate::CloseReason::Remove];
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 self.displayedSplitSignature=@"";
 [self refresh];
 [self scheduleSave];
 return YES;
}
- (void)bringOpenTabIntoBlankSplit:(NSButton*)sender {
 const TabId openId=(TabId)sender.tag;
 if(!openId || !workspace.visible_for(model.selected())) return;
 TabId blankId=0;
 for(TabId pid : workspace.active_tabs()) {
  const auto* pt=model.find(pid);
  if(pt && pt->url=="about:blank") { blankId=pid; break; }
 }
 if(blankId) [self replaceEmptySplitTab:blankId withTab:openId];
}
- (void)rebuildSplitBlankPicker {
 if(!self.splitBlankPicker) return;
 for(NSView* sub in [self.splitBlankPicker.subviews copy]) [sub removeFromSuperview];
 if(!workspace.visible_for(model.selected())) { self.splitBlankPicker.hidden=YES; return; }
 NSMutableArray<NSNumber*>* candidates=[NSMutableArray array];
 for(const auto& t : model.tabs()) {
  if(t.url=="about:blank" || workspace.contains(t.id) || model.closing(t.id)) continue;
  [candidates addObject:@(t.id)];
  if(candidates.count >= 6) break;
 }
 if(!candidates.count) { self.splitBlankPicker.hidden=YES; return; }
 const BOOL dark=[self isDarkAppearance];
 NSColor* accent=SplitAccentBorderColor(self.accentId, self.accentHex, dark);
 self.splitBlankPicker.layer.backgroundColor=[(dark ? [NSColor colorWithCalibratedWhite:0.13 alpha:0.92] : [NSColor colorWithCalibratedWhite:0.99 alpha:0.94]) CGColor];
 self.splitBlankPicker.layer.borderColor=[accent colorWithAlphaComponent:0.35].CGColor;
 const CGFloat rowH=30.0;
 const CGFloat headerH=26.0;
 const CGFloat pad=10.0;
 const CGFloat totalH=pad + headerH + candidates.count * rowH + pad;
 self.splitBlankPicker.frame=NSMakeRect(NSMinX(self.splitBlankPicker.frame), NSMinY(self.splitBlankPicker.frame), 280, totalH);
 NSTextField* header=[NSTextField labelWithString:@"Or bring in an open tab"];
 header.font=[NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
 header.textColor=NSColor.secondaryLabelColor;
 header.frame=NSMakeRect(14, totalH - pad - 20, 252, 18);
 [self.splitBlankPicker addSubview:header];
 for(NSUInteger i=0;i<candidates.count;++i) {
  const TabId tid=[candidates[i] unsignedLongLongValue];
  const auto* tab=model.find(tid);
  if(!tab) continue;
  NSButton* btn=[[NSButton alloc] initWithFrame:NSMakeRect(8, totalH - pad - headerH - (i+1)*rowH, 264, rowH - 2)];
  btn.bordered=NO;
  btn.wantsLayer=YES;
  btn.layer.cornerRadius=7;
  btn.layer.backgroundColor=[NSColor.labelColor colorWithAlphaComponent:dark ? 0.06 : 0.04].CGColor;
  btn.alignment=NSTextAlignmentLeft;
  btn.font=[NSFont systemFontOfSize:12.5];
  btn.title=[NSString stringWithFormat:@"  %@", TabLabel(*tab)];
  btn.image=[self iconForTab:*tab];
  btn.imagePosition=NSImageLeft;
  btn.imageScaling=NSImageScaleProportionallyDown;
  btn.tag=(NSInteger)tid;
  btn.target=self;
  btn.action=@selector(bringOpenTabIntoBlankSplit:);
  [self.splitBlankPicker addSubview:btn];
 }
 self.splitBlankPicker.hidden=NO;
}
- (void)exitSplitView:(id)sender {
 const TabId target=[sender isKindOfClass:NSMenuItem.class] && ((NSMenuItem*)sender).representedObject
  ? (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue] : model.selected();
 if(!workspace.member(target)) return;
 workspace.select(target);
 workspace.clear();
 workspace.select(model.selected());
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 self.displayedSplitSignature=@"";
 [self refresh];
 [self scheduleSave];
}
- (void)detachSplitPane:(id)sender {
 const TabId target=[sender isKindOfClass:NSMenuItem.class] && ((NSMenuItem*)sender).representedObject
  ? (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue] : model.selected();
 if(!workspace.member(target)) return;
 workspace.remove(target);
 workspace.select(model.selected());
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 self.displayedSplitSignature=@"";
 [self refresh];
 [self scheduleSave];
}
- (void)evenSplitPanes:(id)sender {
 (void)sender;
 if(!workspace.visible_for(model.selected())) return;
 workspace.even();
 [self syncPageGeometry];
 [self scheduleSave];
}
- (void)addBlankPaneToSplit:(id)sender {
 (void)sender;
 if(!workspace.visible_for(model.selected()) || workspace.is_full()) { NSBeep(); return; }
 try {
  const TabId empty=model.add("about:blank");
  [self addTabToActiveSplit:empty neighbour:model.selected() before:NO];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)addTabToSplitFromMenu:(NSMenuItem*)sender {
 const TabId identifier=(TabId)[sender.representedObject unsignedLongLongValue];
 if(!identifier || !model.find(identifier)) return;
 [self addTabToActiveSplit:identifier neighbour:model.selected() before:NO];
}
- (void)swapSplitSides:(id)sender {
 const TabId target=[sender isKindOfClass:NSMenuItem.class] && ((NSMenuItem*)sender).representedObject
  ? (TabId)[((NSMenuItem*)sender).representedObject unsignedLongLongValue] : model.selected();
 if(!workspace.member(target)) return;
 workspace.select(target);
 workspace.swap();
 workspace.select(model.selected());
 self.displayedSplitLeft=0;
 self.displayedSplitRight=0;
 self.displayedSplitSignature=@"";
 [self refresh];
 [self scheduleSave];
}
- (void)splitTabFromMenu:(NSMenuItem*)sender {
 TabId identifier=(TabId)[sender.representedObject unsignedLongLongValue];
 slate::SplitSide side=sender.tag==0 ? slate::SplitSide::Left : slate::SplitSide::Right;
 const TabId selected=model.selected();
 if(!model.find(identifier) || workspace.member(identifier)) {
  [self openSplitWithTab:identifier side:side base:selected];
  return;
 }
 if(selected==identifier) {
  try {
   const TabId empty=model.add("about:blank");
   [self openSplitWithTab:empty side:side base:identifier];
  } catch(const std::exception&) { NSBeep(); }
 } else if(workspace.member(selected)) {
  if(!workspace.is_full()) {
   [self addTabToActiveSplit:identifier neighbour:selected before:(side==slate::SplitSide::Left)];
  } else {
   try {
    const TabId empty=model.add("about:blank");
    [self openSplitWithTab:identifier side:side base:empty];
   } catch(const std::exception&) { NSBeep(); }
  }
 } else {
  [self openSplitWithTab:identifier side:side base:selected];
 }
}
- (void)setSplitDivider:(NSInteger)dividerIndex atWindowPoint:(NSPoint)point {
 if(!workspace.visible_for(model.selected()) || NSWidth(self.content.bounds)<1) return;
 const size_t n=workspace.pane_count();
 if(n < 2 || dividerIndex < 0 || static_cast<size_t>(dividerIndex) + 1 >= n) return;
 const CGFloat totalW=NSWidth(self.content.bounds);
 const CGFloat gutter=7.0;
 const CGFloat inset=6.0;
 const CGFloat availW=MAX(1.0, totalW - 2*inset - gutter * static_cast<CGFloat>(n - 1));
 NSPoint local=[self.content convertPoint:point fromView:nil];
 auto shares=workspace.clamped_sizes(totalW);
 double prefix=0.0;
 for(size_t i=0;i<static_cast<size_t>(dividerIndex);++i) prefix += shares[i];
 const double pairTotal=shares[dividerIndex] + shares[dividerIndex + 1];
 const CGFloat pairStartX=inset + prefix * availW + static_cast<CGFloat>(dividerIndex) * gutter;
 CGFloat rawLeftW=local.x - pairStartX - gutter * 0.5;
 // Magnetic snap to even split (lovesea PaneStage: 15pt snap, 20pt unsnap).
 const CGFloat evenW=(pairTotal * 0.5) * availW;
 const CGFloat dist=fabs(rawLeftW - evenW);
 if(self.splitDividerSnapped) {
  if(dist < 20.0) rawLeftW=evenW;
  else self.splitDividerSnapped=NO;
 } else if(dist <= 15.0) {
  rawLeftW=evenW;
  self.splitDividerSnapped=YES;
  [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:NSHapticFeedbackPatternAlignment
                                                   performanceTime:NSHapticFeedbackPerformanceTimeNow];
 }
 const double least=slate::SplitPair::least_share(n);
 double newLeft=std::clamp(static_cast<double>(rawLeftW) / availW, least, MAX(least, pairTotal - least));
 shares[dividerIndex]=newLeft;
 shares[dividerIndex + 1]=MAX(least, pairTotal - newLeft);
 if(n == 2) {
  workspace.ratio=shares[0];
  workspace.ratio=workspace.clamped_ratio(totalW);
  workspace.set_sizes({workspace.ratio, 1.0 - workspace.ratio});
 } else {
  workspace.set_sizes(shares);
 }
 [self syncPageGeometry];
}
- (void)setSplitRatioAtWindowPoint:(NSPoint)point {
 [self setSplitDivider:0 atWindowPoint:point];
}
- (void)finishSplitResize { [self scheduleSave]; }
- (void)hideSplitDrag {
 splitIntent.reset();
 if(self.splitHoveredTab) {
  SlateTabPill* pill=[self pillViewForTabId:self.splitHoveredTab];
  if(pill) [pill applySelected:pill.selectedTab filled:pill.expanded hovered:pill.hovered title:pill.title incognito:pill.incognitoTab];
  self.splitHoveredTab=0;
 }
 self.splitDraggedTab=0;
 self.splitDropSide=0;
 self.splitPreviewTarget=0;
 self.splitOverlay.hidden=YES;
 self.splitOverlay.alphaValue=1;
 if(self.splitHintOverlay) self.splitHintOverlay.hidden=YES;
 for(NSView* card in self.splitPreviewCards) card.hidden=YES;
 if(self.splitPreview) self.splitPreview.hidden=YES;
}
- (BOOL)updateTabSplitIntent:(TabId)source target:(TabId)target side:(slate::SplitSide)side atWindowPoint:(NSPoint)point {
 [self hideSplitDrag]; return NO;
}
- (NSPoint)splitDragPointer {
 NSEvent* event=NSApp.currentEvent;
 if(event.window==self.window && (event.type==NSEventTypeLeftMouseDragged || event.type==NSEventTypeLeftMouseUp))
  return [self.window convertPointToScreen:event.locationInWindow];
 return NSEvent.mouseLocation;
}
- (void)stopSplitDragTracking {
 [self.splitDragTimer invalidate]; self.splitDragTimer=nil;
 if(self.splitEscapeMonitor) [NSEvent removeMonitor:self.splitEscapeMonitor];
 self.splitEscapeMonitor=nil;
}
- (void)updateSplitDragAtScreenPoint:(NSPoint)screenPoint tab:(TabId)identifier base:(TabId)base {
 if(self.splitDragCancelled || !identifier || !model.find(identifier) || model.closing(identifier) || workspace.member(identifier) ||
    !self.window || !self.content) { [self hideSplitDrag]; return; }
 for(NSWindow* window in NSApp.orderedWindows) {
  if(window.visible && !window.miniaturized && NSPointInRect(screenPoint,window.frame) &&
     (window==self.window || [self detachedTabForWindow:window])) {
   if(window!=self.window) { [self hideSplitDrag]; return; }
   break;
  }
 }
 const NSPoint windowPoint=[self.window convertPointFromScreen:screenPoint];
 const NSPoint point=[self.content convertPoint:windowPoint fromView:nil];
 if(!NSPointInRect(point,self.content.bounds)) { [self hideSplitDrag]; return; }
 TabId target=base;
 NSInteger candidate=0;
 int zone=1;
 BOOL addingToExistingSplit=NO;
 NSRect page=self.content.bounds;
 if(workspace.visible_for(model.selected())) {
  // Find which existing split pane the pointer is over.
  const auto activeTabs=workspace.active_tabs();
  NSRect hitRect=page;
  TabId hitTab=0;
  for(size_t i=0;i<activeTabs.size() && i<self.splitPanes.count;++i) {
   NSView* pv=self.splitPanes[i];
   if(!pv.hidden && NSPointInRect(point, pv.frame)) { hitTab=activeTabs[i]; hitRect=pv.frame; break; }
  }
  if(!hitTab && !activeTabs.empty()) hitTab=activeTabs.front();
  target=hitTab;
  if([self isSplitPlaceholderTab:target]) {
   const int shown=self.splitPreviewTarget==target ? (int)self.splitDropSide : 0;
   if(slate::SplitDragIntent::edge_side(NSWidth(hitRect), point.x - NSMinX(hitRect), shown)) {
    candidate=(point.x < NSMidX(hitRect)) ? 1 : 2;
   }
   zone=3;
  } else if(!workspace.is_full()) {
   // lovesea parity: dragging a tab onto the edge of an active 2- or 3-pane split adds a 3rd/4th pane!
   const int shown=self.splitDraggedTab==identifier && self.splitPreviewTarget==target ? (int)self.splitDropSide : 0;
   candidate=slate::SplitDragIntent::edge_side(NSWidth(hitRect), point.x - NSMinX(hitRect), shown);
   addingToExistingSplit=YES;
   zone=2;
  } else {
   [self hideSplitDrag]; return;
  }
 } else if(model.find(base) && !model.closing(base) && workspace.open_action(identifier,base)==slate::SplitOpenAction::PairWithBase) {
  const int shown=self.splitDraggedTab==identifier && self.splitPreviewTarget==target ? (int)self.splitDropSide : 0;
  candidate=slate::SplitDragIntent::edge_side(NSWidth(page),point.x,shown);
 } else { [self hideSplitDrag]; return; }

 if(!candidate) {
  // Over the middle of a splittable page: show faint edge drop hints (lovesea SplitDropHint).
  self.splitOverlay.hidden=YES;
  self.splitDropSide=0;
  self.splitPreviewTarget=0;
  if(self.splitHintOverlay) {
   [self layoutSplitOverlay];
   self.splitHintOverlay.hidden=NO;
  }
  return;
 }
 // For interactive sidebar drags (splitSourceTab == identifier), arm the edge preview immediately
 // so dragging a tab from the vertical sidebar onto a page edge works smoothly without dwelling.
 const BOOL sidebarLiveDrag = (self.splitSourceTab == identifier);
 const BOOL armed = sidebarLiveDrag || splitIntent.update(identifier,target,zone,(int)candidate,point.x,point.y,CACurrentMediaTime());
 if(!armed) {
  self.splitOverlay.hidden=YES; self.splitDropSide=0; self.splitPreviewTarget=0;
  if(self.splitHintOverlay) { [self layoutSplitOverlay]; self.splitHintOverlay.hidden=NO; }
  return;
 }
 const BOOL changed=self.splitOverlay.hidden || self.splitDropSide!=candidate || self.splitPreviewTarget!=target;
 self.splitDraggedTab=identifier; self.splitPreviewTarget=target;
 self.splitDragBaseTab=base; self.splitDropSide=candidate;
 if(self.splitHintOverlay) self.splitHintOverlay.hidden=YES;
 self.splitOverlay.hidden=NO; self.splitOverlay.alphaValue=1;

 // Build live multi-pane drop preview (lovesea SplitDropPreview) with Settings accent outer line!
 const BOOL dark=[self isDarkAppearance];
 NSColor* accent=SplitAccentBorderColor(self.accentId, self.accentHex, dark);
 const auto* carriedTab=model.find(identifier);
 NSString* carriedTitle=carriedTab ? TabLabel(*carriedTab) : @"New Tab";
 NSMutableArray<NSDictionary*>* slots=[NSMutableArray array];
 if(workspace.visible_for(model.selected()) && addingToExistingSplit) {
  for(TabId pid : workspace.active_tabs()) {
   const auto* pt=model.find(pid);
   NSString* title=pt ? TabLabel(*pt) : @"Page";
   if(pid == target && candidate == 1) [slots addObject:@{@"title":carriedTitle, @"proposed":@YES}];
   [slots addObject:@{@"title":title, @"proposed":@NO}];
   if(pid == target && candidate == 2) [slots addObject:@{@"title":carriedTitle, @"proposed":@YES}];
  }
 } else if(workspace.visible_for(model.selected())) {
  for(TabId pid : workspace.active_tabs()) {
   const auto* pt=model.find(pid);
   if(pid == target) [slots addObject:@{@"title":carriedTitle, @"proposed":@YES}];
   else [slots addObject:@{@"title":pt ? TabLabel(*pt) : @"Page", @"proposed":@NO}];
  }
 } else {
  const auto* baseTab=model.find(target);
  NSString* baseTitle=baseTab ? TabLabel(*baseTab) : @"Page";
  if(candidate == 1) {
   [slots addObject:@{@"title":carriedTitle, @"proposed":@YES}];
   [slots addObject:@{@"title":baseTitle, @"proposed":@NO}];
  } else {
   [slots addObject:@{@"title":baseTitle, @"proposed":@NO}];
   [slots addObject:@{@"title":carriedTitle, @"proposed":@YES}];
  }
 }

 const NSRect bounds=self.splitOverlay.bounds;
 const CGFloat margin=10.0;
 const CGFloat gap=7.0;
 const NSUInteger count=MIN(slots.count, self.splitPreviewCards.count);
 const CGFloat slotW=count > 0 ? MAX(0, (NSWidth(bounds) - 2*margin - gap*(count - 1)) / (CGFloat)count) : 0;
 const CGFloat slotH=MAX(0, NSHeight(bounds) - 2*margin);
 for(NSUInteger i=0;i<self.splitPreviewCards.count;++i) {
  NSView* card=self.splitPreviewCards[i];
  if(i >= count) { card.hidden=YES; continue; }
  NSDictionary* info=slots[i];
  const BOOL proposed=[info[@"proposed"] boolValue];
  card.hidden=NO;
  card.frame=NSMakeRect(margin + i*(slotW + gap), margin, slotW, slotH);
  card.layer.cornerRadius=12;
  if(proposed) {
   card.layer.backgroundColor=[accent colorWithAlphaComponent:dark ? 0.22 : 0.14].CGColor;
   card.layer.borderWidth=2.0;
   card.layer.borderColor=accent.CGColor;
  } else {
   card.layer.backgroundColor=[(dark ? [NSColor colorWithCalibratedWhite:0.12 alpha:0.55] : [NSColor colorWithCalibratedWhite:1.0 alpha:0.55]) CGColor];
   card.layer.borderWidth=1.0;
   card.layer.borderColor=[NSColor.labelColor colorWithAlphaComponent:0.16].CGColor;
  }
  NSImageView* icon=(NSImageView*)SplitChild(card,@"split-icon");
  NSTextField* label=(NSTextField*)SplitChild(card,@"split-label");
  icon.hidden=!proposed;
  icon.frame=NSMakeRect(round((slotW - 22)/2), round(slotH/2 + 8), 22, 22);
  icon.contentTintColor=accent;
  label.stringValue=info[@"title"];
  label.textColor=proposed ? NSColor.labelColor : NSColor.secondaryLabelColor;
  label.frame=NSMakeRect(12, round(slotH/2 - 18), MAX(0, slotW - 24), 20);
 }
 if(self.splitPreview) self.splitPreview.hidden=YES;
 if(changed) [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:NSHapticFeedbackPatternAlignment performanceTime:NSHapticFeedbackPerformanceTimeNow];
}
- (BOOL)finishSplitDragAtScreenPoint:(NSPoint)screenPoint tab:(TabId)identifier base:(TabId)base {
 const BOOL shown=!self.splitOverlay.hidden && self.splitDraggedTab==identifier && self.splitDropSide!=0;
 const NSInteger previousSide=self.splitDropSide;
 const TabId previousTarget=self.splitPreviewTarget;
 [self updateSplitDragAtScreenPoint:screenPoint tab:identifier base:base];
 const NSInteger side=self.splitDropSide;
 const TabId target=self.splitPreviewTarget;
 const BOOL valid=shown && side==previousSide && target==previousTarget;
 [self hideSplitDrag];
 if(!valid || !side) return NO;
 if(workspace.visible_for(model.selected())) {
  if([self isSplitPlaceholderTab:target]) return [self replaceEmptySplitTab:target withTab:identifier];
  if(!workspace.is_full()) return [self addTabToActiveSplit:identifier neighbour:target before:(side==1)];
  return NO;
 }
 return [self openSplitWithTab:identifier side:side==1 ? slate::SplitSide::Left : slate::SplitSide::Right base:target];
}
// Slate note: Selecting an unloaded tab creates its runtime on demand; selecting an already loaded tab
// reuses it.
- (void)activateTab:(TabId)identifier {
 const CFTimeInterval switchStart = CACurrentMediaTime();
 const TabId prevTab = model.selected();
 [self.pendingSleepChecks removeObject:@(identifier)];
 if(model.close_reason(identifier) == slate::CloseReason::Discard) {
  model.cancel_close(identifier);
 }
 [self rememberOmniboxDraft];
 if(self.quitting) { [self scheduleRefresh]; return; }
 if(SlateDetachedTabWindow* detached=self.detachedTabs[@(identifier)]) {
  [detached selectTab:identifier];
  [detached.window makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
  return;
 }
 [self dismissOmniboxOverlay];
 // A restored or discarded split partner may not have a WKWebView yet. Load it
 // once before showing the pair; normal tab switches reuse both live views.
 if(!self.splitInstalling && workspace.member(identifier)) {
  const auto pair=workspace.pair_for(identifier);
  const TabId partner=identifier==pair->left ? pair->right : pair->left;
  const auto* partnerTab=model.find(partner);
  if(partnerTab && partnerTab->url!="about:blank" && !model.closing(partner) &&
     !runtimes.contains(partner)) {
   self.splitInstalling=YES;
   [self activateTab:partner];
   self.splitInstalling=NO;
  }
 }
 // If we're switching TO the floating tab and it was entered automatically, bring it back inline.
 if(self.floatWindow.showing && self.floatingTabId == identifier) {
  auto floatIt = runtimes.find(identifier);
  if(floatIt != runtimes.end() && floatIt->second.auto_pip_origin != 0) {
   [self dropFloat];
  }
 }
 auto returning=runtimes.find(identifier);
 if(returning!=runtimes.end() && returning->second.auto_pip_origin==1 &&
    returning->second.pip_active && returning->second.engine) {
  returning->second.pip_returning=true;
  [self exitNativePiPForTab:identifier];
 }
 const TabId previous=model.selected();
 // Launch automatic PiP on the outgoing playing tab immediately before layout/focus work so PiP feels instant.
 if(previous && previous!=identifier && !self.splitInstalling) {
  const BOOL staysVisible = workspace.visible_for(identifier) && workspace.contains(previous);
  if(!staysVisible) {
   auto prevIt=runtimes.find(previous);
   if(prevIt!=runtimes.end() && prevIt->second.video_playing && prevIt->second.user_started_media &&
      !prevIt->second.pip_active && !prevIt->second.suppress_auto_pip) {
    [self requestAutoPiPForTab:previous origin:1];
   }
  }
 }
 if(previous!=identifier && self.pendingAdoptedTab!=identifier) [self dismissPeekIfActive];
 if(previous!=identifier && !self.splitInstalling) [self rememberSwitcherTab:previous];
 if(!model.select(identifier)) { [self scheduleRefresh]; return; }
 if(!self.splitInstalling) workspace.select(identifier);

 // FAST PATH: if the target tab is already loaded, flip page visibility IMMEDIATELY
 // before secondary chrome (extensions/zoom/pip/menus) so Tab Switch -> Shown is < 3ms!
 if(runtimes.contains(identifier)) {
  if(self.chatPanel && self.chatPanel.fullPageMode) [self applyTabLayout:NO];
  if(!self.splitInstalling) [self presentWorkspacePages];
  if(previous != identifier && (getenv("SLATE_PERF_TRACE") || getenv("SLATE_BENCH_CLEAN"))) {
   fprintf(stderr, "SLATE_PERF tab_switch_ms=%.2f\n", (CACurrentMediaTime() - switchStart) * 1000.0);
  }
  [self scheduleRefresh]; [self scheduleSave];
  __weak SlateDelegate* weakTabSelf = self;
  dispatch_async(dispatch_get_main_queue(), ^{
   SlateDelegate* strong = weakTabSelf;
   if(!strong || strong.quitting) return;
   if(identifier != prevTab) {
    [[SlateExtensionsManager sharedManager] notifyTabActivated:identifier previousTabId:prevTab];
    [strong rebuildExtensionButtons];
    [strong.zoomIndicator dismiss];
    [SlateSiteCardPanel hide];
    [strong updatePipButtonState];
    if(strong.findBar && strong.findBar.isVisible) {
     [strong.findBar syncWithWebView:[strong currentWebView]];
    }
   }
   [strong updateZoomMenu];
   if(auto it=runtimes.find(identifier); it!=runtimes.end() && it->second.engine) {
    if(const auto* tab=model.find(identifier)) it->second.engine->set_zoom(ZoomLevelForPercent(tab->zoom_percent));
    it->second.engine->focus();
    it->second.engine->inspect_protection();
   }
   const auto& rows=[strong sidebarRows];
   for(size_t row=0;row<rows.size();++row) {
    if(rows[row].kind==SideRow::Kind::Tab && rows[row].tab==identifier) {
     [strong.tabList scrollRowToVisible:(NSInteger)row];
     break;
    }
   }
  });
  return;
 }

 if(identifier != prevTab) {
  [[SlateExtensionsManager sharedManager] notifyTabActivated:identifier previousTabId:prevTab];
  [self rebuildExtensionButtons];
 }
 if(previous!=identifier) {
  [self.zoomIndicator dismiss];
  [SlateSiteCardPanel hide];
  [self updatePipButtonState];
  if(self.findBar && self.findBar.isVisible) {
   [self.findBar syncWithWebView:[self currentWebView]];
  }
 }
 const auto* incoming=model.find(identifier);
 [self updateZoomMenu];
 if(incoming && incoming->url.rfind("slate://chat", 0) == 0) {
  if(!self.splitInstalling) [self presentWorkspacePages];
  [self ensureChatPanel];
  [self.chatPanel updateActiveTabId:identifier
                              title:incoming->title.empty() ? @"Slate AI" : Text(incoming->title)
                                url:@"slate://chat"
                            favicon:nil
                          incognito:incoming->incognito];
  [self applyTabLayout:NO];
  [self scheduleRefresh]; [self scheduleSave];
  return;
 }
 if(incoming && incoming->url=="about:blank") {
  if(self.chatPanel && self.chatPanel.fullPageMode) [self applyTabLayout:NO];
  if(!self.splitInstalling) [self presentWorkspacePages];
  if(previous != identifier && (getenv("SLATE_PERF_TRACE") || getenv("SLATE_BENCH_CLEAN"))) {
   fprintf(stderr, "SLATE_PERF tab_switch_ms=%.2f\n", (CACurrentMediaTime() - switchStart) * 1000.0);
  }
  [self scheduleRefresh]; [self scheduleSave];
  return;
 }
 if(self.chatPanel && self.chatPanel.fullPageMode) [self applyTabLayout:NO];
 [self ensureRuntimeForTab:identifier];
 if(!self.splitInstalling) [self presentWorkspacePages];
 [self scheduleRefresh]; [self scheduleSave];
 if(auto it=runtimes.find(identifier);it!=runtimes.end() && it->second.engine) {
  if(const auto* tab=model.find(identifier)) it->second.engine->set_zoom(ZoomLevelForPercent(tab->zoom_percent));
  it->second.engine->focus();
  it->second.engine->host_geometry_changed();
 }
 const auto rows=[self sidebarRows];
 for(size_t row=0;row<rows.size();++row) if(rows[row].kind==SideRow::Kind::Tab && rows[row].tab==identifier)
  [self.tabList scrollRowToVisible:row];
}
- (BOOL)ensureRuntimeForTab:(TabId)identifier {
 if(runtimes.contains(identifier)) return YES;
 {
  [self.window.contentView layoutSubtreeIfNeeded];
  RuntimeTab runtime;
  runtime.host=[[NSView alloc] initWithFrame:WebFillRect(self.content)];
  runtime.host.translatesAutoresizingMaskIntoConstraints=YES;
  runtime.host.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
  runtime.host.clipsToBounds=YES;
  runtime.host.autoresizesSubviews=YES;
  runtime.host.wantsLayer=YES;
  const BOOL systemDark=[[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua,NSAppearanceNameAqua]] isEqualToString:NSAppearanceNameDarkAqua];
  const BOOL isDark=(self.themeMode==1) ? NO : ((self.themeMode==2) ? YES : systemDark);
  runtime.host.layer.backgroundColor=(isDark ? ColorSRGB(0.11,0.11,0.12) : ColorSRGB(0.97,0.96,0.95)).CGColor;
  const BOOL visibleNow = (identifier == model.selected()) || workspace.visible_for(identifier);
  runtime.host.hidden = !visibleNow;
  FreezeWebLayer(runtime.host);
  [self.content addSubview:runtime.host positioned:NSWindowBelow relativeTo:self.homeView];
  runtimes.emplace(identifier,std::move(runtime));
  __weak SlateDelegate* weakSelf=self;
  slate::EngineEvents events;
  events.protection_changed=[weakSelf,identifier](slate::ProtectionSignals signals) {
   SlateDelegate* s = weakSelf;
   if(!s) return;
   const auto* previous=model.find(identifier);
   const auto now=std::chrono::steady_clock::now();
   const auto before=previous ? previous->protection_reason(now) : std::string();
   model.observe(identifier,signals);
   const auto* current=model.find(identifier);
   if(current && before!=current->protection_reason(now))
    fprintf(stderr,"SLATE_PROTECTION tab=%llu reason=%s\n",static_cast<unsigned long long>(identifier),current->protection_reason(now).c_str());
   if([s.pendingSleepChecks containsObject:@(identifier)]) {
    [s completePendingSleepCheckForTab:identifier];
   }
   [s scheduleRefresh];
  };
  const bool isPopupTab=self.pendingPopupTab==identifier && self.pendingPopupConfiguration!=nil;
  events.address_changed=[weakSelf,identifier,isPopupTab](std::string url) {
   if(isPopupTab && url=="about:blank") url="about:blank#popup";
   if(url.starts_with("https://") || url.starts_with("http://") || url=="about:blank" || url=="about:blank#popup")
    model.update(identifier,std::move(url),{});
   [weakSelf scheduleRefresh]; [weakSelf scheduleSave];
  };
  events.title_changed=[weakSelf,identifier](std::string title) {
   model.update(identifier,{},std::move(title)); [weakSelf scheduleRefresh]; [weakSelf scheduleSave];
  };
  events.favicon_changed=[weakSelf,identifier](std::string png) {
   if(png.empty()) return;
   NSData* pngData=[NSData dataWithBytes:png.data() length:png.size()];
   NSImage* image=[[NSImage alloc] initWithData:pngData];
   if(!image) return;
   weakSelf.tabIcons[@(identifier)]=image;
   const auto* t=model.find(identifier);
   if(t && !t->incognito) {
    NSString* host=[NSURL URLWithString:Text(t->url)].host.lowercaseString;
    if(host.length) {
     if(!weakSelf.hostIcons) weakSelf.hostIcons=[NSMutableDictionary dictionary];
     weakSelf.hostIcons[host]=image;
     SaveHostFavicon(host, pngData);
    }
   }
   [weakSelf scheduleRefresh];
  };
  events.theme_color_changed=[weakSelf,identifier](std::string hex) {
   auto it=runtimes.find(identifier);
   if(it==runtimes.end()) return;
   if(it->second.theme_hex==hex) return;
   it->second.theme_hex=std::move(hex);
   if(identifier==model.selected()) [weakSelf applyPlateChrome];
  };
  events.resource_blocked=[weakSelf](std::string rule,std::string url) {
   fprintf(stderr,"SLATE_SHIELDS_BLOCK rule=%s url=%s\n",rule.c_str(),url.c_str());
   [weakSelf updateShieldsChrome];
  };
  events.navigation_changed=[weakSelf,identifier](bool back,bool forward) {
   if(auto it=runtimes.find(identifier);it!=runtimes.end()) { it->second.back=back; it->second.forward=forward; }
   if(identifier==model.selected()) [weakSelf updateNavChrome];
  };
  events.media_ui_changed=[weakSelf,identifier](bool audible, bool video, bool has_video, bool user_started, std::string primary_frame) {
   auto it=runtimes.find(identifier);
   if(it==runtimes.end()) return;
   const bool changed=it->second.audible!=audible || it->second.video_playing!=video || it->second.has_video!=has_video;
   it->second.audible=audible;
   it->second.video_playing=video;
   it->second.has_video=has_video;
   if((user_started && !it->second.user_started_media) || (!primary_frame.empty() && primary_frame != it->second.primary_media_frame)) {
    it->second.suppress_auto_pip=false;
   }
   it->second.user_started_media=user_started;
   it->second.primary_media_frame=std::move(primary_frame);
   if(changed) { [weakSelf scheduleRefresh]; if(identifier==model.selected()) [weakSelf updatePipButtonState]; }
  };
  events.media_quality_changed=[weakSelf,identifier](int w, int h, std::string quality, bool hdr) {
   dispatch_async(dispatch_get_main_queue(), ^{
    auto it=runtimes.find(identifier);
    if(it==runtimes.end()) return;
    it->second.video_width=w;
    it->second.video_height=h;
    it->second.video_quality=quality;
    it->second.is_hdr=hdr;
    if(identifier==model.selected()) [weakSelf updatePipButtonState];
   });
  };
  // pip_changed reflects WebKit's actual native presentation state, including
  // PiP entered through the site player or Slate's toolbar button.
  events.pip_changed=[weakSelf,identifier](bool active) {
   dispatch_block_t apply = ^{
    auto it=runtimes.find(identifier);
    if(it==runtimes.end()) return;
    if(it->second.pip_active==active) { [weakSelf presentWorkspacePages]; return; }
    if(!active) {
     BOOL wasReturning = it->second.pip_returning;
     if(!wasReturning) it->second.suppress_auto_pip=true;
     it->second.auto_pip_origin=0;
     it->second.pip_returning=false;
     // A native PiP close and Return-to-Tab both send this event. Do not pull
     // Slate over another app on a simple close; WebKit owns that window.
    }
    it->second.pip_active=active;
    model.set_pip_active(identifier,active);
    // A rapid return can happen before WebKit finishes entering PiP. In that
    // case immediately put the video inline once the presentation appears.
    if(active && ((it->second.auto_pip_origin == 1 && identifier == model.selected()) ||
                  (it->second.auto_pip_origin == 2 && [NSApp isActive] && !weakSelf.window.isMiniaturized))) {
     it->second.pip_returning=true;
     [weakSelf exitNativePiPForTab:identifier];
    }
    [weakSelf presentWorkspacePages];
    [weakSelf scheduleRefresh];
    if(identifier==model.selected()) [weakSelf updatePipButtonState];
   };
   if([NSThread isMainThread]) apply();
   else dispatch_async(dispatch_get_main_queue(), apply);
  };
  events.history_page_message=[weakSelf,identifier](std::string op, std::string payloadJson) {
   NSString* opStr = Text(op);
   NSString* jsonStr = Text(payloadJson);
   dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf handleHistoryPageMessage:opStr payload:jsonStr forTab:identifier];
   });
  };
  events.loading_changed=[weakSelf,identifier](bool loading, double progress) {
   auto it=runtimes.find(identifier);
   if(it==runtimes.end()) return;
   const bool started=loading && !it->second.loading;
   const bool finished=it->second.loading && !loading;
   it->second.loading=loading;
   it->second.progress=progress;
   if(identifier==model.selected()) [weakSelf updateLoadChrome];
   if(started) {
    it->second.video_width=0;
    it->second.video_height=0;
    it->second.video_quality="";
    it->second.is_hdr=false;
   }
   if(finished && (identifier==model.selected() || [weakSelf detachedTabForWindow:NSApp.keyWindow].tabId==identifier)) {
    if(weakSelf.findBar.isVisible) [weakSelf.findBar performSearchWithQuery:weakSelf.findBar.searchField.stringValue];
    const auto* tab=model.find(identifier);
    for(NSView* view in it->second.host.subviews) if([view isKindOfClass:WKWebView.class]) {
     WKWebView* web=(WKWebView*)view;
     [SlateOmniboxServices record:web.URL.absoluteString ?: @"" title:web.title ?: @"" profile:weakSelf.spacesManager.currentSpaceId ?: @"default" privateTab:!tab || tab->incognito];
     [[SlateSearchServices shared] visited:web profile:weakSelf.spacesManager.currentSpaceId ?: @"default" privateTab:!tab || tab->incognito];
    }
   }
   if(started || finished) {
    if(identifier==model.selected()) [weakSelf updateNavChrome];
    [weakSelf scheduleRefresh];
   }
  };
  events.close_ready=[weakSelf,identifier]() {
   dispatch_async(dispatch_get_main_queue(), ^{
    @autoreleasepool {
     auto it=runtimes.find(identifier);
     if(it==runtimes.end()) return;
     for(NSView* view in [it->second.host.subviews copy]) [view removeFromSuperview];
     [it->second.host removeFromSuperview]; it->second.host=nil;
     [weakSelf refresh];
    }
   });
  };
  events.closed=[weakSelf,identifier]() {
   dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf finishClose:identifier]; });
  };
  events.close_cancelled=[weakSelf,identifier]() {
   model.cancel_close(identifier); weakSelf.quitting=NO;
   SlateDetachedTabWindow* window=weakSelf.detachedTabs[@(identifier)];
   if(window) { window.closingWindow=NO; [window selectTab:identifier]; }
   [weakSelf refresh];
  };
  events.create_popup_tab=[weakSelf,identifier](void* configuration,std::string url,bool background) -> void* {
   const auto* source=model.find(identifier);
   WKWebView* popup=[weakSelf openPopupTabWithConfiguration:(__bridge WKWebViewConfiguration*)configuration
                                                     url:Text(url) incognito:(source && source->incognito)
                                               sourceTab:identifier background:background];
   return (__bridge void*)popup;
  };
  events.open_link_in_tab=[weakSelf,identifier](std::string url,bool background) {
   dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf openLinkFromTab:identifier url:Text(url) background:background];
   });
  };
  events.popup_close_requested=[weakSelf,identifier]() {
   // Defer destruction until WebKit's delegate callback has returned.
   dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf performClose:identifier reason:slate::CloseReason::Remove]; });
  };
  events.confirm_leave=[weakSelf,identifier](std::function<void(bool)> completion) {
   NSAlert* alert=[[NSAlert alloc] init]; alert.messageText=@"Leave this page?";
   const auto* tab=model.find(identifier);
   alert.informativeText=[NSString stringWithFormat:@"%@ reports unsaved changes. Leaving may discard them.",tab ? Text(tab->title) : @"This tab"];
   [alert addButtonWithTitle:@"Stay"]; [alert addButtonWithTitle:@"Leave"];
   NSWindow* window=weakSelf.detachedTabs[@(identifier)].window ?: weakSelf.window;
   [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
    completion(response==NSAlertSecondButtonReturn);
   }];
  };
  events.credential_autofill_query=[weakSelf](std::string origin) -> std::vector<std::pair<std::string, std::string>> {
   std::vector<std::pair<std::string, std::string>> out;
   if(credentials) {
    for(const auto& c : credentials->find_for_origin(origin)) {
     out.emplace_back(c.username, c.password);
    }
   }
   return out;
  };
  events.credential_accounts_query=[]() -> std::optional<std::vector<slate::CredentialAccount>> {
   if(!credentials && slate::credentials_may_exist(PasswordsPath().UTF8String)) return std::nullopt;
   std::vector<slate::CredentialAccount> accounts;
   if(credentials) for(const auto& c:credentials->items()) accounts.push_back({c.id,c.username,c.origin});
   return accounts;
  };
  events.credential_unlock_requested=[weakSelf]() -> bool { return [weakSelf loadCredentialsWhenRequested]; };
  events.credential_selected_query=[](std::string id,std::string origin) -> std::optional<std::pair<std::string,std::string>> {
   if(!credentials || !SlatePasswordServices.autofillEnabled) return std::nullopt;
   auto found=credentials->find_by_id(id);
   if(!found) return std::nullopt;
   NSString* savedStr=@(found->origin.c_str());
   if(![savedStr containsString:@"://"]) savedStr=[@"https://" stringByAppendingString:savedStr];
   NSString* reqStr=@(origin.c_str());
   if(![reqStr containsString:@"://"]) reqStr=[@"https://" stringByAppendingString:reqStr];
   NSString* savedHost=[NSURL URLWithString:savedStr].host.lowercaseString ?: @"";
   NSString* reqHost=[NSURL URLWithString:reqStr].host.lowercaseString ?: @"";
   if(!savedHost.length || !reqHost.length) return std::nullopt;
   auto sameRegistrable = [](NSString* a, NSString* b) -> BOOL {
    if([a isEqualToString:b]) return YES;
    NSArray* pa=[a componentsSeparatedByString:@"."];
    NSArray* pb=[b componentsSeparatedByString:@"."];
    if(pa.count>=2 && pb.count>=2) {
     NSString* ra=[NSString stringWithFormat:@"%@.%@", pa[pa.count-2], pa[pa.count-1]];
     NSString* rb=[NSString stringWithFormat:@"%@.%@", pb[pb.count-2], pb[pb.count-1]];
     return [ra isEqualToString:rb];
    }
    return NO;
   };
   if(sameRegistrable(savedHost, reqHost)) return std::make_pair(found->username, found->password);
   return std::nullopt;
  };
  events.credential_save_requested=[weakSelf](std::string origin, std::string username, std::string password) {
   dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf promptSaveCredentialOrigin:[NSString stringWithUTF8String:origin.c_str()]
                                username:[NSString stringWithUTF8String:username.c_str()]
                                password:[NSString stringWithUTF8String:password.c_str()]];
   });
  };
  events.sign_in_found=[weakSelf,identifier]() {
   dispatch_async(dispatch_get_main_queue(), ^{
    auto it=runtimes.find(identifier);
    if(it!=runtimes.end()) {
     it->second.has_sign_in=true;
     if(identifier==model.selected()) [weakSelf updateAutofillButtonState];
    }
   });
  };
  events.sign_in_submitted=[weakSelf,identifier](std::string origin, std::string user, std::string pass) {
   dispatch_async(dispatch_get_main_queue(), ^{
    auto it=runtimes.find(identifier);
    if(it!=runtimes.end()) {
     it->second.pending_sign_in_origin=origin;
     it->second.pending_sign_in_user=user;
     it->second.pending_sign_in_password=pass;
    }
   });
  };
  events.sign_in_settled=[weakSelf,identifier](bool navigated) {
   (void)navigated;
   dispatch_async(dispatch_get_main_queue(), ^{
    auto it=runtimes.find(identifier);
    if(it!=runtimes.end() && !it->second.pending_sign_in_origin.empty() && !it->second.pending_sign_in_password.empty()) {
     NSString* origin=Text(it->second.pending_sign_in_origin);
     NSString* user=Text(it->second.pending_sign_in_user);
     NSString* pass=Text(it->second.pending_sign_in_password);
     it->second.pending_sign_in_origin.clear();
     it->second.pending_sign_in_user.clear();
     it->second.pending_sign_in_password.clear();
     [weakSelf promptSaveCredentialOrigin:origin username:user password:pass];
    }
   });
  };
  events.focus_changed=[weakSelf,identifier](bool typing, double x, double y, double w, double h, bool has_rect) {
   dispatch_async(dispatch_get_main_queue(), ^{
    auto it=runtimes.find(identifier);
    if(it!=runtimes.end()) {
     it->second.typing=typing;
     it->second.focus_rect=has_rect ? CGRectMake(x, y, w, h) : CGRectNull;
    }
   });
  };
  events.fullscreen_changed=[weakSelf,identifier](bool on) {
   dispatch_async(dispatch_get_main_queue(), ^{
    SlateDelegate* s = weakSelf;
    auto it=runtimes.find(identifier);
    if(it!=runtimes.end()) {
     it->second.immersed=on;
     if(on) {
      if(it->second.host && it->second.host.hidden) it->second.host.hidden = NO;
      if(it->second.engine) {
       it->second.engine->set_occluded(NO);
       it->second.engine->set_media_suspended(NO);
       it->second.engine->set_app_active(true);
      }
     } else if(s) {
      [s syncBrowserOcclusion];
     }
    }
   });
  };
  events.peek_link_requested=[weakSelf,identifier](std::string peekUrl, double sx, double sy) {
   dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf openPeekForURL:Text(peekUrl) atScreenPoint:NSMakePoint(sx, sy) sourceTab:identifier];
   });
  };
  events.split_link_requested=[weakSelf,identifier](std::string splitUrl) {
   dispatch_async(dispatch_get_main_queue(), ^{
    [weakSelf openSplitForURL:Text(splitUrl) sourceTab:identifier];
   });
  };
  events.should_peek_external_link=[weakSelf,identifier](std::string targetUrl, std::string sourceUrl) -> bool {
   SlateDelegate* s = weakSelf;
   if(!s) return false;
   NSNumber* pref = [NSUserDefaults.standardUserDefaults objectForKey:@"SlatePeekPinnedExternalLinksEnabled"];
   if(pref && !pref.boolValue) return false;
   const auto* t = model.find(identifier);
   if(!t || !t->pinned) return false;
   NSString* srcHost = [NSURL URLWithString:Text(sourceUrl)].host.lowercaseString ?: @"";
   NSString* dstHost = [NSURL URLWithString:Text(targetUrl)].host.lowercaseString ?: @"";
   if(!srcHost.length || !dstHost.length) return false;
   auto stripWww = [](NSString* h) -> NSString* {
    return [h hasPrefix:@"www."] ? [h substringFromIndex:4] : h;
   };
   return ![stripWww(srcHost) isEqualToString:stripWww(dstHost)];
  };
  const auto* current_tab=model.find(identifier);
  const auto url=current_tab ? current_tab->url : "about:blank";
  const bool incog=current_tab ? current_tab->incognito : false;
  SlateSpace* curSpace=[self.spacesManager currentSpace];
  WKWebsiteDataStore* store=[self.spacesManager dataStoreForSpace:curSpace];
  WKWebViewConfiguration* popupConfiguration=self.pendingPopupTab==identifier ? self.pendingPopupConfiguration : nil;
  std::unique_ptr<slate::BrowserEngine> engine;
  if(self.pendingAdoptedTab == identifier && self.pendingAdoptedWebView) {
   WKWebView* adopted = self.pendingAdoptedWebView;
   self.pendingAdoptedWebView = nil;
   self.pendingAdoptedTab = 0;
   engine = slate::adopt_webkit_engine((__bridge void*)runtimes.at(identifier).host, (__bridge void*)adopted, std::move(events), shields.get(), incog);
  } else {
   engine = slate::make_webkit_engine((__bridge void*)runtimes.at(identifier).host, std::move(events), url, shields.get(), incog, (__bridge void*)store, (__bridge void*)popupConfiguration);
  }
  if(engine) {
   runtimes.at(identifier).engine=std::move(engine);
   model.opened(identifier);
   if([self.mutedTabIds containsObject:@(identifier)]) {
    runtimes.at(identifier).engine->set_muted(true);
   }
  }
  else { [runtimes.at(identifier).host removeFromSuperview]; runtimes.erase(identifier); NSBeep(); }
 }
 return runtimes.contains(identifier);
}
- (void)newTab:(id)sender {
 if(self.quitting) return;
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [window newTab:sender]; return; }
 fprintf(stderr,"SLATE_NEW_TAB sender=%s\n", sender ? NSStringFromClass([sender class]).UTF8String : "nil");
 try {
  [self rememberSwitcherTab:model.selected()];
  const auto identifier=model.add("about:blank");
  self.bubbleTabId=identifier;
  [self activateTab:identifier];
  [self focusAddress:nil];
 }
 catch(const std::exception&) { NSBeep(); }
}
- (void)newIncognitoTab:(id)sender {
 if(self.quitting) return;
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [self addTabInWindow:window url:"about:blank" incognito:YES]; [window focusAddress]; return; }
 try {
  [self rememberSwitcherTab:model.selected()];
  const auto identifier=model.add("about:blank", true);
  self.bubbleTabId=identifier;
  [self activateTab:identifier];
  [self focusAddress:nil];
 }
 catch(const std::exception&) { NSBeep(); }
}
- (WKWebView*)openPopupTabWithConfiguration:(WKWebViewConfiguration*)configuration url:(NSString*)url incognito:(BOOL)incognito sourceTab:(TabId)sourceTab background:(BOOL)background {
 if(self.quitting || !configuration) return nil;
 try {
  const std::string initial=(!url.length || [url isEqualToString:@"about:blank"]) ? "about:blank#popup" : url.UTF8String;
  SlateDetachedTabWindow* destination=self.detachedTabs[@(sourceTab)];
  const TabId mainSelection=model.selected();
  if(!destination && !background) [self rememberSwitcherTab:mainSelection];
  const TabId identifier=model.add_adjacent(initial, sourceTab, incognito, (!background && !destination));
  if(destination) {
   if(mainSelection && model.find(mainSelection)) model.select(mainSelection);
   self.detachedTabs[@(identifier)]=destination;
   NSUInteger insertAt=destination.tabIds.count;
   const NSUInteger srcIdx=[destination.tabIds indexOfObject:@(sourceTab)];
   if(srcIdx!=NSNotFound) {
    insertAt=srcIdx+1;
    while(insertAt<destination.tabIds.count) {
     const TabId tid=destination.tabIds[insertAt].unsignedLongLongValue;
     const auto* t=model.find(tid);
     if(!t || t->opener_id!=sourceTab) break;
     ++insertAt;
    }
   }
   [destination.tabIds insertObject:@(identifier) atIndex:insertAt];
  }
  self.pendingPopupTab=identifier;
  self.pendingPopupConfiguration=configuration;
  if(destination) {
   if(background) [self ensureDetachedRuntime:identifier];
   else [destination selectTab:identifier];
  } else {
   if(background) {
    [self ensureRuntimeForTab:identifier];
    [self presentWorkspacePages];
   } else {
    [self activateTab:identifier];
   }
  }
  self.pendingPopupConfiguration=nil;
  self.pendingPopupTab=0;
  [self refresh];
  [self scheduleSave];
  fprintf(stderr,"SLATE_POPUP_TAB id=%llu incognito=%d background=%d\n",static_cast<unsigned long long>(identifier),incognito ? 1 : 0,background ? 1 : 0);
  return [self webViewForTab:identifier];
 } catch(const std::exception&) {
  self.pendingPopupConfiguration=nil;
  self.pendingPopupTab=0;
  NSBeep();
  return nil;
 }
}
- (void)openLinkFromTab:(TabId)sourceTab url:(NSString*)url background:(BOOL)background {
 if(self.quitting || !url.length) return;
 NSString* scheme=[NSURL URLWithString:url].scheme.lowercaseString;
 if(![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;
 try {
  const auto* src=model.find(sourceTab);
  const bool incog=src ? src->incognito : false;
  SlateDetachedTabWindow* destination=self.detachedTabs[@(sourceTab)];
  const TabId mainSelection=model.selected();
  if(!destination && !background) [self rememberSwitcherTab:mainSelection];
  const TabId identifier=model.add_adjacent(url.UTF8String, sourceTab, incog, (!background && !destination));
  if(destination) {
   if(mainSelection && model.find(mainSelection)) model.select(mainSelection);
   self.detachedTabs[@(identifier)]=destination;
   NSUInteger insertAt=destination.tabIds.count;
   const NSUInteger srcIdx=[destination.tabIds indexOfObject:@(sourceTab)];
   if(srcIdx!=NSNotFound) {
    insertAt=srcIdx+1;
    while(insertAt<destination.tabIds.count) {
     const TabId tid=destination.tabIds[insertAt].unsignedLongLongValue;
     const auto* t=model.find(tid);
     if(!t || t->opener_id!=sourceTab) break;
     ++insertAt;
    }
   }
   [destination.tabIds insertObject:@(identifier) atIndex:insertAt];
   if(background) {
    // Lazy background tab: keep unloaded (0 MB WebKit RAM) until the user switches to it.
    NSString* host=[NSURL URLWithString:url].host.lowercaseString ?: @"";
    if([host hasPrefix:@"www."]) host=[host substringFromIndex:4];
    model.update(identifier, {}, host.length ? std::string(host.UTF8String) : std::string());
    [destination refresh];
   } else {
    [destination selectTab:identifier];
   }
  } else {
   if(background) {
    // Lazy background tab: keep unloaded (0 MB WebKit RAM) until the user switches to it.
    NSString* host=[NSURL URLWithString:url].host.lowercaseString ?: @"";
    if([host hasPrefix:@"www."]) host=[host substringFromIndex:4];
    model.update(identifier, {}, host.length ? std::string(host.UTF8String) : std::string());
   } else {
    [self activateTab:identifier];
   }
  }
  [self refresh];
  [self scheduleSave];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)openSlateAIChatTabWithPrompt:(NSString*)rawPrompt {
 NSString* prompt = [rawPrompt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
 NSString* lower = prompt.lowercaseString;
 if([lower hasPrefix:@"slate://chat"]) {
  NSURLComponents* comps = [NSURLComponents componentsWithString:prompt];
  NSString* q = @"";
  for(NSURLQueryItem* qi in comps.queryItems) {
   if([qi.name isEqualToString:@"q"] && qi.value.length) { q = qi.value; break; }
  }
  prompt = [q stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
 } else if([lower hasPrefix:@"@ai "]) {
  prompt = [[prompt substringFromIndex:4] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 } else if([lower hasPrefix:@"? "]) {
  prompt = [[prompt substringFromIndex:2] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 }
 NSString* title = prompt.length ? (prompt.length > 42 ? [[prompt substringToIndex:42] stringByAppendingString:@"…"] : prompt) : @"Slate AI";
 const auto cur = model.selected();
 const auto* curTab = model.find(cur);
 TabId tid = cur;
 if(curTab && curTab->url == "about:blank") {
  model.update(cur, "slate://chat", title.UTF8String);
 } else {
  [self rememberSwitcherTab:cur];
  tid = model.add("slate://chat", NO);
  model.update(tid, "slate://chat", title.UTF8String);
 }
 [self activateTab:tid];
 [self ensureChatPanel];
 [self.chatPanel setPanelOpen:YES];
 [self.chatPanel updateActiveTabId:tid title:title url:@"slate://chat" favicon:nil incognito:NO];
 [self applyTabLayout:NO];
 [self refresh];
 [self scheduleSave];
 [self.chatPanel submitPrompt:prompt];
}
- (void)openUrl:(NSString*)url incognito:(BOOL)incognito {
 if(self.quitting || !url.length) return;
 if([url.lowercaseString hasPrefix:@"slate://chat"]) {
  [self openSlateAIChatTabWithPrompt:url];
  return;
 }
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [self addTabInWindow:window url:std::string(url.UTF8String) incognito:incognito]; return; }
 try {
  [self rememberSwitcherTab:model.selected()];
  const auto identifier=model.add(url.UTF8String, incognito);
  [self activateTab:identifier];
 }
 catch(const std::exception&) { NSBeep(); }
}
- (void)openUrl:(NSString*)url {
 [self openUrl:url incognito:NO];
}
- (void)dismissPeekIfActive {
 if(self.peekStage && self.peekStage.isActive) {
  [self.peekStage dismissAnimated:NO];
 }
}
- (void)ensurePeekStage {
 if(self.peekStage || !self.stage) return;
 SlatePeekStage* stage = [[SlatePeekStage alloc] initWithFrame:self.stage.bounds];
 stage.translatesAutoresizingMaskIntoConstraints = YES;
 stage.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
 stage.plateCornerRadius = kPlateRadius;
 [self.stage addSubview:stage positioned:NSWindowAbove relativeTo:nil];
 __weak SlateDelegate* weakSelf = self;
 stage.onClosed = ^{
  SlateDelegate* s = weakSelf;
  if(!s || s.quitting) return;
  const TabId active = model.selected();
  if(auto it = runtimes.find(active); it != runtimes.end() && it->second.engine) {
   it->second.engine->focus();
  }
 };
 stage.onPromoteToTab = ^(WKWebView* webView, NSString* url, NSString* title, BOOL openInSplit) {
  SlateDelegate* s = weakSelf;
  if(!s || s.quitting || !webView) return;
  const TabId sourceTab = s.peekStage.sourceTabId;
  const BOOL incog = s.peekStage.sourceIncognito;
  try {
   [s rememberSwitcherTab:model.selected()];
   const TabId newId = model.add_adjacent(url.UTF8String ?: "about:blank", sourceTab, incog, true);
   if(title.length) model.update(newId, {}, title.UTF8String);
   s.pendingAdoptedTab = newId;
   s.pendingAdoptedWebView = webView;
   if(openInSplit && sourceTab && model.find(sourceTab) && !model.closing(sourceTab)) {
    BOOL splitOk = NO;
    if(workspace.member(sourceTab) && !workspace.is_full()) {
     splitOk = [s addTabToActiveSplit:newId neighbour:sourceTab before:NO];
    } else if(!workspace.member(sourceTab)) {
     splitOk = [s openSplitWithTab:newId side:slate::SplitSide::Right base:sourceTab];
    }
    if(!splitOk) [s activateTab:newId];
   } else {
    [s activateTab:newId];
   }
   s.pendingAdoptedTab = 0;
   s.pendingAdoptedWebView = nil;
   [s refresh];
   [s scheduleSave];
  } catch(const std::exception&) {
   s.pendingAdoptedTab = 0;
   s.pendingAdoptedWebView = nil;
   NSBeep();
  }
 };
 stage.onOpenNewTab = ^(NSString* url, BOOL incog) {
  SlateDelegate* s = weakSelf;
  if(!s) return;
  const TabId sourceTab = s.peekStage.sourceTabId;
  if(sourceTab && model.find(sourceTab)) [s openLinkFromTab:sourceTab url:url background:NO];
  else [s openUrl:url incognito:incog];
 };
 self.peekStage = stage;
}
- (void)openSplitForURL:(NSString*)url sourceTab:(TabId)sourceTab {
 if(self.quitting || !url.length) return;
 try {
  const auto* src = model.find(sourceTab);
  const BOOL incog = src ? src->incognito : NO;
  const TabId newId = model.add_adjacent(url.UTF8String ?: "about:blank", sourceTab, incog, true);
  BOOL splitOk = NO;
  if(src && !model.closing(sourceTab)) {
   if(workspace.member(sourceTab) && !workspace.is_full()) {
    splitOk = [self addTabToActiveSplit:newId neighbour:sourceTab before:NO];
   } else if(!workspace.member(sourceTab)) {
    splitOk = [self openSplitWithTab:newId side:slate::SplitSide::Right base:sourceTab];
   }
  }
  if(!splitOk) [self activateTab:newId];
  [self refresh];
  [self scheduleSave];
 } catch(const std::exception&) { NSBeep(); }
}
- (void)openPeekForURL:(NSString*)url atScreenPoint:(NSPoint)screenPt sourceTab:(TabId)sourceTab {
 if(self.quitting || !url.length || !self.stage || !self.content) return;
 NSURL* parsed = [NSURL URLWithString:url];
 NSString* scheme = parsed.scheme.lowercaseString;
 if(![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return;

 [self ensurePeekStage];
 if(!self.peekStage) return;

 // Ensure Peek sits at the very top of self.stage above content, toolbar, bookmarks bar, and find bar.
 [self.stage layoutSubtreeIfNeeded];
 self.peekStage.frame = self.stage.bounds;
 [self.stage addSubview:self.peekStage positioned:NSWindowAbove relativeTo:nil];

 // Compute exact page top offset inside self.stage (toolbar + optional bookmarks bar).
 const NSRect contentInStage = [self.stage convertRect:self.content.bounds fromView:self.content];
 const CGFloat stageH = NSHeight(self.stage.bounds);
 const CGFloat topOffset = self.stage.isFlipped
  ? NSMinY(contentInStage)
  : MAX(0.0, stageH - NSMaxY(contentInStage));
 self.peekStage.contentTopOffset = topOffset;

 const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
 self.peekStage.plateCornerRadius = isFs ? 8.0 : kPlateRadius;
 self.peekStage.chromeAccentColor = [SlateSpacesManager swatchColorForAccentId:[self effectiveAccentId] hex:[self effectiveAccentHex]];

 // Convert click screen point into peekStage's flipped coordinates.
 const NSPoint winPt = [self.window convertPointFromScreen:screenPt];
 const NSPoint stagePt = [self.peekStage convertPoint:winPt fromView:nil];
 const BOOL hasPoint = NSPointInRect(stagePt, self.peekStage.bounds);

 const auto* srcTab = model.find(sourceTab);
 const BOOL incog = srcTab ? srcTab->incognito : NO;
 SlateSpace* curSpace = [self.spacesManager currentSpace];
 WKWebsiteDataStore* store = [self.spacesManager dataStoreForSpace:curSpace];
 void* rawWeb = slate::create_peek_webview((__bridge void*)store, incog, shields.get(), url.UTF8String ?: "");
 WKWebView* peekWeb = (__bridge_transfer WKWebView*)rawWeb;
 if(!peekWeb) return;

 const BOOL splitFull = workspace.is_full();
 [self.peekStage presentWebView:peekWeb
                            url:url
                  atStagePoint:stagePt
                hasSourcePoint:hasPoint
                   sourceTabId:sourceTab
                     incognito:incog
                      splitFull:splitFull];
}
- (void)extractContextFromTabId:(TabId)tabId
                     completion:(void(^)(SlateChatPageContext* ctx))completion {
 if(!completion) return;
 const auto* tab = model.find(tabId);
 WKWebView* web = [self webViewForTab:tabId];
 NSString* liveTitle = web.title.length ? web.title : (tab && !tab->title.empty() ? Text(tab->title) : @"");
 NSString* liveUrl = web.URL.absoluteString.length ? web.URL.absoluteString : (tab && !tab->url.empty() ? Text(tab->url) : @"");
 const BOOL incognito = tab ? tab->incognito : NO;
 if(!web || !liveUrl.length || [liveUrl isEqualToString:@"about:blank"]) {
  completion(SlateChatBuildSanitizedContext(tabId, nil, liveTitle, liveUrl, incognito));
  return;
 }
 NSString* extractJs = SlateChatPageExtractionJS();
 auto deliver = ^(id result) {
  NSDictionary* dict = [result isKindOfClass:NSDictionary.class] ? (NSDictionary*)result : nil;
  completion(SlateChatBuildSanitizedContext(tabId, dict, liveTitle, liveUrl, incognito));
 };
 if(@available(macOS 11.0, *)) {
  [web callAsyncJavaScript:extractJs arguments:nil inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:^(id result, NSError* error) {
   if(!error && [result isKindOfClass:NSDictionary.class]) {
    deliver(result);
    return;
   }
   // Resilient sync fallback so page context never silently drops if async JS errors on a restricted page
   NSString* fallbackJs = @"({ title: document.title || '', url: location.href || '', selection: (window.getSelection ? window.getSelection().toString() : ''), bodyMarkdown: (document.body ? (document.body.innerText || '').slice(0, 20000) : ''), viewportExcerpt: '', transcript: '', hasSensitiveFields: false })";
   [web evaluateJavaScript:fallbackJs inFrame:nil inContentWorld:[WKContentWorld defaultClientWorld] completionHandler:^(id fbRes, NSError* fbErr) {
    (void)fbErr;
    deliver(fbRes);
   }];
  }];
 } else {
  [web evaluateJavaScript:extractJs completionHandler:^(id result, NSError* error) {
   (void)error;
   deliver(result);
  }];
 }
}
- (void)askChatGPTFromPage:(NSNotification*)note {
 (void)note;
 if(self.quitting) return;
 [self ensureChatPanel];
 if(!self.chatPanel) return;
 const BOOL wasOpen = self.chatPanelOpen;
 if(!wasOpen) {
  [self toggleChatPanel:nil];
 }
 const double delay = wasOpen ? 0.05 : 0.35;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
  if(self.chatPanelOpen && self.chatPanel) {
   [self.chatPanel attachActiveSelectionOrPage];
  }
 });
}
- (void)ensureChatPanel {
 if(self.chatPanel || !self.window || !self.window.contentView || !self.chromePlate) return;
 NSView* root = self.window.contentView;
 const CGFloat initialW = MIN(MAX(self.chatPanelWidth > 0 ? self.chatPanelWidth : 400.0, 320.0), 620.0);
 SlateChatPanel* panel = [[SlateChatPanel alloc] initWithFrame:NSMakeRect(0, 0, initialW, NSHeight(self.chromePlate.bounds))];
 panel.translatesAutoresizingMaskIntoConstraints = NO;
 panel.barColor = self.barColor;
 panel.spaceSurfaceColor = self.window.backgroundColor;
 panel.chromeAccentColor = [SlateSpacesManager swatchColorForAccentId:[self effectiveAccentId] hex:[self effectiveAccentHex]];
 const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
 panel.plateCornerRadius = isFs ? 8.0 : kPlateRadius;
 [root addSubview:panel positioned:NSWindowAbove relativeTo:self.chromePlate];

 const CGFloat initialInset = isFs ? 5.0 : kPlateInset;
 self.chatPanelWidthConstraint = [panel.widthAnchor constraintEqualToConstant:initialW];
 self.chatPanelFullLeadingConstraint = [panel.leadingAnchor constraintEqualToAnchor:self.chromePlate.leadingAnchor];
 self.chatPanelFullLeadingConstraint.active = NO;
 self.chatPanelTrailingConstraint = [panel.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:(initialW + initialInset + 12.0)];
 panel.alphaValue = 0.0;
 [NSLayoutConstraint activateConstraints:@[
  self.chatPanelWidthConstraint,
  self.chatPanelTrailingConstraint,
  [panel.topAnchor constraintEqualToAnchor:self.chromePlate.topAnchor],
  [panel.bottomAnchor constraintEqualToAnchor:self.chromePlate.bottomAnchor]
 ]];

 __weak SlateDelegate* weakSelf = self;
 panel.dataStoreProvider = ^WKWebsiteDataStore* {
  SlateDelegate* s = weakSelf;
  if(!s) return [WKWebsiteDataStore defaultDataStore];
  SlateSpace* cur = [s.spacesManager currentSpace];
  return [s.spacesManager dataStoreForSpace:cur] ?: [WKWebsiteDataStore defaultDataStore];
 };
 panel.onWidthDragged = ^(CGFloat newWidth) {
  SlateDelegate* s = weakSelf;
  if(!s || !s.chatPanelOpen) return;
  const CGFloat maxW = MAX(320.0, floor(NSWidth(s.window.contentView.bounds) * 0.45));
  s.chatPanelWidth = MIN(MAX(newWidth, 320.0), MIN(620.0, maxW));
  [s applyTabLayout:NO];
 };
 panel.onWidthDragEnded = ^(CGFloat finalWidth) {
  SlateDelegate* s = weakSelf;
  if(!s) return;
  const CGFloat clamped = MIN(MAX(finalWidth, 320.0), 620.0);
  s.chatPanelWidth = clamped;
  [NSUserDefaults.standardUserDefaults setDouble:clamped forKey:@"SlateChatPanelWidth"];
  [s applyTabLayout:NO];
 };
 panel.onRequestClose = ^{
  SlateDelegate* s = weakSelf;
  if(s && s.chatPanelOpen) [s toggleChatPanel:nil];
 };
 panel.onOpenInNewTab = ^(NSString* url) {
  SlateDelegate* s = weakSelf;
  if(!s || !url.length) return;
  // Open in a new adjacent full tab without replacing the current Slate AI tab.
  const TabId opener = [s activeBrowserTab];
  if(opener && !s.quitting) {
   try {
    [s rememberSwitcherTab:opener];
    const auto identifier = model.add_adjacent(url.UTF8String, opener, NO);
    [s activateTab:identifier];
    return;
   } catch(const std::exception&) {}
  }
  [s openUrl:url incognito:NO];
 };
 panel.onExtractActivePage = ^(void(^completion)(SlateChatPageContext*)) {
  SlateDelegate* s = weakSelf;
  if(!s) { if(completion) completion(nil); return; }
  [s extractContextFromTabId:[s activeBrowserTab] completion:completion];
 };
 panel.onExtractTabById = ^(uint64_t tabId, void(^completion)(SlateChatPageContext*)) {
  SlateDelegate* s = weakSelf;
  if(!s) { if(completion) completion(nil); return; }
  [s extractContextFromTabId:tabId completion:completion];
 };
 panel.openTabsProvider = ^NSArray<SlateChatTabInfo*>* {
  SlateDelegate* s = weakSelf;
  if(!s) return @[];
  NSMutableArray<SlateChatTabInfo*>* list = [NSMutableArray array];
  const TabId activeId = [s activeBrowserTab];
  for(const auto& tab : model.tabs()) {
   // Never expose private/incognito, internal, local-IP, banking, auth, or vault pages in shared tab lists.
   if(tab.incognito || tab.url == "about:blank" || tab.url == "about:blank#popup") continue;
   NSString* rawUrl = Text(tab.url);
   if(!([rawUrl hasPrefix:@"http://"] || [rawUrl hasPrefix:@"https://"])) continue;
   if(SlateChatIsSensitiveURL(rawUrl, nil)) continue;
   SlateChatTabInfo* info = [[SlateChatTabInfo alloc] init];
   info.tabId = tab.id;
   info.title = !tab.title.empty() ? Text(tab.title) : SlateChatSanitizeURL(rawUrl);
   info.url = SlateChatSanitizeURL(rawUrl);
   info.selected = (tab.id == activeId);
   info.inSplit = workspace.visible_for(activeId) && workspace.contains(tab.id);
   info.loaded = model.live(tab.id);
   [list addObject:info];
  }
  return list;
 };
 panel.onCaptureActiveScreenshot = ^(void(^completion)(NSData*, NSString*, NSString*)) {
  SlateDelegate* s = weakSelf;
  if(!s) { if(completion) completion(nil, nil, nil); return; }
  const TabId activeId = [s activeBrowserTab];
  const auto* tab = model.find(activeId);
  NSString* title = tab && !tab->title.empty() ? Text(tab->title) : @"";
  NSString* url = tab && !tab->url.empty() ? Text(tab->url) : @"";
  WKWebView* web = [s webViewForTab:activeId];
  if(!web || NSWidth(web.bounds) < 10 || NSHeight(web.bounds) < 10) {
   if(completion) completion(nil, title, url);
   return;
  }
  WKSnapshotConfiguration* cfg = [[WKSnapshotConfiguration alloc] init];
  cfg.snapshotWidth = @(MIN(960, (int)NSWidth(web.bounds)));
  [web takeSnapshotWithConfiguration:cfg completionHandler:^(NSImage* image, NSError* error) {
   if(!image || error) {
    if(completion) completion(nil, title, url);
    return;
   }
   NSData* tiff = [image TIFFRepresentation];
   NSBitmapImageRep* rep = tiff ? [NSBitmapImageRep imageRepWithData:tiff] : nil;
   NSData* imgData = rep ? [rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{ NSImageCompressionFactor: @0.82 }] : nil;
   if(!imgData.length && rep) imgData = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
   if(completion) completion(imgData, title, url);
  }];
 };

 self.chatPanel = panel;
 if(const auto* curTab = model.find([self activeBrowserTab])) {
  [panel updateActiveTabId:curTab->id title:Text(curTab->title) url:Text(curTab->url) favicon:[self iconForTab:*curTab] incognito:curTab->incognito];
 }
 [self applyPlateChrome];
 [panel updateChromeAppearance];
}
- (IBAction)toggleChatPanel:(id)sender {
 (void)sender;
 if(self.quitting) return;
 [self ensureChatPanel];
 if(!self.chatPanel || !self.window || !self.window.contentView) return;

 self.chatPanelOpen = !self.chatPanelOpen;
 const BOOL opening = self.chatPanelOpen;
 self.chatPanelMenuItem.state = opening ? NSControlStateValueOn : NSControlStateValueOff;
 if(opening) {
  if(const auto* curTab = model.find([self activeBrowserTab])) {
   WKWebView* curWeb = [self webViewForTab:curTab->id];
   NSString* curTitle = curWeb.title.length ? curWeb.title : Text(curTab->title);
   NSString* curUrl = curWeb.URL.absoluteString.length ? curWeb.URL.absoluteString : Text(curTab->url);
   [self.chatPanel updateActiveTabId:curTab->id title:curTitle url:curUrl favicon:[self iconForTab:*curTab] incognito:curTab->incognito];
  }
 }
 [self applyPlateChrome];
 [self applyChromeInk];

 const BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
 const CGFloat inset = isFs ? 5.0 : kPlateInset;
 const CGFloat chatGap = 8.0;
 const CGFloat maxChatW = MAX(320.0, floor(NSWidth(self.window.contentView.bounds) * 0.45));
 const CGFloat effectiveChatW = MIN(MAX(self.chatPanelWidth > 0 ? self.chatPanelWidth : 400.0, 320.0), MIN(620.0, maxChatW));
 const CGFloat offscreenTrailing = effectiveChatW + inset + 12.0;

 self.chatPanel.plateCornerRadius = isFs ? 8.0 : kPlateRadius;
 self.chatPanelWidthConstraint.constant = effectiveChatW;
 [self.chatPanel updateChromeAppearance];

 const BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
 const NSUInteger gen = ++self.chatPanelAnimGen;

 if(reduceMotion) {
  self.chatPanelAnimating = NO;
  [self.chatPanel setPanelOpen:opening];
  self.chatPanel.alphaValue = opening ? 1.0 : 0.0;
  self.plateTrailing.constant = opening ? -(inset + effectiveChatW + chatGap) : -inset;
  self.chatPanelTrailingConstraint.constant = opening ? -inset : offscreenTrailing;
  [self.window.contentView layoutSubtreeIfNeeded];
  if(opening) {
   [self.chatPanel focusComposer];
  } else {
   const TabId active = [self activeBrowserTab];
   if(auto it = runtimes.find(active); it != runtimes.end() && it->second.engine) it->second.engine->focus();
  }
  return;
 }

 self.chatPanelAnimating = YES;
 if(opening && self.chatPanel.hidden) {
  self.chatPanelTrailingConstraint.constant = offscreenTrailing;
  self.chatPanel.alphaValue = 0.0;
  [self.chatPanel setPanelOpen:YES];
  [self.window.contentView layoutSubtreeIfNeeded];
 } else if(opening) {
  [self.chatPanel setPanelOpen:YES];
 }

 __weak SlateDelegate* weakSelf = self;
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
  ctx.duration = opening ? 0.34 : 0.25;
  ctx.timingFunction = opening
   ? [CAMediaTimingFunction functionWithControlPoints:0.19f :1.0f :0.22f :1.0f]
   : [CAMediaTimingFunction functionWithControlPoints:0.25f :0.92f :0.32f :1.0f];
  ctx.allowsImplicitAnimation = YES;
  self.plateTrailing.animator.constant = opening ? -(inset + effectiveChatW + chatGap) : -inset;
  self.chatPanelTrailingConstraint.animator.constant = opening ? -inset : offscreenTrailing;
  self.chatPanel.animator.alphaValue = opening ? 1.0 : 0.0;
  [self.window.contentView layoutSubtreeIfNeeded];
 } completionHandler:^{
  SlateDelegate* s = weakSelf;
  if(!s || s.chatPanelAnimGen != gen) return;
  s.chatPanelAnimating = NO;
  [s applyPlateChrome];
  if(s.chatPanelOpen) {
   [s.chatPanel focusComposer];
  } else {
   [s.chatPanel setPanelOpen:NO];
   const TabId active = [s activeBrowserTab];
   if(auto it = runtimes.find(active); it != runtimes.end() && it->second.engine) {
    it->second.engine->focus();
   }
  }
 }];
}
- (BOOL)loadCredentialsWhenRequested {
 if(credentials) return YES;
 try {
  credentials=slate::load_credentials(PasswordsPath().UTF8String);
  [self updateAutofillButtonState];
  return YES;
 } catch(const std::exception&) {
  NSAlert* alert=[NSAlert new];
  alert.messageText=@"Passwords unavailable";
  alert.informativeText=@"Slate could not unlock saved passwords. Your existing data is preserved.";
  [alert runModal];
  return NO;
 }
}
- (void)saveCredentials {
 if(!credentials) return;
 try { slate::save_credentials(PasswordsPath().UTF8String, *credentials); }
 catch(const std::exception&) {
  NSAlert* alert=[NSAlert new]; alert.messageText=@"Passwords could not be saved";
  alert.informativeText=@"macOS could not save the password vault. Your existing saved data has not been replaced.";
  [alert runModal];
 }
}
- (void)openApplePasswords:(id)sender { [SlatePasswordsPanel openApplePasswords]; }
- (IBAction)showPasswordsPanel:(id)sender {
 if(![self loadCredentialsWhenRequested]) return;
 __weak SlateDelegate* weakSelf=self;
 [SlatePasswordsPanel sharedPanel].onImportBlock=^{
  [[SlatePasswordsPanel sharedPanel] orderOut:nil];[weakSelf showImportBrowserData:nil];
 };
 [[SlatePasswordsPanel sharedPanel] showForCredentialStore:credentials.get() onSave:^{
  [weakSelf saveCredentials];
 }];
}
- (IBAction)showImportBrowserData:(id)sender {
 if(!bookmarks) bookmarks=std::make_unique<slate::BookmarkList>();
 if(![self loadCredentialsWhenRequested]) return;
 __weak SlateDelegate* weakSelf=self;
 [SlateImportDialog showModalForWindow:self.window
                             bookmarks:bookmarks.get()
                       credentialStore:credentials.get()
                            onComplete:^(slate::ImportSummary summary, const std::vector<slate::HistoryItem>& history) {
  if(summary.bookmarks_imported>0) {
   slate::save_bookmarks(BookmarksPath().UTF8String, *bookmarks);
   [weakSelf rebuildBookmarksBar];
  }
  if(summary.passwords_imported>0) {
   [weakSelf saveCredentials];
  }
  if(!history.empty()) {
   importedHistory=history;
   self.importedHistorySpace=self.spacesManager.currentSpaceId ?: @"default";
  }
  [weakSelf showImportNotification:summary];
 }];
}
- (void)showImportNotification:(slate::ImportSummary)summary {
 NSString* msg=[NSString stringWithFormat:@"Successfully imported %zu bookmarks, %zu history items, and %zu passwords.",
                summary.bookmarks_imported, summary.history_imported, summary.passwords_imported];
 if(!summary.error_message.empty()) {
  msg=[msg stringByAppendingFormat:@"\n\n%s", summary.error_message.c_str()];
 }
 NSAlert* alert=[[NSAlert alloc] init];
 alert.messageText=@"Import Complete";
 alert.informativeText=msg;
 [alert addButtonWithTitle:@"OK"];
 [alert beginSheetModalForWindow:self.window completionHandler:nil];
}
- (IBAction)showAboutSlate:(id)sender {
 [[SlateSettingsPanel sharedPanel] showForSlateDelegate:self selectedPage:@"about"];
}
- (IBAction)showSettings:(id)sender {
 [[SlateSettingsPanel sharedPanel] showForSlateDelegate:self selectedPage:@"general"];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
 if([keyPath isEqualToString:@"effectiveAppearance"] && object == NSApp) {
  [self systemAppearanceDidChange:nil];
  return;
 }
 [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}
- (void)systemAppearanceDidChange:(id)sender {
 dispatch_async(dispatch_get_main_queue(), ^{
  if(self.quitting || !self.window) return;
  [self applyPlateChrome];
  [self applyChromeInk];
  [self layoutTrafficLights];
  [self refresh];
  if(self.tabList) [self.tabList reloadData];
  [[SlateSettingsPanel sharedPanel] updateFromDelegate];
 });
}
- (void)promptSaveCredentialOrigin:(NSString*)origin username:(NSString*)username password:(NSString*)password {
 if(!origin.length || !password.length) return;
 const auto* currentTab=model.find(model.selected());
 if(currentTab && currentTab->incognito) return; // Strict incognito privacy

 if(credentials) {
  auto existing=credentials->find_for_origin(origin.UTF8String);
  for(const auto& c : existing) {
   if(c.username==username.UTF8String && c.password==password.UTF8String) return;
  }
 }

 self.pendingOrigin=origin;
 self.pendingUsername=username;
 self.pendingPassword=password;

 if(!self.savePasswordBanner) {
  self.savePasswordBanner=[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 310, 80)];
  self.savePasswordBanner.wantsLayer=YES;
  self.savePasswordBanner.layer.cornerRadius=10;
  self.savePasswordBanner.layer.borderWidth=1;
  self.savePasswordBanner.layer.borderColor=[NSColor colorWithWhite:0.5 alpha:0.3].CGColor;
  self.savePasswordBanner.layer.backgroundColor=[NSColor colorWithWhite:0.18 alpha:0.96].CGColor;

  NSTextField* title=[NSTextField labelWithString:@"Save password for this site?"];
  title.font=[NSFont boldSystemFontOfSize:12];
  title.textColor=[NSColor whiteColor];
  title.frame=NSMakeRect(14, 48, 280, 18);
  [self.savePasswordBanner addSubview:title];

  NSTextField* userLabel=[NSTextField labelWithString:@""];
  userLabel.identifier=@"userLabel";
  userLabel.font=[NSFont systemFontOfSize:11];
  userLabel.textColor=[NSColor colorWithWhite:0.85 alpha:0.9];
  userLabel.frame=NSMakeRect(14, 30, 280, 16);
  [self.savePasswordBanner addSubview:userLabel];

  NSButton* saveBtn=[NSButton buttonWithTitle:@"Save" target:self action:@selector(onConfirmSavePassword:)];
  saveBtn.bezelStyle=NSBezelStyleRounded;
  saveBtn.frame=NSMakeRect(220, 8, 76, 22);
  [self.savePasswordBanner addSubview:saveBtn];

  NSButton* neverBtn=[NSButton buttonWithTitle:@"Not Now" target:self action:@selector(onDismissSavePassword:)];
  neverBtn.bezelStyle=NSBezelStyleRounded;
  neverBtn.frame=NSMakeRect(140, 8, 76, 22);
  [self.savePasswordBanner addSubview:neverBtn];

  [self.stage addSubview:self.savePasswordBanner];
 }

 for(NSView* sub in self.savePasswordBanner.subviews) {
  if([sub.identifier isEqualToString:@"userLabel"] && [sub isKindOfClass:[NSTextField class]]) {
   ((NSTextField*)sub).stringValue=username.length ? [NSString stringWithFormat:@"%@ • %@", origin, username] : origin;
  }
 }

 const CGFloat bannerW=310;
 const CGFloat bannerH=76;
 self.savePasswordBanner.frame=NSMakeRect(self.stage.bounds.size.width - bannerW - 20,
                                          self.stage.bounds.size.height - bannerH - 45,
                                          bannerW, bannerH);
 self.savePasswordBanner.hidden=NO;
 self.savePasswordBanner.alphaValue=1.0;
}
- (void)onConfirmSavePassword:(id)sender {
 if(self.pendingOrigin.length && self.pendingPassword.length && [self loadCredentialsWhenRequested]) {
  slate::Credential cred;
  cred.origin=self.pendingOrigin.UTF8String;
  cred.username=self.pendingUsername.UTF8String ?: "";
  cred.password=self.pendingPassword.UTF8String;
  credentials->save(std::move(cred));
  [self saveCredentials];
 }
 self.savePasswordBanner.hidden=YES;
}
- (void)onDismissSavePassword:(id)sender {
 self.savePasswordBanner.hidden=YES;
}
- (void)restoreTab:(id)sender { [self activateTab:model.selected()]; }
- (void)toggleProtection:(id)sender {
 bool on;
 if(sender==self.protectButton) on=self.protectButton.state==NSControlStateValueOn;
 else {
  const auto* tab=model.find(model.selected());
  on=!(tab && tab->protected_content);
 }
 model.protect(model.selected(),on);
 [self refresh]; [self scheduleSave];
}
- (void)togglePin:(id)sender {
 const auto* tab=model.find(model.selected());
 if(!tab) return;
 model.pin(tab->id,!tab->pinned);
 [self refresh]; [self scheduleSave];
}
// Slate note: Record the pending close reason before asking the engine to close; the completion path
// updates model/runtime ownership.
- (void)performClose:(TabId)identifier reason:(slate::CloseReason)reason {
 if(reason == slate::CloseReason::Remove) {
  const auto* tab = model.find(identifier);
  if(tab && !tab->incognito) {
   if(!self.recentlyClosedTabs) self.recentlyClosedTabs = [NSMutableArray array];
   NSString* u = (!tab->url.empty() && tab->url != "about:blank") ? Text(tab->url) : @"about:blank";
   NSUInteger idx = 0;
   NSString* groupId = @"";
   BOOL pinned = NO;
   const auto& all_tabs = model.tabs();
   for(size_t i = 0; i < all_tabs.size(); ++i) {
     if(all_tabs[i].id == identifier) { 
       idx = i; 
       groupId = all_tabs[i].group_id.empty() ? @"" : Text(all_tabs[i].group_id);
       pinned = all_tabs[i].pinned;
       break; 
     }
   }
   [self.recentlyClosedTabs addObject:@{@"url": u, @"index": @(idx), @"group": groupId, @"pinned": @(pinned)}];
   if(self.recentlyClosedTabs.count > 30) [self.recentlyClosedTabs removeObjectAtIndex:0];
  }
 }
 if(!model.begin_close(identifier,reason)) return;
 auto it=runtimes.find(identifier);
 if(it!=runtimes.end() && it->second.engine) it->second.engine->close();
 else [self finishClose:identifier];
 [self refresh];
}
- (void)beginClose:(TabId)identifier reason:(slate::CloseReason)reason {
 if(reason==slate::CloseReason::Remove) [self.tabSwitcher removeTab:[self switcherRepresentative:identifier]];
 auto it = runtimes.find(identifier);
 if(it != runtimes.end() && it->second.pip_active) {
  WKWebView* webView = [self webViewForTab:identifier];
  if(@available(macOS 12.0, *)) {
   if(webView) [webView closeAllMediaPresentationsWithCompletionHandler:nil];
  }
  it->second.pip_active = false;
 }
 if(self.floatingTabId == identifier) self.floatingTabId = 0;
 if(reason == slate::CloseReason::Remove) {
  for(NSView* view in self.tabPills.arrangedSubviews) {
   if([view isKindOfClass:SlateTabPill.class] && ((SlateTabPill*)view).tabId == identifier) {
    SlateTabPill* pill = (SlateTabPill*)view;
    [pill animateClose:^{
     [self performClose:identifier reason:reason];
    }];
    return;
   }
  }
 }
 [self performClose:identifier reason:reason];
}
- (void)unloadTab:(id)sender {
 [self unloadTabWithId:model.selected()];
}
- (void)closeTab:(id)sender {
 if(!self.quitting) [self beginClose:[self activeBrowserTab] reason:slate::CloseReason::Remove];
}
// Slate note: Remove page-owned runtime objects after close completion, retaining or deleting tab metadata
// according to the close reason.
- (void)finishClose:(TabId)identifier {
 [self.pendingSleepChecks removeObject:@(identifier)];
 NSString* suffix=[NSString stringWithFormat:@":%llu",(unsigned long long)identifier];
 for(NSString* key in [self.omniboxDrafts.allKeys copy]) if([key hasSuffix:suffix]) [self.omniboxDrafts removeObjectForKey:key];
 SlateDetachedTabWindow* detached=self.detachedTabs[@(identifier)];
 const auto closeReason=model.close_reason(identifier);
 if(self.chatPanel && closeReason!=slate::CloseReason::Discard) {
  [self.chatPanel discardSessionForTabId:identifier];
 }
 if(closeReason!=slate::CloseReason::Discard) {
  [self.mutedTabIds removeObject:@(identifier)];
 }
 if(detached && closeReason!=slate::CloseReason::Discard) {
  [self.detachedTabs removeObjectForKey:@(identifier)];
  [detached removeTab:identifier];
  self.tabListSignature=nil;
  self.tabStripIdentity=nil;
 }
 // If this tab is being floated, drop it first so the WKWebView returns home
 // before we erase the runtime.
 if(self.floatingTabId == identifier && self.floatWindow.showing) {
  [self dropFloat];
 }
 if(self.floatingTabId == identifier) self.floatingTabId = 0;
 const BOOL closingVisibleSplit=workspace.visible_for(model.selected()) && workspace.contains(identifier);
 const TabId splitSurvivor=(closeReason == slate::CloseReason::Discard) ? 0 : workspace.remove(identifier);
 const auto reason=model.close_reason(identifier);
 runtimes.erase(identifier); model.closed(identifier);
 if(closeReason != slate::CloseReason::Discard) [self.tabIcons removeObjectForKey:@(identifier)];
 if(!self.quitting) slate::PurgeWebKitMemoryCaches(false);
 slate::trim_process_memory(false);
 fprintf(stderr,"SLATE_TAB_CLOSED id=%llu loaded=%zu\n",static_cast<unsigned long long>(identifier),runtimes.size());
 bool any_incognito = false;
 for(const auto& t : model.tabs()) {
  if(t.incognito) { any_incognito = true; break; }
 }
 if(!any_incognito) {
  slate::PurgeIncognitoStorage();
 }
 if(self.quitting) { [self closeNextForQuit]; return; }
 if(model.tabs().empty()) model.add("about:blank");
 if(detached) { [detached refresh]; [self refresh]; [self scheduleSave]; return; }
 if(reason==slate::CloseReason::Remove && self.detachedTabs[@(model.selected())])
  [self repairMainSelectionAfterMoving:model.selected() survivor:0];
 if(splitSurvivor && closingVisibleSplit && model.find(splitSurvivor)) [self activateTab:splitSurvivor];
 else if(reason==slate::CloseReason::Remove) [self activateTab:model.selected()];
 [self refresh]; [self scheduleSave];
}
- (void)closeNextForQuit {
 if(runtimes.empty()) {
  memoryMonitor.reset();
  self.window.delegate=nil; self.window.contentView=[[NSView alloc] initWithFrame:NSZeroRect];
  [self.window close]; self.window=nil;
  [NSApp stop:nil];
  NSEvent* wakeEvent = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
  [NSApp postEvent:wakeEvent atStart:YES];
  return;
 }
 const auto identifier=runtimes.begin()->first;
 if(!model.closing(identifier)) [self beginClose:identifier reason:slate::CloseReason::Shutdown];
}
- (void)requestClose {
 if(self.quitting) return;
 [self stopSplitDragTracking]; [self hideSplitDrag];
 [self.tabSwitcher cancel];
 [self reattachAllDetachedTabs];
 if(self.mouseMovedMonitor) {
  [NSEvent removeMonitor:self.mouseMovedMonitor];
  self.mouseMovedMonitor = nil;
 }
 if(self.localMouseMovedMonitor) {
  [NSEvent removeMonitor:self.localMouseMovedMonitor];
  self.localMouseMovedMonitor = nil;
 }
 if(self.spaceSwipeMonitor) {
  [NSEvent removeMonitor:self.spaceSwipeMonitor];
  self.spaceSwipeMonitor = nil;
 }
 [self hideSuggestions];
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveSession) object:nil];
 [self saveSession]; [self persistUiPrefs]; self.quitting=YES; [self closeNextForQuit];
}
- (BOOL)windowShouldClose:(NSWindow*)sender {
 if(sender==self.window && self.detachedTabs.count) { [self.window orderOut:nil]; return NO; }
 [self requestClose]; return NO;
}
- (BOOL)applicationSupportsSecureRestorableState:(NSApplication*)app { return YES; }
- (void)applicationWillFinishLaunching:(NSNotification *)notification {
 [NSAppleEventManager.sharedAppleEventManager setEventHandler:self
                                                  andSelector:@selector(handleGetURLEvent:withReplyEvent:)
                                                forEventClass:kInternetEventClass
                                                   andEventID:kAEGetURL];
}
- (void)handleGetURLEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)replyEvent {
 NSString* text=[[event paramDescriptorForKeyword:keyDirectObject] stringValue];
 if(!text.length) return;
 NSURL* url=[NSURL URLWithString:text];
 if(url && (url.isFileURL || [url.scheme.lowercaseString hasPrefix:@"http"])) {
  [self handleIncomingURL:url];
 }
}
// Slate note: Connect application startup to window/session initialization; optional verification handling
// is build-gated.
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
 __weak SlateDelegate* weakSelf=self;
 [SlateAppUpdater sharedUpdater].beforeInstall=^{ [weakSelf saveSession]; [weakSelf persistUiPrefs]; };
 [SlateAppUpdater sharedUpdater].whenChecking=^{
#if defined(SLATE_ENABLE_VERIFY)
  if([NSProcessInfo.processInfo.environment[@"SLATE_HEADLESS_UPDATE_TEST"] boolValue]) return;
#endif
  [[SlateSettingsPanel sharedPanel] showForSlateDelegate:weakSelf selectedPage:@"about"];
 };
#if defined(SLATE_ENABLE_VERIFY)
 // Other native regressions do not contact production update servers or touch update defaults.
 if(!NSProcessInfo.processInfo.environment[@"SLATE_COMMAND_FILE"] || NSProcessInfo.processInfo.environment[@"SLATE_TEST_UPDATE_FEED"]) {
  if(NSProcessInfo.processInfo.environment[@"SLATE_TEST_UPDATE_FEED"]) {
   [[SlateAppUpdater sharedUpdater] start];
  } else if(![NSProcessInfo.processInfo.environment[@"SLATE_BENCH_CLEAN"] boolValue]) {
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10000LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
    if(!weakSelf || weakSelf.quitting) return;
    [[SlateAppUpdater sharedUpdater] start];
   });
  }
 }
#else
 if(![NSProcessInfo.processInfo.environment[@"SLATE_BENCH_CLEAN"] boolValue]) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10000LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
   if(!weakSelf || weakSelf.quitting) return;
   [[SlateAppUpdater sharedUpdater] start];
  });
 }
#endif
#if defined(SLATE_ENABLE_VERIFY)
 [self startVerifyCommands];
#endif
 [self presentIntroOverlayForced:NO];
}

- (void)presentIntroOverlayForced:(BOOL)forced {
 if(!self.window) return;
 if(!forced) {
  if(getenv("SLATE_VERIFY") || getenv("SLATE_BENCH")) return;
  const BOOL envForce = getenv("SLATE_SHOW_INTRO") != nullptr;
  if(!envForce && [NSUserDefaults.standardUserDefaults boolForKey:@"SlateIntroShownV1"]) return;
 }
 NSURL* htmlURL = [[NSBundle mainBundle] URLForResource:@"Slate-Orbit-IV" withExtension:@"html"];
 if(!htmlURL) return;

 if(self.introWebView) {
  [self.introWebView.configuration.userContentController removeScriptMessageHandlerForName:@"slateIntro"];
  [self.introWebView removeFromSuperview];
  self.introWebView = nil;
 }
 if(self.introWindow) {
  [self.introWindow orderOut:nil];
  self.introWindow = nil;
 }

 // Keep Slate's browser window hidden until the full-screen intro finishes.
 [self.window orderOut:nil];

 NSScreen* screen = self.window.screen ?: NSScreen.mainScreen;
 NSRect screenFrame = screen ? screen.frame : NSMakeRect(0, 0, 1440, 900);

 NSWindow* introWin = [[NSWindow alloc] initWithContentRect:screenFrame
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
 introWin.opaque = NO;
 introWin.backgroundColor = NSColor.clearColor;
 introWin.hasShadow = NO;
 introWin.level = NSMainMenuWindowLevel + 2;
 introWin.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorMoveToActiveSpace;
 introWin.releasedWhenClosed = NO;

 WKWebViewConfiguration* cfg = [[WKWebViewConfiguration alloc] init];
 cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
 cfg.preferences.elementFullscreenEnabled = NO;
 WKUserContentController* ucc = [[WKUserContentController alloc] init];
 NSString* bridgeJs =
  @"(function(){"
   "  var st = document.createElement('style');"
   "  st.textContent = "
   "    'html,body{background:transparent!important;overflow:hidden!important;}'"
   "    + '#screen{opacity:0;transition:opacity 0.55s ease;}'"
   "    + '#play{background:rgba(12,16,24,0.52)!important;-webkit-backdrop-filter:blur(22px);backdrop-filter:blur(22px);'"
   "    + 'border:1px solid rgba(255,255,255,0.28)!important;box-shadow:0 14px 44px rgba(0,0,0,0.45);'"
   "    + 'font-weight:500;letter-spacing:0.02em;padding:14px 28px!important;}';"
   "  (document.head||document.documentElement).appendChild(st);"
   "  document.documentElement.requestFullscreen = function(){ return Promise.resolve(); };"
   "  var p = document.getElementById('play');"
   "  var sc = document.getElementById('screen');"
   "  if (p && sc) {"
   "    p.addEventListener('click', function(){"
   "      sc.style.opacity = '0.72';"
   "    }, true);"
   "  }"
   "  function done(){"
   "    try { window.webkit.messageHandlers.slateIntro.postMessage('ended'); } catch(e) {}"
   "  }"
   "  window.addEventListener('slate-intro-ended', done);"
   "  window.addEventListener('keydown', function(e){"
   "    if (e.key === 'Escape' && p && !p.hidden) done();"
   "  }, true);"
   "})();";
 WKUserScript* script = [[WKUserScript alloc] initWithSource:bridgeJs
                                               injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                            forMainFrameOnly:YES];
 [ucc addUserScript:script];
 [ucc addScriptMessageHandler:(id<WKScriptMessageHandler>)self name:@"slateIntro"];
 cfg.userContentController = ucc;

 WKWebView* introWeb = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, screenFrame.size.width, screenFrame.size.height) configuration:cfg];
 introWeb.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
 [introWeb setValue:@NO forKey:@"drawsBackground"];
 introWin.contentView = introWeb;

 self.introWebView = introWeb;
 self.introWindow = introWin;
 [introWeb loadFileURL:htmlURL allowingReadAccessToURL:htmlURL.URLByDeletingLastPathComponent];
 [introWin makeKeyAndOrderFront:nil];
 [introWin makeFirstResponder:introWeb];
 [NSApp activateIgnoringOtherApps:YES];
}

- (void)dismissIntroOverlay {
 [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"SlateIntroShownV1"];
 WKWebView* overlay = self.introWebView;
 NSWindow* introWin = self.introWindow;
 self.introWebView = nil;
 self.introWindow = nil;
 if(overlay) {
  [overlay.configuration.userContentController removeScriptMessageHandlerForName:@"slateIntro"];
 }
 // Reveal Slate's main browser window smoothly as the full-screen intro fades out.
 if(self.window) {
  self.window.alphaValue = 0.0;
  [self.window makeKeyAndOrderFront:nil];
 }
 [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
  ctx.duration = 0.55;
  ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
  if(introWin) introWin.animator.alphaValue = 0.0;
  if(self.window) self.window.animator.alphaValue = 1.0;
 } completionHandler:^{
  if(overlay) [overlay removeFromSuperview];
  if(introWin) [introWin orderOut:nil];
 }];
}

- (void)userContentController:(WKUserContentController*)userContentController didReceiveScriptMessage:(WKScriptMessage*)message {
 (void)userContentController;
 if([message.name isEqualToString:@"slateIntro"]) {
  [self dismissIntroOverlay];
 }
}

- (void)replayIntro:(id)sender {
 (void)sender;
 [self presentIntroOverlayForced:YES];
}
- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
 for(NSURL* url in urls) {
  if(url.isFileURL || [url.scheme.lowercaseString hasPrefix:@"http"]) {
   [self handleIncomingURL:url];
  }
 }
}
- (void)handleIncomingURL:(NSURL*)url {
 if(!self.window) {
  if(!self.earlyURLs) self.earlyURLs=[NSMutableArray array];
  [self.earlyURLs addObject:url];
  return;
 }
 [self openExternalURL:url];
}
- (void)openExternalURL:(NSURL*)url {
 if(!url || self.quitting) return;
 NSString* urlStr=url.isFileURL ? [NSString stringWithFormat:@"file://%@", url.path] : url.absoluteString;
 if(!urlStr.length) return;

 if(self.window) {
  if(!self.window.isVisible || self.window.isMiniaturized) {
   [self.window deminiaturize:nil];
   [self.window makeKeyAndOrderFront:nil];
  }
  [NSApp activateIgnoringOtherApps:YES];
 }

 const auto sel=model.selected();
 const auto* tab=model.find(sel);
 if(tab && tab->url=="about:blank") {
  self.address.stringValue=urlStr;
  self.addressDirty=NO;
  self.addressOpen=NO;
  model.update(sel, urlStr.UTF8String, {});
  if(!runtimes.contains(sel)) [self activateTab:sel];
  else if(runtimes.at(sel).engine) {
   runtimes.at(sel).engine->navigate(urlStr.UTF8String);
   runtimes.at(sel).engine->focus();
  }
  [self refresh];
  [self scheduleSave];
 } else {
  [self openUrl:urlStr];
 }
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
 if(!flag && self.window) {
  [self.window makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
 }
 return YES;
}
- (void)applicationWillTerminate:(NSNotification *)notification {
 slate::DropSpareWebView();
 [self.chatPanel teardown];
 [self saveSession];
 [self persistUiPrefs];
}
+ (BOOL)isDefaultBrowser {
 NSURL* probe=[NSURL URLWithString:@"https://example.com"];
 NSURL* handler=[NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:probe];
 if(!handler) return NO;
 return [handler.standardizedURL isEqual:NSBundle.mainBundle.bundleURL.standardizedURL];
}
+ (void)becomeDefaultBrowser:(void(^)(BOOL success))completion {
 NSURL* appURL=NSBundle.mainBundle.bundleURL;
 dispatch_group_t group=dispatch_group_create();
 __block BOOL worked=YES;
 for(NSString* scheme in @[@"http", @"https"]) {
  dispatch_group_enter(group);
  [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:appURL toOpenURLsWithScheme:scheme completionHandler:^(NSError * _Nullable error) {
   if(error) worked=NO;
   dispatch_group_leave(group);
  }];
 }
 dispatch_group_notify(group, dispatch_get_main_queue(), ^{
  if(completion) completion(worked);
 });
}
- (void)navigate:(id)sender {
 if(self.quitting || model.closing(model.selected())) return;
 NSString* text=[self.address.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 NSString* lowerText=text.lowercaseString;
 NSEventModifierFlags navMods = NSApp.currentEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
 const BOOL shiftOnly = (navMods & NSEventModifierFlagShift) != 0 && (navMods & NSEventModifierFlagCommand) == 0 && (navMods & NSEventModifierFlagOption) == 0 && (navMods & NSEventModifierFlagControl) == 0;
 if([lowerText hasPrefix:@"slate://chat"] || [lowerText hasPrefix:@"@ai "] || [lowerText hasPrefix:@"? "] || (shiftOnly && text.length)) {
  [self hideSuggestions];
  [self dismissOmniboxOverlay];
  [self openSlateAIChatTabWithPrompt:text];
  return;
 }
 NSString* command=self.addressEnding ? nil : [SlateOmniboxServices commandFor:text];
 if(command) { [self hideSuggestions]; [self runAddressCommand:command]; return; }
 if(!text.length) {
  if([self.address respondsToSelector:@selector(shake)]) [(id)self.address shake];
  return;
 }
 const auto decision=ResolveSearchAddress(text.UTF8String ?: "");
 if(decision.kind==slate::InputKind::Invalid || decision.url.empty()) {
  NSBeep();
  if([self.address respondsToSelector:@selector(shake)]) [(id)self.address shake];
  return;
 }
 NSString* resolved=[NSString stringWithUTF8String:decision.url.c_str()];
 self.address.stringValue=resolved;
 self.addressDirty=NO;
 self.addressOpen=NO;
 const auto identifier=model.selected();
 [self.omniboxDrafts removeObjectForKey:[NSString stringWithFormat:@"%@:%llu",self.spacesManager.currentSpaceId ?: @"default",(unsigned long long)identifier]]; self.omniboxDraftTab=0;
 model.update(identifier,decision.url,{});
 if(!runtimes.contains(identifier)) [self activateTab:identifier];
 else if(runtimes.at(identifier).engine) {
  runtimes.at(identifier).engine->navigate(decision.url);
  runtimes.at(identifier).engine->focus();
 }
 [self.window makeFirstResponder:nil];
 [self hideSuggestions];
 [self refresh];
 [self scheduleSave];
}
- (std::string)currentPageHost {
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:NSApp.keyWindow];
 const auto* tab=model.find(detached ? detached.tabId : model.selected());
 if(!tab) return {};
 NSURL* url=[NSURL URLWithString:Text(tab->url)];
 if(![url.scheme.lowercaseString isEqualToString:@"http"] &&
    ![url.scheme.lowercaseString isEqualToString:@"https"]) return {};
 return slate::host_from_url(tab->url);
}
- (void)updateShieldsChrome {
 if(!self.shieldsButton) return;
 const auto host=[self currentPageHost];
 const auto* curTab=model.find(model.selected());
 const BOOL curIncog=curTab && curTab->incognito;
 const BOOL off=!slate::WebKitShields::Shared().IsEnabledForIncognito(curIncog);
 const BOOL paused=!host.empty() && !slate::WebKitShields::Shared().IsSiteEnabled(host);
 NSString* symbol=off || paused ? @"shield.slash" : @"checkmark.shield";
 NSImage* image=SlateCachedSymbol(symbol, @"Slate Shields", 0, NSFontWeightRegular)
  ?: SlateCachedSymbol(@"shield", @"Slate Shields", 0, NSFontWeightRegular);
 self.shieldsButton.image=image;
 self.shieldsButton.contentTintColor=off||paused ? (self.barMuted ?: NSColor.secondaryLabelColor) : (self.barInk ?: NSColor.controlAccentColor);
 self.shieldsButton.toolTip=off ? @"Ad blocking is off" : paused ?
  @"Ads are allowed on this site" : @"Ad blocking is on";
 if(self.shieldsStatus) {
  self.shieldsStatus.stringValue=off ? @"Protection is off" : paused ? @"Paused on this site" : @"Protection is on";
  self.shieldsCount.stringValue=off ? @"Off" : paused ? @"Allowed" : @"On";
  self.shieldsToggle.state=off ? NSControlStateValueOff : NSControlStateValueOn;
  const BOOL hasHost=!host.empty() && host!="about:blank";
  self.shieldsPause.enabled=hasHost && !off;
  self.shieldsPause.title=paused ? @"Block ads on this site: Off" : @"Block ads on this site: On";
 }
}
- (NSView*)makeShieldsPopoverView {
 NSView* root=[[NSView alloc] initWithFrame:NSMakeRect(0,0,260,228)];
 NSTextField* title=[self label:@"Slate Shields" size:13 color:NSColor.labelColor];
 title.font=[NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
 title.translatesAutoresizingMaskIntoConstraints=NO;
 self.shieldsStatus=[self label:@"Protection is on" size:12 color:NSColor.secondaryLabelColor];
 self.shieldsStatus.translatesAutoresizingMaskIntoConstraints=NO;
 self.shieldsToggle=[[NSSwitch alloc] initWithFrame:NSZeroRect];
 self.shieldsToggle.target=self; self.shieldsToggle.action=@selector(toggleShields:);
 self.shieldsToggle.translatesAutoresizingMaskIntoConstraints=NO;
 NSBox* line1=[[NSBox alloc] init]; line1.boxType=NSBoxSeparator; line1.translatesAutoresizingMaskIntoConstraints=NO;
 NSTextField* caption=[self label:@"Protection on this page" size:11 color:NSColor.tertiaryLabelColor];
 caption.translatesAutoresizingMaskIntoConstraints=NO;
 self.shieldsCount=[self label:@"On" size:28 color:NSColor.labelColor];
 self.shieldsCount.font=[NSFont systemFontOfSize:28 weight:NSFontWeightSemibold];
 self.shieldsCount.translatesAutoresizingMaskIntoConstraints=NO;
 NSTextField* ads=[self label:@"Native network and cosmetic filtering" size:12 color:NSColor.secondaryLabelColor];
 ads.translatesAutoresizingMaskIntoConstraints=NO;
 NSBox* line2=[[NSBox alloc] init]; line2.boxType=NSBoxSeparator; line2.translatesAutoresizingMaskIntoConstraints=NO;
 self.shieldsPause=[NSButton buttonWithTitle:@"Block ads on this site: On" target:self action:@selector(pauseShieldsSite:)];
 self.shieldsPause.bezelStyle=NSBezelStyleRounded; self.shieldsPause.font=[NSFont systemFontOfSize:12];
 self.shieldsPause.translatesAutoresizingMaskIntoConstraints=NO;
 [root addSubview:title]; [root addSubview:self.shieldsStatus]; [root addSubview:self.shieldsToggle];
 [root addSubview:line1]; [root addSubview:caption]; [root addSubview:self.shieldsCount]; [root addSubview:ads];
 [root addSubview:line2]; [root addSubview:self.shieldsPause];
 [NSLayoutConstraint activateConstraints:@[
  [title.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
  [title.topAnchor constraintEqualToAnchor:root.topAnchor constant:14],
  [self.shieldsToggle.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
  [self.shieldsToggle.centerYAnchor constraintEqualToAnchor:self.shieldsStatus.centerYAnchor],
  [self.shieldsStatus.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
  [self.shieldsStatus.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10],
  [line1.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
  [line1.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
  [line1.topAnchor constraintEqualToAnchor:self.shieldsStatus.bottomAnchor constant:12],
  [caption.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
  [caption.topAnchor constraintEqualToAnchor:line1.bottomAnchor constant:12],
  [self.shieldsCount.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
  [self.shieldsCount.topAnchor constraintEqualToAnchor:caption.bottomAnchor constant:2],
  [ads.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
  [ads.topAnchor constraintEqualToAnchor:self.shieldsCount.bottomAnchor constant:2],
  [line2.leadingAnchor constraintEqualToAnchor:line1.leadingAnchor],
  [line2.trailingAnchor constraintEqualToAnchor:line1.trailingAnchor],
  [line2.topAnchor constraintEqualToAnchor:ads.bottomAnchor constant:12],
  [self.shieldsPause.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
  [self.shieldsPause.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
  [self.shieldsPause.topAnchor constraintEqualToAnchor:line2.bottomAnchor constant:12],
  [root.widthAnchor constraintEqualToConstant:260],
  [root.heightAnchor constraintEqualToConstant:228]
 ]];
 return root;
}
- (void)showShields:(id)sender {
 if(!self.shieldsPopover) {
  self.shieldsPopover=[[NSPopover alloc] init];
  self.shieldsPopover.behavior=NSPopoverBehaviorTransient;
  NSViewController* controller=[[NSViewController alloc] init];
  controller.view=[self makeShieldsPopoverView];
  self.shieldsPopover.contentViewController=controller;
 }
 [self updateShieldsChrome];
 NSView* anchor=[sender isKindOfClass:NSView.class] ? (NSView*)sender : self.shieldsButton;
 [self.shieldsPopover showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMinY];
}
- (void)toggleDownloads:(id)sender {
 (void)sender;
 [[SlateDownloadsPanel sharedPanel] toggleForButton:self.downloadButton inWindow:self.window];
}
- (void)toggleShields:(id)sender {
 if(!shields) return;
 const BOOL on=[sender isKindOfClass:NSSwitch.class] ? ((NSSwitch*)sender).state==NSControlStateValueOn : self.shieldsToggle.state==NSControlStateValueOn;
 shields->set_mode(on ? slate::ShieldMode::Standard : slate::ShieldMode::Off);
 slate::WebKitShields::Shared().SetEnabled(on);
 [self updateShieldsChrome];
 [self reload:nil];
}
- (void)pauseShieldsSite:(id)sender {
 if(!shields) return;
 const auto host=[self currentPageHost];
 if(host.empty()) return;
 const BOOL enable=!slate::WebKitShields::Shared().IsSiteEnabled(host);
 if(enable) shields->resume_site(host);
 else shields->pause_site(host);
 slate::WebKitShields::Shared().SetSiteEnabled(host,enable);
 [self updateShieldsChrome];
 [self reload:nil];
}
- (void)resumeAdBlockSite:(NSString*)site {
 if(!site.length) return;
 slate::WebKitShields::Shared().SetSiteEnabled(site.UTF8String,true);
 if(shields) shields->resume_site(site.UTF8String);
 [self updateShieldsChrome];
 NSString* current=Text([self currentPageHost]);
 if([site isEqualToString:current] || [current isEqualToString:[@"www." stringByAppendingString:site]]) [self reload:nil];
}
- (void)hideSuggestions {
 [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fetchSuggestions) object:nil];
 [self.suggestTask cancel]; self.suggestTask=nil;
 [[SlateSearchServices shared] stop];
 self.engineWords=@[];
 self.omniboxCompletion=@"";
 self.pendingRemoteWords=nil; self.pendingRemoteQuery=nil; self.pendingRemoteField=nil; self.pendingRemoteCard=nil;
 self.suggestions=@[];
 self.suggestHighlight=-1;
 for(NSView* row in [self.suggestStack.arrangedSubviews copy]) {
  [self.suggestStack removeArrangedSubview:row];
  [row removeFromSuperview];
 }
 [self.suggestPanel orderOut:nil];
}
- (void)positionSuggestPanel {
 NSView* anchor=self.activeSearchCard ?: self.address;
 [self positionSuggestPanelBelowOverlay:anchor];
}
- (void)positionSuggestPanelBelowHomeSearch {
 [self positionSuggestPanelBelowOverlay:self.homeBoard.omniboxCard];
}
- (void)preconnectSuggestion:(SlateSuggestion*)item {
 if(self.quitting || !item) return;
 const TabId active=[self activeBrowserTab];
 const auto* tab=model.find(active);
 if(tab && tab->incognito) return;
 if(item.kind!=SlateSuggestionKindURL && item.kind!=SlateSuggestionKindHistory &&
    item.kind!=SlateSuggestionKindBookmark && item.kind!=SlateSuggestionKindSuggested &&
    item.kind!=SlateSuggestionKindCreate) {
  return;
 }
 NSString* target=item.query.length ? item.query : item.subtitle;
 if(!target.length) return;
 slate::PreconnectOrigin(target.UTF8String, false);
}
- (void)applySuggestionHighlight {
 NSInteger index=0;
 for(NSView* view in self.suggestStack.arrangedSubviews) {
  if([view isKindOfClass:SlateSuggestRow.class])
   ((SlateSuggestRow*)view).highlighted=(index==self.suggestHighlight);
  index+=1;
 }
 if(self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestions.count) {
  [self preconnectSuggestion:self.suggestions[self.suggestHighlight]];
 }
}
- (void)showSuggestionList:(NSArray*)items {
 [self showSuggestionList:items fromHomeSearch:NO];
}
- (void)showSuggestionList:(NSArray*)items fromHomeSearch:(BOOL)homeSearch {
 self.suggestions=items ?: @[];
 self.suggestHighlight=self.summoning && self.suggestions.count ? 0 : -1;
 for(NSView* row in [self.suggestStack.arrangedSubviews copy]) {
  [self.suggestStack removeArrangedSubview:row];
  [row removeFromSuperview];
 }
 if(!self.suggestions.count) { [self.suggestPanel orderOut:nil]; return; }
 [self ensureSuggestPanel];
 // Update query label at top of palette
 NSString* query = self.address.stringValue ?: @"";
 if(self.suggestQueryField) self.suggestQueryField.stringValue = query;
 for(SlateSuggestion* item in self.suggestions) {
  SlateSuggestRow* row=[[SlateSuggestRow alloc] initWithItem:item owner:self];
  [self.suggestStack addArrangedSubview:row];
  [row.widthAnchor constraintEqualToAnchor:self.suggestStack.widthAnchor constant:-12].active=YES;
 }
 [self applySuggestionHighlight];
 if(self.suggestHighlight<0 && self.suggestions.count) {
  [self preconnectSuggestion:self.suggestions.firstObject];
 }
 if(homeSearch) [self positionSuggestPanelBelowHomeSearch];
 else [self positionSuggestPanel];
 NSScrollView* scroll=self.suggestStack.enclosingScrollView;
 [scroll.contentView scrollToPoint:NSZeroPoint]; [scroll reflectScrolledClipView:scroll.contentView];
 NSWindow* fieldWindow=self.activeSearchCard.window ?: self.window;
 if(self.suggestPanel.parentWindow != fieldWindow) {
  [self.suggestPanel.parentWindow removeChildWindow:self.suggestPanel];
  [fieldWindow addChildWindow:self.suggestPanel ordered:NSWindowAbove];
 }
 BOOL arriving=!self.suggestPanel.visible;
 [self.suggestPanel orderFront:nil];
 if(arriving && !SlateOmniboxReducedMotion()) {
  self.suggestPanel.alphaValue=0;
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) { context.duration=0.14; self.suggestPanel.animator.alphaValue=1; } completionHandler:nil];
 } else self.suggestPanel.alphaValue=1;
}
- (NSArray*)localSuggestionsFor:(NSString*)query {
 NSMutableArray* items=[NSMutableArray array];
 const TabId current=[self activeBrowserTab];
 const auto* context=model.find(current);
 BOOL privateTab=context && context->incognito;
 NSString* profile=self.spacesManager.currentSpaceId ?: @"default";
 self.omniboxCompletion=@"";

 if(self.summoning) {
  std::vector<const slate::Tab*> tabs;
  for(const auto& tab:model.tabs()) if(tab.id!=current && tab.incognito==privateTab && tab.url!="about:blank" && !tab.url.empty()) {
   NSString* text=[NSString stringWithFormat:@"%@ %@",Text(tab.title),Text(tab.url)];
   if(!query.length || [text rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound) tabs.push_back(&tab);
  }
  std::stable_sort(tabs.begin(),tabs.end(),[](const auto* a,const auto* b){ return a->last_used>b->last_used; });
  for(const auto* tab:tabs) {
   [items addObject:[SlateSuggestion open:TabLabel(*tab) subtitle:[SlateSearchServices editable:Text(tab->url)] query:Text(tab->url) tabId:tab->id]];
   if(items.count>=(query.length ? 5 : 8)) break;
  }
  return items;
 }

 NSMutableArray* kept=[NSMutableArray array];
 if(query.length) CollectOmniboxBookmarks([SlateBookmarks sharedStore].roots,query,kept);

 NSMutableArray* imported=[NSMutableArray array];
 if(!privateTab && query.length && [self.importedHistorySpace isEqual:profile]) for(const auto& entry:importedHistory) {
  NSString* url=Text(entry.url); NSString* title=Text(entry.title);
  if([url rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound || [title rangeOfString:query options:NSCaseInsensitiveSearch].location!=NSNotFound)
   [imported addObject:@{@"url":url,@"title":title}];
  if(imported.count>=40) break;
 }

 NSMutableArray* openTabs=[NSMutableArray array];
 for(const auto& tab:model.tabs()) {
  if(tab.id==current || tab.incognito!=privateTab || tab.url=="about:blank" || tab.url.empty()) continue;
  [openTabs addObject:@{
   @"id":[NSString stringWithFormat:@"%llu",(unsigned long long)tab.id],
   @"title":TabLabel(tab),
   @"url":Text(tab.url)
  }];
 }

 NSDictionary* activeScope=self.activeSearchCard.searchSite;
 BOOL useRemote=!privateTab && self.engineWordsTab==current && [self.engineWordsProfile isEqual:profile] &&
  [SlateSearchServices permitsSuggestions:query privateTab:NO siteActive:activeScope!=nil];
 NSArray<NSString*>* remote=useRemote ? (self.engineWords ?: @[]) : @[];
 BOOL preventInline=self.activeSearchCard ? self.activeSearchCard.preventInline : self.addressPreventInline;

 NSDictionary* result=[SlateOmniboxServices
  suggestionsFor:query
       bookmarks:kept
        imported:imported
        openTabs:openTabs
    currentTabId:current ? [NSString stringWithFormat:@"%llu",(unsigned long long)current] : nil
      currentUrl:(context && context->url!="about:blank" && !context->url.empty()) ? Text(context->url) : nil
          remote:remote
       scopeHost:activeScope[@"host"]
       scopeName:activeScope[@"name"]
   scopeTemplate:activeScope[@"template"]
         profile:profile
      privateTab:privateTab
   preventInline:preventInline];

 NSString* completion=result[@"completion"] ?: @"";
 self.omniboxCompletion=completion;
 NSArray* offers=result[@"items"] ?: @[];

 if(!activeScope) {
  NSString* siteQuery=completion.length ? [query stringByAppendingString:completion] : query;
  NSDictionary* site=[[SlateSearchServices shared] siteFor:siteQuery profile:profile privateTab:privateTab];
  if(!site && completion.length) site=[[SlateSearchServices shared] siteFor:query profile:profile privateTab:privateTab];
  self.activeSearchCard.suggestedSite=site;
  if(site) {
   SlateSuggestion* row=[SlateSuggestion search:[@"Search " stringByAppendingString:site[@"name"]] query:query];
   row.kind=SlateSuggestionKindSite; row.site=site;
   [items addObject:row];
  }
 } else {
  self.activeSearchCard.suggestedSite=nil;
 }

 for(NSDictionary* offer in offers) [items addObject:[SlateSuggestion offer:offer]];

 // Always offer an immersive "Ask Slate AI" option for non-URL queries in the omnibox.
 NSString* trimmedQ = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
 if(trimmedQ.length >= 2 && ![trimmedQ containsString:@"://"]) {
  NSString* lowerQ = trimmedQ.lowercaseString;
  const BOOL explicitAI = [lowerQ hasPrefix:@"@ai "] || [lowerQ hasPrefix:@"? "];
  NSString* aiPrompt = explicitAI ? [[trimmedQ substringFromIndex:( [lowerQ hasPrefix:@"@ai "] ? 4 : 2 )] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : trimmedQ;
  if(aiPrompt.length) {
   NSString* encoded = [aiPrompt stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet] ?: @"";
   NSString* aiUrl = [@"slate://chat?q=" stringByAppendingString:encoded];
   SlateSuggestion* aiRow = [SlateSuggestion search:[@"Ask Slate AI · " stringByAppendingString:aiPrompt] query:aiUrl];
   if(explicitAI) {
    [items insertObject:aiRow atIndex:0];
   } else {
    const NSUInteger idx = MIN((NSUInteger)1, items.count);
    [items insertObject:aiRow atIndex:idx];
   }
  }
 }
 return items;
}
- (NSString*)completionForCard:(SlateOmniboxCard*)card query:(NSString*)query {
 if(self.summoning || card.searchSite) return nil;
 if(card && card.preventInline) return nil;
 if(!card && self.addressPreventInline) return nil;
 return self.omniboxCompletion.length ? self.omniboxCompletion : nil;
}
- (NSDictionary<NSString*,NSString*>*)exactSiteScopeForCard:(SlateOmniboxCard*)card query:(NSString*)query {
 if(self.summoning || card.searchSite) return nil;
 const auto* tab=model.find([self activeBrowserTab]);
 BOOL privateTab=tab && tab->incognito;
 return [[SlateSearchServices shared] exactSiteScopeFor:query profile:self.spacesManager.currentSpaceId ?: @"default" privateTab:privateTab];
}
- (NSString*)sanitizeOmniboxPaste:(NSString*)text {
 return [SlateSearchServices sanitizePaste:text];
}
- (NSDictionary<NSString*,NSString*>*)classifyOmniboxPaste:(NSString*)text {
 return [SlateSearchServices classifyPaste:text];
}
- (void)performOmniboxPasteAction:(NSDictionary<NSString*,NSString*>*)action card:(SlateOmniboxCard*)card {
 NSString* kind=action[@"kind"];
 NSString* value=action[@"value"];
 if(!value.length) return;
 NSString* url=[kind isEqual:@"go"] ? value : [SlateSearchServices searchURL:value];
 if(!url.length) return;
 card.searchSite=nil; [card setText:@"" selectAll:NO];
 [self hideSuggestions]; [self dismissOmniboxOverlay];
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:card.window];
 if(detached) [self navigateDetachedTab:detached.tabId toURL:url.UTF8String];
 else { self.address.stringValue=url; [self navigate:nil]; }
}
- (void)removeVisitedSuggestionURL:(NSString*)url {
 if(!url.length) return;
 NSString* profile=self.spacesManager.currentSpaceId ?: @"default";
 [SlateOmniboxServices deleteHistory:url profile:profile];
 SlateOmniboxCard* card=self.activeSearchCard;
 if(card) {
  [self showSuggestionsForCard:card query:card.typedText];
 } else if(self.address.currentEditor) {
  [self fetchSuggestions];
 }
}
- (BOOL)deleteSelectedSuggestion {
 if(!self.suggestPanel.visible || self.suggestHighlight<0 || self.suggestHighlight>=(NSInteger)self.suggestions.count) return NO;
 SlateSuggestion* item=self.suggestions[(NSUInteger)self.suggestHighlight];
 if(![item.payload[@"visited"] isEqual:@"1"] || item.kind==SlateSuggestionKindOpen) return NO;
 NSString* url=item.payload[@"url"];
 if(!url.length) return NO;
 NSInteger prevHighlight=self.suggestHighlight;
 [self removeVisitedSuggestionURL:url];
 if(self.suggestions.count) {
  self.suggestHighlight=MIN(prevHighlight,(NSInteger)self.suggestions.count-1);
  [self applySuggestionHighlight];
 }
 return YES;
}
- (void)jumpSuggestionToEdge:(BOOL)toEnd {
 if(!self.suggestPanel.visible || !self.suggestions.count) return;
 NSMutableArray<NSNumber*>* indexes=[NSMutableArray array];
 for(NSUInteger i=0;i<self.suggestions.count;++i) if(((SlateSuggestion*)self.suggestions[i]).kind!=SlateSuggestionKindSite) [indexes addObject:@(i)];
 if(!indexes.count) return;
 self.suggestHighlight=(toEnd ? indexes.lastObject : indexes.firstObject).integerValue;
 [self applySuggestionHighlight];
 if(self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestStack.arrangedSubviews.count) {
  NSView* row=self.suggestStack.arrangedSubviews[(NSUInteger)self.suggestHighlight];
  [row scrollRectToVisible:row.bounds];
 }
}
- (void)applyRemoteWords:(NSArray<NSString*>*)words query:(NSString*)query field:(NSTextField*)field card:(SlateOmniboxCard*)card tab:(TabId)sourceTab profile:(NSString*)sourceProfile {
 NSString* current=card ? card.typedText : (self.addressEnding ? self.addressTyped : field.stringValue);
 const auto* now=model.find([self activeBrowserTab]);
 if(self.summoning || !field.currentEditor || !field.window.isKeyWindow || ![current isEqual:query] || !now || now->incognito || now->id!=sourceTab || ![(self.spacesManager.currentSpaceId ?: @"default") isEqual:sourceProfile]) return;
 NSInteger picked=self.suggestHighlight;
 if(picked>=0 && picked<(NSInteger)self.suggestions.count && ((SlateSuggestion*)self.suggestions[picked]).kind==SlateSuggestionKindSuggested) return;
 self.engineWords=words; self.engineWordsTab=sourceTab; self.engineWordsProfile=sourceProfile;
 NSArray* rows=[self localSuggestionsFor:query];
 [self showSuggestionList:rows fromHomeSearch:field==[self homeSearchField]];
 if(picked>=0 && picked<(NSInteger)rows.count) { self.suggestHighlight=picked; [self applySuggestionHighlight]; }
}
- (void)flushPendingRemoteSuggestions {
 NSArray<NSString*>* words=self.pendingRemoteWords;
 NSString* query=self.pendingRemoteQuery;
 NSTextField* field=self.pendingRemoteField;
 SlateOmniboxCard* card=self.pendingRemoteCard;
 self.pendingRemoteWords=nil; self.pendingRemoteQuery=nil; self.pendingRemoteField=nil; self.pendingRemoteCard=nil;
 if(!words || !query.length || !field) return;
 [self applyRemoteWords:words query:query field:field card:card tab:[self activeBrowserTab] profile:self.spacesManager.currentSpaceId ?: @"default"];
}
- (NSImage*)cachedOmniboxIcon:(NSString*)raw {
 NSString* host=[NSURL URLWithString:[raw containsString:@"://"] ? raw : [@"https://" stringByAppendingString:raw ?: @""]].host.lowercaseString;
 if(!host.length) return nil;
 const auto* active=model.find([self activeBrowserTab]);
 for(const auto& tab:model.tabs()) if(tab.incognito==(active && active->incognito) && [[NSURL URLWithString:Text(tab.url)].host.lowercaseString isEqual:host]) {
  NSImage* image=self.tabIcons[@(tab.id)]; if(image) return image;
 }
 return nil;
}
- (void)requestEngineSuggestions:(NSString*)query field:(NSTextField*)field card:(SlateOmniboxCard*)card {
 const TabId sourceTab=[self activeBrowserTab];
 NSString* sourceProfile=[self.spacesManager.currentSpaceId copy] ?: @"default";
 const auto* tab=model.find(sourceTab);
 BOOL privateTab=!tab || tab->incognito;
 self.pendingRemoteWords=nil; self.pendingRemoteQuery=nil; self.pendingRemoteField=nil; self.pendingRemoteCard=nil;
 if(self.summoning) { [[SlateSearchServices shared] stop]; self.engineWords=@[]; return; }
 __weak SlateDelegate* weakSelf=self; __weak NSTextField* weakField=field; __weak SlateOmniboxCard* weakCard=card;
 [[SlateSearchServices shared] suggest:query privateTab:privateTab siteActive:card.searchSite!=nil completion:^(NSArray<NSString*>* words) {
  SlateDelegate* owner=weakSelf; NSTextField* f=weakField; SlateOmniboxCard* c=weakCard;
  if(!owner || !f) return;
  // Steady rows under pointer: defer remote re-layout while user hovers the list
  if(owner.suggestStack.pointerInside) {
   owner.pendingRemoteWords=words; owner.pendingRemoteQuery=query; owner.pendingRemoteField=f; owner.pendingRemoteCard=c;
   return;
  }
  [owner applyRemoteWords:words query:query field:f card:c tab:sourceTab profile:sourceProfile];
 }];
}
- (void)fetchHomeSearchSuggestions {
 NSTextField* field=[self homeSearchField];
 if(!field.currentEditor || self.quitting) return;
 [self showSuggestionsForCard:self.homeBoard.omniboxCard query:field.stringValue];
}
- (void)fetchSuggestions {
 if(self.quitting || !self.address.currentEditor) { [self hideSuggestions]; return; }
 self.activeSearchCard=nil;
 NSString* query=self.addressEnding ? self.addressTyped : self.address.stringValue;
 if(!query.length) { [self hideSuggestions]; return; }
 [self showSuggestionList:[self localSuggestionsFor:query]];
 [self requestEngineSuggestions:query field:self.address card:nil];
}
- (void)goFromSuggestPanel:(id)sender {
 if(self.activeSearchCard) { [self submitOmniboxCard:self.activeSearchCard]; return; }
 if(self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestions.count) { [self pickSuggestion:self.suggestions[self.suggestHighlight]]; return; }
 [self navigate:nil];
}
- (void)pickSuggestion:(id)item {
 SlateSuggestion* suggestion=[item isKindOfClass:SlateSuggestion.class] ? item : nil;
 if(!suggestion) return;
 NSEventModifierFlags mods=NSApp.currentEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
 BOOL newBgTab=(mods & NSEventModifierFlagCommand)!=0 && !self.summoning;
 BOOL newFgTab=(mods & NSEventModifierFlagOption)!=0 && !self.summoning;

 if(suggestion.kind==SlateSuggestionKindCalc) {
  NSString* val=suggestion.payload[@"value"] ?: suggestion.title;
  if(val.length) {
   [NSPasteboard.generalPasteboard clearContents];
   [NSPasteboard.generalPasteboard setString:val forType:NSPasteboardTypeString];
  }
  [self.activeSearchCard setText:@"" selectAll:NO]; self.activeSearchCard.searchSite=nil;
  [self hideSuggestions]; [self dismissOmniboxOverlay]; self.summoning=NO;
  return;
 }
 if(suggestion.kind==SlateSuggestionKindCommand) {
  [self.activeSearchCard setText:@"" selectAll:NO]; self.activeSearchCard.searchSite=nil;
  [self hideSuggestions]; [self dismissOmniboxOverlay]; self.summoning=NO;
  [self runAddressCommand:suggestion.command]; return;
 }
 if(suggestion.kind==SlateSuggestionKindSite) {
  SlateOmniboxCard* card=self.activeSearchCard;
  if(!card) { [self focusAddress:nil]; card=self.omniboxOverlay.card ?: self.homeBoard.omniboxCard; }
  [card activateSite:suggestion.site restoreText:card.typedText]; self.activeSearchCard=card; return;
 }
 if(suggestion.kind==SlateSuggestionKindOpen && suggestion.tabId!=0 && !newBgTab && !newFgTab) {
  self.summoning=NO;
  [self activateTab:suggestion.tabId];
  [self hideSuggestions];
  [self dismissOmniboxOverlay];
  return;
 }
 if(!suggestion.query.length && !suggestion.payload[@"url"].length) return;
 NSString* destination=suggestion.payload[@"url"] ?: suggestion.query;
 const auto target=ResolveSearchAddress(destination.UTF8String ?: "", YES, suggestion.payload[@"url"] ? nil : self.activeSearchCard.searchSite[@"template"]);
 if(target.kind==slate::InputKind::Invalid || target.url.empty()) { NSBeep(); return; }
 const TabId previous=[self activeBrowserTab];
 const auto* source=model.find(previous);
 BOOL privateTab=source && source->incognito;
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:self.activeSearchCard.window];
 [self.activeSearchCard setText:@"" selectAll:NO];
 self.activeSearchCard.searchSite=nil;
 [self hideSuggestions];
 [self dismissOmniboxOverlay];
 if(newBgTab || newFgTab) {
  [self openUrl:Text(target.url) incognito:privateTab];
  if(newBgTab && !newFgTab && !(mods & NSEventModifierFlagShift)) [self activateTab:previous];
  return;
 }
 if(detached) {
  [self navigateDetachedTab:detached.tabId toURL:target.url];
  return;
 }
 self.address.stringValue=Text(target.url);
 self.addressDirty=YES;
 [self navigate:nil];
}
- (void)moveSuggestion:(NSInteger)delta {
 if(!self.suggestPanel.visible || !self.suggestions.count) return;
 NSMutableArray<NSNumber*>* indexes=[NSMutableArray array];
 for(NSUInteger i=0;i<self.suggestions.count;++i) if(((SlateSuggestion*)self.suggestions[i]).kind!=SlateSuggestionKindSite) [indexes addObject:@(i)];
 if(!indexes.count) return;
 NSInteger current=[indexes indexOfObject:@(self.suggestHighlight)]; if(current==NSNotFound) current=-1;
 NSInteger next=[SlateOmniboxServices walkWrapping:current count:indexes.count step:delta];
 self.suggestHighlight=next<0 ? -1 : indexes[next].integerValue;
 [self applySuggestionHighlight];
 if(self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestStack.arrangedSubviews.count) {
  NSView* row=self.suggestStack.arrangedSubviews[self.suggestHighlight]; [row scrollRectToVisible:row.bounds];
 }
}
- (void)moveSuggestionDelta:(NSInteger)delta {
 [self moveSuggestion:delta];
}
- (void)reopenClosedTab:(id)sender {
 if(self.quitting || !self.recentlyClosedTabs.count) return;
 NSDictionary* lastTab = [self.recentlyClosedTabs lastObject];
 [self.recentlyClosedTabs removeLastObject];
 NSString* lastUrl = lastTab[@"url"];
 NSUInteger targetIndex = [lastTab[@"index"] unsignedIntegerValue];
 NSString* groupId = lastTab[@"group"];
 BOOL pinned = [lastTab[@"pinned"] boolValue];

 if([lastUrl isEqualToString:@"about:blank"] || lastUrl.length == 0) {
  [self newTab:sender];
 } else {
  [self openUrl:lastUrl];
 }
 
 slate::TabId newId = [self activeBrowserTab];
 if (groupId.length > 0) {
  model.set_tab_group(newId, groupId.UTF8String);
 }
 if (pinned) {
  model.pin(newId, true);
 }
 std::vector<slate::TabId> ordered;
 for(const auto& t : model.tabs()) {
  if(t.id != newId) ordered.push_back(t.id);
 }
 if(targetIndex > ordered.size()) targetIndex = ordered.size();
 ordered.insert(ordered.begin() + targetIndex, newId);
 
 model.reorder_tabs(ordered);
 [self refresh]; [self scheduleSave];
}
- (void)selectNextTab:(id)sender {
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) {
  const NSUInteger count=window.tabIds.count; if(!count) return;
  const NSUInteger index=[window.tabIds indexOfObject:@(window.tabId)];
  [window selectTab:window.tabIds[(index+count+(1))%count].unsignedLongLongValue]; return;
 }
 const auto tabs = [self orderedIds];
 if(tabs.size() <= 1) return;
 TabId cur = model.selected();
 size_t idx = 0;
 for(size_t i = 0; i < tabs.size(); ++i) {
  if(tabs[i] == cur) { idx = i; break; }
 }
 size_t nextIdx = (idx + 1) % tabs.size();
 [self activateTab:tabs[nextIdx]];
}
- (void)selectPreviousTab:(id)sender {
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) {
  const NSUInteger count=window.tabIds.count; if(!count) return;
  const NSUInteger index=[window.tabIds indexOfObject:@(window.tabId)];
  [window selectTab:window.tabIds[(index+count+(-1))%count].unsignedLongLongValue]; return;
 }
 const auto tabs = [self orderedIds];
 if(tabs.size() <= 1) return;
 TabId cur = model.selected();
 size_t idx = 0;
 for(size_t i = 0; i < tabs.size(); ++i) {
  if(tabs[i] == cur) { idx = i; break; }
 }
 size_t prevIdx = (idx + tabs.size() - 1) % tabs.size();
 [self activateTab:tabs[prevIdx]];
}
- (void)selectLastTab:(id)sender {
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [window selectTab:window.tabIds.lastObject.unsignedLongLongValue]; return; }
 const auto tabs = [self orderedIds];
 if(tabs.empty()) return;
 [self activateTab:tabs.back()];
}
- (void)closeAllTabs:(id)sender {
 if(self.quitting) return;
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [window.window performClose:nil]; return; }
 std::vector<TabId> toClose;
 for(const auto& t : model.tabs()) {
  if(!self.detachedTabs[@(t.id)] && !model.closing(t.id)) toClose.push_back(t.id);
 }
 for(auto id : toClose) {
  [self beginClose:id reason:slate::CloseReason::Remove];
 }
}
- (void)cleanUpTabs:(id)sender {
 if(self.quitting) return;
 std::vector<TabId> toClose;
 TabId sel = model.selected();
 for(const auto& t : model.tabs()) {
  if(!t.pinned && t.id != sel && !self.detachedTabs[@(t.id)] && !model.closing(t.id)) {
   toClose.push_back(t.id);
  }
 }
 for(auto id : toClose) {
  [self beginClose:id reason:slate::CloseReason::Remove];
 }
}
- (void)copyCurrentUrl:(id)sender {
 const auto* tab = model.find([self activeBrowserTab]);
 if(!tab || tab->url.empty() || tab->url == "about:blank") return;
 NSPasteboard* pb = [NSPasteboard generalPasteboard];
 [pb clearContents];
 [pb setString:Text(tab->url) forType:NSPasteboardTypeString];
}
- (void)copyCurrentUrlAsMarkdown:(id)sender {
 const auto* tab = model.find([self activeBrowserTab]);
 if(!tab || tab->url.empty() || tab->url == "about:blank") return;
 NSString* title = tab->title.empty() ? Text(tab->url) : Text(tab->title);
 NSString* md = [NSString stringWithFormat:@"[%@](%@)", title, Text(tab->url)];
 NSPasteboard* pb = [NSPasteboard generalPasteboard];
 [pb clearContents];
 [pb setString:md forType:NSPasteboardTypeString];
}
- (void)printPage:(id)sender {
 WKWebView* webView = [self webViewForTab:[self activeBrowserTab]];
 if(webView) {
  NSPrintInfo* printInfo = [NSPrintInfo sharedPrintInfo];
  NSPrintOperation* printOp = [webView printOperationWithPrintInfo:printInfo];
  printOp.showsPrintPanel = YES;
  printOp.showsProgressPanel = YES;
  if(self.window) {
   [printOp runOperationModalForWindow:(NSApp.mainWindow ?: self.window) delegate:nil didRunSelector:nil contextInfo:nil];
  } else {
   [printOp runOperation];
  }
  return;
 }
 auto it = runtimes.find([self activeBrowserTab]);
 if(it != runtimes.end() && it->second.engine) {
  it->second.engine->execute_script("window.print();");
 }
}
- (void)sharePage:(id)sender {
 const auto* tab = model.find([self activeBrowserTab]);
 if(!tab || tab->url.empty() || tab->url == "about:blank") return;
 NSURL* url = [NSURL URLWithString:Text(tab->url)];
 if(!url) return;

 NSView* view = nil;
 NSRect anchor = NSZeroRect;

 if([sender isKindOfClass:[NSView class]]) {
  view = (NSView*)sender;
  anchor = view.bounds;
 } else {
  view = [self currentWebView] ?: self.content;
  if(!view) return;
  const CGFloat inset = 12.0;
  const CGFloat y = view.isFlipped ? inset : (NSMaxY(view.bounds) - inset);
  anchor = NSMakeRect(NSMaxX(view.bounds) - inset, y, 1, 1);
 }

 NSSharingServicePicker* picker = [[NSSharingServicePicker alloc] initWithItems:@[url]];
 [picker showRelativeToRect:anchor ofView:view preferredEdge:view.isFlipped ? NSRectEdgeMaxY : NSRectEdgeMinY];
}
- (SlateFindBar*)ensureFindBar {
 if(!self.findBar) {
  self.findBar = [[SlateFindBar alloc] initWithOwner:self];
 }
 return self.findBar;
}

- (IBAction)findInPage:(id)sender {
 WKWebView* webView = [self webViewForTab:[self activeBrowserTab]];
 if(!webView) return;

 SlateFindBar* bar = [self ensureFindBar];
 [bar syncWithWebView:webView];

 [webView evaluateJavaScript:@"window.getSelection() ? window.getSelection().toString() : ''" completionHandler:^(id result, NSError* error) {
  NSString* sel = (NSString*)result;
  NSString* query = (sel && [sel isKindOfClass:[NSString class]] && sel.length > 0) ? sel : nil;
  dispatch_async(dispatch_get_main_queue(), ^{
   if(webView!=[self webViewForTab:[self activeBrowserTab]]) return;
   SlateDetachedTabWindow* window=[self activeDetachedWindow];
   [bar showInView:window ? window.pageContainer : self.content initialQuery:query];
  });
 }];
}

- (IBAction)findNext:(id)sender {
 if(self.findBar && self.findBar.isVisible) {
  [self.findBar findNext];
 } else {
  [self findInPage:sender];
 }
}

- (IBAction)findPrevious:(id)sender {
 if(self.findBar && self.findBar.isVisible) {
  [self.findBar findPrevious];
 } else {
  [self findInPage:sender];
 }
}

- (IBAction)useSelectionForFind:(id)sender {
 WKWebView* webView = [self webViewForTab:[self activeBrowserTab]];
 if(!webView) return;
 SlateFindBar* bar = [self ensureFindBar];
 [bar syncWithWebView:webView];
 [webView evaluateJavaScript:@"window.getSelection() ? window.getSelection().toString() : ''" completionHandler:^(id result, NSError* error) {
  NSString* sel = (NSString*)result;
  if(sel && [sel isKindOfClass:[NSString class]] && sel.length > 0) {
   dispatch_async(dispatch_get_main_queue(), ^{
    if(webView!=[self webViewForTab:[self activeBrowserTab]]) return;
    bar.lastQuery = sel;
    if(bar.isVisible) {
     bar.searchField.stringValue = sel;
     [bar performSearchWithQuery:sel];
    }
   });
  }
 }];
}
- (void)viewSource:(id)sender {
 const auto* tab = model.find([self activeBrowserTab]);
 if(!tab || tab->url.empty() || tab->url == "about:blank") return;
 NSString* vsUrl = [NSString stringWithFormat:@"view-source:%@", Text(tab->url)];
 [self openUrl:vsUrl];
}
- (void)inspectElement:(id)sender {
 (void)sender;
 SlateInspectorPanel* panel = [SlateInspectorPanel sharedPanel];
 if(panel.isVisible) {
  [panel dismissPanel];
  return;
 }
 __weak SlateDelegate* weakSelf = self;
 panel.onEvaluateJS = ^(NSString* script, void (^completion)(id, NSError*)) {
  SlateDelegate* strongSelf = weakSelf;
  if(!strongSelf) { if(completion) completion(nil, nil); return; }
  auto it = runtimes.find([strongSelf activeBrowserTab]);
  if(it == runtimes.end() || !it->second.host) { if(completion) completion(nil, nil); return; }
  WKWebView* wv = nil;
  for(NSView* sub in it->second.host.subviews) {
   if([sub isKindOfClass:WKWebView.class]) { wv = (WKWebView*)sub; break; }
  }
  if(!wv) { if(completion) completion(nil, nil); return; }
  [wv evaluateJavaScript:script completionHandler:^(id res, NSError* err) {
   if(completion) completion(res, err);
  }];
 };
 panel.onOpenNativeWebKitInspector = ^{
  SlateDelegate* strongSelf = weakSelf;
  if(!strongSelf) return;
  auto it = runtimes.find([strongSelf activeBrowserTab]);
  if(it != runtimes.end() && it->second.engine) {
   it->second.engine->inspect_element();
  }
 };
 const BOOL dark = (self.themeMode == 2) || (self.themeMode == 0 && [[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]] isEqualToString:NSAppearanceNameDarkAqua]);
 NSColor* surface = ChromeAccent([self effectiveAccentId], [self effectiveAccentHex], dark);
 NSColor* accent = SplitAccentBorderColor([self effectiveAccentId], [self effectiveAccentHex], dark);
 [panel showAttachedToWindow:self.window surfaceColor:surface accentColor:accent dark:dark];
}
- (SlateDetachedTabWindow*)activeDetachedWindow {
 NSWindow* window=self.actionWindow ?: NSApp.keyWindow;
 if(window==self.window) return nil;
 return [self detachedTabForWindow:window] ?: [self detachedTabForWindow:NSApp.mainWindow];
}
- (void)openNewWindowWithUrl:(NSString*)url {
 if(self.quitting) return;
 try {
  const TabId mainSelection=model.selected();
  const TabId identifier=model.add((url.length ? url : @"about:blank").UTF8String);
  if(mainSelection) model.select(mainSelection);
  [self tearOffTab:identifier atScreenPoint:NSMakePoint(NSMidX(self.window.frame),NSMidY(self.window.frame))];
 } catch(const std::exception&) { NSBeep(); }
}
- (TabId)addTabInWindow:(SlateDetachedTabWindow*)window url:(const std::string&)url incognito:(BOOL)incognito {
 if(self.quitting || window.closingWindow || !window.window) return 0;
 try {
  const TabId mainSelection=model.selected();
  const TabId identifier=model.add(url,incognito);
  if(mainSelection) model.select(mainSelection);
  self.detachedTabs[@(identifier)]=window;
  [window.tabIds addObject:@(identifier)];
  [window selectTab:identifier];
  [self refresh]; [self scheduleSave];
  return identifier;
 } catch(const std::exception&) { NSBeep(); return 0; }
}
- (void)ensureDetachedRuntime:(TabId)identifier {
 if(runtimes.contains(identifier) || model.closing(identifier)) return;
 SlateDetachedTabWindow* controller=self.detachedTabs[@(identifier)];
 const auto* tab=model.find(identifier);
 if(!controller || !tab || tab->url=="about:blank") return;
 [self ensureRuntimeForTab:identifier];
 if(auto it=runtimes.find(identifier);it!=runtimes.end()) {
  [it->second.host removeFromSuperview];
  [controller.pageContainer addSubview:it->second.host];
  it->second.host.frame=WebFillRect(controller.pageContainer);
  it->second.host.hidden=(controller.tabId!=identifier);
 }
 [self presentWorkspacePages];
}
- (void)repairMainSelectionAfterMoving:(TabId)identifier survivor:(TabId)survivor {
 if(model.selected()!=identifier) { [self presentWorkspacePages]; return; }
 TabId replacement=0;
 if(survivor && !self.detachedTabs[@(survivor)]) replacement=survivor;
 if(!replacement) for(const auto& candidate:model.tabs())
  if(candidate.id!=identifier && !self.detachedTabs[@(candidate.id)] && !model.closing(candidate.id)) { replacement=candidate.id; break; }
 if(!replacement) replacement=model.add("about:blank");
 [self activateTab:replacement];
}
- (BOOL)moveTab:(TabId)identifier toWindow:(SlateDetachedTabWindow*)target before:(TabId)before {
 if(self.quitting || !model.find(identifier) || model.closing(identifier) || target.closingWindow) return NO;
 SlateDetachedTabWindow* source=self.detachedTabs[@(identifier)];
 if(source==target) {
  if(!target) return NO;
  [target.tabIds removeObject:@(identifier)];
  NSUInteger index=before ? [target.tabIds indexOfObject:@(before)] : NSNotFound;
  [target.tabIds insertObject:@(identifier) atIndex:index==NSNotFound ? target.tabIds.count : index];
  [target selectTab:identifier]; [self scheduleSave]; return YES;
 }
 const TabId survivor=workspace.remove(identifier);
 [self.zoomIndicator dismiss];
 [self.detachedTabs removeObjectForKey:@(identifier)];
 if(auto it=runtimes.find(identifier);it!=runtimes.end()) [it->second.host removeFromSuperview];
 if(source) [source removeTab:identifier];
 if(target) {
  [target.tabIds removeObject:@(identifier)];
  NSUInteger index=before ? [target.tabIds indexOfObject:@(before)] : NSNotFound;
  [target.tabIds insertObject:@(identifier) atIndex:index==NSNotFound ? target.tabIds.count : index];
  self.detachedTabs[@(identifier)]=target;
  [self repairMainSelectionAfterMoving:identifier survivor:survivor];
  [target selectTab:identifier];
  [target.window makeKeyAndOrderFront:nil];
 } else {
  if(auto it=runtimes.find(identifier);it!=runtimes.end()) {
   [self.content addSubview:it->second.host positioned:NSWindowBelow relativeTo:self.homeView];
   it->second.host.frame=WebFillRect(self.content); it->second.host.hidden=NO;
  }
  if(before && before!=identifier) model.move_tab_before(identifier,before);
  else model.move_tab_before(identifier,0);
  [self.window makeKeyAndOrderFront:nil];
  [self activateTab:identifier];
 }
 self.tabListSignature=nil; self.tabStripIdentity=nil;
 [self refresh]; [self scheduleSave];
 return YES;
}
- (BOOL)extractSplitTab:(TabId)identifier before:(TabId)before {
 const auto pair=workspace.pair_for(identifier);
 if(!pair || (before && pair->contains(before))) return NO;
 workspace.remove(identifier);
 model.move_tab_before(identifier,before);
 self.displayedSplitLeft=0; self.displayedSplitRight=0;
 [self hideSplitDrag]; [self activateTab:identifier];
 [self refresh]; [self scheduleSave]; return YES;
}
- (BOOL)dropTab:(TabId)identifier atScreenPoint:(NSPoint)point {
 if(!model.find(identifier) || self.quitting || model.closing(identifier)) return NO;
 SlateDetachedTabWindow* source=self.detachedTabs[@(identifier)];
 for(NSWindow* window in NSApp.orderedWindows) {
  SlateDetachedTabWindow* target=[self detachedTabForWindow:window];
  if(window!=self.window && !target) continue;
  if(!window.visible || window.miniaturized || !NSPointInRect(point,window.frame)) continue;
  // Only the front browser window under the pointer may accept a drop.
  NSView* bar=target ? target.tabScroll : (self.verticalTabs ? self.sidebar : self.tabCluster);
  const NSRect frame=[window convertRectToScreen:[bar convertRect:bar.bounds toView:nil]];
  if(bar.hiddenOrHasHiddenAncestor || !NSPointInRect(point,NSInsetRect(frame,-8,-8))) return NO;
  if(target) return [self moveTab:identifier toWindow:target before:[target insertionBeforeAtScreenPoint:point excluding:identifier]];
  TabId before=0, stripMarker=0;
  if(!source && workspace.member(identifier)) {
   const auto pair=workspace.pair_for(identifier);
   for(NSView* view in self.tabPills.arrangedSubviews) {
    if(![view isKindOfClass:SlateTabPill.class]) continue;
    NSRect actual=[window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
    if(!view.hiddenOrHasHiddenAncestor && NSPointInRect(point,actual)) {
     stripMarker=((SlateTabPill*)view).tabId;
     if(pair->contains(stripMarker)) return NO;
    }
   }
  }
  if(self.verticalTabs) {
   const NSPoint local=[self.tabList convertPoint:[window convertPointFromScreen:point] fromView:nil];
   const NSInteger row=[self.tabList rowAtPoint:local];
   before=[self sidebarTabAtRow:row];
  } else for(NSView* view in self.tabPills.arrangedSubviews) {
   if(![view isKindOfClass:SlateTabPill.class]) continue;
   const NSRect tabFrame=[window convertRectToScreen:[view convertRect:view.bounds toView:nil]];
   if(point.x<NSMidX(tabFrame)) { before=((SlateTabPill*)view).tabId; break; }
  }
  if(stripMarker) before=stripMarker;
  if(!source) return [self extractSplitTab:identifier before:before];
  return [self moveTab:identifier toWindow:nil before:before];
 }
 return NO;
}
- (void)tearOffTab:(TabId)identifier atScreenPoint:(NSPoint)point {
 if(!model.find(identifier) || self.quitting || model.closing(identifier)) return;
 SlateDetachedTabWindow* source=self.detachedTabs[@(identifier)];
 if(source && source.tabIds.count==1) {
  [source.window setFrameTopLeftPoint:NSMakePoint(point.x-120,point.y+22)];
  [source.window makeKeyAndOrderFront:nil]; return;
 }
 SlateDetachedTabWindow* target=[[SlateDetachedTabWindow alloc] initWithOwner:self tab:identifier atScreenPoint:point];
 if(![self moveTab:identifier toWindow:target before:0]) [target dismissWithoutClosingTab];
}
- (SlateDetachedTabWindow*)detachedTabForWindow:(NSWindow*)window {
 if(!window) return nil;
 for(SlateDetachedTabWindow* detached in self.detachedTabs.allValues)
  if(detached.window==window) return detached;
 return nil;
}
- (BOOL)routeDetachedTabEvent:(NSEvent*)event {
 SlateDetachedTabWindow* window=[self detachedTabForWindow:event.window];
 if(!window || window.closingWindow) return NO;
 const NSPoint viewport=[window.tabScroll convertPoint:event.locationInWindow fromView:nil];
 if(!NSPointInRect(viewport,window.tabScroll.bounds)) return NO;
 const NSPoint point=[window.tabCanvas convertPoint:event.locationInWindow fromView:nil];
 for(NSNumber* key in window.tabIds) {
  SlateDetachedTabPill* pill=window.tabPills[key];
  if(!NSPointInRect(point,pill.frame)) continue;
  if(event.type==NSEventTypeRightMouseDown) [pill rightMouseDown:event];
  else {
   NSPoint close=[pill.closeButton convertPoint:event.locationInWindow fromView:nil];
   if(!pill.closeButton.hidden && NSPointInRect(close,pill.closeButton.bounds)) [pill.closeButton mouseDown:event];
   else [pill mouseDown:event];
  }
  return YES;
 }
 if(event.type==NSEventTypeLeftMouseDown && NSPointInRect(point,window.addButton.frame)) {
  [window.addButton performClick:nil]; return YES;
 }
 return NO;
}
- (void)observeDetachedPageEvent:(NSEvent*)event {
 SlateDetachedTabWindow* window=[self detachedTabForWindow:event.window];
 if(!window || !model.live(window.tabId)) return;
 BOOL interacts=NO;
 if(event.type==NSEventTypeLeftMouseDown || event.type==NSEventTypeRightMouseDown)
  interacts=NSPointInRect([window.pageContainer convertPoint:event.locationInWindow fromView:nil],window.pageContainer.bounds);
 else if(event.type==NSEventTypeKeyDown && !(event.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagControl))) {
  id responder=event.window.firstResponder;
  interacts=[responder isKindOfClass:NSView.class] && [(NSView*)responder isDescendantOf:window.pageContainer];
 }
 if(interacts) model.note_interaction(window.tabId);
}
- (BOOL)handleDetachedKeyEvent:(NSEvent*)event {
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:event.window];
 if(!detached) return NO;
 const NSEventModifierFlags flags=event.modifierFlags&NSEventModifierFlagDeviceIndependentFlagsMask;
 if((flags&NSEventModifierFlagControl) && event.keyCode==48) { [self startTabSwitcher:event]; return YES; }
 if(!(flags&NSEventModifierFlagCommand) || (flags&(NSEventModifierFlagOption|NSEventModifierFlagControl))) return NO;
 if(event.keyCode==13) { // ⌘W closes a tab; ⌘⇧W closes the window's tabs.
  if(flags&NSEventModifierFlagShift) [detached.window performClose:nil];
  else [self closeTabWithId:detached.tabId];
  return YES;
 }
 if(event.keyCode==17 && !(flags&NSEventModifierFlagShift)) { [detached newTab:nil]; return YES; }
 if(event.keyCode==37) { [detached focusAddress]; return YES; }
 if(event.keyCode==15 && !(flags&NSEventModifierFlagShift)) { [detached reload:nil]; return YES; }
 id responder=event.window.firstResponder;
 const BOOL editing=[responder isKindOfClass:NSTextView.class] || [responder isKindOfClass:NSTextField.class];
 if(!editing && event.keyCode==123) { [detached goBack:nil]; return YES; }
 if(!editing && event.keyCode==124) { [detached goForward:nil]; return YES; }
 const BOOL basicEdit=event.keyCode==0 || event.keyCode==6 || event.keyCode==7 || event.keyCode==8 || event.keyCode==9;
 if(!editing || !basicEdit) return [NSApp.mainMenu performKeyEquivalent:event];
 return NO;
}
- (void)navigateDetachedTab:(TabId)identifier toURL:(const std::string&)url {
 SlateDetachedTabWindow* window=self.detachedTabs[@(identifier)];
 if(!window || url.empty()) return;
 if(auto it=runtimes.find(identifier);it!=runtimes.end() && it->second.engine) {
  it->second.engine->navigate(url); return;
 }
 model.update(identifier,url,{});
 [window selectTab:identifier];
 [self refresh]; [self scheduleSave];
}
- (BOOL)reattachTab:(TabId)identifier atScreenPoint:(NSPoint)point {
 if(!self.detachedTabs[@(identifier)]) return NO;
 if(!NSEqualPoints(point,NSZeroPoint)) return [self dropTab:identifier atScreenPoint:point];
 return [self moveTab:identifier toWindow:nil before:0];
}
- (void)reattachAllDetachedTabs {
 for(NSNumber* identifier in [self.detachedTabs.allKeys copy])
  [self reattachTab:identifier.unsignedLongLongValue atScreenPoint:NSZeroPoint];
}

- (SlateTabPill*)pillViewForTabId:(TabId)tabId {
 for (NSView* view in self.tabPills.arrangedSubviews) {
  if ([view isKindOfClass:SlateTabPill.class] && ((SlateTabPill*)view).tabId == tabId) {
   return (SlateTabPill*)view;
  }
 }
 return nil;
}
- (TabId)splitTargetTabAtWindowPoint:(NSPoint)windowPoint excluding:(TabId)source side:(slate::SplitSide*)side {
 return 0;
}

- (void)dragMoveTab:(TabId)tabId toPoint:(NSPoint)localPoint {
 if (!tabId || workspace.member(tabId)) return;
 const auto* draggedTab = model.find(tabId);
 if (!draggedTab) return;
 const BOOL draggedPinned = draggedTab->pinned;
 const std::string draggedGroup = draggedTab->group_id;
 SlateTabPill* draggedPill = [self pillViewForTabId:tabId];
 const CGFloat draggedCenterX = draggedPill
  ? NSMidX([self.tabCluster convertRect:draggedPill.frame fromView:draggedPill.superview])
  : localPoint.x;

 NSArray<NSView*>* views = self.tabPills.arrangedSubviews;
 for (NSView* view in views) {
  if ([view isKindOfClass:SlateTabGroupPill.class]) {
   if (draggedPinned) continue;
   SlateTabGroupPill* gPill = (SlateTabGroupPill*)view;
   NSRect gFrame = [self.tabCluster convertRect:gPill.frame fromView:gPill.superview];
   if (!NSPointInRect(localPoint, NSInsetRect(gFrame, -2, -4))) continue;
   const std::string targetGid = gPill.groupId.UTF8String ?: "";
   if (targetGid.empty()) continue;
   if (draggedGroup != targetGid) {
    // Dragging an unpinned tab onto a group pill adds it to that group and expands it.
    model.set_tab_group(tabId, targetGid);
    model.place_group_contiguous(targetGid);
    model.set_group_collapsed(targetGid, false);
    [self rebuildTabStrip];
    [self scheduleSave];
    return;
   }
   // Dragging a grouped tab left past its own group pill pulls it out in front of the group.
   if (localPoint.x < NSMinX(gFrame) + 8.0) {
    TabId firstInGroup = 0;
    for (const auto& t : model.tabs()) {
     if (!t.pinned && !self.detachedTabs[@(t.id)] && t.group_id == targetGid && t.id != tabId) {
      firstInGroup = t.id;
      break;
     }
    }
    model.set_tab_group(tabId, "");
    if (firstInGroup) model.move_tab_before(tabId, firstInGroup);
    [self rebuildTabStrip];
    [self scheduleSave];
    return;
   }
   continue;
  }

  if (![view isKindOfClass:SlateTabPill.class]) continue;
  SlateTabPill* pill = (SlateTabPill*)view;
  if (pill.tabId == tabId) continue;

  NSRect pillFrame = [self.tabCluster convertRect:pill.frame fromView:pill.superview];
  if (NSPointInRect(localPoint, NSInsetRect(pillFrame, -4, -4))) {
   const auto* targetTab = model.find(pill.tabId);
   if (!targetTab) return;
   if (draggedPinned != targetTab->pinned) continue;
   const std::string targetGroup = targetTab->group_id;

   if (localPoint.x > draggedCenterX) {
    TabId nextTabId = 0;
    BOOL foundTarget = NO;
    for (TabId tid : [self orderedIds]) {
     if (foundTarget && tid != tabId) {
      nextTabId = tid;
      break;
     }
     if (tid == pill.tabId) foundTarget = YES;
    }
    model.move_tab_before(tabId, nextTabId);
   } else {
    model.move_tab_before(tabId, pill.tabId);
   }

   if (!draggedPinned) {
    if (!targetGroup.empty() && draggedGroup != targetGroup) {
     model.set_tab_group(tabId, targetGroup);
     model.place_group_contiguous(targetGroup);
    } else if (targetGroup.empty() && !draggedGroup.empty()) {
     model.set_tab_group(tabId, "");
    }
   }
   [self rebuildTabStrip];
   [self scheduleSave];
   return;
  }
 }

 // Pulling a grouped tab past the right edge of the strip ungroups it cleanly at the end.
 if (!draggedPinned && !draggedGroup.empty() && views.count > 0) {
  NSView* lastView = views.lastObject;
  NSRect lastFrame = [self.tabCluster convertRect:lastView.frame fromView:lastView.superview];
  if (localPoint.x > NSMaxX(lastFrame) + 8.0) {
   model.set_tab_group(tabId, "");
   model.move_tab_before(tabId, 0);
   [self rebuildTabStrip];
   [self scheduleSave];
  }
 }
}

- (void)dragMoveGroup:(NSString*)groupId toPoint:(NSPoint)localPoint {
 if (!groupId.length) return;
 const std::string gid = groupId.UTF8String;
 if (!model.find_group(gid)) return;

 NSArray<NSView*>* views = self.tabPills.arrangedSubviews;
 SlateTabGroupPill* draggedPill = nil;
 for (NSView* view in views) {
  if ([view isKindOfClass:SlateTabGroupPill.class] && [((SlateTabGroupPill*)view).groupId isEqualToString:groupId]) {
   draggedPill = (SlateTabGroupPill*)view;
   break;
  }
 }
 if (!draggedPill) return;
 const CGFloat draggedCenterX = NSMidX([self.tabCluster convertRect:draggedPill.frame fromView:draggedPill.superview]);

 const auto ordered = [self orderedIds];
 auto firstTabOfGroup = [&](const std::string& g) -> TabId {
  for (TabId tid : ordered) {
   const auto* t = model.find(tid);
   if (t && !t->pinned && t->group_id == g) return tid;
  }
  return 0;
 };
 auto tabAfterGroup = [&](const std::string& g) -> TabId {
  BOOL seenGroup = NO;
  for (TabId tid : ordered) {
   const auto* t = model.find(tid);
   if (!t || t->pinned) continue;
   if (t->group_id == g) { seenGroup = YES; continue; }
   if (seenGroup && t->group_id != gid) return tid;
  }
  return 0;
 };

 for (NSView* view in views) {
  if ([view isKindOfClass:SlateTabGroupPill.class]) {
   SlateTabGroupPill* other = (SlateTabGroupPill*)view;
   if ([other.groupId isEqualToString:groupId]) continue;
   NSRect frame = [self.tabCluster convertRect:other.frame fromView:other.superview];
   if (!NSPointInRect(localPoint, NSInsetRect(frame, -4, -4))) continue;
   const std::string otherGid = other.groupId.UTF8String ?: "";
   const TabId beforeId = (localPoint.x > draggedCenterX) ? tabAfterGroup(otherGid) : firstTabOfGroup(otherGid);
   if (model.move_group_before(gid, beforeId)) {
    [self rebuildTabStrip];
    [self scheduleSave];
   }
   return;
  }
  if ([view isKindOfClass:SlateTabPill.class]) {
   SlateTabPill* pill = (SlateTabPill*)view;
   const auto* targetTab = model.find(pill.tabId);
   if (!targetTab || targetTab->pinned || targetTab->group_id == gid) continue;
   NSRect frame = [self.tabCluster convertRect:pill.frame fromView:pill.superview];
   if (!NSPointInRect(localPoint, NSInsetRect(frame, -4, -4))) continue;
   TabId beforeId = 0;
   if (!targetTab->group_id.empty()) {
    beforeId = (localPoint.x > draggedCenterX) ? tabAfterGroup(targetTab->group_id) : firstTabOfGroup(targetTab->group_id);
   } else if (localPoint.x > draggedCenterX) {
    BOOL found = NO;
    for (TabId tid : ordered) {
     if (found) {
      const auto* nt = model.find(tid);
      if (nt && nt->group_id != gid) { beforeId = tid; break; }
     }
     if (tid == pill.tabId) found = YES;
    }
   } else {
    beforeId = pill.tabId;
   }
   if (model.move_group_before(gid, beforeId)) {
    [self rebuildTabStrip];
    [self scheduleSave];
   }
   return;
  }
 }
}

- (void)newWindow:(id)sender {
 [self openNewWindowWithUrl:@"about:blank"];
}
- (void)newIncognitoWindow:(id)sender {
 [self newIncognitoTab:sender];
}
// Cmd+1–9: switch to the N-th visible tab in the sidebar (Cmd+9: switch to last tab)
- (void)selectTabAtIndex:(NSMenuItem*)sender {
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) {
  const NSInteger index=sender.tag==9 ? window.tabIds.count-1 : sender.tag-1;
  if(index>=0 && index<(NSInteger)window.tabIds.count) [window selectTab:window.tabIds[index].unsignedLongLongValue];
  return;
 }
 if(sender.tag == 9) {
  [self selectLastTab:nil];
  return;
 }
 const NSInteger targetIndex=sender.tag-1; // tag is 1..8
 if(targetIndex<0) return;
 const auto rows=[self sidebarRows];
 NSInteger tabCount=0;
 for(const auto& row:rows) {
  if(row.kind==SideRow::Kind::Tab) {
   if(tabCount==targetIndex) { [self activateTab:row.tab]; return; }
   tabCount++;
  }
 }
}
- (void)showExtensions:(id)sender {
 (void)sender;
 [[SlateSettingsPanel sharedPanel] showForSlateDelegate:self selectedPage:@"extensions"];
}
- (void)rebuildExtensionButtons {
 // Extensions are managed exclusively inside Settings -> Extensions to keep the browser toolbar clean.
 if(!self.extensionsStack) return;
 for(NSView* v in [self.extensionsStack.arrangedSubviews copy]) {
  [self.extensionsStack removeArrangedSubview:v];
  [v removeFromSuperview];
 }
 [self.extensionButtons removeAllObjects];
 self.extensionsStack.hidden = YES;
}
- (void)extensionToolbarButtonClicked:(NSButton*)sender {
 if(!sender.identifier.length) return;
 [[SlateExtensionsManager sharedManager] performActionForExtensionId:sender.identifier anchorView:sender];
}
- (void)extensionMenuOpenSidePanel:(NSMenuItem*)sender {
 NSString* extId = sender.representedObject;
 if(extId.length) [[SlateExtensionsManager sharedManager] openSidePanelForExtensionId:extId path:nil];
}
- (void)extensionMenuOpenOptions:(NSMenuItem*)sender {
 NSString* extId = sender.representedObject;
 if(extId.length) [[SlateExtensionsManager sharedManager] openOptionsPageForExtensionId:extId];
}
- (void)extensionMenuRemove:(NSMenuItem*)sender {
 NSString* extId = sender.representedObject;
 if(extId.length) [[SlateExtensionsManager sharedManager] removeExtensionId:extId];
}
- (void)extensionMenuOpenPopup:(NSMenuItem*)sender {
 NSString* extId = sender.representedObject;
 if(extId.length) [[SlateExtensionsManager sharedManager] performActionForExtensionId:extId anchorView:self.shieldsButton];
}
- (void)extensionMenuToggleGlobal:(id)sender {
 (void)sender;
 SlateExtensionsManager* mgr = [SlateExtensionsManager sharedManager];
 mgr.globalEnabled = !mgr.globalEnabled;
}
- (void)extensionMenuToggleEnabled:(NSMenuItem*)sender {
 NSString* extId = sender.representedObject;
 if(!extId.length) return;
 SlateExtensionsManager* mgr = [SlateExtensionsManager sharedManager];
 for(SlateExtensionRecord* rec in mgr.extensions) {
  if([rec.identifier isEqualToString:extId]) {
   [mgr setExtensionId:extId enabled:!rec.enabled];
   break;
  }
 }
}
- (void)extensionMenuTogglePrivate:(NSMenuItem*)sender {
 NSString* extId = sender.representedObject;
 if(!extId.length) return;
 SlateExtensionsManager* mgr = [SlateExtensionsManager sharedManager];
 for(SlateExtensionRecord* rec in mgr.extensions) {
  if([rec.identifier isEqualToString:extId]) {
   [mgr setExtensionId:extId allowInPrivate:!rec.allowInPrivate];
   break;
  }
 }
}
- (void)extensionMenuAllowOnSite:(NSMenuItem*)sender {
 NSDictionary* info = sender.representedObject;
 NSString* extId = info[@"id"]; NSString* host = info[@"host"];
 if(extId.length && host.length) {
  [[SlateExtensionsManager sharedManager] setExtensionId:extId allowed:YES onHost:host];
  [self reload:nil];
 }
}
- (void)extensionMenuDenyOnSite:(NSMenuItem*)sender {
 NSDictionary* info = sender.representedObject;
 NSString* extId = info[@"id"]; NSString* host = info[@"host"];
 if(extId.length && host.length) {
  [[SlateExtensionsManager sharedManager] setExtensionId:extId allowed:NO onHost:host];
  [self reload:nil];
 }
}
- (void)populateExtensionsMenu:(NSMenu*)menu {
 [menu removeAllItems];
 SlateExtensionsManager* mgr = [SlateExtensionsManager sharedManager];
 const BOOL globalOn = mgr.globalEnabled;

 NSMenuItem* master = [menu addItemWithTitle:@"Enable Chrome Extensions" action:@selector(extensionMenuToggleGlobal:) keyEquivalent:@""];
 master.target = self;
 master.state = globalOn ? NSControlStateValueOn : NSControlStateValueOff;

 NSMenuItem* manage = [menu addItemWithTitle:@"Manage Extensions…" action:@selector(showExtensions:) keyEquivalent:@""];
 manage.target = self;

 NSArray<SlateExtensionRecord*>* list = mgr.extensions;
 [menu addItem:[NSMenuItem separatorItem]];
 if(list.count == 0) {
  NSMenuItem* none = [menu addItemWithTitle:@"No Extensions Installed" action:nil keyEquivalent:@""];
  none.enabled = NO;
  return;
 }

 const auto activeHostStr = [self currentPageHost];
 NSString* activeHost = (activeHostStr.size() && activeHostStr != "about:blank")
  ? [NSString stringWithUTF8String:activeHostStr.c_str()] : nil;

 for(SlateExtensionRecord* rec in list) {
  NSString* badge = (globalOn && rec.enabled) ? [mgr actionBadgeForExtensionId:rec.identifier] : nil;
  NSString* title = rec.name ?: @"Extension";
  if(badge.length) title = [NSString stringWithFormat:@"%@ (%@)", title, badge];
  else if(!rec.enabled || !globalOn) title = [NSString stringWithFormat:@"%@ (Off)", title];

  NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
  NSImage* img = [mgr actionIconForExtensionId:rec.identifier size:CGSizeMake(16, 16)]
    ?: [NSImage imageWithSystemSymbolName:@"puzzlepiece.extension" accessibilityDescription:rec.name];
  if(img) {
   NSImage* copy = [img copy];
   copy.size = NSMakeSize(16, 16);
   item.image = copy;
  }

  NSMenu* sub = [[NSMenu alloc] initWithTitle:rec.name ?: @"Extension"];
  if(globalOn && rec.enabled) {
   NSMenuItem* openPop = [sub addItemWithTitle:@"Open Popup" action:@selector(extensionMenuOpenPopup:) keyEquivalent:@""];
   openPop.target = self; openPop.representedObject = rec.identifier;
   if(rec.sidePanelPath.length) {
    NSMenuItem* sp = [sub addItemWithTitle:@"Open Side Panel" action:@selector(extensionMenuOpenSidePanel:) keyEquivalent:@""];
    sp.target = self; sp.representedObject = rec.identifier;
   }
   if(rec.hasOptionsPage) {
    NSMenuItem* opt = [sub addItemWithTitle:@"Options…" action:@selector(extensionMenuOpenOptions:) keyEquivalent:@""];
    opt.target = self; opt.representedObject = rec.identifier;
   }
   if(activeHost.length) {
    [sub addItem:[NSMenuItem separatorItem]];
    BOOL allowed = [mgr extensionId:rec.identifier isAllowedOnHost:activeHost];
    NSDictionary* info = @{@"id": rec.identifier, @"host": activeHost};
    NSMenuItem* allowItem = [sub addItemWithTitle:[NSString stringWithFormat:@"Allow on %@", activeHost]
                                           action:@selector(extensionMenuAllowOnSite:)
                                    keyEquivalent:@""];
    allowItem.target = self; allowItem.representedObject = info;
    allowItem.state = allowed ? NSControlStateValueOn : NSControlStateValueOff;

    NSMenuItem* denyItem = [sub addItemWithTitle:[NSString stringWithFormat:@"Don’t Allow on %@", activeHost]
                                          action:@selector(extensionMenuDenyOnSite:)
                                   keyEquivalent:@""];
    denyItem.target = self; denyItem.representedObject = info;
    denyItem.state = !allowed ? NSControlStateValueOn : NSControlStateValueOff;
   }
   [sub addItem:[NSMenuItem separatorItem]];
  }

  NSMenuItem* enItem = [sub addItemWithTitle:@"Enabled" action:@selector(extensionMenuToggleEnabled:) keyEquivalent:@""];
  enItem.target = self; enItem.representedObject = rec.identifier;
  enItem.state = rec.enabled ? NSControlStateValueOn : NSControlStateValueOff;

  NSMenuItem* privItem = [sub addItemWithTitle:@"Allow in Incognito" action:@selector(extensionMenuTogglePrivate:) keyEquivalent:@""];
  privItem.target = self; privItem.representedObject = rec.identifier;
  privItem.state = rec.allowInPrivate ? NSControlStateValueOn : NSControlStateValueOff;

  [sub addItem:[NSMenuItem separatorItem]];
  NSMenuItem* remItem = [sub addItemWithTitle:@"Remove Extension" action:@selector(extensionMenuRemove:) keyEquivalent:@""];
  remItem.target = self; remItem.representedObject = rec.identifier;

  item.submenu = sub;
  [menu addItem:item];
 }
}
#pragma mark - SlateExtensionHostDelegate
- (NSWindow*)extensionHostWindow { return self.window; }
- (NSArray<NSNumber*>*)extensionHostTabIds {
 NSMutableArray<NSNumber*>* ids = [NSMutableArray array];
 for(const auto& tab : model.tabs()) [ids addObject:@(tab.id)];
 return ids;
}
- (uint64_t)extensionHostSelectedTabId { return model.selected(); }
- (WKWebView*)extensionHostWebViewForTabId:(uint64_t)tabId {
 auto it = runtimes.find(tabId);
 if(it == runtimes.end() || !it->second.host) return nil;
 for(NSView* sub in it->second.host.subviews) {
  if([sub isKindOfClass:WKWebView.class]) return (WKWebView*)sub;
 }
 return nil;
}
- (NSString*)extensionHostTitleForTabId:(uint64_t)tabId {
 const auto* tab = model.find(tabId);
 return tab ? Text(tab->title) : nil;
}
- (NSURL*)extensionHostURLForTabId:(uint64_t)tabId {
 const auto* tab = model.find(tabId);
 if(!tab || tab->url.empty()) return nil;
 return [NSURL URLWithString:Text(tab->url)];
}
- (BOOL)extensionHostIsIncognitoTabId:(uint64_t)tabId {
 const auto* tab = model.find(tabId);
 return tab ? (BOOL)tab->incognito : NO;
}
- (BOOL)extensionHostIsLoadingTabId:(uint64_t)tabId {
 auto it = runtimes.find(tabId);
 return it != runtimes.end() ? (BOOL)it->second.loading : NO;
}
- (BOOL)extensionHostIsMutedTabId:(uint64_t)tabId { return [self tabIsMuted:tabId]; }
- (BOOL)extensionHostIsAudibleTabId:(uint64_t)tabId { return [self tabIsAudible:tabId]; }
- (BOOL)extensionHostIsPinnedTabId:(uint64_t)tabId {
 const auto* tab = model.find(tabId);
 return tab ? (BOOL)tab->pinned : NO;
}
- (void)extensionHostActivateTabId:(uint64_t)tabId { [self activateTab:tabId]; }
- (void)extensionHostCloseTabId:(uint64_t)tabId { [self closeTabWithId:tabId]; }
- (void)extensionHostToggleMuteTabId:(uint64_t)tabId muted:(BOOL)muted {
 if([self tabIsMuted:tabId] != muted) [self toggleTabMute:tabId];
}
- (uint64_t)extensionHostOpenURL:(NSURL*)url incognito:(BOOL)incognito activate:(BOOL)activate {
 NSString* target = url.absoluteString.length ? url.absoluteString : @"about:blank";
 const TabId prev = model.selected();
 [self openUrl:target incognito:incognito];
 const TabId created = model.selected();
 [[SlateExtensionsManager sharedManager] notifyTabOpened:created];
 if(!activate && prev && model.find(prev)) [self activateTab:prev];
 return created;
}
- (NSView*)extensionHostAnchorViewForExtensionId:(NSString*)extensionId {
 return self.extensionButtons[extensionId] ?: self.shieldsButton;
}
- (void)reloadOrGo:(id)sender {
 if(self.address.currentEditor) [self navigate:sender];
 else [self reload:sender];
}
- (BOOL)validateMenuItem:(NSMenuItem*)item {
 if(item.action==@selector(setAccent:) || item.action==@selector(chooseCustomAccent:)) return YES;
 auto it=runtimes.find([self activeBrowserTab]);
 const BOOL live=it!=runtimes.end() && it->second.engine && !model.closing(it->first);
 if(item.action==@selector(goBack:)) return live && it->second.back;
 if(item.action==@selector(goForward:)) return live && it->second.forward;
 if(item.action==@selector(reload:)) return live;
 if(item.action==@selector(hardReload:)) return live;
 if(item.action==@selector(reopenClosedTab:)) return self.recentlyClosedTabs.count > 0;
 if(item.action==@selector(selectNextTab:) || item.action==@selector(selectPreviousTab:)) { SlateDetachedTabWindow* window=[self activeDetachedWindow]; return window ? window.tabIds.count>1 : [self orderedIds].size()>1; }
 if(item.action==@selector(copyCurrentUrl:) || item.action==@selector(copyCurrentUrlAsMarkdown:)) {
  const auto* tab=model.find([self activeBrowserTab]);
  return tab && !tab->url.empty() && tab->url!="about:blank";
 }
 if(item.action==@selector(toggleBookmark:)) {
  const auto* tab=model.find([self activeBrowserTab]);
  return tab && tab->url.rfind("http",0)==0;
 }
 if(item.action==@selector(newTabGroup:)) return model.find([self activeBrowserTab])!=nullptr;
 return YES;
}
- (void)goBack:(id)sender {
 auto it=runtimes.find([self activeBrowserTab]);
 if(it==runtimes.end() || !it->second.engine || model.closing(it->first) || !it->second.back) return;
 [self.backButton playMotion];
 it->second.engine->back();
}
- (void)goForward:(id)sender {
 auto it=runtimes.find([self activeBrowserTab]);
 if(it==runtimes.end() || !it->second.engine || model.closing(it->first) || !it->second.forward) return;
 [self.forwardButton playMotion];
 it->second.engine->forward();
}
- (NSMenu*)historyMenuForBack:(BOOL)back {
 auto it=runtimes.find([self activeBrowserTab]);
 if(it==runtimes.end() || !it->second.engine || model.closing(it->first)) return nil;
 auto stops=it->second.engine->history_stops(back);
 if(stops.empty()) return nil;
 NSMenu* menu=[[NSMenu alloc] initWithTitle:back ? @"Back History" : @"Forward History"];
 for(const auto& stop : stops) {
  NSString* title=Text(stop.title);
  if(!title.length) title=Text(stop.url);
  if(title.length>56) title=[[title substringToIndex:55] stringByAppendingString:@"…"];
  NSMenuItem* item=[[NSMenuItem alloc] initWithTitle:title ?: @"Page"
                                              action:@selector(jumpToHistoryMenuItem:)
                                       keyEquivalent:@""];
  item.target=self;
  item.representedObject=@{@"back":@(back), @"index":@(stop.index)};
  item.toolTip=Text(stop.url);
  [menu addItem:item];
 }
 return menu;
}
- (void)jumpToHistoryMenuItem:(NSMenuItem*)item {
 NSDictionary* info=[item.representedObject isKindOfClass:[NSDictionary class]] ? item.representedObject : nil;
 if(!info) return;
 const BOOL back=[info[@"back"] boolValue];
 const int index=[info[@"index"] intValue];
 auto it=runtimes.find([self activeBrowserTab]);
 if(it==runtimes.end() || !it->second.engine || model.closing(it->first)) return;
 if(back) [self.backButton playMotion];
 else [self.forwardButton playMotion];
 it->second.engine->go_to_history_stop(back, index);
}
- (void)reload:(id)sender {
 auto it=runtimes.find([self activeBrowserTab]);
 if(it==runtimes.end() || !it->second.engine || model.closing(it->first)) return;
 if(it->second.loading) { it->second.engine->stop(); return; }
 [self.reloadButton playMotion];
 it->second.engine->reload();
}
- (void)hardReload:(id)sender {
 auto it=runtimes.find([self activeBrowserTab]);
 if(it==runtimes.end() || !it->second.engine || model.closing(it->first)) return;
 if(it->second.loading) { it->second.engine->stop(); return; }
 [self.reloadButton playMotion];
 it->second.engine->reload_ignore_cache();
}
- (void)focusAddress:(id)sender {
 self.summoning=NO; self.summonCycling=NO;
 if(SlateDetachedTabWindow* window=[self activeDetachedWindow]) { [window focusAddress]; return; }
 const auto* tab=model.find(model.selected());
 NSTextField* homeField=[self homeSearchField];
 // On the new tab page, always focus the center Omnibox directly
 if(tab && tab->url=="about:blank") {
  [self dismissOmniboxOverlay];
  if(homeField) {
   [self.homeBoard.omniboxCard focusSelectingAll:NO];
  }
  return;
 }
 NSString* shown=tab ? Text(tab->url) : @"";
 if([shown isEqualToString:@"about:blank"] || [shown isEqualToString:@"about:blank#popup"]) shown=@"";

 // Over an active page: raise the center-floating Omnibox overlay (over: true)
 if(!self.omniboxOverlay) {
  self.omniboxOverlay=[[SlateOmniboxOverlay alloc] initWithDelegate:self];
 }
 self.omniboxOverlay.card.accentColor=self.barColor;
 self.omniboxOverlay.card.inkColor=self.barInk;
 [self.omniboxOverlay showOver:self.stage initialText:[SlateSearchServices editable:shown]];
}
- (const slate::Tab*)selectedTab {
 return model.find([self activeBrowserTab]);
}
- (void)rememberOmniboxDraft {
 if(!self.omniboxDraftTab || !self.homeBoard) return;
 const auto* tab=model.find(self.omniboxDraftTab);
 if(!tab || tab->url!="about:blank") return;
 if(!self.omniboxDrafts) self.omniboxDrafts=[NSMutableDictionary dictionary];
 SlateOmniboxCard* card=self.homeBoard.omniboxCard;
 self.omniboxDrafts[[NSString stringWithFormat:@"%@:%llu",self.spacesManager.currentSpaceId ?: @"default",(unsigned long long)self.omniboxDraftTab]]=@{@"text":card.typedText ?: @"",@"site":card.searchSite ?: @{}};
}
- (void)restoreOmniboxDraft:(TabId)identifier {
 if(self.omniboxDraftTab==identifier) return;
 [self rememberOmniboxDraft]; self.omniboxDraftTab=identifier;
 NSDictionary* draft=self.omniboxDrafts[[NSString stringWithFormat:@"%@:%llu",self.spacesManager.currentSpaceId ?: @"default",(unsigned long long)identifier]];
 self.homeBoard.omniboxCard.searchSite=[draft[@"site"] count] ? draft[@"site"] : nil;
 [self.homeBoard.omniboxCard setText:draft[@"text"] ?: @"" selectAll:NO];
}
- (void)summonTabs:(id)sender {
 if(self.summoning && self.omniboxOverlay.isShowing) { self.summonCycling=YES; [self moveSuggestion:1]; return; }
 self.summoning=YES; self.summonCycling=NO;
 if(!self.omniboxOverlay) self.omniboxOverlay=[[SlateOmniboxOverlay alloc] initWithDelegate:self];
 SlateDetachedTabWindow* detached=[self activeDetachedWindow];
 [self.omniboxOverlay showOver:detached ? detached.pageContainer : self.stage initialText:@""];
}
- (void)runAddressCommand:(NSString*)command {
 if([command isEqual:@"settings"]) [self showSettings:nil];
 else if([command isEqual:@"newTab"]) [self newTab:nil];
 else if([command isEqual:@"newPrivateTab"]) [self newIncognitoTab:nil];
 else if([command isEqual:@"newSpace"]) [self askNewSpace:nil];
 else if([command isEqual:@"bookmarks"]) [self showBookmarksPanel:nil];
 else if([command isEqual:@"history"]) [self showHistory:nil];
 else if([command isEqual:@"downloads"]) [self toggleDownloads:nil];
 else if([command isEqual:@"passwords"]) [self showPasswordsPanel:nil];
 else if([command isEqual:@"toggleSidebar"]) [self toggleTabsReveal:nil];
 else if([command isEqual:@"reload"]) [self reload:nil];
 else if([command isEqual:@"clearHistory"]) {
  NSString* profile=self.spacesManager.currentSpaceId ?: @"default";
  [SlateOmniboxServices clearHistoryWithProfile:profile];
  if([self.importedHistorySpace isEqual:profile]) importedHistory.clear();
 }
 else if([command isEqual:@"splitView"]) {
  const TabId selected=model.selected();
  if(selected) {
   try {
    const TabId empty=model.add("about:blank");
    [self openSplitWithTab:empty side:slate::SplitSide::Right base:selected];
   } catch(const std::exception&) { NSBeep(); }
  }
 }
 else if([command isEqual:@"muteTab"]) [self toggleTabMute:[self activeBrowserTab]];
 else if([command isEqual:@"pinTab"]) [self togglePin:nil];
 else if([command isEqual:@"closeTab"]) [self closeTab:nil];
 else if([command isEqual:@"reopenTab"]) [self reopenClosedTab:nil];
 else if([command isEqual:@"findInPage"]) [self findInPage:nil];
}
- (void)pushHistoryToTab:(TabId)identifier {
 WKWebView* web = [self webViewForTab:identifier];
 if(!web || ![web.URL.scheme.lowercaseString isEqualToString:@"slate"]) return;
 NSString* profile = self.spacesManager.currentSpaceId ?: @"default";
 NSArray<NSDictionary*>* live = [SlateOmniboxServices historyRecordsWithProfile:profile] ?: @[];
 NSMutableArray<NSDictionary*>* combined = [live mutableCopy];
 NSMutableSet<NSString*>* seen = [NSMutableSet set];
 for(NSDictionary* rec in live) if([rec[@"url"] isKindOfClass:NSString.class]) [seen addObject:rec[@"url"]];
 if([self.importedHistorySpace isEqual:profile]) {
  for(const auto& item : importedHistory) {
   NSString* url = Text(item.url);
   if(!url.length || [seen containsObject:url]) continue;
   [seen addObject:url];
   NSURL* parsed = [NSURL URLWithString:url];
   NSString* host = parsed.host.lowercaseString ?: @"";
   if([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
   [combined addObject:@{
    @"url": url,
    @"key": [SlateSearchServices editable:url],
    @"title": Text(item.title),
    @"host": host,
    @"visits": @1,
    @"timestampMs": @0,
    @"isSearch": @NO,
    @"searchQuery": @""
   }];
   if(combined.count >= 2500) break;
  }
 }
 NSData* data = [NSJSONSerialization dataWithJSONObject:combined options:0 error:nil];
 NSString* json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"[]";
 NSString* js = [NSString stringWithFormat:@"if(window.__slateHistoryReceive)window.__slateHistoryReceive(%@);", json];
 [web evaluateJavaScript:js completionHandler:nil];
}
- (void)handleHistoryPageMessage:(NSString*)op payload:(NSString*)payloadJson forTab:(TabId)identifier {
 NSData* data = [payloadJson dataUsingEncoding:NSUTF8StringEncoding];
 NSDictionary* msg = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
 if(![msg isKindOfClass:NSDictionary.class]) msg = @{};
 NSString* profile = self.spacesManager.currentSpaceId ?: @"default";

 if([op isEqualToString:@"list"]) {
  [self pushHistoryToTab:identifier];
  return;
 }
 if([op isEqualToString:@"deleteOne"]) {
  NSString* url = [msg[@"url"] isKindOfClass:NSString.class] ? msg[@"url"] : @"";
  if(url.length) {
   [SlateOmniboxServices deleteHistory:url profile:profile];
   if([self.importedHistorySpace isEqual:profile]) {
    std::string target = url.UTF8String;
    importedHistory.erase(std::remove_if(importedHistory.begin(), importedHistory.end(),
      [&](const auto& e) { return e.url == target; }), importedHistory.end());
   }
  }
  return;
 }
 if([op isEqualToString:@"deleteBatch"]) {
  NSArray* urls = [msg[@"urls"] isKindOfClass:NSArray.class] ? msg[@"urls"] : @[];
  if(urls.count) {
   (void)[SlateOmniboxServices deleteHistoryBatch:urls profile:profile];
   if([self.importedHistorySpace isEqual:profile]) {
    NSSet* set = [NSSet setWithArray:urls];
    importedHistory.erase(std::remove_if(importedHistory.begin(), importedHistory.end(),
      [&](const auto& e) { return [set containsObject:Text(e.url)]; }), importedHistory.end());
   }
  }
  return;
 }
 if([op isEqualToString:@"deleteRange"]) {
  NSString* range = [msg[@"range"] isKindOfClass:NSString.class] ? msg[@"range"] : @"";
  if([range isEqualToString:@"all"]) {
   [SlateOmniboxServices clearHistoryWithProfile:profile];
   if([self.importedHistorySpace isEqual:profile]) importedHistory.clear();
  } else {
   double seconds = [msg[@"seconds"] respondsToSelector:@selector(doubleValue)] ? [msg[@"seconds"] doubleValue] : 0;
   if(seconds > 0) (void)[SlateOmniboxServices deleteHistorySince:seconds profile:profile];
  }
  [self pushHistoryToTab:identifier];
  return;
 }
 if([op isEqualToString:@"open"]) {
  NSString* url = [msg[@"url"] isKindOfClass:NSString.class] ? msg[@"url"] : @"";
  BOOL newTab = [msg[@"newTab"] boolValue];
  if(!url.length) return;
  if(newTab) {
   [self openUrl:url];
  } else {
   auto it = runtimes.find(identifier);
   if(it != runtimes.end() && it->second.engine) {
    model.update(identifier, url.UTF8String, {});
    it->second.engine->navigate(url.UTF8String);
    [self refresh];
    [self scheduleSave];
   } else {
    [self openUrl:url];
   }
  }
 }
}
- (void)showHistory:(id)sender {
 (void)sender;
 // Reuse an already-open slate://history tab in the current Space if present.
 for(const auto& tab : model.tabs()) {
  if(tab.url == "slate://history" || tab.url == "about:history") {
   [self activateTab:tab.id];
   [self pushHistoryToTab:tab.id];
   return;
  }
 }
 [self openUrl:@"slate://history"];
}
- (void)omniboxOverlayDidDismiss:(SlateOmniboxOverlay*)overlay {
 self.summoning=NO; self.summonCycling=NO;
}
- (void)dismissOmniboxOverlay {
 self.summoning=NO; self.summonCycling=NO;
 if(self.omniboxOverlay && self.omniboxOverlay.isShowing) {
  [self.omniboxOverlay dismiss];
 }
}
- (void)showSuggestionsForCard:(SlateOmniboxCard*)card query:(NSString*)query {
 if(self.quitting || !card) { [self hideSuggestions]; return; }
 self.activeSearchCard=card;
 if(!query.length && !self.summoning) { card.suggestedSite=nil; [self hideSuggestions]; return; }
 [self showSuggestionList:[self localSuggestionsFor:query] fromHomeSearch:card==self.homeBoard.omniboxCard];
 [self positionSuggestPanelBelowOverlay:card];
 [self requestEngineSuggestions:query field:card.field card:card];
}
- (void)ensureSuggestPanel {
 if(self.suggestPanel) return;
 NSView* paletteRoot=[[NSView alloc] initWithFrame:NSZeroRect];
 paletteRoot.wantsLayer=YES; paletteRoot.layer.cornerRadius=14;
 paletteRoot.layer.cornerCurve=kCACornerCurveContinuous; paletteRoot.layer.borderWidth=1;
 paletteRoot.layer.masksToBounds=YES;
 self.suggestCard=paletteRoot;
 NSScrollView* offersScroll=[[NSScrollView alloc] initWithFrame:NSZeroRect];
 offersScroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
 offersScroll.drawsBackground=NO; offersScroll.hasVerticalScroller=YES;
 offersScroll.autohidesScrollers=YES; offersScroll.scrollerStyle=NSScrollerStyleOverlay;
 self.suggestStack=[[SlateOmniboxStack alloc] initWithFrame:NSZeroRect];
 self.suggestStack.orientation=NSUserInterfaceLayoutOrientationVertical;
 self.suggestStack.alignment=NSLayoutAttributeLeading; self.suggestStack.spacing=0;
 self.suggestStack.edgeInsets=NSEdgeInsetsMake(6,6,6,6);
 self.suggestStack.distribution=NSStackViewDistributionFill;
 __weak SlateDelegate* weakSelf=self;
 self.suggestStack.onPointerChange=^(BOOL inside) {
  if(!inside) [weakSelf flushPendingRemoteSuggestions];
 };
 offersScroll.documentView=self.suggestStack;
 [paletteRoot addSubview:offersScroll];
 self.suggestPanel=[[SlateSuggestPanel alloc] initWithContentRect:NSMakeRect(0,0,560,46)
  styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
 self.suggestPanel.opaque=NO; self.suggestPanel.backgroundColor=NSColor.clearColor;
 self.suggestPanel.hasShadow=YES; self.suggestPanel.hidesOnDeactivate=YES;
 self.suggestPanel.floatingPanel=YES; self.suggestPanel.becomesKeyOnlyIfNeeded=YES;
 self.suggestPanel.releasedWhenClosed=NO; self.suggestPanel.contentView=paletteRoot;
}
- (void)showSuggestionsForOverlay:(NSString*)query {
 [self ensureSuggestPanel];
 [self showSuggestionsForCard:self.omniboxOverlay.card query:query];
}
- (void)positionSuggestPanelBelowOverlay:(NSView*)fieldCard {
 NSWindow* window=fieldCard.window;
 if(!self.suggestions.count || !window) return;
 NSRect field=[window convertRectToScreen:[fieldCard convertRect:fieldCard.bounds toView:nil]];
 NSRect screen=window.screen.visibleFrame;
 BOOL inlineField=![fieldCard isKindOfClass:SlateOmniboxCard.class];
 CGFloat width=inlineField ? MIN(460,MAX(320,field.size.width+24)) : field.size.width;
 width=MIN(width,NSWidth(screen)-16);
 CGFloat fullHeight=self.suggestions.count*34+12;
 CGFloat x=inlineField ? field.origin.x-20 : NSMidX(field)-width/2;
 x=MIN(MAX(x,NSMinX(screen)+8),NSMaxX(screen)-width-8);
 CGFloat height=MIN(fullHeight,MAX(46,NSMinY(field)-NSMinY(screen)-16));
 CGFloat y=NSMinY(field)-8-height;
 if(inlineField && fullHeight>NSMinY(field)-NSMinY(screen)-16) {
  height=MIN(fullHeight,MAX(46,NSMaxY(screen)-NSMaxY(field)-16)); y=NSMaxY(field)+8;
 }
 y=MIN(MAX(y,NSMinY(screen)+8),NSMaxY(screen)-height-8);
 NSRect frame=NSMakeRect(round(x),round(y),round(width),round(height));
 self.suggestCard.layer.backgroundColor=SlateOmniboxGround(window.effectiveAppearance).CGColor;
 self.suggestCard.layer.borderColor=SlateOmniboxHairline(window.effectiveAppearance).CGColor;
 self.suggestPanel.appearance=window.effectiveAppearance;
 if(self.suggestPanel.parentWindow!=window) {
  [self.suggestPanel.parentWindow removeChildWindow:self.suggestPanel]; [window addChildWindow:self.suggestPanel ordered:NSWindowAbove];
 }
 [self.suggestPanel setFrame:frame display:YES];
 self.suggestStack.enclosingScrollView.frame=self.suggestCard.bounds;
 self.suggestStack.frame=NSMakeRect(0,0,width,fullHeight);
 [self.suggestStack layoutSubtreeIfNeeded];
}
- (void)submitOmniboxCard:(SlateOmniboxCard*)card {
 NSEventModifierFlags modifiers=NSApp.currentEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
 BOOL hasCmd=(modifiers & NSEventModifierFlagCommand)!=0 && !self.summoning;
 BOOL hasShift=(modifiers & NSEventModifierFlagShift)!=0;
 BOOL hasOpt=(modifiers & NSEventModifierFlagOption)!=0 && !self.summoning;
 BOOL hasCtrl=(modifiers & NSEventModifierFlagControl)!=0 && !self.summoning;

 // Shift+Return sends the query directly to a full-page Slate AI chat tab
 if(hasShift && !hasCmd && !hasOpt && !hasCtrl && !card.searchSite) {
  NSString* rawTyped=[card.typedText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if(rawTyped.length) {
   card.searchSite=nil; [card setText:@"" selectAll:NO];
   [self hideSuggestions]; [self dismissOmniboxOverlay];
   [self openSlateAIChatTabWithPrompt:rawTyped];
   return;
  }
 }

 // Shift+Cmd+Enter forces verbatim search of typed text (bypasses inline completion & URL fixup)
 if(hasCmd && hasShift && !card.searchSite) {
  NSString* rawTyped=[card.typedText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSString* searchUrl=rawTyped.length ? [SlateSearchServices searchURL:rawTyped] : nil;
  if(!searchUrl.length) { [card shake]; return; }
  card.searchSite=nil; [card setText:@"" selectAll:NO];
  [self hideSuggestions]; [self dismissOmniboxOverlay];
  SlateDetachedTabWindow* detached=[self detachedTabForWindow:card.window];
  if(detached) [self navigateDetachedTab:detached.tabId toURL:searchUrl.UTF8String];
  else { self.address.stringValue=searchUrl; [self navigate:nil]; }
  return;
 }

 // Ctrl+Enter wraps a single bare word as https://www.<word>.com/
 if(hasCtrl && !card.searchSite) {
  NSString* wrapped=[SlateSearchServices wrapDotCom:card.typedText];
  if(wrapped.length) {
   card.searchSite=nil; [card setText:@"" selectAll:NO];
   [self hideSuggestions]; [self dismissOmniboxOverlay];
   SlateDetachedTabWindow* detached=[self detachedTabForWindow:card.window];
   if(detached) [self navigateDetachedTab:detached.tabId toURL:wrapped.UTF8String];
   else { self.address.stringValue=wrapped; [self navigate:nil]; }
   return;
  }
 }

 BOOL newTab=(hasCmd || hasOpt);
 BOOL inForeground=hasOpt || (hasCmd && hasShift);
 SlateSuggestion* picked=self.suggestPanel.visible && self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestions.count ? self.suggestions[self.suggestHighlight] : nil;

 // When no row is explicitly highlighted, pick the default row (Row 0, skipping any Site chip offer row)
 if(!picked && self.suggestPanel.visible && !card.searchSite) {
  for(SlateSuggestion* item in self.suggestions) {
   if(item.kind!=SlateSuggestionKindSite) { picked=item; break; }
  }
 }

 if(picked) {
  if(picked.kind==SlateSuggestionKindCalc || picked.kind==SlateSuggestionKindCommand || picked.kind==SlateSuggestionKindCreate) {
   [self pickSuggestion:picked]; return;
  }
  if(picked.kind==SlateSuggestionKindOpen && !newTab) {
   [self pickSuggestion:picked]; return;
  }
  if(!newTab) {
   [self pickSuggestion:picked]; return;
  }
 }

 NSString* text=picked ? (picked.payload[@"url"] ?: picked.query) : (card.searchSite ? card.typedText : card.field.stringValue);
 if(!text.length && self.summoning) { [self dismissOmniboxOverlay]; return; }
 const auto target=ResolveSearchAddress(text.UTF8String ?: "",YES,picked.payload[@"url"] ? nil : card.searchSite[@"template"]);
 if(target.kind==slate::InputKind::Invalid || target.url.empty()) { [card shake]; return; }
 const TabId previous=[self activeBrowserTab]; const auto* source=model.find(previous); BOOL privateTab=source && source->incognito;
 SlateDetachedTabWindow* detached=[self detachedTabForWindow:card.window];
 card.searchSite=nil; [card setText:@"" selectAll:NO];
 [self hideSuggestions]; [self dismissOmniboxOverlay];
 if(newTab) {
  [self openUrl:Text(target.url) incognito:privateTab];
  if(!inForeground) [self activateTab:previous];
 } else if(detached) [self navigateDetachedTab:detached.tabId toURL:target.url];
 else {
  self.address.stringValue=Text(target.url); [self navigate:nil];
 }
}
- (void)submitOverlay:(SlateOmniboxOverlay*)overlay {
 [self submitOmniboxCard:overlay.card];
}
- (void)controlTextDidChange:(NSNotification*)notification {
 if(notification.object!=self.address) return;
 [SlateSiteCardPanel hide]; self.activeSearchCard=nil;
 NSString* oldTyped=self.addressTyped ?: @"";
 NSString* oldFull=[oldTyped stringByAppendingString:self.addressEnding ?: @""];
 NSString* next=self.address.stringValue ?: @"";
 BOOL looksLikePaste=([next rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location!=NSNotFound) ||
  (next.length>oldTyped.length+1 && ![next isEqualToString:oldFull] && ![next isEqualToString:self.addressPrevField]);
 if(looksLikePaste) {
  NSString* cleaned=[SlateSearchServices sanitizePaste:next];
  if(cleaned.length && ![cleaned isEqualToString:next]) {
   next=cleaned;
   self.address.stringValue=next;
   NSTextView* ed=(NSTextView*)self.address.currentEditor;
   if([ed isKindOfClass:NSTextView.class]) ed.selectedRange=NSMakeRange(next.length,0);
  }
 }
 BOOL trailingSpace=next.length>0 && [NSCharacterSet.whitespaceCharacterSet characterIsMember:[next characterAtIndex:next.length-1]];
 NSTextView* editor=(NSTextView*)self.address.currentEditor;
 BOOL marked=[editor isKindOfClass:NSTextView.class] && editor.hasMarkedText;
 BOOL caretAtEnd=![editor isKindOfClass:NSTextView.class] || (editor.selectedRange.length==0 && editor.selectedRange.location==next.length);
 self.addressPreventInline=self.addressDeleting || looksLikePaste || trailingSpace || !caretAtEnd || marked || (next.length<oldFull.length && [oldFull hasPrefix:next]);
 self.addressDirty=YES; self.addressTyped=next; self.addressPrevField=next; self.addressEnding=nil;
 [self fetchSuggestions];
 if(!self.addressPreventInline && !marked) {
  NSString* suffix=[self completionForCard:nil query:self.addressTyped];
  if(suffix.length) {
   self.addressEnding=suffix;
   NSString* combined=[self.addressTyped stringByAppendingString:suffix];
   self.addressPrevField=combined;
   self.address.stringValue=combined;
   editor.selectedRange=NSMakeRange(self.addressTyped.length,suffix.length);
  }
 }
 self.addressDeleting=NO;
}
- (void)controlTextDidBeginEditing:(NSNotification*)notification {
 NSTextView* editor=(NSTextView*)[self.window fieldEditor:NO forObject:notification.object];
 if(editor && [editor isKindOfClass:NSTextView.class]) {
  NSColor* ink=self.barInk ?: NSColor.labelColor;
  editor.selectedTextAttributes=@{
   NSBackgroundColorAttributeName:[ink colorWithAlphaComponent:0.16],
   NSForegroundColorAttributeName:ink
  };
 }
 if(notification.object==[self homeSearchField]) return;
 if(notification.object!=self.address) return;
 // Do NOT overwrite self.address.stringValue here: AppKit fires controlTextDidBeginEditing:
 // AFTER the user's first keystroke or Cmd+V paste, so mutating stringValue here would wipe
 // out the first typed character or pasted URL. Full URL expansion already happened
 // synchronously in SlateAddressField::becomeFirstResponder via onPrepareForFocus.
 self.addressOpen=YES;
}
- (void)controlTextDidEndEditing:(NSNotification*)notification {
 if(notification.object==[self homeSearchField]) {
  // Small delay so clicking a suggestion row registers before hiding
  [self performSelector:@selector(hideSuggestions) withObject:nil afterDelay:0.15];
  return;
 }
 if(notification.object!=self.address) return;
 [SlateSiteCardPanel hide];
 [self hideSuggestions];
 const auto* tab=model.find(model.selected());
 if(!(tab && tab->url=="about:blank")) {
  self.addressOpen=NO;
  self.addressDirty=NO;
  [self syncAddressDisplay];
  [self layoutOmnibox];
 }
}
- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)commandSelector {
 NSTextField* homeField=[self homeSearchField];
 if(control==homeField) {
  if(commandSelector==@selector(moveDown:)) { [self moveSuggestion:1]; return YES; }
  if(commandSelector==@selector(moveUp:)) { [self moveSuggestion:-1]; return YES; }
  if(commandSelector==@selector(insertNewline:)) {
   if(self.suggestPanel.visible && self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestions.count) {
    SlateSuggestion* item=self.suggestions[(NSUInteger)self.suggestHighlight];
    if(item.query.length) homeField.stringValue=item.query;
   }
   [self submitHomeSearch:homeField];
   return YES;
  }
  if(commandSelector==@selector(cancelOperation:)) {
   homeField.stringValue=@"";
   [self hideSuggestions];
   [self.window makeFirstResponder:self.content];
   return YES;
  }
  return NO;
 }
 if(control!=self.address) return NO;
 if(commandSelector==@selector(deleteWordBackward:)) {
  self.addressDeleting=YES;
  if(self.addressEnding.length && textView.selectedRange.length && NSMaxRange(textView.selectedRange)==textView.string.length) {
   [textView delete:nil]; self.addressDeleting=YES; [textView deleteWordBackward:nil]; return YES;
  }
  return NO;
 }
 if(commandSelector==@selector(deleteBackward:) || commandSelector==@selector(deleteForward:) || commandSelector==@selector(deleteWordForward:) ||
    commandSelector==@selector(deleteToBeginningOfLine:) || commandSelector==@selector(deleteToEndOfLine:)) { self.addressDeleting=YES; return NO; }
 if((commandSelector==@selector(moveRight:) || commandSelector==@selector(moveToRightEndOfLine:)) && self.addressEnding.length) {
  self.addressEnding=nil; self.addressTyped=self.address.stringValue; self.addressPrevField=self.addressTyped;
  textView.selectedRange=NSMakeRange(textView.string.length,0);
  [self fetchSuggestions];
  return YES;
 }

 if(commandSelector==@selector(insertTab:)) {
  const auto* tab=model.find([self activeBrowserTab]);
  NSDictionary* site=[[SlateSearchServices shared] siteFor:self.address.stringValue profile:self.spacesManager.currentSpaceId ?: @"default" privateTab:tab && tab->incognito];
  if(site) { [self focusAddress:nil]; [self.omniboxOverlay.card activateSite:site restoreText:self.address.stringValue]; self.activeSearchCard=self.omniboxOverlay.card; return YES; }
  if(self.addressEnding.length) {
   self.addressEnding=nil; self.addressTyped=self.address.stringValue; self.addressPrevField=self.addressTyped;
   textView.selectedRange=NSMakeRange(textView.string.length,0);
   [self fetchSuggestions];
   return YES;
  }
 }

 if(commandSelector==@selector(moveDown:)) { [self moveSuggestion:1]; return YES; }
 if(commandSelector==@selector(moveUp:)) { [self moveSuggestion:-1]; return YES; }
 if(commandSelector==@selector(pageUp:) || commandSelector==@selector(scrollPageUp:)) { [self jumpSuggestionToEdge:NO]; return YES; }
 if(commandSelector==@selector(pageDown:) || commandSelector==@selector(scrollPageDown:)) { [self jumpSuggestionToEdge:YES]; return YES; }
 if(commandSelector==@selector(insertNewline:)) {
  NSEventModifierFlags mods=NSApp.currentEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
  if((mods & NSEventModifierFlagCommand) && (mods & NSEventModifierFlagShift)) {
   NSString* q=[self.addressTyped stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
   NSString* u=q.length ? [SlateSearchServices searchURL:q] : nil;
   if(u.length) { self.address.stringValue=u; [self navigate:nil]; return YES; }
  }
  if(mods & NSEventModifierFlagControl) {
   NSString* wrapped=[SlateSearchServices wrapDotCom:self.addressTyped ?: self.address.stringValue];
   if(wrapped.length) { self.address.stringValue=wrapped; [self navigate:nil]; return YES; }
  }
  if(self.suggestPanel.visible && self.suggestHighlight>=0 && self.suggestHighlight<(NSInteger)self.suggestions.count) {
   SlateSuggestion* item=self.suggestions[(NSUInteger)self.suggestHighlight];
   [self pickSuggestion:item]; return YES;
  }
  if(self.suggestPanel.visible && self.suggestions.count) {
   for(SlateSuggestion* item in self.suggestions) {
    if(item.kind!=SlateSuggestionKindSite) { [self pickSuggestion:item]; return YES; }
   }
  }
  [self navigate:nil];
  return YES;
 }
 if(commandSelector==@selector(cancelOperation:)) {
  self.addressDirty=NO;
  [self dismissOmnibox];
  return YES;
 }
 return NO;
}
#if defined(SLATE_ENABLE_VERIFY)
- (NSString*)isolatedCommandFile {
 NSString* file=NSProcessInfo.processInfo.environment[@"SLATE_COMMAND_FILE"];
 if(file.length && file.isAbsolutePath && [NSFileManager.defaultManager fileExistsAtPath:file]) return file;
 if(NSProcessInfo.processInfo.environment[@"SLATE_ENABLE_DOWNLOADS_VERIFY"]) {
  NSString* downloads = [NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"slate_verify.txt"];
  if([NSFileManager.defaultManager fileExistsAtPath:downloads]) return downloads;
 }
 return nil;
}
- (void)startVerifyCommands {
 NSString* file=[self isolatedCommandFile];
 if(!file) return;
 fprintf(stderr,"SLATE_VERIFY watching %s\n",file.UTF8String);
 dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
  [NSThread sleepForTimeInterval:0.35];
  [self runVerifyLoopInBackground];
 });
}
- (void)runVerifyLoopInBackground {
 NSString* file=[self isolatedCommandFile];
 if(!file || self.quitting) return;
 NSError* err = nil;
 NSString* text=[NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:&err] ?: @"";
 fprintf(stderr, "SLATE_VERIFY loaded file=%s length=%lu err=%s\n", file.UTF8String, (unsigned long)text.length, err ? err.localizedDescription.UTF8String : "none");
 if([file containsString:@"Downloads/slate_verify.txt"]) {
  [NSFileManager.defaultManager removeItemAtPath:file error:nil];
 }
 NSArray* lines=[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
 for(NSString* raw in lines) {
  if(self.quitting) break;
  NSString* line=[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if(!line.length || [line hasPrefix:@"#"]) continue;
  if([line hasPrefix:@"waitsignal "]) {
   // Verification-only barrier: measurement owns the next phase, not a timer.
   NSString* name=[line substringFromIndex:11];
   NSCharacterSet* allowed=[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"];
   NSString* data=NSProcessInfo.processInfo.environment[@"SLATE_DATA_DIR"];
   if(!name.length || name.length>64 || [name rangeOfCharacterFromSet:allowed.invertedSet].location!=NSNotFound ||
      !data.isAbsolutePath) {
    fprintf(stderr,"SLATE_VERIFY_SIGNAL invalid\n"); break;
   }
   NSString* signal=[data stringByAppendingPathComponent:[@"verify-signal-" stringByAppendingString:name]];
   // Whole-process footprint inspection can take several minutes under load.
   const auto deadline=std::chrono::steady_clock::now()+std::chrono::minutes(10);
   while(!self.quitting && ![NSFileManager.defaultManager fileExistsAtPath:signal] &&
         std::chrono::steady_clock::now()<deadline) [NSThread sleepForTimeInterval:0.05];
   if(self.quitting) break;
   if(![NSFileManager.defaultManager fileExistsAtPath:signal]) {
    fprintf(stderr,"SLATE_VERIFY_SIGNAL timeout\n"); break;
   }
   continue;
  }
  if([line hasPrefix:@"sleep "]) {
   double s = MAX(0.05, [line substringFromIndex:6].doubleValue);
   [NSThread sleepForTimeInterval:s];
   continue;
  }
  dispatch_async(dispatch_get_main_queue(), ^{
   [self runVerifyCommand:line];
  });
  [NSThread sleepForTimeInterval:0.25];
 }
}
- (void)runVerifyCommand:(NSString*)line {
 if([line isEqual:@"updaterinstall"]) { [[SlateAppUpdater sharedUpdater] installPendingTestUpdate]; return; }
 if([line isEqual:@"updatercheck"]) {
  NSMenu* menu=NSApp.mainMenu.itemArray.firstObject.submenu;
  NSMenuItem* item=[menu itemWithTitle:@"Check for Updates…"];
  [item.target performSelector:item.action withObject:item afterDelay:0]; return;
 }
 if([line hasPrefix:@"updaterprefs "]) {
  NSArray* fields=[line componentsSeparatedByString:@" "]; if(fields.count!=3) return;
  [[SlateSettingsPanel sharedPanel] prepareUpdaterVerification:self];
  const auto checkbox=[&](NSString* title) -> NSButton* {
   NSMutableArray<NSView*>* pending=[NSMutableArray arrayWithObject:[SlateSettingsPanel sharedPanel].contentView];
   while(pending.count) {
    NSView* view=pending.lastObject; [pending removeLastObject];
    if([view isKindOfClass:NSButton.class] && [((NSButton*)view).title isEqual:title]) return (NSButton*)view;
    [pending addObjectsFromArray:view.subviews];
   }
   return nil;
  };
  NSButton* automatic=checkbox(@"Automatically check for updates");
  if((automatic.state==NSControlStateValueOn)!=[fields[1] boolValue]) [automatic performClick:nil];
  NSButton* downloads=checkbox(@"Automatically download updates");
  if(downloads.enabled && (downloads.state==NSControlStateValueOn)!=[fields[2] boolValue]) [downloads performClick:nil];
  return;
 }
 if([line hasPrefix:@"checkupdater "]) {
  NSArray* fields=[line componentsSeparatedByString:@" "]; if(fields.count!=4) return;
  SlateAppUpdater* updater=[SlateAppUpdater sharedUpdater];
  NSMenuItem* item=[NSApp.mainMenu.itemArray.firstObject.submenu itemWithTitle:@"Check for Updates…"];
  int failures=!updater.started || ![updater.verificationResult isEqual:fields[1]] ||
   updater.automaticallyChecksForUpdates!=[fields[2] boolValue] || updater.automaticallyDownloadsUpdates!=[fields[3] boolValue] ||
   item.target!=updater || item.action!=@selector(checkForUpdates:);
  fprintf(stderr,"SLATE_UPDATER_CHECK result=%s automatic=%d downloads=%d failures=%d\n",updater.verificationResult.UTF8String,(int)updater.automaticallyChecksForUpdates,(int)updater.automaticallyDownloadsUpdates,failures);
  return;
 }
 if([line hasPrefix:@"switcher "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=3) return;
  NSWindow* window=[parts[1] isEqual:@"main"] ? self.window : self.detachedTabs[@([parts[1] longLongValue])].window;
  NSString* action=parts[2];
  if(!self.tabSwitcher.active) [window makeKeyAndOrderFront:nil];
  unsigned short code=48; NSString* chars=@"\t"; NSEventModifierFlags flags=NSEventModifierFlagControl; NSEventType type=NSEventTypeKeyDown;
  if([action isEqual:@"back"]) flags|=NSEventModifierFlagShift;
  else if([action isEqual:@"release"]) { type=NSEventTypeFlagsChanged; code=59; flags=0; chars=@""; }
  else if([action isEqual:@"escape"]) code=53;
  else if([action isEqual:@"left"]) code=123;
  else if([action isEqual:@"right"]) code=124;
  else if([action isEqual:@"down"]) code=125;
  else if([action isEqual:@"up"]) code=126;
  else if([action isEqual:@"mute"]) { code=46; chars=@"m"; }
  else if([action isEqual:@"close"]) { code=13; chars=@"w"; }
  else if([action isEqual:@"reload"]) { code=15; chars=@"r"; }
  else if([action isEqual:@"keep"]) { code=31; chars=@"o"; }
  NSEvent* event=[NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:window.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];
  [NSApp sendEvent:event]; return;
 }
 if([line hasPrefix:@"checkswitcher "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=5) return;
  int failures=(self.tabSwitcher.active!=[parts[1] boolValue])+(self.tabSwitcher.visible!=[parts[2] boolValue])+(self.tabSwitcher.selected!=[parts[3] longLongValue])+(model.selected()!=[parts[4] longLongValue]);
  fprintf(stderr,"SLATE_SWITCHER_CHECK active=%d visible=%d selected=%llu main=%llu loaded=%zu failures=%d\n",(int)self.tabSwitcher.active,(int)self.tabSwitcher.visible,(unsigned long long)self.tabSwitcher.selected,(unsigned long long)model.selected(),runtimes.size(),failures);
  return;
 }
 if([line hasPrefix:@"switcherpointer "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=4) return;
  NSWindow* window=[parts[1] isEqual:@"main"] ? self.window : self.detachedTabs[@([parts[1] longLongValue])].window;
  NSString* action=parts[2]; TabId identifier=[parts[3] longLongValue];
  NSView* overlay=window.contentView.subviews.lastObject;
  NSPoint point=NSMakePoint(2,2);
  if(identifier) for(NSView* view in overlay.subviews) {
   if(![view isKindOfClass:NSButton.class]) continue;
   NSString* label=[@"Switch to " stringByAppendingString:[self switcherTab:identifier].title ?: @"tab"];
   if([view.accessibilityLabel isEqual:label]) point=[view convertPoint:NSMakePoint(NSMidX(view.bounds),NSMidY(view.bounds)) toView:nil];
  }
  NSEventType type=[action isEqual:@"hover"] ? NSEventTypeMouseMoved : NSEventTypeLeftMouseDown;
  NSEvent* event=[NSEvent mouseEventWithType:type location:point modifierFlags:NSEventModifierFlagControl timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:type==NSEventTypeLeftMouseDown ? 1 : 0];
  [NSApp sendEvent:event]; return;
 }
 if([line hasPrefix:@"switchershot "]) {
  NSString* path=[line substringFromIndex:13];
  NSView* view=self.window.contentView;
  NSBitmapImageRep* bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
  return;
 }
 fprintf(stderr,"SLATE_VERIFY command=%s\n",line.UTF8String);
 if([line isEqual:@"unload"]) { [self unloadTab:nil]; return; }
 if([line isEqual:@"confirm"]) {
  NSWindow* sheet=self.window.attachedSheet;
  if(sheet) [self.window endSheet:sheet returnCode:NSAlertSecondButtonReturn];
  else fprintf(stderr,"SLATE_VERIFY no-sheet\n");
  return;
 }
 if([line isEqual:@"autofill"]) {
  [self triggerAutofillAction:nil];
  return;
 }
 if([line isEqual:@"restore"]) { [self restoreTab:nil]; return; }
 if([line isEqual:@"vertical"]) { [self toggleVerticalTabs:nil]; return; }
 if([line hasPrefix:@"setvertical "]) {
  BOOL v = [line substringFromIndex:12].intValue != 0;
  if(self.verticalTabs != v) {
   [self toggleVerticalTabs:nil];
  }
  return;
 }
 if([line isEqual:@"togglehide"] || [line isEqual:@"togglecollapse"]) { [self toggleTabsReveal:nil]; return; }
 if([line isEqual:@"newtab"]) { [self newTab:nil]; return; }
 if([line isEqual:@"newwindow"]) { [self newWindow:nil]; return; }
 if([line hasPrefix:@"splitright "] || [line hasPrefix:@"splitleft "]) {
  const BOOL right=[line hasPrefix:@"splitright "];
  TabId identifier=(TabId)[line substringFromIndex:(right ? 11 : 10)].longLongValue;
  [self openSplitWithTab:identifier side:right ? slate::SplitSide::Right : slate::SplitSide::Left base:model.selected()];
  return;
 }
 if([line isEqual:@"swapsplit"]) { [self swapSplitSides:nil]; return; }
 if([line isEqual:@"exitsplit"]) { [self exitSplitView:nil]; return; }
 // Exercise the real switch and check that the incoming pages receive input
 // immediately, while the outgoing surface may still be attached for native PiP.
 if([line hasPrefix:@"checkswitch "] || [line isEqual:@"checkworkspace"]) {
  const BOOL switching=[line hasPrefix:@"checkswitch "];
  const TabId target=switching ? (TabId)[line substringFromIndex:12].longLongValue : model.selected();
  NSMutableDictionary<NSNumber*,WKWebView*>* before=[NSMutableDictionary dictionary];
  for(const auto& [id,item]:runtimes) {
   if(WKWebView* page=[self webViewForTab:id]) before[@(id)]=page;
  }
  const auto started=std::chrono::steady_clock::now();
  if(switching) [self activateTab:target];
  const BOOL split=workspace.visible_for(model.selected());
  const std::vector<TabId> visible=split ? std::vector<TabId>{workspace.left,workspace.right}
                                       : std::vector<TabId>{model.selected()};
  int failures=0;
  for(TabId id:visible) {
   const auto* tab=model.find(id);
   if(!tab || tab->url=="about:blank") continue;
   auto it=runtimes.find(id);
   WKWebView* page=[self webViewForTab:id];
   NSView* host=it!=runtimes.end() ? it->second.host : nil;
   NSPoint center=[self.content convertPoint:NSMakePoint(NSMidX(host.bounds),NSMidY(host.bounds)) fromView:host];
   NSView* hit=[self.content hitTest:center];
   const BOOL exposed=host && !host.hiddenOrHasHiddenAncestor &&
    (hit==host || [hit isDescendantOf:host]) && NSWidth(page.frame)>1 && NSHeight(page.frame)>1;
   const BOOL reused=!before[@(id)] || before[@(id)]==page;
   failures+=!exposed || !reused;
   fprintf(stderr,"SLATE_SWITCH_PANE tab=%llu exposed=%d reused=%d hit=%s page=%p\n",
    (unsigned long long)id,(int)exposed,(int)reused,hit ? NSStringFromClass(hit.class).UTF8String : "none",page);
  }
  const double ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-started).count();
  fprintf(stderr,"SLATE_SWITCH_CHECK selected=%llu split=%d failures=%d elapsed_ms=%.3f\n",
   (unsigned long long)model.selected(),(int)split,failures,ms);
  return;
 }
 if([line hasPrefix:@"verifylatestdrag "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=3) return;
  TabId source=[parts[1] longLongValue],other=[parts[2] longLongValue],base=model.selected();
  [self.window makeKeyAndOrderFront:nil]; [self syncPageGeometry]; [self hideSplitDrag];
  self.splitDragCancelled=NO;
  NSView* sourceHost=runtimes.contains(source) ? runtimes.at(source).host : nil;
  NSView* baseHost=runtimes.contains(base) ? runtimes.at(base).host : nil;
  CGFloat width=NSWidth(self.content.bounds),edge=slate::SplitDragIntent::edge_band(width);
  const auto screen=[&](CGFloat x) { return [self.window convertPointToScreen:[self.content convertPoint:NSMakePoint(x,NSMidY(self.content.bounds)) toView:nil]]; };
  int failures=0;
  [self updateSplitDragAtScreenPoint:screen(width/2) tab:source base:base];
  failures+=!self.splitOverlay.hidden;
  [self updateSplitDragAtScreenPoint:screen(edge/2) tab:source base:base];
  failures+=!self.splitOverlay.hidden;
  [NSThread sleepForTimeInterval:slate::SplitDragIntent::still+0.02];
  [self updateSplitDragAtScreenPoint:screen(edge/2) tab:source base:base];
  failures+=self.splitOverlay.hidden || self.splitDropSide!=1;
  NSString* shot=NSProcessInfo.processInfo.environment[@"SLATE_DRAG_PREVIEW_PATH"];
  if(shot.length && !self.verticalTabs) {
   NSView* view=self.window.contentView;
   NSBitmapImageRep* bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
   [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
   [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:shot atomically:YES];
  }
  [self updateSplitDragAtScreenPoint:screen(edge+19) tab:source base:base];
  failures+=self.splitOverlay.hidden || self.splitDropSide!=1;
  failures+=[self finishSplitDragAtScreenPoint:screen(edge+21) tab:source base:base];
  failures+=!self.splitOverlay.hidden;
  [self updateSplitDragAtScreenPoint:screen(edge/2) tab:source base:base];
  [NSThread sleepForTimeInterval:slate::SplitDragIntent::still+0.02];
  failures+=[self finishSplitDragAtScreenPoint:screen(edge/2) tab:source base:base]; // release alone cannot reveal
  failures+=workspace.member(source);
  [self updateSplitDragAtScreenPoint:screen(edge/2) tab:source base:base];
  [NSThread sleepForTimeInterval:slate::SplitDragIntent::still+0.02];
  [self updateSplitDragAtScreenPoint:screen(edge/2) tab:source base:base];
  failures+=![self finishSplitDragAtScreenPoint:screen(edge/2) tab:source base:base];
  failures+=!workspace.same_pair(source,base);
  const auto stripPoint=[&](TabId id) {
   if(self.verticalTabs) {
    const auto rows=[self sidebarRows];
    for(size_t i=0;i<rows.size();++i) if(rows[i].kind==SideRow::Kind::Tab && rows[i].tab==id) {
     NSRect frame=[self.tabList rectOfRow:i];
     return [self.window convertPointToScreen:[self.tabList convertPoint:NSMakePoint(NSMidX(frame),NSMidY(frame)) toView:nil]];
    }
   }
   NSView* pill=[self pillViewForTabId:id];
   return [self.window convertPointToScreen:[pill convertPoint:NSMakePoint(NSMidX(pill.bounds),NSMidY(pill.bounds)) toView:nil]];
  };
  failures+=[self dropTab:source atScreenPoint:stripPoint(base)];
  failures+=!workspace.same_pair(source,base);
  failures+=![self dropTab:source atScreenPoint:stripPoint(other)];
  failures+=workspace.member(source) || workspace.member(base);
  failures+=!sourceHost || runtimes.at(source).host!=sourceHost || runtimes.at(base).host!=baseHost;
  [self activateTab:base];
  [self hideSplitDrag]; [self stopSplitDragTracking];
  failures+=self.splitEscapeMonitor!=nil || self.splitDragTimer!=nil;
  fprintf(stderr,"SLATE_LATEST_DRAG failures=%d source=%llu base=%llu\n",failures,(unsigned long long)source,(unsigned long long)base);
  return;
 }
 if([line hasPrefix:@"verifydragintent "]) {
  NSArray<NSString*>* parts=[line componentsSeparatedByString:@" "];
  if(parts.count!=3) return;
  const TabId source=(TabId)[parts[1] longLongValue];
  const TabId base=model.selected();
  const NSString* mode=parts[2];
  const BOOL hold=[mode hasPrefix:@"hold"];
  [self hideSplitDrag]; [self.window makeKeyAndOrderFront:nil]; [self syncPageGeometry];
  const NSRect leftFrame=self.splitLeftTarget.frame,rightFrame=self.splitRightTarget.frame;
  const auto screen=[&](NSPoint point) { return [self.window convertPointToScreen:[self.content convertPoint:point toView:nil]]; };
  const CGFloat edge=slate::SplitDragIntent::edge_band(NSWidth(self.content.bounds))/2;
  const NSPoint left=screen(NSMakePoint(edge,NSMidY(self.content.bounds)));
  const NSPoint right=screen(NSMakePoint(NSWidth(self.content.bounds)-edge,NSMidY(self.content.bounds)));
  const NSPoint center=screen(NSMakePoint(NSMidX(self.content.bounds),NSMidY(self.content.bounds)));
  const NSPoint outside=NSMakePoint(NSMaxX(self.window.frame)+80,NSMidY(self.window.frame));
  NSPoint end=left;
  if([mode isEqual:@"center"]) end=center;
  if([mode isEqual:@"holdright"]) end=right;
  [self updateSplitDragAtScreenPoint:end tab:source base:base];
  const BOOL initiallyUnarmed=self.splitDropSide==0;
  if(hold || [mode isEqual:@"leave"] || [mode isEqual:@"switch"] || [mode isEqual:@"reenter"]) {
   [NSThread sleepForTimeInterval:slate::SplitDragIntent::hold_seconds+0.03];
   [self updateSplitDragAtScreenPoint:end tab:source base:base];
  }
  if([mode isEqual:@"leave"]) end=outside;
  if([mode isEqual:@"switch"]) end=right;
  if([mode isEqual:@"reenter"]) {
   [self updateSplitDragAtScreenPoint:center tab:source base:base]; end=left;
  }
  auto it=runtimes.find(source); NSView* originalHost=it!=runtimes.end() ? it->second.host : nil;
  const BOOL split=[self finishSplitDragAtScreenPoint:end tab:source base:base];
  if(!split) [self tearOffTab:source atScreenPoint:end];
  const BOOL detached=self.detachedTabs[@(source)]!=nil;
  const BOOL paired=workspace.same_pair(source,base);
  const BOOL sameHost=originalHost && runtimes.find(source)!=runtimes.end() && runtimes.at(source).host==originalHost;
  const BOOL valid=initiallyUnarmed && sameHost && (hold ? split && paired && !detached : !split && !paired && detached);
  fprintf(stderr,"SLATE_DRAG_INTENT mode=%s split=%d detached=%d same_host=%d failures=%d\n",mode.UTF8String,(int)split,(int)detached,(int)sameHost,!valid);
  if(split) [self exitSplitView:nil];
  if(detached) [self moveTab:source toWindow:nil before:0];
  [self activateTab:base];
  return;
 }
 if([line hasPrefix:@"verifysidebardrop "] || [line hasPrefix:@"verifypagedrop "]) {
  NSArray<NSString*>* parts=[line componentsSeparatedByString:@" "];
  if(parts.count!=3) return;
  const BOOL pageDrop=[parts[0] isEqual:@"verifypagedrop"];
  const TabId source=(TabId)[parts[1] longLongValue];
  const TabId original=model.selected();
  const TabId target=pageDrop ? original : (TabId)[parts[2] longLongValue];
  NSInteger sourceRow=-1,targetRow=-1;
  const auto rows=[self sidebarRows];
  for(size_t i=0;i<rows.size();++i) if(rows[i].kind==SideRow::Kind::Tab) {
   if(rows[i].tab==source) sourceRow=(NSInteger)i;
   if(rows[i].tab==target) targetRow=(NSInteger)i;
  }
  if(sourceRow<0 || targetRow<0) { fprintf(stderr,"SLATE_VERTICAL_DROP failures=1 missing-row\n"); return; }
  NSDraggingSession* session=(NSDraggingSession*)[NSObject new];
  [self beginSidebarTabGesture:source];
  [self tableView:self.tabList draggingSession:session willBeginAtPoint:NSZeroPoint forRowIndexes:[NSIndexSet indexSetWithIndex:sourceRow]];
  const BOOL captured=self.splitDragBaseTab==original;
  SlateVerifyDrag* drag=[SlateVerifyDrag new];
  drag.draggingSource=self.tabList;
  drag.draggingPasteboard=[NSPasteboard pasteboardWithUniqueName];
  [drag.draggingPasteboard writeObjects:@[[self tableView:self.tabList pasteboardWriterForRow:sourceRow]]];
  BOOL accepted=NO;
  NSDragOperation valid=NSDragOperationNone;
  if(pageDrop) {
   const BOOL left=[parts[2] isEqual:@"left"];
   [self syncPageGeometry];
   const NSRect targetFrame=left ? self.splitLeftTarget.frame : self.splitRightTarget.frame;
   CGFloat edge=slate::SplitDragIntent::edge_band(NSWidth(self.content.bounds))/2;
   drag.draggingLocation=[self.content convertPoint:NSMakePoint(left ? edge : NSWidth(self.content.bounds)-edge,NSMidY(self.content.bounds)) toView:nil];
   [self.content draggingEntered:(id<NSDraggingInfo>)drag];
   [NSThread sleepForTimeInterval:slate::SplitDragIntent::hold_seconds+0.02];
   valid=[self.content draggingUpdated:(id<NSDraggingInfo>)drag];
   accepted=[self.content prepareForDragOperation:(id<NSDraggingInfo>)drag] && [self.content performDragOperation:(id<NSDraggingInfo>)drag];
  } else {
   const NSRect row=[self.tabList rectOfRow:targetRow];
   drag.draggingLocation=[self.tabList convertPoint:NSMakePoint(NSMidX(row),NSMidY(row)) toView:nil];
   [self tableView:self.tabList validateDrop:(id<NSDraggingInfo>)drag proposedRow:targetRow proposedDropOperation:NSTableViewDropOn];
   [NSThread sleepForTimeInterval:slate::SplitDragIntent::hold_seconds+0.02];
   valid=[self tableView:self.tabList validateDrop:(id<NSDraggingInfo>)drag proposedRow:targetRow proposedDropOperation:NSTableViewDropOn];
   accepted=[self tableView:self.tabList acceptDrop:(id<NSDraggingInfo>)drag row:targetRow dropOperation:NSTableViewDropOn];
  }
  [self tableView:self.tabList draggingSession:session endedAtPoint:[self.window convertPointToScreen:drag.draggingLocation] operation:accepted ? NSDragOperationMove : NSDragOperationNone];
  [drag.draggingPasteboard releaseGlobally];
  const BOOL paired=workspace.same_pair(source,target) && workspace.visible_for(model.selected());
  fprintf(stderr,"SLATE_VERTICAL_DROP page=%d captured=%d accepted=%d paired=%d failures=%d\n",(int)pageDrop,(int)captured,(int)accepted,(int)paired,!(captured && accepted && paired==pageDrop && valid==NSDragOperationMove));
  return;
 }
 if([line hasPrefix:@"nativepip "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "];
  if(parts.count!=3) return;
  const TabId tabId=(TabId)[parts[1] longLongValue];
  const BOOL active=[parts[2] boolValue];
  WKWebView* page=[self webViewForTab:tabId];
  auto it=runtimes.find(tabId);
  if(!active && it!=runtimes.end() && it->second.host.superview==self.content) {
   // Reproduce WebKit returning the formerly floated surface atop the page.
   [self.content addSubview:it->second.host positioned:NSWindowAbove relativeTo:nil];
   it->second.host.hidden=NO;
  }
  SEL selector=NSSelectorFromString(@"_webView:hasVideoInPictureInPictureDidChange:");
  if([page.navigationDelegate respondsToSelector:selector])
   ((void (*)(id,SEL,WKWebView*,BOOL))objc_msgSend)(page.navigationDelegate,selector,page,active);
  return;
 }
 if([line hasPrefix:@"inactivepipframe "]) {
  const TabId tabId=(TabId)[line substringFromIndex:17].longLongValue;
  WKWebView* page=[self webViewForTab:tabId];
  SlateVerifyMessage* message=[SlateVerifyMessage new];
  message.name=@"slateMedia";
  message.body=@{@"frame_id":@"adfixture",@"pip":@NO,@"video":@NO};
  [(id<WKScriptMessageHandler>)page.navigationDelegate userContentController:page.configuration.userContentController didReceiveScriptMessage:(WKScriptMessage*)message];
  message.name=@"slatePiP";
  message.body=@{@"frame_id":@"adfixture",@"active":@NO};
  [(id<WKScriptMessageHandler>)page.navigationDelegate userContentController:page.configuration.userContentController didReceiveScriptMessage:(WKScriptMessage*)message];
  return;
 }
 if([line hasPrefix:@"checkpiptab "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "];
  if(parts.count!=3) return;
  auto it=runtimes.find((TabId)[parts[1] longLongValue]);
  const BOOL active=it!=runtimes.end() && it->second.pip_active;
  fprintf(stderr,"SLATE_PIP_FRAME_CHECK active=%d failures=%d\n",(int)active,active!=[parts[2] boolValue]);
  return;
 }
 // Report a playing surface on a fixture without a video. WebKit declines
 // PiP, exercising the real entry timeout without depending on OS gestures.
 if([line isEqual:@"simulatepipdecline"]) {
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end()) {
   it->second.video_playing=true;
   it->second.user_started_media=true;
  }
  return;
 }
 if([line hasPrefix:@"checkpendingpip "]) {
  const TabId id=(TabId)[line substringFromIndex:16].longLongValue;
  auto it=runtimes.find(id);
  const BOOL pending=it!=runtimes.end() && it->second.auto_pip_origin==1 && !it->second.pip_active;
  fprintf(stderr,"SLATE_PENDING_PIP_CHECK tab=%llu pending=%d failures=%d\n",(unsigned long long)id,(int)pending,!pending);
  return;
 }
 if([line hasPrefix:@"checkhidden "]) {
  const TabId id=(TabId)[line substringFromIndex:12].longLongValue;
  auto it=runtimes.find(id);
  const BOOL hidden=it!=runtimes.end() && it->second.host.hidden;
  fprintf(stderr,"SLATE_HIDDEN_CHECK tab=%llu hidden=%d pip=%d pending_pip=%d failures=%d\n",
   (unsigned long long)id,(int)hidden,it!=runtimes.end() ? (int)it->second.pip_active : 0,
   it!=runtimes.end() ? it->second.auto_pip_origin : 0,!hidden);
  return;
 }
 if([line isEqual:@"checksplit"]) {
  const auto left=runtimes.find(workspace.left), right=runtimes.find(workspace.right);
 fprintf(stderr,"SLATE_VERIFY split=%d left=%llu right=%llu active=%llu ratio=%.3f left_frame=%s right_frame=%s left_hidden=%d right_hidden=%d overlay=%d\n",
   (int)workspace.split(),(unsigned long long)workspace.left,(unsigned long long)workspace.right,
   (unsigned long long)model.selected(),workspace.ratio,
   left!=runtimes.end() && left->second.host ? NSStringFromRect(left->second.host.frame).UTF8String : "none",
   right!=runtimes.end() && right->second.host ? NSStringFromRect(right->second.host.frame).UTF8String : "none",
   left!=runtimes.end() && left->second.host ? (int)left->second.host.hidden : -1,
   right!=runtimes.end() && right->second.host ? (int)right->second.host.hidden : -1,
   (int)!self.splitOverlay.hidden);
  fprintf(stderr,"SLATE_VERIFY content placeholder_hidden=%d home_hidden=%d selected_live=%d content_children=%lu\n",
   (int)self.placeholder.hidden,(int)self.homeView.hidden,(int)model.live(model.selected()),(unsigned long)self.content.subviews.count);
  for(TabId pane : {workspace.left,workspace.right}) {
   auto it=runtimes.find(pane);
   if(it==runtimes.end()) continue;
   NSView* host=it->second.host;
   NSView* page=host.subviews.firstObject;
   fprintf(stderr,"SLATE_VERIFY pane=%llu host=%p host_order=%lu page=%p page_class=%s page_hidden=%d page_frame=%s\n",
    (unsigned long long)pane,host,(unsigned long)(host ? [self.content.subviews indexOfObject:host] : NSNotFound),
    page,page ? NSStringFromClass(page.class).UTF8String : "none",page ? (int)page.hidden : -1,
    page ? NSStringFromRect(page.frame).UTF8String : "none");
  }
  return;
 }
 if([line hasPrefix:@"snapshotpane "]) {
  NSArray<NSString*>* pieces=[line componentsSeparatedByString:@" "];
  if(pieces.count<3) return;
  const TabId pane=[pieces[1] isEqualToString:@"left"] ? workspace.left : workspace.right;
  auto it=runtimes.find(pane);
  WKWebView* view=it!=runtimes.end() ? (WKWebView*)it->second.host.subviews.firstObject : nil;
  if(![view isKindOfClass:WKWebView.class]) return;
  NSString* path=pieces[2];
  [view takeSnapshotWithConfiguration:nil completionHandler:^(NSImage* image,NSError* error) {
   NSData* tiff=image.TIFFRepresentation;
   NSBitmapImageRep* rep=tiff ? [NSBitmapImageRep imageRepWithData:tiff] : nil;
   NSData* png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
   if(png) [png writeToFile:path atomically:YES];
   fprintf(stderr,"SLATE_VERIFY snapshotpane side=%s bytes=%lu error=%s\n",pieces[1].UTF8String,(unsigned long)png.length,error ? error.localizedDescription.UTF8String : "none");
  }];
  return;
 }
 if([line hasPrefix:@"splitpreview "]) {
  const BOOL right=[line containsString:@"right"];
  const auto pieces=[line componentsSeparatedByString:@" "];
  TabId identifier=pieces.count>2 ? (TabId)[pieces[2] longLongValue] : model.selected();
  [self syncPageGeometry];
  NSRect target=right ? self.splitRightTarget.frame : self.splitLeftTarget.frame;
  CGFloat edge=slate::SplitDragIntent::edge_band(NSWidth(self.content.bounds))/2;
  NSPoint windowPoint=[self.content convertPoint:NSMakePoint(right ? NSWidth(self.content.bounds)-edge : edge,NSMidY(self.content.bounds)) toView:nil];
  NSPoint screenPoint=[self.window convertPointToScreen:windowPoint];
  [self updateSplitDragAtScreenPoint:screenPoint tab:identifier base:model.selected()];
  return;
 }
 if([line hasPrefix:@"tabstyle "]) {
  NSString* arg = [[line substringFromIndex:9] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  self.tabStyle = ([arg isEqualToString:@"regular"] || [arg isEqualToString:@"1"]) ? 1 : 0;
  [self applyTabStyle];
  [self persistUiPrefs];
  return;
 }
 if([line isEqual:@"windowsize"]) {
  fprintf(stderr, "SLATE_VERIFY window_width=%.1f window_height=%.1f tab_pills_width=%.1f\n",
          self.window.frame.size.width, self.window.frame.size.height, self.tabStripWidth.constant);
  return;
 }
 if([line hasPrefix:@"setwindowsize "]) {
  NSArray* parts = [[line substringFromIndex:14] componentsSeparatedByString:@" "];
  if(parts.count == 2) {
   CGFloat w = [parts[0] doubleValue];
   CGFloat h = [parts[1] doubleValue];
   NSRect f = self.window.frame;
   f.size.width = w;
   f.size.height = h;
   [self.window setFrame:f display:YES animate:NO];
   [self windowDidResize:[NSNotification notificationWithName:NSWindowDidResizeNotification object:self.window]];
   fprintf(stderr, "SLATE_VERIFY setwindowsize target_w=%.1f target_h=%.1f actual_w=%.1f actual_h=%.1f tab_pills_width=%.1f\n",
           w, h, self.window.frame.size.width, self.window.frame.size.height, self.tabStripWidth.constant);
  }
  return;
 }
 if([line hasPrefix:@"verifywindowkey "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "];
  if(parts.count!=3) return;
  SlateDetachedTabWindow* controller=[parts[1] isEqual:@"main"] ? nil : self.detachedTabs[@([parts[1] longLongValue])];
  NSWindow* window=controller ? controller.window : self.window;
  [window makeKeyAndOrderFront:nil];
  NSString* shortcut=parts[2]; unsigned short code=0; NSString* chars=@"";
  NSEventModifierFlags flags=NSEventModifierFlagCommand;
  if([shortcut isEqual:@"t"]) { code=17; chars=@"t"; }
  else if([shortcut isEqual:@"w"] || [shortcut isEqual:@"shiftw"]) { code=13; chars=@"w"; if([shortcut isEqual:@"shiftw"]) flags|=NSEventModifierFlagShift; }
  else if([shortcut isEqual:@"n"]) { code=45; chars=@"n"; }
  else if([shortcut isEqual:@"plus"]) { code=24; chars=@"="; }
  else if([shortcut isEqual:@"minus"]) { code=27; chars=@"-"; }
  else if([shortcut isEqual:@"zero"]) { code=29; chars=@"0"; }
  else if([shortcut isEqual:@"next"] || [shortcut isEqual:@"prev"]) { code=48; chars=@"\t"; flags=NSEventModifierFlagControl; if([shortcut isEqual:@"prev"]) flags|=NSEventModifierFlagShift; }
  else if([shortcut isEqual:@"1"]) { code=18; chars=@"1"; }
  else if([shortcut isEqual:@"9"]) { code=25; chars=@"9"; }
  else return;
  NSEvent* key=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:window.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];
  [NSApp sendEvent:key];
  if(flags&NSEventModifierFlagControl) {
   NSEvent* release=[NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:59];
   [NSApp sendEvent:release];
  }
  return;
 }
 if([line hasPrefix:@"verifymouseintent "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=3) return;
  const TabId source=[parts[1] longLongValue],base=model.selected();
  NSString* mode=parts[2];
  const BOOL row=[mode hasPrefix:@"row"];
  const BOOL hold=[mode hasSuffix:@"hold"];
  const BOOL leave=[mode isEqual:@"leave"],back=[mode isEqual:@"return"],escape=[mode isEqual:@"escape"];
  [self hideSplitDrag]; [self.window makeKeyAndOrderFront:nil]; [self.window.contentView layoutSubtreeIfNeeded]; [self syncPageGeometry];
  SlateTabPill* pill=[self pillViewForTabId:source];
  const NSPoint start=[pill convertPoint:NSMakePoint(NSMidX(pill.bounds),NSMidY(pill.bounds)) toView:nil];
  const NSRect targetFrame=self.splitLeftTarget.frame;
  NSPoint target=[self.content convertPoint:NSMakePoint(slate::SplitDragIntent::edge_band(NSWidth(self.content.bounds))/2,NSMidY(self.content.bounds)) toView:nil];
  if(row) {
   SlateTabPill* other=[self pillViewForTabId:base];
   target=[other convertPoint:NSMakePoint(NSMidX(other.bounds),NSMidY(other.bounds)) toView:nil];
  }
  const NSPoint end=back ? start : leave ? [self.content convertPoint:NSMakePoint(NSMidX(self.content.bounds),NSMidY(self.content.bounds)) toView:nil] : target;
  const auto mouse=[&](NSEventType type,NSPoint point) { return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0 windowNumber:self.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:type==NSEventTypeLeftMouseUp ? 0 : 1]; };
  NSEvent* drag=mouse(NSEventTypeLeftMouseDragged,target);
  NSEvent* up=mouse(NSEventTypeLeftMouseUp,end);
  NSEvent* finishDrag=mouse(NSEventTypeLeftMouseDragged,end);
  NSEvent* cancel=[NSEvent keyEventWithType:NSEventTypeKeyDown location:start modifierFlags:0 timestamp:0 windowNumber:self.window.windowNumber context:nil characters:@"\x1b" charactersIgnoringModifiers:@"\x1b" isARepeat:NO keyCode:53];
  NSView* originalHost=runtimes.contains(source) ? runtimes.at(source).host : nil;
  if(hold || leave || back || escape) {
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.5*NSEC_PER_SEC)),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
    if(escape) [NSApp postEvent:cancel atStart:NO];
    else { if(leave || back) [NSApp postEvent:finishDrag atStart:NO]; [NSApp postEvent:up atStart:NO]; }
   });
  } else [NSApp postEvent:up atStart:YES];
  [NSApp postEvent:drag atStart:YES];
  [NSApp sendEvent:mouse(NSEventTypeLeftMouseDown,start)];
  const BOOL split=workspace.same_pair(source,base),detached=self.detachedTabs[@(source)]!=nil;
  const BOOL sameHost=originalHost && runtimes.contains(source) && runtimes.at(source).host==originalHost;
  const BOOL shouldDetach=!hold && !row && !back && !escape;
  const BOOL valid=sameHost && split==(hold && !row) && detached==shouldDetach && self.splitOverlay.hidden;
  fprintf(stderr,"SLATE_MOUSE_INTENT mode=%s split=%d detached=%d same_host=%d failures=%d\n",mode.UTF8String,(int)split,(int)detached,(int)sameHost,!valid);
  if(split) [self exitSplitView:nil];
  if(detached) [self moveTab:source toWindow:nil before:0];
  [self activateTab:base];
  return;
 }
 if([line hasPrefix:@"verifywindowdrag "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=3 || ![parts[2] isEqual:@"page"]) return;
  const TabId id=[parts[1] longLongValue];
  [self activateTab:id];
  SlateDetachedTabWindow* controller=self.detachedTabs[@(id)];
  NSWindow* window=controller ? controller.window : self.window;
  [window makeKeyAndOrderFront:nil]; [window.contentView layoutSubtreeIfNeeded];
  NSView* pill=controller ? controller.tabPills[@(id)] : [self pillViewForTabId:id];
  NSView* page=controller ? controller.pageContainer : self.content;
  NSPoint start=[pill convertPoint:NSMakePoint(NSMidX(pill.bounds),NSMidY(pill.bounds)) toView:nil];
  NSPoint end=[page convertPoint:NSMakePoint(NSMidX(page.bounds),NSMidY(page.bounds)) toView:nil];
  for(NSNumber* type in @[@(NSEventTypeLeftMouseUp),@(NSEventTypeLeftMouseDragged)]) {
   NSEvent* next=[NSEvent mouseEventWithType:(NSEventType)type.integerValue location:end modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:type.integerValue==NSEventTypeLeftMouseUp ? 0 : 1];
   [NSApp postEvent:next atStart:YES];
  }
  NSEvent* down=[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:start modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
  [NSApp sendEvent:down]; return;
 }
 if([line hasPrefix:@"verifywindowclick "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=3) return;
  SlateDetachedTabWindow* controller=self.detachedTabs[@([parts[1] longLongValue])];
  SlateDetachedTabPill* pill=controller.tabPills[@([parts[2] longLongValue])];
  [controller.window makeKeyAndOrderFront:nil];
  [controller.tabCanvas scrollRectToVisible:pill.frame];
  NSPoint point=[pill convertPoint:NSMakePoint(NSMidX(pill.bounds),NSMidY(pill.bounds)) toView:nil];
  NSEvent* up=[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:point modifierFlags:0 timestamp:0 windowNumber:controller.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0];
  [NSApp postEvent:up atStart:YES];
  NSEvent* down=[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0 timestamp:0 windowNumber:controller.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
  [NSApp sendEvent:down]; return;
 }
 if([line hasPrefix:@"verifywindowplus "]) {
  SlateDetachedTabWindow* window=self.detachedTabs[@([[line substringFromIndex:17] longLongValue])];
  [window.window makeKeyAndOrderFront:nil]; [window.addButton performClick:nil]; return;
 }
 if([line hasPrefix:@"verifywindowclose "]) {
  const TabId id=[[line substringFromIndex:18] longLongValue];
  SlateDetachedTabWindow* window=self.detachedTabs[@(id)];
  [window.tabPills[@(id)].closeButton performClick:nil]; return;
 }
 if([line hasPrefix:@"windowexec "]) {
  const NSRange space=[line rangeOfString:@" " options:0 range:NSMakeRange(11,line.length-11)];
  if(space.location!=NSNotFound) {
   const TabId id=[[line substringWithRange:NSMakeRange(11,space.location-11)] longLongValue];
   if(auto it=runtimes.find(id);it!=runtimes.end() && it->second.engine) it->second.engine->execute_script([line substringFromIndex:space.location+1].UTF8String);
  }
  return;
 }
 if([line hasPrefix:@"verifydrop "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; if(parts.count!=4) return;
  const TabId identifier=[parts[1] longLongValue], before=[parts[3] longLongValue];
  SlateDetachedTabWindow* controller=[parts[2] isEqual:@"main"] ? nil : self.detachedTabs[@([parts[2] longLongValue])];
  NSWindow* window=controller ? controller.window : self.window;
  [window makeKeyAndOrderFront:nil]; [window.contentView layoutSubtreeIfNeeded];
  NSView* bar=controller ? controller.tabScroll : (self.verticalTabs ? self.sidebar : self.tabCluster);
  NSRect rect=[window convertRectToScreen:[bar convertRect:bar.bounds toView:nil]];
  NSPoint point=NSMakePoint(NSMaxX(rect)-12,NSMidY(rect));
  if(before) {
   NSView* pill=controller ? controller.tabPills[@(before)] : [self pillViewForTabId:before];
   if(controller) [controller.tabCanvas scrollRectToVisible:pill.frame];
   rect=[window convertRectToScreen:[pill convertRect:pill.bounds toView:nil]];
   point=NSMakePoint(NSMidX(rect)-2,NSMidY(rect));
  }
  const BOOL moved=[self dropTab:identifier atScreenPoint:point];
  fprintf(stderr,"SLATE_WINDOW_DROP tab=%llu moved=%d\n",(unsigned long long)identifier,moved);
  return;
 }
 if([line hasPrefix:@"verifywindow "]) {
  static NSMutableDictionary<NSNumber*,NSValue*>* originals=[NSMutableDictionary dictionary];
  NSArray* fields=[line componentsSeparatedByString:@" "]; if(fields.count!=4) return;
  const BOOL main=[fields[1] isEqual:@"main"];
  SlateDetachedTabWindow* controller=main ? nil : self.detachedTabs[@([fields[1] longLongValue])];
  const TabId active=[fields[2] longLongValue];
  NSMutableArray* actual=[NSMutableArray array];
  if(main) for(TabId id:[self orderedIds]) [actual addObject:[NSString stringWithFormat:@"%llu",(unsigned long long)id]];
  else for(NSNumber* key in controller.tabIds) [actual addObject:key.stringValue];
  int failures=![[actual componentsJoinedByString:@","] isEqual:fields[3]];
  if((main ? model.selected() : controller.tabId)!=active) ++failures;
  NSWindow* window=main ? self.window : controller.window;
  if(!window || !window.visible) ++failures;
  NSSet* controllers=[NSSet setWithArray:self.detachedTabs.allValues];
  for(const auto& tab:model.tabs()) {
   NSUInteger owners=0;
   for(SlateDetachedTabWindow* candidate in controllers) if([candidate.tabIds containsObject:@(tab.id)]) ++owners;
   if(owners!=(self.detachedTabs[@(tab.id)] ? 1 : 0)) ++failures;
  }
  for(NSString* text in actual) {
   const TabId id=text.longLongValue;
   if(auto it=runtimes.find(id);it!=runtimes.end()) {
    WKWebView* page=[self webViewForTab:id];
    if(!page || page.window!=window) ++failures;
    if(originals[@(id)] && originals[@(id)].pointerValue!=(__bridge void*)page) ++failures;
    if(page && !originals[@(id)]) originals[@(id)]=[NSValue valueWithPointer:(__bridge void*)page];
    const BOOL expected=id==active || (main && workspace.visible_for(active) && workspace.contains(id));
    if(it->second.host.hiddenOrHasHiddenAncestor==expected) ++failures;
    if(expected) {
     NSView* parent=it->second.host.superview;
     NSPoint center=[parent convertPoint:NSMakePoint(NSMidX(it->second.host.bounds),NSMidY(it->second.host.bounds)) fromView:it->second.host];
     NSView* hit=[parent hitTest:center];
     if(![hit isDescendantOf:it->second.host]) ++failures;
    }
   }
  }
  fprintf(stderr,"SLATE_WINDOW_TABS anchor=%s active=%llu ids=%s failures=%d secondary_windows=%lu\n",[fields[1] UTF8String],(unsigned long long)active,[fields[3] UTF8String],failures,(unsigned long)controllers.count);
  return;
 }
 if([line hasPrefix:@"tearoff "]) {
  TabId tid = (TabId)[line substringFromIndex:8].longLongValue;
  [self tearOffTab:tid atScreenPoint:NSMakePoint(200, 200)];
  return;
 }
 if([line hasPrefix:@"reattach "]) {
  TabId tid=(TabId)[line substringFromIndex:9].longLongValue;
  [self reattachTab:tid atScreenPoint:NSZeroPoint];
  return;
 }
 if([line hasPrefix:@"reattachdrop "]) {
  const TabId tid=(TabId)[line substringFromIndex:13].longLongValue;
  NSView* target=self.verticalTabs ? self.sidebar : self.tabCluster;
  const NSRect frame=[self.window convertRectToScreen:[target convertRect:target.bounds toView:nil]];
  const BOOL returned=[self reattachTab:tid atScreenPoint:NSMakePoint(NSMidX(frame),NSMidY(frame))];
  fprintf(stderr,"SLATE_VERIFY reattachdrop tab=%llu returned=%d\n",(unsigned long long)tid,(int)returned);
  return;
 }
 if([line hasPrefix:@"detachedgo "]) {
  NSArray<NSString*>* parts=[line componentsSeparatedByString:@" "];
  if(parts.count>=3) [self navigateDetachedTab:(TabId)parts[1].longLongValue toURL:std::string(parts[2].UTF8String ?: "")];
  return;
 }
 if([line isEqual:@"checkdetached"]) {
  fprintf(stderr,"SLATE_WINDOW_FRAME main=%s\n",NSStringFromRect(self.window.frame).UTF8String);
  fprintf(stderr,"SLATE_VERIFY detached_count=%lu pid=%d main_selected=%llu windows=%lu\n",
   (unsigned long)self.detachedTabs.count,getpid(),(unsigned long long)model.selected(),(unsigned long)NSApp.windows.count);
  for(NSNumber* key in self.detachedTabs) {
   SlateDetachedTabWindow* detached=self.detachedTabs[key];
   fprintf(stderr,"SLATE_WINDOW_FRAME tab=%llu frame=%s\n",key.unsignedLongLongValue,NSStringFromRect(detached.window.frame).UTF8String);
   auto it=runtimes.find(key.unsignedLongLongValue);
   const auto* tab=model.find(key.unsignedLongLongValue);
   fprintf(stderr,"SLATE_VERIFY detached_tab=%llu host_window=%d live=%d host=%p url=%s\n",
    key.unsignedLongLongValue,
    it!=runtimes.end() && it->second.host.window==detached.window,
    it!=runtimes.end() && it->second.engine!=nullptr,
    it!=runtimes.end() ? it->second.host : nil,
    tab ? tab->url.c_str() : "missing");
  }
  return;
 }
 if([line hasPrefix:@"checktab "]) {
  const TabId identifier=(TabId)[line substringFromIndex:9].longLongValue;
  auto it=runtimes.find(identifier);
  fprintf(stderr,"SLATE_VERIFY tab=%llu host_main=%d live=%d host=%p\n",
   (unsigned long long)identifier,it!=runtimes.end() && it->second.host.window==self.window,
   it!=runtimes.end() && it->second.engine!=nullptr,it!=runtimes.end() ? it->second.host : nil);
  return;
 }
 if([line isEqual:@"reload"]) { [self reload:nil]; return; }
 if([line isEqual:@"pin"]) { [self togglePin:nil]; return; }
 if([line isEqual:@"quit"]) { exit(0); }
 if([line isEqual:@"shieldsoff"]) {
  if(shields) { shields->set_mode(slate::ShieldMode::Off); fprintf(stderr,"SLATE_SHIELDS mode=off\n"); [self updateShieldsChrome]; }
  slate::WebKitShields::Shared().SetEnabled(false);
  return;
 }
 if([line isEqual:@"shieldson"]) {
  if(shields) { shields->set_mode(slate::ShieldMode::Standard); fprintf(stderr,"SLATE_SHIELDS mode=standard\n"); [self updateShieldsChrome]; }
  slate::WebKitShields::Shared().SetEnabled(true);
  return;
 }
 if([line isEqual:@"adblockdiag"]) {
  const auto host=[self currentPageHost];
  fprintf(stderr,"SLATE_ADBLOCK global=%d host=%s site_enabled=%d native_ready=%d native_rules=%zu allowed_sites=%zu\n",
   (int)slate::WebKitShields::Shared().IsEnabled(),host.c_str(),
   (int)slate::WebKitShields::Shared().IsSiteEnabled(host),
   (int)slate::WebKitShields::Shared().HasCompiledRules(),
   slate::WebKitShields::Shared().CompiledRuleCount(),
   slate::WebKitShields::Shared().DisabledSites().size());
  return;
 }
 if([line isEqual:@"mediadiag"]) {
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end()) fprintf(stderr,
   "SLATE_MEDIA playing=%d audible=%d user_started=%d primary_frame=%s pip=%d pip_origin=%d suppressed=%d\n",
   (int)it->second.video_playing,(int)it->second.audible,(int)it->second.user_started_media,
   it->second.primary_media_frame.c_str(),(int)it->second.pip_active,
   it->second.auto_pip_origin,(int)it->second.suppress_auto_pip);
  return;
 }
 if([line isEqual:@"pip"]) {
  [self toggleFloatingVideo];
  return;
 }
 if([line isEqual:@"checkpip"]) {
  auto it=runtimes.find(model.selected());
  WKWebView* wv = [self webViewForTab:model.selected()];
  BOOL nativePip = NO;
  BOOL canPip = NO;
  if(wv) {
   SEL isPipSel = NSSelectorFromString(@"_isPictureInPictureActive");
   SEL canPipSel = NSSelectorFromString(@"_canTogglePictureInPicture");
   if([wv respondsToSelector:isPipSel]) {
    nativePip = ((BOOL (*)(id, SEL))objc_msgSend)(wv, isPipSel);
   }
   if([wv respondsToSelector:canPipSel]) {
    canPip = ((BOOL (*)(id, SEL))objc_msgSend)(wv, canPipSel);
   }
  }
  fprintf(stderr, "SLATE_VERIFY checkpip pip_active=%d auto_pip_origin=%d native_pip=%d can_pip=%d float_showing=%d\n",
          (it!=runtimes.end()) ? (int)it->second.pip_active : -1,
          (it!=runtimes.end()) ? (int)it->second.auto_pip_origin : -1,
          (int)nativePip, (int)canPip, (int)self.floatWindow.showing);
  return;
 }
 if([line isEqual:@"playmuted"]) {
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end() && it->second.engine)
   it->second.engine->execute_script("const v=document.querySelector('video, audio'); if(v){v.muted=true; v.play();}");
  return;
 }
 if([line hasPrefix:@"go "]) {
  self.address.stringValue=[[line substringFromIndex:3] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  [self navigate:nil];
  return;
 }
 if([line hasPrefix:@"select "]) {
  [self activateTab:(TabId)[line substringFromIndex:7].longLongValue];
  return;
 }
 if([line hasPrefix:@"sleep "]) {
  self.verifyDelay=MAX(0.25,[line substringFromIndex:6].doubleValue);
  return;
 }
 if([line hasPrefix:@"sidebarwidth "]) {
  CGFloat w=[line substringFromIndex:13].doubleValue;
  [self setSidebarWidthLive:w];
  [self persistSidebarWidth];
  fprintf(stderr,"SLATE_VERIFY sidebarwidth=%.1f\n",self.sidebarUserWidth);
  return;
 }
 if([line hasPrefix:@"snap "]) {
  NSString* path=[[line substringFromIndex:5] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSBitmapImageRep* rep=[self.window.contentView bitmapImageRepForCachingDisplayInRect:self.window.contentView.bounds];
  [self.window.contentView cacheDisplayInRect:self.window.contentView.bounds toBitmapImageRep:rep];
  NSButton* closeBtn=[self.window standardWindowButton:NSWindowCloseButton];
  if(closeBtn && closeBtn.superview && closeBtn.superview != self.trafficCluster && !closeBtn.isHidden && closeBtn.alphaValue > 0) {
   NSView* tbView = closeBtn.superview;
   NSRect trafficRect = NSMakeRect(0, 0, 80, NSHeight(tbView.bounds));
   NSRect trafficInWin = [tbView convertRect:trafficRect toView:nil];
   NSRect trafficInContent = [self.window.contentView convertRect:trafficInWin fromView:nil];
   NSBitmapImageRep* tbRep = [tbView bitmapImageRepForCachingDisplayInRect:trafficRect];
   [tbView cacheDisplayInRect:trafficRect toBitmapImageRep:tbRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   [tbRep drawInRect:trafficInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  if(self.suggestPanel.isVisible && self.suggestPanel.contentView) {
   NSRect panelScreen = self.suggestPanel.frame;
   NSRect panelInWin = [self.window convertRectFromScreen:panelScreen];
   NSRect panelInContent = [self.window.contentView convertRect:panelInWin fromView:nil];
   NSBitmapImageRep* panelRep = [self.suggestPanel.contentView bitmapImageRepForCachingDisplayInRect:self.suggestPanel.contentView.bounds];
   [self.suggestPanel.contentView cacheDisplayInRect:self.suggestPanel.contentView.bounds toBitmapImageRep:panelRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:panelInContent xRadius:14 yRadius:14];
   [clip addClip];
   [panelRep drawInRect:panelInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  if([SlateDownloadsPanel sharedPanel].isVisible && [SlateDownloadsPanel sharedPanel].contentView) {
   NSRect panelScreen = [SlateDownloadsPanel sharedPanel].frame;
   NSRect panelInWin = [self.window convertRectFromScreen:panelScreen];
   NSRect panelInContent = [self.window.contentView convertRect:panelInWin fromView:nil];
   NSBitmapImageRep* panelRep = [[SlateDownloadsPanel sharedPanel].contentView bitmapImageRepForCachingDisplayInRect:[SlateDownloadsPanel sharedPanel].contentView.bounds];
   [[SlateDownloadsPanel sharedPanel].contentView cacheDisplayInRect:[SlateDownloadsPanel sharedPanel].contentView.bounds toBitmapImageRep:panelRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:panelInContent xRadius:12 yRadius:12];
   [clip addClip];
   [panelRep drawInRect:panelInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  if([SlateSiteCardPanel isShown] && [SlateSiteCardPanel sharedPanel].contentView) {
   NSRect panelScreen = [SlateSiteCardPanel sharedPanel].frame;
   NSRect panelInWin = [self.window convertRectFromScreen:panelScreen];
   NSRect panelInContent = [self.window.contentView convertRect:panelInWin fromView:nil];
   NSBitmapImageRep* panelRep = [[SlateSiteCardPanel sharedPanel].contentView bitmapImageRepForCachingDisplayInRect:[SlateSiteCardPanel sharedPanel].contentView.bounds];
   [[SlateSiteCardPanel sharedPanel].contentView cacheDisplayInRect:[SlateSiteCardPanel sharedPanel].contentView.bounds toBitmapImageRep:panelRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:panelInContent xRadius:12 yRadius:12];
   [clip addClip];
   [panelRep drawInRect:panelInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  if([SlateBookmarksDropdown isShown] && [SlateBookmarksDropdown sharedDropdown].contentView) {
   NSRect panelScreen = [SlateBookmarksDropdown sharedDropdown].frame;
   NSRect panelInWin = [self.window convertRectFromScreen:panelScreen];
   NSRect panelInContent = [self.window.contentView convertRect:panelInWin fromView:nil];
   NSBitmapImageRep* panelRep = [[SlateBookmarksDropdown sharedDropdown].contentView bitmapImageRepForCachingDisplayInRect:[SlateBookmarksDropdown sharedDropdown].contentView.bounds];
   [[SlateBookmarksDropdown sharedDropdown].contentView cacheDisplayInRect:[SlateBookmarksDropdown sharedDropdown].contentView.bounds toBitmapImageRep:panelRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:panelInContent xRadius:14 yRadius:14];
   [clip addClip];
   [panelRep drawInRect:panelInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  if([SlateBookmarksPanel isShown] && [SlateBookmarksPanel sharedPanel].contentView) {
   NSRect panelScreen = [SlateBookmarksPanel sharedPanel].frame;
   NSRect panelInWin = [self.window convertRectFromScreen:panelScreen];
   NSRect panelInContent = [self.window.contentView convertRect:panelInWin fromView:nil];
   NSBitmapImageRep* panelRep = [[SlateBookmarksPanel sharedPanel].contentView bitmapImageRepForCachingDisplayInRect:[SlateBookmarksPanel sharedPanel].contentView.bounds];
   [[SlateBookmarksPanel sharedPanel].contentView cacheDisplayInRect:[SlateBookmarksPanel sharedPanel].contentView.bounds toBitmapImageRep:panelRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:panelInContent xRadius:14 yRadius:14];
   [clip addClip];
   [panelRep drawInRect:panelInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  if(self.suggestPanel.isVisible && self.suggestPanel.contentView) {
   NSRect panelScreen = self.suggestPanel.frame;
   NSRect panelInWin = [self.window convertRectFromScreen:panelScreen];
   NSRect panelInContent = [self.window.contentView convertRect:panelInWin fromView:nil];
   NSBitmapImageRep* panelRep = [self.suggestPanel.contentView bitmapImageRepForCachingDisplayInRect:self.suggestPanel.contentView.bounds];
   [self.suggestPanel.contentView cacheDisplayInRect:self.suggestPanel.contentView.bounds toBitmapImageRep:panelRep];
   NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
   [NSGraphicsContext saveGraphicsState];
   [NSGraphicsContext setCurrentContext:ctx];
   NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:panelInContent xRadius:14 yRadius:14];
   [clip addClip];
   [panelRep drawInRect:panelInContent];
   [NSGraphicsContext restoreGraphicsState];
  }
  NSData* png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  [png writeToFile:path atomically:YES];
  fprintf(stderr,"SLATE_VERIFY snap saved to %s bytes=%lu\n",path.UTF8String,(unsigned long)png.length);
  return;
 }
 if([line hasPrefix:@"searchdownloads "] || [line isEqual:@"searchdownloads"]) {
  SlateDownloadsPanel* panel=SlateDownloadsPanel.sharedPanel;
  NSSearchField* search=[panel valueForKey:@"_search"];
  search.stringValue=line.length>16 ? [line substringFromIndex:16] : @""; [panel refreshList];
  NSTableView* table=[panel valueForKey:@"_table"];
  fprintf(stderr,"SLATE_DOWNLOAD_SEARCH rows=%ld\n",(long)table.numberOfRows);
  return;
 }
 if([line hasPrefix:@"filterdownloads "]) {
  SlateDownloadsPanel* panel=SlateDownloadsPanel.sharedPanel;
  NSSegmentedControl* filter=[panel valueForKey:@"_filter"];
  filter.selectedSegment=MAX(0,MIN(2,[line substringFromIndex:16].integerValue));
  [panel refreshList]; NSTableView* table=[panel valueForKey:@"_table"];
  fprintf(stderr,"SLATE_DOWNLOAD_FILTER rows=%ld\n",(long)table.numberOfRows);
  return;
 }
 if([line isEqual:@"checkdownloads"]) {
  for(SlateDownloadItem* item in SlateDownloadManager.sharedManager.items)
   fprintf(stderr,"SLATE_DOWNLOAD_CHECK state=%ld private=%d bytes=%lld available=%d resume=%d file=%s\n",(long)item.state,item.privateDownload,item.receivedBytes,item.fileAvailable,item.canResume,item.filename.UTF8String);
  return;
 }
 if([line hasPrefix:@"pausedownload "] || [line hasPrefix:@"resumedownload "] || [line hasPrefix:@"canceldownload "]) {
  NSArray* parts=[line componentsSeparatedByString:@" "]; NSInteger index=[parts.lastObject integerValue];
  NSArray* items=SlateDownloadManager.sharedManager.items;
  if(index>=0 && index<(NSInteger)items.count) {
   SlateDownloadItem* item=items[index];
   if([parts.firstObject isEqual:@"pausedownload"]) [item pause];
   else if([parts.firstObject isEqual:@"resumedownload"]) [item resume];
   else [item cancel];
  }
  return;
 }
 if([line hasPrefix:@"snapdownloads "]) {
  SlateDownloadsPanel* panel=SlateDownloadsPanel.sharedPanel;
  NSView* view=panel.contentView;
  NSBitmapImageRep* bitmap=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
  [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[line substringFromIndex:14] atomically:YES];
  return;
 }
 if([line isEqual:@"downloads"]) { [self toggleDownloads:nil]; return; }
 if([line hasPrefix:@"download "]) {
  NSString* u=[[line substringFromIndex:9] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  [[SlateDownloadManager sharedManager] startDownloadFromURL:[NSURL URLWithString:u] suggestedFilename:nil];
  return;
 }
 if([line isEqual:@"customtheme"]) {
  [self chooseCustomAccent:nil];
  fprintf(stderr,"SLATE_VERIFY customtheme shown=%d\n",[SlateThemePanel sharedPanel].isVisible?1:0);
  return;
 }
 if([line hasPrefix:@"granite "]) {
  self.graniteIntensity=[line substringFromIndex:8].doubleValue;
  [self persistUiPrefs];
  [self applyPlateChrome];
  fprintf(stderr,"SLATE_VERIFY granite intensity=%.2f\n",self.graniteIntensity);
  return;
 }
 if([line hasPrefix:@"thememode "]) {
  self.themeMode=[line substringFromIndex:10].intValue;
  [self persistUiPrefs];
  [self applyPlateChrome];
  fprintf(stderr,"SLATE_VERIFY themeMode=%d\n",self.themeMode);
  return;
 }
 if([line hasPrefix:@"tabstyle "]) {
  NSString* style = [[line substringFromIndex:9] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  self.tabStyle = [style isEqualToString:@"regular"] ? 1 : 0;
  [self applyTabStyle];
  [self persistUiPrefs];
  fprintf(stderr,"SLATE_VERIFY tabStyle=%d\n",self.tabStyle);
  return;
 }
 if([line hasPrefix:@"setaccent "]) {
  NSArray* parts = [[line substringFromIndex:10] componentsSeparatedByString:@" "];
  if(parts.count >= 1) {
   self.accentId = parts[0];
   self.accentHex = (parts.count >= 2) ? parts[1] : @"";
   self.accentHex2 = @"";
   [self applyPlateChrome];
   [self persistUiPrefs];
   fprintf(stderr,"SLATE_VERIFY setaccent id=%s hex=%s\n", self.accentId.UTF8String, self.accentHex.UTF8String);
  }
  return;
 }
 if([line hasPrefix:@"bubblecolor "]) {
  NSArray* parts=[[line substringFromIndex:12] componentsSeparatedByString:@" "];
  if(parts.count==2) {
   int idx=[parts[0] intValue];
   NSString* hex=parts[1];
   [[SlateThemePanel sharedPanel] showForSlateDelegate:self];
   [SlateThemePanel sharedPanel].card.canvas.selectedBubbleIndex=idx;
   [[SlateThemePanel sharedPanel].card.canvas setSelectedBubbleHex:hex];
   self.accentId=@"custom";
   self.accentHex=[[SlateThemePanel sharedPanel].card.canvas primaryHex];
   self.accentHex2=[[SlateThemePanel sharedPanel].card.canvas secondaryHex];
   [self applyPlateChrome];
   [self persistUiPrefs];
   fprintf(stderr,"SLATE_VERIFY bubblecolor idx=%d hex=%s accentHex=%s accentHex2=%s\n",
           idx, hex.UTF8String, self.accentHex.UTF8String, self.accentHex2.UTF8String);
  }
  return;
 }
 if([line isEqual:@"nexttab"]) { [self selectNextTab:nil]; return; }
 if([line isEqual:@"prevtab"]) { [self selectPreviousTab:nil]; return; }
 if([line isEqual:@"closetab"]) { [self closeTab:nil]; return; }
 if([line isEqual:@"closealltabs"]) { [self closeAllTabs:nil]; return; }
 if([line isEqual:@"reopenclosedtab"]) { [self reopenClosedTab:nil]; return; }
 if([line isEqual:@"copyurl"]) { [self copyCurrentUrl:nil]; return; }
 if([line isEqual:@"copymarkdown"]) { [self copyCurrentUrlAsMarkdown:nil]; return; }
 if([line isEqual:@"nextspace"]) { [self switchNextSpace]; return; }
 if([line isEqual:@"prevspace"]) { [self switchPreviousSpace]; return; }
 if([line hasPrefix:@"space "]) {
  NSInteger idx = [line substringFromIndex:6].integerValue;
  [self switchSpaceAtIndex:idx];
  return;
 }
 if([line hasPrefix:@"newspace "]) {
  NSString* name = [[line substringFromIndex:9] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  [self.spacesManager addSpaceNamed:name icon:nil sharesSignIns:NO];
  [self.sidebarFoot updateDoors];
  [self rebuildSpacesMenu];
  [self updateSpaceBadge];
  fprintf(stderr, "SLATE_VERIFY newspace named=%s total=%lu\n", name.UTF8String, (unsigned long)self.spacesManager.spaces.count);
  return;
 }
 if([line isEqual:@"checkspace"]) {
  SlateSpace* cur = self.spacesManager.currentSpace;
  fprintf(stderr, "SLATE_VERIFY space id=%s name=%s icon=%s shares=%d total=%lu parked=%lu\n",
          cur.identifier.UTF8String, cur.name.UTF8String, cur.symbol.UTF8String,
          cur.sharesSignIns ? 1 : 0, (unsigned long)self.spacesManager.spaces.count,
          (unsigned long)self.spacesManager.parkedTabs.count);
  return;
 }
 if([line hasPrefix:@"checkwindowcontrols "]) {
  const BOOL expectedFullScreen=[line substringFromIndex:20].intValue!=0;
  const BOOL fullScreen=(self.window.styleMask & NSWindowStyleMaskFullScreen)!=0;
  [self layoutTrafficLights];
  [self.window.contentView layoutSubtreeIfNeeded];
  NSView* root=self.window.contentView;
  int failures=fullScreen!=expectedFullScreen;
  if(fullScreen) {
   failures+=self.trafficCluster.hiddenOrHasHiddenAncestor || self.fullScreenTrafficButtons.count!=3;
   NSRect controls=[self.trafficCluster convertRect:self.trafficCluster.bounds toView:root];
   NSRect nav=[self.navCluster convertRect:self.navCluster.bounds toView:root];
   NSRect page=[self.content convertRect:self.content.bounds toView:root];
   failures+=!NSContainsRect(root.bounds,controls) || NSIntersectsRect(controls,nav) || NSIntersectsRect(controls,page);
   for(NSButton* button in self.fullScreenTrafficButtons) {
    NSPoint center=[button convertPoint:NSMakePoint(NSMidX(button.bounds),NSMidY(button.bounds)) toView:root.superview];
    NSView* hit=[root hitTest:center];
    failures+=button.hiddenOrHasHiddenAncestor || button.window!=self.window ||
     !(hit==button || [hit isDescendantOf:button]);
    if(fullScreen && button.action==@selector(performMiniaturize:)) failures+=button.enabled;
    else failures+=!button.enabled || button.target!=self.window;
   }
  } else {
   failures+=!self.trafficCluster.hidden;
   for(NSWindowButton kind : {NSWindowCloseButton,NSWindowMiniaturizeButton,NSWindowZoomButton}) {
    NSButton* button=[self.window standardWindowButton:kind];
    failures+=!button || button.window!=self.window || button.hiddenOrHasHiddenAncestor || button.alphaValue<=0;
   }
  }
  fprintf(stderr,"SLATE_WINDOW_CONTROLS fullscreen=%d vertical=%d collapsed=%d failures=%d\n",
   (int)fullScreen,(int)self.verticalTabs,(int)self.tabsCollapsed,failures);
  return;
 }
 if([line isEqual:@"exitfullscreenbutton"]) {
  for(NSButton* button in self.fullScreenTrafficButtons)
   if(button.action==@selector(toggleFullScreen:) && !self.trafficCluster.hidden) [button performClick:nil];
  return;
 }
 if([line isEqual:@"checktraffic"]) {
  NSButton* close = [self.window standardWindowButton:NSWindowCloseButton];
  NSRect closeInWin = close && close.superview ? [close.superview convertRect:close.frame toView:nil] : NSZeroRect;
  CGFloat distFromTop = close ? (NSHeight(self.window.frame) - NSMaxY(closeInWin)) : -1.0;
  CGFloat centerYFromTop = close ? (NSHeight(self.window.frame) - NSMidY(closeInWin)) : -1.0;
  fprintf(stderr, "SLATE_VERIFY checktraffic mode=%ld closeX=%.1f closeY=%.1f winY=%.1f distFromTop=%.1f centerYFromTop=%.1f\n",
          (long)[self trafficLayoutMode], close ? close.frame.origin.x : -1.0, close ? close.frame.origin.y : -1.0,
          closeInWin.origin.y, distFromTop, centerYFromTop);
  return;
 }
 if([line isEqual:@"newincognitotab"]) {
  [self newIncognitoTab:nil];
  const auto* tab = model.find(model.selected());
  fprintf(stderr,"SLATE_VERIFY incognito tab=%lld is_incognito=%d badge_visible=%d\n",
          model.selected(), tab ? (tab->incognito ? 1 : 0) : 0, self.stealthBadge.hidden ? 0 : 1);
  return;
 }
 if([line isEqual:@"checktablist"]) {
  NSScrollView* scroll = self.tabList.enclosingScrollView;
  NSTableColumn* col = self.tabList.tableColumns.firstObject;
  fprintf(stderr, "SLATE_TABLIST sidebar=%s hidden=%d scroll=%s hidden=%d tabList=%s hidden=%d rows=%ld colW=%.1f minW=%.1f maxW=%.1f subviews=%lu\n",
          NSStringFromRect(self.sidebar.frame).UTF8String, self.sidebar.isHidden,
          scroll ? NSStringFromRect(scroll.frame).UTF8String : "none", scroll ? scroll.isHidden : -1,
          NSStringFromRect(self.tabList.frame).UTF8String, self.tabList.isHidden,
          (long)self.tabList.numberOfRows,
          col ? col.width : -1.0, col ? col.minWidth : -1.0, col ? col.maxWidth : -1.0,
          (unsigned long)self.tabList.subviews.count);
  for(NSInteger r = 0; r < self.tabList.numberOfRows; ++r) {
   NSTableRowView* rowView = [self.tabList rowViewAtRow:r makeIfNecessary:NO];
   NSView* cellView = [self.tabList viewAtColumn:0 row:r makeIfNecessary:NO];
   fprintf(stderr, "  row %ld: rowView=%p frame=%s cellView=%p frame=%s subviews=%lu\n",
           (long)r, rowView, rowView ? NSStringFromRect(rowView.frame).UTF8String : "none",
           cellView, cellView ? NSStringFromRect(cellView.frame).UTF8String : "none",
           cellView ? (unsigned long)cellView.subviews.count : 0);
   if(cellView && cellView.subviews.count) {
    for(NSView* sv in cellView.subviews) {
     fprintf(stderr, "    subview=%s frame=%s hidden=%d\n", NSStringFromClass(sv.class).UTF8String, NSStringFromRect(sv.frame).UTF8String, sv.isHidden);
    }
   }
  }
  return;
 }
 if([line isEqual:@"fullscreen"]) {
  [self.window toggleFullScreen:nil];
  return;
 }
 if([line isEqual:@"checkgeom"]) {
  auto it=runtimes.find(model.selected());
  NSView* host = (it!=runtimes.end()) ? it->second.host : nil;
  NSView* wv = (host && host.subviews.count) ? host.subviews.firstObject : nil;
  BOOL isFs = (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
  NSView* root = self.window.contentView;
  NSScreen* sc = self.window.screen ?: NSScreen.mainScreen;
  NSRect plateInWin = self.chromePlate ? [self.chromePlate convertRect:self.chromePlate.bounds toView:nil] : NSZeroRect;
  CGFloat leadingInset = plateInWin.origin.x;
  CGFloat trailingInset = self.window.frame.size.width - (plateInWin.origin.x + plateInWin.size.width);
  fprintf(stderr, "SLATE_GEOM isFs=%d vTabs=%d collapsed=%d anim=%d\n"
                  "  win=%s root=%s\n"
                  "  titlebar=%s hConst=%.1f\n"
                  "  sidebar=%s wConst=%.1f\n"
                  "  plate=%s topConst=%.1f leadConst=%.1f\n"
                  "  toolbar=%s content=%s webview=%s\n",
          isFs ? 1 : 0, self.verticalTabs ? 1 : 0, self.tabsCollapsed ? 1 : 0, self.chromeAnimating ? 1 : 0,
          NSStringFromRect(self.window.frame).UTF8String,
          root ? NSStringFromRect(root.frame).UTF8String : "none",
          self.titlebar ? NSStringFromRect(self.titlebar.frame).UTF8String : "none", self.titlebarHeight.constant,
          self.sidebar ? NSStringFromRect(self.sidebar.frame).UTF8String : "none", self.sidebarWidth.constant,
          self.chromePlate ? NSStringFromRect(self.chromePlate.frame).UTF8String : "none", self.plateFromTop.constant, self.plateLeading.constant,
          self.toolbar ? NSStringFromRect(self.toolbar.frame).UTF8String : "none",
          self.content ? NSStringFromRect(self.content.frame).UTF8String : "none",
          wv ? NSStringFromRect(wv.frame).UTF8String : "none");
  if(self.homeView) {
   fprintf(stderr, "  homeView=%s hidden=%d homeBoard=%s brandGroup=%s card=%s\n",
           NSStringFromRect(self.homeView.frame).UTF8String, self.homeView.isHidden,
           self.homeBoard ? NSStringFromRect(self.homeBoard.frame).UTF8String : "none",
           (self.homeBoard && self.homeBoard.brandGroup) ? NSStringFromRect(self.homeBoard.brandGroup.frame).UTF8String : "none",
           (self.homeBoard && self.homeBoard.omniboxCard) ? NSStringFromRect(self.homeBoard.omniboxCard.frame).UTF8String : "none");
  }
  return;
 }
 if([line isEqual:@"settings"]) {
  [self showSettings:nil];
  fprintf(stderr,"SLATE_VERIFY settings shown=%d\n", [SlateSettingsPanel sharedPanel].isVisible?1:0);
  return;
 }
 if([line hasPrefix:@"settingspage "]) {
  NSString* page = [[line substringFromIndex:13] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  [[SlateSettingsPanel sharedPanel] showForSlateDelegate:self selectedPage:page];
  return;
 }
 if([line hasPrefix:@"snapsettings "]) {
  NSString* path=[[line substringFromIndex:13] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  NSWindow* win=[SlateSettingsPanel sharedPanel];
  if(win && win.contentView) {
   NSBitmapImageRep* rep=[win.contentView bitmapImageRepForCachingDisplayInRect:win.contentView.bounds];
   [win.contentView cacheDisplayInRect:win.contentView.bounds toBitmapImageRep:rep];
   NSData* pngData=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
   [pngData writeToFile:path atomically:YES];
   fprintf(stderr,"SLATE_VERIFY snapsettings saved to %s\n", path.UTF8String);
  }
  return;
 }
 if([line isEqual:@"checkvideo"]) {
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end() && it->second.engine) {
   it->second.engine->execute_script(R"JS(
    (function() {
      const v = document.querySelector('video');
      if (!v) return 'NO_VIDEO_ELEMENT';
      return 'src=' + (v.src || v.currentSrc || 'empty') +
             ' paused=' + v.paused +
             ' readyState=' + v.readyState +
             ' currentTime=' + v.currentTime +
             ' duration=' + v.duration +
             ' error=' + (v.error ? (v.error.message || v.error.code) : 'none');
    })();
   )JS");
  }
  return;
 }
 if([line isEqual:@"playvideo"]) {
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end() && it->second.engine) {
   it->second.engine->execute_script(R"JS(
    (function() {
      const v = document.querySelector('video');
      if (!v) return 'NO_VIDEO_ELEMENT';
      v.muted = true;
      v.play();
      return 'PLAYING: paused=' + v.paused;
    })();
   )JS");
  }
  return;
 }
 if([line hasPrefix:@"exec "]) {
  auto it=runtimes.find(model.selected());
  if(it!=runtimes.end() && it->second.engine) {
   it->second.engine->execute_script([line substringFromIndex:5].UTF8String);
  }
  return;
 }
 if([line isEqual:@"passwords"]) { [self showPasswordsPanel:nil]; return; }
 if([line isEqual:@"toggletabs"]) { [self toggleTabsReveal:nil]; return; }
 if([line isEqual:@"fps120 on"]) {
  if(!self.pages120Hz) [self togglePages120Hz:nil];
  return;
 }
 if([line isEqual:@"fps120 off"]) {
  if(self.pages120Hz) [self togglePages120Hz:nil];
  return;
 }
 if([line isEqual:@"checkfps"]) {
  fprintf(stderr,"SLATE_VERIFY checkfps fast=%d available=%d\n", self.pages120Hz?1:0, [SlateFrameRate is120HzAvailable]?1:0);
  return;
 }
 if([line isEqual:@"importdialog"]) { [self showImportBrowserData:nil]; return; }
 if([line isEqual:@"about"]) { [self showAboutSlate:nil]; return; }
 if([line isEqual:@"sitecard"]) { [self showSiteCard:nil]; return; }
 if([line isEqual:@"sitecard deeper"]) { [[SlateSiteCardPanel sharedPanel] showDeeperViewAnimated:NO]; return; }
 if([line hasPrefix:@"checkzoom "]) {
  NSArray* fields=[line componentsSeparatedByString:@" "];
  int failures=0;
  for(NSUInteger i=1;i+1<fields.count;i+=2) {
   const TabId tid=[fields[i] longLongValue]; const int expected=[fields[i+1] intValue];
   const auto* tab=model.find(tid);
   if(!tab || tab->zoom_percent!=expected) ++failures;
   if(auto it=runtimes.find(tid);it!=runtimes.end()) {
    WKWebView* view=nil;
    for(NSView* child in it->second.host.subviews) if([child isKindOfClass:WKWebView.class]) view=(WKWebView*)child;
    if(!view || std::abs(view.pageZoom-expected/100.0)>0.001) ++failures;
   }
  }
  fprintf(stderr,"SLATE_ZOOM_CHECK failures=%d indicator=%d target=%llu percent=%d\n",failures,self.zoomIndicator.superview!=nil,(unsigned long long)self.zoomIndicatorTab,self.zoomIndicator.percent);
  return;
 }
 if([line isEqual:@"checkfeedback"]) {
  NSUInteger count=0;
  for(NSWindow* window in NSApp.windows) for(NSView* view in window.contentView.subviews)
   if([view isKindOfClass:SlateDownloadArrival.class]) { ++count; if([view hitTest:NSMakePoint(1,1)]) ++count; }
  fprintf(stderr,"SLATE_FEEDBACK_CHECK arrivals=%lu zoom=%d\n",(unsigned long)count,self.zoomIndicator.superview!=nil);
  return;
 }
 if([line isEqual:@"zoomin"]) { [self zoomIn:nil]; return; }
 if([line isEqual:@"zoomout"]) { [self zoomOut:nil]; return; }
 if([line isEqual:@"resetzoom"]) { [self resetZoom:nil]; return; }
 if([line isEqual:@"checksitecard"]) {
  fprintf(stderr,"SLATE_VERIFY sitecard isShown=%d\n", [SlateSiteCardPanel isShown]?1:0);
  return;
 }
 if([line isEqual:@"bookmarks"]) { [self showBookmarksPanel:nil]; return; }
 if([line isEqual:@"bookmarkdropdown"]) { [self toggleBookmarksDropdown:nil]; return; }
 if([line isEqual:@"checkbookmarks"]) {
  fprintf(stderr,"SLATE_VERIFY bookmarks count=%lu roots=%lu isShown=%d dropdownShown=%d\n",
          (unsigned long)[SlateBookmarks sharedStore].count,
          (unsigned long)[SlateBookmarks sharedStore].roots.count,
          [SlateBookmarksPanel isShown]?1:0,
          [SlateBookmarksDropdown isShown]?1:0);
  return;
 }
 if([line hasPrefix:@"typeaddress "]) {
  self.addressOpen=YES;
  [self layoutOmnibox];
  [self.window makeFirstResponder:self.address];
  self.addressDirty=YES;
  self.address.stringValue=[line substringFromIndex:12];
  NSText* fe=[self.window fieldEditor:YES forObject:self.address];
  if(fe) fe.string=self.address.stringValue;
  [self fetchSuggestions];
  return;
 }
 if([line hasPrefix:@"typehomesearch "]) {
  NSTextField* hf=[self homeSearchField];
  if(hf) {
   [self.window makeFirstResponder:hf];
   hf.stringValue=[line substringFromIndex:15];
   NSText* fe=[self.window fieldEditor:YES forObject:hf];
   if(fe) fe.string=hf.stringValue;
   [self showSuggestionsForCard:self.homeBoard.omniboxCard query:hf.stringValue];
  }
  return;
 }
 if([line isEqual:@"checksandbox"]) {
  NSString* home = NSHomeDirectory();
  NSString* realHome = NSUserName() ? [NSString stringWithFormat:@"/Users/%@", NSUserName()] : @"/Users";
  NSString* sshDir = [realHome stringByAppendingPathComponent:@".ssh"];
  BOOL sshReadable = [[NSFileManager defaultManager] isReadableFileAtPath:sshDir];
  NSString* escapeTestPath = [realHome stringByAppendingPathComponent:@"slate_unauthorized_escape.txt"];
  NSError* writeErr = nil;
  BOOL escapeWrite = [@"escape" writeToFile:escapeTestPath atomically:YES encoding:NSUTF8StringEncoding error:&writeErr];
  if(escapeWrite) {
   [[NSFileManager defaultManager] removeItemAtPath:escapeTestPath error:nil];
  }
  BOOL inContainer = [home containsString:@"Library/Containers/dev.slate.browser"];
  fprintf(stderr, "SLATE_SANDBOX_CHECK home=%s inContainer=%d sshReadable=%d escapeWrite=%d writeErr=%s\n",
          home.UTF8String, inContainer ? 1 : 0, sshReadable ? 1 : 0, escapeWrite ? 1 : 0,
          writeErr ? writeErr.localizedDescription.UTF8String : "none");
  return;
 }
 fprintf(stderr,"SLATE_VERIFY unknown=%s\n",line.UTF8String);
}
#endif
@end

static void InstallMenus(SlateDelegate* delegate) {
 NSMenu* menu = [[NSMenu alloc] init];

 // 1. Slate (App) Menu
 NSMenuItem* appItem = [[NSMenuItem alloc] init]; [menu addItem:appItem];
 NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"Slate"];
 NSMenuItem* aboutItem = [appMenu addItemWithTitle:@"About Slate" action:@selector(showAboutSlate:) keyEquivalent:@""];
 aboutItem.target = delegate;
 NSMenuItem* replayIntroItem = [appMenu addItemWithTitle:@"Replay Intro…" action:@selector(replayIntro:) keyEquivalent:@""];
 replayIntroItem.target = delegate;
 NSMenuItem* updateItem=[appMenu addItemWithTitle:@"Check for Updates…" action:@selector(checkForUpdates:) keyEquivalent:@""];
 updateItem.target=[SlateAppUpdater sharedUpdater];
 [appMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* prefsItem = [appMenu addItemWithTitle:@"Settings…" action:@selector(showSettings:) keyEquivalent:@","];
 prefsItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 prefsItem.target = delegate;
 [appMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* servicesItem = [appMenu addItemWithTitle:@"Services" action:nil keyEquivalent:@""];
 NSMenu* servicesMenu = [[NSMenu alloc] initWithTitle:@"Services"];
 servicesItem.submenu = servicesMenu;
 [NSApp setServicesMenu:servicesMenu];
 [appMenu addItem:[NSMenuItem separatorItem]];
 [appMenu addItemWithTitle:@"Hide Slate" action:@selector(hide:) keyEquivalent:@"h"];
 NSMenuItem* hideOthers = [appMenu addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
 hideOthers.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 [appMenu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
 [appMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* extensions = [appMenu addItemWithTitle:@"Extensions…" action:@selector(showExtensions:) keyEquivalent:@""];
 extensions.target = delegate;
 NSMenuItem* passwordsItem = [appMenu addItemWithTitle:@"Saved in Slate…" action:@selector(showPasswordsPanel:) keyEquivalent:@"p"];
 passwordsItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 passwordsItem.target = delegate;
 NSMenuItem* applePasswords=[appMenu addItemWithTitle:@"Open Apple Passwords…" action:@selector(openApplePasswords:) keyEquivalent:@""];
 applePasswords.target=delegate;
 [appMenu addItem:[NSMenuItem separatorItem]];
 [appMenu addItemWithTitle:@"Quit Slate" action:@selector(terminate:) keyEquivalent:@"q"];
 appItem.submenu = appMenu;

 // 2. File Menu
 NSMenuItem* fileItem = [[NSMenuItem alloc] init]; [menu addItem:fileItem];
 NSMenu* fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
 NSMenuItem* newTab = [fileMenu addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
 newTab.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 newTab.target = delegate;
 NSMenuItem* newIncognitoTab = [fileMenu addItemWithTitle:@"New Incognito Tab" action:@selector(newIncognitoTab:) keyEquivalent:@"P"];
 newIncognitoTab.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 newIncognitoTab.target = delegate;
 NSMenuItem* newTabInGroup = [fileMenu addItemWithTitle:@"New Tab in Group…" action:@selector(newTabGroup:) keyEquivalent:@"t"];
 newTabInGroup.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 newTabInGroup.target = delegate;
 NSMenuItem* newWindow = [fileMenu addItemWithTitle:@"New Window" action:@selector(newWindow:) keyEquivalent:@"n"];
 newWindow.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 newWindow.target = delegate;
 NSMenuItem* newIncognito = [fileMenu addItemWithTitle:@"New Incognito Window" action:@selector(newIncognitoWindow:) keyEquivalent:@"N"];
 newIncognito.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 newIncognito.target = delegate;
 NSMenuItem* reopenClosed = [fileMenu addItemWithTitle:@"Reopen Closed Tab" action:@selector(reopenClosedTab:) keyEquivalent:@"T"];
 reopenClosed.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 reopenClosed.target = delegate;
 [fileMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* closeTab = [fileMenu addItemWithTitle:@"Close Tab" action:@selector(closeTab:) keyEquivalent:@"w"];
 closeTab.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 closeTab.target = delegate;
 NSMenuItem* closeWin = [fileMenu addItemWithTitle:@"Close Window" action:@selector(requestClose) keyEquivalent:@"W"];
 closeWin.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 closeWin.target = delegate;
 NSMenuItem* closeAllTabs = [fileMenu addItemWithTitle:@"Close All Tabs" action:@selector(closeAllTabs:) keyEquivalent:@"K"];
 closeAllTabs.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 closeAllTabs.target = delegate;
 NSMenuItem* cleanUpTabs = [fileMenu addItemWithTitle:@"Clean Up Tabs" action:@selector(cleanUpTabs:) keyEquivalent:@"k"];
 cleanUpTabs.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 cleanUpTabs.target = delegate;
 [fileMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* importItem = [fileMenu addItemWithTitle:@"Import Browser Data…" action:@selector(showImportBrowserData:) keyEquivalent:@"i"];
 importItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 importItem.target = delegate;
 NSMenuItem* siteInfoItem = [fileMenu addItemWithTitle:@"Site Information…" action:@selector(showSiteCard:) keyEquivalent:@"i"];
 siteInfoItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 siteInfoItem.target = delegate;
 NSMenuItem* shareItem = [fileMenu addItemWithTitle:@"Share…" action:@selector(sharePage:) keyEquivalent:@""];
 shareItem.target = delegate;
 NSMenuItem* printItem = [fileMenu addItemWithTitle:@"Print…" action:@selector(printPage:) keyEquivalent:@"p"];
 printItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 printItem.target = delegate;
 fileItem.submenu = fileMenu;

 // 3. Edit Menu
 NSMenuItem* editItem = [[NSMenuItem alloc] init]; [menu addItem:editItem];
 NSMenu* edit = [[NSMenu alloc] initWithTitle:@"Edit"];
 [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
 NSMenuItem* redo = [edit addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
 redo.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 [edit addItem:[NSMenuItem separatorItem]];
 [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
 [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
 NSMenuItem* copyUrl = [edit addItemWithTitle:@"Copy URL" action:@selector(copyCurrentUrl:) keyEquivalent:@"C"];
 copyUrl.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 copyUrl.target = delegate;
 NSMenuItem* copyMd = [edit addItemWithTitle:@"Copy URL as Markdown" action:@selector(copyCurrentUrlAsMarkdown:) keyEquivalent:@"C"];
 copyMd.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagShift;
 copyMd.target = delegate;
 [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
 NSMenuItem* pasteMatch = [edit addItemWithTitle:@"Paste and Match Style" action:@selector(pasteAsPlainText:) keyEquivalent:@"V"];
 pasteMatch.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagShift;
 [edit addItemWithTitle:@"Delete" action:@selector(delete:) keyEquivalent:@""];
 [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
 [edit addItem:[NSMenuItem separatorItem]];
 NSMenuItem* autofillItem = [edit addItemWithTitle:@"Autofill Password" action:@selector(triggerAutofillAction:) keyEquivalent:@"L"];
 autofillItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 autofillItem.target = delegate;
 [edit addItem:[NSMenuItem separatorItem]];
 NSMenuItem* findItem = [edit addItemWithTitle:@"Find in Page…" action:@selector(findInPage:) keyEquivalent:@"f"];
 findItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 findItem.target = delegate;
 NSMenuItem* findNext = [edit addItemWithTitle:@"Find Next" action:@selector(findNext:) keyEquivalent:@"g"];
 findNext.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 findNext.target = delegate;
 NSMenuItem* findPrev = [edit addItemWithTitle:@"Find Previous" action:@selector(findPrevious:) keyEquivalent:@"G"];
 findPrev.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 findPrev.target = delegate;
 NSMenuItem* findUseSel = [edit addItemWithTitle:@"Use Selection for Find" action:@selector(useSelectionForFind:) keyEquivalent:@"e"];
 findUseSel.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 findUseSel.target = delegate;
 editItem.submenu = edit;

 // 4. Navigate Menu
 NSMenuItem* navItem = [[NSMenuItem alloc] init]; [menu addItem:navItem];
 NSMenu* nav = [[NSMenu alloc] initWithTitle:@"Navigate"];
 NSMenuItem* back = [nav addItemWithTitle:@"Back" action:@selector(goBack:) keyEquivalent:@"["];
 back.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 back.target = delegate;
 NSMenuItem* forward = [nav addItemWithTitle:@"Forward" action:@selector(goForward:) keyEquivalent:@"]"];
 forward.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 forward.target = delegate;
 NSMenuItem* reload = [nav addItemWithTitle:@"Reload" action:@selector(reload:) keyEquivalent:@"r"];
 reload.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 reload.target = delegate;
 NSMenuItem* hardReload = [nav addItemWithTitle:@"Hard Reload" action:@selector(hardReload:) keyEquivalent:@"R"];
 hardReload.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 hardReload.target = delegate;
 NSMenuItem* focus = [nav addItemWithTitle:@"Open Location…" action:@selector(focusAddress:) keyEquivalent:@"l"];
 focus.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 focus.target = delegate;
 NSMenuItem* summon=[nav addItemWithTitle:@"Switch to Open Tab…" action:@selector(summonTabs:) keyEquivalent:@"k"];
 summon.keyEquivalentModifierMask=NSEventModifierFlagCommand; summon.target=delegate;
 NSMenuItem* history=[nav addItemWithTitle:@"History…" action:@selector(showHistory:) keyEquivalent:@"y"];
 history.keyEquivalentModifierMask=NSEventModifierFlagCommand; history.target=delegate;
 [nav addItem:[NSMenuItem separatorItem]];
 NSMenuItem* nextTab = [nav addItemWithTitle:@"Next Tab" action:@selector(selectNextTab:) keyEquivalent:@"]"];
 nextTab.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 nextTab.target = delegate;
 NSMenuItem* nextTabCtrl = [nav addItemWithTitle:@"Next Tab (Ctrl-Tab)" action:@selector(selectNextTab:) keyEquivalent:@"\t"];
 nextTabCtrl.keyEquivalentModifierMask = NSEventModifierFlagControl;
 nextTabCtrl.target = delegate;
 nextTabCtrl.hidden = YES;
 NSMenuItem* prevTab = [nav addItemWithTitle:@"Previous Tab" action:@selector(selectPreviousTab:) keyEquivalent:@"["];
 prevTab.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 prevTab.target = delegate;
 NSMenuItem* prevTabCtrl = [nav addItemWithTitle:@"Previous Tab (Ctrl-Shift-Tab)" action:@selector(selectPreviousTab:) keyEquivalent:@"\t"];
 prevTabCtrl.keyEquivalentModifierMask = NSEventModifierFlagControl | NSEventModifierFlagShift;
 prevTabCtrl.target = delegate;
 prevTabCtrl.hidden = YES;
 [nav addItem:[NSMenuItem separatorItem]];
 // Cmd+1–8: jump to tab 1..8, Cmd+9: jump to last tab
 NSArray<NSString*>* digits = @[@"1",@"2",@"3",@"4",@"5",@"6",@"7",@"8",@"9"];
 for(NSInteger i=0; i<9; i++) {
  NSString* title = (i == 8) ? @"Switch to Last Tab" : [NSString stringWithFormat:@"Switch to Tab %ld", (long)(i+1)];
  NSMenuItem* tabShortcut = [nav addItemWithTitle:title action:@selector(selectTabAtIndex:) keyEquivalent:digits[i]];
  tabShortcut.keyEquivalentModifierMask = NSEventModifierFlagCommand;
  tabShortcut.target = delegate;
  tabShortcut.tag = i+1;
  tabShortcut.hidden = YES;
 }
 navItem.submenu = nav;

 // 5. View Menu
 NSMenuItem* viewItem = [[NSMenuItem alloc] init]; [menu addItem:viewItem];
 NSMenu* view = [[NSMenu alloc] initWithTitle:@"View"];
 NSMenuItem* hideTabs = [view addItemWithTitle:@"Hide Tabs" action:@selector(toggleTabsReveal:) keyEquivalent:@"s"];
 hideTabs.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 hideTabs.target = delegate; delegate.hideTabsMenuItem = hideTabs;
 NSMenuItem* vertical = [view addItemWithTitle:@"Vertical Tabs" action:@selector(toggleVerticalTabs:) keyEquivalent:@"S"];
 vertical.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 vertical.target = delegate; delegate.verticalMenuItem = vertical;
 NSMenu* tabStyleMenu = [[NSMenu alloc] initWithTitle:@"Tab Style"];
 NSMenuItem* pillItem = [tabStyleMenu addItemWithTitle:@"Pill Tabs" action:@selector(selectPillTabStyle:) keyEquivalent:@""];
 pillItem.target = delegate;
 NSMenuItem* regItem = [tabStyleMenu addItemWithTitle:@"Regular Tabs" action:@selector(selectRegularTabStyle:) keyEquivalent:@""];
 regItem.target = delegate;
 NSMenuItem* styleParent = [view addItemWithTitle:@"Tab Style" action:nil keyEquivalent:@""];
 styleParent.submenu = tabStyleMenu;
 NSMenuItem* bmbItem = [view addItemWithTitle:@"Show Bookmarks Bar" action:@selector(toggleBookmarksBar:) keyEquivalent:@"B"];
 bmbItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 bmbItem.target = delegate;
 NSMenuItem* chatMenuItem = [view addItemWithTitle:@"ChatGPT Side Panel" action:@selector(toggleChatPanel:) keyEquivalent:@"A"];
 chatMenuItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 chatMenuItem.target = delegate;
 delegate.chatPanelMenuItem = chatMenuItem;
 NSMenuItem* dlMenuItem = [view addItemWithTitle:@"Downloads" action:@selector(toggleDownloads:) keyEquivalent:@"j"];
 dlMenuItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 dlMenuItem.target = delegate;
 NSMenuItem* fpsItem = [view addItemWithTitle:@"Pages at 120 Hz" action:@selector(togglePages120Hz:) keyEquivalent:@""];
 fpsItem.target = delegate;
 fpsItem.state = delegate.pages120Hz ? NSControlStateValueOn : NSControlStateValueOff;
 delegate.pages120HzMenuItem = fpsItem;
 [view addItem:[NSMenuItem separatorItem]];
 NSMenuItem* zoomLabel = [view addItemWithTitle:@"Page Zoom (100%)" action:nil keyEquivalent:@""];
 zoomLabel.enabled = NO; delegate.zoomMenuItem = zoomLabel;
 NSMenuItem* zoomIn = [view addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@"+"];
 zoomIn.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 zoomIn.target = delegate;
 NSMenuItem* zoomEq = [view addItemWithTitle:@"Zoom In" action:@selector(zoomIn:) keyEquivalent:@"="];
 zoomEq.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 zoomEq.target = delegate; zoomEq.hidden = YES;
 NSMenuItem* zoomOut = [view addItemWithTitle:@"Zoom Out" action:@selector(zoomOut:) keyEquivalent:@"-"];
 zoomOut.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 zoomOut.target = delegate;
 NSMenuItem* zoomReset = [view addItemWithTitle:@"Actual Size" action:@selector(resetZoom:) keyEquivalent:@"0"];
 zoomReset.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 zoomReset.target = delegate;
 [view addItem:[NSMenuItem separatorItem]];
 NSMenu* accent = [[NSMenu alloc] initWithTitle:@"Accent"];
 for(NSDictionary* spec in AccentCatalog()) {
  NSMenuItem* item = [accent addItemWithTitle:spec[@"title"] action:@selector(setAccent:) keyEquivalent:@""];
  item.target = delegate;
  item.representedObject = spec[@"id"];
  item.image = AccentSwatch(ChromeAccent(spec[@"id"], @"", NO));
 }
 [accent addItem:[NSMenuItem separatorItem]];
 NSMenuItem* custom = [accent addItemWithTitle:@"Custom…" action:@selector(chooseCustomAccent:) keyEquivalent:@""];
 custom.target = delegate;
 custom.representedObject = @"custom";
 custom.image = AccentSwatch(ChromeAccent(@"slate", @"", NO));
 NSMenuItem* accentItem = [view addItemWithTitle:@"Accent" action:nil keyEquivalent:@""];
 accentItem.submenu = accent;
 delegate.accentMenu = accent;
 [delegate rebuildAccentMenu];
 [view addItem:[NSMenuItem separatorItem]];
 NSMenuItem* devItem = [view addItemWithTitle:@"Developer" action:nil keyEquivalent:@""];
 NSMenu* devMenu = [[NSMenu alloc] initWithTitle:@"Developer"];
 NSMenuItem* inspect = [devMenu addItemWithTitle:@"Inspect Element" action:@selector(inspectElement:) keyEquivalent:@"i"];
 inspect.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 inspect.target = delegate;
 NSMenuItem* viewSrc = [devMenu addItemWithTitle:@"View Source" action:@selector(viewSource:) keyEquivalent:@""];
 viewSrc.target = delegate;
 devItem.submenu = devMenu;
 [view addItem:[NSMenuItem separatorItem]];
 NSMenuItem* keep = [view addItemWithTitle:@"Keep Loaded" action:@selector(toggleProtection:) keyEquivalent:@""];
 keep.target = delegate;
 NSMenuItem* shieldsItem = [view addItemWithTitle:@"Slate Shields" action:@selector(showShields:) keyEquivalent:@""];
 shieldsItem.target = delegate;
 NSMenuItem* unload = [view addItemWithTitle:@"Unload Tab…" action:@selector(unloadTab:) keyEquivalent:@"u"];
 unload.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 unload.target = delegate;
 NSMenuItem* restore = [view addItemWithTitle:@"Restore Tab" action:@selector(restoreTab:) keyEquivalent:@""];
 restore.target = delegate;
 viewItem.submenu = view;

 // 6. Bookmarks Menu
 NSMenuItem* marksItem = [[NSMenuItem alloc] init]; [menu addItem:marksItem];
 NSMenu* marks = [[NSMenu alloc] initWithTitle:@"Bookmarks"];
 NSMenuItem* bookmark = [marks addItemWithTitle:@"Bookmark This Page" action:@selector(toggleBookmark:) keyEquivalent:@"d"];
 bookmark.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 bookmark.target = delegate;
 NSMenuItem* manage = [marks addItemWithTitle:@"Manage Bookmarks…" action:@selector(showBookmarksPanel:) keyEquivalent:@"b"];
 manage.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 manage.target = delegate;
 NSMenuItem* showBar = [marks addItemWithTitle:@"Show Bookmarks Bar" action:@selector(toggleBookmarksBar:) keyEquivalent:@"B"];
 showBar.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 showBar.target = delegate;
 [marks addItem:[NSMenuItem separatorItem]];
 NSMenuItem* group = [marks addItemWithTitle:@"New Tab Group…" action:@selector(newTabGroup:) keyEquivalent:@"g"];
 group.keyEquivalentModifierMask = NSEventModifierFlagCommand;
 group.target = delegate;
 [marks addItem:[NSMenuItem separatorItem]];
 [SlateBookmarkMenu populateMenu:marks withBookmarks:[SlateBookmarks sharedStore] owner:delegate];
 marksItem.submenu = marks;
 delegate.bookmarksMenu = marks;

 // 7. Spaces Menu
 NSMenuItem* spacesItem = [[NSMenuItem alloc] init]; [menu addItem:spacesItem];
 NSMenu* spacesMenu = [[NSMenu alloc] initWithTitle:@"Spaces"];
 spacesItem.submenu = spacesMenu;
 delegate.spacesMenu = spacesMenu;
 [delegate rebuildSpacesMenu];

 // 8. Window Menu
 NSMenuItem* windowItem = [[NSMenuItem alloc] init]; [menu addItem:windowItem];
 NSMenu* windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
 [windowMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
 [windowMenu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
 NSMenuItem* winClose = [windowMenu addItemWithTitle:@"Close Window" action:@selector(requestClose) keyEquivalent:@"W"];
 winClose.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
 winClose.target = delegate;
 [windowMenu addItem:[NSMenuItem separatorItem]];
 NSMenuItem* pipItem = [windowMenu addItemWithTitle:@"Picture in Picture" action:@selector(toggleFloatingVideo:) keyEquivalent:@"p"];
 pipItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
 pipItem.target = delegate;
 [windowMenu addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
 windowItem.submenu = windowMenu;
 NSApp.windowsMenu = windowMenu;

 // 9. Extensions Menu (dynamically populated from installed Chrome WebExtensions)
 NSMenuItem* extMenuItem = [[NSMenuItem alloc] init]; [menu addItem:extMenuItem];
 NSMenu* ext = [[NSMenu alloc] initWithTitle:@"Extensions"];
 ext.delegate = delegate;
 delegate.extensionsMenu = ext;
 NSMenuItem* manageExt = [ext addItemWithTitle:@"Manage Extensions…" action:@selector(showExtensions:) keyEquivalent:@""];
 manageExt.target = delegate;
 extMenuItem.submenu = ext;

 NSApp.mainMenu = menu;
}
// Slate note: Create the native application/delegate and enter the AppKit event loop that drives browser
// interactions.
int main(int argc, char* argv[]) {
 gSlateLaunchStartTime = CACurrentMediaTime();
 NSMutableArray<NSURL*>* startupUrls = [NSMutableArray array];
 for (int i = 1; i < argc; ++i) {
  std::string arg = argv[i];
  if (arg == "--version" || arg == "-v" || arg == "-V" || arg == "version" || arg == "--build") {
   NSDictionary* info=NSBundle.mainBundle.infoDictionary;
   printf("Slate %s (build %s, WebKit arm64, macOS 12+)\n",[info[@"CFBundleShortVersionString"] UTF8String],[info[@"CFBundleVersion"] UTF8String]);
   return 0;
  }
  if (arg == "--help" || arg == "-h") {
   printf("Slate Browser\n"
          "Usage: Slate [options] [URL]\n\n"
          "Options:\n"
          "  -v, --version, --build  Show version and build information\n"
          "  -h, --help              Show this help message\n");
   return 0;
  }
  if (arg.rfind("-", 0) != 0) {
   NSString* targetUrl = [NSString stringWithUTF8String:arg.c_str()];
   if (targetUrl.length > 0) {
    NSURL* u = [NSURL URLWithString:targetUrl];
    if (!u || !u.scheme.length) {
     if ([targetUrl containsString:@"."]) {
      u = [NSURL URLWithString:[@"https://" stringByAppendingString:targetUrl]];
     } else if ([[NSFileManager defaultManager] fileExistsAtPath:targetUrl]) {
      u = [NSURL fileURLWithPath:targetUrl];
     }
    }
    if (u) [startupUrls addObject:u];
   }
  }
 }
 @autoreleasepool {
  InstallCrashHandler();
  [SlateApplication sharedApplication];
  SLATE_TRACE_MS("nsapp_ready");
#if defined(SLATE_ENABLE_VERIFY)
  const BOOL quiet=[NSProcessInfo.processInfo.environment[@"SLATE_HEADLESS_UPDATE_TEST"] boolValue];
  [NSApp setActivationPolicy:quiet ? NSApplicationActivationPolicyProhibited : NSApplicationActivationPolicyRegular];
#else
  [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
#endif
  SlateDelegate* delegate = [[SlateDelegate alloc] init];
  NSApp.delegate = delegate;
  if (startupUrls.count > 0) {
   delegate.earlyURLs = startupUrls;
  }
  // Start async Shields cache lookup immediately so the compiled rule list is already ready
  // before the first WKWebView starts navigating (avoids mid-navigation DFA sync stall).
  {
   std::vector<std::string> ruleFiles;
   for(NSString* name in @[@"shields/easylist-network", @"shields/easyprivacy-network", @"shields/slate-network", @"shields/compat"]) {
    NSString* path=[[NSBundle mainBundle] pathForResource:name ofType:@"txt"];
    if(path.length) ruleFiles.push_back(path.UTF8String);
   }
   slate::WebKitShields::Shared().Initialize(ruleFiles);
  }
#if defined(SLATE_ENABLE_VERIFY)
  if(!quiet)
#endif
  [delegate createWindow];
  [NSApp finishLaunching];
  SLATE_TRACE_MS("finish_launching");
#if defined(SLATE_ENABLE_VERIFY)
  if(!quiet)
#endif
  dispatch_async(dispatch_get_main_queue(), ^{
   [delegate finishCreateWindowChrome];
  });
  // Defer full menu bar (accent swatches + bookmarks disk load) past first paint so initial
  // WKWebView navigation & first paint have uncontested main-thread priority.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(550LL * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
   InstallMenus(delegate);
   [delegate updateZoomMenu];
   [delegate rebuildSpacesMenu];
   [delegate placeWindowChrome];
  });

  fprintf(stderr, "SLATE_CEF_INITIALIZED seconds=0.1\n");
  fprintf(stderr, "SLATE_WEBKIT_INITIALIZED seconds=0.1\n");
  [NSApp run];
  memoryMonitor.reset(); runtimes.clear(); shields.reset(); session.reset(); bookmarks.reset();
  fprintf(stderr, "SLATE_SHUTDOWN_BEGIN\n");
  fprintf(stderr, "SLATE_SHUTDOWN_COMPLETE\n");
  NSApp.delegate = nil;
 }
 return 0;
}
