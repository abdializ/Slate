// File purpose: Declares the minimalist native quick-access History popover with live search,
// recently closed tabs, date-grouped browsing history, keyboard navigation, and quick actions.

#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol SlateHistoryPanelOwner <NSObject>
- (NSArray<NSDictionary*>*)historyPanelRecords;
- (NSArray<NSDictionary*>*)historyPanelRecentlyClosed;
- (nullable NSImage*)historyPanelIconForURL:(NSString*)url;
- (void)historyPanelOpenURL:(NSString*)url inNewTab:(BOOL)inNewTab;
- (void)historyPanelReopenClosedAtIndex:(NSUInteger)index;
- (void)historyPanelDeleteURL:(NSString*)url;
- (void)historyPanelClearSinceSeconds:(double)seconds;
- (void)historyPanelShowFullHistory;
- (void)historyPanelDidChangeVisibility:(BOOL)visible;
@end

@interface SlateHistoryPanel : NSPanel <NSTableViewDataSource, NSTableViewDelegate>

+ (instancetype)sharedPanel;

@property (nonatomic, weak, nullable) id<SlateHistoryPanelOwner> owner;

- (void)toggleForAnchor:(nullable NSView*)anchor inWindow:(NSWindow*)window;
- (void)showForAnchor:(nullable NSView*)anchor inWindow:(NSWindow*)window;
- (void)hidePanel;
- (void)refreshList;

@end

NS_ASSUME_NONNULL_END
