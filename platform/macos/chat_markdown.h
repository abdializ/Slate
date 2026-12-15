// File purpose: Declares Slate's native AppKit rich Markdown block parser and component views
// (tables, syntax-highlighted code cards, callouts/blockquotes, math cards, dividers, and rich prose)
// for Slate AI with zero WebKit overhead.

#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SlateChatBlockType) {
  SlateChatBlockTypeProse = 0,
  SlateChatBlockTypeTable = 1,
  SlateChatBlockTypeCode = 2,
  SlateChatBlockTypeQuote = 3,
  SlateChatBlockTypeMath = 4,
  SlateChatBlockTypeDivider = 5
};

typedef NS_ENUM(NSInteger, SlateChatCalloutKind) {
  SlateChatCalloutKindNone = 0,
  SlateChatCalloutKindNote = 1,
  SlateChatCalloutKindTip = 2,
  SlateChatCalloutKindImportant = 3,
  SlateChatCalloutKindWarning = 4,
  SlateChatCalloutKindCaution = 5
};

@interface SlateChatMarkdownBlock : NSObject
@property (nonatomic, assign) SlateChatBlockType type;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy, nullable) NSString *language;                     // Code blocks
@property (nonatomic, assign) SlateChatCalloutKind calloutKind;               // Quote / Callout blocks
@property (nonatomic, copy, nullable) NSArray<NSString *> *tableHeaders;      // Table blocks
@property (nonatomic, copy, nullable) NSArray<NSArray<NSString *> *> *tableRows;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *tableAlignments;   // NSTextAlignment wrapped
@end

/// Parses Markdown into structured native blocks (tables, code cards, quotes/callouts, math, dividers, prose).
FOUNDATION_EXPORT NSArray<SlateChatMarkdownBlock *> *SlateChatParseMarkdownBlocks(NSString * _Nullable markdown);

/// Formats LaTeX math expressions into clean Unicode typography for native AppKit display.
FOUNDATION_EXPORT NSString *SlateChatFormatMathUnicode(NSString * _Nullable rawMath);

/// Renders a prose block (headings, nested lists, checklists, inline bold/italic/code/strikethrough/links/math).
FOUNDATION_EXPORT NSAttributedString *SlateChatRenderProseAttributed(NSString * _Nullable markdown,
                                                                     BOOL dark,
                                                                     NSColor * _Nullable accentColor);

/// Base class for all native Slate AI rich content block views.
@interface SlateChatRichBlockView : NSView
@property (nonatomic, strong, readonly) SlateChatMarkdownBlock *block;
@property (nonatomic, copy, nullable) void (^onOpenURL)(NSString *url);
@property (nonatomic, copy, nullable) void (^onCopyText)(NSString *text);
- (BOOL)isFlipped;
- (void)updateWithBlock:(SlateChatMarkdownBlock *)block;
- (CGFloat)layoutForWidth:(CGFloat)width dark:(BOOL)dark accent:(NSColor *)accent;
@end

/// Creates the appropriate native AppKit view for any parsed Markdown block.
FOUNDATION_EXPORT SlateChatRichBlockView *SlateChatCreateRichBlockView(SlateChatMarkdownBlock *block);

NS_ASSUME_NONNULL_END
