// File purpose: Verifies SlateTidyPlanner local grouping rules, offer gating, color assignment,
// and SlateSpace rich icon (Emoji / SF Symbol / Custom PNG / Minimal Dot) serialization.

#import <Cocoa/Cocoa.h>
#import "platform/macos/tidy_tabs.h"
#import "platform/macos/spaces_manager.h"
#include <cstdio>

static int gFailures = 0;

static void Check(bool cond, const char* msg) {
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", msg);
        ++gFailures;
    }
}

int main() {
    @autoreleasepool {
        // 1. Offer gating: requires >= minimumLooseTabs and hides once all tabs were tidied,
        // re-offering immediately when a new loose tab arrives.
        Check(![SlateTidyPlanner shouldOfferTidyForLooseTabIds:@[@1, @2] previouslyTidied:nil],
              "Two tabs should not offer Tidy");
        Check([SlateTidyPlanner shouldOfferTidyForLooseTabIds:@[@1, @2, @3] previouslyTidied:nil],
              "Three loose tabs should offer Tidy");
        NSSet<NSNumber*>* seen = [NSSet setWithArray:@[@1, @2, @3]];
        Check(![SlateTidyPlanner shouldOfferTidyForLooseTabIds:@[@1, @2, @3] previouslyTidied:seen],
              "Already-tidied tab set should not re-offer Tidy");
        Check([SlateTidyPlanner shouldOfferTidyForLooseTabIds:@[@1, @2, @3, @4] previouslyTidied:seen],
              "Adding a new loose tab should re-offer Tidy");

        // 2. Cross-site shared topic clustering + same-brand grouping + singleton preservation.
        NSArray<SlateTidyTabInput*>* mixedTabs = @[
            [SlateTidyTabInput tabWithId:10 title:@"toaster reviews wirecutter" url:@"https://www.nytimes.com/wirecutter/reviews/best-toaster/"],
            [SlateTidyTabInput tabWithId:11 title:@"What to look for when buying a toaster" url:@"https://www.seriouseats.com/best-toasters"],
            [SlateTidyTabInput tabWithId:12 title:@"Pull Requests - Slate" url:@"https://github.com/abdializ/Slate/pulls"],
            [SlateTidyTabInput tabWithId:13 title:@"Issues - Slate" url:@"https://github.com/abdializ/Slate/issues"],
            [SlateTidyTabInput tabWithId:14 title:@"June 25 | Weekly View" url:@"https://calendar.google.com/calendar/u/0/r"]
        ];
        SlateTidyPlan* plan = [SlateTidyPlanner planForTabs:mixedTabs existingGroups:@[]];
        Check(![plan isEmpty], "Mixed tabs should produce a non-empty plan");
        Check(plan.proposedGroups.count == 2, "Expected Toaster + GitHub groups");
        if (plan.proposedGroups.count == 2) {
            Check([plan.proposedGroups[0].name isEqualToString:@"Toaster"], "Cross-site topic should be named Toaster");
            Check(plan.proposedGroups[0].tabIds.count == 2, "Toaster group should contain 2 tabs");
            Check([plan.proposedGroups[1].name isEqualToString:@"GitHub"], "Same-site tabs should be named GitHub");
            Check(plan.proposedGroups[1].tabIds.count == 2, "GitHub group should contain 2 tabs");
            Check(![plan.proposedGroups[0].colorId isEqualToString:plan.proposedGroups[1].colorId],
                  "Adjacent new groups should receive distinct Slate colors");
        }
        Check(plan.remainingLooseTabIds.count == 1 && plan.remainingLooseTabIds[0].unsignedLongLongValue == 14,
              "Singleton Calendar tab should stay cleanly ungrouped");

        // 3. Joining existing groups + broad semantic categories across distinct domains.
        NSArray<SlateTidyExistingGroup*>* existing = @[
            [SlateTidyExistingGroup groupWithId:@"g-ai" name:@"AI" colorId:@"blue"]
        ];
        NSArray<SlateTidyTabInput*>* catTabs = @[
            [SlateTidyTabInput tabWithId:20 title:@"ChatGPT" url:@"https://chatgpt.com/"],
            [SlateTidyTabInput tabWithId:21 title:@"Claude" url:@"https://claude.ai/new"],
            [SlateTidyTabInput tabWithId:22 title:@"Figma Design File" url:@"https://www.figma.com/file/abc"],
            [SlateTidyTabInput tabWithId:23 title:@"Product Roadmap" url:@"https://www.notion.so/roadmap"]
        ];
        SlateTidyPlan* catPlan = [SlateTidyPlanner planForTabs:catTabs existingGroups:existing];
        NSArray<NSNumber*>* joinedAi = catPlan.joins[@"g-ai"];
        Check(joinedAi.count == 2, "ChatGPT and Claude should join existing AI group");
        Check(catPlan.proposedGroups.count == 1 && [catPlan.proposedGroups[0].name isEqualToString:@"Workspace"],
              "Figma + Notion should cluster into Workspace");
        Check(![catPlan.proposedGroups[0].colorId isEqualToString:@"blue"],
              "New group color should avoid existing group color blue");

        // 4. SlateSpace rich icon serialization & mutual exclusivity.
        SlateSpace* sp = [[SlateSpace alloc] init];
        sp.name = @"Studio";
        sp.icon = @"paintpalette";
        Check([sp iconKind] == SlateSpaceIconKindSymbol, "Default icon kind should be Symbol");

        sp.iconEmoji = @"🎨";
        Check([sp iconKind] == SlateSpaceIconKindEmoji, "Emoji should take precedence over fallback symbol");
        NSDictionary* serializedEmoji = [sp dictionaryRepresentation];
        SlateSpace* roundTripEmoji = [SlateSpace fromDictionary:serializedEmoji];
        Check([roundTripEmoji iconKind] == SlateSpaceIconKindEmoji && [roundTripEmoji.iconEmoji isEqualToString:@"🎨"],
              "Emoji icon should persist cleanly through dictionary round-trip");

        // Custom PNG normalization & persistence.
        NSImage* synthetic = [NSImage imageWithSize:NSMakeSize(32, 32) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [NSColor.systemBlueColor setFill];
            [[NSBezierPath bezierPathWithOvalInRect:r] fill];
            return YES;
        }];
        NSData* png = [SlateSpacesManager normalizedIconPNGFromImage:synthetic];
        Check(png.length > 0 && [SlateSpacesManager isValidStoredIconPNG:png],
              "Normalized custom icon PNG should validate cleanly");
        sp.iconImageData = png;
        Check([sp iconKind] == SlateSpaceIconKindImage, "Image data should select Image icon kind");
        NSDictionary* serializedImg = [sp dictionaryRepresentation];
        SlateSpace* roundTripImg = [SlateSpace fromDictionary:serializedImg];
        Check([roundTripImg iconKind] == SlateSpaceIconKindImage && [SlateSpacesManager iconImageFromData:roundTripImg.iconImageData points:16.0] != nil,
              "Custom PNG icon should round-trip and decode cleanly");

        // Cleared minimal dot icon.
        sp.iconImageData = nil;
        sp.iconEmoji = nil;
        sp.iconCleared = YES;
        Check([sp iconKind] == SlateSpaceIconKindNone, "Cleared icon should report SlateSpaceIconKindNone");
        SlateSpace* roundTripDot = [SlateSpace fromDictionary:[sp dictionaryRepresentation]];
        Check([roundTripDot iconKind] == SlateSpaceIconKindNone, "Cleared minimal dot icon should persist");
    }

    if (gFailures > 0) {
        fprintf(stderr, "tidy_tabs_tests: %d failure(s)\n", gFailures);
        return 1;
    }
    printf("tidy_tabs_tests: all checks passed\n");
    return 0;
}
