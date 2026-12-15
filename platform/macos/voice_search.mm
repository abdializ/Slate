// Native macOS Speech.framework + AVAudioEngine voice dictation with seamless pause continuation,
// adaptive audio level metering, contextual web vocabulary biasing, and online-to-on-device fallback.
// Never auto-submits on pauses: the user always decides when to search Google or ask Slate AI.
#import "platform/macos/voice_search.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>
#import <QuartzCore/QuartzCore.h>
#include <atomic>
#include <cmath>
#include <memory>
#include <mutex>

namespace {

struct VoiceTapState {
  std::atomic<bool> accepting{true};
  std::atomic<double> lastVoiceTime{0.0};
  std::atomic<double> lastLevelEmitTime{0.0};
  std::atomic<float> noiseFloor{0.008f};
  std::atomic<float> smoothedLevel{0.0f};
  std::atomic<int> warmupFrames{0};
  std::mutex requestMutex;
  SFSpeechAudioBufferRecognitionRequest* __strong currentRequest = nil;
};

NSArray<NSString*>* DefaultVoiceContextualStrings(void) {
  return @[
    @"Slate", @"Hey Slate", @"Ask Slate", @"Slate AI",
    @"YouTube", @"GitHub", @"Google", @"Wikipedia", @"Reddit",
    @"LinkedIn", @"Twitch", @"ChatGPT", @"Gemini", @"Figma",
    @"ESPN", @"Netflix", @"Amazon", @"Gmail", @"Instagram",
    @"Spotify", @"Hacker News", @"Stack Overflow",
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
      @"google mail": @"mail.google.com",
      @"google docs": @"docs.google.com",
      @"google drive": @"drive.google.com",
      @"google sheets": @"sheets.google.com",
      @"google calendar": @"calendar.google.com",
      @"google maps": @"maps.google.com",
      @"reddit": @"reddit.com",
      @"twitch": @"twitch.tv",
      @"netflix": @"netflix.com",
      @"espn": @"espn.com",
      @"linkedin": @"linkedin.com",
      @"instagram": @"instagram.com",
      @"twitter": @"x.com",
      @"x": @"x.com",
      @"chatgpt": @"chatgpt.com",
      @"openai": @"openai.com",
      @"gemini": @"gemini.google.com",
      @"figma": @"figma.com",
      @"amazon": @"amazon.com",
      @"wikipedia": @"wikipedia.org",
      @"spotify": @"open.spotify.com",
      @"notion": @"notion.so",
      @"linear": @"linear.app",
      @"claude": @"claude.ai",
      @"anthropic": @"anthropic.com",
      @"perplexity": @"perplexity.ai",
      @"apple": @"apple.com",
      @"icloud": @"icloud.com",
      @"outlook": @"outlook.live.com",
      @"cnn": @"cnn.com",
      @"bbc": @"bbc.com",
      @"nytimes": @"nytimes.com",
      @"new york times": @"nytimes.com",
      @"discord": @"discord.com",
      @"slack": @"slack.com",
      @"facebook": @"facebook.com",
      @"tiktok": @"tiktok.com",
      @"whatsapp": @"web.whatsapp.com",
      @"hacker news": @"news.ycombinator.com",
      @"stack overflow": @"stackoverflow.com",
      @"peacock": @"peacocktv.com",
      @"paramount plus": @"paramountplus.com",
      @"disney plus": @"disneyplus.com",
      @"hulu": @"hulu.com",
      @"max": @"max.com",
      @"vercel": @"vercel.com",
      @"cloudflare": @"cloudflare.com",
      @"supabase": @"supabase.com",
      @"stripe": @"stripe.com",
      @"chess": @"chess.com"
    };
  });
  return map;
}

NSString* CollapseSpokenDots(NSString* input) {
  static NSRegularExpression* dotDomainRe = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    dotDomainRe = [NSRegularExpression
        regularExpressionWithPattern:@"\\b([a-zA-Z0-9-]+)\\s+dot\\s+(com|org|net|io|ai|dev|edu|gov|co|app|gg|tv|me|us|uk|ca|so|to|xyz|news|live|fm|ly)\\b"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
  });
  if (!dotDomainRe || !input.length) return input ?: @"";
  return [dotDomainRe stringByReplacingMatchesInString:input
                                               options:0
                                                 range:NSMakeRange(0, input.length)
                                          withTemplate:@"$1.$2"];
}

NSString* StripTrailingSentencePunctuation(NSString* input) {
  NSString* text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  while (text.length > 1) {
    unichar c = [text characterAtIndex:text.length - 1];
    if (c == '?' || c == '!') {
      text = [[text substringToIndex:text.length - 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
      continue;
    }
    if (c == '.' && ![text hasSuffix:@".."]) {
      NSString* withoutDot = [text substringToIndex:text.length - 1];
      BOOL looksLikeAbbrev = (withoutDot.length >= 2 && [withoutDot characterAtIndex:withoutDot.length - 2] == '.');
      if (!looksLikeAbbrev) {
        text = [withoutDot stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        continue;
      }
    }
    break;
  }
  return text;
}

BOOL IsValidDomainHost(NSString* host) {
  if (host.length < 3 || host.length > 253) return NO;
  NSString* lower = host.lowercaseString;
  if ([lower isEqualToString:@"localhost"]) return YES;
  if ([lower hasPrefix:@"."] || [lower hasSuffix:@"."] || [lower containsString:@".."]) return NO;
  NSArray<NSString*>* labels = [lower componentsSeparatedByString:@"."];
  if (labels.count < 2) return NO;
  NSCharacterSet* allowedLabel = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"];
  for (NSString* label in labels) {
    if (!label.length || label.length > 63) return NO;
    if ([label hasPrefix:@"-"] || [label hasSuffix:@"-"]) return NO;
    if ([label rangeOfCharacterFromSet:allowedLabel.invertedSet].location != NSNotFound) return NO;
  }
  NSString* tld = labels.lastObject;
  if (tld.length < 2 || tld.length > 24) return NO;
  NSCharacterSet* letters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"];
  if ([tld rangeOfCharacterFromSet:letters.invertedSet].location != NSNotFound) return NO;
  return YES;
}

NSString* _Nullable NormalizeDirectURLToken(NSString* token) {
  NSString* t = StripTrailingSentencePunctuation(token);
  if (!t.length || [t rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) {
    return nil;
  }
  NSString* lower = t.lowercaseString;
  // Block non-HTTP(S) schemes explicitly.
  NSRange colon = [lower rangeOfString:@":"];
  if (colon.location != NSNotFound) {
    BOOL hasHttp = [lower hasPrefix:@"https://"] || [lower hasPrefix:@"http://"];
    BOOL looksLikeHostPort = !hasHttp && [lower rangeOfString:@"://"].location == NSNotFound &&
                             colon.location > 0 && colon.location + 1 < lower.length &&
                             [[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[lower characterAtIndex:colon.location + 1]];
    if (!hasHttp && !looksLikeHostPort) return nil;
  }

  NSString* candidate = ([lower hasPrefix:@"https://"] || [lower hasPrefix:@"http://"])
      ? t
      : ([lower hasPrefix:@"localhost"] ? [@"http://" stringByAppendingString:t] : [@"https://" stringByAppendingString:t]);
  NSURLComponents* comps = [NSURLComponents componentsWithString:candidate];
  if (!comps || !comps.host.length || comps.user.length || comps.password.length) return nil;
  if (!IsValidDomainHost(comps.host)) return nil;
  // Preserve lowercase scheme and host while keeping path case intact.
  comps.scheme = comps.scheme.lowercaseString;
  comps.host = comps.host.lowercaseString;
  return comps.URL.absoluteString;
}

NSString* StripTrailingNavFiller(NSString* input) {
  NSString* text = StripTrailingSentencePunctuation(input);
  NSArray<NSString*>* suffixes = @[
    @"in a new tab", @"in new tab", @"in slate", @"for me", @"right now",
    @"please", @"website", @"webpage", @"site", @"page", @"now"
  ];
  BOOL changed = YES;
  while (changed && text.length) {
    changed = NO;
    NSString* lower = text.lowercaseString;
    for (NSString* suf in suffixes) {
      if (lower.length > suf.length + 1 && [lower hasSuffix:suf]) {
        NSUInteger cut = text.length - suf.length;
        unichar prev = [text characterAtIndex:cut - 1];
        if (![[NSCharacterSet alphanumericCharacterSet] characterIsMember:prev]) {
          text = StripTrailingSentencePunctuation([text substringToIndex:cut]);
          changed = YES;
          break;
        }
      }
    }
  }
  return text;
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
  NSUInteger _segmentGen;
  BOOL _active;
  BOOL _stopping;
  BOOL _preferOnDevice;
  BOOL _forceOnDevice;
  BOOL _triedOnDeviceFallback;
  NSInteger _consecutiveEmptyErrors;
  NSArray<NSString*>* _contextualHints;
  NSString* _committedPrefix;
  NSString* _currentSegment;
  SFSpeechRecognizer* _recognizer;
  SFSpeechAudioBufferRecognitionRequest* _recognitionRequest;
  SFSpeechRecognitionTask* _recognitionTask;
  AVAudioEngine* _audioEngine;
  std::shared_ptr<VoiceTapState> _tapState;
  NSTimer* _idleGuardTimer;
  NSTimer* _stopGraceTimer;
  double _startTime;
  double _lastSpeechActivityTime;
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
  return [SlateVoiceSearch joinPrefix:_committedPrefix withSegment:_currentSegment];
}

+ (NSString*)joinPrefix:(NSString*)prefix withSegment:(NSString*)segment {
  NSString* p = [prefix stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  NSString* s = [segment stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  if (!p.length) return s;
  if (!s.length) return p;
  return [[p stringByAppendingString:@" "] stringByAppendingString:s];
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
  text = CollapseSpokenDots(text);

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

+ (nullable NSString*)extractOpenTargetPhrase:(NSString*)raw {
  NSString* text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  if (!text.length || text.length > 160) return nil;

  // Strip optional assistant / polite conversational wrappers.
  NSString* rest = text;
  NSArray<NSString*>* assistantPrefixes = @[
    @"hey slate ai", @"hey, slate ai", @"ask slate ai",
    @"hey slate", @"hey, slate", @"okay slate", @"ok slate",
    @"ask slate", @"slate ai", @"slate"
  ];
  NSString* afterAssist = nil;
  if (StripLeadingPrefix(rest, assistantPrefixes, &afterAssist) && afterAssist.length) {
    rest = afterAssist;
  }

  NSArray<NSString*>* politePrefixes = @[
    @"can you please", @"could you please", @"would you please", @"will you please",
    @"can you just", @"could you just", @"please just",
    @"can you", @"could you", @"would you", @"will you",
    @"please", @"i want to", @"i'd like to", @"i would like to", @"let's", @"just"
  ];
  for (int pass = 0; pass < 2; ++pass) {
    NSString* afterPolite = nil;
    if (StripLeadingPrefix(rest, politePrefixes, &afterPolite) && afterPolite.length) {
      rest = afterPolite;
    } else {
      break;
    }
  }

  NSArray<NSString*>* navVerbs = @[
    @"open up", @"open", @"go to", @"goto", @"navigate to",
    @"take me to", @"bring up", @"pull up", @"visit", @"launch", @"load", @"head to"
  ];
  NSString* target = nil;
  if (!StripLeadingPrefix(rest, navVerbs, &target) || !target.length) {
    return nil;
  }

  target = StripTrailingNavFiller(target);
  if (!target.length) return nil;

  // Reject compound multi-action requests like "open x.com and summarize my feed".
  NSString* lowerTarget = target.lowercaseString;
  if ([lowerTarget containsString:@" and "] || [lowerTarget containsString:@" then "] ||
      [lowerTarget containsString:@" to see "] || [lowerTarget containsString:@" to check "]) {
    return nil;
  }

  return target;
}

+ (nullable NSString*)directNavigationURLForCommand:(NSString*)raw {
  NSString* text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  if (!text.length || text.length > 160) return nil;

  // Path 1: Explicit open/navigate command ("open x.com", "can you open youtube?", "go to github.com/foo").
  NSString* target = [self extractOpenTargetPhrase:text];
  if (target.length) {
    NSString* collapsed = CollapseSpokenDots(target);
    NSString* direct = NormalizeDirectURLToken(collapsed);
    if (direct.length) return direct;

    // Strip optional leading "the " / "my " for known site names ("open my github", "open the youtube").
    NSString* siteKey = collapsed.lowercaseString;
    NSString* afterArticle = nil;
    if (StripLeadingPrefix(siteKey, @[@"the", @"my"], &afterArticle) && afterArticle.length) {
      NSString* directAfterArticle = NormalizeDirectURLToken(afterArticle);
      if (directAfterArticle.length) return directAfterArticle;
      siteKey = afterArticle.lowercaseString;
    }
    NSString* mapped = KnownVoiceSiteMap()[siteKey];
    if (mapped.length) {
      return [@"https://" stringByAppendingString:mapped];
    }
    return nil;
  }

  // Path 2: Bare spoken/typed domain ("x dot com", "X.com.", "reddit dot com").
  NSString* collapsedBare = CollapseSpokenDots(text);
  NSString* bareURL = NormalizeDirectURLToken(collapsedBare);
  if (bareURL.length) return bareURL;

  return nil;
}

+ (BOOL)promptHasExplicitOpenIntent:(NSString*)raw {
  if (!raw.length) return NO;
  static NSRegularExpression* re = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    re = [NSRegularExpression
        regularExpressionWithPattern:@"\\b(?:open(?:\\s+up)?|go\\s+to|goto|navigate\\s+to|take\\s+me\\s+to|pull\\s+up|bring\\s+up|visit|launch|load|head\\s+to)\\b"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
  });
  return re && [re firstMatchInString:raw options:0 range:NSMakeRange(0, raw.length)] != nil;
}

- (void)startWithPreferOnDevice:(BOOL)preferOnDevice
                  initialPrefix:(NSString*)initialPrefix
                contextualHints:(NSArray<NSString*>*)hints {
  if (_active) {
    [self cancel];
  }

  ++_sessionId;
  ++_segmentGen;
  const NSUInteger mine = _sessionId;
  _active = YES;
  _stopping = NO;
  _preferOnDevice = preferOnDevice;
  _forceOnDevice = preferOnDevice;
  _triedOnDeviceFallback = NO;
  _consecutiveEmptyErrors = 0;
  _contextualHints = [hints copy];
  _committedPrefix = [initialPrefix stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
  _currentSegment = @"";
  _startTime = CACurrentMediaTime();
  _lastSpeechActivityTime = _startTime;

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
    [self beginAudioCaptureForSession:mine];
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
        [strongSelf beginAudioCaptureForSession:mine];
      });
    }];
    return;
  }
  [self failWithMessage:@"Speech Recognition is turned off for Slate. Enable it in System Settings → Privacy & Security → Speech Recognition."
        suggestSettings:YES
            settingsURL:@"x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"];
}

- (void)beginAudioCaptureForSession:(NSUInteger)mine {
  if (!_active || _stopping || _sessionId != mine) return;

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
  _lastSpeechActivityTime = _startTime;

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

                           SFSpeechAudioBufferRecognitionRequest* req = nil;
                           {
                             std::lock_guard<std::mutex> lock(tapState->requestMutex);
                             req = tapState->currentRequest;
                           }
                           if (req) {
                             [req appendAudioPCMBuffer:buffer];
                           }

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
                               if (!strongSelf || !strongSelf->_active || strongSelf->_stopping || strongSelf->_sessionId != mine) return;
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
                [strongSelf stopListening];
              }];

  [self startRecognitionSegmentForSession:mine];

  // Safety ceiling only: stops mic cleanly (without submitting) if left completely silent for 90s.
  _idleGuardTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                     target:self
                                                   selector:@selector(checkIdleSafetyCeiling:)
                                                   userInfo:@(mine)
                                                    repeats:YES];
  [[NSRunLoop mainRunLoop] addTimer:_idleGuardTimer forMode:NSRunLoopCommonModes];

  if (self.onStateChanged) self.onStateChanged(YES, @"Listening…");
}

- (void)startRecognitionSegmentForSession:(NSUInteger)mine {
  if (!_active || _stopping || _sessionId != mine || !_recognizer || !_tapState) return;

  ++_segmentGen;
  const NSUInteger segGen = _segmentGen;

  // Tear down any previous segment request/task cleanly before swapping.
  if (_tapState) {
    std::lock_guard<std::mutex> lock(_tapState->requestMutex);
    _tapState->currentRequest = nil;
  }
  if (_recognitionRequest) {
    [_recognitionRequest endAudio];
    _recognitionRequest = nil;
  }
  if (_recognitionTask) {
    [_recognitionTask cancel];
    _recognitionTask = nil;
  }
  _currentSegment = @"";

  SFSpeechAudioBufferRecognitionRequest* request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
  request.shouldReportPartialResults = YES;
  request.taskHint = SFSpeechRecognitionTaskHintSearch;
  if (@available(macOS 13.0, *)) {
    request.addsPunctuation = YES;
  }
  request.requiresOnDeviceRecognition = (_forceOnDevice && _recognizer.supportsOnDeviceRecognition);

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

  {
    std::lock_guard<std::mutex> lock(_tapState->requestMutex);
    _tapState->currentRequest = request;
  }

  __weak SlateVoiceSearch* weakSelf = self;
  _recognitionTask = [_recognizer recognitionTaskWithRequest:request
                                               resultHandler:^(SFSpeechRecognitionResult* _Nullable result,
                                                               NSError* _Nullable error) {
    dispatch_async(dispatch_get_main_queue(), ^{
      SlateVoiceSearch* strongSelf = weakSelf;
      if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine || strongSelf->_segmentGen != segGen) {
        return;
      }

      if (result) {
        NSString* formatted = [result.bestTranscription.formattedString
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (formatted.length > 0) {
          strongSelf->_consecutiveEmptyErrors = 0;
          strongSelf->_lastSpeechActivityTime = CACurrentMediaTime();
          BOOL changed = ![formatted isEqualToString:strongSelf->_currentSegment ?: @""];
          strongSelf->_currentSegment = [formatted copy];
          if (changed && strongSelf.onTranscriptUpdated) {
            strongSelf.onTranscriptUpdated([strongSelf latestTranscript]);
          }
        }
        if (result.isFinal) {
          if (strongSelf->_stopping) {
            [strongSelf finishStopWithCurrentTranscript];
          } else {
            // Apple ended this recognition segment (e.g. long thinking pause or 60s task window).
            // Preserve everything spoken so far and seamlessly open the next segment without submitting!
            strongSelf->_committedPrefix = [[strongSelf latestTranscript] copy];
            strongSelf->_currentSegment = @"";
            [strongSelf startRecognitionSegmentForSession:mine];
          }
          return;
        }
      }

      if (error) {
        if (strongSelf->_stopping) {
          [strongSelf finishStopWithCurrentTranscript];
          return;
        }

        const NSInteger code = error.code;
        const BOOL isSilenceOrSegmentReset = (code == 203 || code == 1110 || code == 216 || code == 209 || code == 301);

        // If we already captured words in this segment, fold them into prefix and keep listening smoothly!
        if (strongSelf->_currentSegment.length > 0) {
          strongSelf->_committedPrefix = [[strongSelf latestTranscript] copy];
          strongSelf->_currentSegment = @"";
          strongSelf->_consecutiveEmptyErrors = 0;
          [strongSelf startRecognitionSegmentForSession:mine];
          return;
        }

        // Transparently fall back once to on-device recognition when network recognition fails offline.
        if (!isSilenceOrSegmentReset && !strongSelf->_triedOnDeviceFallback && !strongSelf->_forceOnDevice &&
            strongSelf->_recognizer.supportsOnDeviceRecognition) {
          strongSelf->_triedOnDeviceFallback = YES;
          strongSelf->_forceOnDevice = YES;
          [strongSelf startRecognitionSegmentForSession:mine];
          return;
        }

        // Apple's recognizer fires "No speech detected" (1110 / 203) if the user pauses silently to think.
        // Keep the mic open cleanly so they can resume speaking whenever they're ready!
        if (isSilenceOrSegmentReset) {
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SlateVoiceSearch* s2 = weakSelf;
            if (!s2 || !s2->_active || s2->_stopping || s2->_sessionId != mine || s2->_segmentGen != segGen) return;
            [s2 startRecognitionSegmentForSession:mine];
          });
          return;
        }

        strongSelf->_consecutiveEmptyErrors += 1;
        if (strongSelf->_consecutiveEmptyErrors >= 2) {
          [strongSelf failWithMessage:error.localizedDescription ?: @"Voice recognition encountered an error."
                      suggestSettings:NO
                          settingsURL:nil];
        } else {
          [strongSelf startRecognitionSegmentForSession:mine];
        }
      }
    });
  }];
}

- (void)checkIdleSafetyCeiling:(NSTimer*)timer {
  NSUInteger mine = [timer.userInfo unsignedIntegerValue];
  if (!_active || _stopping || _sessionId != mine) return;

  const double now = CACurrentMediaTime();
  const double lastVoice = _tapState ? _tapState->lastVoiceTime.load(std::memory_order_relaxed) : 0.0;
  const double lastActivity = std::fmax(_lastSpeechActivityTime, lastVoice);

  // Only stop automatically if left completely silent for 90 seconds (and never auto-submit).
  if (now - lastActivity >= 90.0) {
    [self stopListening];
  }
}

- (void)stopListening {
  if (!_active || _stopping) return;

  _stopping = YES;
  const NSUInteger mine = _sessionId;

  if (_idleGuardTimer) {
    [_idleGuardTimer invalidate];
    _idleGuardTimer = nil;
  }

  // Stop audio capture immediately so macOS clears the mic indicator right away.
  if (_tapState) {
    _tapState->accepting.store(false, std::memory_order_release);
    std::lock_guard<std::mutex> lock(_tapState->requestMutex);
    _tapState->currentRequest = nil;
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

  // Brief 120ms grace window for Apple to flush the last trailing word into the omnibox, then stop cleanly.
  __weak SlateVoiceSearch* weakSelf = self;
  _stopGraceTimer = [NSTimer scheduledTimerWithTimeInterval:0.12
                                                    repeats:NO
                                                      block:^(NSTimer* _Nonnull t) {
    (void)t;
    SlateVoiceSearch* strongSelf = weakSelf;
    if (!strongSelf || !strongSelf->_active || strongSelf->_sessionId != mine) return;
    [strongSelf finishStopWithCurrentTranscript];
  }];
  [[NSRunLoop mainRunLoop] addTimer:_stopGraceTimer forMode:NSRunLoopCommonModes];
}

- (void)finishStopWithCurrentTranscript {
  if (!_active) return;
  NSString* finalCombined = [[self latestTranscript] copy] ?: @"";
  [self tearDownAudioAndTaskKeepingActive:NO];

  if (self.onAudioLevel) self.onAudioLevel(0.0);
  if (self.onStateChanged) self.onStateChanged(NO, nil);
  if (self.onDidStop) self.onDidStop(finalCombined);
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
    ++_segmentGen;
    _active = NO;
    _stopping = NO;
    _committedPrefix = nil;
    _currentSegment = nil;
    _contextualHints = nil;
  }

  if (_idleGuardTimer) {
    [_idleGuardTimer invalidate];
    _idleGuardTimer = nil;
  }
  if (_stopGraceTimer) {
    [_stopGraceTimer invalidate];
    _stopGraceTimer = nil;
  }
  if (_tapState) {
    _tapState->accepting.store(false, std::memory_order_release);
    {
      std::lock_guard<std::mutex> lock(_tapState->requestMutex);
      _tapState->currentRequest = nil;
    }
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
  if (!available && _active && !_stopping) {
    dispatch_async(dispatch_get_main_queue(), ^{
      [self stopListening];
    });
  }
}

@end
