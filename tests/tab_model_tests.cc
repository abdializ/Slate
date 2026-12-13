// File purpose: Checks logical tab selection, live state, zoom, Keep loaded, and asynchronous
// close bookkeeping. Tests document the behavior they assert; they do not change production
// browser behavior.

#include "core/tab_model.h"
#include <cstdlib>
#include <iostream>
using namespace slate;
void check(bool condition) { if(!condition) std::abort(); }
// Slate note: Run the synthetic scenarios below; failed assertions/checks terminate the executable so
// CTest can report a failure.
int main() {
 TabModel model;
 for(int i=0;i<20;++i) model.add("https://example.com/"+std::to_string(i));
 check(model.tabs().size()==20 && model.selected()==20);
 check(model.set_zoom(1,125) && model.set_zoom(2,90));
 check(model.find(1)->zoom_percent==125 && model.find(2)->zoom_percent==90 && model.find(3)->zoom_percent==100);
 check(!model.set_zoom(999,125));
 model.set_zoom(3,999); check(model.find(3)->zoom_percent==500);
 model.set_zoom(3,-1); check(model.find(3)->zoom_percent==25);
 model.set_zoom(3,100);
 model.select(1); model.opened(1);
 model.select(2); model.opened(2);
 model.select(3); model.opened(3);
 ProtectionSignals clean; clean.observed=true; clean.loading=false; clean.uncertain=false;
 clean.observed_at=std::chrono::steady_clock::now();
 model.observe(1,clean); model.observe(2,clean); model.observe(3,clean);
 check(model.find(1)->state==Lifecycle::Warm && model.find(3)->state==Lifecycle::Active);
 model.protect(1,true);
 check(model.find(1)->state==Lifecycle::Protected);
 model.pin(1,true);
 check(model.find(1)->pinned);
 check(!model.begin_close(1,CloseReason::Discard));
 check(model.begin_close(2,CloseReason::Discard));
 check(model.live(2) && model.find(2)->state!=Lifecycle::Discarded);
 check(!model.select(2) && !model.begin_close(2,CloseReason::Remove));
 model.cancel_close(2); check(model.select(2) && model.live(2));
 check(model.begin_close(2,CloseReason::Discard)); model.closed(2);
 // Slate note: Discard completion removes the live page while retaining all logical tab records.
 check(model.tabs().size()==20 && !model.live(2) && model.find(2)->state==Lifecycle::Discarded);
 check(model.select(2)); model.opened(2); check(model.live(2));
 TabModel restored(model.tabs());
 check(restored.tabs().size()==20 && restored.selected()==2);
 for(const auto& tab:restored.tabs()) check(!restored.live(tab.id) && tab.state==Lifecycle::Discarded);
 restored.opened(restored.selected());
 check(restored.live(2) && !restored.live(1) && restored.find(1)->protected_content && restored.find(1)->pinned);
 restored.begin_close(2,CloseReason::Remove); restored.closed(2);
 check(!restored.find(2) && restored.selected()==3 && restored.tabs().size()==19);
 const auto id=restored.add("about:blank"); check(id==21);
 // Remove unloaded records and keep selection valid.
 restored.begin_close(id,CloseReason::Remove); restored.closed(id);
 check(restored.selected()!=id && restored.find(restored.selected()));
 const auto grouped=restored.add("https://grouped.example");
 const auto gid=restored.add_group("Research");
 check(restored.set_tab_group(grouped,gid) && restored.find(grouped)->group_id==gid);
 check(restored.set_group_color(gid,"blue") && restored.find_group(gid)->color=="blue");
 const auto grouped2=restored.add("https://grouped2.example");
 check(restored.set_tab_group(grouped2,gid));
 check(restored.place_group_contiguous(gid));
 check(restored.move_group_before(gid, restored.tabs().front().id));
 check(restored.tabs()[0].id==grouped && restored.tabs()[1].id==grouped2);
 // Leaving/closing all tabs in a group auto-prunes the empty group.
 TabModel groupPrune;
 const auto g1=groupPrune.add("https://a.example");
 const auto g2=groupPrune.add("https://b.example");
 const auto pgid=groupPrune.add_group("Temp");
 check(groupPrune.set_tab_group(g1,pgid));
 check(groupPrune.find_group(pgid)!=nullptr);
 check(groupPrune.set_tab_group(g1,""));
 check(groupPrune.find_group(pgid)==nullptr);
 const auto pgid2=groupPrune.add_group("Temp2");
 check(groupPrune.set_tab_group(g2,pgid2));
 groupPrune.begin_close(g2,CloseReason::Remove);
 groupPrune.closed(g2);
 check(groupPrune.find_group(pgid2)==nullptr);
 TabModel concurrent;
 const auto a=concurrent.add("about:blank"); concurrent.opened(a);
 const auto b=concurrent.add("about:blank"); concurrent.opened(b);
 const auto c=concurrent.add("about:blank"); concurrent.opened(c);
 concurrent.begin_close(b,CloseReason::Remove);
 concurrent.begin_close(c,CloseReason::Remove);
 concurrent.closed(c);
 check(concurrent.selected()==a);
 concurrent.closed(b); check(concurrent.selected()==a);
 bool rejected=false;
 try { TabModel invalid({{1,"about:blank",""},{1,"about:blank",""}}); }
 catch(...) { rejected=true; }
 check(rejected);
 TabModel incog;
 const auto regular = incog.add("https://example.com");
 const auto stealth = incog.add("https://secret.com", true);
 check(!incog.find(regular)->incognito);
 check(incog.find(stealth)->incognito);
 check(incog.selected() == stealth);
 
 // Picture-in-Picture active tab protection
 TabModel pipModel;
 const auto p1 = pipModel.add("https://youtube.com/watch?v=123");
 const auto p2 = pipModel.add("https://example.com");
 pipModel.opened(p1);
 pipModel.opened(p2);
 pipModel.observe(p1, clean);
 pipModel.observe(p2, clean);
 check(pipModel.selected() == p2);
 check(pipModel.find(p1)->state == Lifecycle::Warm);
 pipModel.set_pip_active(p1, true);
 check(pipModel.find(p1)->pip_active);
 check(pipModel.find(p1)->state == Lifecycle::Protected);
 check(pipModel.find(p1)->is_protected(std::chrono::steady_clock::now()));
 pipModel.set_pip_active(p1, false);
 check(!pipModel.find(p1)->pip_active);
 check(pipModel.find(p1)->state == Lifecycle::Warm);

 // Opener-aware adjacent insertion, sibling chaining, background tabs, and smart close focus
 {
  TabModel adj;
  const auto ta = adj.add("https://a.example");
  const auto tb = adj.add("https://cnn.example");
  const auto tc = adj.add("https://c.example");
  adj.select(tb);

  // Open 3 links in background from CNN (tb): should chain [A, B, B1, B2, B3, C] and stay on B.
  const auto b1 = adj.add_adjacent("https://cnn.example/1", tb, false, false);
  const auto b2 = adj.add_adjacent("https://cnn.example/2", tb, false, false);
  const auto b3 = adj.add_adjacent("https://cnn.example/3", tb, false, false);
  check(adj.selected() == tb);
  check(adj.tabs().size() == 6);
  check(adj.tabs()[0].id == ta && adj.tabs()[1].id == tb &&
        adj.tabs()[2].id == b1 && adj.tabs()[3].id == b2 &&
        adj.tabs()[4].id == b3 && adj.tabs()[5].id == tc);

  // Open a foreground nested link from B1: should land right after B1 ([A, B, B1, B1a, B2, B3, C]).
  const auto b1a = adj.add_adjacent("https://cnn.example/1a", b1, false, true);
  check(adj.selected() == b1a);
  check(adj.tabs()[2].id == b1 && adj.tabs()[3].id == b1a && adj.tabs()[4].id == b2);

  // Closing B1a returns to its opener B1.
  adj.begin_close(b1a, CloseReason::Remove); adj.closed(b1a);
  check(adj.selected() == b1);

  // Closing B1 advances to next sibling B2.
  adj.begin_close(b1, CloseReason::Remove); adj.closed(b1);
  check(adj.selected() == b2);

  // Closing B3 (last sibling while selected) moves to previous sibling B2.
  adj.select(b3);
  adj.begin_close(b3, CloseReason::Remove); adj.closed(b3);
  check(adj.selected() == b2);

  // Closing last remaining sibling B2 returns focus to opener CNN (tb)!
  adj.begin_close(b2, CloseReason::Remove); adj.closed(b2);
  check(adj.selected() == tb);

  // Manual drag-reorder clears opener_id so closing uses new neighbors.
  const auto b4 = adj.add_adjacent("https://cnn.example/4", tb, false, true);
  check(adj.find(b4)->opener_id == tb);
  check(adj.move_tab_before(b4, ta));
  check(adj.find(b4)->opener_id == 0);
  adj.begin_close(b4, CloseReason::Remove); adj.closed(b4);
  check(adj.selected() == ta);

  // Pinned tab opener places children at top of unpinned tabs, chained in order.
  adj.pin(ta, true);
  const auto pa1 = adj.add_adjacent("https://a.example/1", ta, false, false);
  const auto pa2 = adj.add_adjacent("https://a.example/2", ta, false, false);
  check(!adj.find(pa1)->pinned && !adj.find(pa2)->pinned);
  check(adj.tabs()[0].id == ta && adj.tabs()[1].id == pa1 && adj.tabs()[2].id == pa2 && adj.tabs()[3].id == tb);

  // Grouped tab opener inherits group, expands collapsed group, and inserts adjacent inside group.
  const auto gid2 = adj.add_group("News");
  check(adj.set_tab_group(tb, gid2));
  check(adj.set_group_collapsed(gid2, true));
  const auto gb1 = adj.add_adjacent("https://cnn.example/g1", tb, false, true);
  check(adj.find(gb1)->group_id == gid2);
  check(!adj.find_group(gid2)->collapsed);
  // gb1 should be immediately after tb.
  size_t tbPos = 0, gb1Pos = 0;
  for(size_t i = 0; i < adj.tabs().size(); ++i) {
   if(adj.tabs()[i].id == tb) tbPos = i;
   if(adj.tabs()[i].id == gb1) gb1Pos = i;
  }
  check(gb1Pos == tbPos + 1);
 }

 std::cout << "Tab lifecycle, cancellation, 20-tab lazy restore, IDs, incognito, PiP, and opener-adjacent ordering passed\n";
}
