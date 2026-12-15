// File purpose: Implements Slate's native AppKit rich Markdown block parser and polished component views:
// real tables with proportional columns & copy-as-TSV, syntax-highlighted code cards with copy button,
// semantic callouts/blockquotes, centered math formula cards, hairline dividers, and refined editorial prose.

#import "platform/macos/chat_markdown.h"
#import <QuartzCore/QuartzCore.h>

@implementation SlateChatMarkdownBlock
@end

namespace {

// MARK: - Math & Inline Markdown Formatting

NSString *SuperscriptDigitString(NSString *digits) {
  static NSDictionary<NSString *, NSString *> *map = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    map = @{
      @"0": @"⁰", @"1": @"¹", @"2": @"²", @"3": @"³", @"4": @"⁴",
      @"5": @"⁵", @"6": @"⁶", @"7": @"⁷", @"8": @"⁸", @"9": @"⁹",
      @"+": @"⁺", @"-": @"⁻", @"=": @"⁼", @"(": @"⁽", @")": @"⁾",
      @"n": @"ⁿ", @"i": @"ⁱ", @"x": @"ˣ"
    };
  });
  NSMutableString *out = [NSMutableString stringWithCapacity:digits.length];
  for (NSUInteger i = 0; i < digits.length; ++i) {
    NSString *ch = [digits substringWithRange:NSMakeRange(i, 1)];
    NSString *rep = map[ch];
    if (!rep) return nil;
    [out appendString:rep];
  }
  return out;
}

NSString *SubscriptDigitString(NSString *digits) {
  static NSDictionary<NSString *, NSString *> *map = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    map = @{
      @"0": @"₀", @"1": @"₁", @"2": @"₂", @"3": @"₃", @"4": @"₄",
      @"5": @"₅", @"6": @"₆", @"7": @"₇", @"8": @"₈", @"9": @"₉",
      @"+": @"₊", @"-": @"₋", @"=": @"₌", @"(": @"₍", @")": @"₎",
      @"i": @"ᵢ", @"n": @"ₙ", @"k": @"ₖ", @"x": @"ₓ"
    };
  });
  NSMutableString *out = [NSMutableString stringWithCapacity:digits.length];
  for (NSUInteger i = 0; i < digits.length; ++i) {
    NSString *ch = [digits substringWithRange:NSMakeRange(i, 1)];
    NSString *rep = map[ch];
    if (!rep) return nil;
    [out appendString:rep];
  }
  return out;
}

NSString *FormatLatexMath(NSString *raw) {
  if (!raw.length) return @"";
  NSMutableString *s = [raw mutableCopy];

  // Unwrap \text{...}, \mathrm{...}, \mathbf{...}, \operatorname{...}
  static NSRegularExpression *reTextWrap = nil;
  static NSRegularExpression *reFrac = nil;
  static NSRegularExpression *reSqrt = nil;
  static NSRegularExpression *reSupBrace = nil;
  static NSRegularExpression *reSupChar = nil;
  static NSRegularExpression *reSubBrace = nil;
  static NSRegularExpression *reSubChar = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    reTextWrap = [NSRegularExpression regularExpressionWithPattern:@"\\\\(?:text|mathrm|mathbf|mathit|operatorname)\\{([^{}]*)\\}" options:0 error:nil];
    reFrac = [NSRegularExpression regularExpressionWithPattern:@"\\\\(?:d|t)?frac\\{([^{}]+)\\}\\{([^{}]+)\\}" options:0 error:nil];
    reSqrt = [NSRegularExpression regularExpressionWithPattern:@"\\\\sqrt\\{([^{}]+)\\}" options:0 error:nil];
    reSupBrace = [NSRegularExpression regularExpressionWithPattern:@"\\^\\{([^{}]+)\\}" options:0 error:nil];
    reSupChar = [NSRegularExpression regularExpressionWithPattern:@"\\^([0-9nix+-])" options:0 error:nil];
    reSubBrace = [NSRegularExpression regularExpressionWithPattern:@"_\\{([^{}]+)\\}" options:0 error:nil];
    reSubChar = [NSRegularExpression regularExpressionWithPattern:@"_([0-9inkx])" options:0 error:nil];
  });

  if (reTextWrap) {
    [reTextWrap replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"$1"];
  }
  for (int pass = 0; pass < 3 && reFrac; ++pass) {
    NSArray<NSTextCheckingResult *> *ms = [reFrac matchesInString:s options:0 range:NSMakeRange(0, s.length)];
    if (!ms.count) break;
    for (NSInteger i = (NSInteger)ms.count - 1; i >= 0; --i) {
      NSTextCheckingResult *m = ms[(NSUInteger)i];
      NSString *num = [s substringWithRange:[m rangeAtIndex:1]];
      NSString *den = [s substringWithRange:[m rangeAtIndex:2]];
      NSString *numFmt = ([num containsString:@" "] || [num containsString:@"+"] || [num containsString:@"-"]) ? [NSString stringWithFormat:@"(%@)", num] : num;
      NSString *denFmt = ([den containsString:@" "] || [den containsString:@"+"] || [den containsString:@"-"]) ? [NSString stringWithFormat:@"(%@)", den] : den;
      [s replaceCharactersInRange:m.range withString:[NSString stringWithFormat:@"%@/%@", numFmt, denFmt]];
    }
  }
  if (reSqrt) {
    [reSqrt replaceMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"√($1)"];
  }

  static NSArray<NSArray<NSString *> *> *symbols = nil;
  static dispatch_once_t symOnce;
  dispatch_once(&symOnce, ^{
    symbols = @[
      @[@"\\times", @"×"], @[@"\\cdot", @"·"], @[@"\\div", @"÷"], @[@"\\pm", @"±"], @[@"\\mp", @"∓"],
      @[@"\\neq", @"≠"], @[@"\\ne", @"≠"], @[@"\\leq", @"≤"], @[@"\\le", @"≤"], @[@"\\geq", @"≥"], @[@"\\ge", @"≥"],
      @[@"\\approx", @"≈"], @[@"\\equiv", @"≡"], @[@"\\sim", @"∼"], @[@"\\propto", @"∝"],
      @[@"\\infty", @"∞"], @[@"\\partial", @"∂"], @[@"\\nabla", @"∇"], @[@"\\sum", @"∑"], @[@"\\prod", @"∏"], @[@"\\int", @"∫"],
      @[@"\\rightarrow", @"→"], @[@"\\to", @"→"], @[@"\\leftarrow", @"←"], @[@"\\leftrightarrow", @"↔"],
      @[@"\\Rightarrow", @"⇒"], @[@"\\Leftarrow", @"⇐"], @[@"\\Leftrightarrow", @"⇔"],
      @[@"\\alpha", @"α"], @[@"\\beta", @"β"], @[@"\\gamma", @"γ"], @[@"\\delta", @"δ"], @[@"\\epsilon", @"ε"],
      @[@"\\theta", @"θ"], @[@"\\lambda", @"λ"], @[@"\\mu", @"μ"], @[@"\\pi", @"π"], @[@"\\rho", @"ρ"],
      @[@"\\sigma", @"σ"], @[@"\\tau", @"τ"], @[@"\\phi", @"φ"], @[@"\\omega", @"ω"],
      @[@"\\Gamma", @"Γ"], @[@"\\Delta", @"Δ"], @[@"\\Theta", @"Θ"], @[@"\\Lambda", @"Λ"],
      @[@"\\Pi", @"Π"], @[@"\\Sigma", @"Σ"], @[@"\\Phi", @"Φ"], @[@"\\Omega", @"Ω"],
      @[@"\\in", @"∈"], @[@"\\notin", @"∉"], @[@"\\subset", @"⊂"], @[@"\\subseteq", @"⊆"],
      @[@"\\cup", @"∪"], @[@"\\cap", @"∩"], @[@"\\forall", @"∀"], @[@"\\exists", @"∃"],
      @[@"\\degree", @"°"], @[@"\\circ", @"°"], @[@"\\dots", @"…"], @[@"\\ldots", @"…"], @[@"\\cdots", @"⋯"],
      @[@"\\left", @""], @[@"\\right", @""], @[@"\\,", @" "], @[@"\\;", @" "], @[@"\\!", @""], @[@"\\ ", @" "]
    ];
  });
  for (NSArray<NSString *> *pair in symbols) {
    [s replaceOccurrencesOfString:pair[0] withString:pair[1] options:0 range:NSMakeRange(0, s.length)];
  }

  // Superscripts & subscripts
  auto replaceScript = ^(NSRegularExpression *re, NSString *(^conv)(NSString *)) {
    if (!re) return;
    NSArray<NSTextCheckingResult *> *ms = [re matchesInString:s options:0 range:NSMakeRange(0, s.length)];
    for (NSInteger i = (NSInteger)ms.count - 1; i >= 0; --i) {
      NSTextCheckingResult *m = ms[(NSUInteger)i];
      NSString *inner = [s substringWithRange:[m rangeAtIndex:1]];
      NSString *converted = conv(inner);
      if (converted) {
        [s replaceCharactersInRange:m.range withString:converted];
      }
    }
  };
  replaceScript(reSupBrace, ^NSString *(NSString *d) { return SuperscriptDigitString(d); });
  replaceScript(reSupChar, ^NSString *(NSString *d) { return SuperscriptDigitString(d); });
  replaceScript(reSubBrace, ^NSString *(NSString *d) { return SubscriptDigitString(d); });
  replaceScript(reSubChar, ^NSString *(NSString *d) { return SubscriptDigitString(d); });

  return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

void ApplyInlineRichMarkdown(NSMutableAttributedString *line, BOOL dark, NSColor *accentColor, CGFloat defaultPt) {
  if (!line.length) return;
  NSFont *codeFont = [NSFont monospacedSystemFontOfSize:MAX(11.0, defaultPt - 1.5) weight:NSFontWeightRegular];
  NSColor *codeBg = dark ? [NSColor colorWithWhite:1.0 alpha:0.09] : [NSColor colorWithWhite:0.0 alpha:0.058];
  NSColor *codeFg = dark ? [NSColor colorWithCalibratedRed:0.95 green:0.78 blue:0.62 alpha:1.0]
                         : [NSColor colorWithCalibratedRed:0.68 green:0.18 blue:0.28 alpha:1.0];
  NSColor *linkColor = accentColor ?: NSColor.linkColor;
  NSColor *strikeColor = dark ? [NSColor colorWithWhite:0.56 alpha:1.0] : [NSColor colorWithWhite:0.48 alpha:1.0];

  static NSRegularExpression *reInlineMathParen = nil;
  static NSRegularExpression *reInlineMathDollar = nil;
  static NSRegularExpression *reLink = nil;
  static NSRegularExpression *reCode = nil;
  static NSRegularExpression *reBoldItalic = nil;
  static NSRegularExpression *reBold = nil;
  static NSRegularExpression *reBoldUnder = nil;
  static NSRegularExpression *reItalic = nil;
  static NSRegularExpression *reItalicUnder = nil;
  static NSRegularExpression *reStrike = nil;
  static NSRegularExpression *reBareURL = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    reInlineMathParen = [NSRegularExpression regularExpressionWithPattern:@"\\\\\\((.+?)\\\\\\)" options:0 error:nil];
    // Strict inline $...$ so prices like "$100" or "$20 to $40" never match.
    reInlineMathDollar = [NSRegularExpression regularExpressionWithPattern:@"(?<!\\\\)\\$(?!\\s)([^$\\n]*?[\\\\^_=+\\-*/<>α-ωΑ-Ω][^$\\n]*?)(?<!\\s)\\$" options:0 error:nil];
    reLink = [NSRegularExpression regularExpressionWithPattern:@"\\[([^\\]]+)\\]\\((https?://[^\\s)]+)\\)" options:0 error:nil];
    reCode = [NSRegularExpression regularExpressionWithPattern:@"`([^`\\n]+)`" options:0 error:nil];
    reBoldItalic = [NSRegularExpression regularExpressionWithPattern:@"\\*\\*\\*([^*\\n]+)\\*\\*\\*" options:0 error:nil];
    reBold = [NSRegularExpression regularExpressionWithPattern:@"\\*\\*([^*\\n]+)\\*\\*" options:0 error:nil];
    reBoldUnder = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9_])__([^_\\n]+)__(?![A-Za-z0-9_])" options:0 error:nil];
    reItalic = [NSRegularExpression regularExpressionWithPattern:@"(?<!\\*)\\*([^*\\n]+)\\*(?!\\*)" options:0 error:nil];
    reItalicUnder = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9_])_([^_\\n]+)_(?![A-Za-z0-9_])" options:0 error:nil];
    reStrike = [NSRegularExpression regularExpressionWithPattern:@"~~([^~\\n]+)~~" options:0 error:nil];
    reBareURL = [NSRegularExpression regularExpressionWithPattern:@"https?://[^\\s<>()\"'`]+" options:0 error:nil];
  });

  // Helper: preserve current font size while adding semibold / italic traits.
  auto fontWithTraits = ^NSFont *(NSDictionary *attrs, BOOL makeBold, BOOL makeItalic) {
    NSFont *cur = attrs[NSFontAttributeName] ?: [NSFont systemFontOfSize:defaultPt weight:NSFontWeightRegular];
    CGFloat pt = cur.pointSize > 0 ? cur.pointSize : defaultPt;
    NSFont *f = makeBold ? [NSFont systemFontOfSize:pt weight:NSFontWeightSemibold] : cur;
    if (makeItalic) {
      NSFont *it = [NSFontManager.sharedFontManager convertFont:f toHaveTrait:NSItalicFontMask];
      if (it) f = it;
    }
    return f;
  };

  // 1. Inline code `...` first — stash ranges so later emphasis passes don't touch code contents.
  NSMutableArray<NSValue *> *protectedCodeRanges = [NSMutableArray array];
  NSArray<NSTextCheckingResult *> *codes = [reCode matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
  for (NSInteger i = (NSInteger)codes.count - 1; i >= 0; --i) {
    NSTextCheckingResult *m = codes[(NSUInteger)i];
    NSString *inner = [line.string substringWithRange:[m rangeAtIndex:1]];
    NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
    NSMutableDictionary *ma = [attrs mutableCopy];
    ma[NSFontAttributeName] = codeFont;
    ma[NSForegroundColorAttributeName] = codeFg;
    ma[NSBackgroundColorAttributeName] = codeBg;
    NSString *padded = [NSString stringWithFormat:@"\u2009%@\u2009", inner];
    [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:padded attributes:ma]];
  }
  (void)protectedCodeRanges;

  // Helper: check if location is inside inline code font.
  auto isCodeAt = ^BOOL(NSUInteger loc) {
    if (loc >= line.length) return NO;
    return [line attribute:NSBackgroundColorAttributeName atIndex:loc effectiveRange:nil] != nil;
  };

  // 2. Inline LaTeX math \(...\) and $...$
  for (NSRegularExpression *reMath in @[reInlineMathParen, reInlineMathDollar]) {
    if (!reMath) continue;
    NSArray<NSTextCheckingResult *> *ms = [reMath matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
    for (NSInteger i = (NSInteger)ms.count - 1; i >= 0; --i) {
      NSTextCheckingResult *m = ms[(NSUInteger)i];
      if (isCodeAt(m.range.location)) continue;
      NSString *inner = [line.string substringWithRange:[m rangeAtIndex:1]];
      NSString *pretty = FormatLatexMath(inner);
      NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
      NSMutableDictionary *ma = [attrs mutableCopy];
      NSFont *cur = attrs[NSFontAttributeName] ?: [NSFont systemFontOfSize:defaultPt weight:NSFontWeightRegular];
      NSFontDescriptor *serifDesc = [[NSFont systemFontOfSize:cur.pointSize weight:NSFontWeightRegular].fontDescriptor
          fontDescriptorWithDesign:NSFontDescriptorSystemDesignSerif];
      NSFont *serif = [NSFont fontWithDescriptor:serifDesc size:cur.pointSize + 0.5] ?: cur;
      ma[NSFontAttributeName] = [NSFontManager.sharedFontManager convertFont:serif toHaveTrait:NSItalicFontMask] ?: serif;
      [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:pretty attributes:ma]];
    }
  }

  // 3. Markdown links [label](url)
  NSArray<NSTextCheckingResult *> *links = [reLink matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
  for (NSInteger i = (NSInteger)links.count - 1; i >= 0; --i) {
    NSTextCheckingResult *m = links[(NSUInteger)i];
    if (isCodeAt(m.range.location)) continue;
    NSString *label = [line.string substringWithRange:[m rangeAtIndex:1]];
    NSString *urlStr = [line.string substringWithRange:[m rangeAtIndex:2]];
    NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
    NSMutableDictionary *ma = [attrs mutableCopy];
    ma[NSLinkAttributeName] = urlStr;
    ma[NSForegroundColorAttributeName] = linkColor;
    ma[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:label attributes:ma]];
  }

  // 4. ***bold italic***
  NSArray<NSTextCheckingResult *> *bis = [reBoldItalic matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
  for (NSInteger i = (NSInteger)bis.count - 1; i >= 0; --i) {
    NSTextCheckingResult *m = bis[(NSUInteger)i];
    if (isCodeAt(m.range.location)) continue;
    NSString *inner = [line.string substringWithRange:[m rangeAtIndex:1]];
    NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
    NSMutableDictionary *ma = [attrs mutableCopy];
    ma[NSFontAttributeName] = fontWithTraits(attrs, YES, YES);
    [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:inner attributes:ma]];
  }

  // 5. **bold** and __bold__
  for (NSRegularExpression *reB in @[reBold, reBoldUnder]) {
    NSArray<NSTextCheckingResult *> *bolds = [reB matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
    for (NSInteger i = (NSInteger)bolds.count - 1; i >= 0; --i) {
      NSTextCheckingResult *m = bolds[(NSUInteger)i];
      if (isCodeAt(m.range.location)) continue;
      NSString *inner = [line.string substringWithRange:[m rangeAtIndex:1]];
      NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
      NSMutableDictionary *ma = [attrs mutableCopy];
      ma[NSFontAttributeName] = fontWithTraits(attrs, YES, NO);
      [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:inner attributes:ma]];
    }
  }

  // 6. *italic* and _italic_
  for (NSRegularExpression *reI in @[reItalic, reItalicUnder]) {
    NSArray<NSTextCheckingResult *> *italics = [reI matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
    for (NSInteger i = (NSInteger)italics.count - 1; i >= 0; --i) {
      NSTextCheckingResult *m = italics[(NSUInteger)i];
      if (isCodeAt(m.range.location)) continue;
      NSString *inner = [line.string substringWithRange:[m rangeAtIndex:1]];
      NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
      NSMutableDictionary *ma = [attrs mutableCopy];
      ma[NSFontAttributeName] = fontWithTraits(attrs, NO, YES);
      [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:inner attributes:ma]];
    }
  }

  // 7. ~~strikethrough~~
  NSArray<NSTextCheckingResult *> *strikes = [reStrike matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
  for (NSInteger i = (NSInteger)strikes.count - 1; i >= 0; --i) {
    NSTextCheckingResult *m = strikes[(NSUInteger)i];
    if (isCodeAt(m.range.location)) continue;
    NSString *inner = [line.string substringWithRange:[m rangeAtIndex:1]];
    NSDictionary *attrs = [line attributesAtIndex:m.range.location effectiveRange:nil];
    NSMutableDictionary *ma = [attrs mutableCopy];
    ma[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    ma[NSForegroundColorAttributeName] = strikeColor;
    [line replaceCharactersInRange:m.range withAttributedString:[[NSAttributedString alloc] initWithString:inner attributes:ma]];
  }

  // 8. Bare URLs
  NSArray<NSTextCheckingResult *> *urls = [reBareURL matchesInString:line.string options:0 range:NSMakeRange(0, line.length)];
  for (NSTextCheckingResult *m in urls) {
    if (isCodeAt(m.range.location)) continue;
    if ([line attribute:NSLinkAttributeName atIndex:m.range.location effectiveRange:nil]) continue;
    NSString *u = [line.string substringWithRange:m.range];
    // Trim trailing sentence punctuation accidentally captured in bare URL
    NSRange r = m.range;
    while (r.length > 8) {
      unichar last = [u characterAtIndex:u.length - 1];
      if (last == '.' || last == ',' || last == ';' || last == ':' || last == ')' || last == ']') {
        u = [u substringToIndex:u.length - 1];
        r.length -= 1;
      } else {
        break;
      }
    }
    [line addAttributes:@{ NSLinkAttributeName: u, NSForegroundColorAttributeName: linkColor, NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle) } range:r];
  }
}

// MARK: - Block Parsing Helpers

BOOL IsHorizontalRuleLine(NSString *trimmed) {
  if (trimmed.length < 3) return NO;
  unichar marker = 0;
  NSUInteger count = 0;
  for (NSUInteger i = 0; i < trimmed.length; ++i) {
    unichar c = [trimmed characterAtIndex:i];
    if (c == ' ' || c == '\t') continue;
    if (c == '-' || c == '*' || c == '_') {
      if (marker == 0) marker = c;
      else if (c != marker) return NO;
      ++count;
    } else {
      return NO;
    }
  }
  return count >= 3;
}

NSArray<NSString *> *SplitTableRowCells(NSString *rawLine) {
  NSString *trimmed = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (![trimmed containsString:@"|"]) return nil;

  NSMutableArray<NSString *> *cells = [NSMutableArray array];
  NSMutableString *cur = [NSMutableString string];
  NSUInteger start = [trimmed hasPrefix:@"|"] ? 1 : 0;
  NSUInteger end = trimmed.length;
  // Strip unescaped trailing pipe
  if (end > start && [trimmed characterAtIndex:end - 1] == '|') {
    BOOL escaped = (end >= 2 && [trimmed characterAtIndex:end - 2] == '\\');
    if (!escaped) end -= 1;
  }

  for (NSUInteger i = start; i < end; ++i) {
    unichar c = [trimmed characterAtIndex:i];
    if (c == '\\' && i + 1 < end && [trimmed characterAtIndex:i + 1] == '|') {
      [cur appendString:@"|"];
      ++i;
      continue;
    }
    if (c == '|') {
      [cells addObject:[cur stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
      [cur setString:@""];
      continue;
    }
    [cur appendFormat:@"%C", c];
  }
  [cells addObject:[cur stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
  return cells.count >= 2 ? cells : nil;
}

NSArray<NSNumber *> * _Nullable ParseTableSeparatorAlignments(NSString *rawLine) {
  NSArray<NSString *> *cells = SplitTableRowCells(rawLine);
  if (!cells.count) return nil;
  NSMutableArray<NSNumber *> *aligns = [NSMutableArray arrayWithCapacity:cells.count];
  for (NSString *cell in cells) {
    if (!cell.length) return nil;
    BOOL leftColon = [cell hasPrefix:@":"];
    BOOL rightColon = [cell hasSuffix:@":"];
    NSUInteger dashCount = 0;
    for (NSUInteger i = 0; i < cell.length; ++i) {
      unichar c = [cell characterAtIndex:i];
      if (c == '-') {
        ++dashCount;
      } else if (c == ':' && (i == 0 || i + 1 == cell.length)) {
        continue;
      } else {
        return nil;
      }
    }
    if (dashCount < 1) return nil;
    NSTextAlignment al = NSTextAlignmentLeft;
    if (leftColon && rightColon) al = NSTextAlignmentCenter;
    else if (rightColon) al = NSTextAlignmentRight;
    [aligns addObject:@(al)];
  }
  return aligns;
}

SlateChatCalloutKind ParseCalloutHeader(NSString *firstLine, NSString * _Nullable *outRemainder) {
  NSString *t = [firstLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSDictionary<NSString *, NSNumber *> *map = @{
    @"[!NOTE]": @(SlateChatCalloutKindNote),
    @"[!TIP]": @(SlateChatCalloutKindTip),
    @"[!IMPORTANT]": @(SlateChatCalloutKindImportant),
    @"[!WARNING]": @(SlateChatCalloutKindWarning),
    @"[!CAUTION]": @(SlateChatCalloutKindCaution)
  };
  NSString *upper = t.uppercaseString;
  for (NSString *tag in map) {
    if ([upper hasPrefix:tag]) {
      if (outRemainder) {
        *outRemainder = [[t substringFromIndex:tag.length] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
      }
      return (SlateChatCalloutKind)map[tag].integerValue;
    }
  }
  return SlateChatCalloutKindNone;
}

NSString *PrettyLanguageDisplayName(NSString * _Nullable rawLang) {
  NSString *l = [[rawLang stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
  if (!l.length) return @"Code";
  static NSDictionary<NSString *, NSString *> *names = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    names = @{
      @"js": @"JavaScript", @"javascript": @"JavaScript",
      @"ts": @"TypeScript", @"typescript": @"TypeScript",
      @"tsx": @"TSX", @"jsx": @"JSX",
      @"py": @"Python", @"python": @"Python",
      @"swift": @"Swift",
      @"objc": @"Objective-C", @"objcxx": @"Objective-C++", @"mm": @"Objective-C++",
      @"cpp": @"C++", @"c++": @"C++", @"cc": @"C++", @"cxx": @"C++", @"c": @"C",
      @"rs": @"Rust", @"rust": @"Rust",
      @"go": @"Go", @"golang": @"Go",
      @"java": @"Java", @"kt": @"Kotlin", @"kotlin": @"Kotlin",
      @"rb": @"Ruby", @"ruby": @"Ruby", @"php": @"PHP",
      @"sh": @"Shell", @"bash": @"Bash", @"zsh": @"Zsh", @"shell": @"Shell",
      @"json": @"JSON", @"yaml": @"YAML", @"yml": @"YAML", @"toml": @"TOML",
      @"xml": @"XML", @"html": @"HTML", @"css": @"CSS", @"scss": @"SCSS",
      @"sql": @"SQL", @"md": @"Markdown", @"markdown": @"Markdown",
      @"diff": @"Diff", @"dockerfile": @"Dockerfile", @"cmake": @"CMake"
    };
  });
  return names[l] ?: l.uppercaseString;
}

NSAttributedString *HighlightCodeAttributed(NSString *code, NSString * _Nullable lang, BOOL dark) {
  NSFont *codeFont = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightRegular];
  NSColor *baseFg = dark ? [NSColor colorWithWhite:0.91 alpha:1.0] : [NSColor colorWithWhite:0.13 alpha:1.0];
  NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
  ps.lineSpacing = 3.0;

  NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:(code ?: @"") attributes:@{
    NSFontAttributeName: codeFont,
    NSForegroundColorAttributeName: baseFg,
    NSParagraphStyleAttributeName: ps
  }];
  if (code.length == 0 || code.length > 24000) return attr;

  NSColor *kwColor = dark ? [NSColor colorWithCalibratedRed:0.95 green:0.49 blue:0.74 alpha:1.0]
                          : [NSColor colorWithCalibratedRed:0.62 green:0.14 blue:0.52 alpha:1.0];
  NSColor *strColor = dark ? [NSColor colorWithCalibratedRed:0.98 green:0.57 blue:0.47 alpha:1.0]
                           : [NSColor colorWithCalibratedRed:0.74 green:0.16 blue:0.12 alpha:1.0];
  NSColor *numColor = dark ? [NSColor colorWithCalibratedRed:0.54 green:0.78 blue:0.99 alpha:1.0]
                           : [NSColor colorWithCalibratedRed:0.10 green:0.35 blue:0.76 alpha:1.0];
  NSColor *typeColor = dark ? [NSColor colorWithCalibratedRed:0.45 green:0.84 blue:0.80 alpha:1.0]
                            : [NSColor colorWithCalibratedRed:0.06 green:0.46 blue:0.48 alpha:1.0];
  NSColor *cmtColor = dark ? [NSColor colorWithWhite:0.52 alpha:1.0]
                           : [NSColor colorWithWhite:0.46 alpha:1.0];

  static NSRegularExpression *reTypes = nil;
  static NSRegularExpression *reNumbers = nil;
  static NSRegularExpression *reKeywords = nil;
  static NSRegularExpression *reStrings = nil;
  static NSRegularExpression *reComments = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    reTypes = [NSRegularExpression regularExpressionWithPattern:@"\\b[A-Z][A-Za-z0-9_]{2,}\\b" options:0 error:nil];
    reNumbers = [NSRegularExpression regularExpressionWithPattern:@"\\b(?:0x[0-9a-fA-F]+|\\d+(?:\\.\\d+)?)\\b" options:0 error:nil];
    reKeywords = [NSRegularExpression regularExpressionWithPattern:
      @"\\b(?:func|def|class|struct|enum|protocol|extension|interface|type|import|from|export|default|"
       "return|const|let|var|auto|static|private|public|protected|override|async|await|yield|try|catch|throw|finally|"
       "if|else|elif|switch|case|break|continue|for|while|do|in|of|as|is|new|delete|sizeof|nil|null|None|true|false|True|False|self|this|super|"
       "SELECT|FROM|WHERE|JOIN|LEFT|RIGHT|INNER|OUTER|ON|GROUP|BY|ORDER|LIMIT|INSERT|INTO|VALUES|UPDATE|SET|DELETE|CREATE|TABLE|AS|AND|OR|NOT|NULL)\\b"
                                                           options:0 error:nil];
    reStrings = [NSRegularExpression regularExpressionWithPattern:@"\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`" options:0 error:nil];
    reComments = [NSRegularExpression regularExpressionWithPattern:@"//[^\\n]*|/\\*[\\s\\S]*?\\*/|(?m)(?:^|[ \\t])#[^\\n]*" options:0 error:nil];
  });

  NSRange full = NSMakeRange(0, code.length);
  auto paint = ^(NSRegularExpression *re, NSColor *col) {
    if (!re) return;
    for (NSTextCheckingResult *m in [re matchesInString:code options:0 range:full]) {
      [attr addAttribute:NSForegroundColorAttributeName value:col range:m.range];
    }
  };

  NSString *lowerLang = lang.lowercaseString ?: @"";
  BOOL isJSON = [lowerLang isEqualToString:@"json"];
  if (!isJSON) {
    paint(reTypes, typeColor);
    paint(reKeywords, kwColor);
  }
  paint(reNumbers, numColor);
  paint(reStrings, strColor);
  if (!isJSON) {
    paint(reComments, cmtColor);
  }
  return attr;
}

NSTextView *MakeReadOnlyTextView(id<NSTextViewDelegate> delegate, CGFloat linePad) {
  NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
  tv.editable = NO;
  tv.selectable = YES;
  tv.drawsBackground = NO;
  tv.textContainerInset = NSZeroSize;
  tv.textContainer.lineFragmentPadding = linePad;
  tv.textContainer.widthTracksTextView = NO;
  tv.textContainer.heightTracksTextView = NO;
  tv.verticallyResizable = NO;
  tv.horizontallyResizable = NO;
  tv.usesFontPanel = NO;
  if (@available(macOS 15.0, *)) tv.writingToolsBehavior = NSWritingToolsBehaviorNone;
  tv.delegate = delegate;
  return tv;
}

} // namespace

// MARK: - Public Parser & Prose Renderer

NSString *SlateChatFormatMathUnicode(NSString *rawMath) {
  return FormatLatexMath(rawMath ?: @"");
}

NSArray<SlateChatMarkdownBlock *> *SlateChatParseMarkdownBlocks(NSString *markdown) {
  if (!markdown.length) return @[];
  NSArray<NSString *> *lines = [markdown componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
  NSMutableArray<SlateChatMarkdownBlock *> *blocks = [NSMutableArray array];
  NSMutableArray<NSString *> *proseLines = [NSMutableArray array];

  auto flushProse = ^{
    while (proseLines.count && ![proseLines.firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
      [proseLines removeObjectAtIndex:0];
    }
    while (proseLines.count && ![proseLines.lastObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) {
      [proseLines removeLastObject];
    }
    if (!proseLines.count) return;
    SlateChatMarkdownBlock *b = [[SlateChatMarkdownBlock alloc] init];
    b.type = SlateChatBlockTypeProse;
    b.text = [proseLines componentsJoinedByString:@"\n"];
    [blocks addObject:b];
    [proseLines removeAllObjects];
  };

  NSUInteger i = 0;
  while (i < lines.count) {
    NSString *raw = lines[i];
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];

    // 1. Fenced code block ```lang ... ```
    if ([trimmed hasPrefix:@"```"]) {
      flushProse();
      NSString *lang = [[trimmed substringFromIndex:3] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
      // Trim trailing metadata after space (e.g. ```python title=...)
      NSRange sp = [lang rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet];
      if (sp.location != NSNotFound) lang = [lang substringToIndex:sp.location];
      NSMutableArray<NSString *> *codeLines = [NSMutableArray array];
      ++i;
      while (i < lines.count) {
        NSString *ct = [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([ct hasPrefix:@"```"]) { ++i; break; }
        [codeLines addObject:lines[i]];
        ++i;
      }
      SlateChatMarkdownBlock *b = [[SlateChatMarkdownBlock alloc] init];
      b.type = SlateChatBlockTypeCode;
      b.language = lang;
      b.text = [codeLines componentsJoinedByString:@"\n"];
      [blocks addObject:b];
      continue;
    }

    // 2. Display math block $$ ... $$ or \[ ... \]
    if ([trimmed hasPrefix:@"$$"] || [trimmed isEqualToString:@"\\["]) {
      BOOL isBracket = [trimmed isEqualToString:@"\\["];
      flushProse();
      NSMutableArray<NSString *> *mathLines = [NSMutableArray array];
      if (!isBracket && trimmed.length > 4 && [trimmed hasSuffix:@"$$"]) {
        NSString *inner = [[trimmed substringWithRange:NSMakeRange(2, trimmed.length - 4)]
                           stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (inner.length) [mathLines addObject:inner];
        ++i;
      } else {
        if (!isBracket && trimmed.length > 2) {
          [mathLines addObject:[trimmed substringFromIndex:2]];
        }
        ++i;
        while (i < lines.count) {
          NSString *mt = [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
          if ((!isBracket && [mt hasSuffix:@"$$"]) || (isBracket && [mt isEqualToString:@"\\]"])) {
            if (!isBracket && mt.length > 2) {
              [mathLines addObject:[mt substringToIndex:mt.length - 2]];
            }
            ++i;
            break;
          }
          [mathLines addObject:lines[i]];
          ++i;
        }
      }
      SlateChatMarkdownBlock *b = [[SlateChatMarkdownBlock alloc] init];
      b.type = SlateChatBlockTypeMath;
      b.text = [[mathLines componentsJoinedByString:@"\n"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
      if (b.text.length) [blocks addObject:b];
      continue;
    }

    // 3. GitHub Flavored Markdown Table (header + | --- | separator + rows)
    if (i + 1 < lines.count && [trimmed containsString:@"|"]) {
      NSArray<NSString *> *headers = SplitTableRowCells(raw);
      NSArray<NSNumber *> *aligns = headers.count >= 2 ? ParseTableSeparatorAlignments(lines[i + 1]) : nil;
      if (headers.count >= 2 && aligns.count >= 2) {
        flushProse();
        const NSUInteger colCount = headers.count;
        NSMutableArray<NSNumber *> *normAligns = [NSMutableArray arrayWithCapacity:colCount];
        for (NSUInteger c = 0; c < colCount; ++c) {
          [normAligns addObject:(c < aligns.count ? aligns[c] : @(NSTextAlignmentLeft))];
        }
        NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
        i += 2;
        while (i < lines.count) {
          NSString *rt = [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
          if (!rt.length || ![rt containsString:@"|"] || [rt hasPrefix:@"```"] || IsHorizontalRuleLine(rt)) break;
          NSArray<NSString *> *rowCells = SplitTableRowCells(lines[i]);
          if (!rowCells.count) break;
          NSMutableArray<NSString *> *padded = [NSMutableArray arrayWithCapacity:colCount];
          for (NSUInteger c = 0; c < colCount; ++c) {
            [padded addObject:(c < rowCells.count ? rowCells[c] : @"")];
          }
          [rows addObject:padded];
          ++i;
        }
        SlateChatMarkdownBlock *b = [[SlateChatMarkdownBlock alloc] init];
        b.type = SlateChatBlockTypeTable;
        b.tableHeaders = headers;
        b.tableAlignments = normAligns;
        b.tableRows = rows;
        b.text = @"";
        [blocks addObject:b];
        continue;
      }
    }

    // 4. Horizontal rule (---, ***, ___)
    if (IsHorizontalRuleLine(trimmed)) {
      flushProse();
      SlateChatMarkdownBlock *b = [[SlateChatMarkdownBlock alloc] init];
      b.type = SlateChatBlockTypeDivider;
      b.text = @"";
      [blocks addObject:b];
      ++i;
      continue;
    }

    // 5. Blockquote / Semantic Callout (> ...)
    if ([trimmed hasPrefix:@">"]) {
      flushProse();
      NSMutableArray<NSString *> *qLines = [NSMutableArray array];
      while (i < lines.count) {
        NSString *qt = [lines[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (![qt hasPrefix:@">"]) break;
        NSString *body = [qt substringFromIndex:1];
        if ([body hasPrefix:@" "]) body = [body substringFromIndex:1];
        [qLines addObject:body];
        ++i;
      }
      SlateChatCalloutKind kind = SlateChatCalloutKindNone;
      if (qLines.count) {
        NSString *rem = nil;
        kind = ParseCalloutHeader(qLines.firstObject, &rem);
        if (kind != SlateChatCalloutKindNone) {
          if (rem.length) qLines[0] = rem;
          else [qLines removeObjectAtIndex:0];
        }
      }
      SlateChatMarkdownBlock *b = [[SlateChatMarkdownBlock alloc] init];
      b.type = SlateChatBlockTypeQuote;
      b.calloutKind = kind;
      b.text = [qLines componentsJoinedByString:@"\n"];
      if (b.text.length || kind != SlateChatCalloutKindNone) [blocks addObject:b];
      continue;
    }

    [proseLines addObject:raw];
    ++i;
  }

  flushProse();
  return blocks;
}

NSAttributedString *SlateChatRenderProseAttributed(NSString *markdown, BOOL dark, NSColor *accentColor) {
  if (!markdown.length) return [[NSAttributedString alloc] initWithString:@""];
  NSColor *fg = dark ? [NSColor colorWithWhite:0.93 alpha:1.0] : [NSColor colorWithWhite:0.11 alpha:1.0];
  NSColor *muted = dark ? [NSColor colorWithWhite:0.56 alpha:1.0] : [NSColor colorWithWhite:0.44 alpha:1.0];
  NSColor *tint = accentColor ?: NSColor.linkColor;
  NSFont *bodyFont = [NSFont systemFontOfSize:13.5 weight:NSFontWeightRegular];

  NSMutableParagraphStyle *bodyPS = [[NSMutableParagraphStyle alloc] init];
  bodyPS.lineSpacing = 4.0;
  bodyPS.paragraphSpacing = 7.0;

  static NSRegularExpression *reNumbered = nil;
  static NSRegularExpression *reHeading = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    reNumbered = [NSRegularExpression regularExpressionWithPattern:@"^(\\d{1,3})\\.\\s+(.*)$" options:0 error:nil];
    reHeading = [NSRegularExpression regularExpressionWithPattern:@"^(#{1,4})\\s+(.*)$" options:0 error:nil];
  });

  NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
  NSArray<NSString *> *lines = [markdown componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
  BOOL prevBlank = YES;

  for (NSUInteger i = 0; i < lines.count; ++i) {
    NSString *raw = lines[i];
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];

    if (!trimmed.length) {
      prevBlank = YES;
      continue;
    }
    if (out.length > 0) {
      [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
    }

    // Leading spaces determine list nesting level
    NSUInteger leadingSpaces = 0;
    while (leadingSpaces < raw.length && ([raw characterAtIndex:leadingSpaces] == ' ' || [raw characterAtIndex:leadingSpaces] == '\t')) {
      leadingSpaces += ([raw characterAtIndex:leadingSpaces] == '\t') ? 2 : 1;
    }
    const NSUInteger nestLevel = MIN((NSUInteger)3, leadingSpaces / 2);

    // 1. Headings (# .. ####)
    NSTextCheckingResult *hm = reHeading ? [reHeading firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)] : nil;
    if (hm) {
      NSUInteger level = [hm rangeAtIndex:1].length;
      NSString *hText = [trimmed substringWithRange:[hm rangeAtIndex:2]];
      CGFloat pt = (level == 1) ? 17.5 : (level == 2 ? 15.5 : (level == 3 ? 14.2 : 13.5));
      NSFontWeight wt = (level == 1) ? NSFontWeightBold : NSFontWeightSemibold;
      NSMutableParagraphStyle *hps = [[NSMutableParagraphStyle alloc] init];
      hps.paragraphSpacingBefore = (out.length > 0) ? (level <= 2 ? 12.0 : 8.0) : 0.0;
      hps.paragraphSpacing = 4.0;
      hps.lineSpacing = 2.5;
      NSMutableAttributedString *hl = [[NSMutableAttributedString alloc] initWithString:hText attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:pt weight:wt],
        NSForegroundColorAttributeName: fg,
        NSParagraphStyleAttributeName: hps
      }];
      ApplyInlineRichMarkdown(hl, dark, tint, pt);
      [out appendAttributedString:hl];
      prevBlank = NO;
      continue;
    }

    // 2. Task checklist items (- [x] / - [ ])
    if (([trimmed hasPrefix:@"- [x] "] || [trimmed hasPrefix:@"- [X] "] || [trimmed hasPrefix:@"* [x] "] ||
         [trimmed hasPrefix:@"- [ ] "] || [trimmed hasPrefix:@"* [ ] "])) {
      BOOL checked = ([trimmed characterAtIndex:3] == 'x' || [trimmed characterAtIndex:3] == 'X');
      NSString *itemBody = [trimmed substringFromIndex:6];
      CGFloat indent = 4.0 + nestLevel * 16.0;
      NSMutableParagraphStyle *cps = [[NSMutableParagraphStyle alloc] init];
      cps.firstLineHeadIndent = indent;
      cps.headIndent = indent + 18.0;
      cps.lineSpacing = 3.2;
      cps.paragraphSpacing = 4.0;

      NSMutableAttributedString *cl = [[NSMutableAttributedString alloc] init];
      NSString *glyph = checked ? @"☑  " : @"☐  ";
      NSColor *glyphColor = checked ? tint : muted;
      [cl appendAttributedString:[[NSAttributedString alloc] initWithString:glyph attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:13.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: glyphColor,
        NSParagraphStyleAttributeName: cps
      }]];
      NSMutableAttributedString *bodyAttr = [[NSMutableAttributedString alloc] initWithString:itemBody attributes:@{
        NSFontAttributeName: bodyFont,
        NSForegroundColorAttributeName: checked ? muted : fg,
        NSParagraphStyleAttributeName: cps
      }];
      if (checked) {
        [bodyAttr addAttribute:NSStrikethroughStyleAttributeName value:@(NSUnderlineStyleSingle) range:NSMakeRange(0, bodyAttr.length)];
      }
      ApplyInlineRichMarkdown(bodyAttr, dark, tint, 13.5);
      [cl appendAttributedString:bodyAttr];
      [out appendAttributedString:cl];
      prevBlank = NO;
      continue;
    }

    // 3. Bullet items (- / * / +)
    if ([trimmed hasPrefix:@"- "] || [trimmed hasPrefix:@"* "] || [trimmed hasPrefix:@"+ "]) {
      NSString *itemBody = [trimmed substringFromIndex:2];
      NSString *bulletGlyph = (nestLevel == 0) ? @"•  " : (nestLevel == 1 ? @"◦  " : @"▪  ");
      CGFloat indent = 4.0 + nestLevel * 16.0;
      NSMutableParagraphStyle *lps = [[NSMutableParagraphStyle alloc] init];
      lps.firstLineHeadIndent = indent;
      lps.headIndent = indent + 14.0;
      lps.lineSpacing = 3.2;
      lps.paragraphSpacing = 4.0;

      NSMutableAttributedString *ll = [[NSMutableAttributedString alloc] init];
      [ll appendAttributedString:[[NSAttributedString alloc] initWithString:bulletGlyph attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: muted,
        NSParagraphStyleAttributeName: lps
      }]];
      NSMutableAttributedString *bodyAttr = [[NSMutableAttributedString alloc] initWithString:itemBody attributes:@{
        NSFontAttributeName: bodyFont,
        NSForegroundColorAttributeName: fg,
        NSParagraphStyleAttributeName: lps
      }];
      ApplyInlineRichMarkdown(bodyAttr, dark, tint, 13.5);
      [ll appendAttributedString:bodyAttr];
      [out appendAttributedString:ll];
      prevBlank = NO;
      continue;
    }

    // 4. Numbered list items (1. / 2. / ...)
    NSTextCheckingResult *nm = reNumbered ? [reNumbered firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)] : nil;
    if (nm) {
      NSString *numPrefix = [[trimmed substringWithRange:[nm rangeAtIndex:1]] stringByAppendingString:@".  "];
      NSString *itemBody = [trimmed substringWithRange:[nm rangeAtIndex:2]];
      CGFloat indent = 2.0 + nestLevel * 16.0;
      NSMutableParagraphStyle *nps = [[NSMutableParagraphStyle alloc] init];
      nps.firstLineHeadIndent = indent;
      nps.headIndent = indent + 20.0;
      nps.lineSpacing = 3.2;
      nps.paragraphSpacing = 4.5;

      NSMutableAttributedString *nl = [[NSMutableAttributedString alloc] init];
      [nl appendAttributedString:[[NSAttributedString alloc] initWithString:numPrefix attributes:@{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: muted,
        NSParagraphStyleAttributeName: nps
      }]];
      NSMutableAttributedString *bodyAttr = [[NSMutableAttributedString alloc] initWithString:itemBody attributes:@{
        NSFontAttributeName: bodyFont,
        NSForegroundColorAttributeName: fg,
        NSParagraphStyleAttributeName: nps
      }];
      ApplyInlineRichMarkdown(bodyAttr, dark, tint, 13.5);
      [nl appendAttributedString:bodyAttr];
      [out appendAttributedString:nl];
      prevBlank = NO;
      continue;
    }

    // 5. Standard editorial paragraph
    NSMutableParagraphStyle *ps = [bodyPS mutableCopy];
    if (prevBlank && out.length > 0) {
      ps.paragraphSpacingBefore = 3.0;
    }
    NSMutableAttributedString *pl = [[NSMutableAttributedString alloc] initWithString:trimmed attributes:@{
      NSFontAttributeName: bodyFont,
      NSForegroundColorAttributeName: fg,
      NSParagraphStyleAttributeName: ps
    }];
    ApplyInlineRichMarkdown(pl, dark, tint, 13.5);
    [out appendAttributedString:pl];
    prevBlank = NO;
  }

  return out;
}

// MARK: - Small Reusable Pill Copy Button for Tables & Code Cards

@interface SlateChatMiniCopyButton : NSButton
@property (nonatomic, assign) BOOL darkSurface;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL copiedFlash;
@property (nonatomic, copy) NSString *idleLabel;
- (void)syncLook;
- (void)flashCopied;
@end

@implementation SlateChatMiniCopyButton {
  NSTrackingArea *_track;
}
- (instancetype)initWithTitle:(NSString *)title target:(id)target action:(SEL)action {
  if (self = [super initWithFrame:NSZeroRect]) {
    self.idleLabel = title ?: @"Copy";
    self.bordered = NO;
    self.bezelStyle = NSBezelStyleRegularSquare;
    self.imagePosition = NSImageLeft;
    self.imageHugsTitle = YES;
    self.target = target;
    self.action = action;
    self.refusesFirstResponder = YES;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6.0;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
  }
  return self;
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_track) [self removeTrackingArea:_track];
  _track = [[NSTrackingArea alloc] initWithRect:self.bounds
                                        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                          owner:self
                                       userInfo:nil];
  [self addTrackingArea:_track];
}
- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self syncLook]; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; [self syncLook]; }
- (void)flashCopied {
  self.copiedFlash = YES;
  [self syncLook];
  __weak SlateChatMiniCopyButton *weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    SlateChatMiniCopyButton *s = weakSelf;
    if (!s) return;
    s.copiedFlash = NO;
    [s syncLook];
  });
}
- (void)syncLook {
  NSColor *ink = self.darkSurface ? NSColor.whiteColor : NSColor.blackColor;
  NSColor *fg = self.copiedFlash
      ? (self.darkSurface ? [NSColor colorWithCalibratedRed:0.35 green:0.86 blue:0.58 alpha:1.0]
                          : [NSColor colorWithCalibratedRed:0.10 green:0.56 blue:0.32 alpha:1.0])
      : [ink colorWithAlphaComponent:(self.hovered ? 0.88 : 0.56)];
  self.layer.backgroundColor = [ink colorWithAlphaComponent:(self.hovered ? (self.darkSurface ? 0.11 : 0.07) : 0.0)].CGColor;
  NSString *sym = self.copiedFlash ? @"checkmark" : @"doc.on.doc";
  NSImage *img = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:self.idleLabel]
                  imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10.0 weight:NSFontWeightMedium]];
  [img setTemplate:YES];
  self.image = img;
  self.contentTintColor = fg;
  NSString *label = self.copiedFlash ? @"Copied" : self.idleLabel;
  self.attributedTitle = [[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:label] attributes:@{
    NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium],
    NSForegroundColorAttributeName: fg
  }];
}
@end

// MARK: - Base Rich Block View

@interface SlateChatRichBlockView ()
@property (nonatomic, strong, readwrite) SlateChatMarkdownBlock *block;
@end

@implementation SlateChatRichBlockView
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithFrame:NSZeroRect]) {
    self.block = block;
    self.wantsLayer = YES;
  }
  return self;
}
- (void)updateWithBlock:(SlateChatMarkdownBlock *)block {
  self.block = block;
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  (void)width; (void)dark; (void)accent;
  return 0.0;
}
@end

// MARK: - 1. Prose Block View

@interface SlateChatProseBlockView : SlateChatRichBlockView <NSTextViewDelegate>
@property (nonatomic, strong) NSTextView *textView;
@property (nonatomic, copy, nullable) NSString *renderedText;
@property (nonatomic, assign) BOOL renderedDark;
@property (nonatomic, strong, nullable) NSColor *renderedAccent;
@end

@implementation SlateChatProseBlockView
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithBlock:block]) {
    self.textView = MakeReadOnlyTextView(self, 2.0);
    [self addSubview:self.textView];
  }
  return self;
}
- (BOOL)textView:(NSTextView *)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex {
  (void)textView; (void)charIndex;
  NSString *urlStr = [link isKindOfClass:NSURL.class] ? [(NSURL *)link absoluteString] : ([link isKindOfClass:NSString.class] ? (NSString *)link : nil);
  if (urlStr.length && self.onOpenURL) {
    self.onOpenURL(urlStr);
    return YES;
  }
  return NO;
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  NSString *src = self.block.text ?: @"";
  if (![src isEqualToString:self.renderedText ?: @""] || self.renderedDark != dark || self.renderedAccent != accent) {
    self.renderedText = src;
    self.renderedDark = dark;
    self.renderedAccent = accent;
    [self.textView.textStorage setAttributedString:SlateChatRenderProseAttributed(src, dark, accent)];
  }
  // Offset by lineFragmentPadding (2pt) so visual left edge aligns cleanly with card edges.
  const CGFloat tvW = MAX(80.0, width + 4.0);
  self.textView.textContainer.containerSize = NSMakeSize(tvW, CGFLOAT_MAX);
  self.textView.frame = NSMakeRect(-2.0, 0.0, tvW, 10000.0);
  [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
  NSRect used = [self.textView.layoutManager usedRectForTextContainer:self.textView.textContainer];
  const CGFloat h = MAX(18.0, ceil(used.size.height) + 2.0);
  self.textView.frame = NSMakeRect(-2.0, 0.0, tvW, h);
  self.frame = NSMakeRect(0.0, 0.0, width, h);
  return h;
}
@end

// MARK: - 2. Native Table Card View (Real Columns, Header, Zebra Rows, Hairlines, Copy TSV)

@interface SlateChatTableGridView : NSView
@property (nonatomic, assign) BOOL darkSurface;
@property (nonatomic, copy) NSArray<NSNumber *> *colWidths;
@property (nonatomic, copy) NSArray<NSNumber *> *rowHeights;
@end

@implementation SlateChatTableGridView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
  (void)dirtyRect;
  CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
  if (!ctx || !self.colWidths.count || !self.rowHeights.count) return;

  const CGFloat totalW = NSWidth(self.bounds);
  const CGFloat totalH = NSHeight(self.bounds);

  // Header background fill
  const CGFloat headerH = self.rowHeights.firstObject.doubleValue;
  NSColor *headerFill = self.darkSurface
      ? [NSColor colorWithWhite:1.0 alpha:0.068]
      : [NSColor colorWithWhite:0.0 alpha:0.048];
  [headerFill setFill];
  NSRectFill(NSMakeRect(0.0, 0.0, totalW, headerH));

  // Alternating subtle zebra striping on body rows
  NSColor *zebraFill = self.darkSurface
      ? [NSColor colorWithWhite:1.0 alpha:0.022]
      : [NSColor colorWithWhite:0.0 alpha:0.017];
  CGFloat y = headerH;
  for (NSUInteger r = 1; r < self.rowHeights.count; ++r) {
    CGFloat rh = self.rowHeights[r].doubleValue;
    if (r % 2 == 0) {
      [zebraFill setFill];
      NSRectFill(NSMakeRect(0.0, y, totalW, rh));
    }
    y += rh;
  }

  // Subtle vertical column hairlines
  NSColor *vLine = self.darkSurface
      ? [NSColor colorWithWhite:1.0 alpha:0.06]
      : [NSColor colorWithWhite:0.0 alpha:0.055];
  [vLine setFill];
  CGFloat x = 0.0;
  for (NSUInteger c = 0; c + 1 < self.colWidths.count; ++c) {
    x += self.colWidths[c].doubleValue;
    NSRectFill(NSMakeRect(round(x), 0.0, 0.5, totalH));
  }

  // Header bottom border (crisp 1pt) + body horizontal row hairlines (0.5pt)
  NSColor *headerBorder = self.darkSurface
      ? [NSColor colorWithWhite:1.0 alpha:0.15]
      : [NSColor colorWithWhite:0.0 alpha:0.12];
  [headerBorder setFill];
  NSRectFill(NSMakeRect(0.0, round(headerH) - 1.0, totalW, 1.0));

  NSColor *rowBorder = self.darkSurface
      ? [NSColor colorWithWhite:1.0 alpha:0.075]
      : [NSColor colorWithWhite:0.0 alpha:0.07];
  [rowBorder setFill];
  y = headerH;
  for (NSUInteger r = 1; r + 1 < self.rowHeights.count; ++r) {
    y += self.rowHeights[r].doubleValue;
    NSRectFill(NSMakeRect(0.0, round(y) - 0.5, totalW, 0.5));
  }
}
@end

@interface SlateChatTableBlockView : SlateChatRichBlockView <NSTextViewDelegate>
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) SlateChatTableGridView *gridView;
@property (nonatomic, strong) SlateChatMiniCopyButton *clipboardBtn;
@property (nonatomic, strong) NSMutableArray<NSTextView *> *cellViews;
@property (nonatomic, strong) NSMutableArray<NSAttributedString *> *cellAttrs;
@property (nonatomic, assign) NSUInteger builtRows;
@property (nonatomic, assign) NSUInteger builtCols;
@property (nonatomic, assign) BOOL builtDark;
@property (nonatomic, strong, nullable) NSColor *builtAccent;
@property (nonatomic, copy, nullable) NSString *builtSignature;
@end

@implementation SlateChatTableBlockView
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithBlock:block]) {
    self.cellViews = [NSMutableArray array];
    self.cellAttrs = [NSMutableArray array];
    self.layer.cornerRadius = 11.0;
    self.layer.borderWidth = 1.0;
    self.layer.masksToBounds = YES;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

    self.scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.scrollView.drawsBackground = NO;
    self.scrollView.borderType = NSNoBorder;
    self.scrollView.hasVerticalScroller = NO;
    self.scrollView.hasHorizontalScroller = YES;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.scrollerStyle = NSScrollerStyleOverlay;

    self.gridView = [[SlateChatTableGridView alloc] initWithFrame:NSZeroRect];
    self.scrollView.documentView = self.gridView;
    [self addSubview:self.scrollView];

    self.clipboardBtn = [[SlateChatMiniCopyButton alloc] initWithTitle:@"Copy" target:self action:@selector(copyTableClicked:)];
    [self addSubview:self.clipboardBtn];
  }
  return self;
}
- (BOOL)textView:(NSTextView *)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex {
  (void)textView; (void)charIndex;
  NSString *urlStr = [link isKindOfClass:NSURL.class] ? [(NSURL *)link absoluteString] : ([link isKindOfClass:NSString.class] ? (NSString *)link : nil);
  if (urlStr.length && self.onOpenURL) {
    self.onOpenURL(urlStr);
    return YES;
  }
  return NO;
}
- (void)copyTableClicked:(id)sender {
  (void)sender;
  NSMutableArray<NSString *> *tsvLines = [NSMutableArray array];
  if (self.block.tableHeaders.count) {
    [tsvLines addObject:[self.block.tableHeaders componentsJoinedByString:@"\t"]];
  }
  for (NSArray<NSString *> *row in self.block.tableRows) {
    [tsvLines addObject:[row componentsJoinedByString:@"\t"]];
  }
  NSString *tsv = [tsvLines componentsJoinedByString:@"\n"];
  if (tsv.length) {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:tsv forType:NSPasteboardTypeString];
    [self.clipboardBtn flashCopied];
    if (self.onCopyText) self.onCopyText(tsv);
  }
}
- (NSString *)tableContentSignature {
  NSMutableString *sig = [NSMutableString string];
  for (NSString *h in self.block.tableHeaders) { [sig appendString:h]; [sig appendString:@"\x1F"]; }
  [sig appendString:@"\x1E"];
  for (NSArray<NSString *> *r in self.block.tableRows) {
    for (NSString *c in r) { [sig appendString:c]; [sig appendString:@"\x1F"]; }
    [sig appendString:@"\x1E"];
  }
  return sig;
}
- (void)rebuildCellsIfNeededDark:(BOOL)dark accent:(NSColor *)accent {
  NSString *sig = [self tableContentSignature];
  if ([sig isEqualToString:self.builtSignature ?: @""] && self.builtDark == dark && self.builtAccent == accent) {
    return;
  }
  self.builtSignature = sig;
  self.builtDark = dark;
  self.builtAccent = accent;

  NSArray<NSString *> *headers = self.block.tableHeaders ?: @[];
  NSArray<NSArray<NSString *> *> *rows = self.block.tableRows ?: @[];
  NSArray<NSNumber *> *aligns = self.block.tableAlignments ?: @[];
  const NSUInteger cols = headers.count;
  const NSUInteger totalRows = 1 + rows.count;
  const NSUInteger totalCells = totalRows * cols;

  while (self.cellViews.count < totalCells) {
    NSTextView *tv = MakeReadOnlyTextView(self, 0.0);
    [self.gridView addSubview:tv];
    [self.cellViews addObject:tv];
  }
  while (self.cellViews.count > totalCells) {
    NSTextView *tv = self.cellViews.lastObject;
    [tv removeFromSuperview];
    [self.cellViews removeLastObject];
  }
  [self.cellAttrs removeAllObjects];

  NSColor *headerFg = dark ? [NSColor colorWithWhite:0.95 alpha:1.0] : [NSColor colorWithWhite:0.10 alpha:1.0];
  NSColor *bodyFg = dark ? [NSColor colorWithWhite:0.88 alpha:1.0] : [NSColor colorWithWhite:0.16 alpha:1.0];
  NSFont *headerFont = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
  NSFont *bodyFont = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];

  for (NSUInteger r = 0; r < totalRows; ++r) {
    const BOOL isHeader = (r == 0);
    NSArray<NSString *> *sourceRow = isHeader ? headers : rows[r - 1];
    for (NSUInteger c = 0; c < cols; ++c) {
      NSString *rawCell = (c < sourceRow.count) ? sourceRow[c] : @"";
      NSTextAlignment al = (c < aligns.count) ? (NSTextAlignment)aligns[c].integerValue : NSTextAlignmentLeft;
      NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
      ps.alignment = al;
      ps.lineSpacing = 2.5;
      NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:rawCell attributes:@{
        NSFontAttributeName: isHeader ? headerFont : bodyFont,
        NSForegroundColorAttributeName: isHeader ? headerFg : bodyFg,
        NSParagraphStyleAttributeName: ps
      }];
      ApplyInlineRichMarkdown(attr, dark, accent, isHeader ? 12.0 : 12.5);
      NSUInteger idx = r * cols + c;
      [self.cellViews[idx].textStorage setAttributedString:attr];
      [self.cellAttrs addObject:attr];
    }
  }
  self.builtRows = totalRows;
  self.builtCols = cols;
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  [self rebuildCellsIfNeededDark:dark accent:accent];
  const NSUInteger cols = self.builtCols;
  const NSUInteger totalRows = self.builtRows;
  if (cols == 0 || totalRows == 0) {
    self.frame = NSMakeRect(0, 0, width, 0);
    return 0.0;
  }

  self.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.032] : [NSColor colorWithWhite:0.0 alpha:0.018]).CGColor;
  self.layer.borderColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.12] : [NSColor colorWithWhite:0.0 alpha:0.10]).CGColor;
  self.gridView.darkSurface = dark;
  self.clipboardBtn.darkSurface = dark;
  [self.clipboardBtn syncLook];

  const CGFloat padX = 12.0;
  const CGFloat padY = 8.0;
  const CGFloat innerCardW = MAX(140.0, width - 2.0);

  // 1. Measure ideal single-line width per column
  NSMutableArray<NSNumber *> *ideal = [NSMutableArray arrayWithCapacity:cols];
  CGFloat sumIdeal = 0.0;
  for (NSUInteger c = 0; c < cols; ++c) {
    CGFloat maxW = 64.0;
    for (NSUInteger r = 0; r < totalRows; ++r) {
      NSAttributedString *attr = self.cellAttrs[r * cols + c];
      CGFloat singleW = ceil([attr size].width) + padX * 2.0 + 4.0;
      // Reserve extra right padding on top-right header cell for the Copy pill
      if (r == 0 && c + 1 == cols) singleW += 58.0;
      if (singleW > maxW) maxW = singleW;
    }
    maxW = MIN(maxW, 280.0);
    [ideal addObject:@(maxW)];
    sumIdeal += maxW;
  }

  // 2. Fit comfortably to card width when <= 5 columns; allow horizontal scroll cleanly if many wide columns
  NSMutableArray<NSNumber *> *colWidths = [NSMutableArray arrayWithCapacity:cols];
  const CGFloat minComfortW = 92.0;
  CGFloat gridW = innerCardW;
  if (sumIdeal <= innerCardW) {
    // Expand proportionally so the table fills the column cleanly
    CGFloat extra = innerCardW - sumIdeal;
    CGFloat used = 0.0;
    for (NSUInteger c = 0; c < cols; ++c) {
      CGFloat w = (c + 1 == cols) ? (innerCardW - used) : floor(ideal[c].doubleValue + extra * (ideal[c].doubleValue / MAX(1.0, sumIdeal)));
      [colWidths addObject:@(w)];
      used += w;
    }
  } else if (cols * minComfortW <= innerCardW) {
    // Shrink proportionally above minComfortW so cells wrap smoothly without horizontal scrolling
    CGFloat flexRoom = innerCardW - cols * minComfortW;
    CGFloat excessSum = 0.0;
    for (NSUInteger c = 0; c < cols; ++c) excessSum += MAX(0.0, ideal[c].doubleValue - minComfortW);
    CGFloat used = 0.0;
    for (NSUInteger c = 0; c < cols; ++c) {
      CGFloat ex = MAX(0.0, ideal[c].doubleValue - minComfortW);
      CGFloat w = (c + 1 == cols) ? (innerCardW - used) : floor(minComfortW + (excessSum > 0.0 ? flexRoom * (ex / excessSum) : 0.0));
      [colWidths addObject:@(w)];
      used += w;
    }
  } else {
    // Wide multi-column table: give every column comfortable width inside horizontal scroll
    gridW = 0.0;
    for (NSUInteger c = 0; c < cols; ++c) {
      CGFloat w = MAX(108.0, MIN(220.0, ideal[c].doubleValue));
      [colWidths addObject:@(w)];
      gridW += w;
    }
  }

  // 3. Measure wrapped row heights and position each cell text view
  NSMutableArray<NSNumber *> *rowHeights = [NSMutableArray arrayWithCapacity:totalRows];
  NSMutableArray<NSNumber *> *cellTextHeights = [NSMutableArray arrayWithCapacity:totalRows * cols];
  CGFloat totalH = 0.0;

  for (NSUInteger r = 0; r < totalRows; ++r) {
    CGFloat maxRowH = (r == 0) ? 34.0 : 32.0;
    for (NSUInteger c = 0; c < cols; ++c) {
      NSUInteger idx = r * cols + c;
      NSTextView *tv = self.cellViews[idx];
      CGFloat rightExtra = (r == 0 && c + 1 == cols) ? 56.0 : 0.0;
      CGFloat textW = MAX(32.0, colWidths[c].doubleValue - padX * 2.0 - rightExtra);
      tv.textContainer.containerSize = NSMakeSize(textW, CGFLOAT_MAX);
      tv.frame = NSMakeRect(0, 0, textW, 10000.0);
      [tv.layoutManager ensureLayoutForTextContainer:tv.textContainer];
      NSRect used = [tv.layoutManager usedRectForTextContainer:tv.textContainer];
      CGFloat th = MAX(16.0, ceil(used.size.height));
      [cellTextHeights addObject:@(th)];
      CGFloat cellH = th + padY * 2.0;
      if (cellH > maxRowH) maxRowH = cellH;
    }
    [rowHeights addObject:@(maxRowH)];
    totalH += maxRowH;
  }

  CGFloat y = 0.0;
  for (NSUInteger r = 0; r < totalRows; ++r) {
    CGFloat rh = rowHeights[r].doubleValue;
    CGFloat x = 0.0;
    for (NSUInteger c = 0; c < cols; ++c) {
      NSUInteger idx = r * cols + c;
      CGFloat cw = colWidths[c].doubleValue;
      CGFloat rightExtra = (r == 0 && c + 1 == cols) ? 56.0 : 0.0;
      CGFloat textW = MAX(32.0, cw - padX * 2.0 - rightExtra);
      CGFloat th = cellTextHeights[idx].doubleValue;
      CGFloat ty = y + floor((rh - th) * 0.5);
      self.cellViews[idx].frame = NSMakeRect(x + padX, ty, textW, th);
      x += cw;
    }
    y += rh;
  }

  self.gridView.colWidths = colWidths;
  self.gridView.rowHeights = rowHeights;
  self.gridView.frame = NSMakeRect(0.0, 0.0, gridW, totalH);
  [self.gridView setNeedsDisplay:YES];

  const CGFloat cardH = totalH + 2.0;
  self.scrollView.frame = NSMakeRect(1.0, 1.0, innerCardW, totalH);
  self.clipboardBtn.frame = NSMakeRect(width - 62.0, floor((rowHeights.firstObject.doubleValue - 20.0) * 0.5) + 1.0, 54.0, 20.0);
  self.frame = NSMakeRect(0.0, 0.0, width, cardH);
  return cardH;
}
@end

// MARK: - 3. Polished Code Card View (Header Bar, Syntax Highlighting, Copy Pill)

@interface SlateChatCodeCardView : SlateChatRichBlockView
@property (nonatomic, strong) NSView *headerBar;
@property (nonatomic, strong) NSView *headerDivider;
@property (nonatomic, strong) NSTextField *langLabel;
@property (nonatomic, strong) SlateChatMiniCopyButton *clipboardBtn;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSTextView *codeView;
@property (nonatomic, copy, nullable) NSString *renderedCode;
@property (nonatomic, copy, nullable) NSString *renderedLang;
@property (nonatomic, assign) BOOL renderedDark;
@end

@implementation SlateChatCodeCardView
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithBlock:block]) {
    self.layer.cornerRadius = 11.0;
    self.layer.borderWidth = 1.0;
    self.layer.masksToBounds = YES;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

    self.headerBar = [[NSView alloc] initWithFrame:NSZeroRect];
    self.headerBar.wantsLayer = YES;
    [self addSubview:self.headerBar];

    self.headerDivider = [[NSView alloc] initWithFrame:NSZeroRect];
    self.headerDivider.wantsLayer = YES;
    [self addSubview:self.headerDivider];

    self.langLabel = [NSTextField labelWithString:@"Code"];
    self.langLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
    self.langLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:self.langLabel];

    self.clipboardBtn = [[SlateChatMiniCopyButton alloc] initWithTitle:@"Copy" target:self action:@selector(copyCodeClicked:)];
    [self addSubview:self.clipboardBtn];

    self.scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.scrollView.drawsBackground = NO;
    self.scrollView.borderType = NSNoBorder;
    self.scrollView.hasVerticalScroller = NO;
    self.scrollView.hasHorizontalScroller = YES;
    self.scrollView.autohidesScrollers = YES;
    self.scrollView.scrollerStyle = NSScrollerStyleOverlay;

    self.codeView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 240, 24)];
    self.codeView.editable = NO;
    self.codeView.selectable = YES;
    self.codeView.drawsBackground = NO;
    self.codeView.textContainerInset = NSMakeSize(12.0, 10.0);
    self.codeView.textContainer.lineFragmentPadding = 0.0;
    self.codeView.textContainer.widthTracksTextView = NO;
    self.codeView.textContainer.heightTracksTextView = NO;
    self.codeView.verticallyResizable = NO;
    self.codeView.horizontallyResizable = YES;
    self.codeView.usesFontPanel = NO;
    if (@available(macOS 15.0, *)) self.codeView.writingToolsBehavior = NSWritingToolsBehaviorNone;
    self.scrollView.documentView = self.codeView;
    [self addSubview:self.scrollView];
  }
  return self;
}
- (void)copyCodeClicked:(id)sender {
  (void)sender;
  NSString *code = self.block.text ?: @"";
  if (code.length) {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:code forType:NSPasteboardTypeString];
    [self.clipboardBtn flashCopied];
    if (self.onCopyText) self.onCopyText(code);
  }
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  (void)accent;
  NSString *code = self.block.text ?: @"";
  NSString *lang = self.block.language ?: @"";

  if (![code isEqualToString:self.renderedCode ?: @""] || ![lang isEqualToString:self.renderedLang ?: @""] || self.renderedDark != dark) {
    self.renderedCode = code;
    self.renderedLang = lang;
    self.renderedDark = dark;
    self.langLabel.stringValue = PrettyLanguageDisplayName(lang);
    [self.codeView.textStorage setAttributedString:HighlightCodeAttributed(code, lang, dark)];
  }

  self.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.042] : [NSColor colorWithWhite:0.0 alpha:0.028]).CGColor;
  self.layer.borderColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.11] : [NSColor colorWithWhite:0.0 alpha:0.09]).CGColor;
  self.headerBar.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.032] : [NSColor colorWithWhite:0.0 alpha:0.026]).CGColor;
  self.headerDivider.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.085] : [NSColor colorWithWhite:0.0 alpha:0.075]).CGColor;
  self.langLabel.textColor = dark ? [NSColor colorWithWhite:0.62 alpha:1.0] : [NSColor colorWithWhite:0.42 alpha:1.0];
  self.clipboardBtn.darkSurface = dark;
  [self.clipboardBtn syncLook];

  const CGFloat headerH = 30.0;
  self.headerBar.frame = NSMakeRect(0.0, 0.0, width, headerH);
  self.headerDivider.frame = NSMakeRect(0.0, headerH - 0.5, width, 0.5);
  self.langLabel.frame = NSMakeRect(12.0, 7.0, MAX(60.0, width - 84.0), 16.0);
  self.clipboardBtn.frame = NSMakeRect(width - 64.0, 5.0, 56.0, 20.0);

  // Measure unconstrained width so code scrolls cleanly horizontally instead of ugly wrapping
  self.codeView.textContainer.containerSize = NSMakeSize(100000.0, CGFLOAT_MAX);
  self.codeView.frame = NSMakeRect(0.0, 0.0, 100000.0, 10000.0);
  [self.codeView.layoutManager ensureLayoutForTextContainer:self.codeView.textContainer];
  NSRect used = [self.codeView.layoutManager usedRectForTextContainer:self.codeView.textContainer];

  const CGFloat innerW = MAX(100.0, width - 2.0);
  const CGFloat contentW = MAX(innerW, ceil(used.size.width) + 26.0);
  const CGFloat contentH = MAX(36.0, ceil(used.size.height) + 22.0);

  self.codeView.frame = NSMakeRect(0.0, 0.0, contentW, contentH);
  self.scrollView.frame = NSMakeRect(1.0, headerH, innerW, contentH);
  const CGFloat totalH = headerH + contentH + 1.0;
  self.frame = NSMakeRect(0.0, 0.0, width, totalH);
  return totalH;
}
@end

// MARK: - 4. Blockquote & Semantic Callout Card View

@interface SlateChatQuoteCardView : SlateChatRichBlockView <NSTextViewDelegate>
@property (nonatomic, strong) NSView *accentBar;
@property (nonatomic, strong) NSImageView *calloutIcon;
@property (nonatomic, strong) NSTextField *calloutTitle;
@property (nonatomic, strong) NSTextView *bodyView;
@property (nonatomic, copy, nullable) NSString *renderedText;
@property (nonatomic, assign) SlateChatCalloutKind renderedKind;
@property (nonatomic, assign) BOOL renderedDark;
@property (nonatomic, strong, nullable) NSColor *renderedAccent;
@end

@implementation SlateChatQuoteCardView
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithBlock:block]) {
    self.layer.cornerRadius = 9.0;
    self.layer.masksToBounds = YES;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

    self.accentBar = [[NSView alloc] initWithFrame:NSZeroRect];
    self.accentBar.wantsLayer = YES;
    self.accentBar.layer.cornerRadius = 1.5;
    [self addSubview:self.accentBar];

    self.calloutIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.calloutIcon.imageScaling = NSImageScaleProportionallyDown;
    self.calloutIcon.hidden = YES;
    [self addSubview:self.calloutIcon];

    self.calloutTitle = [NSTextField labelWithString:@""];
    self.calloutTitle.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
    self.calloutTitle.hidden = YES;
    [self addSubview:self.calloutTitle];

    self.bodyView = MakeReadOnlyTextView(self, 2.0);
    [self addSubview:self.bodyView];
  }
  return self;
}
- (BOOL)textView:(NSTextView *)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex {
  (void)textView; (void)charIndex;
  NSString *urlStr = [link isKindOfClass:NSURL.class] ? [(NSURL *)link absoluteString] : ([link isKindOfClass:NSString.class] ? (NSString *)link : nil);
  if (urlStr.length && self.onOpenURL) {
    self.onOpenURL(urlStr);
    return YES;
  }
  return NO;
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  const SlateChatCalloutKind kind = self.block.calloutKind;
  NSColor *barColor = nil;
  NSString *titleStr = nil;
  NSString *symbolName = nil;

  switch (kind) {
    case SlateChatCalloutKindNote:
      barColor = dark ? [NSColor colorWithCalibratedRed:0.38 green:0.68 blue:1.0 alpha:1.0] : [NSColor colorWithCalibratedRed:0.12 green:0.44 blue:0.86 alpha:1.0];
      titleStr = @"Note"; symbolName = @"info.circle.fill"; break;
    case SlateChatCalloutKindTip:
      barColor = dark ? [NSColor colorWithCalibratedRed:0.32 green:0.84 blue:0.56 alpha:1.0] : [NSColor colorWithCalibratedRed:0.10 green:0.58 blue:0.34 alpha:1.0];
      titleStr = @"Tip"; symbolName = @"lightbulb.fill"; break;
    case SlateChatCalloutKindImportant:
      barColor = dark ? [NSColor colorWithCalibratedRed:0.74 green:0.56 blue:1.0 alpha:1.0] : [NSColor colorWithCalibratedRed:0.48 green:0.24 blue:0.84 alpha:1.0];
      titleStr = @"Important"; symbolName = @"exclamationmark.bubble.fill"; break;
    case SlateChatCalloutKindWarning:
      barColor = dark ? [NSColor colorWithCalibratedRed:0.99 green:0.74 blue:0.30 alpha:1.0] : [NSColor colorWithCalibratedRed:0.78 green:0.48 blue:0.04 alpha:1.0];
      titleStr = @"Warning"; symbolName = @"exclamationmark.triangle.fill"; break;
    case SlateChatCalloutKindCaution:
      barColor = dark ? [NSColor colorWithCalibratedRed:1.0 green:0.44 blue:0.42 alpha:1.0] : [NSColor colorWithCalibratedRed:0.82 green:0.18 blue:0.18 alpha:1.0];
      titleStr = @"Caution"; symbolName = @"octagon.fill"; break;
    default:
      barColor = dark ? [NSColor colorWithWhite:1.0 alpha:0.32] : [NSColor colorWithWhite:0.0 alpha:0.25];
      break;
  }

  self.layer.backgroundColor = (kind != SlateChatCalloutKindNone)
      ? [barColor colorWithAlphaComponent:dark ? 0.11 : 0.08].CGColor
      : (dark ? [NSColor colorWithWhite:1.0 alpha:0.036] : [NSColor colorWithWhite:0.0 alpha:0.028]).CGColor;
  self.accentBar.layer.backgroundColor = barColor.CGColor;

  NSString *src = self.block.text ?: @"";
  if (![src isEqualToString:self.renderedText ?: @""] || self.renderedKind != kind || self.renderedDark != dark || self.renderedAccent != accent) {
    self.renderedText = src;
    self.renderedKind = kind;
    self.renderedDark = dark;
    self.renderedAccent = accent;
    NSAttributedString *prose = SlateChatRenderProseAttributed(src, dark, accent);
    if (kind == SlateChatCalloutKindNone && prose.length) {
      NSMutableAttributedString *soft = [prose mutableCopy];
      NSColor *qFg = dark ? [NSColor colorWithWhite:0.82 alpha:1.0] : [NSColor colorWithWhite:0.24 alpha:1.0];
      [soft enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, soft.length) options:0 usingBlock:^(id val, NSRange r, BOOL *stop) {
        (void)stop;
        if (![soft attribute:NSLinkAttributeName atIndex:r.location effectiveRange:nil] && ![soft attribute:NSBackgroundColorAttributeName atIndex:r.location effectiveRange:nil]) {
          [soft addAttribute:NSForegroundColorAttributeName value:qFg range:r];
        }
      }];
      [self.bodyView.textStorage setAttributedString:soft];
    } else {
      [self.bodyView.textStorage setAttributedString:prose];
    }
  }

  CGFloat curY = 9.0;
  const CGFloat leftPad = 15.0;
  const CGFloat rightPad = 12.0;

  if (kind != SlateChatCalloutKindNone) {
    NSImage *icon = [[NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:titleStr]
                     imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12.0 weight:NSFontWeightSemibold]];
    [icon setTemplate:YES];
    self.calloutIcon.image = icon;
    self.calloutIcon.contentTintColor = barColor;
    self.calloutIcon.hidden = NO;
    self.calloutIcon.frame = NSMakeRect(leftPad, curY + 1.0, 14.0, 14.0);

    self.calloutTitle.stringValue = titleStr;
    self.calloutTitle.textColor = barColor;
    self.calloutTitle.hidden = NO;
    self.calloutTitle.frame = NSMakeRect(leftPad + 19.0, curY, MAX(60.0, width - leftPad - 24.0), 16.0);
    curY += 20.0;
  } else {
    self.calloutIcon.hidden = YES;
    self.calloutTitle.hidden = YES;
  }

  const CGFloat textW = MAX(80.0, width - leftPad - rightPad + 4.0);
  if (src.length) {
    self.bodyView.hidden = NO;
    self.bodyView.textContainer.containerSize = NSMakeSize(textW, CGFLOAT_MAX);
    self.bodyView.frame = NSMakeRect(leftPad - 2.0, curY, textW, 10000.0);
    [self.bodyView.layoutManager ensureLayoutForTextContainer:self.bodyView.textContainer];
    NSRect used = [self.bodyView.layoutManager usedRectForTextContainer:self.bodyView.textContainer];
    const CGFloat th = MAX(18.0, ceil(used.size.height) + 2.0);
    self.bodyView.frame = NSMakeRect(leftPad - 2.0, curY, textW, th);
    curY += th;
  } else {
    self.bodyView.hidden = YES;
  }

  const CGFloat totalH = curY + 9.0;
  self.accentBar.frame = NSMakeRect(4.0, 5.0, 3.0, MAX(12.0, totalH - 10.0));
  self.frame = NSMakeRect(0.0, 0.0, width, totalH);
  return totalH;
}
@end

// MARK: - 5. Display Math Formula Card View

@interface SlateChatMathCardView : SlateChatRichBlockView
@property (nonatomic, strong) NSTextView *mathView;
@property (nonatomic, copy, nullable) NSString *renderedText;
@property (nonatomic, assign) BOOL renderedDark;
@end

@implementation SlateChatMathCardView
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithBlock:block]) {
    self.layer.cornerRadius = 9.0;
    self.layer.borderWidth = 0.75;
    if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

    self.mathView = MakeReadOnlyTextView(nil, 4.0);
    [self addSubview:self.mathView];
  }
  return self;
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  (void)accent;
  NSString *src = self.block.text ?: @"";
  if (![src isEqualToString:self.renderedText ?: @""] || self.renderedDark != dark) {
    self.renderedText = src;
    self.renderedDark = dark;
    NSString *pretty = FormatLatexMath(src);
    NSColor *fg = dark ? [NSColor colorWithWhite:0.94 alpha:1.0] : [NSColor colorWithWhite:0.10 alpha:1.0];
    NSFontDescriptor *serifDesc = [[NSFont systemFontOfSize:15.0 weight:NSFontWeightRegular].fontDescriptor
        fontDescriptorWithDesign:NSFontDescriptorSystemDesignSerif];
    NSFont *serif = [NSFont fontWithDescriptor:serifDesc size:15.5] ?: [NSFont systemFontOfSize:15.0];
    NSFont *mathFont = [NSFontManager.sharedFontManager convertFont:serif toHaveTrait:NSItalicFontMask] ?: serif;
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    ps.lineSpacing = 4.0;
    [self.mathView.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:pretty attributes:@{
      NSFontAttributeName: mathFont,
      NSForegroundColorAttributeName: fg,
      NSParagraphStyleAttributeName: ps
    }]];
  }

  self.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.032] : [NSColor colorWithWhite:0.0 alpha:0.022]).CGColor;
  self.layer.borderColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.09] : [NSColor colorWithWhite:0.0 alpha:0.08]).CGColor;

  const CGFloat textW = MAX(80.0, width - 24.0);
  self.mathView.textContainer.containerSize = NSMakeSize(textW, CGFLOAT_MAX);
  self.mathView.frame = NSMakeRect(12.0, 10.0, textW, 10000.0);
  [self.mathView.layoutManager ensureLayoutForTextContainer:self.mathView.textContainer];
  NSRect used = [self.mathView.layoutManager usedRectForTextContainer:self.mathView.textContainer];
  const CGFloat th = MAX(22.0, ceil(used.size.height) + 2.0);
  self.mathView.frame = NSMakeRect(12.0, 10.0, textW, th);
  const CGFloat totalH = th + 20.0;
  self.frame = NSMakeRect(0.0, 0.0, width, totalH);
  return totalH;
}
@end

// MARK: - 6. Horizontal Divider View

@interface SlateChatDividerView : SlateChatRichBlockView
@property (nonatomic, strong) NSView *lineView;
@end

@implementation SlateChatDividerView
- (instancetype)initWithBlock:(SlateChatMarkdownBlock *)block {
  if (self = [super initWithBlock:block]) {
    self.lineView = [[NSView alloc] initWithFrame:NSZeroRect];
    self.lineView.wantsLayer = YES;
    [self addSubview:self.lineView];
  }
  return self;
}
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent {
  (void)accent;
  self.lineView.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.12] : [NSColor colorWithWhite:0.0 alpha:0.10]).CGColor;
  self.lineView.frame = NSMakeRect(0.0, 7.0, width, 1.0);
  self.frame = NSMakeRect(0.0, 0.0, width, 15.0);
  return 15.0;
}
@end

// MARK: - Factory

SlateChatRichBlockView *SlateChatCreateRichBlockView(SlateChatMarkdownBlock *block) {
  switch (block.type) {
    case SlateChatBlockTypeTable: return [[SlateChatTableBlockView alloc] initWithBlock:block];
    case SlateChatBlockTypeCode: return [[SlateChatCodeCardView alloc] initWithBlock:block];
    case SlateChatBlockTypeQuote: return [[SlateChatQuoteCardView alloc] initWithBlock:block];
    case SlateChatBlockTypeMath: return [[SlateChatMathCardView alloc] initWithBlock:block];
    case SlateChatBlockTypeDivider: return [[SlateChatDividerView alloc] initWithBlock:block];
    case SlateChatBlockTypeProse:
    default:
      return [[SlateChatProseBlockView alloc] initWithBlock:block];
  }
}
