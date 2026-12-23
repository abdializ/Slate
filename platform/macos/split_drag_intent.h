// Passive split targeting used by tab drags over page panes and sidebar rows.
#pragma once
#include "platform/macos/split_workspace.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <deque>

namespace slate {

class SplitDragIntent {
 public:
  // Legacy horizontal edge constants (preserved for existing tests).
  static constexpr double band = 120.0;
  static constexpr double band_share = 0.24;
  static constexpr double slack = 20.0;
  static constexpr double settle = 6.0;
  static constexpr double still = 0.09;
  static constexpr double hold_seconds = still;

  // 2D page drop-zone constants (4 edges + center swap with 16pt spatial hysteresis).
  static constexpr double kEdgeShare = 0.25;
  static constexpr double kEdgeMin = 48.0;
  static constexpr double kEdgeMax = 180.0;
  static constexpr double kHeldSlack = 16.0;
  static constexpr double kPreviewInset = 6.0;

  // Sidebar drag-onto-tab constants (middle 50% band, 250ms dwell, 4pt rest slop).
  static constexpr double kSidebarHoldSec = 0.25;
  static constexpr double kSidebarRestSlop = 4.0;

  static double edge_band(double width) { return std::max(band, width * band_share); }
  static int edge_side(double width, double x, int shown = 0) {
    if (width <= 0 || x < 0 || x > width) return 0;
    const double edge = edge_band(width);
    if (x <= edge + (shown == 1 ? slack : 0)) return 1;
    if (x >= width - edge - (shown == 2 ? slack : 0)) return 2;
    return 0;
  }

  static double edge_band_2d(double length) {
    if (length <= 0.0) return 0.0;
    return std::min({kEdgeMax, std::max(kEdgeMin, length * kEdgeShare), length * 0.5});
  }

  // Resolves 2D page drop target inside `pane` in top-down coordinates (y=0 at top of pane).
  // `x` and `y` are relative to the pane origin.
  static SplitDropSide resolve_pane_drop(double pane_w, double pane_h,
                                         double x, double y,
                                         bool allow_center,
                                         SplitDropSide held = SplitDropSide::None) {
    if (pane_w <= 0.0 || pane_h <= 0.0 || x < 0.0 || x > pane_w || y < 0.0 || y > pane_h) {
      return SplitDropSide::None;
    }
    const double bx = edge_band_2d(pane_w);
    const double by = edge_band_2d(pane_h);
    const double depths[4] = {x, pane_w - x, y, pane_h - y};
    const double bands[4] = {bx, bx, by, by};
    const SplitDropSide sides[4] = {
      SplitDropSide::Left, SplitDropSide::Right, SplitDropSide::Top, SplitDropSide::Bottom
    };

    SplitDropSide best = SplitDropSide::None;
    double best_reach = 1.0 + 1e-9;
    for (int i = 0; i < 4; ++i) {
      if (bands[i] <= 0.0) continue;
      double adjust = 0.0;
      if (held == sides[i]) adjust = -kHeldSlack;
      else if (held == SplitDropSide::Center) adjust = kHeldSlack;
      const double reach = (depths[i] + adjust) / bands[i];
      if (reach <= 1.0 && reach < best_reach) {
        best_reach = reach;
        best = sides[i];
      }
    }
    if (best != SplitDropSide::None) return best;
    return allow_center ? SplitDropSide::Center : SplitDropSide::None;
  }

  // Computes drop preview rectangle in AppKit coordinates (y=0 at bottom) for a pane rect.
  static SplitRect preview_rect_appkit(const SplitRect& pane, SplitDropSide side,
                                       double inset = kPreviewInset) {
    const double w = pane.w, h = pane.h;
    switch (side) {
      case SplitDropSide::Center:
        return {pane.x + inset, pane.y + inset, std::max(0.0, w - 2.0 * inset), std::max(0.0, h - 2.0 * inset)};
      case SplitDropSide::Left:
        return {pane.x + inset, pane.y + inset, std::max(0.0, w * 0.5 - inset * 1.5), std::max(0.0, h - 2.0 * inset)};
      case SplitDropSide::Right: {
        const double pw = std::max(0.0, w * 0.5 - inset * 1.5);
        return {pane.x + w - inset - pw, pane.y + inset, pw, std::max(0.0, h - 2.0 * inset)};
      }
      case SplitDropSide::Top: {
        const double ph = std::max(0.0, h * 0.5 - inset * 1.5);
        return {pane.x + inset, pane.y + h - inset - ph, std::max(0.0, w - 2.0 * inset), ph};
      }
      case SplitDropSide::Bottom:
        return {pane.x + inset, pane.y + inset, std::max(0.0, w - 2.0 * inset), std::max(0.0, h * 0.5 - inset * 1.5)};
      case SplitDropSide::None:
      default:
        return {0, 0, 0, 0};
    }
  }

  bool update(std::uint64_t source, std::uint64_t target, int zone, int side,
              double x, double y, double now) {
    if (!source || !target || !side) { reset(); return false; }
    if (source != source_ || target != target_ || zone != zone_ || side != side_ || now < last_) {
      reset(); source_ = source; target_ = target; zone_ = zone; side_ = side; entered_ = now;
    }
    last_ = now;
    trail_.push_back({x, y, now});
    while (!trail_.empty() && now - trail_.front().at > 0.5) trail_.pop_front();
    if (armed_) return true;
    if (now - entered_ + 1e-9 < still) return false;
    for (const auto& sample : trail_)
      if (now - sample.at <= still + 1e-9 && std::hypot(sample.x - x, sample.y - y) >= settle) return false;
    armed_ = true;
    return true;
  }

  void reset() {
    source_ = target_ = 0; zone_ = side_ = 0; armed_ = false; entered_ = last_ = 0; trail_.clear();
  }

 private:
  struct Sample { double x, y, at; };
  std::deque<Sample> trail_;
  std::uint64_t source_ = 0, target_ = 0;
  int zone_ = 0, side_ = 0;
  double entered_ = 0, last_ = 0;
  bool armed_ = false;
};

} // namespace slate
