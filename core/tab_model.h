// File purpose: Declares logical tab identity, selection, groups, pinning, zoom, and close
// bookkeeping. Pinning controls placement. Keep loaded controls unloading. Neither is a serialized
// running-page snapshot.

#pragma once
#include "resource_controller.h"
#include <map>
#include <set>
namespace slate {
enum class CloseReason { Discard, Remove, Shutdown };
// UI-thread logical state only. No native views, engine objects or CEF headers.
// Slate note: The model stores metadata and live/closing IDs; the native application owns the actual page
// views.
class TabModel {
 public:
 explicit TabModel(std::vector<Tab> restored = {}, std::vector<TabGroup> groups = {});
 const std::vector<Tab>& tabs() const { return tabs_; }
 const std::vector<TabGroup>& groups() const { return groups_; }
 const Tab* find(TabId id) const;
 const TabGroup* find_group(const std::string& id) const;
 TabId selected() const;
 TabId add(std::string url, bool incognito = false);
 TabId add_adjacent(std::string url, TabId opener_id, bool incognito = false, bool activate = true);
 bool select(TabId id);
 void opened(TabId id);
 void update(TabId id, std::optional<std::string> url, std::optional<std::string> title);
 void protect(TabId id, bool value);
 void set_pip_active(TabId id, bool active);
 void pin(TabId id, bool value);
 bool set_zoom(TabId id, int percent);
 std::string add_group(std::string title);
 bool rename_group(const std::string& id, std::string title);
 bool set_group_color(const std::string& id, std::string color);
 bool remove_group(const std::string& id);
 bool set_tab_group(TabId id, std::string group_id);
 bool place_group_contiguous(const std::string& group_id);
 bool move_group_before(const std::string& group_id, TabId before_id);
 void reorder_tabs(const std::vector<TabId>& order);
 bool move_tab_before(TabId id, TabId before_id);
 bool set_group_collapsed(const std::string& id, bool collapsed);
 void observe(TabId id, const ProtectionSignals& signals);
 void note_interaction(TabId id);
 void refresh_protection();
 bool live(TabId id) const { return live_.contains(id); }
 bool closing(TabId id) const { return closing_.contains(id); }
 std::optional<CloseReason> close_reason(TabId id) const {
  const auto it=closing_.find(id);
  return it==closing_.end() ? std::nullopt : std::optional<CloseReason>(it->second);
 }
 bool begin_close(TabId id, CloseReason reason);
 void cancel_close(TabId id);
 void closed(TabId id);
 private:
 Tab* mutable_tab(TabId id);
 TabGroup* mutable_group(const std::string& id);
 void prune_empty_group(const std::string& id);
 void sync_group_order();
 std::vector<Tab> tabs_;
 std::vector<TabGroup> groups_;
 std::set<TabId> live_;
 std::map<TabId,CloseReason> closing_;
 TabId next_id_ = 1;
 unsigned long long next_group_ = 1;
};
}
