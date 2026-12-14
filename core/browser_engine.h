// File purpose: Defines the C++ interface the native UI uses to control a page engine. WebKit
// implements this interface. The default occlusion and trim methods below are no-ops; calling them
// alone does not prove that page memory is reclaimed.

#pragma once
#include <cstdint>
#include <functional>
#include <string>
#include <vector>
namespace slate {
using TabId = uint64_t;
struct HistoryStop {
  std::string title;
  std::string url;
  int index = 0; // Nearest-first index within back or forward list.
};
// UI-thread interface. CEF types must never cross this boundary.
// Slate note: Virtual methods let the UI navigate and close a page without depending on WKWebView types.
class BrowserEngine {
 public:
  virtual ~BrowserEngine() = default;
  virtual void navigate(const std::string& url) = 0;
  virtual void back() = 0;
  virtual void forward() = 0;
  virtual std::vector<HistoryStop> history_stops(bool back) { (void)back; return {}; }
  virtual void go_to_history_stop(bool back, int index) { (void)back; (void)index; }
  virtual void wait_for_presentation(double timeout_seconds, std::function<void()> done) {
    (void)timeout_seconds;
    if (done) done();
  }
  virtual void reload() = 0;
  virtual void reload_ignore_cache() = 0;
  virtual void focus() = 0; // Give keyboard focus to this tab’s document.
  virtual void blur() = 0;
  virtual void execute_script(const std::string& source) = 0;
  virtual void inspect_protection() = 0; // Async; unknown until a fresh response.
  virtual void host_geometry_changed() = 0; // Screen metrics after native layout/resize.
  virtual void set_zoom(double level) = 0;
  virtual void set_high_refresh_rate(bool fast) { (void)fast; }
  virtual void set_occluded(bool occluded) { (void)occluded; } // Drop compositor tiles; keep the renderer.
  virtual void set_app_active(bool active) { (void)active; } // Throttle 120Hz and muted autoplay when app is inactive.
  virtual void set_media_suspended(bool suspended) { (void)suspended; } // Suspend silent media/GPU decode when hidden.
  virtual void set_muted(bool muted) { (void)muted; } // Native per-page audio mute (all frames, WebAudio, media).
  virtual void inspect_element() {} // Open native WebKit Web Inspector for this tab.
  virtual void trim_memory() {} // Re-release GPU tiles under pressure; does not unload.
  virtual void stop() {}
  virtual void fill_credentials(const std::string& username, const std::string& password) { (void)username; (void)password; }
  virtual void close() = 0; // Asynchronous; implementation owns close handshake.
};
}
