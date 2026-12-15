#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// Native macOS Speech.framework + AVAudioEngine voice search controller.
// Allocates zero audio/speech resources when idle and tears down immediately on stop/cancel.
@interface SlateVoiceSearch : NSObject

@property(nonatomic, readonly) BOOL active;
@property(nonatomic, readonly, copy, nullable) NSString* latestTranscript;

@property(nonatomic, copy, nullable) void (^onStateChanged)(BOOL listening, NSString* _Nullable statusHint);
@property(nonatomic, copy, nullable) void (^onAudioLevel)(CGFloat level);
@property(nonatomic, copy, nullable) void (^onPartialTranscript)(NSString* transcript);
@property(nonatomic, copy, nullable) void (^onFinalTranscript)(NSString* transcript, BOOL sendToAI);
@property(nonatomic, copy, nullable) void (^onError)(NSString* message, BOOL suggestSettings, NSString* _Nullable settingsURL);

- (void)startWithPreferOnDevice:(BOOL)preferOnDevice
                contextualHints:(nullable NSArray<NSString*>*)hints;
- (void)finishAndSubmit;
- (void)cancel;

// Cleans spoken punctuation/URLs ("reddit dot com") and detects "Hey Slate / Ask Slate" AI routing.
+ (NSString*)normalizeSpokenTranscript:(NSString*)raw sendToAI:(nullable BOOL*)outSendToAI;

@end

NS_ASSUME_NONNULL_END
