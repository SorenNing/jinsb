// iPadDock - the system's own floating (iPad) dock on iPhone (jinsb built-in, default off).
//
// v2 (2027-01-01): v1 drew its own dock window in the jinsb process and rebuilt it on
// every front-app / recent change, which flickered on device and was not the real
// iPad dock. This version enables SpringBoard's native floating dock instead:
//   +[SBFloatingDockController isFloatingDockSupported] -> YES (the same gate Atria's
//   forceFloatingDock uses), recents through SBFloatingDockDefaults / the suggestions
//   model, swipe-up-in-apps through -isGesturePossible. SpringBoard then owns the
//   platter, glass, divider, recents, folders, edit mode and presentation - nothing
//   is drawn here, so nothing can flicker, and no window swallows touches.
// What is still adjusted from here (cached views only, throttled, on home/pref
// changes - no polling): user icon capacity (iconCount, Dock5's grid method),
// background show/colour, platter corner style, divider, hide the stock dock once
// the floating dock exists, hide in the app switcher when that setting is off.
// Dock icons are the system's: long-press edit and drag apps in, like on iPad.
#import <UIKit/UIKit.h>
#import <substrate.h>

struct SBHIconGridSize { uint16_t width; uint16_t height; };

@interface NSObject (IPDPrivate)
+ (id)sharedInstance;                              // SBIconController
- (id)iconManager;                                 // SBIconController
- (id)floatingDockController;                      // SBIconController / SBHIconManager (may not exist)
- (id)floatingDockViewController;                  // SBFloatingDockController
- (id)dockView;                                    // SBFloatingDockViewController
- (id)userIconListView;                            // SBFloatingDockController
- (id)suggestionsIconListView;                     // SBFloatingDockController
- (void)_presentFloatingDockIfDismissedAnimated:(BOOL)animated completionHandler:(id)handler;
- (NSString *)iconLocation;                        // SBIconListView
- (id)layout;                                      // SBIconListView
- (id)layoutConfiguration;                         // SBIconListFlowLayout
- (id)model;                                       // SBIconListView
- (void)setIconsNeedLayout;
- (void)layoutIconsNow;
- (NSUInteger)maxNumberOfIcons;                    // SBIconListModel
- (NSUInteger)numberOfPortraitColumns;             // SBIconListGridLayoutConfiguration
- (NSUInteger)numberOfPortraitRows;
- (NSUInteger)numberOfLandscapeColumns;
- (NSUInteger)numberOfLandscapeRows;
- (void)setNumberOfPortraitColumns:(NSUInteger)n;
- (void)setNumberOfLandscapeRows:(NSUInteger)n;
- (UIView *)backgroundView;                        // SBFloatingDockView / platter (pre-iOS 27)
- (UIView *)dividerView;
- (UIView *)separatorView;
@end

static BOOL IPDPrefBool(const char *key) { return rl_pref_bool("iPadDock", key); }
static double IPDPrefNum(const char *key) { return rl_pref_double("iPadDock", key); }
static NSInteger IPDStyle(void) { return rl_pref_choice("iPadDock", "style"); }  // 0 iPad 1 square 2 rounded 3 traditional
static BOOL IPDEnabled(void) { return IPDStyle() != 3; }

static id ipdController;                 // captured SBFloatingDockController (proxy)
static NSArray *ipdLists, *ipdPlatters, *ipdDockViews, *ipdStockDocks;
static CFAbsoluteTime ipdSwept, ipdApplied;
static BOOL ipdLoggedViews, ipdLoggedNoBackground;

static id IPDCaptureController(void) {
    if (ipdController) return ipdController;
    @try {
        id iconController = [objc_getClass("SBIconController") sharedInstance];
        for (id owner in @[iconController ?: NSNull.null,
                           ([iconController respondsToSelector:@selector(iconManager)]
                                ? [iconController iconManager] : nil) ?: NSNull.null]) {
            if (owner != NSNull.null && [owner respondsToSelector:@selector(floatingDockController)]) {
                id c = [owner floatingDockController];
                if (c) { ipdController = c; break; }
            }
        }
    } @catch (NSException *e) { rl_log(@"[iPadDock] controller capture: %@", e); }
    return ipdController;
}

// rl_find_views sweeps every SpringBoard window and blocks its main thread while we
// wait, so sweep rarely and keep the views (Dock5's rule): only when we have none,
// one left its window, or a minute passed.
static void IPDSweepIfNeeded(void) {
    BOOL sweep = !ipdDockViews.count || CFAbsoluteTimeGetCurrent() - ipdSwept > 60.0;
    if (!sweep) {
        @try { for (UIView *v in ipdDockViews) if (!v.window) { sweep = YES; break; } }
        @catch (NSException *e) { sweep = YES; }
    }
    if (!sweep) return;
    ipdLists = rl_find_views("SBFloatingDockIconListView");
    ipdPlatters = rl_find_views("SBFloatingDockPlatterView");
    ipdDockViews = rl_find_views("SBFloatingDockView");
    ipdSwept = CFAbsoluteTimeGetCurrent();
    if (!ipdLoggedViews || ipdDockViews.count) {
        ipdLoggedViews = YES;
        rl_log(@"[iPadDock] native dock views: %lu dock, %lu platter, %lu lists, controller %@",
               (unsigned long)ipdDockViews.count, (unsigned long)ipdPlatters.count,
               (unsigned long)ipdLists.count, ipdController ? @"captured" : @"not yet");
    }
}

// User icon capacity, Dock5's method generalised to iconCount (4-8): the list
// layout configuration and the model's grid both say how many icons fit.
static void IPDApplyCapacity(UIView *list, NSUInteger want) {
    @try {
        if (![[list iconLocation] isEqualToString:@"SBIconLocationFloatingDock"]) return;
        BOOL changed = NO;
        id config = [[list layout] layoutConfiguration];
        if (config) {
            if ([config numberOfPortraitRows] == 1 &&
                [config numberOfPortraitColumns] != want) {
                [config setNumberOfPortraitColumns:want]; changed = YES;
            }
            if ([config numberOfLandscapeColumns] == 1 &&
                [config numberOfLandscapeRows] != want) {
                [config setNumberOfLandscapeRows:want]; changed = YES;
            }
        }
        id model = [list model];
        if (model && [model maxNumberOfIcons] != want) {
            struct SBHIconGridSize grid = MSHookIvar<struct SBHIconGridSize>(model, "_gridSize");
            if (grid.height == 1) grid.width = (uint16_t)want;
            else if (grid.width == 1) grid.height = (uint16_t)want;
            else { rl_log(@"[iPadDock] unexpected dock grid %u x %u - left alone", grid.width, grid.height); return; }
            MSHookIvar<struct SBHIconGridSize>(model, "_gridSize") = grid;
            changed = YES;
        }
        if (changed) {
            [list setIconsNeedLayout]; [list layoutIconsNow];
            rl_log(@"[iPadDock] native dock capacity %lu", (unsigned long)want);
        }
    } @catch (NSException *e) { rl_log(@"[iPadDock] capacity: %@", e); }
}

static UIColor *IPDBackgroundColour(void) {
    switch (rl_pref_choice("iPadDock", "bgColor")) {
        case 1: return [UIColor.blackColor colorWithAlphaComponent:0.55];
        case 2: return [UIColor.whiteColor colorWithAlphaComponent:0.55];
        case 3: return [UIColor.systemBlueColor colorWithAlphaComponent:0.45];
        case 4: return [UIColor.systemPurpleColor colorWithAlphaComponent:0.45];
        case 5: return [UIColor.systemPinkColor colorWithAlphaComponent:0.45];
        case 6: return UIColor.clearColor;
        default: return nil;   // glass: leave the system's own platter alone
    }
}

static void IPDApply(BOOL force) {
    if (!IPDEnabled()) return;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (!force && now - ipdApplied < 1.0) return;
    ipdApplied = now;
    IPDCaptureController();
    IPDSweepIfNeeded();

    NSUInteger want = (NSUInteger)MAX(4, MIN(8, (NSInteger)IPDPrefNum("iconCount")));
    NSInteger recents = MAX(0, MIN(3, (NSInteger)IPDPrefNum("recentCount")));
    for (UIView *list in ipdLists) {
        IPDApplyCapacity(list, want);
        // Suggestions list: hidden when recents are off (the defaults/model hooks
        // cover newly created models; this covers the one already running).
        @try {
            NSString *loc = [list iconLocation];
            if ([loc containsString:@"Suggestion"] || [loc containsString:@"Recent"]) {
                BOOL hide = recents == 0;
                if (list.hidden != hide) list.hidden = hide;
            }
        } @catch (NSException *e) {}
    }

    BOOL background = IPDPrefBool("background");
    UIColor *tint = IPDBackgroundColour();
    NSInteger style = IPDStyle();
    NSMutableArray *platterLikes = [NSMutableArray arrayWithArray:ipdPlatters ?: @[]];
    [platterLikes addObjectsFromArray:ipdDockViews ?: @[]];
    BOOL sawBackground = NO;
    for (UIView *v in platterLikes) {
        @try {
            UIView *bg = [v respondsToSelector:@selector(backgroundView)] ? [v backgroundView] : nil;
            if (bg) {
                sawBackground = YES;
                float opacity = background ? 1.0f : 0.0f;
                if (fabsf(bg.layer.opacity - opacity) > 0.01f) bg.layer.opacity = opacity;
                if (tint && ![bg.backgroundColor isEqual:tint]) bg.backgroundColor = tint;
            }
            UIView *divider = [v respondsToSelector:@selector(dividerView)] ? [v dividerView]
                            : [v respondsToSelector:@selector(separatorView)] ? [v separatorView] : nil;
            if (divider) {
                BOOL hide = !IPDPrefBool("divider") || recents == 0;
                if (divider.hidden != hide) divider.hidden = hide;
            }
        } @catch (NSException *e) {}
    }
    if (!sawBackground && !ipdLoggedNoBackground && ipdDockViews.count) {
        ipdLoggedNoBackground = YES;
        rl_log(@"[iPadDock] no separate dock background view (iOS 27 platter glass) - background settings limited");
    }
    // Corner style: only square/rounded override the native radius.
    if (style == 1 || style == 2) {
        CGFloat radius = style == 1 ? 12 : 24;
        for (UIView *platter in ipdPlatters) {
            @try {
                if (fabs(platter.layer.cornerRadius - radius) > 0.5) {
                    platter.layer.cornerRadius = radius;
                    platter.clipsToBounds = YES;
                }
            } @catch (NSException *e) {}
        }
    }

    // Hide the stock dock only once the native floating dock actually exists,
    // otherwise the user would be left with no dock at all.
    if (IPDPrefBool("hideStock") && ipdDockViews.count) {
        if (!ipdStockDocks.count) ipdStockDocks = rl_find_views("SBDockView");
        for (UIView *v in ipdStockDocks)
            if (!v.hidden) { v.hidden = YES; rl_when_app_gone(v, @selector(setHidden:), NO); }
    }
}

%hook SBFloatingDockController
+ (BOOL)isFloatingDockSupported {
    if (IPDEnabled()) return YES;
    return %orig;
}
- (id)initWithWindowScene:(id)scene iconController:(id)iconController {
    id orig = %orig;
    if (orig) ipdController = orig;
    return orig;
}
- (id)initWithIconController:(id)iconController {
    id orig = %orig;
    if (orig) ipdController = orig;
    return orig;
}
- (BOOL)isGesturePossible {
    if (IPDEnabled() && !IPDPrefBool("swipeReveal")) return NO;
    return %orig;
}
%end

%hook SBFloatingDockDefaults
- (BOOL)recentsEnabled {
    if (IPDEnabled()) return IPDPrefNum("recentCount") > 0;
    return %orig;
}
%end

%hook SBFloatingDockSuggestionsModel
// iOS 16+ (8 args) and iOS 13-15 (9 args); a missing one is skipped by the bridge.
- (id)initWithMaximumNumberOfSuggestions:(unsigned long long)max
                          iconController:(id)a2
                       recentsController:(id)a3
                        recentsDataStore:(id)a4
                         recentsDefaults:(id)a5
                    floatingDockDefaults:(id)a6
                    appSuggestionManager:(id)a7
                         analyticsClient:(id)a8
                   applicationController:(id)a9 {
    if (IPDEnabled())
        max = (unsigned long long)MAX(0, MIN(3, (NSInteger)IPDPrefNum("recentCount")));
    return %orig(max, a2, a3, a4, a5, a6, a7, a8, a9);
}
- (id)initWithMaximumNumberOfSuggestions:(unsigned long long)max
                          iconController:(id)a2
                       recentsController:(id)a3
                        recentsDataStore:(id)a4
                         recentsDefaults:(id)a5
                    floatingDockDefaults:(id)a6
                    appSuggestionManager:(id)a7
                   applicationController:(id)a8 {
    if (IPDEnabled())
        max = (unsigned long long)MAX(0, MIN(3, (NSInteger)IPDPrefNum("recentCount")));
    return %orig(max, a2, a3, a4, a5, a6, a7, a8);
}
%end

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
    if (home) dispatch_async(dispatch_get_main_queue(), ^{ IPDApply(NO); });
}
%end

%hook SBFluidSwitcherViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (IPDEnabled() && !IPDPrefBool("inSwitcher"))
        dispatch_async(dispatch_get_main_queue(), ^{
            IPDSweepIfNeeded();
            for (UIView *v in ipdDockViews) v.hidden = YES;
        });
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    if (IPDEnabled() && !IPDPrefBool("inSwitcher"))
        dispatch_async(dispatch_get_main_queue(), ^{
            for (UIView *v in ipdDockViews) v.hidden = NO;
            IPDApply(NO);
        });
}
%end

%ctor {
    rl_log(@"[iPadDock] native floating dock (style %ld)", (long)IPDStyle());
    rl_pref_changed("iPadDock", ^{ IPDApply(YES); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        IPDApply(YES);
        // If the controller exists but the dock was never presented (support was
        // off when SpringBoard launched), ask it to present once.
        id c = IPDCaptureController();
        @try {
            if (c && [c respondsToSelector:@selector(_presentFloatingDockIfDismissedAnimated:completionHandler:)])
                [c _presentFloatingDockIfDismissedAnimated:YES completionHandler:nil];
        } @catch (NSException *e) { rl_log(@"[iPadDock] present: %@", e); }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ IPDApply(YES); });
    });
}
