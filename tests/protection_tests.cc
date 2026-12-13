// File purpose: Checks stale/unknown observations, media/editing blockers, and protection state
// after navigation or restore. Tests document the behavior they assert; they do not change
// production browser behavior.

#include "core/tab_model.h"
#include <cstdlib>
#include <iostream>
using namespace slate;
void check(bool value) { if(!value) std::abort(); }
// Slate note: Run the synthetic scenarios below; failed assertions/checks terminate the executable so
// CTest can report a failure.
int main() {
 const auto now=std::chrono::steady_clock::now();
 Tab tab{1,"https://example.com","Example",Lifecycle::Warm};
 ResourceController controller;
 auto target=[&](MemorySample sample) {
  auto changes=controller.evaluate({tab},sample,now);
  return changes.empty() ? tab.state : changes.front().target;
 };
 check(target({Pressure::Critical,0,true})==Lifecycle::Protected);
 ProtectionSignals clean;
 clean.document_generation=1; clean.observed=true; clean.loading=false;
 clean.uncertain=false; clean.observed_at=now;
 tab.protection=clean;
 check(target({Pressure::Critical,0,true})==Lifecycle::Discarded);
 // Slate note: Unknown system pressure is a protection condition, not permission to destroy a page.
 check(target({})==Lifecycle::Protected); // Unknown system pressure cannot discard.
 for(bool ProtectionSignals::*flag : {&ProtectionSignals::loading,&ProtectionSignals::uncertain,
  &ProtectionSignals::form_controls,&ProtectionSignals::media_elements,&ProtectionSignals::capture,
  &ProtectionSignals::media_permission_requested,&ProtectionSignals::download,&ProtectionSignals::dialog}) {
  tab.protection=clean; tab.protection.*flag=true;
  check(target({Pressure::Critical,0,true})==Lifecycle::Protected);
 }
 tab.protection=clean; tab.page_interacted=true;
 check(target({Pressure::Critical,0,true})==Lifecycle::Protected);
 tab.page_interacted=false; tab.protection.observed_at=now-std::chrono::seconds(30);
 check(target({Pressure::Critical,0,true})==Lifecycle::Protected);
 tab.protection.observed_at=now+std::chrono::seconds(1);
 check(target({Pressure::Critical,0,true})==Lifecycle::Protected);
 tab.state=Lifecycle::Discarded; tab.selected=true;
 check(controller.evaluate({tab},{Pressure::Critical,0,true},now).empty());
 TabModel model;
 auto id=model.add("https://example.com"); model.opened(id); model.observe(id,clean);
 model.note_interaction(id); check(model.find(id)->page_interacted);
 model.observe(id,clean); check(model.find(id)->page_interacted); // Poll must not clear interaction.
 clean.document_generation=2; model.observe(id,clean); check(!model.find(id)->page_interacted);
 auto stale=clean; stale.document_generation=1; stale.form_controls=true;
 model.observe(id,stale); check(!model.find(id)->protection.form_controls);
 model.begin_close(id,CloseReason::Discard); model.closed(id);
 check(!model.find(id)->protection.observed && model.find(id)->protection.document_generation==0);
 model.opened(id); clean.document_generation=1; model.observe(id,clean);
 check(model.find(id)->protection.observed); // New renderer starts its own generation counter.
 model.protect(id,true);
 TabModel restored(model.tabs());
 check(restored.find(id)->protected_content && !restored.find(id)->protection.observed);

 // Verify cancellable discard transition: beginning a discard can be cancelled if the user
 // returns to the tab before close completes, keeping the tab live and selectable.
 TabModel cancellable;
 const auto c1 = cancellable.add("https://active.example"); cancellable.opened(c1);
 const auto c2 = cancellable.add("https://idle.example"); cancellable.opened(c2);
 cancellable.select(c1);
 ProtectionSignals verifiedClean;
 verifiedClean.document_generation = 1;
 verifiedClean.observed = true;
 verifiedClean.loading = false;
 verifiedClean.uncertain = false;
 verifiedClean.observed_at = std::chrono::steady_clock::now();
 cancellable.observe(c2, verifiedClean);
 check(!cancellable.find(c2)->is_protected(std::chrono::steady_clock::now()));
 check(cancellable.begin_close(c2, CloseReason::Discard));
 check(cancellable.closing(c2) && cancellable.close_reason(c2) == CloseReason::Discard);
 // User activates c2 before renderer finishes closing -> cancel discard & keep live.
 cancellable.cancel_close(c2);
 check(!cancellable.closing(c2) && cancellable.live(c2) && cancellable.select(c2));

 // Verify verified-clean idle tab discards cleanly while preserving metadata (URL, title, zoom, group).
 const auto gid = cancellable.add_group("Work");
 check(cancellable.set_tab_group(c2, gid));
 check(cancellable.set_zoom(c2, 125));
 cancellable.update(c2, {}, "Idle Article");
 cancellable.select(c1);
 check(cancellable.begin_close(c2, CloseReason::Discard));
 cancellable.closed(c2);
 check(!cancellable.live(c2));
 check(cancellable.find(c2) != nullptr);
 check(cancellable.find(c2)->state == Lifecycle::Discarded);
 check(cancellable.find(c2)->url == "https://idle.example");
 check(cancellable.find(c2)->title == "Idle Article");
 check(cancellable.find(c2)->zoom_percent == 125);
 check(cancellable.find(c2)->group_id == gid);

 std::cout << "Protection reasons, stale signals, navigation generations, cancellable discard, and fail-closed policy passed\n";
}
