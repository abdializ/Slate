#include "platform/macos/split_drag_intent.h"
#include <cassert>
int main() {
 using Intent=slate::SplitDragIntent;
 assert(Intent::edge_band(400)==120);
 assert(Intent::edge_band(1000)==240);
 assert(Intent::edge_side(1000,240)==1);
 assert(Intent::edge_side(1000,241)==0);
 assert(Intent::edge_side(1000,259,1)==1); // Shown side retains 20 points of slack.
 assert(Intent::edge_side(1000,261,1)==0);
 assert(Intent::edge_side(1000,741,2)==2);
 assert(Intent::edge_side(1000,500)==0);
 assert(Intent::edge_side(1000,-1,1)==0);
 Intent intent;
 const auto move=[&](int side,double x,double y,double t) { return intent.update(2,1,1,side,x,y,t); };
 assert(!move(1,100,100,0));
 assert(!move(1,110,100,0.04));
 assert(!move(1,120,100,0.08));
 assert(!move(1,125,100,0.10)); // Crossing an edge band is not a split.
 assert(move(1,125,100,0.20)); // Stationary recheck reveals the preview.
 assert(move(1,160,110,0.21)); // Once shown, movement inside that band is fine.
 assert(!move(2,900,100,0.22)); // The opposite side must settle independently.
 assert(!move(2,902,102,0.26));
 assert(move(2,902,102,0.32)); // Small hand jitter is tolerated.
 assert(!move(0,500,100,0.33)); // Leaving the band dismisses the preview.
 assert(!move(2,900,100,0.34));
 assert(!move(2,900,100,0.40));
 assert(move(2,900,100,0.44));
 intent.reset();
 assert(!move(2,900,100,10));
 assert(!intent.update(3,1,1,2,900,100,11));
 assert(!intent.update(3,4,1,2,900,100,12));
 assert(intent.update(3,4,1,2,900,100,12.10));
 assert(!intent.update(3,4,1,2,900,100,1)); // Time reset cannot inherit a preview.

 // 2D 4-side + center drop resolution with 16pt spatial hysteresis.
 using Side = slate::SplitDropSide;
 assert(Intent::edge_band_2d(1000.0) == 180.0);
 assert(Intent::edge_band_2d(400.0) == 100.0);
 assert(Intent::edge_band_2d(120.0) == 48.0);
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 40.0, 400.0, false, Side::None) == Side::Left);
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 960.0, 400.0, false, Side::None) == Side::Right);
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 500.0, 40.0, false, Side::None) == Side::Top);
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 500.0, 760.0, false, Side::None) == Side::Bottom);
 // Center returns None for external tabs, Center for own-pane swaps.
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 500.0, 400.0, false, Side::None) == Side::None);
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 500.0, 400.0, true, Side::None) == Side::Center);
 // Held Left edge retains 16pt hysteresis slack past 180px (e.g. x=192 still stays Left, x=200 releases).
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 192.0, 400.0, false, Side::Left) == Side::Left);
 assert(Intent::resolve_pane_drop(1000.0, 800.0, 200.0, 400.0, false, Side::Left) == Side::None);

 // AppKit preview card geometry (bottom-up Y): Top sits in upper half, Bottom in lower half, Center fills inset pane.
 const slate::SplitRect pane{10.0, 20.0, 1000.0, 800.0};
 const auto topRect = Intent::preview_rect_appkit(pane, Side::Top, 6.0);
 const auto botRect = Intent::preview_rect_appkit(pane, Side::Bottom, 6.0);
 const auto ctrRect = Intent::preview_rect_appkit(pane, Side::Center, 6.0);
 assert(topRect.y > botRect.y);
 assert(ctrRect.x == 16.0 && ctrRect.y == 26.0 && ctrRect.w == 988.0 && ctrRect.h == 788.0);
}
