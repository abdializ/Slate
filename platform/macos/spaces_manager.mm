// File purpose: Implements workspace metadata, per-space accents, parked tab and group records,
// local persistence, and shared versus isolated website data stores.

#import "spaces_manager.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NSString* const SlateSpacesDidChangeNotification = @"SlateSpacesDidChangeNotification";

static NSString* const kFirstSpaceUUID = @"00000000-0000-0000-0000-000000000001";

static NSColor* ParseHexSwatch(NSString* hex) {
    if (hex.length < 7 || ![hex hasPrefix:@"#"]) return nil;
    unsigned int val = 0;
    NSScanner* sc = [NSScanner scannerWithString:[hex substringFromIndex:1]];
    if (![sc scanHexInt:&val]) return nil;
    return [NSColor colorWithSRGBRed:((val >> 16) & 0xff) / 255.0
                               green:((val >> 8) & 0xff) / 255.0
                                blue:(val & 0xff) / 255.0
                               alpha:1.0];
}

static NSString* AccentIdForLegacyColour(NSInteger colour) {
    NSArray<NSString*>* order = @[@"slate", @"sky", @"sage", @"rose", @"mauve", @"sand", @"coral", @"peach", @"marigold", @"graphite"];
    NSInteger idx = (colour >= 0) ? (colour % (NSInteger)order.count) : 0;
    return order[idx];
}

@implementation SlateSpace

+ (NSString*)firstSpaceIdentifier {
    return kFirstSpaceUUID;
}

- (instancetype)init {
    if (self = [super init]) {
        _identifier = [[NSUUID UUID] UUIDString];
        _name = @"Space";
        _colour = 0;
        _accentId = @"graphite";
        _accentHex = @"";
        _accentHex2 = @"";
        _accentHex3 = @"";
        _themeIntensity = 0.85;
        _themeWheel = 0;
        _themeTexture = 0;
        _icon = @"briefcase";
        _iconEmoji = nil;
        _iconImageData = nil;
        _iconCleared = NO;
        _sharesSignIns = YES;
        _dataGroupId = nil;
        _sharesPinnedTabs = NO;
        _downloads = nil;
    }
    return self;
}

- (BOOL)isFirst {
    return [self.identifier isEqualToString:kFirstSpaceUUID];
}

- (SlateSpaceIconKind)iconKind {
    if (self.iconImageData.length && [SlateSpacesManager isValidStoredIconPNG:self.iconImageData]) {
        return SlateSpaceIconKindImage;
    }
    if (self.iconEmoji.length) {
        return SlateSpaceIconKindEmoji;
    }
    if (self.iconCleared) {
        return SlateSpaceIconKindNone;
    }
    if (self.icon.length) {
        return SlateSpaceIconKindSymbol;
    }
    return SlateSpaceIconKindSymbol;
}

- (NSString*)symbol {
    if (self.icon.length) {
        if (@available(macOS 11.0, *)) {
            if ([NSImage imageWithSystemSymbolName:self.icon accessibilityDescription:nil] != nil) {
                return self.icon;
            }
        }
        if ([[SlateSpacesManager availableIcons] containsObject:self.icon]) {
            return self.icon;
        }
    }
    return [self isFirst] ? @"house" : @"briefcase";
}

- (NSImage*)menuIconImageAtPointSize:(CGFloat)points {
    const CGFloat side = MAX(12.0, round(points * 1.25));
    switch ([self iconKind]) {
        case SlateSpaceIconKindImage: {
            NSImage* img = [SlateSpacesManager iconImageFromData:self.iconImageData points:side];
            if (img) return img;
            break;
        }
        case SlateSpaceIconKindEmoji: {
            NSString* em = self.iconEmoji;
            if (em.length) {
                NSFont* font = [NSFont systemFontOfSize:points];
                NSImage* img = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect dst) {
                    NSDictionary* attrs = @{ NSFontAttributeName: font };
                    NSSize sz = [em sizeWithAttributes:attrs];
                    [em drawAtPoint:NSMakePoint(round((NSWidth(dst) - sz.width) * 0.5),
                                                round((NSHeight(dst) - sz.height) * 0.5))
                     withAttributes:attrs];
                    return YES;
                }];
                [img setTemplate:NO];
                return img;
            }
            break;
        }
        case SlateSpaceIconKindNone: {
            NSColor* dotCol = [SlateSpacesManager swatchColorForAccentId:self.accentId hex:self.accentHex] ?: NSColor.secondaryLabelColor;
            NSImage* img = [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect dst) {
                const CGFloat d = 7.0;
                NSRect r = NSMakeRect((NSWidth(dst) - d) * 0.5, (NSHeight(dst) - d) * 0.5, d, d);
                [dotCol setFill];
                [[NSBezierPath bezierPathWithOvalInRect:r] fill];
                return YES;
            }];
            [img setTemplate:NO];
            return img;
        }
        case SlateSpaceIconKindSymbol:
        default:
            break;
    }
    if (@available(macOS 11.0, *)) {
        NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:points weight:NSFontWeightMedium];
        NSImage* sym = [NSImage imageWithSystemSymbolName:[self symbol] accessibilityDescription:self.name ?: @"Space"];
        if (sym) return [sym imageWithSymbolConfiguration:cfg] ?: sym;
    }
    return nil;
}

- (NSString*)resolvedDataStoreKey {
    if (self.isFirst) return kFirstSpaceUUID;
    if (self.sharesSignIns) {
        if (self.dataGroupId.length) return self.dataGroupId;
        return kFirstSpaceUUID;
    }
    return self.identifier ?: kFirstSpaceUUID;
}

- (NSDictionary*)dictionaryRepresentation {
    NSMutableDictionary* dict = [NSMutableDictionary dictionary];
    dict[@"id"] = self.identifier ?: kFirstSpaceUUID;
    dict[@"name"] = self.name ?: @"Personal";
    dict[@"colour"] = @(self.colour);
    if (self.accentId.length) dict[@"accentId"] = self.accentId;
    if (self.accentHex.length) dict[@"accentHex"] = self.accentHex;
    if (self.accentHex2.length) dict[@"accentHex2"] = self.accentHex2;
    if (self.accentHex3.length) dict[@"accentHex3"] = self.accentHex3;
    dict[@"themeIntensity"] = @(self.themeIntensity);
    dict[@"themeWheel"] = @(self.themeWheel);
    dict[@"themeTexture"] = @(self.themeTexture);
    if (self.icon.length) dict[@"icon"] = self.icon;
    if (self.iconEmoji.length) dict[@"iconEmoji"] = self.iconEmoji;
    if (self.iconImageData.length) dict[@"iconImage"] = [self.iconImageData base64EncodedStringWithOptions:0];
    if (self.iconCleared) dict[@"iconCleared"] = @YES;
    dict[@"sharesSignIns"] = @(self.sharesSignIns);
    if (self.dataGroupId.length) dict[@"dataGroupId"] = self.dataGroupId;
    dict[@"sharesPinnedTabs"] = @(self.sharesPinnedTabs);
    if (self.downloads.length) dict[@"downloads"] = self.downloads;
    return dict;
}

+ (instancetype)fromDictionary:(NSDictionary*)dict {
    if (![dict isKindOfClass:NSDictionary.class]) return nil;
    SlateSpace* space = [[SlateSpace alloc] init];
    if ([dict[@"id"] isKindOfClass:NSString.class]) {
        space.identifier = dict[@"id"];
    }
    if ([dict[@"name"] isKindOfClass:NSString.class]) {
        space.name = dict[@"name"];
    }
    if ([dict[@"colour"] isKindOfClass:NSNumber.class]) {
        space.colour = [dict[@"colour"] integerValue];
    }
    if ([dict[@"accentId"] isKindOfClass:NSString.class] && [dict[@"accentId"] length]) {
        space.accentId = dict[@"accentId"];
    } else {
        space.accentId = AccentIdForLegacyColour(space.colour);
    }
    if ([dict[@"accentHex"] isKindOfClass:NSString.class]) {
        space.accentHex = dict[@"accentHex"];
    }
    if ([dict[@"accentHex2"] isKindOfClass:NSString.class]) {
        space.accentHex2 = dict[@"accentHex2"];
    }
    if ([dict[@"accentHex3"] isKindOfClass:NSString.class]) {
        space.accentHex3 = dict[@"accentHex3"];
    }
    if ([dict[@"themeIntensity"] isKindOfClass:NSNumber.class]) {
        space.themeIntensity = [dict[@"themeIntensity"] doubleValue];
    }
    if ([dict[@"themeWheel"] isKindOfClass:NSNumber.class]) {
        space.themeWheel = [dict[@"themeWheel"] integerValue];
    }
    if ([dict[@"themeTexture"] isKindOfClass:NSNumber.class]) {
        space.themeTexture = [dict[@"themeTexture"] integerValue];
    }
    if ([dict[@"icon"] isKindOfClass:NSString.class]) {
        space.icon = dict[@"icon"];
    }
    if ([dict[@"iconEmoji"] isKindOfClass:NSString.class] && [dict[@"iconEmoji"] length]) {
        space.iconEmoji = dict[@"iconEmoji"];
    }
    if ([dict[@"iconImage"] isKindOfClass:NSString.class] && [dict[@"iconImage"] length]) {
        NSData* decoded = [[NSData alloc] initWithBase64EncodedString:dict[@"iconImage"] options:NSDataBase64DecodingIgnoreUnknownCharacters];
        if (decoded.length && [SlateSpacesManager isValidStoredIconPNG:decoded]) {
            space.iconImageData = decoded;
        }
    }
    if ([dict[@"iconCleared"] isKindOfClass:NSNumber.class]) {
        space.iconCleared = [dict[@"iconCleared"] boolValue];
    }
    if ([dict[@"sharesSignIns"] isKindOfClass:NSNumber.class]) {
        space.sharesSignIns = [dict[@"sharesSignIns"] boolValue];
    } else {
        space.sharesSignIns = space.isFirst;
    }
    if ([dict[@"dataGroupId"] isKindOfClass:NSString.class] && [dict[@"dataGroupId"] length]) {
        space.dataGroupId = dict[@"dataGroupId"];
    }
    if ([dict[@"sharesPinnedTabs"] isKindOfClass:NSNumber.class]) {
        space.sharesPinnedTabs = [dict[@"sharesPinnedTabs"] boolValue];
    }
    if ([dict[@"downloads"] isKindOfClass:NSString.class] && [dict[@"downloads"] length]) {
        space.downloads = dict[@"downloads"];
    }
    return space;
}

@end

@interface SlateSpacesManager ()
@property (nonatomic, strong) NSMutableArray<SlateSpace*>* spaces;
@property (nonatomic, strong) NSMutableDictionary<NSString*, NSMutableArray<NSDictionary*>*>* parkedTabs;
@property (nonatomic, strong) NSMutableDictionary<NSString*, NSMutableArray<NSDictionary*>*>* parkedGroups;
@property (nonatomic, strong) NSMutableDictionary<NSString*, NSMutableArray<NSDictionary*>*>* parkedSplits;
@property (nonatomic, strong) NSMutableDictionary<NSString*, WKWebsiteDataStore*>* stores;
@end

@implementation SlateSpacesManager

+ (instancetype)sharedManager {
    static SlateSpacesManager* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SlateSpacesManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    if (self = [super init]) {
        _spaces = [NSMutableArray array];
        _parkedTabs = [NSMutableDictionary dictionary];
        _parkedGroups = [NSMutableDictionary dictionary];
        _parkedSplits = [NSMutableDictionary dictionary];
        _stores = [NSMutableDictionary dictionary];
        _currentSpaceId = kFirstSpaceUUID;
        _defaultSpaceId = kFirstSpaceUUID;
        _spacesFollowAppearance = NO;
        _showSpaceSwitcher = YES;
        [self loadSpaces];
    }
    return self;
}

+ (NSArray<NSString*>*)availableIcons {
    return @[
        @"house", @"briefcase", @"building.2", @"desktopcomputer", @"laptopcomputer",
        @"chevron.left.forwardslash.chevron.right", @"terminal", @"cpu",
        @"sparkles", @"brain.head.profile", @"lightbulb", @"flame",
        @"bolt.fill", @"star.fill", @"heart.fill", @"bookmark.fill",
        @"book", @"graduationcap", @"doc.text", @"folder.fill",
        @"tray.full", @"calendar", @"clock", @"globe",
        @"airplane", @"car.fill", @"map", @"compass.drawing",
        @"cart", @"creditcard", @"chart.line.uptrend.xyaxis", @"banknote",
        @"music.note", @"headphones", @"film", @"tv",
        @"gamecontroller", @"paintpalette", @"camera", @"wand.and.stars",
        @"cup.and.saucer", @"fork.knife", @"leaf", @"sun.max",
        @"moon.stars", @"cloud", @"dumbbell", @"figure.run",
        @"beach.umbrella", @"pawprint.fill", @"wrench.and.screwdriver", @"lock.shield",
        @"paperplane.fill", @"message.fill", @"person.2.fill", @"square.stack.3d.up"
    ];
}

+ (NSArray<NSString*>*)availableIconNames {
    return @[
        @"Home", @"Work", @"Office", @"Desktop", @"Laptop",
        @"Code", @"Terminal", @"Hardware",
        @"Focus", @"Thinking", @"Ideas", @"Trending",
        @"Energy", @"Favorites", @"Personal", @"Bookmarks",
        @"Reading", @"Studies", @"Notes", @"Files",
        @"Inbox", @"Schedule", @"Time", @"Web",
        @"Travel", @"Drive", @"Maps", @"Design",
        @"Shopping", @"Billing", @"Finance", @"Money",
        @"Music", @"Audio", @"Film", @"TV",
        @"Games", @"Art", @"Photos", @"Creative",
        @"Café", @"Dining", @"Nature", @"Day",
        @"Night", @"Cloud", @"Fitness", @"Sports",
        @"Leisure", @"Pets", @"Tools", @"Security",
        @"Mail", @"Chat", @"Team", @"Projects"
    ];
}

+ (BOOL)isValidStoredIconPNG:(NSData*)data {
    if (!data.length || data.length > 512 * 1024) return NO;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return NO;
    CFStringRef uti = CGImageSourceGetType(src);
    BOOL isPng = (uti && CFStringCompare(uti, (__bridge CFStringRef)UTTypePNG.identifier, 0) == kCFCompareEqualTo);
    BOOL validDims = NO;
    if (isPng) {
        NSDictionary* props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
        NSInteger w = [props[(__bridge NSString*)kCGImagePropertyPixelWidth] integerValue];
        NSInteger h = [props[(__bridge NSString*)kCGImagePropertyPixelHeight] integerValue];
        validDims = (w > 0 && h > 0 && w <= 384 && h <= 384);
    }
    CFRelease(src);
    return isPng && validDims;
}

+ (NSData*)normalizedIconPNGFromURL:(NSURL*)url {
    if (!url) return nil;
    NSImage* img = [[NSImage alloc] initWithContentsOfURL:url];
    if (!img || img.size.width <= 0 || img.size.height <= 0) return nil;
    return [self normalizedIconPNGFromImage:img];
}

+ (NSData*)normalizedIconPNGFromImage:(NSImage*)source {
    if (!source || source.size.width <= 0 || source.size.height <= 0) return nil;
    const NSInteger pixels = 96;
    const CGFloat side = (CGFloat)pixels;
    const CGFloat scale = MIN(side / source.size.width, side / source.size.height);
    const CGFloat w = round(source.size.width * scale);
    const CGFloat h = round(source.size.height * scale);
    if (w < 1.0 || h < 1.0) return nil;
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:pixels
                                                                    pixelsHigh:pixels
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    if (!rep) return nil;
    rep.size = NSMakeSize(side, side);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext* ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (ctx) {
        NSGraphicsContext.currentContext = ctx;
        ctx.imageInterpolation = NSImageInterpolationHigh;
        [source drawInRect:NSMakeRect((side - w) * 0.5, (side - h) * 0.5, w, h)
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1.0];
    }
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

+ (NSImage*)iconImageFromData:(NSData*)data points:(CGFloat)points {
    if (!data.length) return nil;
    static NSCache<NSData*, NSImage*>* cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 64;
    });
    NSImage* base = [cache objectForKey:data];
    if (!base) {
        if (![self isValidStoredIconPNG:data]) return nil;
        base = [[NSImage alloc] initWithData:data];
        if (!base) return nil;
        [cache setObject:base forKey:data];
    }
    NSImage* copy = [base copy];
    copy.size = NSMakeSize(points, points);
    [copy setTemplate:NO];
    return copy;
}

+ (NSArray<NSDictionary*>*)accentPresets {
    static NSArray<NSDictionary*>* presets = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        presets = @[
            @{@"id":@"slate",    @"title":@"Slate",      @"color":[NSColor colorWithSRGBRed:0.44 green:0.53 blue:0.65 alpha:1.0]},
            @{@"id":@"sky",      @"title":@"Mist Blue",  @"color":[NSColor colorWithSRGBRed:0.38 green:0.60 blue:0.80 alpha:1.0]},
            @{@"id":@"sage",     @"title":@"Eucalyptus", @"color":[NSColor colorWithSRGBRed:0.39 green:0.62 blue:0.52 alpha:1.0]},
            @{@"id":@"rose",     @"title":@"Blush",      @"color":[NSColor colorWithSRGBRed:0.78 green:0.46 blue:0.54 alpha:1.0]},
            @{@"id":@"mauve",    @"title":@"Iris",       @"color":[NSColor colorWithSRGBRed:0.58 green:0.47 blue:0.76 alpha:1.0]},
            @{@"id":@"sand",     @"title":@"Warm Stone", @"color":[NSColor colorWithSRGBRed:0.69 green:0.61 blue:0.51 alpha:1.0]},
            @{@"id":@"coral",    @"title":@"Terracotta", @"color":[NSColor colorWithSRGBRed:0.81 green:0.49 blue:0.42 alpha:1.0]},
            @{@"id":@"peach",    @"title":@"Apricot",    @"color":[NSColor colorWithSRGBRed:0.83 green:0.59 blue:0.43 alpha:1.0]},
            @{@"id":@"marigold", @"title":@"Ochre",      @"color":[NSColor colorWithSRGBRed:0.79 green:0.66 blue:0.35 alpha:1.0]},
            @{@"id":@"graphite", @"title":@"Graphite",   @"color":[NSColor colorWithSRGBRed:0.50 green:0.51 blue:0.55 alpha:1.0]}
        ];
    });
    return presets;
}

+ (NSColor*)swatchColorForAccentId:(NSString*)accentId hex:(NSString*)hex {
    if ([accentId isEqualToString:@"custom"] && hex.length) {
        NSColor* parsed = ParseHexSwatch(hex);
        if (parsed) return parsed;
    }
    for (NSDictionary* entry in [self accentPresets]) {
        if ([entry[@"id"] isEqualToString:accentId]) {
            return entry[@"color"];
        }
    }
    return [self accentPresets].firstObject[@"color"];
}

- (NSString*)freeIcon {
    NSMutableSet<NSString*>* used = [NSMutableSet set];
    for (SlateSpace* s in self.spaces) {
        [used addObject:s.symbol];
    }
    for (NSString* icon in [SlateSpacesManager availableIcons]) {
        if (![used containsObject:icon]) return icon;
    }
    return @"briefcase";
}

- (NSString*)unusedAccentId {
    NSMutableSet<NSString*>* used = [NSMutableSet set];
    for (SlateSpace* s in self.spaces) {
        if (s.accentId.length) [used addObject:s.accentId];
    }
    for (NSDictionary* preset in [SlateSpacesManager accentPresets]) {
        NSString* pid = preset[@"id"];
        if (![used containsObject:pid]) return pid;
    }
    NSArray* presets = [SlateSpacesManager accentPresets];
    return presets[self.spaces.count % presets.count][@"id"];
}

- (SlateSpace*)currentSpace {
    for (SlateSpace* s in self.spaces) {
        if ([s.identifier isEqualToString:self.currentSpaceId]) return s;
    }
    return self.spaces.firstObject;
}

- (SlateSpace*)spaceForIdentifier:(NSString*)identifier {
    if (!identifier.length) return nil;
    for (SlateSpace* s in self.spaces) {
        if ([s.identifier isEqualToString:identifier]) return s;
    }
    return nil;
}

- (NSInteger)indexOfSpace:(NSString*)identifier {
    if (!identifier.length) return NSNotFound;
    for (NSInteger i = 0; i < (NSInteger)self.spaces.count; ++i) {
        if ([self.spaces[i].identifier isEqualToString:identifier]) return i;
    }
    return NSNotFound;
}

- (void)notifyChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:SlateSpacesDidChangeNotification object:self];
}

- (SlateSpace*)addSpaceNamed:(NSString*)name icon:(NSString*)icon sharesSignIns:(BOOL)sharesSignIns {
    return [self addSpaceNamed:name icon:icon accentId:nil sharesSignIns:sharesSignIns shareDataWithSpaceId:nil];
}

- (SlateSpace*)addSpaceNamed:(NSString*)name
                        icon:(NSString*)icon
                    accentId:(NSString*)accentId
               sharesSignIns:(BOOL)sharesSignIns
        shareDataWithSpaceId:(NSString*)shareSpaceId {
    SlateSpace* space = [[SlateSpace alloc] init];
    space.identifier = [[NSUUID UUID] UUIDString];
    space.name = name.length ? name : @"New Space";
    space.icon = icon.length ? icon : [self freeIcon];
    space.accentId = accentId.length ? accentId : [self unusedAccentId];
    space.sharesSignIns = sharesSignIns;
    if (sharesSignIns && shareSpaceId.length) {
        SlateSpace* donor = [self spaceForIdentifier:shareSpaceId];
        space.dataGroupId = donor ? [donor resolvedDataStoreKey] : kFirstSpaceUUID;
    } else if (sharesSignIns) {
        space.dataGroupId = kFirstSpaceUUID;
    } else {
        space.dataGroupId = nil;
    }
    NSInteger presetIdx = 0;
    NSArray* presets = [SlateSpacesManager accentPresets];
    for (NSInteger i = 0; i < (NSInteger)presets.count; ++i) {
        if ([presets[i][@"id"] isEqualToString:space.accentId]) { presetIdx = i; break; }
    }
    space.colour = presetIdx;
    [self.spaces addObject:space];
    [self saveSpaces];
    [self notifyChanged];
    return space;
}

- (BOOL)deleteSpace:(NSString*)identifier {
    if (!identifier.length || [identifier isEqualToString:kFirstSpaceUUID]) return NO;
    NSInteger idx = [self indexOfSpace:identifier];
    if (idx == NSNotFound) return NO;

    SlateSpace* space = self.spaces[idx];
    NSString* storeKey = [space resolvedDataStoreKey];
    BOOL ownIsolatedStore = (!space.sharesSignIns && ![storeKey isEqualToString:kFirstSpaceUUID]);
    [self.spaces removeObjectAtIndex:idx];
    [self.parkedTabs removeObjectForKey:identifier];
    [self.parkedGroups removeObjectForKey:identifier];
    [self.parkedSplits removeObjectForKey:identifier];
    if ([self.defaultSpaceId isEqualToString:identifier]) {
        self.defaultSpaceId = self.spaces.firstObject.identifier ?: kFirstSpaceUUID;
    }

    // Only erase the persistent store if no remaining Space still references it.
    BOOL stillReferenced = NO;
    for (SlateSpace* remaining in self.spaces) {
        if ([[remaining resolvedDataStoreKey] isEqualToString:storeKey]) {
            stillReferenced = YES;
            break;
        }
    }
    [self saveSpaces];
    [self notifyChanged];

    if (ownIsolatedStore && !stillReferenced) {
        [self eraseStoreForSpaceId:storeKey];
    }
    return YES;
}

- (void)renameSpace:(NSString*)identifier toName:(NSString*)name {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (s && name.length) {
        s.name = name;
        [self saveSpaces];
        [self notifyChanged];
    }
}

- (void)setSpaceIcon:(NSString*)identifier icon:(NSString*)icon {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (s && icon.length) {
        s.icon = icon;
        s.iconEmoji = nil;
        s.iconImageData = nil;
        s.iconCleared = NO;
        [self saveSpaces];
        [self notifyChanged];
    }
}

- (void)setSpaceEmoji:(NSString*)identifier emoji:(NSString*)emoji {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (s && emoji.length) {
        s.iconEmoji = emoji;
        s.iconImageData = nil;
        s.iconCleared = NO;
        [self saveSpaces];
        [self notifyChanged];
    }
}

- (void)setSpaceImageData:(NSString*)identifier data:(NSData*)pngData {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (s && pngData.length && [SlateSpacesManager isValidStoredIconPNG:pngData]) {
        s.iconImageData = pngData;
        s.iconEmoji = nil;
        s.iconCleared = NO;
        [self saveSpaces];
        [self notifyChanged];
    }
}

- (void)clearSpaceIcon:(NSString*)identifier {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (s) {
        s.iconEmoji = nil;
        s.iconImageData = nil;
        s.iconCleared = YES;
        [self saveSpaces];
        [self notifyChanged];
    }
}

- (void)setSpaceAccent:(NSString*)identifier accentId:(NSString*)accentId hex:(NSString*)hex hex2:(NSString*)hex2 {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (!s || !accentId.length) return;
    [self setSpaceAccent:identifier accentId:accentId hex:hex hex2:hex2 hex3:@""
               intensity:s.themeIntensity wheel:s.themeWheel texture:s.themeTexture];
}

- (void)setSpaceAccent:(NSString*)identifier
              accentId:(NSString*)accentId
                   hex:(NSString*)hex
                  hex2:(NSString*)hex2
                  hex3:(NSString*)hex3
             intensity:(CGFloat)intensity
                 wheel:(NSInteger)wheel
               texture:(NSInteger)texture {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (!s || !accentId.length) return;
    s.accentId = accentId;
    s.accentHex = hex ?: @"";
    s.accentHex2 = hex2 ?: @"";
    s.accentHex3 = hex3 ?: @"";
    s.themeIntensity = MIN(1.0, MAX(0.0, intensity));
    s.themeWheel = wheel;
    s.themeTexture = texture;
    NSArray* presets = [SlateSpacesManager accentPresets];
    for (NSInteger i = 0; i < (NSInteger)presets.count; ++i) {
        if ([presets[i][@"id"] isEqualToString:accentId]) { s.colour = i; break; }
    }
    [self saveSpaces];
    [self notifyChanged];
}

- (void)setSpaceSharesPinnedTabs:(NSString*)identifier shares:(BOOL)shares {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (!s) return;
    s.sharesPinnedTabs = shares;
    [self saveSpaces];
    [self notifyChanged];
}

- (void)setSpaceDownloads:(NSString*)identifier folder:(NSString*)folder {
    SlateSpace* s = [self spaceForIdentifier:identifier];
    if (s) {
        s.downloads = folder.length ? folder : nil;
        [self saveSpaces];
        [self notifyChanged];
    }
}

- (void)moveSpace:(NSString*)identifier toIndex:(NSInteger)toIndex {
    NSInteger fromIndex = [self indexOfSpace:identifier];
    if (fromIndex == NSNotFound || toIndex < 0 || toIndex >= (NSInteger)self.spaces.count || fromIndex == toIndex) return;

    SlateSpace* space = self.spaces[fromIndex];
    [self.spaces removeObjectAtIndex:fromIndex];
    [self.spaces insertObject:space atIndex:toIndex];
    [self saveSpaces];
    [self notifyChanged];
}

- (NSArray<SlateSpace*>*)spacesSharingDataWith:(NSString*)identifier {
    SlateSpace* target = [self spaceForIdentifier:identifier];
    if (!target) return @[];
    NSString* key = [target resolvedDataStoreKey];
    NSMutableArray<SlateSpace*>* group = [NSMutableArray array];
    for (SlateSpace* s in self.spaces) {
        if ([[s resolvedDataStoreKey] isEqualToString:key]) {
            [group addObject:s];
        }
    }
    return group;
}

- (BOOL)spaceHasIsolatedStore:(SlateSpace*)space {
    if (!space) return NO;
    return ![[space resolvedDataStoreKey] isEqualToString:kFirstSpaceUUID];
}

// Slate note: Spaces sharing the primary data group use the default store; isolated Spaces and
// secondary data groups request a persistent store keyed by their resolved UUID.
- (WKWebsiteDataStore*)dataStoreForSpace:(SlateSpace*)space {
    if (!space) return [WKWebsiteDataStore defaultDataStore];
    NSString* key = [space resolvedDataStoreKey];
    if ([key isEqualToString:kFirstSpaceUUID]) {
        return [WKWebsiteDataStore defaultDataStore];
    }
    if (self.stores[key]) {
        return self.stores[key];
    }
    NSUUID* uuid = [[NSUUID alloc] initWithUUIDString:key];
    if (!uuid) return [WKWebsiteDataStore defaultDataStore];

    if (@available(macOS 10.15, *)) {
        WKWebsiteDataStore* store = [WKWebsiteDataStore dataStoreForIdentifier:uuid];
        if (store) {
            self.stores[key] = store;
            return store;
        }
    }
    return [WKWebsiteDataStore defaultDataStore];
}

- (void)clearWebsiteDataForSpaceId:(NSString*)identifier completion:(void (^)(void))completion {
    SlateSpace* space = [self spaceForIdentifier:identifier];
    WKWebsiteDataStore* store = [self dataStoreForSpace:space];
    if (!store) {
        if (completion) completion();
        return;
    }
    NSSet* everything = [WKWebsiteDataStore allWebsiteDataTypes];
    NSDate* epoch = [NSDate dateWithTimeIntervalSince1970:0];
    [store removeDataOfTypes:everything modifiedSince:epoch completionHandler:^{
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), completion);
        }
    }];
}

- (void)eraseStoreForSpaceId:(NSString*)identifier {
    if (!identifier.length || [identifier isEqualToString:kFirstSpaceUUID]) return;

    NSUUID* uuid = [[NSUUID alloc] initWithUUIDString:identifier];
    WKWebsiteDataStore* store = self.stores[identifier];
    if (!store && uuid) {
        if (@available(macOS 10.15, *)) {
            store = [WKWebsiteDataStore dataStoreForIdentifier:uuid];
        }
    }
    if (store) {
        NSSet* everything = [WKWebsiteDataStore allWebsiteDataTypes];
        NSDate* epoch = [NSDate dateWithTimeIntervalSince1970:0];
        [store removeDataOfTypes:everything modifiedSince:epoch completionHandler:^{}];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [store removeDataOfTypes:everything modifiedSince:epoch completionHandler:^{}];
        });
        [self.stores removeObjectForKey:identifier];
    }
    if (uuid) {
        if (@available(macOS 14.0, *)) {
            [WKWebsiteDataStore removeDataStoreForIdentifier:uuid completionHandler:^(NSError* _Nullable error) {}];
        }
    }
}

#pragma mark - Persistence

static NSString* SpacesFilePath() {
    NSString* env = NSProcessInfo.processInfo.environment[@"SLATE_DATA_DIR"];
    NSString* dir = (env.length && env.isAbsolutePath) ? env : [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Slate"];
    return [dir stringByAppendingPathComponent:@"spaces.json"];
}

- (void)loadSpaces {
    [self.spaces removeAllObjects];
    [self.parkedTabs removeAllObjects];
    [self.parkedGroups removeAllObjects];
    [self.parkedSplits removeAllObjects];

    NSString* path = SpacesFilePath();
    NSData* data = [NSData dataWithContentsOfFile:path];
    if (data.length) {
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([json isKindOfClass:NSDictionary.class]) {
            if ([json[@"currentSpaceId"] isKindOfClass:NSString.class]) {
                _currentSpaceId = json[@"currentSpaceId"];
            }
            if ([json[@"defaultSpaceId"] isKindOfClass:NSString.class]) {
                _defaultSpaceId = json[@"defaultSpaceId"];
            }
            if ([json[@"spacesFollowAppearance"] isKindOfClass:NSNumber.class]) {
                _spacesFollowAppearance = [json[@"spacesFollowAppearance"] boolValue];
            }
            if ([json[@"showSpaceSwitcher"] isKindOfClass:NSNumber.class]) {
                _showSpaceSwitcher = [json[@"showSpaceSwitcher"] boolValue];
            }
            if ([json[@"spaces"] isKindOfClass:NSArray.class]) {
                for (id item in json[@"spaces"]) {
                    SlateSpace* s = [SlateSpace fromDictionary:item];
                    if (s) [self.spaces addObject:s];
                }
            }
            if ([json[@"parkedTabs"] isKindOfClass:NSDictionary.class]) {
                for (NSString* key in json[@"parkedTabs"]) {
                    id list = json[@"parkedTabs"][key];
                    if ([list isKindOfClass:NSArray.class]) {
                        self.parkedTabs[key] = [NSMutableArray arrayWithArray:list];
                    }
                }
            }
            if ([json[@"parkedGroups"] isKindOfClass:NSDictionary.class]) {
                for (NSString* key in json[@"parkedGroups"]) {
                    id list = json[@"parkedGroups"][key];
                    if ([list isKindOfClass:NSArray.class]) {
                        self.parkedGroups[key] = [NSMutableArray arrayWithArray:list];
                    }
                }
            }
            if ([json[@"parkedSplits"] isKindOfClass:NSDictionary.class]) {
                for (NSString* key in json[@"parkedSplits"]) {
                    id list = json[@"parkedSplits"][key];
                    if ([list isKindOfClass:NSArray.class]) {
                        self.parkedSplits[key] = [NSMutableArray arrayWithArray:list];
                    }
                }
            }
        }
    }

    // Ensure the primary space always exists at index 0
    BOOL hasFirst = NO;
    for (SlateSpace* s in self.spaces) {
        if (s.isFirst) { hasFirst = YES; break; }
    }
    if (!hasFirst) {
        SlateSpace* first = [[SlateSpace alloc] init];
        first.identifier = kFirstSpaceUUID;
        first.name = @"Personal";
        first.colour = 0;
        first.accentId = @"graphite";
        first.icon = @"house";
        first.sharesSignIns = YES;
        [self.spaces insertObject:first atIndex:0];
    }

    if (![self spaceForIdentifier:self.defaultSpaceId]) {
        self.defaultSpaceId = self.spaces.firstObject.identifier;
    }
    if (![self spaceForIdentifier:self.currentSpaceId]) {
        self.currentSpaceId = self.defaultSpaceId ?: self.spaces.firstObject.identifier;
    }
}

- (void)saveSpaces {
    NSMutableArray* spacesArray = [NSMutableArray array];
    for (SlateSpace* s in self.spaces) {
        [spacesArray addObject:[s dictionaryRepresentation]];
    }

    NSMutableDictionary* root = [NSMutableDictionary dictionary];
    root[@"version"] = @2;
    root[@"currentSpaceId"] = self.currentSpaceId ?: kFirstSpaceUUID;
    root[@"defaultSpaceId"] = self.defaultSpaceId ?: kFirstSpaceUUID;
    root[@"spacesFollowAppearance"] = @(self.spacesFollowAppearance);
    root[@"showSpaceSwitcher"] = @(self.showSpaceSwitcher);
    root[@"spaces"] = spacesArray;
    root[@"parkedTabs"] = self.parkedTabs ?: @{};
    root[@"parkedGroups"] = self.parkedGroups ?: @{};
    root[@"parkedSplits"] = self.parkedSplits ?: @{};

    NSData* data = [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted error:nil];
    if (data) {
        NSString* path = SpacesFilePath();
        [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        [data writeToFile:path atomically:YES];
    }
}

@end
