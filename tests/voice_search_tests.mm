#import <Foundation/Foundation.h>
#import "platform/macos/voice_search.h"
#include <cstdio>
#include <cstdlib>

static void Check(BOOL value, const char* message) {
  if (!value) {
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
  }
}

int main(void) {
  @autoreleasepool {
    BOOL ai = NO;

    // 1. Slate AI wake phrases strip cleanly and set sendToAI = YES
    NSString* out = [SlateVoiceSearch normalizeSpokenTranscript:@"Hey Slate, how old is Lionel Messi?" sendToAI:&ai];
    Check(ai && [out isEqualToString:@"how old is Lionel Messi?"], "Hey Slate routes to Slate AI");

    out = [SlateVoiceSearch normalizeSpokenTranscript:@"Ask Slate: compare React and SwiftUI" sendToAI:&ai];
    Check(ai && [out isEqualToString:@"compare React and SwiftUI"], "Ask Slate routes to Slate AI");

    out = [SlateVoiceSearch normalizeSpokenTranscript:@"Hey Slate" sendToAI:&ai];
    Check(ai && out.length == 0, "Bare Hey Slate opens Slate AI");

    out = [SlateVoiceSearch normalizeSpokenTranscript:@"Hey, Slate. What is the weather?" sendToAI:&ai];
    Check(ai && [out isEqualToString:@"What is the weather?"], "Hey Slate with sentence period strips cleanly");

    // 2. Spoken domain cleanup ("dot com" + lone trailing period)
    out = [SlateVoiceSearch normalizeSpokenTranscript:@"reddit dot com." sendToAI:&ai];
    Check(!ai && [out isEqualToString:@"reddit.com"], "Spoken reddit dot com normalizes to reddit.com");

    out = [SlateVoiceSearch normalizeSpokenTranscript:@"Go to GitHub dot com." sendToAI:&ai];
    Check(!ai && [out isEqualToString:@"github.com"], "Go to spoken domain normalizes to bare host");

    out = [SlateVoiceSearch normalizeSpokenTranscript:@"Open YouTube." sendToAI:&ai];
    Check(!ai && [out isEqualToString:@"youtube.com"], "Open known site maps to host");

    // 3. Do NOT break normal searches starting with "open"
    out = [SlateVoiceSearch normalizeSpokenTranscript:@"Open source browsers for Mac." sendToAI:&ai];
    Check(!ai && [out isEqualToString:@"Open source browsers for Mac"], "Multi-word open query stays a search");

    // 4. Preserve question marks and abbreviations while trimming lone trailing periods
    out = [SlateVoiceSearch normalizeSpokenTranscript:@"What is the weather in Chicago?" sendToAI:&ai];
    Check(!ai && [out isEqualToString:@"What is the weather in Chicago?"], "Question mark preserved");

    out = [SlateVoiceSearch normalizeSpokenTranscript:@"U.S." sendToAI:&ai];
    Check(!ai && [out isEqualToString:@"U.S."], "Abbreviation period preserved");

    // 5. Multi-segment pause continuation joins prefix and next phrase cleanly
    Check([[SlateVoiceSearch joinPrefix:@"what is the weather" withSegment:@"in Chicago"]
              isEqualToString:@"what is the weather in Chicago"],
          "Joining prefix and next spoken segment adds single space");
    Check([[SlateVoiceSearch joinPrefix:@"" withSegment:@"best ramen"] isEqualToString:@"best ramen"],
          "Empty prefix returns segment");
    Check([[SlateVoiceSearch joinPrefix:@"best ramen" withSegment:@""] isEqualToString:@"best ramen"],
          "Empty segment preserves existing prefix across pause");

    // 6. Direct navigation URL resolution for voice, omnibox, and Slate AI ("open x.com", etc.)
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"open x.com"] isEqualToString:@"https://x.com"],
          "open x.com resolves directly to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"Open X.com."] isEqualToString:@"https://x.com"],
          "Dictated Open X.com. resolves to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"open x dot com"] isEqualToString:@"https://x.com"],
          "Spoken open x dot com resolves to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"Can you open x.com for me please?"] isEqualToString:@"https://x.com"],
          "Polite request open x.com resolves to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"Hey Slate, open x.com"] isEqualToString:@"https://x.com"],
          "Hey Slate open x.com resolves to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"go to github.com/abdializ/Slate"] isEqualToString:@"https://github.com/abdializ/Slate"],
          "go to domain with path preserves path casing");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"take me to YouTube"] isEqualToString:@"https://youtube.com"],
          "take me to known site resolves directly");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"open twitter"] isEqualToString:@"https://x.com"],
          "open twitter maps to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"x dot com"] isEqualToString:@"https://x.com"],
          "Bare spoken x dot com resolves to https://x.com");
    Check([[SlateVoiceSearch directNavigationURLForCommand:@"open localhost:3000"] isEqualToString:@"http://localhost:3000"],
          "open localhost:3000 resolves to http://localhost:3000");

    // Negative & security checks (must NOT hijack searches, compound AI prompts, or unsafe schemes)
    Check([SlateVoiceSearch directNavigationURLForCommand:@"open source browsers"] == nil,
          "Normal search starting with open returns nil");
    Check([SlateVoiceSearch directNavigationURLForCommand:@"open x.com and summarize the latest posts"] == nil,
          "Compound open+summarize request returns nil so AI handles it");
    Check([SlateVoiceSearch directNavigationURLForCommand:@"what is x.com"] == nil,
          "Question about x.com returns nil");
    Check([SlateVoiceSearch directNavigationURLForCommand:@"open javascript:alert(1)"] == nil,
          "javascript: scheme is rejected");
    Check([SlateVoiceSearch directNavigationURLForCommand:@"open file:///etc/passwd"] == nil,
          "file: scheme is rejected");
    Check([SlateVoiceSearch promptHasExplicitOpenIntent:@"Can you open the Ferrari website?"],
          "Explicit open intent detected");
    Check(![SlateVoiceSearch promptHasExplicitOpenIntent:@"How old is Lionel Messi?"],
          "Non-open factual question does not trigger open intent");

    puts("PASS: voice search normalization, direct open resolution, AI wake routing, domain cleanup, and pause joining");
  }
  return 0;
}
