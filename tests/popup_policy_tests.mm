// File purpose: Verifies SlatePrivacySecurity pop-up window policy, host normalization,
// subdomain allowlisting, global toggle, and persistence cleanup.

#import "platform/macos/privacy_security.h"
#import <Foundation/Foundation.h>
#include <cstdio>

static int gFailures = 0;

static void check(bool cond, const char* msg) {
  if (!cond) {
    fprintf(stderr, "FAIL: %s\n", msg);
    ++gFailures;
  }
}

int main() {
  @autoreleasepool {
    NSUserDefaults* ud = NSUserDefaults.standardUserDefaults;
    id savedBlockObj = [ud objectForKey:@"slate.privacy.blockPopups"];
    id savedHostsObj = [ud objectForKey:@"slate.privacy.allowedPopupHosts"];

    // Reset to clean state for testing.
    [ud removeObjectForKey:@"slate.privacy.blockPopups"];
    [ud removeObjectForKey:@"slate.privacy.allowedPopupHosts"];

    // 1. Default policy blocks unsolicited pop-ups and has empty allowlist.
    check([SlatePrivacySecurity blockPopupsEnabled] == YES, "default blockPopupsEnabled should be YES");
    check([SlatePrivacySecurity allowedPopupHosts].count == 0, "default allowedPopupHosts should be empty");
    check([SlatePrivacySecurity popupsAllowedForHost:@"canvas.uh.edu"] == NO, "unknown host should not be allowed by default");

    // 2. Host normalization handles URLs, www., case, whitespace, trailing dots, and empty inputs.
    check([[SlatePrivacySecurity normalizedPopupHost:nil] isEqualToString:@""], "nil normalizes to empty");
    check([[SlatePrivacySecurity normalizedPopupHost:@"   "] isEqualToString:@""], "whitespace normalizes to empty");
    check([[SlatePrivacySecurity normalizedPopupHost:@"HTTPS://WWW.Pearson.COM:443/exam/start?id=1"] isEqualToString:@"pearson.com"],
          "full URL strips scheme, port, path, www, and lowercases");
    check([[SlatePrivacySecurity normalizedPopupHost:@"  www.Canvas.UH.edu. "] isEqualToString:@"canvas.uh.edu"],
          "bare host strips whitespace, www., trailing dot, and lowercases");
    check([[SlatePrivacySecurity normalizedPopupHost:@"localhost"] isEqualToString:@"localhost"],
          "localhost stays intact");

    // 3. Per-site allowlist supports exact & subdomain matching without suffix-spoofing.
    [SlatePrivacySecurity setPopupsAllowed:YES forHost:@"https://www.pearson.com/mylab"];
    check([SlatePrivacySecurity popupsAllowedForHost:@"pearson.com"] == YES, "exact match allowed");
    check([SlatePrivacySecurity popupsAllowedForHost:@"www.pearson.com"] == YES, "www match allowed");
    check([SlatePrivacySecurity popupsAllowedForHost:@"mylab.pearson.com"] == YES, "subdomain match allowed");
    check([SlatePrivacySecurity popupsAllowedForHost:@"https://quiz.mylab.pearson.com/launch"] == YES, "deep subdomain URL allowed");
    check([SlatePrivacySecurity popupsAllowedForHost:@"notpearson.com"] == NO, "suffix spoof must NOT be allowed");
    check([SlatePrivacySecurity popupsAllowedForHost:@"pearson.com.evil.org"] == NO, "prefix spoof must NOT be allowed");

    // 4. Multiple hosts stay deduplicated and sorted.
    [SlatePrivacySecurity setPopupsAllowed:YES forHost:@"canvas.uh.edu"];
    [SlatePrivacySecurity setPopupsAllowed:YES forHost:@"www.canvas.uh.edu"];
    [SlatePrivacySecurity setPopupsAllowed:YES forHost:@"blackboard.com"];
    NSArray<NSString*>* list = [SlatePrivacySecurity allowedPopupHosts];
    check(list.count == 3, "should have 3 unique hosts");
    check([list[0] isEqualToString:@"blackboard.com"], "sorted[0] == blackboard.com");
    check([list[1] isEqualToString:@"canvas.uh.edu"], "sorted[1] == canvas.uh.edu");
    check([list[2] isEqualToString:@"pearson.com"], "sorted[2] == pearson.com");

    // 5. Revoking a host removes it cleanly without disturbing others.
    [SlatePrivacySecurity setPopupsAllowed:NO forHost:@"https://www.canvas.uh.edu/courses"];
    check([SlatePrivacySecurity popupsAllowedForHost:@"canvas.uh.edu"] == NO, "revoked host no longer allowed");
    check([SlatePrivacySecurity popupsAllowedForHost:@"mylab.pearson.com"] == YES, "other allowed hosts remain intact");
    check([SlatePrivacySecurity allowedPopupHosts].count == 2, "count decremented to 2");

    // 6. Global toggle persists cleanly.
    [SlatePrivacySecurity setBlockPopupsEnabled:NO];
    check([SlatePrivacySecurity blockPopupsEnabled] == NO, "global toggle turns OFF");
    [SlatePrivacySecurity setBlockPopupsEnabled:YES];
    check([SlatePrivacySecurity blockPopupsEnabled] == YES, "global toggle turns ON");

    // 7. Clear all empties allowlist.
    [SlatePrivacySecurity clearAllowedPopupHosts];
    check([SlatePrivacySecurity allowedPopupHosts].count == 0, "clearAllowedPopupHosts empties list");
    check([SlatePrivacySecurity popupsAllowedForHost:@"pearson.com"] == NO, "cleared host is blocked again");

    // Restore original user preferences.
    if (savedBlockObj) [ud setObject:savedBlockObj forKey:@"slate.privacy.blockPopups"];
    else [ud removeObjectForKey:@"slate.privacy.blockPopups"];
    if (savedHostsObj) [ud setObject:savedHostsObj forKey:@"slate.privacy.allowedPopupHosts"];
    else [ud removeObjectForKey:@"slate.privacy.allowedPopupHosts"];

    if (gFailures > 0) {
      fprintf(stderr, "popup_policy_tests: %d failure(s)\n", gFailures);
      return 1;
    }
    printf("popup_policy_tests: all checks passed\n");
    return 0;
  }
}
