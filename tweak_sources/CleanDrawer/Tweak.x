// CleanDrawer - side-edge app drawer launcher (jinsb built-in, default off).
//
// Adapted from CleanDrawer 1.2 (半生年华, "丝滑的APP启动器", V4.1 portrait
// geometry fix) to jinsb's model: tweak code runs in the jinsb process, so
// the drawer is a local window (same trick as iPadDock/AppData panel) and
// the edge trigger is a pair of narrow local strip windows over the
// activation region instead of a SpringBoard system gesture + in-app
// shield. No hooks, no polling: SpringBoard is touched only on drawer
// open (lock check, badge numbers, stock-dock fallback list) and on tap
// (launch), so it cannot stall the home screen into a watchdog respring.
//
// Behaviour kept from the original: swipe in from the side edge, icons
// spring out from the touch point (4 columns, 10pt spacing), drag onto an
// icon (hover scale 0.95 + haptic) and release to launch, release elsewhere
// or tap the backdrop / swipe back out to dismiss. Portrait-only geometry
// via fixedCoordinateSpace, as in V4.1. Settings (Prefs.m schema, applied
// immediately): favourite apps (ordered picker; empty = stock dock apps),
// open mode (full screen / PullOverX floating / ScreenCore / Myrtle /
// FloatingView / TrollOpen), icon size, grid offset, badges, left-hand
// mode, both-sides, trigger position, trigger height.
#import <UIKit/UIKit.h>
#import <substrate.h>
#import <math.h>

@interface NSObject (CDPrivate)
- (NSString *)applicationBundleID;                 // SBIcon
- (id)model;                                       // SBIconListView / SBIconController
- (NSArray *)icons;                                // SBIconListModel
- (id)applicationIconForBundleIdentifier:(NSString *)bid;
- (id)badgeNumberOrString;                         // SBApplicationIcon
- (BOOL)isUILocked;                                // SBLockScreenManager
+ (id)sharedInstance;
- (BOOL)launchApplicationWithIdentifier:(NSString *)bid suspended:(BOOL)suspended;
@end
@interface UIImage (CDIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format scale:(CGFloat)scale;
@end
@interface POXExternalAPI : NSObject
+ (void)openApplication:(NSString *)bid completion:(void (^)(NSInteger outcome))completion;
@end

static BOOL CDBool(const char *key) { return rl_pref_bool("CleanDrawer", key); }
static double CDNum(const char *key) { return rl_pref_double("CleanDrawer", key); }
static CGFloat CDClamp(CGFloat x, CGFloat lo, CGFloat hi) { return MAX(lo, MIN(hi, x)); }

// Stable portrait bounds (V4.1): fixedCoordinateSpace does not swap when the
// phone is held landscape while the home screen stays portrait.
static CGRect CDPortraitBounds(void) {
    CGSize s = UIScreen.mainScreen.fixedCoordinateSpace.bounds.size;
    if (!isfinite(s.width) || !isfinite(s.height) || s.width <= 0 || s.height <= 0)
        s = UIScreen.mainScreen.bounds.size;
    return CGRectMake(0, 0, MIN(s.width, s.height), MAX(s.width, s.height));
}
static BOOL CDLeftHand(void) { return CDBool("leftHandMode"); }
static BOOL CDBothSides(void) { return CDBool("bothSidesEnabled"); }
static BOOL CDEdgeEnabled(BOOL left) { return CDBothSides() || left == CDLeftHand(); }
// Activation strip: 20pt wide, centred on drawerPosition, gestureHeight tall.
static CGRect CDStripFrame(BOOL left) {
    CGRect b = CDPortraitBounds();
    CGFloat h = b.size.height;
    CGFloat center = h * CDClamp(CDNum("drawerPosition"), .15, .85);
    CGFloat half = h * CDClamp(CDNum("gestureHeightFraction"), .20, 1.0) * .5;
    CGFloat y0 = MAX(0, center - half), y1 = MIN(h, center + half);
    return CGRectMake(left ? 0 : b.size.width - 20, y0, 20, MAX(0, y1 - y0));
}

@interface CDPortraitController : UIViewController @end
@implementation CDPortraitController
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
@end

@interface CDCell : UIControl
@property (nonatomic, strong) UIImageView *appImage;
@property (nonatomic, copy) NSString *bid;
@end
@implementation CDCell @end

@interface CDDrawer : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIWindow *window;         // drawer (fullscreen, hidden unless showing)
@property (nonatomic, strong) UIWindow *leftStrip, *rightStrip;
@property (nonatomic, strong) UIViewController *controller;
@property (nonatomic, strong) UIVisualEffectView *blur;
@property (nonatomic, strong) UIControl *backdrop;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) NSArray<NSString *> *bundleIDs;
@property (nonatomic, strong) NSMutableArray<CDCell *> *cells;
@property (nonatomic, strong) NSMutableDictionary *iconCache;
@property (nonatomic, strong) UISelectionFeedbackGenerator *feedback;
@property (nonatomic) BOOL showing, tracking, activeLeft;
@property (nonatomic) NSInteger selectedIndex;
@property (nonatomic) NSUInteger generation;
@property (nonatomic, strong) NSArray *dockCache;
@property (nonatomic) NSTimeInterval dockCacheAt;
- (void)installStrips;
- (NSArray<NSString *> *)dockApps;
- (void)launchBundle:(NSString *)bid;
- (void)launchFullScreen:(NSString *)bid;
- (void)dismissAnimated;
- (void)dismissImmediately;
@end

static CDDrawer *gDrawer;

@implementation CDDrawer

- (instancetype)init {
    if ((self = [super init])) {
        _iconCache = [NSMutableDictionary dictionary];
        _cells = [NSMutableArray array];
        _selectedIndex = NSNotFound;
        _feedback = [UISelectionFeedbackGenerator new];
    }
    return self;
}

#pragma mark - data

- (NSArray<NSString *> *)favourites {
    NSMutableArray *out = [NSMutableArray array];
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@", \n\t"];
    for (NSString *s in [(rl_pref_string("CleanDrawer", "favorites") ?: @"")
                         componentsSeparatedByCharactersInSet:sep])
        if (s.length && ![out containsObject:s]) [out addObject:s];
    return out;
}

// No favourites picked yet: fall back to the stock dock's apps so the drawer
// works out of the box. One rl_find_views sweep per open at most, cached 30s.
- (NSArray<NSString *> *)dockApps {
    if (self.dockCache && NSDate.date.timeIntervalSince1970 - self.dockCacheAt < 30)
        return self.dockCache;
    NSMutableArray *out = [NSMutableArray array];
    @try {
        for (NSString *cls in @[@"SBDockIconListView", @"SBFloatingDockIconListView"]) {
            for (UIView *list in rl_find_views(cls.UTF8String)) {
                id model = [list respondsToSelector:@selector(model)] ? [list model] : nil;
                NSArray *icons = [model respondsToSelector:@selector(icons)] ? [model icons] : nil;
                for (id icon in icons) {
                    NSString *bid = [icon respondsToSelector:@selector(applicationBundleID)]
                        ? [icon applicationBundleID] : nil;
                    if ([bid isKindOfClass:NSString.class] && bid.length &&
                        ![out containsObject:bid]) [out addObject:bid];
                }
                if (out.count) break;
            }
            if (out.count) break;
        }
    } @catch (NSException *e) { rl_log(@"[CleanDrawer] dock read: %@", e); }
    self.dockCache = out;
    self.dockCacheAt = NSDate.date.timeIntervalSince1970;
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
    if (img) {
        if (self.iconCache.count > 96) [self.iconCache removeAllObjects];
        self.iconCache[bid] = img;
    }
    return img;
}

// Badge numbers live in SpringBoard: one bounded remote read per icon, only
// while the drawer is being built, only when the setting is on.
- (void)addBadgeToCell:(CDCell *)cell model:(id)iconModel {
    @try {
        id appIcon = [iconModel respondsToSelector:@selector(applicationIconForBundleIdentifier:)]
            ? [iconModel applicationIconForBundleIdentifier:cell.bid] : nil;
        id badge = [appIcon respondsToSelector:@selector(badgeNumberOrString)]
            ? [appIcon badgeNumberOrString] : nil;
        if ([badge respondsToSelector:@selector(stringValue)]) badge = [badge stringValue];
        if (![badge isKindOfClass:NSString.class] || ![badge length] ||
            [badge isEqualToString:@"0"]) return;
        UILabel *label = [[UILabel alloc] initWithFrame:
            CGRectMake(CGRectGetMaxX(cell.appImage.frame) - 15,
                       CGRectGetMinY(cell.appImage.frame) - 4, 21, 19)];
        label.backgroundColor = UIColor.systemRedColor;
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentCenter;
        label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        label.layer.cornerRadius = 9.5;
        label.clipsToBounds = YES;
        label.text = badge;
        [cell addSubview:label];
    } @catch (NSException *e) {}
}

- (BOOL)isLocked {
    BOOL locked = NO;
    @try {
        Class cls = objc_getClass("SBLockScreenManager");
        id mgr = [cls respondsToSelector:@selector(sharedInstance)] ? [cls sharedInstance] : nil;
        if ([mgr respondsToSelector:@selector(isUILocked)]) locked = [mgr isUILocked];
    } @catch (NSException *e) {}
    return locked;
}

#pragma mark - windows

- (UIWindow *)makeWindow:(CGRect)frame level:(CGFloat)level {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) {
            scene = (UIWindowScene *)s;
            if (s.activationState == UISceneActivationStateForegroundActive) break;
        }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:CDPortraitBounds()];
    w.frame = frame;
    w.windowLevel = level;
    w.backgroundColor = UIColor.clearColor;
    w.opaque = NO;
    return w;
}

- (void)installStrips {
    for (int side = 0; side < 2; side++) {
        BOOL left = side == 0;
        UIWindow *strip = left ? self.leftStrip : self.rightStrip;
        if (!CDEdgeEnabled(left)) { strip.hidden = YES; continue; }
        if (!strip) {
            strip = [self makeWindow:CDStripFrame(left) level:99.0];
            UIView *v = [[UIView alloc] initWithFrame:strip.bounds];
            v.backgroundColor = UIColor.clearColor;
            v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [strip addSubview:v];
            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                initWithTarget:self action:@selector(handleStripPan:)];
            pan.cancelsTouchesInView = YES;
            pan.delegate = self;
            [v addGestureRecognizer:pan];
            if (left) self.leftStrip = strip; else self.rightStrip = strip;
        }
        strip.frame = CDStripFrame(left);
        strip.hidden = self.showing;
    }
}

#pragma mark - drawer

- (void)constructDrawer {
    CGRect screen = CDPortraitBounds();
    NSArray<NSString *> *favs = [self favourites];
    self.bundleIDs = favs.count ? favs : [self dockApps];
    self.cells = [NSMutableArray array];
    if (!self.window) {
        self.window = [self makeWindow:screen level:100.0];
        self.window.hidden = YES;
    }
    self.window.frame = screen;
    self.controller = [CDPortraitController new];
    self.controller.view.frame = screen;
    self.controller.view.backgroundColor = UIColor.clearColor;
    self.controller.view.clipsToBounds = YES;
    self.window.rootViewController = self.controller;
    UIView *root = self.controller.view;

    UIVisualEffectView *glass = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
    glass.frame = root.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    glass.alpha = 0;
    glass.userInteractionEnabled = NO;
    [root addSubview:glass];
    self.blur = glass;

    UIControl *background = [UIControl new];
    background.frame = root.bounds;
    background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    background.backgroundColor = [UIColor colorWithRed:0.2 green:0.2 blue:0.2 alpha:0.93];
    background.alpha = 0;
    [background addTarget:self action:@selector(backgroundPressed:)
         forControlEvents:UIControlEventTouchDown];
    [root addSubview:background];
    self.backdrop = background;

    const NSInteger cols = 4;
    CGFloat cellSide = CDClamp(CDNum("iconSize"), 40, 64);
    CGFloat spacing = 10, inset = 12;
    CGFloat gridWidth = cols * cellSide + (cols - 1) * spacing + 2 * inset;
    NSUInteger count = self.bundleIDs.count;
    NSUInteger rows = count ? (count + cols - 1) / cols : 1;
    CGFloat contentH = rows * cellSide + MAX(0, (NSInteger)rows - 1) * spacing;
    CGFloat allowedH = screen.size.height - root.safeAreaInsets.top - root.safeAreaInsets.bottom - 32;
    CGFloat viewH = MIN(MAX(cellSide, contentH + 20), MAX(cellSide, allowedH));
    BOOL left = self.activeLeft;
    CGFloat x = (left ? 32 : screen.size.width - gridWidth - 32) +
                CDClamp(CDNum("gridOffsetX"), -100, 100);
    x = CDClamp(x, 0, MAX(0, screen.size.width - gridWidth));
    CGFloat cy = screen.size.height * CDClamp(CDNum("drawerPosition"), .15, .85);
    CGFloat y = CDClamp(cy - viewH / 2, root.safeAreaInsets.top + 8,
                        screen.size.height - root.safeAreaInsets.bottom - 8 - viewH);
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(x, y, gridWidth, viewH)];
    scroll.backgroundColor = UIColor.clearColor;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.contentSize = CGSizeMake(gridWidth, contentH + 20);
    scroll.clipsToBounds = NO;
    scroll.delaysContentTouches = NO;
    [root addSubview:scroll];
    self.scroll = scroll;

    if (!count) {
        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, gridWidth, cellSide)];
        hint.text = @"在插件设置里选择收藏应用";
        hint.textColor = UIColor.whiteColor;
        hint.textAlignment = NSTextAlignmentCenter;
        hint.font = [UIFont systemFontOfSize:14];
        hint.numberOfLines = 0;
        [scroll addSubview:hint];
    }
    id iconModel = nil;
    if (CDBool("showBadges") && count) {
        @try {
            Class cls = objc_getClass("SBIconController");
            id ctl = [cls respondsToSelector:@selector(sharedInstance)] ? [cls sharedInstance] : nil;
            iconModel = [ctl respondsToSelector:@selector(model)] ? [ctl model] : nil;
        } @catch (NSException *e) {}
    }
    for (NSUInteger i = 0; i < count; i++) {
        NSString *bid = self.bundleIDs[i];
        CGFloat col = left ? (cols - 1 - (NSInteger)(i % cols)) : (CGFloat)(i % cols);
        CDCell *cell = [CDCell new];
        cell.tag = (NSInteger)i;
        cell.bid = bid;
        cell.frame = CGRectMake(inset + col * (cellSide + spacing),
                                10 + (i / cols) * (cellSide + spacing), cellSide, cellSide);
        cell.backgroundColor = UIColor.clearColor;
        [cell addTarget:self action:@selector(iconPressed:)
       forControlEvents:UIControlEventTouchUpInside];
        UIImageView *image = [[UIImageView alloc] initWithFrame:cell.bounds];
        image.contentMode = UIViewContentModeScaleAspectFit;
        image.image = [self iconFor:bid];
        image.userInteractionEnabled = NO;
        [cell addSubview:image];
        cell.appImage = image;
        if (iconModel) [self addBadgeToCell:cell model:iconModel];
        [scroll addSubview:cell];
        [self.cells addObject:cell];
    }
    UIPanGestureRecognizer *closePan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleClosePan:)];
    closePan.cancelsTouchesInView = NO;
    [root addGestureRecognizer:closePan];

    self.window.alpha = 1;
    self.window.hidden = NO;
    self.leftStrip.hidden = YES;
    self.rightStrip.hidden = YES;
}

- (void)animateAppearanceFrom:(CGPoint)point {
    NSUInteger token = self.generation;
    self.blur.alpha = 0;
    self.backdrop.alpha = 0;
    [UIView animateWithDuration:.25 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.blur.alpha = 1; self.backdrop.alpha = 1; } completion:nil];
    for (CDCell *cell in self.cells) {
        CGPoint center = [self.scroll convertPoint:cell.center toView:self.controller.view];
        cell.transform = CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y);
        cell.alpha = 0;
        NSTimeInterval duration = MIN(hypot(point.x - center.x, point.y - center.y) / 400., 1.25);
        [UIView animateWithDuration:duration delay:0 usingSpringWithDamping:.8
              initialSpringVelocity:.7
              options:UIViewAnimationOptionBeginFromCurrentState |
                      UIViewAnimationOptionAllowUserInteraction
              animations:^{ if (token == self.generation) {
                  cell.transform = CGAffineTransformIdentity; cell.alpha = 1; } }
              completion:nil];
    }
}

- (void)selectIndex:(NSInteger)idx {
    if (idx == self.selectedIndex) return;
    NSInteger old = self.selectedIndex;
    self.selectedIndex = idx;
    if (old != NSNotFound && old >= 0 && old < (NSInteger)self.cells.count)
        self.cells[old].appImage.transform = CGAffineTransformIdentity;
    if (idx != NSNotFound && idx >= 0 && idx < (NSInteger)self.cells.count) {
        self.cells[idx].appImage.transform = CGAffineTransformMakeScale(.95, .95);
        [self.feedback selectionChanged];
        [self.feedback prepare];
    }
}

- (void)updatePoint:(CGPoint)p {
    if (!self.showing) return;
    if (!CGRectContainsPoint(self.scroll.frame, p)) { [self selectIndex:NSNotFound]; return; }
    CGPoint local = [self.scroll convertPoint:p fromView:self.controller.view];
    NSInteger found = NSNotFound;
    for (NSUInteger i = 0; i < self.cells.count; i++)
        if (CGRectContainsPoint(self.cells[i].frame, local)) { found = (NSInteger)i; break; }
    [self selectIndex:found];
}

#pragma mark - gesture

- (void)beginFromLeft:(BOOL)left {
    if (self.showing || [self isLocked]) return;
    self.generation++;
    self.activeLeft = left;
    self.selectedIndex = NSNotFound;
    [self constructDrawer];
    self.showing = YES;
    self.tracking = YES;
    [self.feedback prepare];
    CGRect b = CDPortraitBounds();
    CGPoint start = CGPointMake(left ? -10 : b.size.width + 10,
                                b.size.height * CDClamp(CDNum("drawerPosition"), .15, .85));
    [self animateAppearanceFrom:start];
    rl_log(@"[CleanDrawer] open (%lu apps, %@)", (unsigned long)self.bundleIDs.count,
           left ? @"left" : @"right");
}

- (void)handleStripPan:(UIPanGestureRecognizer *)pan {
    BOOL left = pan.view.window == self.leftStrip;
    if (!CDEdgeEnabled(left)) return;
    CGPoint p = [pan locationInView:nil];
    p.x += pan.view.window.frame.origin.x;
    p.y += pan.view.window.frame.origin.y;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan: {
            CGPoint t = [pan translationInView:nil];
            if (left ? t.x < 2 : t.x > -2) return;   // must swipe inward
            [self beginFromLeft:left];
            [self updatePoint:p];
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.showing) {   // only a clear inward swipe opens, not edge scrolling
                CGPoint t = [pan translationInView:nil];
                CGFloat inward = left ? t.x : -t.x;
                if (inward < 12 || inward < fabs(t.y)) return;
                [self beginFromLeft:left];
            }
            if (self.activeLeft == left) [self updatePoint:p];
            break;
        }
        case UIGestureRecognizerStateEnded: {
            if (!self.showing || self.activeLeft != left) return;
            [self updatePoint:p];
            self.tracking = NO;
            NSInteger idx = self.selectedIndex;
            if (idx != NSNotFound && idx >= 0 && idx < (NSInteger)self.bundleIDs.count)
                [self launchBundle:self.bundleIDs[idx]];
            else [self dismissAnimated];
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            if (self.activeLeft == left) [self dismissAnimated];
            break;
        default: break;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return NO; }

- (void)iconPressed:(CDCell *)cell {
    if (self.showing && [self.cells containsObject:cell]) [self launchBundle:cell.bid];
}
- (void)backgroundPressed:(UIControl *)control { [self dismissAnimated]; }
- (void)handleClosePan:(UIPanGestureRecognizer *)pan {
    if (!self.showing || self.tracking) return;
    if (pan.state == UIGestureRecognizerStateEnded) {
        CGFloat dx = [pan translationInView:self.controller.view].x;
        if (self.activeLeft ? dx < -50 : dx > 50) [self dismissAnimated];
    }
}

#pragma mark - launch

// Open modes from the original, plus jinsb's own PullOverX floating window.
// External providers (ScreenCore/Myrtle/FloatingView/TrollOpen) are other
// tweaks that do not exist in jinsb's environment; the dispatch is attempted
// and any failure falls back to a normal full-screen launch, never a no-op.
- (BOOL)dispatchSplitOpen:(NSString *)bid sourceRect:(CGRect)rect {
    switch (rl_pref_choice("CleanDrawer", "launchMode")) {
        case 1: {   // PullOverX floating window (built into jinsb)
            Class api = NSClassFromString(@"POXExternalAPI");
            if (![api respondsToSelector:@selector(openApplication:completion:)]) return NO;
            // Completion is async: claim the launch now, fall back to a
            // full-screen open only if hosting actually fails.
            [api openApplication:bid completion:^(NSInteger outcome) {
                if (outcome != 0) [gDrawer launchFullScreen:bid];   // not HostedVisible
            }];
            return YES;
        }
        case 2: {   // ScreenCore
            Class cls = objc_getClass("SCFloatingSceneManager");
            SEL get = NSSelectorFromString(@"sc_sharedManager");
            if (!cls || ![cls respondsToSelector:get]) return NO;
            @try {
                id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, get);
                SEL withRect = NSSelectorFromString(@"sc_openSplitForBundleIdentifier:presentationSourceRect:");
                SEL basic = NSSelectorFromString(@"sc_openSplitForBundleIdentifier:");
                if ([mgr respondsToSelector:withRect]) {
                    ((void (*)(id, SEL, id, CGRect))objc_msgSend)(mgr, withRect, bid, rect);
                    return YES;
                }
                if ([mgr respondsToSelector:basic]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(mgr, basic, bid);
                    return YES;
                }
            } @catch (NSException *e) {}
            return NO;
        }
        case 3:   // Myrtle / FloatingView / TrollOpen: notification APIs in
        case 4:   // SpringBoard, unreachable from here - fall through to launch
        case 5:
        default: return NO;
    }
}

- (void)launchBundle:(NSString *)bid {
    if (!bid.length) return;
    CGRect screen = CDPortraitBounds();
    CGRect sourceRect = CGRectMake(self.activeLeft ? 20 : screen.size.width - 80,
                                   CGRectGetMidY(screen) - 30, 60, 60);
    for (CDCell *cell in self.cells)
        if ([cell.bid isEqualToString:bid]) {
            CGRect r = [cell convertRect:cell.bounds toView:self.controller.view];
            if (!CGRectIsEmpty(r) && !CGRectIsInfinite(r)) sourceRect = r;
            break;
        }
    [self dismissImmediately];
    if ([self dispatchSplitOpen:bid sourceRect:sourceRect]) return;
    [self launchFullScreen:bid];
}

- (void)launchFullScreen:(NSString *)bid {
    @try {
        id app = UIApplication.sharedApplication;
        if ([app respondsToSelector:@selector(launchApplicationWithIdentifier:suspended:)])
            [app launchApplicationWithIdentifier:bid suspended:NO];
    } @catch (NSException *e) { rl_log(@"[CleanDrawer] launch %@: %@", bid, e); }
}

#pragma mark - dismiss / lifecycle

- (void)dismissAnimated {
    if (!self.showing) return;
    self.tracking = NO;
    self.showing = NO;
    [self selectIndex:NSNotFound];
    NSUInteger token = ++self.generation;   // a reopen during fade-out must not be killed by it
    // Safety: never leave the fullscreen window up swallowing every touch.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!self.showing && token == self.generation) [self dismissImmediately];
    });
    [UIView animateWithDuration:.25 delay:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.blur.alpha = 0; self.backdrop.alpha = 0;
                      for (CDCell *cell in self.cells) cell.alpha = 0; }
        completion:^(__unused BOOL finished) {
            if (token == self.generation) [self dismissImmediately];
        }];
}

- (void)dismissImmediately {
    self.generation++;
    self.showing = NO;
    self.tracking = NO;
    self.selectedIndex = NSNotFound;
    [self.window.layer removeAllAnimations];
    self.window.hidden = YES;
    self.window.rootViewController = nil;
    self.controller = nil;
    self.scroll = nil;
    self.blur = nil;
    self.backdrop = nil;
    self.cells = [NSMutableArray array];
    self.bundleIDs = nil;
    [self installStrips];
}

- (void)start {
    [self installStrips];
    // Pre-warm the stock-dock fallback on the tweak queue so first open does
    // not sweep SpringBoard on the real main thread (gesture callback).
    dispatch_async(dispatch_get_main_queue(), ^{ [gDrawer dockApps]; });
    rl_pref_changed("CleanDrawer", ^{
        // rl_pref_changed runs on the tweak queue; the drawer UI lives on the
        // real main thread with the gesture callbacks - hop there (local only).
        [NSOperationQueue.mainQueue addOperationWithBlock:^{
            [gDrawer dismissImmediately];   // settings apply at once, like the original reload
        }];
    });
    rl_log(@"[CleanDrawer] started");
}

@end

%ctor {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gDrawer = [CDDrawer new];
        [gDrawer start];
    });
}
