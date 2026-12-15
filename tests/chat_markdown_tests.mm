#import <Cocoa/Cocoa.h>
#import "platform/macos/chat_markdown.h"
#include <cstdio>
#include <cstdlib>

static void Check(BOOL value, const char *message) {
  if (!value) {
    fprintf(stderr, "FAIL: %s\n", message);
    exit(1);
  }
}

int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

    // 1. Parse mixed document: prose + GFM table (with alignments & escaped pipe) + code + callout + divider + math
    NSString *md =
      @"# Comparison\n"
      @"Here is a **quick** summary with `inline_code`, ~~old~~, and $x^2 + y^2 = r^2$ (price $100).\n\n"
      @"| Browser | Engine | Idle RAM | Score |\n"
      @"| :--- | :---: | ---: | ---: |\n"
      @"| **Slate** | WebKit | ~45 MB | 9.8 |\n"
      @"| Chrome | Blink \\| V8 | 420 MB | 8.2 |\n\n"
      @"```python\n"
      @"def greet(name: str) -> str:\n"
      @"    return f\"Hello {name}\"\n"
      @"```\n\n"
      @"> [!TIP]\n"
      @"> Use **Shift+Return** to jump straight into Slate AI.\n\n"
      @"---\n\n"
      @"$$\n"
      @"E = \\frac{mc^2}{\\sqrt{1 - v^2/c^2}}\n"
      @"$$\n\n"
      @"- [x] Native tables\n"
      @"- [ ] Coffee break\n"
      @"1. First step\n"
      @"2. Second step\n";

    NSArray<SlateChatMarkdownBlock *> *blocks = SlateChatParseMarkdownBlocks(md);
    Check(blocks.count == 7, "Parses prose, table, code, callout, divider, math, and trailing prose into 7 blocks");
    Check(blocks[0].type == SlateChatBlockTypeProse, "Block 0 is prose");
    Check(blocks[1].type == SlateChatBlockTypeTable, "Block 1 is table");
    Check(blocks[1].tableHeaders.count == 4, "Table has 4 header columns");
    Check(blocks[1].tableRows.count == 2, "Table has 2 body rows");
    Check([blocks[1].tableRows[1][1] isEqualToString:@"Blink | V8"], "Escaped pipe unescapes cleanly inside cell");
    Check(blocks[1].tableAlignments[0].integerValue == NSTextAlignmentLeft, "Col 0 left-aligned");
    Check(blocks[1].tableAlignments[1].integerValue == NSTextAlignmentCenter, "Col 1 center-aligned");
    Check(blocks[1].tableAlignments[2].integerValue == NSTextAlignmentRight, "Col 2 right-aligned");

    Check(blocks[2].type == SlateChatBlockTypeCode, "Block 2 is code");
    Check([blocks[2].language isEqualToString:@"python"], "Code language parsed as python");
    Check([blocks[2].text containsString:@"def greet"], "Code body preserved");

    Check(blocks[3].type == SlateChatBlockTypeQuote, "Block 3 is quote/callout");
    Check(blocks[3].calloutKind == SlateChatCalloutKindTip, "Callout detected as TIP");
    Check([blocks[3].text containsString:@"Shift+Return"], "Callout body preserved");

    Check(blocks[4].type == SlateChatBlockTypeDivider, "Block 4 is horizontal divider");
    Check(blocks[5].type == SlateChatBlockTypeMath, "Block 5 is display math");
    Check(blocks[6].type == SlateChatBlockTypeProse, "Block 6 is trailing checklist/list prose");

    // 2. Verify inline math & currency safety
    NSAttributedString *proseAttr = SlateChatRenderProseAttributed(blocks[0].text, YES, NSColor.systemBlueColor);
    Check([proseAttr.string containsString:@"x² + y² = r²"], "Inline LaTeX math converts cleanly to Unicode");
    Check([proseAttr.string containsString:@"$100"], "Currency $100 is never corrupted by math parser");
    Check(![proseAttr.string containsString:@"**"], "Bold markers stripped cleanly");
    Check(![proseAttr.string containsString:@"~~"], "Strikethrough markers stripped cleanly");

    NSAttributedString *listAttr = SlateChatRenderProseAttributed(blocks[6].text, NO, NSColor.systemBlueColor);
    Check([listAttr.string containsString:@"☑"], "Checked task box rendered");
    Check([listAttr.string containsString:@"☐"], "Unchecked task box rendered");
    Check([listAttr.string containsString:@"1."], "Numbered list item rendered");

    NSString *prettyMath = SlateChatFormatMathUnicode(@"\\frac{a + b}{2} \\times \\pi \\approx 3.14");
    Check([prettyMath isEqualToString:@"(a + b)/2 × π ≈ 3.14"], "LaTeX fractions and symbols format cleanly");

    // 3. Verify live AppKit layout of every block view in both Dark and Light mode
    for (SlateChatMarkdownBlock *b in blocks) {
      SlateChatRichBlockView *v = SlateChatCreateRichBlockView(b);
      CGFloat hDark = [v layoutForWidth:640.0 dark:YES accent:NSColor.systemBlueColor];
      CGFloat hLight = [v layoutForWidth:340.0 dark:NO accent:NSColor.systemBlueColor];
      Check(hDark > 10.0 && hLight > 10.0, "Every rich block view measures positive height in full-page and sidebar widths");
    }

    // 4. Verify wide 7-column table switches smoothly to horizontal scroll without crushing columns
    NSString *wideTableMd =
      @"| A | B | C | D | E | F | G |\n"
      @"|---|---|---|---|---|---|---|\n"
      @"| Value 1 | Value 2 | Value 3 | Value 4 | Value 5 | Value 6 | Value 7 |\n";
    NSArray<SlateChatMarkdownBlock *> *wideBlocks = SlateChatParseMarkdownBlocks(wideTableMd);
    Check(wideBlocks.count == 1 && wideBlocks[0].type == SlateChatBlockTypeTable, "Wide 7-column table parsed");
    SlateChatRichBlockView *wideView = SlateChatCreateRichBlockView(wideBlocks[0]);
    CGFloat wideH = [wideView layoutForWidth:340.0 dark:YES accent:NSColor.systemBlueColor];
    Check(wideH > 60.0 && wideH < 160.0, "Wide table scrolls horizontally instead of collapsing into tall crushed cells");

    puts("PASS: chat markdown block parser, native tables, code cards, callouts, math, checklists, and layout");
  }
  return 0;
}
