#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface SlateInspectorPanel : NSPanel

@property (nonatomic, copy, nullable) void (^onEvaluateJS)(NSString *script, void (^completion)(id _Nullable result, NSError * _Nullable error));
@property (nonatomic, copy, nullable) void (^onOpenNativeWebKitInspector)(void);
@property (nonatomic, copy, nullable) void (^onClose)(void);

+ (instancetype)sharedPanel;
- (void)showAttachedToWindow:(NSWindow *)parentWindow
                surfaceColor:(NSColor *)surfaceColor
                 accentColor:(NSColor *)accentColor
                        dark:(BOOL)dark;
- (void)updateThemeWithSurfaceColor:(NSColor *)surfaceColor
                        accentColor:(NSColor *)accentColor
                               dark:(BOOL)dark;
- (void)refreshActiveTab;
- (void)dismissPanel;

@end

NS_ASSUME_NONNULL_END
