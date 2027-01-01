#import "AppData-Prefix.pch"
#import "Classes/Controller/ADDataViewController.h"
#import "Classes/Helpers/ADCustomization.h"
#import "Classes/Helpers/ADIconManager.h"

static NSArray *ADAppDataShortcutItems(NSArray *items, SBIconView *iconView) {
    if (!MLGMAppDataSettings.forceTouchMenuEnabled) return items;
    SBIcon *icon = iconView.icon;
    NSString *bundleID = [icon respondsToSelector:@selector(applicationBundleID)] ? icon.applicationBundleID : nil;
    if (![bundleID isKindOfClass:NSString.class] || bundleID.length == 0) {
        return items;
    }

    SBSApplicationShortcutItem *shortcutItem = [ADHelper applicationShortcutItem];
    if (!shortcutItem) return items;

    NSMutableArray *newItems = [NSMutableArray arrayWithArray:items ?: @[]];
    [newItems insertObject:shortcutItem atIndex:0];
    return newItems;
}

static BOOL ADActivateShortcut(SBSApplicationShortcutItem *item, SBIconView *iconView) {
    if (![item.type isEqualToString:kSBApplicationShortcutItemType]) return NO;
    [iconView dismissContextMenuWithCompletion:^{
        [ADDataViewController presentControllerFromSBIconView:iconView];
    }];
    return YES;
}

static BOOL ADIsAppIcon(SBIcon *icon) {
    static Class folder;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ folder = NSClassFromString(@"SBFolderIcon"); });
    return icon && ![icon isKindOfClass:folder] && [icon respondsToSelector:@selector(applicationBundleID)]
        && icon.applicationBundleID.length > 0;
}

// 图标容器随桌面复用，内部图片视图可能被替换。
static void ADSyncSwipe(SBIconView *view) {
    UIPanGestureRecognizer *swipe = view.adSwipeGestureRecognizer;
    if (!MLGMAppDataSettings.swipeUpEnabled || !ADIsAppIcon(view.icon)) {
        if (swipe.view) [view removeGestureRecognizer:swipe];
        return;
    }
    if (swipe.view == view && swipe.enabled) return;
    if (!swipe) {
        // Pan + 阈值触发：慢滑/短滑也能认，不像离散 Swipe 必须快速 flick。
        swipe = [[UIPanGestureRecognizer alloc] initWithTarget:view action:@selector(appDataDidSwipeUp:)];
        swipe.cancelsTouchesInView = NO;
        swipe.delegate = (id)view;
        view.adSwipeGestureRecognizer = swipe;
        rl_when_app_gone(swipe, @selector(setEnabled:), NO);
    }
    if (!swipe.enabled) swipe.enabled = YES;
    if (!swipe.view) [view addGestureRecognizer:swipe];
}

static void ADSyncListSwipes(UIView *list, Class iconClass, NSHashTable *seen) {
    for (UIView *child in list.subviews) {
        if ([seen containsObject:child]) continue;
        [seen addObject:child];
        if ([child isKindOfClass:iconClass]) ADSyncSwipe((SBIconView *)child);
        else ADSyncListSwipes(child, iconClass, seen);
    }
}

// 单次查找最多返回 64 个视图，满额时按桌面分页补全。
static void ADRefreshVisibleSwipesNow(void) {
    NSArray *views = rl_find_views("SBIconView");
    for (SBIconView *view in views) ADSyncSwipe(view);
    if (views.count < 64) return;
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (SBIconView *view in views) [seen addObject:view];
    Class iconClass = NSClassFromString(@"SBIconView");
    for (UIView *list in rl_find_views("SBIconListView")) ADSyncListSwipes(list, iconClass, seen);
}

// 刷新防抖：图标复用/翻页时多次触发只扫一遍。
static void ADRefreshVisibleSwipes(void) {
    static dispatch_block_t pending;
    if (pending) dispatch_block_cancel(pending);
    pending = dispatch_block_create((dispatch_block_flags_t)0, ^{ ADRefreshVisibleSwipesNow(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), pending);
}

%group SHARED_HOOKS

%hook SBIconView

%property (nonatomic, retain) UIPanGestureRecognizer *adSwipeGestureRecognizer;

- (void)didMoveToWindow {
    %orig;
    if (self.window) ADSyncSwipe(self);
}

- (void)setIcon:(SBIcon *)icon {
    %orig;
    if (self.window) ADSyncSwipe(self);
}

- (void)setIcon:(SBIcon *)icon animated:(BOOL)animated {
    %orig;
    if (self.window) ADSyncSwipe(self);
}

- (void)layoutSubviews {
    %orig;
    if (self.window) ADSyncSwipe(self);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return gesture == self.adSwipeGestureRecognizer;
}

%new
- (void)appDataDidSwipeUp:(UIPanGestureRecognizer *)gesture {
    static const void *firedKey = &firedKey;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(gesture, firedKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    if (gesture.state != UIGestureRecognizerStateChanged) return;
    if (objc_getAssociatedObject(gesture, firedKey)) return;
    CGPoint move = [gesture translationInView:self];
    if (move.y > -28 || fabs(move.y) < fabs(move.x) * 1.2) return;
    if (!MLGMAppDataSettings.swipeUpEnabled || !self.window || !ADIsAppIcon(self.icon)) return;
    if ([self respondsToSelector:@selector(isEditing)] && [(id)self isEditing]) return;
    objc_setAssociatedObject(gesture, firedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [ADDataViewController presentControllerFromSBIconView:self];
}

%end

%end

%group APPDATA_NAME_HOOKS
%hook SBLeafIcon
- (NSString *)displayNameForLocation:(NSString *)location {
    if ([ADCustomization hasNames]) {
        NSString *name = [ADCustomization nameForIdentifier:self.applicationBundleID];
        if (name) return name;
    }
    return %orig;
}
%end
%hook SBHApplicationIcon
- (NSString *)applicationDisplayName {
    if ([ADCustomization hasNames]) {
        NSString *name = [ADCustomization nameForIdentifier:self.applicationBundleID];
        if (name) return name;
    }
    return %orig;
}
%end
%end

%group APPDATA_ICON_HOOKS
%hook SBIconImageView
- (BOOL)shouldDisplayImageLayer {
    if ([ADCustomization hasIcons] && [ADIconManager customImageForBundleID:self.icon.applicationBundleID]) return NO;
    return %orig;
}
- (BOOL)shouldForceBitmapImages {
    if ([ADCustomization hasIcons] && [ADCustomization hasIconForIdentifier:self.icon.applicationBundleID]) return YES;
    return %orig;
}
- (void)updateImageContentsWithImage:(UIImage *)image imageAppearance:(id)appearance animated:(BOOL)animated shouldClearDisplayedLayer:(BOOL)clearLayer {
    UIImage *custom = [ADCustomization hasIcons] ? [ADIconManager customImageForBundleID:self.icon.applicationBundleID] : nil;
    if (custom) rl_when_app_gone(self, @selector(updateImageContentsAnimated:), NO);
    %orig(custom ?: image, appearance, animated, custom ? YES : clearLayer);
}
- (void)applyImageLayerView:(id)layerView animated:(BOOL)animated shouldClearDisplayedImage:(BOOL)clearImage {
    UIImage *custom = layerView && [ADCustomization hasIcons] ? [ADIconManager customImageForBundleID:self.icon.applicationBundleID] : nil;
    if (custom) {
        [self updateImageContentsWithImage:custom imageAppearance:self.effectiveIconImageAppearance animated:animated shouldClearDisplayedLayer:YES];
    } else {
        %orig;
    }
}
%end
%end

BOOL ADEnableNameCustomization(void) {
    static BOOL enabled;
    if (enabled) return YES;
    if (![NSClassFromString(@"SBLeafIcon") instancesRespondToSelector:@selector(displayNameForLocation:)] ||
        ![NSClassFromString(@"SBHApplicationIcon") instancesRespondToSelector:@selector(applicationDisplayName)]) return NO;
    %init(APPDATA_NAME_HOOKS);
    enabled = YES;
    return YES;
}

BOOL ADEnableIconCustomization(void) {
    static BOOL enabled;
    if (enabled) return YES;
    Class cls = NSClassFromString(@"SBIconImageView");
    if (![cls instancesRespondToSelector:@selector(shouldForceBitmapImages)] ||
        ![cls instancesRespondToSelector:@selector(shouldDisplayImageLayer)] ||
        ![cls instancesRespondToSelector:@selector(applyImageLayerView:animated:shouldClearDisplayedImage:)] ||
        ![cls instancesRespondToSelector:@selector(updateImageContentsWithImage:imageAppearance:animated:shouldClearDisplayedLayer:)]) return NO;
    %init(APPDATA_ICON_HOOKS);
    enabled = YES;
    return YES;
}

#pragma mark - Context Menu

%group CONTEXT_MENU_PROVIDER_HOOKS

%hook SBHIconViewApplicationShortcutsContextMenuProvider

- (NSArray *)effectiveApplicationShortcutItemsForIconView:(SBIconView *)iconView {
    return ADAppDataShortcutItems(%orig, iconView);
}

+ (void)activateShortcut:(SBSApplicationShortcutItem *)item withBundleIdentifier:(NSString *)bundleID forIconView:(SBIconView *)iconView {
    if (!ADActivateShortcut(item, iconView)) %orig;
}

%end

%end

%group ICON_VIEW_CONTEXT_MENU_HOOKS

%hook SBIconView

- (NSArray *)effectiveApplicationShortcutItems {
    return ADAppDataShortcutItems(%orig, self);
}

+ (void)activateShortcut:(SBSApplicationShortcutItem *)item withBundleIdentifier:(NSString *)bundleID forIconView:(SBIconView *)iconView {
    if (!ADActivateShortcut(item, iconView)) %orig;
}

%end

%end

%ctor {
    [ADCustomization reload];
    if ([ADCustomization hasNames]) ADEnableNameCustomization();
    if ([ADCustomization hasIcons]) ADEnableIconCustomization();
    [MLGMAppDataSettings observePreferencesWithAppearanceUpdate:^{
        [ADDataViewController refreshAppearance];
    } swipeUpdate:^{
        ADRefreshVisibleSwipes();
    }];
    %init(SHARED_HOOKS);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (MLGMAppDataSettings.swipeUpEnabled) ADRefreshVisibleSwipes();
        [ADIconManager refreshCustomizations];
    });

    Class menuProvider = NSClassFromString(@"SBHIconViewApplicationShortcutsContextMenuProvider");
    if ([menuProvider instancesRespondToSelector:@selector(effectiveApplicationShortcutItemsForIconView:)]
        && [menuProvider respondsToSelector:@selector(activateShortcut:withBundleIdentifier:forIconView:)]) {
        %init(CONTEXT_MENU_PROVIDER_HOOKS);
    } else {
        Class iconView = NSClassFromString(@"SBIconView");
        if ([iconView instancesRespondToSelector:@selector(effectiveApplicationShortcutItems)]
            && [iconView respondsToSelector:@selector(activateShortcut:withBundleIdentifier:forIconView:)]) {
            %init(ICON_VIEW_CONTEXT_MENU_HOOKS);
        }
    }
}
