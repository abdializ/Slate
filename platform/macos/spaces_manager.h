// File purpose: Declares workspace metadata, per-space visual accents, parked tab and group records,
// local persistence, and shared versus isolated website data stores.

#pragma once
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

extern NSString* const SlateSpacesDidChangeNotification;

// Slate note: sharesSignIns and dataGroupId choose shared versus isolated website storage;
// accentId/accentHex/accentHex2 define an optional per-space chrome accent; downloads stores
// an optional per-space folder preference.
@interface SlateSpace : NSObject

@property (nonatomic, copy) NSString* identifier;
@property (nonatomic, copy) NSString* name;
@property (nonatomic, assign) NSInteger colour;
@property (nonatomic, copy) NSString* accentId;
@property (nonatomic, copy) NSString* accentHex;
@property (nonatomic, copy) NSString* accentHex2;
@property (nonatomic, copy) NSString* icon;
@property (nonatomic, assign) BOOL sharesSignIns;
@property (nonatomic, copy) NSString* dataGroupId;
@property (nonatomic, assign) BOOL sharesPinnedTabs;
@property (nonatomic, copy) NSString* downloads;

+ (NSString*)firstSpaceIdentifier;
- (BOOL)isFirst;
- (NSString*)symbol;
- (NSString*)resolvedDataStoreKey;

- (NSDictionary*)dictionaryRepresentation;
+ (instancetype)fromDictionary:(NSDictionary*)dict;

@end

@interface SlateSpacesManager : NSObject

@property (nonatomic, strong, readonly) NSMutableArray<SlateSpace*>* spaces;
@property (nonatomic, copy) NSString* currentSpaceId;
@property (nonatomic, copy) NSString* defaultSpaceId;
@property (nonatomic, assign) BOOL spacesFollowAppearance;
@property (nonatomic, assign) BOOL showSpaceSwitcher;
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString*, NSMutableArray<NSDictionary*>*>* parkedTabs;
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString*, NSMutableArray<NSDictionary*>*>* parkedGroups;

+ (instancetype)sharedManager;

- (SlateSpace*)currentSpace;
- (SlateSpace*)spaceForIdentifier:(NSString*)identifier;
- (NSInteger)indexOfSpace:(NSString*)identifier;

- (SlateSpace*)addSpaceNamed:(NSString*)name icon:(NSString*)icon sharesSignIns:(BOOL)sharesSignIns;
- (SlateSpace*)addSpaceNamed:(NSString*)name
                        icon:(NSString*)icon
                    accentId:(NSString*)accentId
               sharesSignIns:(BOOL)sharesSignIns
        shareDataWithSpaceId:(NSString*)shareSpaceId;
- (BOOL)deleteSpace:(NSString*)identifier;
- (void)renameSpace:(NSString*)identifier toName:(NSString*)name;
- (void)setSpaceIcon:(NSString*)identifier icon:(NSString*)icon;
- (void)setSpaceAccent:(NSString*)identifier accentId:(NSString*)accentId hex:(NSString*)hex hex2:(NSString*)hex2;
- (void)setSpaceSharesPinnedTabs:(NSString*)identifier shares:(BOOL)shares;
- (void)setSpaceDownloads:(NSString*)identifier folder:(NSString*)folder;
- (void)moveSpace:(NSString*)identifier toIndex:(NSInteger)toIndex;

- (NSArray<SlateSpace*>*)spacesSharingDataWith:(NSString*)identifier;
- (BOOL)spaceHasIsolatedStore:(SlateSpace*)space;
- (WKWebsiteDataStore*)dataStoreForSpace:(SlateSpace*)space;
- (void)eraseStoreForSpaceId:(NSString*)identifier;
- (void)clearWebsiteDataForSpaceId:(NSString*)identifier completion:(void (^)(void))completion;

- (NSString*)freeIcon;
- (NSString*)unusedAccentId;
+ (NSArray<NSString*>*)availableIcons;
+ (NSArray<NSString*>*)availableIconNames;
+ (NSArray<NSDictionary*>*)accentPresets;
+ (NSColor*)swatchColorForAccentId:(NSString*)accentId hex:(NSString*)hex;

- (void)loadSpaces;
- (void)saveSpaces;

@end
