// File purpose: Stores active and parked split groups (horizontal, vertical, and 3-pane L-shape
// hybrid splits), 2D pane/divider geometry, divider shares, spatial neighbor moves, and
// pane-selection rules. Layout state over existing tab IDs; does not own or create page views.

#pragma once

#include "core/browser_engine.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <optional>
#include <vector>

namespace slate {

enum class SplitSide { Left, Right };
enum class SplitOrientation { Horizontal, Vertical };
enum class SplitDropSide { None = 0, Left = 1, Right = 2, Top = 3, Bottom = 4, Center = 5 };
enum class SplitOpenAction { ShowExisting, PairWithBase, UnavailableTarget };

struct SplitRect {
 double x = 0.0;
 double y = 0.0;
 double w = 0.0;
 double h = 0.0;
};

struct SplitPaneBox {
 TabId tab = 0;
 SplitRect rect;
};

struct SplitDividerBox {
 int index = 0;               // Root slot divider index, or -1 if stack divider.
 int stack_slot = -1;         // Root slot index owning a perpendicular 2-pane stack, or -1.
 bool vertical_line = true;   // True = vertical splitter (col-resize), false = horizontal (row-resize).
 SplitRect rect;
};

struct SplitSlot {
 double size = 0.5;
 TabId tab = 0;               // Used when !is_stack()
 std::array<TabId, 2> stack = {0, 0};
 std::array<double, 2> stack_sizes = {0.5, 0.5};

 bool is_stack() const { return stack[0] != 0 && stack[1] != 0; }
 size_t pane_count() const { return is_stack() ? 2 : (tab ? 1 : 0); }

 bool contains(TabId id) const {
  if (!id) return false;
  if (is_stack()) return stack[0] == id || stack[1] == id;
  return tab == id;
 }
};

struct SplitPair {
 static constexpr size_t kMaxPanes = 4;     // Core structural capacity (legacy tests allow up to 4).
 static constexpr size_t kUiMaxPanes = 3;   // Interactive UI split limit (up to 3 panes at once).
 static constexpr double kMinPanePx = 220.0;

 TabId left = 0;
 TabId right = 0;
 double ratio = 0.5;
 SplitSide active = SplitSide::Left;

 SplitOrientation orientation = SplitOrientation::Horizontal;
 std::vector<SplitSlot> slots;

 // Flat display-order mirror (2..kMaxPanes panes, sizes summing to 1.0).
 std::vector<TabId> tabs;
 std::vector<double> sizes;
 TabId focused = 0;

 SplitPair() = default;
 SplitPair(TabId l, TabId r, double rat = 0.5, SplitSide act = SplitSide::Left,
           SplitOrientation orient = SplitOrientation::Horizontal)
  : left(l), right(r), ratio(rat), active(act), orientation(orient),
    tabs({l, r}), sizes(clamp_sizes({rat, 1.0 - rat})),
    focused(act == SplitSide::Right ? r : l) {
  rebuild_slots_from_flat();
 }
 SplitPair(std::vector<TabId> pane_tabs, std::vector<double> pane_sizes = {}, TabId foc = 0,
           SplitOrientation orient = SplitOrientation::Horizontal)
  : orientation(orient), tabs(std::move(pane_tabs)), focused(foc) {
  if (tabs.size() > kMaxPanes) tabs.resize(kMaxPanes);
  sizes = pane_sizes.size() == tabs.size() ? clamp_sizes(pane_sizes) : even_sizes(tabs.size());
  if (!contains(focused) && !tabs.empty()) focused = tabs.front();
  rebuild_slots_from_flat();
  sync_legacy();
 }

 static double least_share(size_t count) { return count <= 2 ? 0.2 : 0.1; }

 static std::vector<double> even_sizes(size_t count) {
  if (count == 0) return {};
  return std::vector<double>(count, 1.0 / static_cast<double>(count));
 }

 static std::vector<double> clamp_sizes(const std::vector<double>& input) {
  if (input.empty()) return {};
  if (input.size() == 1) return {1.0};
  if (input.size() == 2) {
   double first = (std::isfinite(input[0]) && input[0] > 0.0) ? input[0] : 0.5;
   first = std::clamp(first, 0.2, 0.8);
   return {first, 1.0 - first};
  }
  std::vector<double> shares(input.size());
  double total = 0.0;
  for (size_t i = 0; i < input.size(); ++i) {
   shares[i] = (std::isfinite(input[i]) && input[i] > 0.0) ? input[i] : 1.0;
   total += shares[i];
  }
  if (total <= 0.0) return even_sizes(input.size());
  for (double& s : shares) s /= total;
  const double least = least_share(shares.size());
  double shortage = 0.0;
  double spare = 0.0;
  for (double s : shares) {
   if (s < least) shortage += (least - s);
   else spare += (s - least);
  }
  if (shortage > 0.0 && spare > 0.0) {
   for (double& s : shares) {
    if (s < least) s = least;
    else s -= ((s - least) / spare) * shortage;
   }
  }
  return shares;
 }

 static std::vector<double> cut_pixels(double total, const std::vector<double>& shares, double gap) {
  const size_t n = shares.size();
  if (n == 0) return {};
  const double free_px = std::max(0.0, total - gap * static_cast<double>(n - 1));
  std::vector<double> px(n, 0.0);
  double used = 0.0;
  for (size_t i = 0; i + 1 < n; ++i) {
   px[i] = std::round(free_px * shares[i]);
   used += px[i];
  }
  px[n - 1] = std::max(0.0, free_px - used);
  return px;
 }

 void rebuild_slots_from_flat() {
  slots.clear();
  const auto sh = (sizes.size() == tabs.size()) ? sizes : even_sizes(tabs.size());
  for (size_t i = 0; i < tabs.size(); ++i) {
   SplitSlot s;
   s.size = sh[i];
   s.tab = tabs[i];
   slots.push_back(s);
  }
 }

 void normalize_slots() {
  // Remove empty slots.
  slots.erase(std::remove_if(slots.begin(), slots.end(), [](const SplitSlot& s) {
   return s.pane_count() == 0;
  }), slots.end());
  // If only 1 root slot remains and it's a stack, promote the stack and flip orientation.
  if (slots.size() == 1 && slots[0].is_stack()) {
   const auto st = slots[0].stack;
   const auto ss = slots[0].stack_sizes;
   orientation = (orientation == SplitOrientation::Horizontal)
    ? SplitOrientation::Vertical : SplitOrientation::Horizontal;
   slots.clear();
   SplitSlot a; a.size = ss[0]; a.tab = st[0];
   SplitSlot b; b.size = ss[1]; b.tab = st[1];
   slots.push_back(a);
   slots.push_back(b);
  }
  // Normalize root slot sizes.
  if (!slots.empty()) {
   std::vector<double> raw;
   raw.reserve(slots.size());
   for (const auto& s : slots) raw.push_back(s.size);
   const auto clamped = clamp_sizes(raw);
   for (size_t i = 0; i < slots.size(); ++i) {
    slots[i].size = clamped[i];
    if (slots[i].is_stack()) {
     const auto st_clamped = clamp_sizes({slots[i].stack_sizes[0], slots[i].stack_sizes[1]});
     slots[i].stack_sizes = {st_clamped[0], st_clamped[1]};
    }
   }
  }
  // Rebuild flat mirror tabs & sizes.
  tabs.clear();
  sizes.clear();
  for (const auto& s : slots) {
   if (s.is_stack()) {
    tabs.push_back(s.stack[0]);
    tabs.push_back(s.stack[1]);
    sizes.push_back(s.size * s.stack_sizes[0]);
    sizes.push_back(s.size * s.stack_sizes[1]);
   } else if (s.tab) {
    tabs.push_back(s.tab);
    sizes.push_back(s.size);
   }
  }
  if (!contains(focused) && !tabs.empty()) focused = tabs.front();
  sync_legacy();
 }

 bool has_stack() const {
  for (const auto& s : slots) if (s.is_stack()) return true;
  return false;
 }

 void sync_legacy() {
  if (tabs.size() >= 2) {
   left = tabs.front();
   right = tabs.back();
   ratio = (!slots.empty()) ? slots.front().size : (sizes.empty() ? 0.5 : sizes.front());
   active = (focused == right && tabs.size() == 2) ? SplitSide::Right : SplitSide::Left;
  } else {
   left = 0;
   right = 0;
   ratio = 0.5;
   active = SplitSide::Left;
  }
 }

 size_t total_panes() const {
  if (!slots.empty()) {
   size_t c = 0;
   for (const auto& s : slots) c += s.pane_count();
   return c;
  }
  return tabs.size();
 }
 bool valid() const { return total_panes() >= 2; }
 bool is_full(size_t limit = kMaxPanes) const { return total_panes() >= limit; }

 bool contains(TabId id) const {
  if (!id) return false;
  if (!tabs.empty()) {
   return std::find(tabs.begin(), tabs.end(), id) != tabs.end();
  }
  return left == id || right == id;
 }

 int index_of(TabId id) const {
  for (size_t i = 0; i < tabs.size(); ++i) {
   if (tabs[i] == id) return static_cast<int>(i);
  }
  return -1;
 }

 TabId partner_of(TabId id) const {
  const int idx = index_of(id);
  if (idx < 0 || tabs.size() < 2) return 0;
  return (static_cast<size_t>(idx + 1) < tabs.size()) ? tabs[idx + 1] : tabs[idx - 1];
 }

 // Flat linear insertion along main axis (preserved for legacy callers & tests).
 bool insert_pane(TabId tab, TabId neighbour = 0, bool before = false, size_t limit = kMaxPanes) {
  if (!tab || is_full(limit) || contains(tab)) return false;
  if (slots.empty() && !tabs.empty()) rebuild_slots_from_flat();
  size_t pos = slots.size();
  if (neighbour) {
   for (size_t i = 0; i < slots.size(); ++i) {
    if (slots[i].contains(neighbour)) { pos = before ? i : (i + 1); break; }
   }
  }
  SplitSlot ns;
  ns.size = 1.0 / static_cast<double>(slots.size() + 1);
  ns.tab = tab;
  slots.insert(slots.begin() + static_cast<std::ptrdiff_t>(pos), ns);
  const double even = 1.0 / static_cast<double>(slots.size());
  for (auto& s : slots) s.size = even;
  focused = tab;
  normalize_slots();
  return true;
 }

 // 2D insertion supporting Left/Right/Top/Bottom (creates L-shape stack when perpendicular!).
 bool insert_pane_2d(TabId tab, TabId anchor, SplitDropSide side, size_t limit = kUiMaxPanes) {
  if (!tab || is_full(limit) || contains(tab)) return false;
  if (side != SplitDropSide::Left && side != SplitDropSide::Right &&
      side != SplitDropSide::Top && side != SplitDropSide::Bottom) return false;
  if (slots.empty() && !tabs.empty()) rebuild_slots_from_flat();
  const bool drop_horiz = (side == SplitDropSide::Left || side == SplitDropSide::Right);
  const bool before = (side == SplitDropSide::Left || side == SplitDropSide::Top);
  const bool along = (orientation == SplitOrientation::Horizontal) == drop_horiz;

  if (along) {
   return insert_pane(tab, anchor, before, limit);
  }

  // Perpendicular drop onto anchor's slot -> convert single slot into a 2-pane perpendicular stack!
  for (size_t i = 0; i < slots.size(); ++i) {
   if (!slots[i].contains(anchor)) continue;
   if (!slots[i].is_stack()) {
    const TabId existing = slots[i].tab;
    slots[i].tab = 0;
    slots[i].stack = before ? std::array<TabId, 2>{tab, existing}
                            : std::array<TabId, 2>{existing, tab};
    slots[i].stack_sizes = {0.5, 0.5};
    focused = tab;
    normalize_slots();
    return true;
   }
   return false;
  }
  return insert_pane(tab, anchor, before, limit);
 }

 bool remove_pane(TabId tab) {
  if (slots.empty() && !tabs.empty()) rebuild_slots_from_flat();
  const TabId next_focus = partner_of(tab);
  bool found = false;
  for (auto it = slots.begin(); it != slots.end(); ++it) {
   if (it->is_stack()) {
    if (it->stack[0] == tab) {
     it->tab = it->stack[1];
     it->stack = {0, 0};
     it->stack_sizes = {0.5, 0.5};
     found = true;
     break;
    } else if (it->stack[1] == tab) {
     it->tab = it->stack[0];
     it->stack = {0, 0};
     it->stack_sizes = {0.5, 0.5};
     found = true;
     break;
    }
   } else if (it->tab == tab) {
    slots.erase(it);
    found = true;
    break;
   }
  }
  if (!found) return valid();
  if (focused == tab) focused = next_focus;
  normalize_slots();
  return valid();
 }

 bool swap_panes(TabId a, TabId b) {
  if (!a || !b || a == b || !contains(a) || !contains(b)) return false;
  if (slots.empty() && !tabs.empty()) rebuild_slots_from_flat();
  for (auto& s : slots) {
   if (s.is_stack()) {
    for (int k = 0; k < 2; ++k) {
     if (s.stack[k] == a) s.stack[k] = b;
     else if (s.stack[k] == b) s.stack[k] = a;
    }
   } else {
    if (s.tab == a) s.tab = b;
    else if (s.tab == b) s.tab = a;
   }
  }
  normalize_slots();
  return true;
 }

 // Compute exact 2D pane boxes & divider boxes in top-down (or flipped) coordinates [0..width] x [0..height].
 // Note: In AppKit non-flipped NSView coordinates, caller flips y = height - (r.y + r.h).
 void compute_geometry(double width, double height, double gap,
                       std::vector<SplitPaneBox>& out_panes,
                       std::vector<SplitDividerBox>& out_dividers) const {
  out_panes.clear();
  out_dividers.clear();
  if (slots.empty() || width <= 0.0 || height <= 0.0) return;

  const bool horiz = (orientation == SplitOrientation::Horizontal);
  std::vector<double> root_shares;
  root_shares.reserve(slots.size());
  for (const auto& s : slots) root_shares.push_back(s.size);
  const auto root_px = cut_pixels(horiz ? width : height, root_shares, gap);

  double cursor = 0.0;
  for (size_t i = 0; i < slots.size(); ++i) {
   const double main_len = root_px[i];
   const SplitRect slot_rect = horiz
    ? SplitRect{cursor, 0.0, main_len, height}
    : SplitRect{0.0, cursor, width, main_len};

   if (slots[i].is_stack()) {
    const std::vector<double> st_shares = {slots[i].stack_sizes[0], slots[i].stack_sizes[1]};
    const auto st_px = cut_pixels(horiz ? slot_rect.h : slot_rect.w, st_shares, gap);
    if (horiz) {
     out_panes.push_back({slots[i].stack[0], {slot_rect.x, slot_rect.y, slot_rect.w, st_px[0]}});
     out_dividers.push_back({-1, static_cast<int>(i), false,
                             {slot_rect.x, slot_rect.y + st_px[0], slot_rect.w, gap}});
     out_panes.push_back({slots[i].stack[1], {slot_rect.x, slot_rect.y + st_px[0] + gap, slot_rect.w, st_px[1]}});
    } else {
     out_panes.push_back({slots[i].stack[0], {slot_rect.x, slot_rect.y, st_px[0], slot_rect.h}});
     out_dividers.push_back({-1, static_cast<int>(i), true,
                             {slot_rect.x + st_px[0], slot_rect.y, gap, slot_rect.h}});
     out_panes.push_back({slots[i].stack[1], {slot_rect.x + st_px[0] + gap, slot_rect.y, st_px[1], slot_rect.h}});
    }
   } else if (slots[i].tab) {
    out_panes.push_back({slots[i].tab, slot_rect});
   }

   if (i + 1 < slots.size()) {
    const SplitRect div_rect = horiz
     ? SplitRect{cursor + main_len, 0.0, gap, height}
     : SplitRect{0.0, cursor + main_len, width, gap};
    out_dividers.push_back({static_cast<int>(i), -1, horiz, div_rect});
   }
   cursor += main_len + gap;
  }
 }

 // Spatial neighbor finder in normalized [0..1]x[0..1] top-down space.
 TabId neighbor_in_direction(TabId from, SplitDropSide dir) const {
  if (!contains(from)) return 0;
  std::vector<SplitPaneBox> boxes;
  std::vector<SplitDividerBox> divs;
  compute_geometry(1000.0, 1000.0, 0.0, boxes, divs);
  const SplitRect* src = nullptr;
  for (const auto& b : boxes) if (b.tab == from) { src = &b.rect; break; }
  if (!src) return 0;

  TabId best = 0;
  double best_gap = 1e9;
  double best_overlap = -1.0;
  double best_cross = 1e9;

  for (const auto& b : boxes) {
   if (b.tab == from) continue;
   double gap_val = -1.0;
   double overlap = 0.0;
   double cross_start = 0.0;
   if (dir == SplitDropSide::Left) {
    gap_val = src->x - (b.rect.x + b.rect.w);
    overlap = std::min(src->y + src->h, b.rect.y + b.rect.h) - std::max(src->y, b.rect.y);
    cross_start = b.rect.y;
   } else if (dir == SplitDropSide::Right) {
    gap_val = b.rect.x - (src->x + src->w);
    overlap = std::min(src->y + src->h, b.rect.y + b.rect.h) - std::max(src->y, b.rect.y);
    cross_start = b.rect.y;
   } else if (dir == SplitDropSide::Top) {
    gap_val = src->y - (b.rect.y + b.rect.h);
    overlap = std::min(src->x + src->w, b.rect.x + b.rect.w) - std::max(src->x, b.rect.x);
    cross_start = b.rect.x;
   } else if (dir == SplitDropSide::Bottom) {
    gap_val = b.rect.y - (src->y + src->h);
    overlap = std::min(src->x + src->w, b.rect.x + b.rect.w) - std::max(src->x, b.rect.x);
    cross_start = b.rect.x;
   }
   if (gap_val >= -1e-3 && overlap > 1e-3) {
    const bool better = (!best) ||
     (gap_val < best_gap - 1e-3) ||
     (std::abs(gap_val - best_gap) <= 1e-3 && overlap > best_overlap + 1e-3) ||
     (std::abs(gap_val - best_gap) <= 1e-3 && std::abs(overlap - best_overlap) <= 1e-3 && cross_start < best_cross);
    if (better) {
     best = b.tab;
     best_gap = gap_val;
     best_overlap = overlap;
     best_cross = cross_start;
    }
   }
  }
  return best;
 }
};

// Split groups only reference existing tabs. The selected split is kept in the
// foreground fields; parked splits retain membership, orientation, slots, and divider positions.
struct WorkspaceLayout {
 static constexpr size_t kMaxPanes = SplitPair::kMaxPanes;
 static constexpr size_t kUiMaxPanes = SplitPair::kUiMaxPanes;
 static constexpr double kMinPaneWidth = 250.0;
 static constexpr double kMinPanePx = 220.0;

 TabId left = 0;
 TabId right = 0;
 double ratio = 0.5;
 SplitSide active = SplitSide::Left;

 SplitOrientation active_orientation = SplitOrientation::Horizontal;
 std::vector<SplitSlot> active_slots;
 std::vector<TabId> active_tabs_list;
 std::vector<double> active_sizes_list;
 TabId active_focused_tab = 0;
 std::vector<SplitPair> parked;

 bool split() const {
  if (active_tabs_list.size() >= 2) return true;
  return left && right && left != right;
 }
 size_t pane_count() const {
  if (active_tabs_list.size() >= 2) return active_tabs_list.size();
  return (left && right && left != right) ? 2 : 0;
 }
 bool is_full() const { return pane_count() >= kMaxPanes; }
 bool is_ui_full() const { return pane_count() >= kUiMaxPanes; }
 bool contains(TabId id) const {
  if (!id || !split()) return false;
  if (active_tabs_list.size() >= 2) {
   return std::find(active_tabs_list.begin(), active_tabs_list.end(), id) != active_tabs_list.end();
  }
  return left == id || right == id;
 }
 bool visible_for(TabId selected) const { return contains(selected); }
 bool member(TabId id) const { return pair_for(id).has_value(); }

 TabId active_tab() const {
  if (active_tabs_list.size() >= 2) {
   if (active_focused_tab && contains(active_focused_tab)) return active_focused_tab;
   return active == SplitSide::Right ? right : left;
  }
  return active == SplitSide::Left ? left : right;
 }

 const std::vector<TabId>& active_tabs() const { return active_tabs_list; }

 std::vector<double> active_sizes() const {
  if (active_tabs_list.size() == 2 && active_sizes_list.size() == 2 && active_slots.size() == 2 && !has_stack()) {
   if (std::abs(active_sizes_list[0] - ratio) > 1e-9) {
    return SplitPair::clamp_sizes({ratio, 1.0 - ratio});
   }
  }
  if (active_sizes_list.size() == active_tabs_list.size() && !active_sizes_list.empty()) {
   return active_sizes_list;
  }
  return SplitPair::even_sizes(active_tabs_list.size());
 }

 bool has_stack() const {
  for (const auto& s : active_slots) if (s.is_stack()) return true;
  return false;
 }

 int pane_index(TabId id) const {
  for (size_t i = 0; i < active_tabs_list.size(); ++i) {
   if (active_tabs_list[i] == id) return static_cast<int>(i);
  }
  return -1;
 }

 SplitPair foreground_pair() const {
  SplitPair p;
  if (active_tabs_list.size() >= 2) {
   p.orientation = active_orientation;
   p.tabs = active_tabs_list;
   p.sizes = active_sizes();
   p.focused = active_tab();
   if (!active_slots.empty()) {
    p.slots = active_slots;
    if (p.slots.size() == 2 && !p.has_stack() && std::abs(p.slots[0].size - ratio) > 1e-9) {
     const auto cs = SplitPair::clamp_sizes({ratio, 1.0 - ratio});
     p.slots[0].size = cs[0];
     p.slots[1].size = cs[1];
    }
   } else {
    p.rebuild_slots_from_flat();
   }
   p.sync_legacy();
   if (active_tabs_list.size() == 2 && !p.has_stack()) p.ratio = ratio;
  } else if (left && right && left != right) {
   p = SplitPair(left, right, ratio, active, active_orientation);
  }
  return p;
 }

 std::optional<SplitPair> pair_for(TabId id) const {
  if (contains(id)) return foreground_pair();
  for (const auto& pair : parked) if (pair.contains(id)) return pair;
  return std::nullopt;
 }

 bool same_pair(TabId a, TabId b) const {
  const auto pair = pair_for(a);
  return pair && pair->contains(b);
 }

 SplitOpenAction open_action(TabId source, TabId base) const {
  if (member(source)) return SplitOpenAction::ShowExisting;
  if (!base || base == source || member(base)) return SplitOpenAction::UnavailableTarget;
  return SplitOpenAction::PairWithBase;
 }

 std::vector<SplitPair> pairs() const {
  auto result = parked;
  if (split()) result.push_back(foreground_pair());
  return result;
 }

 bool open(TabId base, TabId added, SplitSide side) {
  return open_oriented(base, added, side == SplitSide::Left ? SplitDropSide::Left : SplitDropSide::Right);
 }

 bool open_oriented(TabId base, TabId added, SplitDropSide side) {
  if (!base || !added || base == added || member(base) || member(added)) return false;
  if (side != SplitDropSide::Left && side != SplitDropSide::Right &&
      side != SplitDropSide::Top && side != SplitDropSide::Bottom) return false;
  if (split()) parked.push_back(foreground_pair());
  const bool vertical = (side == SplitDropSide::Top || side == SplitDropSide::Bottom);
  const bool before = (side == SplitDropSide::Left || side == SplitDropSide::Top);
  const TabId first = before ? added : base;
  const TabId second = before ? base : added;
  SplitPair p(first, second, 0.5, before ? SplitSide::Left : SplitSide::Right,
              vertical ? SplitOrientation::Vertical : SplitOrientation::Horizontal);
  p.focused = added;
  load_foreground(p);
  return true;
 }

 bool open_group(const std::vector<TabId>& tabs, const std::vector<double>& sizes = {},
                 TabId focused = 0, SplitOrientation orient = SplitOrientation::Horizontal) {
  if (tabs.size() < 2 || tabs.size() > kMaxPanes) return false;
  for (size_t i = 0; i < tabs.size(); ++i) {
   if (!tabs[i] || member(tabs[i])) return false;
   for (size_t j = i + 1; j < tabs.size(); ++j) if (tabs[i] == tabs[j]) return false;
  }
  if (split()) parked.push_back(foreground_pair());
  SplitPair p(tabs, sizes, focused, orient);
  load_foreground(p);
  return true;
 }

 // Restore a complete 2D split layout (orientation, root slots, perpendicular stacks, and focus).
 bool restore_pair(const SplitPair& raw) {
  SplitPair norm = raw;
  if (norm.slots.empty() && !norm.tabs.empty()) norm.rebuild_slots_from_flat();
  norm.normalize_slots();
  if (!norm.valid() || norm.total_panes() > kMaxPanes) return false;
  for (size_t i = 0; i < norm.tabs.size(); ++i) {
   if (!norm.tabs[i] || member(norm.tabs[i])) return false;
   for (size_t j = i + 1; j < norm.tabs.size(); ++j) if (norm.tabs[i] == norm.tabs[j]) return false;
  }
  if (split()) parked.push_back(foreground_pair());
  load_foreground(norm);
  return true;
 }

 // Insert a 3rd (or legacy 4th) pane along the main axis.
 bool add_pane(TabId added, TabId neighbour = 0, bool before = false, size_t limit = kMaxPanes) {
  if (!split() || !added || pane_count() >= limit || member(added)) return false;
  SplitPair fg = foreground_pair();
  if (!fg.insert_pane(added, neighbour, before, limit)) return false;
  load_foreground(fg);
  return true;
 }

 // Insert a pane in 2D (supports Left/Right/Top/Bottom & L-shape perpendicular stacking).
 bool add_pane_2d(TabId added, TabId anchor, SplitDropSide side, size_t limit = kUiMaxPanes) {
  if (!split() || !added || pane_count() >= limit || member(added)) return false;
  SplitPair fg = foreground_pair();
  if (!fg.insert_pane_2d(added, anchor, side, limit)) return false;
  load_foreground(fg);
  return true;
 }

 // Add a tab onto a parked OR foreground split (used for sidebar drag-onto-split-row!).
 bool add_pane_to_split_containing(TabId added, TabId anchor, SplitDropSide side, size_t limit = kUiMaxPanes) {
  if (!added || !anchor || added == anchor || member(added)) return false;
  if (!contains(anchor)) select(anchor);
  if (contains(anchor)) return add_pane_2d(added, anchor, side, limit);
  return open_oriented(anchor, added, side);
 }

 // Move or swap a pane within the active split (Center = swap, edge = redock/reorder).
 bool move_pane_to(TabId moving, TabId anchor, SplitDropSide side) {
  if (!split() || !moving || !anchor || moving == anchor || !contains(moving) || !contains(anchor)) return false;
  SplitPair fg = foreground_pair();
  if (side == SplitDropSide::Center) {
   if (!fg.swap_panes(moving, anchor)) return false;
   fg.focused = moving;
   load_foreground(fg);
   return true;
  }
  const bool drop_horiz = (side == SplitDropSide::Left || side == SplitDropSide::Right);
  const bool before = (side == SplitDropSide::Left || side == SplitDropSide::Top);
  const bool along = (fg.orientation == SplitOrientation::Horizontal) == drop_horiz;

  // Same-axis reorder without stacks preserves slot sizes.
  if (along && !fg.has_stack()) {
   int from_idx = -1, to_idx = -1;
   for (size_t i = 0; i < fg.slots.size(); ++i) {
    if (fg.slots[i].tab == moving) from_idx = static_cast<int>(i);
    if (fg.slots[i].tab == anchor) to_idx = static_cast<int>(i);
   }
   if (from_idx >= 0 && to_idx >= 0) {
    SplitSlot moved = fg.slots[from_idx];
    fg.slots.erase(fg.slots.begin() + from_idx);
    if (from_idx < to_idx) --to_idx;
    const size_t insert_at = before ? static_cast<size_t>(to_idx) : static_cast<size_t>(to_idx + 1);
    fg.slots.insert(fg.slots.begin() + static_cast<std::ptrdiff_t>(insert_at), moved);
    fg.focused = moving;
    fg.normalize_slots();
    load_foreground(fg);
    return true;
   }
  }

  // General 2D redock: remove `moving` then insert relative to `anchor` on `side`.
  if (fg.total_panes() == 2) {
   const bool vertical = (side == SplitDropSide::Top || side == SplitDropSide::Bottom);
   const TabId first = before ? moving : anchor;
   const TabId second = before ? anchor : moving;
   SplitPair rebuilt(first, second, 0.5, before ? SplitSide::Left : SplitSide::Right,
                     vertical ? SplitOrientation::Vertical : SplitOrientation::Horizontal);
   rebuilt.focused = moving;
   load_foreground(rebuilt);
   return true;
  }
  fg.remove_pane(moving);
  if (!fg.insert_pane_2d(moving, anchor, side, kMaxPanes)) return false;
  fg.focused = moving;
  load_foreground(fg);
  return true;
 }

 // Swap focused/specified pane with its spatial neighbor (Left/Right/Top/Bottom).
 bool move_pane_direction(TabId tab, SplitDropSide dir) {
  if (!split() || !contains(tab)) return false;
  SplitPair fg = foreground_pair();
  const TabId neighbor = fg.neighbor_in_direction(tab, dir);
  if (!neighbor) return false;
  if (!fg.swap_panes(tab, neighbor)) return false;
  fg.focused = tab;
  load_foreground(fg);
  return true;
 }

 TabId neighbor_for(TabId tab, SplitDropSide dir) const {
  if (!split() || !contains(tab)) return 0;
  return foreground_pair().neighbor_in_direction(tab, dir);
 }

 void flip() {
  if (!split()) return;
  SplitPair fg = foreground_pair();
  std::reverse(fg.slots.begin(), fg.slots.end());
  fg.normalize_slots();
  load_foreground(fg);
 }

 void toggle_orientation() {
  if (!split()) return;
  SplitPair fg = foreground_pair();
  fg.orientation = (fg.orientation == SplitOrientation::Horizontal)
   ? SplitOrientation::Vertical : SplitOrientation::Horizontal;
  fg.normalize_slots();
  load_foreground(fg);
 }

 TabId cycle_focus(int delta) {
  if (!split() || active_tabs_list.empty()) return 0;
  const int n = static_cast<int>(active_tabs_list.size());
  int cur = pane_index(active_tab());
  if (cur < 0) cur = 0;
  const int next = ((cur + delta) % n + n) % n;
  const TabId id = active_tabs_list[next];
  select(id);
  return id;
 }

 // Resize either a root divider (`stack_slot < 0`, `divider_index >= 0`) or a stack divider (`stack_slot >= 0`).
 void resize_divider(int divider_index, int stack_slot, double delta_px,
                     double width, double height, double gap) {
  if (!split()) return;
  SplitPair fg = foreground_pair();
  if (stack_slot >= 0 && static_cast<size_t>(stack_slot) < fg.slots.size() && fg.slots[stack_slot].is_stack()) {
   const bool horiz = (fg.orientation == SplitOrientation::Horizontal);
   const double axis_len = std::max(1.0, (horiz ? height : width) - gap);
   auto& ss = fg.slots[stack_slot].stack_sizes;
   const double px0 = axis_len * ss[0];
   const double px1 = axis_len * ss[1];
   const double min_px = std::min({kMinPanePx, px0, px1});
   const double next0 = std::clamp(px0 + delta_px, min_px, axis_len - min_px);
   ss[0] = next0 / axis_len;
   ss[1] = 1.0 - ss[0];
   fg.normalize_slots();
   load_foreground(fg);
   return;
  }
  if (divider_index >= 0 && static_cast<size_t>(divider_index + 1) < fg.slots.size()) {
   const bool horiz = (fg.orientation == SplitOrientation::Horizontal);
   const size_t n = fg.slots.size();
   const double free_px = std::max(1.0, (horiz ? width : height) - gap * static_cast<double>(n - 1));
   const size_t a = static_cast<size_t>(divider_index);
   const size_t b = a + 1;
   const double px_a = free_px * fg.slots[a].size;
   const double px_b = free_px * fg.slots[b].size;
   const double pair_px = px_a + px_b;
   const double min_px = std::min({kMinPanePx, px_a, px_b});
   const double next_a = std::clamp(px_a + delta_px, min_px, pair_px - min_px);
   const double next_b = pair_px - next_a;
   fg.slots[a].size = next_a / free_px;
   fg.slots[b].size = next_b / free_px;
   fg.normalize_slots();
   load_foreground(fg);
  }
 }

 // Double-clicking a divider evens its two adjacent panes 50/50.
 void even_divider(int divider_index, int stack_slot) {
  if (!split()) return;
  SplitPair fg = foreground_pair();
  if (stack_slot >= 0 && static_cast<size_t>(stack_slot) < fg.slots.size() && fg.slots[stack_slot].is_stack()) {
   fg.slots[stack_slot].stack_sizes = {0.5, 0.5};
   fg.normalize_slots();
   load_foreground(fg);
   return;
  }
  if (divider_index >= 0 && static_cast<size_t>(divider_index + 1) < fg.slots.size()) {
   const size_t a = static_cast<size_t>(divider_index);
   const size_t b = a + 1;
   const double half = (fg.slots[a].size + fg.slots[b].size) * 0.5;
   fg.slots[a].size = half;
   fg.slots[b].size = half;
   fg.normalize_slots();
   load_foreground(fg);
  }
 }

 // Replace a specific tab inside the foreground split (e.g., filling a blank pane).
 bool replace_tab(TabId target, TabId replacement) {
  if (!split() || !target || !replacement || !contains(target)) return false;
  if (target == replacement) { active_focused_tab = replacement; sync_legacy_from_active(); return true; }
  if (contains(replacement)) {
   SplitPair fg = foreground_pair();
   fg.swap_panes(target, replacement);
   fg.focused = replacement;
   load_foreground(fg);
   return true;
  }
  drop_pair_containing(replacement);
  SplitPair fg = foreground_pair();
  for (auto& s : fg.slots) {
   if (s.is_stack()) {
    if (s.stack[0] == target) s.stack[0] = replacement;
    else if (s.stack[1] == target) s.stack[1] = replacement;
   } else if (s.tab == target) {
    s.tab = replacement;
   }
  }
  fg.focused = replacement;
  fg.normalize_slots();
  load_foreground(fg);
  return true;
 }

 // Legacy 2-pane replace helper.
 void replace(TabId id, SplitSide side) {
  if (!split() || !id) return;
  const TabId target = side == SplitSide::Left ? left : right;
  const TabId opposite = side == SplitSide::Left ? right : left;
  if (active_tabs_list.size() == 2 && id == opposite) { swap(); active = side; active_focused_tab = id; return; }
  replace_tab(target, id);
  active = side;
 }

 void select(TabId id) {
  if (!id) return;
  if (!contains(id)) {
   for (size_t i = 0; i < parked.size(); ++i) if (parked[i].contains(id)) {
    const SplitPair previous = foreground_pair();
    const SplitPair incoming = parked[i];
    if (previous.valid()) parked[i] = previous;
    else parked.erase(parked.begin() + static_cast<std::ptrdiff_t>(i));
    load_foreground(incoming);
    break;
   }
  }
  if (contains(id)) {
   active_focused_tab = id;
   if (id == left) active = SplitSide::Left;
   else if (id == right) active = SplitSide::Right;
  }
 }

 void set_sizes(const std::vector<double>& sizes) {
  if (!split() || sizes.size() != active_tabs_list.size()) return;
  active_sizes_list = SplitPair::clamp_sizes(sizes);
  if (!has_stack() && active_slots.size() == active_sizes_list.size()) {
   for (size_t i = 0; i < active_slots.size(); ++i) active_slots[i].size = active_sizes_list[i];
  }
  ratio = active_sizes_list.front();
 }

 void even() {
  if (!split()) return;
  SplitPair fg = foreground_pair();
  const double share = fg.slots.empty() ? 0.5 : (1.0 / static_cast<double>(fg.slots.size()));
  for (auto& s : fg.slots) {
   s.size = share;
   if (s.is_stack()) s.stack_sizes = {0.5, 0.5};
  }
  fg.normalize_slots();
  load_foreground(fg);
 }

 TabId remove(TabId id) {
  if (!id) return 0;
  if (contains(id)) {
   SplitPair fg = foreground_pair();
   const TabId survivor = fg.partner_of(id);
   if (fg.remove_pane(id)) {
    load_foreground(fg);
    return survivor;
   }
   clear();
   return survivor;
  }
  for (auto it = parked.begin(); it != parked.end(); ++it) if (it->contains(id)) {
   const TabId survivor = it->partner_of(id);
   if (!it->remove_pane(id)) parked.erase(it);
   return survivor;
  }
  return 0;
 }

 void clear() {
  if (parked.empty()) {
   active_orientation = SplitOrientation::Horizontal;
   active_slots.clear();
   active_tabs_list.clear();
   active_sizes_list.clear();
   active_focused_tab = 0;
   left = right = 0;
   ratio = 0.5;
   active = SplitSide::Left;
  } else {
   const SplitPair next = parked.back();
   parked.pop_back();
   load_foreground(next);
  }
 }

 void clear_all() {
  parked.clear();
  active_orientation = SplitOrientation::Horizontal;
  active_slots.clear();
  active_tabs_list.clear();
  active_sizes_list.clear();
  active_focused_tab = 0;
  left = right = 0;
  ratio = 0.5;
  active = SplitSide::Left;
 }

 void swap() {
  if (!split()) return;
  if (active_tabs_list.size() == 2 && !has_stack()) {
   std::swap(active_tabs_list[0], active_tabs_list[1]);
   active_sizes_list = {1.0 - ratio, ratio};
   if (active_slots.size() == 2) {
    std::swap(active_slots[0], active_slots[1]);
    active_slots[0].size = 1.0 - ratio;
    active_slots[1].size = ratio;
   }
   std::swap(left, right);
   active = active == SplitSide::Left ? SplitSide::Right : SplitSide::Left;
   ratio = 1.0 - ratio;
   active_focused_tab = active == SplitSide::Left ? left : right;
   return;
  }
  flip();
 }

 bool collapsed_for_width(double width) const {
  if (!split() || width <= 0.0) return false;
  if (active_orientation == SplitOrientation::Vertical && !has_stack()) return false;
  const size_t cols = (active_orientation == SplitOrientation::Horizontal)
   ? (active_slots.empty() ? pane_count() : active_slots.size())
   : (has_stack() ? 2 : 1);
  return width < static_cast<double>(cols) * kMinPaneWidth;
 }

 double clamped_ratio(double width) const {
  if (width <= 0) return 0.5;
  const double minimum = std::min(360.0, std::max(160.0, width * 0.35));
  const double edge = std::min(0.5, minimum / width);
  return std::clamp(ratio, edge, 1.0 - edge);
 }

 std::vector<double> clamped_sizes(double width) const {
  const size_t n = pane_count();
  if (n == 0) return {};
  if (n == 2) {
   const double r = clamped_ratio(width);
   return {r, 1.0 - r};
  }
  return SplitPair::clamp_sizes(active_sizes());
 }

private:
 void sync_legacy_from_active() {
  if (active_tabs_list.size() >= 2) {
   left = active_tabs_list.front();
   right = active_tabs_list.back();
   if (active_sizes_list.size() != active_tabs_list.size()) {
    active_sizes_list = SplitPair::even_sizes(active_tabs_list.size());
   }
   ratio = (!active_slots.empty()) ? active_slots.front().size : active_sizes_list.front();
   active = (active_focused_tab == right && active_tabs_list.size() == 2) ? SplitSide::Right : SplitSide::Left;
  } else {
   left = right = 0;
   ratio = 0.5;
   active = SplitSide::Left;
  }
 }

 void load_foreground(const SplitPair& pair) {
  SplitPair norm = pair;
  if (norm.slots.empty() && !norm.tabs.empty()) norm.rebuild_slots_from_flat();
  norm.normalize_slots();
  active_orientation = norm.orientation;
  active_slots = norm.slots;
  active_tabs_list = norm.tabs;
  active_sizes_list = norm.sizes;
  active_focused_tab = norm.focused;
  if (norm.tabs.size() == 2 && !norm.has_stack()) {
   left = norm.left;
   right = norm.right;
   ratio = norm.ratio;
   active = norm.active;
   if (!active_focused_tab) active_focused_tab = active == SplitSide::Right ? right : left;
  } else {
   sync_legacy_from_active();
  }
 }

 void drop_pair_containing(TabId id) {
  if (contains(id)) {
   SplitPair fg = foreground_pair();
   if (fg.remove_pane(id)) load_foreground(fg);
   else {
    active_orientation = SplitOrientation::Horizontal;
    active_slots.clear();
    active_tabs_list.clear();
    active_sizes_list.clear();
    active_focused_tab = 0;
    left = right = 0;
    ratio = 0.5;
    active = SplitSide::Left;
   }
   return;
  }
  for (auto it = parked.begin(); it != parked.end(); ) {
   if (it->contains(id)) {
    if (!it->remove_pane(id)) it = parked.erase(it);
    else ++it;
   } else {
    ++it;
   }
  }
 }
};

} // namespace slate
