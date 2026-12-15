#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// Native macOS Speech.framework + AVAudioEngine voice dictation controller for the homepage omnibox.
// Never auto-submits on speech pauses; continues seamlessly across thinking pauses until the user
// stops the mic or explicitly submits via Return (Google), Shift+Return (Slate AI), or a suggestion row.
@interface SlateVoiceSearch : NSObject

@property(nonatomic, readonly) BOOL active;
@property(nonatomic, readonly, copy, nullable) NSString* latestTranscript;

@property(nonatomic, copy, nullable) void (^onStateChanged)(BOOL listening, NSString* _Nullable statusHint);
@property(nonatomic, copy, nullable) void (^onAudioLevel)(CGFloat level);
@property(nonatomic, copy, nullable) void (^onTranscriptUpdated)(NSString* transcript);
@property(nonatomic, copy, nullable) void (^onDidStop)(NSString* finalTranscript);
@property(nonatomic, copy, nullable) void (^onError)(NSString* message, BOOL suggestSettings, NSString* _Nullable settingsURL);

- (void)startWithPreferOnDevice:(BOOL)preferOnDevice
                  initialPrefix:(nullable NSString*)initialPrefix
                contextualHints:(nullable NSArray<NSString*>*)hints;
- (void)stopListening;
- (void)cancel;

// Joins an existing prefix and a new speech segment cleanly with spacing.
+ (NSString*)joinPrefix:(nullable NSString*)prefix withSegment:(nullable NSString*)segment;

// Cleans spoken punctuation/URLs ("reddit dot com") and detects "Hey Slate / Ask Slate" AI prefixes.
+ (NSString*)normalizeSpokenTranscript:(NSString*)raw sendToAI:(nullable BOOL*)outSendToAI;

// Resolves natural open/navigate commands ("open x.com", "can you open youtube?", "x dot com")
// into a safe canonical http(s) URL, or returns nil for general searches/questions.
+ (nullable NSString*)directNavigationURLForCommand:(NSString*)raw;

// Extracts the target phrase after an explicit open/visit verb (e.g. "open Blackboard" -> "Blackboard")
// for optional bookmark/tab matching, or nil if the prompt is not a simple open command.
+ (nullable NSString*)extractOpenTargetPhrase:(NSString*)raw;

// Returns YES if a user prompt contains an explicit request to open/visit a website.
+ (BOOL)promptHasExplicitOpenIntent:(NSString*)raw;

@end

NS_ASSUME_NONNULL_END
