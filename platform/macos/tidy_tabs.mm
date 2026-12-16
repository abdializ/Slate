// File purpose: Implements SlateTidyPlanner (local semantic/topic/site tab clustering) and
// SlateTidyDividerBar (minimalist Slate hairline with animated broom sweep & sine wave).

#import "platform/macos/tidy_tabs.h"
#import <QuartzCore/QuartzCore.h>
#include <cmath>

@implementation SlateTidyTabInput
+ (instancetype)tabWithId:(uint64_t)tabId title:(NSString*)title url:(NSString*)url {
    SlateTidyTabInput* item = [[SlateTidyTabInput alloc] init];
    item.tabId = tabId;
    item.title = title ?: @"";
    item.url = url ?: @"";
    NSURL* parsed = url.length ? [NSURL URLWithString:url] : nil;
    NSString* h = parsed.host.lowercaseString ?: @"";
    if ([h hasPrefix:@"www."]) h = [h substringFromIndex:4];
    if ([h hasPrefix:@"m."]) h = [h substringFromIndex:2];
    item.host = h;
    return item;
}
@end

@implementation SlateTidyExistingGroup
+ (instancetype)groupWithId:(NSString*)groupId name:(NSString*)name colorId:(NSString*)colorId {
    SlateTidyExistingGroup* g = [[SlateTidyExistingGroup alloc] init];
    g.groupId = groupId ?: @"";
    g.name = name ?: @"";
    g.colorId = colorId ?: @"slate";
    return g;
}
@end

@implementation SlateTidyGroupProposal
@end

@implementation SlateTidyPlan
- (BOOL)isEmpty {
    return self.joins.count == 0 && self.proposedGroups.count == 0;
}
- (NSUInteger)groupedTabCount {
    NSUInteger n = 0;
    for (NSArray<NSNumber*>* list in self.joins.allValues) n += list.count;
    for (SlateTidyGroupProposal* p in self.proposedGroups) n += p.tabIds.count;
    return n;
}
@end

#pragma mark - Local Smart Topic & Domain Classifier

namespace {

static NSString* NormalizeKey(NSString* raw) {
    if (!raw.length) return @"";
    NSString* folded = [raw stringByFoldingWithOptions:(NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch)
                                                locale:NSLocale.currentLocale];
    return [folded stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSString* CleanBrandForHost(NSString* host) {
    if (!host.length) return @"";
    static NSDictionary<NSString*, NSString*>* kBrands = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kBrands = @{
            @"github.com": @"GitHub",
            @"gitlab.com": @"GitLab",
            @"stackoverflow.com": @"Stack Overflow",
            @"youtube.com": @"YouTube",
            @"youtu.be": @"YouTube",
            @"chatgpt.com": @"ChatGPT",
            @"openai.com": @"OpenAI",
            @"claude.ai": @"Claude",
            @"anthropic.com": @"Claude",
            @"gemini.google.com": @"Gemini",
            @"perplexity.ai": @"Perplexity",
            @"linkedin.com": @"LinkedIn",
            @"x.com": @"X",
            @"twitter.com": @"X",
            @"instagram.com": @"Instagram",
            @"reddit.com": @"Reddit",
            @"twitch.tv": @"Twitch",
            @"kick.com": @"Kick",
            @"figma.com": @"Figma",
            @"notion.so": @"Notion",
            @"notion.site": @"Notion",
            @"linear.app": @"Linear",
            @"slack.com": @"Slack",
            @"docs.google.com": @"Google Docs",
            @"sheets.google.com": @"Google Sheets",
            @"slides.google.com": @"Google Slides",
            @"drive.google.com": @"Google Drive",
            @"mail.google.com": @"Gmail",
            @"calendar.google.com": @"Calendar",
            @"amazon.com": @"Amazon",
            @"espn.com": @"ESPN",
            @"cnn.com": @"CNN",
            @"nytimes.com": @"NYTimes",
            @"wikipedia.org": @"Wikipedia",
            @"en.wikipedia.org": @"Wikipedia",
            @"spotify.com": @"Spotify",
            @"open.spotify.com": @"Spotify",
            @"netflix.com": @"Netflix",
            @"disneyplus.com": @"Disney+",
            @"peacocktv.com": @"Peacock",
            @"paramountplus.com": @"Paramount+",
            @"developer.apple.com": @"Apple Docs",
            @"developer.mozilla.org": @"MDN",
            @"news.ycombinator.com": @"Hacker News",
            @"localhost": @"Local Dev",
            @"127.0.0.1": @"Local Dev"
        };
    });
    if (kBrands[host]) return kBrands[host];
    // Match suffix for subdomains (e.g. en.wikipedia.org, sub.notion.so)
    for (NSString* suffix in kBrands) {
        if ([host hasSuffix:[@"." stringByAppendingString:suffix]]) {
            return kBrands[suffix];
        }
    }
    NSArray<NSString*>* parts = [host componentsSeparatedByString:@"."];
    NSString* core = host;
    if (parts.count >= 2) {
        NSString* second = parts[parts.count - 2];
        NSString* tld = parts.lastObject;
        if (parts.count >= 3 && second.length <= 3 && tld.length <= 2) {
            core = parts[parts.count - 3];
        } else {
            core = second;
        }
    }
    if (!core.length) return @"";
    if (core.length <= 3) return core.uppercaseString;
    return [[core substringToIndex:1].uppercaseString stringByAppendingString:[core substringFromIndex:1]];
}

static NSString* SemanticCategoryForTab(SlateTidyTabInput* tab) {
    NSString* host = tab.host ?: @"";
    NSString* urlLower = tab.url.lowercaseString ?: @"";
    NSString* titleLower = tab.title.lowercaseString ?: @"";

    BOOL (^hostMatches)(NSArray<NSString*>*) = ^BOOL(NSArray<NSString*>* domains) {
        for (NSString* d in domains) {
            if ([host isEqualToString:d] || [host hasSuffix:[@"." stringByAppendingString:d]]) return YES;
        }
        return NO;
    };

    if ([urlLower hasPrefix:@"slate://chat"] ||
        hostMatches(@[@"chatgpt.com", @"openai.com", @"claude.ai", @"anthropic.com", @"gemini.google.com",
                      @"perplexity.ai", @"poe.com", @"huggingface.co", @"grok.com", @"x.ai", @"deepseek.com"])) {
        return @"AI";
    }
    if (hostMatches(@[@"github.com", @"gitlab.com", @"bitbucket.org", @"stackoverflow.com", @"stackexchange.com",
                      @"developer.apple.com", @"developer.mozilla.org", @"npmjs.com", @"pypi.org", @"crates.io",
                      @"vercel.com", @"cloudflare.com", @"supabase.com", @"netlify.com", @"render.com",
                      @"codepen.io", @"replit.com", @"codesandbox.io", @"news.ycombinator.com", @"localhost", @"127.0.0.1"]) ||
        [host hasPrefix:@"docs."]) {
        return @"Coding";
    }
    if (hostMatches(@[@"figma.com", @"notion.so", @"notion.site", @"linear.app", @"slack.com", @"trello.com",
                      @"asana.com", @"airtable.com", @"miro.com", @"canva.com", @"docs.google.com",
                      @"sheets.google.com", @"slides.google.com", @"drive.google.com", @"atlassian.net", @"dropbox.com"])) {
        return @"Workspace";
    }
    if (hostMatches(@[@"youtube.com", @"youtu.be", @"twitch.tv", @"kick.com", @"netflix.com", @"disneyplus.com",
                      @"hulu.com", @"max.com", @"peacocktv.com", @"paramountplus.com", @"primevideo.com",
                      @"spotify.com", @"music.apple.com", @"soundcloud.com", @"vimeo.com", @"crunchyroll.com"])) {
        return @"Watch & Listen";
    }
    if (hostMatches(@[@"x.com", @"twitter.com", @"instagram.com", @"reddit.com", @"threads.net", @"linkedin.com",
                      @"facebook.com", @"tiktok.com", @"discord.com", @"bsky.app", @"pinterest.com"])) {
        return @"Social";
    }
    if (hostMatches(@[@"amazon.com", @"ebay.com", @"bestbuy.com", @"target.com", @"walmart.com", @"etsy.com",
                      @"nike.com", @"adidas.com", @"ikea.com", @"homedepot.com", @"costco.com", @"wayfair.com",
                      @"wirecutter.com", @"newegg.com"]) ||
        [urlLower containsString:@"/shop"] || [urlLower containsString:@"/cart"] || [urlLower containsString:@"/product/"]) {
        return @"Shopping";
    }
    if (hostMatches(@[@"espn.com", @"nba.com", @"nfl.com", @"mlb.com", @"nhl.com", @"fifa.com", @"uefa.com",
                      @"bleacherreport.com", @"theathletic.com", @"cbssports.com", @"transfermarkt.com", @"chess.com", @"lichess.org"])) {
        return @"Sports & Games";
    }
    if (hostMatches(@[@"cnn.com", @"nytimes.com", @"bbc.com", @"bbc.co.uk", @"theguardian.com", @"reuters.com",
                      @"apnews.com", @"theverge.com", @"techcrunch.com", @"arstechnica.com", @"bloomberg.com",
                      @"wsj.com", @"washingtonpost.com", @"substack.com", @"medium.com", @"wired.com"])) {
        return @"News & Reading";
    }
    if (hostMatches(@[@"wikipedia.org", @"arxiv.org", @"scholar.google.com", @"pubmed.ncbi.nlm.nih.gov",
                      @"britannica.com", @"jstor.org", @"coursera.org", @"khanacademy.org", @"udemy.com",
                      @"canvas.instructure.com", @"blackboard.com"])) {
        return @"Research";
    }
    if (hostMatches(@[@"mail.google.com", @"calendar.google.com", @"outlook.live.com", @"outlook.office.com",
                      @"proton.me", @"fastmail.com", @"icloud.com"])) {
        return @"Mail & Calendar";
    }
    if (hostMatches(@[@"chase.com", @"bankofamerica.com", @"wellsfargo.com", @"americanexpress.com", @"capitalone.com",
                      @"fidelity.com", @"schwab.com", @"robinhood.com", @"coinbase.com", @"finance.yahoo.com",
                      @"stripe.com", @"paypal.com", @"venmo.com", @"tradingview.com"])) {
        return @"Finance";
    }
    if (hostMatches(@[@"airbnb.com", @"expedia.com", @"booking.com", @"hotels.com", @"kayak.com", @"skyscanner.com",
                      @"delta.com", @"united.com", @"aa.com", @"southwest.com", @"uber.com", @"maps.google.com", @"tripadvisor.com"])) {
        return @"Travel";
    }
    // Lightweight title fallback for generic search pages
    if ([titleLower containsString:@"flight"] || [titleLower containsString:@"hotel"] || [titleLower containsString:@"airbnb"]) {
        return @"Travel";
    }
    if ([titleLower containsString:@"review"] || [titleLower containsString:@"buy "] || [titleLower containsString:@"price"]) {
        return @"Shopping";
    }
    return nil;
}

static NSString* CleanedTitleForTokens(NSString* rawTitle) {
    if (!rawTitle.length) return @"";
    NSString* t = [rawTitle stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // Strip leading notification badges like "(38) " or "[2] "
    if ([t hasPrefix:@"("]) {
        NSRange close = [t rangeOfString:@")"];
        if (close.location != NSNotFound && close.location <= 6) {
            t = [[t substringFromIndex:close.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        }
    }
    // Strip trailing site separators like " - Google Search", " | YouTube", " — Wikipedia"
    for (NSString* sep in @[@" - ", @" | ", @" — ", @" · ", @" :: "]) {
        NSRange r = [t rangeOfString:sep options:NSBackwardsSearch];
        if (r.location != NSNotFound && r.location >= 6) {
            t = [t substringToIndex:r.location];
        }
    }
    return t;
}

static NSArray<NSString*>* MeaningfulTokens(NSString* rawTitle) {
    static NSSet<NSString*>* kStop = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kStop = [NSSet setWithArray:@[
            @"the", @"and", @"for", @"with", @"from", @"that", @"this", @"your", @"you", @"are",
            @"was", @"were", @"have", @"has", @"had", @"not", @"but", @"all", @"any", @"can",
            @"will", @"just", @"into", @"over", @"about", @"what", @"when", @"where", @"why", @"how",
            @"best", @"top", @"new", @"more", @"home", @"page", @"tab", @"untitled", @"blank",
            @"search", @"google", @"bing", @"duckduckgo", @"yahoo", @"com", @"org", @"net", @"www",
            @"login", @"sign", @"signin", @"signup", @"account", @"profile", @"settings", @"dashboard",
            @"watch", @"video", @"videos", @"official", @"site", @"website", @"online", @"free",
            @"guide", @"article", @"post", @"blog", @"news", @"feed", @"home", @"index", @"view",
            @"get", @"use", @"using", @"make", @"should", @"look", @"buying", @"deals", @"amazing",
            @"reviews", @"review", @"compare", @"vs", @"2024", @"2025", @"2026", @"2027"
        ]];
    });
    NSString* cleaned = CleanedTitleForTokens(rawTitle).lowercaseString;
    NSCharacterSet* nonAlphaNum = [NSCharacterSet alphanumericCharacterSet].invertedSet;
    NSArray<NSString*>* parts = [cleaned componentsSeparatedByCharactersInSet:nonAlphaNum];
    NSMutableArray<NSString*>* out = [NSMutableArray array];
    NSMutableSet<NSString*>* seen = [NSMutableSet set];
    for (NSString* raw in parts) {
        NSString* w = raw;
        if (w.length < 4) continue;
        // Very light plural stemmer ("toasters" -> "toaster", "movies" -> "movie")
        if (w.length >= 5 && [w hasSuffix:@"s"] && ![w hasSuffix:@"ss"] && ![w hasSuffix:@"us"] && ![w hasSuffix:@"is"]) {
            w = [w substringToIndex:w.length - 1];
        }
        if ([kStop containsObject:w] || [seen containsObject:w]) continue;
        [seen addObject:w];
        [out addObject:w];
    }
    return out;
}

static NSString* TitleCaseToken(NSString* token) {
    if (!token.length) return @"";
    if (token.length <= 2) return token.uppercaseString;
    return [[token substringToIndex:1].uppercaseString stringByAppendingString:[token substringFromIndex:1]];
}

static NSArray<NSString*>* SlateGroupColorCycle() {
    return @[@"blue", @"purple", @"green", @"cyan", @"orange", @"pink", @"yellow", @"grey"];
}

} // namespace

@implementation SlateTidyPlanner

+ (NSUInteger)minimumLooseTabs {
    return 3;
}

+ (BOOL)shouldOfferTidyForLooseTabIds:(NSArray<NSNumber*>*)looseTabIds
                       previouslyTidied:(nullable NSSet<NSNumber*>*)previouslyTidiedIds {
    if (looseTabIds.count < [self minimumLooseTabs]) return NO;
    if (!previouslyTidiedIds || previouslyTidiedIds.count == 0) return YES;
    for (NSNumber* tid in looseTabIds) {
        if (![previouslyTidiedIds containsObject:tid]) return YES;
    }
    return NO;
}

+ (SlateTidyPlan*)planForTabs:(NSArray<SlateTidyTabInput*>*)tabs
               existingGroups:(NSArray<SlateTidyExistingGroup*>*)existingGroups {
    SlateTidyPlan* plan = [[SlateTidyPlan alloc] init];
    if (tabs.count == 0) {
        plan.joins = @{};
        plan.proposedGroups = @[];
        plan.remainingLooseTabIds = @[];
        return plan;
    }

    // Track original order so new groups preserve sidebar appearance order.
    NSMutableDictionary<NSNumber*, NSNumber*>* indexById = [NSMutableDictionary dictionaryWithCapacity:tabs.count];
    for (NSUInteger i = 0; i < tabs.count; ++i) {
        indexById[@(tabs[i].tabId)] = @(i);
    }

    // Build normalized lookup of existing groups.
    NSMutableDictionary<NSString*, NSString*>* existingByKey = [NSMutableDictionary dictionary];
    NSMutableSet<NSString*>* usedColors = [NSMutableSet set];
    for (SlateTidyExistingGroup* g in existingGroups) {
        NSString* k = NormalizeKey(g.name);
        if (k.length && !existingByKey[k]) existingByKey[k] = g.groupId;
        if (g.colorId.length) [usedColors addObject:g.colorId];
    }

    NSMutableDictionary<NSString*, NSMutableArray<NSNumber*>*>* joins = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber*>* assigned = [NSMutableSet set];

    auto assignToExisting = ^(SlateTidyTabInput* tab, NSString* groupId) {
        if (!groupId.length) return;
        NSMutableArray<NSNumber*>* bucket = joins[groupId];
        if (!bucket) {
            bucket = [NSMutableArray array];
            joins[groupId] = bucket;
        }
        [bucket addObject:@(tab.tabId)];
        [assigned addObject:@(tab.tabId)];
    };

    // Pass 1: Join any loose tab whose brand, semantic category, or title keyword matches an existing group.
    for (SlateTidyTabInput* tab in tabs) {
        NSString* brand = CleanBrandForHost(tab.host);
        NSString* brandKey = NormalizeKey(brand);
        if (brandKey.length && existingByKey[brandKey]) {
            assignToExisting(tab, existingByKey[brandKey]);
            continue;
        }
        NSString* cat = SemanticCategoryForTab(tab);
        NSString* catKey = NormalizeKey(cat);
        if (catKey.length && existingByKey[catKey]) {
            assignToExisting(tab, existingByKey[catKey]);
            continue;
        }
        for (NSString* tok in MeaningfulTokens(tab.title)) {
            if (existingByKey[tok]) {
                assignToExisting(tab, existingByKey[tok]);
                break;
            }
        }
    }

    // Collect still-unassigned tabs.
    NSMutableArray<SlateTidyTabInput*>* pool = [NSMutableArray array];
    for (SlateTidyTabInput* tab in tabs) {
        if (![assigned containsObject:@(tab.tabId)]) [pool addObject:tab];
    }

    NSMutableArray<NSMutableDictionary*>* rawProposals = [NSMutableArray array]; // @{@"name":, @"tabs": NSMutableArray<NSNumber*>}

    // Pass 2: Cross-site shared topic keyword clustering (e.g. "Toaster" across Google + Wirecutter + Amazon).
    NSMutableDictionary<NSString*, NSMutableArray<SlateTidyTabInput*>*>* tokenBuckets = [NSMutableDictionary dictionary];
    for (SlateTidyTabInput* tab in pool) {
        for (NSString* tok in MeaningfulTokens(tab.title)) {
            NSMutableArray<SlateTidyTabInput*>* b = tokenBuckets[tok];
            if (!b) { b = [NSMutableArray array]; tokenBuckets[tok] = b; }
            [b addObject:tab];
        }
    }
    // Sort candidate shared topics by (distinct host count, total tab count) descending.
    NSArray<NSString*>* candidateTokens = [tokenBuckets.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
        NSArray<SlateTidyTabInput*>* la = tokenBuckets[a];
        NSArray<SlateTidyTabInput*>* lb = tokenBuckets[b];
        NSMutableSet<NSString*>* ha = [NSMutableSet set];
        NSMutableSet<NSString*>* hb = [NSMutableSet set];
        for (SlateTidyTabInput* t in la) if (t.host.length) [ha addObject:t.host];
        for (SlateTidyTabInput* t in lb) if (t.host.length) [hb addObject:t.host];
        if (ha.count != hb.count) return ha.count > hb.count ? NSOrderedAscending : NSOrderedDescending;
        if (la.count != lb.count) return la.count > lb.count ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];

    for (NSString* tok in candidateTokens) {
        NSMutableArray<SlateTidyTabInput*>* members = [NSMutableArray array];
        NSMutableSet<NSString*>* hosts = [NSMutableSet set];
        for (SlateTidyTabInput* t in tokenBuckets[tok]) {
            if ([assigned containsObject:@(t.tabId)]) continue;
            [members addObject:t];
            if (t.host.length) [hosts addObject:t.host];
        }
        // Only promote a cross-site topic cluster when >= 2 unassigned tabs span >= 2 distinct hosts
        // (single-site clusters are cleaner named after the brand in Pass 3).
        if (members.count >= 2 && hosts.count >= 2) {
            NSMutableArray<NSNumber*>* ids = [NSMutableArray arrayWithCapacity:members.count];
            for (SlateTidyTabInput* t in members) {
                [assigned addObject:@(t.tabId)];
                [ids addObject:@(t.tabId)];
            }
            [rawProposals addObject:[@{@"name": TitleCaseToken(tok), @"tabs": ids} mutableCopy]];
        }
    }

    // Pass 3: Same-brand / same-site grouping when >= 2 unassigned tabs share a clean site brand.
    NSMutableDictionary<NSString*, NSMutableArray<SlateTidyTabInput*>*>* brandBuckets = [NSMutableDictionary dictionary];
    NSMutableArray<NSString*>* brandOrder = [NSMutableArray array];
    for (SlateTidyTabInput* tab in pool) {
        if ([assigned containsObject:@(tab.tabId)]) continue;
        NSString* brand = CleanBrandForHost(tab.host);
        if (!brand.length || [brand isEqualToString:@"Google"]) continue; // Generic Google searches flow to Pass 4/loose
        if (!brandBuckets[brand]) {
            brandBuckets[brand] = [NSMutableArray array];
            [brandOrder addObject:brand];
        }
        [brandBuckets[brand] addObject:tab];
    }
    for (NSString* brand in brandOrder) {
        NSArray<SlateTidyTabInput*>* members = brandBuckets[brand];
        if (members.count >= 2) {
            NSMutableArray<NSNumber*>* ids = [NSMutableArray arrayWithCapacity:members.count];
            for (SlateTidyTabInput* t in members) {
                [assigned addObject:@(t.tabId)];
                [ids addObject:@(t.tabId)];
            }
            [rawProposals addObject:[@{@"name": brand, @"tabs": ids} mutableCopy]];
        }
    }

    // Pass 4: Broad semantic category clustering for remaining related tabs across sites.
    NSMutableDictionary<NSString*, NSMutableArray<SlateTidyTabInput*>*>* catBuckets = [NSMutableDictionary dictionary];
    NSMutableArray<NSString*>* catOrder = [NSMutableArray array];
    for (SlateTidyTabInput* tab in pool) {
        if ([assigned containsObject:@(tab.tabId)]) continue;
        NSString* cat = SemanticCategoryForTab(tab);
        if (!cat.length) continue;
        if (!catBuckets[cat]) {
            catBuckets[cat] = [NSMutableArray array];
            [catOrder addObject:cat];
        }
        [catBuckets[cat] addObject:tab];
    }
    for (NSString* cat in catOrder) {
        NSArray<SlateTidyTabInput*>* members = catBuckets[cat];
        if (members.count >= 2) {
            NSMutableArray<NSNumber*>* ids = [NSMutableArray arrayWithCapacity:members.count];
            for (SlateTidyTabInput* t in members) {
                [assigned addObject:@(t.tabId)];
                [ids addObject:@(t.tabId)];
            }
            [rawProposals addObject:[@{@"name": cat, @"tabs": ids} mutableCopy]];
        }
    }

    // Sort tabs inside each proposal and sort proposals by their first tab's original order.
    for (NSMutableDictionary* p in rawProposals) {
        NSMutableArray<NSNumber*>* ids = p[@"tabs"];
        [ids sortUsingComparator:^NSComparisonResult(NSNumber* a, NSNumber* b) {
            return [indexById[a] compare:indexById[b]];
        }];
    }
    [rawProposals sortUsingComparator:^NSComparisonResult(NSDictionary* a, NSDictionary* b) {
        NSNumber* fa = [(NSArray*)a[@"tabs"] firstObject];
        NSNumber* fb = [(NSArray*)b[@"tabs"] firstObject];
        return [indexById[fa] compare:indexById[fb]];
    }];

    // Assign distinct Slate group colors to each new group.
    NSArray<NSString*>* palette = SlateGroupColorCycle();
    NSUInteger colorCursor = 0;
    NSMutableArray<SlateTidyGroupProposal*>* finalProposals = [NSMutableArray arrayWithCapacity:rawProposals.count];
    for (NSDictionary* p in rawProposals) {
        NSString* chosenColor = nil;
        for (NSUInteger tries = 0; tries < palette.count; ++tries) {
            NSString* cand = palette[(colorCursor + tries) % palette.count];
            if (![usedColors containsObject:cand]) {
                chosenColor = cand;
                colorCursor = (colorCursor + tries + 1) % palette.count;
                break;
            }
        }
        if (!chosenColor) {
            chosenColor = palette[colorCursor % palette.count];
            colorCursor = (colorCursor + 1) % palette.count;
        }
        [usedColors addObject:chosenColor];

        SlateTidyGroupProposal* prop = [[SlateTidyGroupProposal alloc] init];
        prop.name = p[@"name"];
        prop.colorId = chosenColor;
        prop.tabIds = [p[@"tabs"] copy];
        [finalProposals addObject:prop];
    }

    // Sort joins in original tab order.
    NSMutableDictionary<NSString*, NSArray<NSNumber*>*>* finalJoins = [NSMutableDictionary dictionaryWithCapacity:joins.count];
    for (NSString* gid in joins) {
        NSArray<NSNumber*>* sorted = [joins[gid] sortedArrayUsingComparator:^NSComparisonResult(NSNumber* a, NSNumber* b) {
            return [indexById[a] compare:indexById[b]];
        }];
        finalJoins[gid] = sorted;
    }

    // Any remaining unassigned tabs stay cleanly loose above the groups.
    NSMutableArray<NSNumber*>* loose = [NSMutableArray array];
    for (SlateTidyTabInput* tab in tabs) {
        if (![assigned containsObject:@(tab.tabId)]) [loose addObject:@(tab.tabId)];
    }

    plan.joins = finalJoins;
    plan.proposedGroups = finalProposals;
    plan.remainingLooseTabIds = loose;
    return plan;
}

@end

#pragma mark - Vector Broom Glyph & Animated Sine-Wave Divider

namespace {

static NSImage* SlateBroomTemplateImage() {
    static NSImage* img = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        img = [NSImage imageWithSize:NSMakeSize(13.0, 13.0) flipped:YES drawingHandler:^BOOL(NSRect dst) {
            (void)dst;
            [NSColor.blackColor set];
            NSBezierPath* handle = [NSBezierPath bezierPath];
            handle.lineWidth = 1.15;
            handle.lineCapStyle = NSLineCapStyleRound;
            [handle moveToPoint:NSMakePoint(9.2, 1.2)];
            [handle lineToPoint:NSMakePoint(7.5, 6.2)];
            [handle stroke];

            NSBezierPath* band = [NSBezierPath bezierPath];
            [band moveToPoint:NSMakePoint(5.0, 6.4)];
            [band lineToPoint:NSMakePoint(8.3, 6.1)];
            [band lineToPoint:NSMakePoint(8.5, 7.0)];
            [band lineToPoint:NSMakePoint(4.7, 7.3)];
            [band closePath];
            [band fill];

            NSBezierPath* head = [NSBezierPath bezierPath];
            [head moveToPoint:NSMakePoint(4.3, 7.6)];
            [head lineToPoint:NSMakePoint(9.2, 7.4)];
            [head curveToPoint:NSMakePoint(9.8, 11.4)
                 controlPoint1:NSMakePoint(9.7, 8.9)
                 controlPoint2:NSMakePoint(9.8, 10.2)];
            [head lineToPoint:NSMakePoint(7.0, 11.2)];
            [head curveToPoint:NSMakePoint(2.8, 9.6)
                 controlPoint1:NSMakePoint(5.4, 10.8)
                 controlPoint2:NSMakePoint(3.9, 10.2)];
            [head curveToPoint:NSMakePoint(4.3, 7.6)
                 controlPoint1:NSMakePoint(3.4, 8.8)
                 controlPoint2:NSMakePoint(3.9, 8.1)];
            [head closePath];
            [head fill];

            NSGraphicsContext.currentContext.compositingOperation = NSCompositingOperationClear;
            NSBezierPath* cuts = [NSBezierPath bezierPath];
            cuts.lineWidth = 0.45;
            [cuts moveToPoint:NSMakePoint(5.9, 9.2)]; [cuts lineToPoint:NSMakePoint(6.8, 11.5)];
            [cuts moveToPoint:NSMakePoint(7.6, 9.1)]; [cuts lineToPoint:NSMakePoint(8.3, 11.6)];
            [cuts stroke];
            return YES;
        }];
        [img setTemplate:YES];
    });
    return img;
}

static const CGFloat kWavePeriod = 13.0;
static const CGFloat kWaveAmplitude = 2.6;
static const double kWaveCyclesPerSec = 4.8;
static const NSTimeInterval kWaveRampSec = 0.34;
static const NSTimeInterval kBroomSweepSec = 0.85;

} // namespace

@interface SlateDividerInlineButton : NSView
@property (nonatomic, strong) NSImageView* iconView;
@property (nonatomic, strong) NSTextField* labelView;
@property (nonatomic, strong) NSColor* inkColor;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL sweeping;
@property (nonatomic, assign) BOOL isBroom;
@property (nonatomic, strong, nullable) NSTrackingArea* hoverTrack;
@property (nonatomic, copy, nullable) void (^onPress)(void);
- (instancetype)initWithTitle:(NSString*)title symbol:(nullable NSString*)symbol isBroom:(BOOL)isBroom;
- (void)setSweeping:(BOOL)sweeping;
- (void)syncTint;
- (NSSize)preferredSize;
@end

@implementation SlateDividerInlineButton
- (instancetype)initWithTitle:(NSString*)title symbol:(nullable NSString*)symbol isBroom:(BOOL)isBroom {
    if (self = [super initWithFrame:NSZeroRect]) {
        self.wantsLayer = YES;
        self.isBroom = isBroom;

        _iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 13, 13)];
        _iconView.imageScaling = NSImageScaleProportionallyDown;
        _iconView.wantsLayer = YES;
        if (isBroom) {
            _iconView.image = SlateBroomTemplateImage();
        } else if (symbol.length) {
            if (@available(macOS 11.0, *)) {
                NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:9.5 weight:NSFontWeightSemibold];
                _iconView.image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title] imageWithSymbolConfiguration:cfg];
            }
        }
        [self addSubview:_iconView];

        _labelView = [NSTextField labelWithString:title ?: @""];
        _labelView.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
        [_labelView sizeToFit];
        [self addSubview:_labelView];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }
- (NSSize)preferredSize {
    const CGFloat iconW = self.iconView.image ? 13.0 : 0.0;
    const CGFloat gap = iconW > 0 ? 3.5 : 0.0;
    return NSMakeSize(ceil(iconW + gap + NSWidth(self.labelView.frame)), 18.0);
}
- (void)layout {
    [super layout];
    const CGFloat h = NSHeight(self.bounds);
    const CGFloat iconW = self.iconView.image ? 13.0 : 0.0;
    const CGFloat gap = iconW > 0 ? 3.5 : 0.0;
    if (iconW > 0) {
        self.iconView.frame = NSMakeRect(0, round((h - 13.0) * 0.5), 13.0, 13.0);
    }
    NSSize lsz = self.labelView.frame.size;
    self.labelView.frame = NSMakeRect(iconW + gap, round((h - lsz.height) * 0.5), lsz.width, lsz.height);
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
- (void)mouseEntered:(NSEvent*)event { (void)event; _hovered = YES; [self syncTint]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _hovered = NO; [self syncTint]; }
- (void)viewDidHide { [super viewDidHide]; _hovered = NO; [self syncTint]; }
- (void)mouseDown:(NSEvent*)event { (void)event; }
- (void)mouseUp:(NSEvent*)event {
    NSPoint local = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(local, self.bounds) && !self.sweeping && self.onPress) {
        self.onPress();
    }
}
- (void)syncTint {
    NSColor* base = self.inkColor ?: NSColor.labelColor;
    NSColor* tint = [base colorWithAlphaComponent:(self.hovered || self.sweeping) ? 0.92 : 0.44];
    self.labelView.textColor = tint;
    self.iconView.contentTintColor = tint;
}
- (void)setSweeping:(BOOL)sweeping {
    if (_sweeping == sweeping) return;
    _sweeping = sweeping;
    [self syncTint];
    if (!self.isBroom || !self.iconView.layer) return;
    CALayer* layer = self.iconView.layer;
    if (sweeping && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        // Rotate gently about the handle's upper anchor for a smooth sweep motion.
        CGRect f = layer.frame;
        layer.anchorPoint = CGPointMake(0.70, 0.12);
        layer.position = CGPointMake(CGRectGetMinX(f) + CGRectGetWidth(f) * 0.70,
                                     CGRectGetMinY(f) + CGRectGetHeight(f) * 0.12);
        CAKeyframeAnimation* anim = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
        const CGFloat tip = -30.0 * M_PI / 180.0;
        const CGFloat past = 7.0 * M_PI / 180.0;
        anim.values = @[@0.0, @(tip), @(tip), @(past), @0.0];
        anim.keyTimes = @[@0.0, @0.22, @0.40, @0.72, @1.0];
        anim.timingFunctions = @[
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]
        ];
        anim.duration = kBroomSweepSec;
        anim.repeatCount = HUGE_VALF;
        [layer addAnimation:anim forKey:@"slateBroomSweep"];
    } else {
        [layer removeAnimationForKey:@"slateBroomSweep"];
        layer.transform = CATransform3DIdentity;
        layer.anchorPoint = CGPointMake(0.5, 0.5);
        [self setNeedsLayout:YES];
    }
}
@end

@interface SlateTidyDividerBar ()
@property (nonatomic, strong) CALayer* flatLine;
@property (nonatomic, strong) CALayer* waveClip;
@property (nonatomic, strong) CAShapeLayer* waveLayer;
@property (nonatomic, strong) CALayer* actionSep;
@property (nonatomic, strong) SlateDividerInlineButton* tidyBtn;
@property (nonatomic, strong) SlateDividerInlineButton* undoBtn;
@property (nonatomic, strong) SlateDividerInlineButton* clearBtn;
@property (nonatomic, strong, nullable) NSTrackingArea* selfTrack;
@property (nonatomic, assign) BOOL selfHovered;
@property (nonatomic, assign) BOOL tidying;
@property (nonatomic, assign) BOOL waveActive;
@property (nonatomic, assign) CGFloat lastWaveWidth;
@end

@implementation SlateTidyDividerBar

- (instancetype)initWithFrame:(NSRect)frameRect {
    if (self = [super initWithFrame:frameRect]) {
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;

        _flatLine = [CALayer layer];
        _flatLine.actions = @{@"bounds": NSNull.null, @"position": NSNull.null, @"backgroundColor": NSNull.null, @"opacity": NSNull.null};
        [self.layer addSublayer:_flatLine];

        _waveClip = [CALayer layer];
        _waveClip.masksToBounds = YES;
        _waveClip.hidden = YES;
        _waveClip.actions = @{@"bounds": NSNull.null, @"position": NSNull.null, @"hidden": NSNull.null};
        [self.layer addSublayer:_waveClip];

        _waveLayer = [CAShapeLayer layer];
        _waveLayer.fillColor = nil;
        _waveLayer.lineWidth = 1.0;
        _waveLayer.lineCap = kCALineCapRound;
        _waveLayer.actions = @{@"bounds": NSNull.null, @"position": NSNull.null, @"path": NSNull.null, @"strokeColor": NSNull.null};
        [_waveClip addSublayer:_waveLayer];

        _actionSep = [CALayer layer];
        _actionSep.hidden = YES;
        _actionSep.actions = @{@"bounds": NSNull.null, @"position": NSNull.null, @"backgroundColor": NSNull.null, @"hidden": NSNull.null};
        [self.layer addSublayer:_actionSep];

        __weak SlateTidyDividerBar* weakSelf = self;
        _tidyBtn = [[SlateDividerInlineButton alloc] initWithTitle:@"Tidy" symbol:nil isBroom:YES];
        _tidyBtn.toolTip = @"Organize loose tabs into clean groups";
        _tidyBtn.alphaValue = 0.0;
        _tidyBtn.hidden = YES;
        _tidyBtn.onPress = ^{
            if (weakSelf.onTidy) weakSelf.onTidy();
        };
        [self addSubview:_tidyBtn];

        _undoBtn = [[SlateDividerInlineButton alloc] initWithTitle:@"Undo" symbol:@"arrow.uturn.backward" isBroom:NO];
        _undoBtn.toolTip = @"Undo last Tidy Tabs grouping";
        _undoBtn.alphaValue = 0.0;
        _undoBtn.hidden = YES;
        _undoBtn.onPress = ^{
            if (weakSelf.onUndoTidy) weakSelf.onUndoTidy();
        };
        [self addSubview:_undoBtn];

        _clearBtn = [[SlateDividerInlineButton alloc] initWithTitle:@"Clear" symbol:@"arrow.down" isBroom:NO];
        _clearBtn.toolTip = @"Close inactive unpinned tabs";
        _clearBtn.alphaValue = 0.0;
        _clearBtn.hidden = YES;
        _clearBtn.onPress = ^{
            if (weakSelf.onClear) weakSelf.onClear();
        };
        [self addSubview:_clearBtn];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.selfTrack) [self removeTrackingArea:self.selfTrack];
    self.selfTrack = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                    owner:self
                                                 userInfo:nil];
    [self addTrackingArea:self.selfTrack];
}

- (void)mouseEntered:(NSEvent*)event { (void)event; _selfHovered = YES; [self refreshAppearance]; }
- (void)mouseExited:(NSEvent*)event { (void)event; _selfHovered = NO; [self refreshAppearance]; }

- (CGPathRef)newWavePathForWidth:(CGFloat)w amplitude:(CGFloat)amp {
    CGMutablePathRef p = CGPathCreateMutable();
    const CGFloat midY = (kWaveAmplitude * 2.0 + 4.0) * 0.5;
    const CGFloat total = MAX(0.0, w) + 2.0 * kWavePeriod;
    CGPathMoveToPoint(p, NULL, 0.0, midY);
    for (CGFloat x = 0.5; x <= total; x += 0.75) {
        CGFloat y = midY + amp * sin(2.0 * M_PI * x / kWavePeriod);
        CGPathAddLineToPoint(p, NULL, x, y);
    }
    return p;
}

- (void)setTidying:(BOOL)tidying animated:(BOOL)animated {
    if (_tidying == tidying) return;
    _tidying = tidying;
    [self.tidyBtn setSweeping:tidying];

    const BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (tidying) {
        self.waveActive = YES;
        self.waveClip.hidden = NO;
        [self.waveLayer removeAnimationForKey:@"slateWaveFlatten"];
        CGPathRef flat = [self newWavePathForWidth:self.lastWaveWidth amplitude:0.0];
        CGPathRef full = [self newWavePathForWidth:self.lastWaveWidth amplitude:kWaveAmplitude];
        self.waveLayer.path = full;
        if (animated && !reduceMotion) {
            CABasicAnimation* grow = [CABasicAnimation animationWithKeyPath:@"path"];
            grow.fromValue = (__bridge id)flat;
            grow.toValue = (__bridge id)full;
            grow.duration = kWaveRampSec;
            [self.waveLayer addAnimation:grow forKey:@"slateWaveGrow"];

            CABasicAnimation* travel = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
            travel.fromValue = @0.0;
            travel.toValue = @(-kWavePeriod);
            travel.duration = 1.0 / kWaveCyclesPerSec;
            travel.repeatCount = HUGE_VALF;
            [self.waveLayer addAnimation:travel forKey:@"slateWaveTravel"];
        }
        CGPathRelease(flat);
        CGPathRelease(full);
    } else if (self.waveActive) {
        __weak SlateTidyDividerBar* weakSelf = self;
        void (^finishWave)(void) = ^{
            SlateTidyDividerBar* s = weakSelf;
            if (!s) return;
            s.waveActive = NO;
            s.waveClip.hidden = YES;
            [s.waveLayer removeAllAnimations];
            [s refreshAppearance];
        };
        if (animated && !reduceMotion) {
            CGPathRef flat = [self newWavePathForWidth:self.lastWaveWidth amplitude:0.0];
            CGPathRef fromPath = self.waveLayer.presentationLayer.path ?: self.waveLayer.path;
            CABasicAnimation* flatten = [CABasicAnimation animationWithKeyPath:@"path"];
            flatten.fromValue = (__bridge id)fromPath;
            flatten.toValue = (__bridge id)flat;
            flatten.duration = kWaveRampSec;
            [CATransaction begin];
            [CATransaction setCompletionBlock:finishWave];
            self.waveLayer.path = flat;
            [self.waveLayer addAnimation:flatten forKey:@"slateWaveFlatten"];
            [CATransaction commit];
            CGPathRelease(flat);
        } else {
            finishWave();
        }
    }
    [self refreshAppearance];
}

- (void)setButton:(SlateDividerInlineButton*)btn visible:(BOOL)visible {
    const BOOL currentlyVisible = !btn.hidden && btn.alphaValue > 0.5;
    if (currentlyVisible == visible) return;
    if (visible) {
        btn.hidden = NO;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
            ctx.duration = 0.14;
            btn.animator.alphaValue = 1.0;
        } completionHandler:nil];
    } else {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext* ctx) {
            ctx.duration = 0.12;
            btn.animator.alphaValue = 0.0;
        } completionHandler:^{
            if (btn.alphaValue < 0.05) btn.hidden = YES;
        }];
    }
}

- (void)refreshAppearance {
    NSColor* ink = self.inkColor ?: NSColor.labelColor;
    self.tidyBtn.inkColor = ink;
    self.undoBtn.inkColor = ink;
    self.clearBtn.inkColor = ink;
    [self.tidyBtn syncTint];
    [self.undoBtn syncTint];
    [self.clearBtn syncTint];

    const BOOL revealed = self.pointerInSidebar || self.selfHovered || self.tidying || self.offersUndo;
    const BOOL showTidy = revealed && (self.offersTidy || self.tidying) && !self.offersUndo;
    const BOOL showUndo = self.offersUndo && !self.tidying;
    const BOOL showClear = revealed && self.hasClearableTabs;

    [self setButton:self.tidyBtn visible:showTidy];
    [self setButton:self.undoBtn visible:showUndo];
    [self setButton:self.clearBtn visible:showClear];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGColorRef lineCol = [ink colorWithAlphaComponent:self.tidying ? 0.34 : 0.11].CGColor;
    self.flatLine.backgroundColor = lineCol;
    self.flatLine.opacity = (self.hasAnyUnpinnedTabs && !self.waveActive) ? 1.0f : 0.0f;
    self.waveLayer.strokeColor = [ink colorWithAlphaComponent:0.38].CGColor;
    self.actionSep.backgroundColor = [ink colorWithAlphaComponent:0.16].CGColor;
    self.actionSep.hidden = !((showTidy || showUndo) && showClear);
    [CATransaction commit];

    [self setNeedsLayout:YES];
}

- (void)layout {
    [super layout];
    const CGFloat w = NSWidth(self.bounds);
    const CGFloat h = NSHeight(self.bounds);
    if (w <= 20.0 || h <= 2.0) return;

    const CGFloat padL = 12.0;
    const CGFloat padR = 12.0;
    CGFloat rightEdge = w - padR;

    const BOOL showClear = !self.clearBtn.hidden;
    const BOOL showTidy = !self.tidyBtn.hidden;
    const BOOL showUndo = !self.undoBtn.hidden;

    if (showClear) {
        NSSize sz = [self.clearBtn preferredSize];
        self.clearBtn.frame = NSMakeRect(round(rightEdge - sz.width), round((h - sz.height) * 0.5), sz.width, sz.height);
        rightEdge = NSMinX(self.clearBtn.frame) - 8.0;
    }

    if ((showTidy || showUndo) && showClear) {
        self.actionSep.frame = NSMakeRect(round(rightEdge), round((h - 11.0) * 0.5), 0.75, 11.0);
        rightEdge -= 8.0;
    }

    SlateDividerInlineButton* leftBtn = showUndo ? self.undoBtn : (showTidy ? self.tidyBtn : nil);
    if (leftBtn) {
        NSSize sz = [leftBtn preferredSize];
        leftBtn.frame = NSMakeRect(round(rightEdge - sz.width), round((h - sz.height) * 0.5), sz.width, sz.height);
        rightEdge = NSMinX(leftBtn.frame) - 9.0;
    }

    const CGFloat lineW = MAX(0.0, rightEdge - padL);
    const CGFloat midY = round(h * 0.5);
    const CGFloat waveH = kWaveAmplitude * 2.0 + 4.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.flatLine.frame = NSMakeRect(padL, midY, lineW, 0.75);
    self.waveClip.frame = NSMakeRect(padL, round(midY - waveH * 0.5), lineW, waveH);
    if (fabs(self.lastWaveWidth - lineW) > 0.5) {
        self.lastWaveWidth = lineW;
        self.waveLayer.frame = CGRectMake(0.0, 0.0, lineW + 2.0 * kWavePeriod, waveH);
        if (self.waveActive && ![self.waveLayer animationForKey:@"slateWaveFlatten"]) {
            CGPathRef p = [self newWavePathForWidth:lineW amplitude:kWaveAmplitude];
            self.waveLayer.path = p;
            CGPathRelease(p);
        }
    }
    [CATransaction commit];
}

@end
