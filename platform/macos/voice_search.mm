// Native macOS Speech.framework + AVAudioEngine voice search with adaptive VAD endpointing,
// contextual web vocabulary biasing, online-to-on-device fallback, and Slate AI wake routing.
#import "platform/macos/voice_search.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#import <QuartzCore/QuartzCore.h>
#include <atomic>
#include <cmath>
#include <memory>

namespace {

struct VoiceTapState {
  std::atomic<bool> accepting{true};
  std::atomic<double> lastVoiceTime{0.0};
  std::atomic<double> lastLevelEmitTime{0.0};
  std::atomic<float> noiseFloor{0.008f};
  std::atomic<float> smoothedLevel{0.0f};
  std::atomic<int> warmupFrames{0};
};

NSArray<NSString*>* DefaultVoiceContextualStrings(void) {
  return @[
    @"Slate", @"Hey Slate", @"Ask Slate", @"Slate AI",
    @"YouTube", @"GitHub", @"Google", @"Wikipedia", @"Reddit",
    @"LinkedIn", @"Twitch", @"ChatGPT", @"Gemini", @"Figma",
    @"ESPN", @"Netflix", @"Amazon", @"Gmail", @"Instagram",
    @"Spotify", @"Hacker News", @"Stack Overflow", @"Wikipedia",
    @"Notion", @"Linear", @"Claude", @"Perplexity"
  ];
}

NSDictionary<NSString*, NSString*>* KnownVoiceSiteMap(void) {
  static NSDictionary<NSString*, NSString*>* map = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    map = @{
      @"youtube": @"youtube.com",
      @"github": @"github.com",
      @"google": @"google.com",
      @"gmail": @"mail.google.com",
      @"reddit": @"reddit.com",
      @"twitch": @"twitch.tv",
      @"netflix": @"netflix.com",
      @"espn": @"espn.com",
      @"linkedin": @"linkedin.com",
      @"instagram": @"instagram.com",
      @"twitter": @"x.com",
      @"x": @"x.com",
      @"chatgpt": @"chatgpt.com",
      @"gemini": @"gemini.google.com",
      @"figma": @"figma.com",
      @"amazon": @"amazon.com",
      @"wikipedia": @"wikipedia.org",
      @"spotify": @"open.spotify.com",
      @"notion": @"notion.so",
      @"linear": @"linear.app",
      @"claude": @"claude.ai",
      @"perplexity": @"perplexity.ai",
      @"apple": @"apple.com",
      @"cnn": @"cnn.com"
    };
  });
  return map;
}

NSUInteger WordCount(NSString* text) {
  __block NSUInteger words = 0;
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                           options:NSStringEnumerationByWords
                        usingBlock:^(NSString* _Nullable s, NSRange r, NSRange e, BOOL* stop) {
                          (void)s; (void)r; (void)e; (void)stop;
                          ++words;
                        }];
  return words;
}

BOOL StripLeadingPrefix(NSString* input, NSArray<NSString*>* prefixes, NSString* __autoreleasing* outRest) {
  NSString* lower = input.lowercaseString;
  for (NSString* prefix in prefixes) {
    if ([lower isEqualToString:prefix]) {
      if (outRest) *outRest = @"";
      return YES;
    }
    if ([lower hasPrefix:prefix]) {
      NSUInteger idx = prefix.length;
      if (idx < input.length) {
        unichar boundary = [input characterAtIndex:idx];
        // Require a word/punctuation boundary so "hey slateboard" does not trigger.
        if ([[NSCharacterSet alphanumericCharacterSet] characterIsMember:boundary]) continue;
      }
      NSString* tail = [input substringFromIndex:idx];
      NSCharacterSet* trimSet = [NSCharacterSet characterSetWithCharactersInString:@" ,.:;-\u2014\u2013\t\n\r"];
      tail = [tail stringByTrimmingCharactersInSet:trimSet];
      if (outRest) *outRest = tail;
      return YES;
    }
  }
  return NO;
}

}  // namespace

@interface SlateVoiceSearch () <SFSpeechRecognizerDelegate> {
  NSUInteger _sessionId;
  BOOL _active;
  BOOL _finalizing;
  BOOL _preferOnDevice;
  BOOL _triedOnDeviceFallback;
  NSArray<NSString*>* _contextualHints;
  SFSpeechRecognizer* _recognizer;
  SFSpeechAudioBufferRecognitionRequest* _recognitionRequest;
  SFSpeechRecognitionTask* _recognitionTask;
  AVAudioEngine* _audioEngine;
  std::shared_ptr<VoiceTapState> _tapState;
  NSTimer* _endpointTimer;
  NSTimer* _finalizeTimer;
  double _startTime;
  double _lastTranscriptTime;
  NSString* _latestTranscript;
  id _audioConfigObserver;
}
@end

@implementation SlateVoiceSearch

- (void)dealloc {
  [self cancel];
}

- (BOOL)active {
  return _active;
}

- (NSString*)latestTranscript {
  return _latestTranscript;
}

+ (NSString*)normalizeSpokenTranscript:(NSString*)raw sendToAI:(BOOL*)outSendToAI {
  if (outSendToAI) *outSendToAI = NO;
  NSString* text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  if (!text.length) return @"";

  // 1. Detect explicit Slate AI wake phrases ("Hey Slate, ...", "Ask Slate ...", "Slate AI ...").
  NSString* aiTail = nil;
  NSArray<NSString*>* aiPrefixes = @[
    @"hey slate ai", @"hey, slate ai", @"ask slate ai",
    @"hey slate", @"hey, slate", @"okay slate", @"ok slate",
    @"ask slate", @"slate ai", @"open slate ai"
  ];
  if (StripLeadingPrefix(text, aiPrefixes, &aiTail)) {
    if (outSendToAI) *outSendToAI = YES;
    return aiTail ?: @"";
  }

  // 2. Collapse spoken domains like "reddit dot com" -> "reddit.com".
  static NSRegularExpression* dotDomainRe = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    dotDomainRe = [NSRegularExpression
        regularExpressionWithPattern:@"\\b([a-zA-Z0-9-]+)\\s+dot\\s+(com|org|net|io|ai|dev|edu|gov|co|app|gg|tv)\\b"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
  });
  if (dotDomainRe) {
    text = [dotDomainRe stringByReplacingMatchesInString:text
                                                 options:0
                                                   range:NSMakeRange(0, text.length)
                                            withTemplate:@"$1.$2"];
  }

  // 3. Strip lone trailing period from dictation (preserves "?", "!", "...", and abbreviations like "U.S.").
  if (text.length > 1 && [text hasSuffix:@"."] && ![text hasSuffix:@".."]) {
    NSString* withoutDot = [text substringToIndex:text.length - 1];
    BOOL looksLikeAbbrev = (withoutDot.length >= 2 &&
                            [withoutDot characterAtIndex:withoutDot.length - 2] == '.');
    if (!looksLikeAbbrev) {
      text = [withoutDot stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
  }

  // 4. Clean "go to <site>" / "navigate to <site>" / "open <known site or domain>".
  NSString* navTail = nil;
  if (StripLeadingPrefix(text, @[@"go to", @"navigate to", @"open"], &navTail) && navTail.length) {
    NSString* lowerTail = navTail.lowercaseString;
    BOOL singleToken = ([navTail rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet].location == NSNotFound);
    NSString* mapped = KnownVoiceSiteMap()[lowerTail];
    if (mapped.length) {
      return mapped;
    }
    if (singleToken && [navTail containsString:@"."] && ![navTail hasPrefix:@"."] && ![navTail hasSuffix:@"."]) {
      return lowerTail;
    }
  }

  return text;
}

- (void)startWithPreferOnDevice:(BOOL)preferOnDevice
                contextualHints:(NSArray<NSString*>*)hints {
  if (_active) {
    [self cancel];
  }

  ++_sessionId;
  const NSUInteger mine = _sessionId;
  _active = YES;
  _finalizing = NO;
  _preferOnDevice = preferOnDevice;
  _triedOnDeviceFallback = NO;
  _contextualHints = [hints copy];
  _latestTranscript = nil;
  _startTime = CACurrentMediaTime();
  _lastTranscriptTime = 0.0;

  if (self.onStateChanged) self.onStateChanged(YES, @"Starting mic…");

  [self ensureMicrophoneAuthorizationForSession:mine];
}

- (void)ensureMicrophoneAuthorizationForSession:(NSUInteger)mine {
  AVAuthorizationStatus micStatus = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
  if (micStatus == AVAuthorizationStatusAuthorized) {
    [self ensureSpeechAuthorizationForSession:mine];
    return;
  }
  if (micStatus == AVAuthorizationStatusNotDetermined) {
    __weak SlateVoiceSearch* weakSelf = self;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
      dispatch_async(dispatch_get_main_queue(), ^{
        SlateVoiceSearch* strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine) return;
        if (!granted) {
          [strongSelf failWithMessage:@"Microphone access is required for voice search. Enable Microphone access for Slate in System Settings."
                      suggestSettings:YES
                          settingsURL:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"];
          return;
        }
        [strongSelf ensureSpeechAuthorizationForSession:mine];
      });
    }];
    return;
  }
  [self failWithMessage:@"Microphone access is currently turned off for Slate. Enable it in System Settings → Privacy & Security → Microphone."
        suggestSettings:YES
            settingsURL:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"];
}

- (void)ensureSpeechAuthorizationForSession:(NSUInteger)mine {
  SFSpeechRecognizerAuthorizationStatus speechStatus = [SFSpeechRecognizer authorizationStatus];
  if (speechStatus == SFSpeechRecognizerAuthorizationStatusAuthorized) {
    [self beginAudioCaptureForSession:mine forceOnDevice:_preferOnDevice];
    return;
  }
  if (speechStatus == SFSpeechRecognizerAuthorizationStatusNotDetermined) {
    __weak SlateVoiceSearch* weakSelf = self;
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
      dispatch_async(dispatch_get_main_queue(), ^{
        SlateVoiceSearch* strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine) return;
        if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
          [strongSelf failWithMessage:@"Speech Recognition access is required for voice search. Enable it in System Settings → Privacy & Security → Speech Recognition."
                      suggestSettings:YES
                          settingsURL:@"x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"];
          return;
        }
        [strongSelf beginAudioCaptureForSession:mine forceOnDevice:strongSelf->_preferOnDevice];
      });
    }];
    return;
  }
  [self failWithMessage:@"Speech Recognition is turned off for Slate. Enable it in System Settings → Privacy & Security → Speech Recognition."
        suggestSettings:YES
            settingsURL:@"x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"];
}

- (void)beginAudioCaptureForSession:(NSUInteger)mine forceOnDevice:(BOOL)forceOnDevice {
  if (!_active || _sessionId != mine) return;

  [self tearDownAudioAndTaskKeepingActive:YES];

  SFSpeechRecognizer* recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale currentLocale]];
  if (!recognizer || !recognizer.isAvailable) {
    recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"en-US"]];
  }
  if (!recognizer || !recognizer.isAvailable) {
    [self failWithMessage:@"Speech recognition is currently unavailable on this Mac. Check your microphone or Dictation settings."
          suggestSettings:NO
              settingsURL:nil];
    return;
  }
  recognizer.delegate = self;
  _recognizer = recognizer;

  SFSpeechAudioBufferRecognitionRequest* request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
  request.shouldReportPartialResults = YES;
  request.taskHint = SFSpeechRecognitionTaskHintSearch;
  if (@available(macOS 13.0, *)) {
    request.addsPunctuation = YES;
  }
  if (forceOnDevice && recognizer.supportsOnDeviceRecognition) {
    request.requiresOnDeviceRecognition = YES;
  } else {
    request.requiresOnDeviceRecognition = NO;
  }

  // Merge default web/Slate vocabulary with dynamic contextual hints (open tabs & bookmarks).
  NSMutableOrderedSet<NSString*>* vocab = [NSMutableOrderedSet orderedSetWithArray:DefaultVoiceContextualStrings()];
  for (NSString* hint in _contextualHints) {
    NSString* trimmed = [hint stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length >= 2 && trimmed.length <= 42) {
      [vocab addObject:trimmed];
      if (vocab.count >= 80) break;
    }
  }
  request.contextualStrings = vocab.array;
  _recognitionRequest = request;

  AVAudioEngine* engine = [[AVAudioEngine alloc] init];
  AVAudioInputNode* inputNode = nil;
  AVAudioFormat* hwFormat = nil;
  @try {
    inputNode = engine.inputNode;
    hwFormat = [inputNode outputFormatForBus:0];
  } @catch (NSException* ex) {
    (void)ex;
    [self failWithMessage:@"Could not access the microphone audio input on this Mac."
          suggestSettings:NO
              settingsURL:nil];
    return;
  }
  if (!inputNode || !hwFormat || hwFormat.sampleRate <= 0.0 || hwFormat.channelCount == 0) {
    [self failWithMessage:@"No active microphone input was detected. Check your selected audio input in System Settings."
          suggestSettings:NO
              settingsURL:nil];
    return;
  }

  auto tapState = std::make_shared<VoiceTapState>();
  _tapState = tapState;
  _audioEngine = engine;
  _startTime = CACurrentMediaTime();

  __weak SlateVoiceSearch* weakSelf = self;
  @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [inputNode installTapOnBus:0
                    bufferSize:1024
                        format:hwFormat
                         block:^(AVAudioPCMBuffer* _Nonnull buffer, AVAudioTime* _Nonnull when) {
                           (void)when;
                           if (!tapState->accepting.load(std::memory_order_acquire)) return;
                           [request appendAudioPCMBuffer:buffer];

                           const AVAudioFrameCount n = buffer.frameLength;
                           const AVAudioChannelCount chCount = buffer.format.channelCount;
                           if (n == 0 || chCount == 0) return;

                           // Measure max RMS across input channels so single-channel USB interfaces on Input 2 work too.
                           float rms = 0.0f;
                           if (buffer.floatChannelData) {
                             for (AVAudioChannelCount ch = 0; ch < chCount; ++ch) {
                               const float* samples = buffer.floatChannelData[ch];
                               if (!samples) continue;
                               double sumSq = 0.0;
                               for (AVAudioFrameCount i = 0; i < n; ++i) {
                                 const float s = samples[i];
                                 sumSq += (double)s * (double)s;
                               }
                               const float chRms = (float)std::sqrt(sumSq / (double)n);
                               if (chRms > rms) rms = chRms;
                             }
                           } else if (buffer.int16ChannelData) {
                             constexpr double inv = 1.0 / 32768.0;
                             for (AVAudioChannelCount ch = 0; ch < chCount; ++ch) {
                               const int16_t* samples = buffer.int16ChannelData[ch];
                               if (!samples) continue;
                               double sumSq = 0.0;
                               for (AVAudioFrameCount i = 0; i < n; ++i) {
                                 const double s = (double)samples[i] * inv;
                                 sumSq += s * s;
                               }
                               const float chRms = (float)std::sqrt(sumSq / (double)n);
                               if (chRms > rms) rms = chRms;
                             }
                           }

                           float floorVal = tapState->noiseFloor.load(std::memory_order_relaxed);
                           const int warm = tapState->warmupFrames.fetch_add(1, std::memory_order_relaxed);
                           if (warm < 14 || rms < floorVal * 2.1f) {
                             floorVal = floorVal * 0.92f + rms * 0.08f;
                             if (floorVal < 0.002f) floorVal = 0.002f;
                             if (floorVal > 0.032f) floorVal = 0.032f;
                             tapState->noiseFloor.store(floorVal, std::memory_order_relaxed);
                           }

                           const double now = CACurrentMediaTime();
                           const float speechThreshold = std::fmax(floorVal * 2.45f, 0.010f);
                           if (rms > speechThreshold) {
                             tapState->lastVoiceTime.store(now, std::memory_order_relaxed);
                           }

                           // Map dB range [-52 dB .. -12 dB] -> [0 .. 1] with smooth attack/decay for UI pulse.
                           const float db = 20.0f * std::log10f(std::fmax(rms, 1e-6f));
                           float rawLevel = (db + 52.0f) / 40.0f;
                           if (rawLevel < 0.0f) rawLevel = 0.0f;
                           if (rawLevel > 1.0f) rawLevel = 1.0f;
                           rawLevel = std::powf(rawLevel, 0.85f);

                           float prevLevel = tapState->smoothedLevel.load(std::memory_order_relaxed);
                           const float coeff = rawLevel > prevLevel ? 0.45f : 0.22f;
                           const float smoothed = prevLevel + (rawLevel - prevLevel) * coeff;
                           tapState->smoothedLevel.store(smoothed, std::memory_order_relaxed);

                           const double lastEmit = tapState->lastLevelEmitTime.load(std::memory_order_relaxed);
                           if (now - lastEmit >= 0.040) {
                             tapState->lastLevelEmitTime.store(now, std::memory_order_relaxed);
                             dispatch_async(dispatch_get_main_queue(), ^{
                               SlateVoiceSearch* strongSelf = weakSelf;
                               if (!strongSelf || !strongSelf->_active || strongSelf->_finalizing || strongSelf->_sessionId != mine) return;
                               if (strongSelf.onAudioLevel) strongSelf.onAudioLevel((CGFloat)smoothed);
                             });
                           }
                         }];
#pragma clang diagnostic pop
  } @catch (NSException* ex) {
    (void)ex;
    [self failWithMessage:@"Could not attach microphone audio tap. Please check your input device."
          suggestSettings:NO
              settingsURL:nil];
    return;
  }

  [engine prepare];
  NSError* startError = nil;
  BOOL started = NO;
  @try {
    started = [engine startAndReturnError:&startError];
  } @catch (NSException* ex) {
    (void)ex;
    started = NO;
  }
  if (!started) {
    [self failWithMessage:startError.localizedDescription ?: @"Could not start microphone capture."
          suggestSettings:NO
              settingsURL:nil];
    return;
  }

  // Handle hot-swapping audio devices (e.g. AirPods connecting/disconnecting mid-dictation).
  _audioConfigObserver = [NSNotificationCenter.defaultCenter
      addObserverForName:AVAudioEngineConfigurationChangeNotification
                  object:engine
                   queue:NSOperationQueue.mainQueue
              usingBlock:^(NSNotification* _Nonnull note) {
                (void)note;
                SlateVoiceSearch* strongSelf = weakSelf;
                if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine) return;
                if (strongSelf->_latestTranscript.length) {
                  [strongSelf finishAndSubmit];
                } else {
                  [strongSelf cancel];
                }
              }];

  _recognitionTask = [recognizer recognitionTaskWithRequest:request
                                              resultHandler:^(SFSpeechRecognitionResult* _Nullable result,
                                                              NSError* _Nullable error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      SlateVoiceSearch* strongSelf = weakSelf;
      if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine) return;

      if (result) {
        NSString* formatted = [result.bestTranscription.formattedString
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (formatted.length > 0) {
          BOOL changed = ![formatted isEqualToString:strongSelf->_latestTranscript ?: @""];
          strongSelf->_latestTranscript = [formatted copy];
          if (changed) {
            strongSelf->_lastTranscriptTime = CACurrentMediaTime();
            if (!strongSelf->_finalizing && strongSelf.onPartialTranscript) {
              strongSelf.onPartialTranscript(formatted);
            }
          }
        }
        if (result.isFinal) {
          [strongSelf completeSubmissionIfAvailable];
          return;
        }
      }

      if (error) {
        // If we already captured words, commit them cleanly instead of discarding on a trailing recognizer error.
        if (strongSelf->_latestTranscript.length > 0) {
          [strongSelf completeSubmissionIfAvailable];
          return;
        }

        const NSInteger code = error.code;
        const BOOL isCancelOrNoSpeech = (code == 216 || code == 209 || code == 1110 || code == 203);

        // Transparently fall back once to on-device recognition when network recognition fails offline.
        if (!isCancelOrNoSpeech && !strongSelf->_triedOnDeviceFallback && !forceOnDevice &&
            strongSelf->_recognizer.supportsOnDeviceRecognition) {
          strongSelf->_triedOnDeviceFallback = YES;
          [strongSelf beginAudioCaptureForSession:mine forceOnDevice:YES];
          return;
        }

        if (isCancelOrNoSpeech) {
          [strongSelf cancel];
          return;
        }

        [strongSelf failWithMessage:error.localizedDescription ?: @"Voice recognition encountered an error."
                    suggestSettings:NO
                        settingsURL:nil];
      }
    });
  }];

  _endpointTimer = [NSTimer scheduledTimerWithTimeInterval:0.15
                                                    target:self
                                                  selector:@selector(checkEndpointing:)
                                                  userInfo:@(mine)
                                                   repeats:YES];
  [[NSRunLoop mainRunLoop] addTimer:_endpointTimer forMode:NSRunLoopCommonModes];

  if (self.onStateChanged) self.onStateChanged(YES, @"Listening…");
}

- (void)checkEndpointing:(NSTimer*)timer {
  NSUInteger mine = [timer.userInfo unsignedIntegerValue];
  if (!_active || _finalizing || _sessionId != mine) return;

  const double now = CACurrentMediaTime();
  const double lastVoice = _tapState ? _tapState->lastVoiceTime.load(std::memory_order_relaxed) : 0.0;

  if (_latestTranscript.length == 0) {
    // Wait up to 6.5s for initial speech, or 4.0s after an unrecognized non-speech sound.
    if (lastVoice == 0.0 && (now - _startTime) >= 6.5) {
      [self cancel];
    } else if (lastVoice > 0.0 && (now - lastVoice) >= 4.0 && (now - _startTime) >= 4.5) {
      [self cancel];
    }
    return;
  }

  const double sinceTranscript = _lastTranscriptTime > 0.0 ? (now - _lastTranscriptTime) : 0.0;
  const double sinceVoice = lastVoice > 0.0 ? (now - lastVoice) : sinceTranscript;

  // Hard cap: even in a noisy room, submit 2.6s after the last recognized word update.
  if (sinceTranscript >= 2.6) {
    [self finishAndSubmit];
    return;
  }

  // Adaptive end-of-speech pause: snappy for 1-2 word sites/commands or completed questions,
  // slightly more forgiving for multi-word queries so users can pause naturally mid-sentence.
  const NSUInteger words = WordCount(_latestTranscript);
  const BOOL hasTerminalPunct = [_latestTranscript hasSuffix:@"?"] || [_latestTranscript hasSuffix:@"!"];
  const double requiredSilence = (words <= 2 || hasTerminalPunct) ? 1.20 : 1.55;

  if (sinceTranscript >= requiredSilence && sinceVoice >= (requiredSilence * 0.85)) {
    [self finishAndSubmit];
  }
}

- (void)finishAndSubmit {
  if (!_active || _finalizing) return;

  if (_latestTranscript.length == 0) {
    [self cancel];
    return;
  }

  _finalizing = YES;
  const NSUInteger mine = _sessionId;

  if (_endpointTimer) {
    [_endpointTimer invalidate];
    _endpointTimer = nil;
  }

  // Stop audio capture immediately so macOS clears the mic indicator right away.
  if (_tapState) {
    _tapState->accepting.store(false, std::memory_order_release);
  }
  if (_audioConfigObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_audioConfigObserver];
    _audioConfigObserver = nil;
  }
  if (_audioEngine) {
    [_audioEngine.inputNode removeTapOnBus:0];
    [_audioEngine stop];
    [_audioEngine reset];
    _audioEngine = nil;
  }
  [_recognitionRequest endAudio];

  if (self.onAudioLevel) self.onAudioLevel(0.0);

  // Give Apple's recognizer up to 160ms to deliver a refined final hypothesis after endAudio.
  __weak SlateVoiceSearch* weakSelf = self;
  _finalizeTimer = [NSTimer scheduledTimerWithTimeInterval:0.16
                                                   repeats:NO
                                                     block:^(NSTimer* _Nonnull t) {
    (void)t;
    SlateVoiceSearch* strongSelf = weakSelf;
    if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine) return;
    [strongSelf completeSubmissionIfAvailable];
  }];
  [[NSRunLoop mainRunLoop] addTimer:_finalizeTimer forMode:NSRunLoopCommonModes];
}

- (void)completeSubmissionIfAvailable {
  if (!_active) return;
  NSString* raw = [_latestTranscript copy];
  [self tearDownAudioAndTaskKeepingActive:NO];

  if (self.onAudioLevel) self.onAudioLevel(0.0);
  if (self.onStateChanged) self.onStateChanged(NO, nil);

  if (raw.length > 0 && self.onFinalTranscript) {
    BOOL sendToAI = NO;
    NSString* cleaned = [SlateVoiceSearch normalizeSpokenTranscript:raw sendToAI:&sendToAI];
    if (cleaned.length > 0 || sendToAI) {
      self.onFinalTranscript(cleaned, sendToAI);
    }
  }
}

- (void)cancel {
  if (!_active) {
    [self tearDownAudioAndTaskKeepingActive:NO];
    return;
  }
  [self tearDownAudioAndTaskKeepingActive:NO];
  if (self.onAudioLevel) self.onAudioLevel(0.0);
  if (self.onStateChanged) self.onStateChanged(NO, nil);
}

- (void)failWithMessage:(NSString*)message
        suggestSettings:(BOOL)suggestSettings
            settingsURL:(nullable NSString*)settingsURL {
  [self tearDownAudioAndTaskKeepingActive:NO];
  if (self.onAudioLevel) self.onAudioLevel(0.0);
  if (self.onStateChanged) self.onStateChanged(NO, nil);
  if (self.onError) self.onError(message, suggestSettings, settingsURL);
}

- (void)tearDownAudioAndTaskKeepingActive:(BOOL)keepActive {
  if (!keepActive) {
    ++_sessionId;
    _active = NO;
    _finalizing = NO;
    _latestTranscript = nil;
    _contextualHints = nil;
  }

  if (_endpointTimer) {
    [_endpointTimer invalidate];
    _endpointTimer = nil;
  }
  if (_finalizeTimer) {
    [_finalizeTimer invalidate];
    _finalizeTimer = nil;
  }
  if (_tapState) {
    _tapState->accepting.store(false, std::memory_order_release);
    _tapState.reset();
  }
  if (_audioConfigObserver) {
    [NSNotificationCenter.defaultCenter removeObserver:_audioConfigObserver];
    _audioConfigObserver = nil;
  }
  if (_audioEngine) {
    [_audioEngine.inputNode removeTapOnBus:0];
    [_audioEngine stop];
    [_audioEngine reset];
    _audioEngine = nil;
  }
  if (_recognitionRequest) {
    [_recognitionRequest endAudio];
    _recognitionRequest = nil;
  }
  if (_recognitionTask) {
    [_recognitionTask cancel];
    _recognitionTask = nil;
  }
  if (_recognizer) {
    _recognizer.delegate = nil;
    _recognizer = nil;
  }
}

- (void)speechRecognizer:(SFSpeechRecognizer*)speechRecognizer availabilityDidChange:(BOOL)available {
  (void)speechRecognizer;
  if (!available && _active && !_finalizing) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self->_latestTranscript.length) {
        [self finishAndSubmit];
      } else {
        [self cancel];
      }
    });
  }
}

@end
