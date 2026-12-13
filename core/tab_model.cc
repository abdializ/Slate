// File purpose: Implements logical tab identity, selection, groups, pinning, zoom, and close
// bookkeeping. Pinning controls placement. Keep loaded controls unloading. Neither is a serialized
// running-page snapshot.

#include "tab_model.h"
#include <algorithm>
#include <limits>
#include <stdexcept>
namespace slate {
TabModel::TabModel(std::vector<Tab> restored, std::vector<TabGroup> groups)
 : tabs_(std::move(restored)), groups_(std::move(groups)) {
 std::set<TabId> ids;
 bool selected_seen=false;
 if(tabs_.size()>500) throw std::runtime_error("Too many saved tabs");
 if(groups_.size()>50) throw std::runtime_error("Too many tab groups");
 std::set<std::string> group_ids;
 for(auto& group:groups_) {
  if(group.id.empty() || group.title.size()>128 || !group_ids.insert(group.id).second)
   throw std::runtime_error("Invalid tab group");
  try { next_group_=std::max(next_group_,std::stoull(group.id)+1); } catch(...) {
   throw std::runtime_error("Invalid tab group");
  }
 }
 for(auto& tab: tabs_) {
  if(!tab.id || tab.id==std::numeric_limits<TabId>::max() || !ids.insert(tab.id).second)
   throw std::runtime_error("Invalid or duplicate tab ID");
  if(tab.zoom_percent<25 || tab.zoom_percent>500) throw std::runtime_error("Invalid page zoom");
  next_id_=std::max(next_id_,tab.id+1);
  tab.state=Lifecycle::Discarded;
  tab.protection={}; tab.page_interacted=false;
  tab.last_used=std::chrono::steady_clock::now();
  if(!tab.group_id.empty() && !group_ids.contains(tab.group_id)) tab.group_id.clear();
  if(tab.selected && !selected_seen) selected_seen=true;
  else tab.selected=false;
 }
 if(!selected_seen && !tabs_.empty()) tabs_.front().selected=true;
}
const Tab* TabModel::find(TabId id) const {
 for(const auto& tab:tabs_) if(tab.id==id) return &tab;
 return nullptr;
}
const TabGroup* TabModel::find_group(const std::string& id) const {
 for(const auto& group:groups_) if(group.id==id) return &group;
 return nullptr;
}
Tab* TabModel::mutable_tab(TabId id) { return const_cast<Tab*>(find(id)); }
TabGroup* TabModel::mutable_group(const std::string& id) { return const_cast<TabGroup*>(find_group(id)); }
TabId TabModel::selected() const {
 for(const auto& tab:tabs_) if(tab.selected) return tab.id;
 return 0;
}
TabId TabModel::add(std::string url, bool incognito) {
 if(tabs_.size()>=500 || next_id_==std::numeric_limits<TabId>::max())
  throw std::runtime_error("Tab limit reached");
 const TabId id=next_id_++;
 Tab tab{id,std::move(url),"New tab"};
 tab.incognito=incognito;
 tabs_.push_back(std::move(tab));
 select(id);
 return id;
}
TabId TabModel::add_adjacent(std::string url, TabId opener_id, bool incognito, bool activate) {
 if(tabs_.size()>=500 || next_id_==std::numeric_limits<TabId>::max())
  throw std::runtime_error("Tab limit reached");
 const TabId id=next_id_++;
 Tab tab{id,std::move(url),"New tab"};
 tab.incognito=incognito;

 auto opener_it=tabs_.end();
 if(opener_id && !closing(opener_id)) {
  opener_it=std::find_if(tabs_.begin(),tabs_.end(),[opener_id](const Tab& t){ return t.id==opener_id; });
 }

 if(opener_it==tabs_.end()) {
  tabs_.push_back(std::move(tab));
 } else {
  const bool opener_pinned=opener_it->pinned;
  const std::string opener_group=opener_it->group_id;
  tab.opener_id=opener_id;
  if(opener_pinned) {
   // Links opened from pinned tabs appear at the top of the unpinned list,
   // chained in order after any consecutive siblings already opened from this pinned tab.
   size_t insert_idx=0;
   while(insert_idx<tabs_.size() && tabs_[insert_idx].pinned) ++insert_idx;
   while(insert_idx<tabs_.size() && !tabs_[insert_idx].pinned && tabs_[insert_idx].opener_id==opener_id) ++insert_idx;
   tabs_.insert(tabs_.begin()+static_cast<std::ptrdiff_t>(insert_idx), std::move(tab));
  } else {
   if(!opener_group.empty()) {
    if(auto* grp=mutable_group(opener_group)) {
     tab.group_id=opener_group;
     if(grp->collapsed) grp->collapsed=false;
    }
   }
   size_t insert_idx=static_cast<size_t>(opener_it-tabs_.begin())+1;
   while(insert_idx<tabs_.size()) {
    if(tabs_[insert_idx].pinned) { ++insert_idx; continue; }
    if(tabs_[insert_idx].opener_id!=opener_id) break;
    if(!opener_group.empty() && tabs_[insert_idx].group_id!=opener_group) break;
    ++insert_idx;
   }
   tabs_.insert(tabs_.begin()+static_cast<std::ptrdiff_t>(insert_idx), std::move(tab));
   if(!opener_group.empty()) sync_group_order();
  }
 }

 if(activate || !selected()) select(id);
 return id;
}
bool TabModel::set_zoom(TabId id, int percent) {
 if(auto* tab=mutable_tab(id)) {
  tab->zoom_percent=std::clamp(percent,25,500);
  return true;
 }
 return false;
}
// Slate note: Select a logical tab and update lifecycle labels without allocating a page view.
bool TabModel::select(TabId id) {
 if(!find(id) || closing(id)) return false;
 for(auto& tab:tabs_) {
  tab.selected=tab.id==id;
  if(tab.selected) tab.last_used=std::chrono::steady_clock::now();
  if(!live(tab.id)) tab.state=Lifecycle::Discarded;
  else tab.state=tab.selected ? Lifecycle::Active :
    (tab.is_protected(std::chrono::steady_clock::now()) ? Lifecycle::Protected : Lifecycle::Warm);
 }
 return true;
}
void TabModel::opened(TabId id) {
 if(auto* tab=mutable_tab(id)) {
  live_.insert(id);
  tab->state=tab->selected ? Lifecycle::Active :
    (tab->is_protected(std::chrono::steady_clock::now()) ? Lifecycle::Protected : Lifecycle::Warm);
 }
}
void TabModel::update(TabId id,std::optional<std::string> url,std::optional<std::string> title) {
 if(auto* tab=mutable_tab(id)) {
  if(url) tab->url=std::move(*url);
  if(title) tab->title=std::move(*title);
 }
}
void TabModel::protect(TabId id,bool value) {
 if(auto* tab=mutable_tab(id); tab && !closing(id)) {
  tab->protected_content=value;
  if(live(id) && !tab->selected) tab->state=tab->is_protected(std::chrono::steady_clock::now()) ? Lifecycle::Protected : Lifecycle::Warm;
 }
}
void TabModel::set_pip_active(TabId id,bool active) {
 if(auto* tab=mutable_tab(id); tab && !closing(id)) {
  tab->pip_active=active;
  refresh_protection();
 }
}
void TabModel::pin(TabId id,bool value) {
 if(auto* tab=mutable_tab(id); tab && !closing(id)) {
  tab->pinned=value;
  if(value && !tab->group_id.empty()) {
   const std::string old_group=std::move(tab->group_id);
   tab->group_id.clear();
   prune_empty_group(old_group);
  }
 }
}
std::string TabModel::add_group(std::string title) {
 if(groups_.size()>=50) throw std::runtime_error("Group limit reached");
 while(!title.empty() && (title.front()==' ' || title.back()==' ')) {
  if(title.front()==' ') title.erase(title.begin());
  else title.pop_back();
 }
 if(title.empty()) title="Group";
 if(title.size()>128) title.resize(128);
 TabGroup group{std::to_string(next_group_++),std::move(title),false,{}};
 groups_.push_back(group);
 return group.id;
}
bool TabModel::rename_group(const std::string& id, std::string title) {
 auto* group=mutable_group(id);
 if(!group) return false;
 while(!title.empty() && (title.front()==' ' || title.back()==' ')) {
  if(title.front()==' ') title.erase(title.begin());
  else title.pop_back();
 }
 if(title.empty()) return false;
 if(title.size()>128) title.resize(128);
 group->title=std::move(title);
 return true;
}
bool TabModel::set_group_color(const std::string& id, std::string color) {
 auto* group=mutable_group(id);
 if(!group) return false;
 if(color.size()>16) color.resize(16);
 group->color=std::move(color);
 return true;
}
bool TabModel::remove_group(const std::string& id) {
 const auto it=std::find_if(groups_.begin(),groups_.end(),[&](const TabGroup& group){ return group.id==id; });
 if(it==groups_.end()) return false;
 for(auto& tab:tabs_) if(tab.group_id==id) tab.group_id.clear();
 groups_.erase(it);
 return true;
}
void TabModel::prune_empty_group(const std::string& id) {
 if(id.empty()) return;
 for(const auto& tab:tabs_) if(tab.group_id==id) return;
 const auto it=std::find_if(groups_.begin(),groups_.end(),[&](const TabGroup& group){ return group.id==id; });
 if(it!=groups_.end()) groups_.erase(it);
}
void TabModel::sync_group_order() {
 std::map<std::string, size_t> first_pos;
 for(size_t i=0;i<tabs_.size();++i) {
  const auto& gid=tabs_[i].group_id;
  if(!gid.empty() && !first_pos.contains(gid)) first_pos[gid]=i;
 }
 std::stable_sort(groups_.begin(), groups_.end(), [&first_pos](const TabGroup& a, const TabGroup& b) {
  const auto itA=first_pos.find(a.id);
  const auto itB=first_pos.find(b.id);
  const size_t posA=itA!=first_pos.end() ? itA->second : std::numeric_limits<size_t>::max();
  const size_t posB=itB!=first_pos.end() ? itB->second : std::numeric_limits<size_t>::max();
  return posA<posB;
 });
}
bool TabModel::place_group_contiguous(const std::string& group_id) {
 if(group_id.empty() || !find_group(group_id)) return false;
 std::vector<Tab> members;
 std::vector<Tab> rest;
 size_t insert_at=std::numeric_limits<size_t>::max();
 for(auto& tab:tabs_) {
  if(tab.group_id==group_id) {
   if(insert_at==std::numeric_limits<size_t>::max()) insert_at=rest.size();
   members.push_back(std::move(tab));
  } else {
   rest.push_back(std::move(tab));
  }
 }
 if(members.empty()) return false;
 if(insert_at>rest.size()) insert_at=rest.size();
 rest.insert(rest.begin()+static_cast<std::ptrdiff_t>(insert_at),
             std::make_move_iterator(members.begin()),
             std::make_move_iterator(members.end()));
 tabs_=std::move(rest);
 sync_group_order();
 return true;
}
bool TabModel::move_group_before(const std::string& group_id, TabId before_id) {
 if(group_id.empty() || !find_group(group_id)) return false;
 std::vector<Tab> members;
 std::vector<Tab> rest;
 for(auto& tab:tabs_) {
  if(tab.group_id==group_id) members.push_back(std::move(tab));
  else rest.push_back(std::move(tab));
 }
 if(members.empty()) return false;
 auto insert_it=rest.end();
 if(before_id) {
  const auto found=std::find_if(rest.begin(),rest.end(),[before_id](const Tab& t){ return t.id==before_id; });
  if(found!=rest.end()) insert_it=found;
 }
 rest.insert(insert_it,
             std::make_move_iterator(members.begin()),
             std::make_move_iterator(members.end()));
 tabs_=std::move(rest);
 sync_group_order();
 return true;
}
bool TabModel::set_tab_group(TabId id, std::string group_id) {
 auto* tab=mutable_tab(id);
 if(!tab || closing(id)) return false;
 if(!group_id.empty() && !find_group(group_id)) return false;
 const std::string old_group=tab->group_id;
 if(old_group==group_id) return true;
 if(!group_id.empty()) tab->pinned=false;
 tab->group_id=std::move(group_id);
 if(!old_group.empty()) prune_empty_group(old_group);
 if(!tab->group_id.empty()) sync_group_order();
 return true;
}
void TabModel::reorder_tabs(const std::vector<TabId>& order) {
 std::map<TabId, size_t> pos;
 for(size_t i=0; i<order.size(); ++i) pos[order[i]] = i;
 std::stable_sort(tabs_.begin(), tabs_.end(), [&pos](const Tab& a, const Tab& b) {
  auto itA = pos.find(a.id);
  auto itB = pos.find(b.id);
  size_t posA = itA != pos.end() ? itA->second : std::numeric_limits<size_t>::max();
  size_t posB = itB != pos.end() ? itB->second : std::numeric_limits<size_t>::max();
  return posA < posB;
 });
}
bool TabModel::move_tab_before(TabId id, TabId before_id) {
 auto it = std::find_if(tabs_.begin(), tabs_.end(), [id](const Tab& t){ return t.id == id; });
 if (it == tabs_.end()) return false;
 Tab extracted = std::move(*it);
 extracted.opener_id = 0; // Manual reorder detaches opener chain so close uses new neighbors.
 tabs_.erase(it);
 if (before_id) {
  auto insert_it = std::find_if(tabs_.begin(), tabs_.end(), [before_id](const Tab& t){ return t.id == before_id; });
  if (insert_it != tabs_.end()) {
   tabs_.insert(insert_it, std::move(extracted));
   return true;
  }
 }
 tabs_.push_back(std::move(extracted));
 return true;
}
bool TabModel::set_group_collapsed(const std::string& id, bool collapsed) {
 auto* group=mutable_group(id);
 if(!group) return false;
 group->collapsed=collapsed;
 return true;
}
// Slate note: Ignore observations from an older document generation so late callbacks cannot overwrite
// newer page state.
void TabModel::observe(TabId id,const ProtectionSignals& signals) {
 if(auto* tab=mutable_tab(id)) {
  if(signals.document_generation<tab->protection.document_generation) return;
  if(signals.document_generation!=tab->protection.document_generation) tab->page_interacted=false;
  tab->protection=signals;
  refresh_protection();
 }
}
void TabModel::note_interaction(TabId id) {
 if(auto* tab=mutable_tab(id)) { tab->page_interacted=true; refresh_protection(); }
}
void TabModel::refresh_protection() {
 const auto now=std::chrono::steady_clock::now();
 for(auto& tab:tabs_) if(live(tab.id) && !closing(tab.id))
  tab.state=tab.selected ? Lifecycle::Active : tab.is_protected(now) ? Lifecycle::Protected : Lifecycle::Warm;
}
bool TabModel::begin_close(TabId id,CloseReason reason) {
 const auto* tab=find(id);
 if(!tab || closing(id) || (reason==CloseReason::Discard && tab->protected_content)) return false;
 closing_[id]=reason;
 return true;
}
void TabModel::cancel_close(TabId id) { closing_.erase(id); }
// Slate note: Removing a tab deletes its record; discarding keeps the record and marks its live page
// absent.
void TabModel::closed(TabId id) {
 const auto pending=closing_.find(id);
 const auto reason=pending==closing_.end() ? CloseReason::Discard : pending->second;
 closing_.erase(id); live_.erase(id);
 if(reason==CloseReason::Remove) {
  const bool was_selected=selected()==id;
  const auto it=std::find_if(tabs_.begin(),tabs_.end(),[id](const auto& tab){return tab.id==id;});
  if(it==tabs_.end()) return;
  const auto index=static_cast<size_t>(it-tabs_.begin());
  const std::string old_group=it->group_id;
  const TabId closed_opener=it->opener_id;
  tabs_.erase(it);
  // Re-parent any surviving children of the closed tab to its own opener.
  for(auto& tab:tabs_) if(tab.opener_id==id) tab.opener_id=closed_opener;
  if(!old_group.empty()) prune_empty_group(old_group);
  if(was_selected && !tabs_.empty()) {
   bool picked=false;
   if(closed_opener) {
    // 1. Prefer next sibling from the same opener (reading through opened links in order).
    if(index<tabs_.size() && tabs_[index].opener_id==closed_opener)
     picked=select(tabs_[index].id);
    // 2. Otherwise previous sibling from the same opener.
    if(!picked && index>0 && tabs_[index-1].opener_id==closed_opener)
     picked=select(tabs_[index-1].id);
    // 3. Otherwise return focus to the opener tab itself.
    if(!picked)
     picked=select(closed_opener);
   }
   if(!picked) {
    for(size_t offset=0;offset<tabs_.size();++offset) {
     const auto candidate=tabs_[(std::min(index,tabs_.size()-1)+offset)%tabs_.size()].id;
     if(select(candidate)) break;
    }
   }
  }
 } else if(auto* tab=mutable_tab(id)) {
  tab->state=Lifecycle::Discarded;
  tab->protection={}; tab->page_interacted=false;
 }
 if(!selected()) for(const auto& tab:tabs_) if(select(tab.id)) break;
}
}
