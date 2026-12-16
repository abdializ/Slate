// File purpose: Declares SlateTidyTabs — Slate's local, privacy-preserving tab grouping planner,
// undo snapshot model, and minimalist animated Tidy / Clear sidebar divider view.

#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SlateTidyTabInput : NSObject
@property (nonatomic, assign) uint64_t tabId;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* url;
@property (nonatomic, copy) NSString* host;
+ (instancetype)tabWithId:(uint64_t)tabId title:(NSString*)title url:(NSString*)url;
@end

@interface SlateTidyExistingGroup : NSObject
@property (nonatomic, copy) NSString* groupId;
@property (nonatomic, copy) NSString* name;
@property (nonatomic, copy) NSString* colorId;
+ (instancetype)groupWithId:(NSString*)groupId name:(NSString*)name colorId:(NSString*)colorId;
@end

@interface SlateTidyGroupProposal : NSObject
@property (nonatomic, copy) NSString* name;
@property (nonatomic, copy) NSString* colorId;
@property (nonatomic, copy) NSArray<NSNumber*>* tabIds;
@end

@interface SlateTidyPlan : NSObject
/// Existing groupId -> sorted array of tabIds joining that group.
@property (nonatomic, copy) NSDictionary<NSString*, NSArray<NSNumber*>*>* joins;
/// Newly proposed topic/site groups (each has >= 2 tabs).
@property (nonatomic, copy) NSArray<SlateTidyGroupProposal*>* proposedGroups;
/// Tab IDs that remain loose (ungrouped) because they share no topic with others.
@property (nonatomic, copy) NSArray<NSNumber*>* remainingLooseTabIds;
- (BOOL)isEmpty;
- (NSUInteger)groupedTabCount;
@end

@interface SlateTidyPlanner : NSObject
/// Minimum loose unpinned tabs before offering Tidy in the sidebar divider.
+ (NSUInteger)minimumLooseTabs;
/// Returns YES when `looseTabIds` contains enough ungrouped tabs and at least one tab
/// that wasn't already considered in `previouslyTidiedIds`.
+ (BOOL)shouldOfferTidyForLooseTabIds:(NSArray<NSNumber*>*)looseTabIds
                       previouslyTidied:(nullable NSSet<NSNumber*>*)previouslyTidiedIds;
/// Plans clean topic and site-based tab groups 100% locally in < 1ms.
+ (SlateTidyPlan*)planForTabs:(NSArray<SlateTidyTabInput*>*)tabs
               existingGroups:(NSArray<SlateTidyExistingGroup*>*)existingGroups;
@end

/// Minimalist Slate hairline divider between pinned and unpinned tabs that reveals
/// inline Tidy (with animated broom sweep + travelling sine wave) and Clear controls on hover.
@interface SlateTidyDividerBar : NSView
@property (nonatomic, strong) NSColor* inkColor;
@property (nonatomic, assign) BOOL pointerInSidebar;
@property (nonatomic, assign) BOOL offersTidy;
@property (nonatomic, assign) BOOL offersUndo;
@property (nonatomic, assign) BOOL hasClearableTabs;
@property (nonatomic, assign) BOOL hasAnyUnpinnedTabs;
@property (nonatomic, assign, readonly) BOOL tidying;
@property (nonatomic, copy, nullable) void (^onTidy)(void);
@property (nonatomic, copy, nullable) void (^onUndoTidy)(void);
@property (nonatomic, copy, nullable) void (^onClear)(void);

- (void)setTidying:(BOOL)tidying animated:(BOOL)animated;
- (void)refreshAppearance;
@end

NS_ASSUME_NONNULL_END
