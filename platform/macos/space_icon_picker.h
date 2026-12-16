// File purpose: Declares SlateSpaceIconPicker — a native minimalist popover for choosing
// a Space's Emoji, SF Symbol icon, custom image, or minimal dot.

#pragma once
#import <Cocoa/Cocoa.h>
#import "platform/macos/spaces_manager.h"

NS_ASSUME_NONNULL_BEGIN

@interface SlateSpaceIconPicker : NSObject

@property (nonatomic, copy, nullable) void (^onPickEmoji)(NSString* emoji);
@property (nonatomic, copy, nullable) void (^onPickSymbol)(NSString* symbolName);
@property (nonatomic, copy, nullable) void (^onPickImageData)(NSData* pngData);
@property (nonatomic, copy, nullable) void (^onClearIcon)(void);

+ (instancetype)sharedPicker;

/// Show the picker popover anchored to `anchorView`, pre-selecting the current icon state.
- (void)showRelativeToView:(NSView*)anchorView
             preferredEdge:(NSRectEdge)edge
               currentKind:(SlateSpaceIconKind)kind
             currentSymbol:(nullable NSString*)symbol
              currentEmoji:(nullable NSString*)emoji
          currentImageData:(nullable NSData*)imageData;

/// Convenience wrapper for an existing SlateSpace.
- (void)showForSpace:(SlateSpace*)space
      relativeToView:(NSView*)anchorView
       preferredEdge:(NSRectEdge)edge;

- (void)close;
- (BOOL)isShown;

@end

NS_ASSUME_NONNULL_END
