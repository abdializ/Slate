// File purpose: Implements SlateSpaceIconPicker — a native minimalist popover for picking
// a Space's Emoji, SF Symbol, custom image (choose or drag-and-drop), or minimal dot.

#import "platform/macos/space_icon_picker.h"
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

namespace {

struct EmojiEntry {
    NSString* emoji;
    NSString* keywords;
};

struct EmojiCategory {
    NSString* symbol;
    NSString* title;
    NSUInteger startIndex;
};

static NSArray<NSDictionary*>* AllEmojiEntries() {
    static NSArray<NSDictionary*>* entries = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        entries = @[
            // Work & Focus (0..23)
            @{@"e":@"🏠", @"k":@"home house personal living"},
            @{@"e":@"💼", @"k":@"work briefcase office business job"},
            @{@"e":@"💻", @"k":@"laptop computer code dev programming mac"},
            @{@"e":@"🖥️", @"k":@"desktop computer monitor screen setup"},
            @{@"e":@"⚡", @"k":@"bolt lightning fast focus energy power"},
            @{@"e":@"🚀", @"k":@"rocket launch startup space project ship"},
            @{@"e":@"🧠", @"k":@"brain thinking research smart ai mind"},
            @{@"e":@"✨", @"k":@"sparkles magic ai creative focus ideas"},
            @{@"e":@"📚", @"k":@"books study school reading library learning"},
            @{@"e":@"📝", @"k":@"memo notes writing journal docs"},
            @{@"e":@"📁", @"k":@"folder files archive organize project"},
            @{@"e":@"📌", @"k":@"pin important bookmark saved"},
            @{@"e":@"📅", @"k":@"calendar schedule planning events"},
            @{@"e":@"⏰", @"k":@"clock alarm timer schedule focus"},
            @{@"e":@"🔍", @"k":@"search research investigate lens"},
            @{@"e":@"💡", @"k":@"lightbulb idea creative spark"},
            @{@"e":@"🛠️", @"k":@"tools wrench build engineering fix"},
            @{@"e":@"⚙️", @"k":@"gear settings config system"},
            @{@"e":@"📈", @"k":@"chart finance stocks growth analytics"},
            @{@"e":@"💰", @"k":@"money finance budget bank savings"},
            @{@"e":@"🔒", @"k":@"lock security private vault safe"},
            @{@"e":@"🧪", @"k":@"lab experiment science test beta"},
            @{@"e":@"🧭", @"k":@"compass explore browse navigate"},
            @{@"e":@"🎯", @"k":@"target goal focus productivity okr"},

            // Creative & Media (24..47)
            @{@"e":@"🎨", @"k":@"art design palette paint creative"},
            @{@"e":@"🎬", @"k":@"film movie cinema video watch"},
            @{@"e":@"🎵", @"k":@"music note audio songs playlist"},
            @{@"e":@"🎧", @"k":@"headphones music podcast listen audio"},
            @{@"e":@"🎮", @"k":@"game controller gaming play video games"},
            @{@"e":@"📷", @"k":@"camera photo photography pictures"},
            @{@"e":@"📺", @"k":@"tv television stream watch shows"},
            @{@"e":@"🎙️", @"k":@"microphone podcast voice record stream"},
            @{@"e":@"🎸", @"k":@"guitar rock music instrument"},
            @{@"e":@"🎹", @"k":@"piano keyboard music compose"},
            @{@"e":@"📖", @"k":@"book read novel article news"},
            @{@"e":@"📰", @"k":@"newspaper news headlines media press"},
            @{@"e":@"✏️", @"k":@"pencil sketch draw edit write"},
            @{@"e":@"🖌️", @"k":@"paintbrush art design illustrate"},
            @{@"e":@"🧩", @"k":@"puzzle problem extensions logic"},
            @{@"e":@"♟️", @"k":@"chess strategy board game"},
            @{@"e":@"🏆", @"k":@"trophy sports winner award"},
            @{@"e":@"⚽", @"k":@"soccer football sports match"},
            @{@"e":@"🏀", @"k":@"basketball nba sports game"},
            @{@"e":@"🏈", @"k":@"football nfl sports"},
            @{@"e":@"🏋️", @"k":@"gym workout fitness health lift"},
            @{@"e":@"🏃", @"k":@"run running cardio exercise sport"},
            @{@"e":@"🧘", @"k":@"meditate zen calm mindfulness"},
            @{@"e":@"🎲", @"k":@"dice game luck tabletop"},

            // Nature & Travel (48..71)
            @{@"e":@"🌱", @"k":@"seedling plant sprout grow new fresh"},
            @{@"e":@"🌿", @"k":@"leaf herb nature green calm"},
            @{@"e":@"🌲", @"k":@"tree pine forest outdoors"},
            @{@"e":@"🌸", @"k":@"flower blossom cherry spring pink"},
            @{@"e":@"🌊", @"k":@"wave ocean sea water surf"},
            @{@"e":@"⛰️", @"k":@"mountain peak hike outdoors"},
            @{@"e":@"☀️", @"k":@"sun sunny day bright light"},
            @{@"e":@"🌙", @"k":@"moon night dark sleep stars"},
            @{@"e":@"⭐", @"k":@"star favorite highlight top"},
            @{@"e":@"🔥", @"k":@"fire hot lit trending streak"},
            @{@"e":@"🌈", @"k":@"rainbow color pride bright"},
            @{@"e":@"☁️", @"k":@"cloud weather sky sync"},
            @{@"e":@"🌍", @"k":@"earth globe world web travel"},
            @{@"e":@"✈️", @"k":@"airplane travel flight trip vacation"},
            @{@"e":@"🗺️", @"k":@"map travel explore route"},
            @{@"e":@"🏝️", @"k":@"island beach vacation leisure"},
            @{@"e":@"🚗", @"k":@"car drive commute auto"},
            @{@"e":@"🏙️", @"k":@"city skyline urban buildings"},
            @{@"e":@"⛺", @"k":@"camp tent outdoors adventure"},
            @{@"e":@"🪐", @"k":@"planet saturn cosmos space orbit"},
            @{@"e":@"🐶", @"k":@"dog puppy pet animal"},
            @{@"e":@"🐱", @"k":@"cat kitty pet animal"},
            @{@"e":@"🦊", @"k":@"fox wildlife animal clever"},
            @{@"e":@"🦋", @"k":@"butterfly nature transform"},

            // Lifestyle & Food (72..95)
            @{@"e":@"☕", @"k":@"coffee cafe espresso morning drink"},
            @{@"e":@"🍵", @"k":@"tea matcha calm green drink"},
            @{@"e":@"🍕", @"k":@"pizza food dinner snack"},
            @{@"e":@"🍜", @"k":@"ramen noodles soup food"},
            @{@"e":@"🍔", @"k":@"burger lunch food"},
            @{@"e":@"🍣", @"k":@"sushi japanese food dining"},
            @{@"e":@"🥑", @"k":@"avocado healthy food kitchen"},
            @{@"e":@"🍰", @"k":@"cake dessert sweet treat"},
            @{@"e":@"🛒", @"k":@"cart shopping store buy deals"},
            @{@"e":@"🛍️", @"k":@"shopping bag retail fashion"},
            @{@"e":@"🎁", @"k":@"gift present birthday wishlist"},
            @{@"e":@"💳", @"k":@"credit card billing pay shop"},
            @{@"e":@"🏡", @"k":@"house garden home family"},
            @{@"e":@"🎓", @"k":@"graduation school university college degree"},
            @{@"e":@"🩺", @"k":@"health medical doctor wellness"},
            @{@"e":@"💬", @"k":@"chat message social talk"},
            @{@"e":@"📬", @"k":@"mail inbox email newsletter"},
            @{@"e":@"👥", @"k":@"people team community social"},
            @{@"e":@"❤️", @"k":@"heart love personal favorite"},
            @{@"e":@"🖤", @"k":@"black heart minimal dark monochrome"},
            @{@"e":@"💎", @"k":@"gem diamond luxury quality"},
            @{@"e":@"🔑", @"k":@"key access password login"},
            @{@"e":@"🛡️", @"k":@"shield privacy protection security"},
            @{@"e":@"🫧", @"k":@"bubbles clean tidy minimal fresh"}
        ];
    });
    return entries;
}

static NSArray<NSDictionary*>* EmojiCategoryTabs() {
    return @[
        @{@"sym":@"briefcase",     @"title":@"Work & Focus",     @"idx":@0},
        @{@"sym":@"paintpalette",  @"title":@"Creative & Media", @"idx":@24},
        @{@"sym":@"leaf",          @"title":@"Nature & Travel",  @"idx":@48},
        @{@"sym":@"cup.and.saucer",@"title":@"Life & Food",      @"idx":@72}
    ];
}

} // namespace

#pragma mark - Helper Views

@interface SlatePickerFlippedView : NSView
@end
@implementation SlatePickerFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface SlatePickerCellButton : NSButton
@property (nonatomic, assign) BOOL selectedCell;
@property (nonatomic, assign) BOOL hoveredCell;
@property (nonatomic, copy, nullable) NSString* cellPayload;
@property (nonatomic, assign) BOOL isEmojiCell;
@property (nonatomic, strong, nullable) NSTrackingArea* hoverTrack;
@end

@implementation SlatePickerCellButton
- (instancetype)initWithFrame:(NSRect)frameRect {
    if (self = [super initWithFrame:frameRect]) {
        self.bordered = NO;
        self.bezelStyle = NSBezelStyleRegularSquare;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 6.0;
        if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
    }
    return self;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverTrack) [self removeTrackingArea:self.hoverTrack];
    self.hoverTrack = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                   options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                     owner:self
                                                  userInfo:nil];
    [self addTrackingArea:self.hoverTrack];
}
- (void)mouseEntered:(NSEvent*)event { (void)event; _hoveredCell = YES; [self syncFill]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hoveredCell = NO; [self syncFill]; }
- (void)setSelectedCell:(BOOL)selectedCell { _selectedCell = selectedCell; [self syncFill]; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self syncFill]; }
- (void)syncFill {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (self.selectedCell) {
            self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.15].CGColor;
        } else if (self.hoveredCell) {
            self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.08].CGColor;
        } else {
            self.layer.backgroundColor = NSColor.clearColor.CGColor;
        }
        if (!self.isEmojiCell) {
            self.contentTintColor = self.selectedCell ? NSColor.labelColor : [NSColor.labelColor colorWithAlphaComponent:0.78];
        }
        [CATransaction commit];
    }];
}
@end

@interface SlateIconImageDropBox : NSView
@property (nonatomic, strong) NSImageView* previewView;
@property (nonatomic, strong) NSTextField* hintLabel;
@property (nonatomic, assign) BOOL dropHot;
@property (nonatomic, copy, nullable) void (^onDropURL)(NSURL* url);
- (void)setPreviewData:(nullable NSData*)data;
@end

@implementation SlateIconImageDropBox
- (instancetype)initWithFrame:(NSRect)frameRect {
    if (self = [super initWithFrame:frameRect]) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 12.0;
        if (@available(macOS 11.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1.0;

        _previewView = [[NSImageView alloc] initWithFrame:NSMakeRect(round((NSWidth(frameRect) - 56) * 0.5), 20, 56, 56)];
        _previewView.imageScaling = NSImageScaleProportionallyDown;
        [self addSubview:_previewView];

        _hintLabel = [NSTextField labelWithString:@"Drop PNG, JPEG, or SVG here"];
        _hintLabel.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        _hintLabel.textColor = NSColor.secondaryLabelColor;
        _hintLabel.alignment = NSTextAlignmentCenter;
        _hintLabel.frame = NSMakeRect(10, 86, NSWidth(frameRect) - 20, 16);
        [self addSubview:_hintLabel];

        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
        [self setPreviewData:nil];
        [self syncStyle];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self syncStyle]; }
- (void)syncStyle {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:self.dropHot ? 0.09 : 0.035].CGColor;
        self.layer.borderColor = (self.dropHot ? NSColor.controlAccentColor : [NSColor.separatorColor colorWithAlphaComponent:0.45]).CGColor;
    }];
}
- (void)setPreviewData:(nullable NSData*)data {
    if (data.length) {
        NSImage* img = [SlateSpacesManager iconImageFromData:data points:52.0];
        if (img) {
            _previewView.image = img;
            _previewView.contentTintColor = nil;
            _hintLabel.stringValue = @"Drop another image to replace";
            return;
        }
    }
    if (@available(macOS 11.0, *)) {
        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:28.0 weight:NSFontWeightLight];
        _previewView.image = [[NSImage imageWithSystemSymbolName:@"photo.on.rectangle.angled" accessibilityDescription:@"Space image"] imageWithSymbolConfiguration:cfg];
        _previewView.contentTintColor = NSColor.tertiaryLabelColor;
    }
    _hintLabel.stringValue = @"Drop PNG, JPEG, or SVG here";
}
- (NSURL*)imageURLFromInfo:(id<NSDraggingInfo>)sender {
    NSArray<NSURL*>* urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
                                                                     options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    return urls.firstObject;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (![self imageURLFromInfo:sender]) return NSDragOperationNone;
    self.dropHot = YES;
    [self syncStyle];
    return NSDragOperationCopy;
}
- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    self.dropHot = NO;
    [self syncStyle];
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    self.dropHot = NO;
    [self syncStyle];
    NSURL* url = [self imageURLFromInfo:sender];
    if (!url) return NO;
    if (self.onDropURL) self.onDropURL(url);
    return YES;
}
@end

#pragma mark - Popover Content ViewController

@interface SlateSpaceIconPickerVC : NSViewController <NSTextFieldDelegate>
@property (nonatomic, weak) SlateSpaceIconPicker* owner;
@property (nonatomic, assign) NSInteger selectedTab; // 0=Emoji, 1=Icon, 2=Image
@property (nonatomic, assign) SlateSpaceIconKind currentKind;
@property (nonatomic, copy, nullable) NSString* currentSymbol;
@property (nonatomic, copy, nullable) NSString* currentEmoji;
@property (nonatomic, strong, nullable) NSData* currentImageData;

@property (nonatomic, strong) NSSegmentedControl* segment;
@property (nonatomic, strong) NSButton* clearButton;
@property (nonatomic, strong) NSView* searchBox;
@property (nonatomic, strong) NSTextField* searchField;
@property (nonatomic, strong) NSScrollView* gridScroll;
@property (nonatomic, strong) SlatePickerFlippedView* gridDoc;
@property (nonatomic, strong) NSView* catBar;
@property (nonatomic, strong) NSView* imageContainer;
@property (nonatomic, strong) SlateIconImageDropBox* imageDropBox;
@property (nonatomic, strong) NSButton* chooseImageButton;
@property (nonatomic, strong) NSTextField* emptyLabel;
@property (nonatomic, copy) NSString* emojiQuery;
@property (nonatomic, copy) NSString* symbolQuery;

- (void)configureWithKind:(SlateSpaceIconKind)kind
                   symbol:(nullable NSString*)symbol
                    emoji:(nullable NSString*)emoji
                imageData:(nullable NSData*)imageData;
@end

@implementation SlateSpaceIconPickerVC

static const CGFloat kPickerW = 276.0;
static const CGFloat kPickerH = 292.0;

- (void)loadView {
    SlatePickerFlippedView* root = [[SlatePickerFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPickerW, kPickerH)];
    root.wantsLayer = YES;
    self.view = root;

    // Header: Segmented tab switch + quiet Clear/Reset Icon button
    _segment = [NSSegmentedControl segmentedControlWithLabels:@[@"Emoji", @"Icon", @"Image"]
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                       target:self
                                                       action:@selector(segmentChanged:)];
    _segment.controlSize = NSControlSizeRegular;
    _segment.segmentStyle = NSSegmentStyleRounded;
    _segment.frame = NSMakeRect(14, 12, 212, 24);
    [root addSubview:_segment];

    _clearButton = [[NSButton alloc] initWithFrame:NSMakeRect(kPickerW - 38, 12, 24, 24)];
    _clearButton.bordered = NO;
    _clearButton.bezelStyle = NSBezelStyleRegularSquare;
    _clearButton.imagePosition = NSImageOnly;
    _clearButton.toolTip = @"Remove Icon (use minimal dot)";
    _clearButton.target = self;
    _clearButton.action = @selector(clearIconClicked:);
    if (@available(macOS 11.0, *)) {
        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:NSFontWeightRegular];
        _clearButton.image = [[NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:@"Remove Icon"] imageWithSymbolConfiguration:cfg];
    }
    _clearButton.contentTintColor = NSColor.secondaryLabelColor;
    [root addSubview:_clearButton];

    // Search input pill
    _searchBox = [[SlatePickerFlippedView alloc] initWithFrame:NSMakeRect(12, 44, kPickerW - 24, 28)];
    _searchBox.wantsLayer = YES;
    _searchBox.layer.cornerRadius = 8.0;
    if (@available(macOS 11.0, *)) _searchBox.layer.cornerCurve = kCACornerCurveContinuous;
    _searchBox.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.06].CGColor;
    [root addSubview:_searchBox];

    NSImageView* mag = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 7, 14, 14)];
    if (@available(macOS 11.0, *)) {
        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:11.5 weight:NSFontWeightMedium];
        mag.image = [[NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Search"] imageWithSymbolConfiguration:cfg];
    }
    mag.contentTintColor = NSColor.tertiaryLabelColor;
    [_searchBox addSubview:mag];

    _searchField = [[NSTextField alloc] initWithFrame:NSMakeRect(26, 5, NSWidth(_searchBox.bounds) - 34, 18)];
    _searchField.bordered = NO;
    _searchField.bezeled = NO;
    _searchField.drawsBackground = NO;
    _searchField.focusRingType = NSFocusRingTypeNone;
    _searchField.font = [NSFont systemFontOfSize:12.5];
    _searchField.placeholderString = @"Search…";
    _searchField.delegate = self;
    [_searchBox addSubview:_searchField];

    // Grid scroll view
    _gridScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 78, kPickerW, kPickerH - 78 - 34)];
    _gridScroll.drawsBackground = NO;
    _gridScroll.borderType = NSNoBorder;
    _gridScroll.hasVerticalScroller = YES;
    _gridScroll.hasHorizontalScroller = NO;
    _gridScroll.autohidesScrollers = YES;
    _gridScroll.scrollerStyle = NSScrollerStyleOverlay;
    _gridDoc = [[SlatePickerFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPickerW, 200)];
    _gridScroll.documentView = _gridDoc;
    [root addSubview:_gridScroll];

    _emptyLabel = [NSTextField labelWithString:@"No matches"];
    _emptyLabel.font = [NSFont systemFontOfSize:12.5];
    _emptyLabel.textColor = NSColor.tertiaryLabelColor;
    _emptyLabel.alignment = NSTextAlignmentCenter;
    _emptyLabel.frame = NSMakeRect(20, 150, kPickerW - 40, 18);
    _emptyLabel.hidden = YES;
    [root addSubview:_emptyLabel];

    // Category quick-jump bar (Emoji tab only)
    _catBar = [[SlatePickerFlippedView alloc] initWithFrame:NSMakeRect(0, kPickerH - 34, kPickerW, 34)];
    _catBar.wantsLayer = YES;
    NSView* catLine = [[NSView alloc] initWithFrame:NSMakeRect(12, 0, kPickerW - 24, 0.5)];
    catLine.wantsLayer = YES;
    catLine.layer.backgroundColor = [NSColor.separatorColor colorWithAlphaComponent:0.45].CGColor;
    [_catBar addSubview:catLine];

    NSArray<NSDictionary*>* cats = EmojiCategoryTabs();
    const CGFloat btnW = 46.0;
    const CGFloat totalCatW = cats.count * btnW;
    CGFloat cx = round((kPickerW - totalCatW) * 0.5);
    for (NSUInteger i = 0; i < cats.count; ++i) {
        NSDictionary* c = cats[i];
        NSButton* cb = [[NSButton alloc] initWithFrame:NSMakeRect(cx, 3, btnW, 28)];
        cb.bordered = NO;
        cb.bezelStyle = NSBezelStyleRegularSquare;
        cb.imagePosition = NSImageOnly;
        cb.toolTip = c[@"title"];
        cb.tag = [c[@"idx"] integerValue];
        cb.target = self;
        cb.action = @selector(jumpToEmojiCategory:);
        if (@available(macOS 11.0, *)) {
            NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:NSFontWeightRegular];
            cb.image = [[NSImage imageWithSystemSymbolName:c[@"sym"] accessibilityDescription:c[@"title"]] imageWithSymbolConfiguration:cfg];
        }
        cb.contentTintColor = NSColor.secondaryLabelColor;
        [_catBar addSubview:cb];
        cx += btnW;
    }
    [root addSubview:_catBar];

    // Image tab container
    _imageContainer = [[SlatePickerFlippedView alloc] initWithFrame:NSMakeRect(0, 48, kPickerW, kPickerH - 48)];
    _imageContainer.hidden = YES;

    _imageDropBox = [[SlateIconImageDropBox alloc] initWithFrame:NSMakeRect(16, 14, kPickerW - 32, 120)];
    __weak SlateSpaceIconPickerVC* weakSelf = self;
    _imageDropBox.onDropURL = ^(NSURL* url) {
        [weakSelf importImageFromURL:url];
    };
    [_imageContainer addSubview:_imageDropBox];

    _chooseImageButton = [NSButton buttonWithTitle:@"Choose Image…" target:self action:@selector(chooseImageClicked:)];
    _chooseImageButton.bezelStyle = NSBezelStyleRounded;
    _chooseImageButton.frame = NSMakeRect(round((kPickerW - 140) * 0.5), 152, 140, 28);
    [_imageContainer addSubview:_chooseImageButton];

    NSTextField* imgNote = [NSTextField labelWithString:@"Scaled to a crisp 96×96 icon and stored with this Space."];
    imgNote.font = [NSFont systemFontOfSize:11.0];
    imgNote.textColor = NSColor.tertiaryLabelColor;
    imgNote.alignment = NSTextAlignmentCenter;
    imgNote.maximumNumberOfLines = 2;
    imgNote.lineBreakMode = NSLineBreakByWordWrapping;
    imgNote.frame = NSMakeRect(22, 192, kPickerW - 44, 30);
    [_imageContainer addSubview:imgNote];

    [root addSubview:_imageContainer];
}

- (void)configureWithKind:(SlateSpaceIconKind)kind
                   symbol:(nullable NSString*)symbol
                    emoji:(nullable NSString*)emoji
                imageData:(nullable NSData*)imageData {
    self.currentKind = kind;
    self.currentSymbol = symbol;
    self.currentEmoji = emoji;
    self.currentImageData = imageData;
    self.emojiQuery = @"";
    self.symbolQuery = @"";

    if (kind == SlateSpaceIconKindImage) {
        self.selectedTab = 2;
    } else if (kind == SlateSpaceIconKindEmoji) {
        self.selectedTab = 0;
    } else {
        self.selectedTab = 1;
    }
    [self view]; // ensure loaded
    self.segment.selectedSegment = self.selectedTab;
    [self syncTabVisibilityAndRebuild];
}

- (void)segmentChanged:(id)sender {
    (void)sender;
    self.selectedTab = self.segment.selectedSegment;
    [self syncTabVisibilityAndRebuild];
}

- (void)syncTabVisibilityAndRebuild {
    const BOOL isEmoji = (self.selectedTab == 0);
    const BOOL isIcon = (self.selectedTab == 1);
    const BOOL isImage = (self.selectedTab == 2);

    self.searchBox.hidden = isImage;
    self.gridScroll.hidden = isImage;
    self.catBar.hidden = !isEmoji;
    self.imageContainer.hidden = !isImage;
    self.emptyLabel.hidden = YES;

    if (isImage) {
        [self.imageDropBox setPreviewData:self.currentImageData];
        return;
    }

    self.searchField.placeholderString = isEmoji ? @"Search emoji…" : @"Search icons…";
    self.searchField.stringValue = isEmoji ? (self.emojiQuery ?: @"") : (self.symbolQuery ?: @"");
    self.gridScroll.frame = NSMakeRect(0, 78, kPickerW, kPickerH - 78 - (isEmoji ? 34.0 : 8.0));

    if (isEmoji) {
        [self rebuildEmojiGrid];
    } else if (isIcon) {
        [self rebuildSymbolGrid];
    }
}

- (void)rebuildEmojiGrid {
    for (NSView* v in [self.gridDoc.subviews copy]) [v removeFromSuperview];
    NSString* q = [self.emojiQuery stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    NSArray<NSDictionary*>* all = AllEmojiEntries();
    NSMutableArray<NSDictionary*>* list = [NSMutableArray array];
    for (NSDictionary* entry in all) {
        if (!q.length || [entry[@"k"] containsString:q] || [entry[@"e"] containsString:q]) {
            [list addObject:entry];
        }
    }
    self.emptyLabel.hidden = (list.count > 0);
    const NSInteger cols = 8;
    const CGFloat cell = 31.0;
    const CGFloat padX = round((kPickerW - cols * cell) * 0.5);
    const CGFloat padY = 6.0;

    for (NSUInteger i = 0; i < list.count; ++i) {
        NSDictionary* entry = list[i];
        NSString* em = entry[@"e"];
        NSInteger col = (NSInteger)(i % cols);
        NSInteger row = (NSInteger)(i / cols);
        SlatePickerCellButton* btn = [[SlatePickerCellButton alloc] initWithFrame:NSMakeRect(padX + col * cell + 1.5, padY + row * cell + 1.5, cell - 3.0, cell - 3.0)];
        btn.isEmojiCell = YES;
        btn.cellPayload = em;
        btn.title = em;
        btn.font = [NSFont systemFontOfSize:19.0];
        btn.alignment = NSTextAlignmentCenter;
        btn.selectedCell = (self.currentKind == SlateSpaceIconKindEmoji && [self.currentEmoji isEqualToString:em]);
        btn.target = self;
        btn.action = @selector(emojiCellClicked:);
        [self.gridDoc addSubview:btn];
    }
    NSInteger rows = (NSInteger)((list.count + cols - 1) / cols);
    CGFloat contentH = MAX(NSHeight(self.gridScroll.bounds), padY * 2.0 + rows * cell);
    self.gridDoc.frame = NSMakeRect(0, 0, kPickerW, contentH);
    [self.gridScroll.contentView scrollToPoint:NSMakePoint(0, 0)];
    [self.gridScroll reflectScrolledClipView:self.gridScroll.contentView];
}

- (void)rebuildSymbolGrid {
    for (NSView* v in [self.gridDoc.subviews copy]) [v removeFromSuperview];
    NSString* q = [self.symbolQuery stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    NSArray<NSString*>* icons = [SlateSpacesManager availableIcons];
    NSArray<NSString*>* names = [SlateSpacesManager availableIconNames];

    NSMutableArray<NSDictionary*>* list = [NSMutableArray array];
    for (NSUInteger i = 0; i < icons.count; ++i) {
        NSString* sym = icons[i];
        NSString* title = (i < names.count) ? names[i] : sym;
        if (!q.length ||
            [title.lowercaseString containsString:q] ||
            [sym.lowercaseString containsString:q]) {
            [list addObject:@{@"sym": sym, @"title": title}];
        }
    }
    self.emptyLabel.hidden = (list.count > 0);
    const NSInteger cols = 8;
    const CGFloat cell = 31.0;
    const CGFloat padX = round((kPickerW - cols * cell) * 0.5);
    const CGFloat padY = 6.0;

    for (NSUInteger i = 0; i < list.count; ++i) {
        NSDictionary* entry = list[i];
        NSString* sym = entry[@"sym"];
        NSString* title = entry[@"title"];
        NSInteger col = (NSInteger)(i % cols);
        NSInteger row = (NSInteger)(i / cols);
        SlatePickerCellButton* btn = [[SlatePickerCellButton alloc] initWithFrame:NSMakeRect(padX + col * cell + 1.5, padY + row * cell + 1.5, cell - 3.0, cell - 3.0)];
        btn.isEmojiCell = NO;
        btn.cellPayload = sym;
        btn.title = @"";
        btn.imagePosition = NSImageOnly;
        btn.toolTip = title;
        if (@available(macOS 11.0, *)) {
            NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:14.0 weight:NSFontWeightMedium];
            btn.image = [[NSImage imageWithSystemSymbolName:sym accessibilityDescription:title] imageWithSymbolConfiguration:cfg];
        }
        btn.selectedCell = (self.currentKind == SlateSpaceIconKindSymbol && [self.currentSymbol isEqualToString:sym]);
        btn.target = self;
        btn.action = @selector(symbolCellClicked:);
        [self.gridDoc addSubview:btn];
    }
    NSInteger rows = (NSInteger)((list.count + cols - 1) / cols);
    CGFloat contentH = MAX(NSHeight(self.gridScroll.bounds), padY * 2.0 + rows * cell);
    self.gridDoc.frame = NSMakeRect(0, 0, kPickerW, contentH);
    [self.gridScroll.contentView scrollToPoint:NSMakePoint(0, 0)];
    [self.gridScroll reflectScrolledClipView:self.gridScroll.contentView];
}

- (void)controlTextDidChange:(NSNotification*)obj {
    (void)obj;
    if (self.selectedTab == 0) {
        self.emojiQuery = self.searchField.stringValue ?: @"";
        [self rebuildEmojiGrid];
    } else if (self.selectedTab == 1) {
        self.symbolQuery = self.searchField.stringValue ?: @"";
        [self rebuildSymbolGrid];
    }
}

- (BOOL)control:(NSControl*)control textView:(NSTextView*)textView doCommandBySelector:(SEL)commandSelector {
    (void)control; (void)textView;
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.searchField.stringValue.length) {
            self.searchField.stringValue = @"";
            [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:self.searchField]];
            return YES;
        }
        [self.owner close];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:)) {
        for (NSView* sub in self.gridDoc.subviews) {
            if ([sub isKindOfClass:SlatePickerCellButton.class]) {
                SlatePickerCellButton* first = (SlatePickerCellButton*)sub;
                if (self.selectedTab == 0) [self emojiCellClicked:first];
                else if (self.selectedTab == 1) [self symbolCellClicked:first];
                return YES;
            }
        }
    }
    return NO;
}

- (void)jumpToEmojiCategory:(NSButton*)sender {
    if (self.emojiQuery.length) {
        self.emojiQuery = @"";
        self.searchField.stringValue = @"";
        [self rebuildEmojiGrid];
    }
    NSInteger idx = sender.tag;
    NSInteger row = idx / 8;
    CGFloat y = MAX(0.0, row * 31.0);
    [self.gridScroll.contentView scrollToPoint:NSMakePoint(0, y)];
    [self.gridScroll reflectScrolledClipView:self.gridScroll.contentView];
}

- (void)emojiCellClicked:(SlatePickerCellButton*)sender {
    NSString* em = sender.cellPayload;
    if (!em.length) return;
    if (self.owner.onPickEmoji) self.owner.onPickEmoji(em);
    [self.owner close];
}

- (void)symbolCellClicked:(SlatePickerCellButton*)sender {
    NSString* sym = sender.cellPayload;
    if (!sym.length) return;
    if (self.owner.onPickSymbol) self.owner.onPickSymbol(sym);
    [self.owner close];
}

- (void)clearIconClicked:(id)sender {
    (void)sender;
    if (self.owner.onClearIcon) self.owner.onClearIcon();
    [self.owner close];
}

- (void)chooseImageClicked:(id)sender {
    (void)sender;
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = @[UTTypePNG, UTTypeJPEG, UTTypeHEIC, UTTypeSVG, UTTypeImage];
    panel.allowsMultipleSelection = NO;
    panel.canChooseDirectories = NO;
    panel.message = @"Choose an image for this Space's icon";
    panel.prompt = @"Choose";
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        [self importImageFromURL:panel.URL];
    }
}

- (void)importImageFromURL:(NSURL*)url {
    NSData* png = [SlateSpacesManager normalizedIconPNGFromURL:url];
    if (!png.length) {
        NSBeep();
        return;
    }
    self.currentImageData = png;
    [self.imageDropBox setPreviewData:png];
    if (self.owner.onPickImageData) self.owner.onPickImageData(png);
    [self.owner close];
}

@end

#pragma mark - SlateSpaceIconPicker

@interface SlateSpaceIconPicker () <NSPopoverDelegate>
@property (nonatomic, strong) NSPopover* popover;
@property (nonatomic, strong) SlateSpaceIconPickerVC* vc;
@end

@implementation SlateSpaceIconPicker

+ (instancetype)sharedPicker {
    static SlateSpaceIconPicker* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SlateSpaceIconPicker alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if (self = [super init]) {
        _vc = [[SlateSpaceIconPickerVC alloc] init];
        _vc.owner = self;
        _popover = [[NSPopover alloc] init];
        _popover.contentViewController = _vc;
        _popover.contentSize = NSMakeSize(kPickerW, kPickerH);
        _popover.behavior = NSPopoverBehaviorTransient;
        _popover.animates = YES;
        _popover.delegate = self;
    }
    return self;
}

- (void)showRelativeToView:(NSView*)anchorView
             preferredEdge:(NSRectEdge)edge
               currentKind:(SlateSpaceIconKind)kind
             currentSymbol:(nullable NSString*)symbol
              currentEmoji:(nullable NSString*)emoji
          currentImageData:(nullable NSData*)imageData {
    if (!anchorView || !anchorView.window) return;
    if (self.popover.isShown) [self.popover performClose:nil];
    [self.vc configureWithKind:kind symbol:symbol emoji:emoji imageData:imageData];
    [self.popover showRelativeToRect:anchorView.bounds ofView:anchorView preferredEdge:edge];
    if (self.vc.selectedTab != 2) {
        [self.vc.view.window makeFirstResponder:self.vc.searchField];
    }
}

- (void)showForSpace:(SlateSpace*)space
      relativeToView:(NSView*)anchorView
       preferredEdge:(NSRectEdge)edge {
    if (!space) return;
    [self showRelativeToView:anchorView
               preferredEdge:edge
                 currentKind:[space iconKind]
               currentSymbol:[space symbol]
                currentEmoji:space.iconEmoji
            currentImageData:space.iconImageData];
}

- (void)close {
    if (self.popover.isShown) [self.popover performClose:nil];
}

- (BOOL)isShown {
    return self.popover.isShown;
}

@end
