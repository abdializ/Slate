// File purpose: Checks split membership, parked pairs, pane selection/replacement, swapping, and
// divider bounds. Tests document the behavior they assert; they do not change production browser
// behavior.

#include "platform/macos/split_workspace.h"
#include <cassert>
#include <cmath>

// Slate note: Run the synthetic scenarios below; failed assertions/checks terminate the executable so
// CTest can report a failure.
int main() {
 slate::WorkspaceLayout workspace;
 assert(!workspace.split());
 workspace.open(10,20,slate::SplitSide::Right);
 assert(workspace.split() && workspace.left==10 && workspace.right==20);
 assert(workspace.active_tab()==20);
 assert(workspace.visible_for(10) && workspace.visible_for(20));
 assert(!workspace.visible_for(30));

 // Focusing an already visible pane must not replace the other pane.
 workspace.select(10);
 assert(workspace.left==10 && workspace.right==20 && workspace.active_tab()==10);
 // Slate note: Selecting an unrelated single tab hides the pair but must not replace its membership or
 // selected side.
 workspace.select(30);
 assert(workspace.left==10 && workspace.right==20 && workspace.active_tab()==10);
 assert(!workspace.visible_for(30));
 workspace.select(20);
 assert(workspace.active_tab()==20 && workspace.visible_for(20));
 workspace.select(30);
 assert(workspace.left==10 && workspace.right==20 && workspace.active_tab()==20);

 workspace.ratio=0.65;
 workspace.swap();
 assert(workspace.left==20 && workspace.right==10);
 assert(workspace.active_tab()==20 && std::abs(workspace.ratio-0.35)<0.001);
 assert(workspace.remove(30)==0 && workspace.split());
 assert(workspace.remove(10)==20 && !workspace.split());

 workspace.open(1,2,slate::SplitSide::Left);
 assert(workspace.left==2 && workspace.right==1 && workspace.active_tab()==2);
 workspace.ratio=0.1;
 assert(workspace.clamped_ratio(1200)>=0.29);
 workspace.ratio=0.9;
 assert(workspace.clamped_ratio(1200)<=0.71);
 assert(workspace.clamped_ratio(500)>0.30 && workspace.clamped_ratio(500)<0.70);

 // Opening a second pair preserves the first, including its divider and side.
 workspace.ratio=0.62;
 workspace.open(3,4,slate::SplitSide::Right);
 assert(workspace.pairs().size()==2);
 assert(workspace.visible_for(4) && !workspace.visible_for(2));
 assert(workspace.same_pair(1,2) && workspace.same_pair(3,4));
 workspace.ratio=0.38;
 workspace.select(1);
 assert(workspace.visible_for(1) && workspace.left==2 && workspace.right==1);
 assert(std::abs(workspace.ratio-0.62)<0.001);
 workspace.select(5);
 assert(!workspace.visible_for(5) && workspace.pairs().size()==2);
 workspace.select(3);
 assert(workspace.visible_for(3) && workspace.active_tab()==3);
 assert(std::abs(workspace.ratio-0.38)<0.001);

 // Removing one pair cannot destroy the other; no tab may join two pairs.
 assert(workspace.remove(2)==1 && workspace.pairs().size()==1);
 assert(!workspace.member(1) && workspace.same_pair(3,4));
 workspace.open(1,6,slate::SplitSide::Right);
 assert(workspace.pairs().size()==2);
 workspace.replace(4,slate::SplitSide::Right);
 assert(workspace.pairs().size()==1 && workspace.same_pair(1,4));
 assert(!workspace.member(3) && !workspace.member(6));
 workspace.clear_all();
 assert(!workspace.split() && workspace.pairs().empty());

 // Starting another split while the first is visible must create a new pair,
 // not replace a side of the existing pair.
 slate::WorkspaceLayout multiple;
 multiple.open(1,2,slate::SplitSide::Right);
 assert(multiple.open_action(4,3)==slate::SplitOpenAction::PairWithBase);
 multiple.open(3,4,slate::SplitSide::Right);
 assert(multiple.pairs().size()==2 && multiple.same_pair(1,2) && multiple.same_pair(3,4));
 assert(multiple.open_action(5,4)==slate::SplitOpenAction::UnavailableTarget);
 assert(multiple.open_action(5,0)==slate::SplitOpenAction::UnavailableTarget);
 assert(multiple.open_action(5,5)==slate::SplitOpenAction::UnavailableTarget);
 assert(multiple.open_action(5,6)==slate::SplitOpenAction::PairWithBase);
 multiple.open(6,5,slate::SplitSide::Right);
 assert(multiple.pairs().size()==3 && multiple.same_pair(1,2) &&
        multiple.same_pair(3,4) && multiple.same_pair(6,5));
 assert(!multiple.open(2,7,slate::SplitSide::Right));
 assert(!multiple.open(7,4,slate::SplitSide::Right));
 assert(multiple.pairs().size()==3 && multiple.same_pair(1,2) &&
        multiple.same_pair(3,4) && multiple.same_pair(6,5));
 assert(multiple.open_action(2,5)==slate::SplitOpenAction::ShowExisting);
 multiple.select(2);
 assert(multiple.visible_for(2) && multiple.pairs().size()==3);

 // Filling an intentionally empty pane changes only that pair.
 slate::WorkspaceLayout placeholders;
 assert(placeholders.open(10,11,slate::SplitSide::Right));
 assert(placeholders.open(20,21,slate::SplitSide::Right));
 placeholders.replace(22,slate::SplitSide::Right);
 assert(placeholders.same_pair(20,22) && placeholders.same_pair(10,11));
 assert(!placeholders.member(21) && placeholders.pairs().size()==2);

 // Multi-pane splits (3-4 panes).
 slate::WorkspaceLayout quad;
 assert(quad.open(100,101,slate::SplitSide::Right));
 assert(quad.pane_count()==2 && !quad.is_full());
 assert(quad.add_pane(102, 101, false));
 assert(quad.pane_count()==3 && !quad.is_full());
 assert(quad.active_tabs().size()==3 && quad.active_tabs()[0]==100 && quad.active_tabs()[1]==101 && quad.active_tabs()[2]==102);
 assert(quad.add_pane(103, 100, true));
 assert(quad.pane_count()==4 && quad.is_full());
 assert(quad.active_tabs()[0]==103 && quad.active_tabs()[1]==100 && quad.active_tabs()[2]==101 && quad.active_tabs()[3]==102);
 assert(!quad.add_pane(104)); // Max 4 panes
 assert(quad.collapsed_for_width(900));  // 4 * 250 = 1000
 assert(!quad.collapsed_for_width(1100));
 quad.set_sizes({0.02, 0.5, 0.3, 0.18});
 auto clamped = quad.active_sizes();
 assert(clamped.size()==4 && clamped[0]>=0.099);
 quad.even();
 for (double s : quad.active_sizes()) assert(std::abs(s - 0.25) < 0.001);
 // Removing a pane from a 4-pane split keeps the remaining 3 panes split.
 assert(quad.remove(101) == 102);
 assert(quad.split() && quad.pane_count()==3 && !quad.contains(101));
 assert(quad.remove(103) == 100);
 assert(quad.split() && quad.pane_count()==2);
 assert(quad.remove(100) == 102);
 assert(!quad.split());

 // 2D split engine: vertical splits, 3-pane L-shape hybrid splits, pixel geometry,
 // 4-way moves/swaps, divider clamping to 220px, flip, orientation toggle, and focus cycling.
 slate::WorkspaceLayout grid;
 assert(grid.open_oriented(200, 201, slate::SplitDropSide::Bottom));
 assert(grid.active_orientation == slate::SplitOrientation::Vertical);
 assert(grid.pane_count() == 2 && !grid.is_ui_full());
 {
  std::vector<slate::SplitPaneBox> boxes;
  std::vector<slate::SplitDividerBox> divs;
  grid.foreground_pair().compute_geometry(1000.0, 800.0, 9.0, boxes, divs);
  assert(boxes.size() == 2 && divs.size() == 1);
  assert(!divs[0].vertical_line); // Horizontal divider line separates top & bottom panes.
  assert(boxes[0].tab == 200 && boxes[1].tab == 201);
  assert(boxes[0].rect.y < boxes[1].rect.y);
  assert(std::abs((boxes[0].rect.h + boxes[1].rect.h + 9.0) - 800.0) < 1.5);
 }

 // Add a 3rd pane perpendicular (Right of bottom pane 201) -> 3-pane L-shape!
 assert(grid.add_pane_2d(202, 201, slate::SplitDropSide::Right));
 assert(grid.pane_count() == 3 && grid.is_ui_full());
 {
  std::vector<slate::SplitPaneBox> boxes;
  std::vector<slate::SplitDividerBox> divs;
  grid.foreground_pair().compute_geometry(1000.0, 800.0, 9.0, boxes, divs);
  assert(boxes.size() == 3 && divs.size() == 2);
  assert(!divs[0].vertical_line && divs[0].stack_slot == -1);
  assert(divs[1].vertical_line && divs[1].stack_slot == 1);
  // Top pane spans full width; bottom two panes split width side-by-side.
  assert(std::abs(boxes[0].rect.w - 1000.0) < 1.0);
  assert(boxes[1].tab == 201 && boxes[2].tab == 202);
  assert(boxes[1].rect.x < boxes[2].rect.x);
  assert(std::abs(boxes[1].rect.y - boxes[2].rect.y) < 1.0);
 }

 // 4-way spatial neighbor lookup & Center swap
 assert(grid.neighbor_for(201, slate::SplitDropSide::Right) == 202);
 assert(grid.neighbor_for(202, slate::SplitDropSide::Left) == 201);
 assert(grid.neighbor_for(201, slate::SplitDropSide::Top) == 200);
 assert(grid.move_pane_to(201, 202, slate::SplitDropSide::Center));
 assert(grid.neighbor_for(202, slate::SplitDropSide::Right) == 201);

 // Move 201 via directional arrow back left (swaps with 202)
 assert(grid.move_pane_direction(201, slate::SplitDropSide::Left));
 assert(grid.neighbor_for(201, slate::SplitDropSide::Right) == 202);

 // Divider drag respects 220px minimum pane size and double-click evens back to 50/50.
 grid.resize_divider(0, 1, -400.0, 1000.0, 800.0, 9.0);
 {
  std::vector<slate::SplitPaneBox> boxes;
  std::vector<slate::SplitDividerBox> divs;
  grid.foreground_pair().compute_geometry(1000.0, 800.0, 9.0, boxes, divs);
  assert(boxes[1].rect.w >= 219.0);
 }
 grid.even_divider(0, 1);
 {
  std::vector<slate::SplitPaneBox> boxes;
  std::vector<slate::SplitDividerBox> divs;
  grid.foreground_pair().compute_geometry(1000.0, 800.0, 9.0, boxes, divs);
  assert(std::abs(boxes[1].rect.w - boxes[2].rect.w) <= 1.0);
 }

 // Focus cycling wraps around all 3 panes; toggle orientation flips H<->V; flip reverses slots.
 grid.select(200);
 assert(grid.cycle_focus(+1) == 201);
 assert(grid.cycle_focus(+1) == 202);
 assert(grid.cycle_focus(+1) == 200);
 assert(grid.cycle_focus(-1) == 202);
 grid.toggle_orientation();
 assert(grid.active_orientation == slate::SplitOrientation::Horizontal);
 grid.flip();
 assert(grid.foreground_pair().slots.back().tab == 200);

 // Restoring 2D splits (vertical + 3-pane L-shape + parked pair) with remapped tab IDs
 // preserves orientation, slot ratios, perpendicular stack ratios, and selection across Spaces.
 {
  slate::WorkspaceLayout spaceA;
  assert(spaceA.open_oriented(10, 11, slate::SplitDropSide::Right));
  spaceA.set_sizes({0.35, 0.65});
  assert(spaceA.open_oriented(12, 13, slate::SplitDropSide::Bottom));
  assert(spaceA.add_pane_2d(14, 13, slate::SplitDropSide::Right));
  spaceA.resize_divider(0, 1, 60.0, 1000.0, 800.0, 9.0);
  spaceA.select(14);
  const auto savedPairs = spaceA.pairs();
  assert(savedPairs.size() == 2);

  // Simulate Space switch out and back where restored tabs receive fresh IDs (+1000).
  slate::WorkspaceLayout restoredA;
  for (const auto& orig : savedPairs) {
   slate::SplitPair remapped;
   remapped.orientation = orig.orientation;
   remapped.focused = orig.focused + 1000;
   for (const auto& slot : orig.slots) {
    slate::SplitSlot ns;
    ns.size = slot.size;
    if (slot.is_stack()) {
     ns.stack = {slot.stack[0] + 1000, slot.stack[1] + 1000};
     ns.stack_sizes = slot.stack_sizes;
    } else {
     ns.tab = slot.tab + 1000;
    }
    remapped.slots.push_back(ns);
   }
   assert(restoredA.restore_pair(remapped));
  }
  restoredA.select(1014);
  assert(restoredA.visible_for(1014));
  assert(restoredA.active_orientation == slate::SplitOrientation::Vertical);
  assert(restoredA.pane_count() == 3);
  assert(restoredA.has_stack());
  assert(restoredA.active_tab() == 1014);
  assert(restoredA.neighbor_for(1013, slate::SplitDropSide::Right) == 1014);
  assert(restoredA.neighbor_for(1013, slate::SplitDropSide::Top) == 1012);
  // Parked split from Space A is also preserved with its exact ratio.
  assert(restoredA.member(1010) && restoredA.member(1011));
  restoredA.select(1010);
  assert(restoredA.visible_for(1010) && restoredA.visible_for(1011));
  assert(std::abs(restoredA.ratio - 0.35) < 1e-6);
 }
}
