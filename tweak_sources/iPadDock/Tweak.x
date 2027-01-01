// iPadDock - iPad-style floating dock for iPhone (jinsb built-in, default off).
//
// Runs in the jinsb process like every built-in tweak: the dock itself is a local
// window (same trick as FPSNative/AppData panel), SpringBoard objects are proxies
// and every call into them is a cross-process round trip, so they are kept to:
// reading the stock dock's app list (on front-app change / every 10 s, signature
// compared before rebuilding), hiding the stock dock, and launching apps on tap.
// Everything drawn, laid out and touched is local and costs SpringBoard nothing.
//
// Features (all real, all in the settings schema in Prefs.m):
//   floating dock with divider + recent apps on the right (0-3), style
//   (iPad floating / square / rounded / traditional full-width), background
//   show-hide + colour, divider show-hide, icon count 4-8 (stock dock apps
//   first, favourites fill the rest), folders from the stock dock (tap to
//   expand), swipe-up-from-bottom reveal inside apps, show in app switcher,
//   hide the stock dock.
#import <UIKit/UIKit.h>
#import <substrate.h>

@interface NSObject (IPDPrivate)
- (NSString *)applicationBundleID;                 // SBIcon
- (id)model;                                       // SBIconListView
- (NSArray *)icons;                                // SBIconListModel
- (id)folder;                                      // SBFolderIcon
- (NSString *)displayName;                         // SBFolder / SBIcon
- (BOOL)isSpringBoardActive;                       // SBMainWorkspace
+ (id)sharedInstance;
- (BOOL)launchApplicationWithIdentifier:(NSString *)bid suspended:(BOOL)suspended;
@end
@interface UIImage (IPDIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format scale:(CGFloat)scale;
@end

static NSString *IPDPrefStr(const char *key) { return rl_pref_string("iPadDock", key) ?: @""; }
static BOOL IPDPrefBool(const char *key) { return rl_pref_bool("iPadDock", key); }
static double IPDPrefNum(const char *key) { return rl_pref_double("iPadDock", key); }

@interface IPDDock : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIWindow *window;        // the dock
@property (nonatomic, strong) UIWindow *stripWindow;   // bottom swipe-up strip (in apps)
@property (nonatomic, strong) UIView *platter;
@property (nonatomic, strong) UIVisualEffectView *blur;
@property (nonatomic, strong) UIView *folderBar;
@property (nonatomic, strong) NSMutableDictionary *iconCache;
@property (nonatomic, strong) NSArray *entries;        // @{bid} or @{folder, apps}
@property (nonatomic, strong) NSArray *recents;        // bundle ids, newest first
@property (nonatomic, copy) NSString *frontBid;
@property (nonatomic, copy) NSString *signature;
@property (nonatomic) BOOL homeActive, switcherVisible, shown;
@property (nonatomic) NSTimeInterval revealUntil;
@property (nonatomic, strong) NSArray *stockDocks;
@property (nonatomic, strong) NSMutableArray *buttonEntries;
@property (nonatomic) NSTimeInterval lastStockCheck;
@property (nonatomic, strong) UIWindow *folderWindow;
@property (nonatomic) BOOL refreshing, refreshQueued;
@property (nonatomic, copy) NSString *recentSig;
@end

static IPDDock *gDock;

@implementation IPDDock

- (instancetype)init {
    if ((self = [super init])) {
        _iconCache = [NSMutableDictionary dictionary];
        _entries = @[]; _recents = @[]; _stockDocks = @[]; _buttonEntries = [NSMutableArray array];
        NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:@"ipaddock.recents"];
        if ([saved isKindOfClass:NSArray.class]) _recents = saved;
    }
    return self;
}

#pragma mark - data

- (void)noteFront:(NSString *)bid {
    if (!bid.length || [bid isEqualToString:@"com.apple.springboard"] ||
        [bid containsString:@"jinsb"]) return;
    self.frontBid = bid;
    NSMutableArray *r = [self.recents mutableCopy];
    [r removeObject:bid]; [r insertObject:bid atIndex:0];
    while (r.count > 8) [r removeLastObject];
    self.recents = r;
    [NSUserDefaults.standardUserDefaults setObject:r forKey:@"ipaddock.recents"];
}

// Apps of the stock dock, folders included. One rl_find_views sweep; callers
// throttle it and compare the signature before touching the UI.
- (NSArray *)stockDockEntries {
    NSMutableArray *out = [NSMutableArray array];
    @try {
        for (NSString *cls in @[@"SBDockIconListView", @"SBFloatingDockIconListView"]) {
            for (UIView *list in rl_find_views(cls.UTF8String)) {
                id model = [list respondsToSelector:@selector(model)] ? [list model] : nil;
                NSArray *icons = [model respondsToSelector:@selector(icons)] ? [model icons] : nil;
                for (id icon in icons) {
                    NSString *bid = [icon respondsToSelector:@selector(applicationBundleID)]
                        ? [icon applicationBundleID] : nil;
                    if ([bid isKindOfClass:NSString.class] && bid.length) {
                        [out addObject:@{@"bid": bid}];
                        continue;
                    }
                    if (!IPDPrefBool("folders")) continue;
                    id folder = [icon respondsToSelector:@selector(folder)] ? [icon folder] : nil;
                    NSArray *inner = [folder respondsToSelector:@selector(icons)] ? [folder icons] : nil;
                    NSMutableArray *apps = [NSMutableArray array];
                    for (id sub in inner) {
                        NSString *sb = [sub respondsToSelector:@selector(applicationBundleID)]
                            ? [sub applicationBundleID] : nil;
                        if ([sb isKindOfClass:NSString.class] && sb.length) [apps addObject:sb];
                    }
                    if (apps.count) {
                        NSString *name = [folder respondsToSelector:@selector(displayName)]
                            ? [folder displayName] : @"文件夹";
                        [out addObject:@{@"folder": name ?: @"文件夹", @"apps": apps}];
                    }
                }
                if (out.count) return out;
            }
        }
    } @catch (NSException *e) { rl_log(@"[iPadDock] dock read: %@", e); }
    return out;
}

- (NSArray *)favourites {
    NSMutableArray *out = [NSMutableArray array];
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@", \n\t"];
    for (NSString *s in [IPDPrefStr("favorites") componentsSeparatedByCharactersInSet:sep])
        if (s.length) [out addObject:s];
    return out;
}

- (void)refreshEntries {
    NSMutableArray *entries = [[self stockDockEntries] mutableCopy];
    NSMutableSet *have = [NSMutableSet set];
    for (NSDictionary *e in entries) if (e[@"bid"]) [have addObject:e[@"bid"]];
    for (NSString *bid in [self favourites])
        if (![have containsObject:bid]) { [entries addObject:@{@"bid": bid}]; [have addObject:bid]; }
    NSInteger want = MAX(4, MIN(8, (NSInteger)IPDPrefNum("iconCount")));
    while ((NSInteger)entries.count > want) [entries removeLastObject];
    if (!entries.count)   // stock dock unreadable and no favourites: recents keep it useful
        for (NSString *bid in self.recents) [entries addObject:@{@"bid": bid}];
    self.entries = entries;
}

- (NSArray *)recentEntries {
    NSInteger n = MAX(0, MIN(3, (NSInteger)IPDPrefNum("recentCount")));
    if (!n) return @[];
    NSMutableSet *inDock = [NSMutableSet set];
    for (NSDictionary *e in self.entries) if (e[@"bid"]) [inDock addObject:e[@"bid"]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *bid in self.recents) {
        if ([inDock containsObject:bid] || [bid isEqualToString:self.frontBid]) continue;
        [out addObject:@{@"bid": bid}];
        if ((NSInteger)out.count >= n) break;
    }
    return out;
}

- (UIImage *)iconFor:(NSString *)bid {
    UIImage *img = self.iconCache[bid];
    if (img) return img;
    @try {
        if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
            img = [UIImage _applicationIconImageForBundleIdentifier:bid format:2
                                                              scale:UIScreen.mainScreen.scale];
    } @catch (NSException *e) {}
    if (img) self.iconCache[bid] = img;
    return img;
}

#pragma mark - UI

- (UIWindow *)makeWindow:(CGRect)frame level:(CGFloat)level {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) {
            scene = (UIWindowScene *)s;
            if (s.activationState == UISceneActivationStateForegroundActive) break;
        }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.frame = frame;
    w.windowLevel = level;
    w.backgroundColor = UIColor.clearColor;
    w.hidden = YES;   // callers unhide explicitly; never flash/swallow touches empty
    return w;
}

- (UIButton *)buttonForEntry:(NSDictionary *)entry size:(CGFloat)size {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, size, size);
    if (entry[@"folder"]) {
        // mini grid of the first four apps, like a real folder icon
        UIView *grid = [[UIView alloc] initWithFrame:b.bounds];
        grid.backgroundColor = [UIColor.whiteColor colorWithAlphaComponent:0.28];
        grid.layer.cornerRadius = size * 0.24;
        grid.userInteractionEnabled = NO;
        CGFloat cell = size * 0.36, gap = size * 0.08, x0 = (size - cell * 2 - gap) / 2;
        NSArray *apps = entry[@"apps"];
        for (NSUInteger i = 0; i < MIN(4, apps.count); i++) {
            UIImageView *iv = [[UIImageView alloc] initWithFrame:
                CGRectMake(x0 + (i % 2) * (cell + gap), x0 + (i / 2) * (cell + gap), cell, cell)];
            iv.image = [self iconFor:apps[i]];
            iv.layer.cornerRadius = cell * 0.24;
            iv.clipsToBounds = YES;
            [grid addSubview:iv];
        }
        [b addSubview:grid];
        b.accessibilityLabel = entry[@"folder"];
    } else {
        [b setImage:[self iconFor:entry[@"bid"]] forState:UIControlStateNormal];
        b.imageView.layer.cornerRadius = size * 0.225;
        b.imageView.clipsToBounds = YES;
        b.accessibilityLabel = entry[@"bid"];
    }
    @synchronized (self) {
        b.tag = (NSInteger)self.buttonEntries.count;
        [self.buttonEntries addObject:entry];
    }
    [b addTarget:self action:@selector(tapEntry:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)tapEntry:(UIButton *)sender {
    NSDictionary *entry;
    @synchronized (self) {   // rebuild can run on the tweak queue (pref change)
        entry = sender.tag >= 0 && sender.tag < (NSInteger)self.buttonEntries.count
            ? self.buttonEntries[sender.tag] : nil;
    }
    if (entry[@"folder"]) { [self toggleFolderBar:entry]; return; }
    [self launch:entry[@"bid"]];
}

- (void)launch:(NSString *)bid {
    if (!bid.length) return;
    self.revealUntil = 0;
    [self updateVisibilityAnimated:YES];
    @try {
        id app = UIApplication.sharedApplication;
        if ([app respondsToSelector:@selector(launchApplicationWithIdentifier:suspended:)])
            [app launchApplicationWithIdentifier:bid suspended:NO];
    } @catch (NSException *e) { rl_log(@"[iPadDock] launch %@: %@", bid, e); }
}

- (void)toggleFolderBar:(NSDictionary *)entry {
    if (self.folderBar) { [self.folderBar removeFromSuperview]; self.folderBar = nil;
        self.folderWindow.hidden = YES; return; }
    NSArray *apps = entry[@"apps"];
    CGFloat size = 48, gap = 10, pad = 12;
    CGFloat w = pad * 2 + apps.count * size + MAX(0, (NSInteger)apps.count - 1) * gap;
    w = MIN(w, UIScreen.mainScreen.bounds.size.width - 16);
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, size + pad * 2)];
    bar.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.45];
    bar.layer.cornerRadius = 22;
    CGFloat x = pad;
    for (NSString *bid in apps) {
        if (x + size > w - pad + 1) break;
        UIButton *b = [self buttonForEntry:@{@"bid": bid} size:size];
        b.frame = CGRectMake(x, pad, size, size);
        [bar addSubview:b];
        x += size + gap;
    }
    CGRect pf = self.window.frame;
    if (!self.folderWindow)
        self.folderWindow = [self makeWindow:CGRectZero level:101.0];
    self.folderWindow.frame = CGRectMake(CGRectGetMidX(pf) - w / 2,
        CGRectGetMinY(pf) - bar.bounds.size.height - 10, w, bar.bounds.size.height);
    bar.frame = self.folderWindow.bounds;
    [self.folderWindow addSubview:bar];
    self.folderWindow.hidden = NO;
    self.folderBar = bar;
}

- (UIColor *)backgroundColour {
    switch (rl_pref_choice("iPadDock", "bgColor")) {
        case 1: return [UIColor.blackColor colorWithAlphaComponent:0.55];
        case 2: return [UIColor.whiteColor colorWithAlphaComponent:0.55];
        case 3: return [UIColor.systemBlueColor colorWithAlphaComponent:0.45];
        case 4: return [UIColor.systemPurpleColor colorWithAlphaComponent:0.45];
        case 5: return [UIColor.systemPinkColor colorWithAlphaComponent:0.45];
        case 6: return UIColor.clearColor;
        default: return [UIColor.whiteColor colorWithAlphaComponent:0.18];   // glass
    }
}

- (void)rebuild {
    if (!self.window) {
        self.window = [self makeWindow:CGRectZero level:100.0];
        self.window.userInteractionEnabled = YES;
    }
    [self.folderBar removeFromSuperview]; self.folderBar = nil;
    self.folderWindow.hidden = YES;
    [self.platter removeFromSuperview];
    @synchronized (self) { [self.buttonEntries removeAllObjects]; }

    NSArray *main = self.entries, *recent = [self recentEntries];
    NSInteger style = rl_pref_choice("iPadDock", "style");   // 0 iPad 1 square 2 rounded 3 traditional
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat icon = 54, gap = 10, pad = 12;
    NSInteger slots = main.count + recent.count;
    CGFloat dividerW = (recent.count && IPDPrefBool("divider")) ? 11 : 0;
    CGFloat width = pad * 2 + slots * icon + MAX(0, slots - 1) * gap + dividerW;
    if (width > screen.width - 12 && slots) {   // shrink icons to fit, never overflow
        icon = MAX(38, (screen.width - 12 - pad * 2 - dividerW - (slots - 1) * gap) / slots);
        width = pad * 2 + slots * icon + MAX(0, slots - 1) * gap + dividerW;
    }
    CGFloat height = icon + pad * 2;
    CGFloat radius = style == 0 ? 28 : style == 1 ? 8 : style == 2 ? 22 : 0;
    CGFloat bottom = style == 0 ? 18 : style == 1 ? 10 : style == 2 ? 6 : 0;
    if (style == 3) { width = screen.width; height = icon + 22; }

    self.window.frame = CGRectMake((screen.width - width) / 2,
                                   screen.height - bottom - height, width, height);
    UIView *platter = [[UIView alloc] initWithFrame:self.window.bounds];
    platter.layer.cornerRadius = radius;
    platter.layer.shadowColor = UIColor.blackColor.CGColor;
    platter.layer.shadowOpacity = IPDPrefBool("background") ? 0.25 : 0;
    platter.layer.shadowRadius = 16;
    platter.layer.shadowOffset = CGSizeMake(0, 4);
    if (IPDPrefBool("background")) {
        UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:
            [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
        blur.frame = platter.bounds;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blur.layer.cornerRadius = radius;
        blur.clipsToBounds = YES;
        blur.userInteractionEnabled = NO;
        [platter addSubview:blur];
        self.blur = blur;
        platter.backgroundColor = [self backgroundColour];
    }
    CGFloat x = style == 3 ? (width - (slots * icon + MAX(0, slots - 1) * gap + dividerW)) / 2 : pad;
    CGFloat y = (height - icon) / 2;
    for (NSDictionary *e in main) {
        UIButton *b = [self buttonForEntry:e size:icon];
        b.frame = CGRectMake(x, y, icon, icon);
        [platter addSubview:b];
        x += icon + gap;
    }
    if (recent.count && IPDPrefBool("divider")) {
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(x - gap / 2 - 0.5, y + 6, 1, icon - 12)];
        line.backgroundColor = [UIColor.whiteColor colorWithAlphaComponent:0.45];
        [platter addSubview:line];
        x += dividerW;
    }
    for (NSDictionary *e in recent) {
        UIButton *b = [self buttonForEntry:e size:icon];
        b.frame = CGRectMake(x, y, icon, icon);
        [platter addSubview:b];
        x += icon + gap;
    }
    [self.window addSubview:platter];
    self.platter = platter;
    self.signature = [NSString stringWithFormat:@"%@|%@|%ld|%ld|%d%d%d|%@|%.0f",
        [main description], [recent description], (long)style,
        (long)rl_pref_choice("iPadDock", "bgColor"),
        IPDPrefBool("background"), IPDPrefBool("divider"), IPDPrefBool("folders"),
        IPDPrefStr("favorites"), screen.width];
    self.recentSig = [recent description];
    [self updateVisibilityAnimated:NO];
}

#pragma mark - visibility

- (BOOL)shouldShow {
    if (self.homeActive) return YES;
    if (self.switcherVisible && IPDPrefBool("inSwitcher")) return YES;
    if (IPDPrefBool("swipeReveal") && NSDate.date.timeIntervalSince1970 < self.revealUntil) return YES;
    return NO;
}

- (void)updateVisibilityAnimated:(BOOL)animated {
    BOOL show = [self shouldShow];
    self.shown = show;
    if (!self.window) return;
    self.window.hidden = !show;
    if (!show) self.folderWindow.hidden = YES;
    self.window.userInteractionEnabled = show;
    void (^changes)(void) = ^{
        self.platter.alpha = show ? 1 : 0;
        self.platter.transform = show ? CGAffineTransformIdentity
                                      : CGAffineTransformMakeTranslation(0, 30);
        if (!show) { [self.folderBar removeFromSuperview]; self.folderBar = nil; }
    };
    if (animated) [UIView animateWithDuration:0.25 animations:changes];
    else changes();
    // bottom strip only matters inside apps, while the dock is hidden
    BOOL strip = !self.homeActive && !show && IPDPrefBool("swipeReveal");
    if (strip && !self.stripWindow) {
        CGSize screen = UIScreen.mainScreen.bounds.size;
        self.stripWindow = [self makeWindow:CGRectMake(0, screen.height - 14, screen.width, 14)
                                      level:99.0];
        UIView *v = [[UIView alloc] initWithFrame:self.stripWindow.bounds];
        v.backgroundColor = UIColor.clearColor;
        [self.stripWindow addSubview:v];
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc]
            initWithTarget:self action:@selector(stripSwiped:)];
        swipe.direction = UISwipeGestureRecognizerDirectionUp;
        swipe.cancelsTouchesInView = NO;
        swipe.delegate = self;
        [v addGestureRecognizer:swipe];
    }
    self.stripWindow.hidden = !strip;
}

- (void)stripSwiped:(UISwipeGestureRecognizer *)g {
    self.revealUntil = NSDate.date.timeIntervalSince1970 + 3.5;
    [self updateVisibilityAnimated:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self updateVisibilityAnimated:YES]; });
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return YES; }

#pragma mark - stock dock + state

// Hiding the stock dock: rl_find_views sweeps every SpringBoard window and
// blocks its main thread while we wait - doing that on a 2 s timer (plus a
// remote SBMainWorkspace poll) stalled SpringBoard until the watchdog
// resprung it. Now: sweep once, cache the views, re-hide only on the
// front-app -> home transition, throttled, no polling at all.
- (void)applyStockDock {
    if (!IPDPrefBool("hideStock")) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - self.lastStockCheck < 5) return;
    self.lastStockCheck = now;
    if (!self.stockDocks.count) {
        NSMutableArray *found = [NSMutableArray array];
        for (NSString *cls in @[@"SBDockView", @"SBFloatingDockView"])
            [found addObjectsFromArray:rl_find_views(cls.UTF8String)];
        self.stockDocks = found;
    }
    for (UIView *v in self.stockDocks)
        if (!v.hidden) { v.hidden = YES; rl_when_app_gone(v, @selector(setHidden:), NO); }
}

- (void)refreshState {
    if (self.homeActive) [self applyStockDock];
    [self updateVisibilityAnimated:YES];
}

- (void)refreshAll {
    if (self.refreshing) { self.refreshQueued = YES; return; }
    self.refreshing = YES;
    [self refreshEntries];
    NSString *before = self.signature;
    [self rebuild];
    if (![before isEqualToString:self.signature])
        rl_log(@"[iPadDock] %lu dock + %lu recent", (unsigned long)self.entries.count,
               (unsigned long)[self recentEntries].count);
    [self refreshState];
    self.refreshing = NO;
    if (self.refreshQueued) { self.refreshQueued = NO; [self refreshAll]; }
}

- (void)start {
    self.homeActive = YES;
    [self refreshAll];
    rl_pref_changed("iPadDock", ^{ [gDock refreshAll]; });
    rl_log(@"[iPadDock] started");
}

@end

%hook SpringBoard
- (void)frontDisplayDidChange:(id)display {
    %orig;
    NSString *bid = nil;
    @try {
        if ([display respondsToSelector:@selector(bundleIdentifier)])
            bid = [display bundleIdentifier];
    } @catch (NSException *e) {}
    BOOL home = ![bid isKindOfClass:NSString.class] || !bid.length ||
                [bid isEqualToString:@"com.apple.springboard"];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!home) [gDock noteFront:bid];
        gDock.homeActive = home;
        NSString *sig = [[gDock recentEntries] description];
        if (![sig isEqualToString:gDock.recentSig]) {
            gDock.recentSig = sig;
            [gDock rebuild];      // only when the recent row actually changes
        }
        [gDock refreshState];
    });
}
%end

%hook SBFluidSwitcherViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        gDock.switcherVisible = YES;
        [gDock updateVisibilityAnimated:YES];
    });
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        gDock.switcherVisible = NO;
        [gDock updateVisibilityAnimated:YES];
    });
}
%end

%ctor {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gDock = [IPDDock new];
        [gDock start];
    });
}
