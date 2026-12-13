// File purpose: Declares the bridge between the C++ BrowserEngine interface and native WKWebView
// pages.

#pragma once
#include "core/browser_engine.h"
#include "core/protection.h"
#include "engine/engine_events.h"
#include <memory>

namespace slate {

// native_view is an NSView*. Construction and every call require the UI thread.
// Slate note: Opaque pointers keep native types out of the C++ API; the caller must pass the expected
// native objects on the UI thread.
std::unique_ptr<BrowserEngine> make_webkit_engine(void* native_view, EngineEvents events,
                                                const std::string& url, ShieldController* shields=nullptr,
                                                bool incognito=false, void* website_data_store=nullptr,
                                                void* popup_configuration=nullptr);
void* create_peek_webview(void* website_data_store, bool incognito, ShieldController* shields,
                          const std::string& url);
std::unique_ptr<BrowserEngine> adopt_webkit_engine(void* native_view, void* existing_web_view,
                                                   EngineEvents events, ShieldController* shields=nullptr,
                                                   bool incognito=false);
void PurgeIncognitoStorage();
void PurgeWebKitMemoryCaches(bool aggressive = false);
void* SharedWebKitProcessPool(bool incognito = false);
void WarmSpareWebView(void* website_data_store = nullptr);
void DropSpareWebView();
void PreconnectOrigin(const std::string& url, bool incognito = false);

} // namespace slate

#ifdef __OBJC__
#import <WebKit/WebKit.h>
#import <Foundation/Foundation.h>

@interface SlateFrameRate : NSObject
+ (BOOL)is120HzAvailable;
+ (BOOL)isFast;
+ (void)setFast:(BOOL)fast;
+ (void)applyToPreferences:(WKPreferences*)prefs;
+ (BOOL)prefersNear60:(WKPreferences*)prefs;
+ (void)setFeatureValue:(BOOL)val inPreferences:(WKPreferences*)prefs;
@end
#endif

