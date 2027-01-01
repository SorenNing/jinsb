#import "AppData-Prefix.pch"
#import "Classes/Controller/ADDataViewController.h"
#import "Classes/Helpers/ADCustomization.h"
#import "Classes/Helpers/ADIconManager.h"
#import "Classes/Helpers/ADFeatureStore.h"
#import "Classes/Helpers/ADFeatureEngine.h"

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
    // layoutSubviews 高频调用：手势已挂好直接返回，不查偏好不查图标类型。
    // 开关变化由 ADRefreshVisibleSwipes 全量同步处理。
    if (swipe && swipe.view == view && swipe.enabled) return;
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

// 真后台🔒/运行指示器同步。只在 setIcon/didMoveToWindow/偏好变化时调用，
// 绝不挂 layoutSubviews：插件代码在 jinsb 进程，hook 每次调用都是跨进程往返，
// 桌面滑动时每图标每帧 layout 会把 SpringBoard 主线程堵死（上一轮只砍了
// hook 内部工作、没砍 hook 本身，所以仍卡）。
static void ADSyncIndicator(SBIconView *view) {
    static const void *lockKey = &lockKey;
    UILabel *lock = objc_getAssociatedObject(view, lockKey);
    NSString *bid = nil;
    BOOL showLock = NO, showDot = NO;
    if ([ADFeatureStore hasIndicatorWork]) {
        bid = [view.icon respondsToSelector:@selector(applicationBundleID)] ? view.icon.applicationBundleID : nil;
        BOOL immortal = bid.length && [ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES] &&
            ([ADFeatureStore contains:bid inKey:ADImmortalLockedApps] ||
             [ADFeatureStore contains:bid inKey:ADImmortalForegroundApps]);
        showLock = immortal && [ADFeatureStore boolForKey:ADImmortalLockIndicatorEnabled defaultValue:YES];
        if (!showLock && immortal && [ADFeatureStore boolForKey:ADImmortalIndicatorEnabled defaultValue:YES])
            showDot = YES;
        if (!showLock && !showDot && bid.length &&
            [ADFeatureStore boolForKey:RunningIndicatorEnabled defaultValue:NO]) {
            id app = [[NSClassFromString(@"SBApplicationController") sharedInstance]
                      applicationWithBundleIdentifier:bid];
            showDot = app && [[app processState] isRunning];
        }
    }
    if (!showLock && !showDot) {
        if (lock) { [lock removeFromSuperview]; objc_setAssociatedObject(view, lockKey, nil, OBJC_ASSOCIATION_ASSIGN); }
        return;
    }
    if (!lock) {
        lock = [[UILabel alloc] initWithFrame:CGRectMake(-4, -4, 20, 20)];
        lock.font = [UIFont systemFontOfSize:14];
        lock.textAlignment = NSTextAlignmentCenter;
        lock.userInteractionEnabled = NO;
        // 贴左上角，尺寸变化靠 autoresizing，不需要 layout 回调。
        lock.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
        [view addSubview:lock];
        objc_setAssociatedObject(view, lockKey, lock, OBJC_ASSOCIATION_ASSIGN);
        rl_when_app_gone(lock, @selector(removeFromSuperview), 0);
    }
    lock.text = showLock ? @"🔒" : @"●";
    lock.textColor = UIColor.systemGreenColor;
    [view bringSubviewToFront:lock];
}

static void ADSyncIconView(SBIconView *view) {
    ADSyncSwipe(view);
    ADSyncIndicator(view);
}

static void ADSyncListSwipes(UIView *list, Class iconClass, NSHashTable *seen) {
    for (UIView *child in list.subviews) {
        if ([seen containsObject:child]) continue;
        [seen addObject:child];
        if ([child isKindOfClass:iconClass]) ADSyncIconView((SBIconView *)child);
        else ADSyncListSwipes(child, iconClass, seen);
    }
}

// 单次查找最多返回 64 个视图，满额时按桌面分页补全。
static void ADRefreshVisibleSwipesNow(void) {
    NSArray *views = rl_find_views("SBIconView");
    for (SBIconView *view in views) ADSyncIconView(view);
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
    if (self.window) ADSyncIconView(self);
}

- (void)setIcon:(SBIcon *)icon {
    %orig;
    if (self.window) ADSyncIconView(self);
}

- (void)setIcon:(SBIcon *)icon animated:(BOOL)animated {
    %orig;
    if (self.window) ADSyncIconView(self);
}
// 注意：不要 hook layoutSubviews。桌面滑动时每图标每帧调用，
// 跨进程 hook 往返本身就足以造成整页滑动卡顿。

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


#pragma mark - AppData 2.1.1 功能 hooks（面板外观不变，只补功能）

static NSString *ADBundleIDOfIcon(id icon) {
    if ([icon respondsToSelector:@selector(applicationBundleID)]) {
        id bid = [icon applicationBundleID];
        if ([bid isKindOfClass:NSString.class] && [bid length]) return bid;
    }
    return nil;
}
static BOOL ADInSet(NSString *bid, NSString *key) {
    return bid.length && [ADFeatureStore contains:bid inKey:key];
}
static NSArray *ADRedirectRulesFor(NSString *bid) {
    id rules = [ADFeatureStore dictForKey:ADRedirectRules][bid ?: @""];
    return [rules isKindOfClass:NSArray.class] ? rules : @[];
}
static void ADToastIfEnabled(NSString *text) {
    if ([ADFeatureStore boolForKey:ADImmortalToastEnabled defaultValue:YES])
        [ADFeatureEngine showToast:text];
}
// 打开需验证：Face ID/密码，验证通过后放行一次
static NSMutableSet *ADAuthPassed;
static BOOL ADRequireAuth(NSString *bid, dispatch_block_t retry) {
    if (!ADInSet(bid, ADRequireAuthApps)) return NO;
    if (!ADAuthPassed) ADAuthPassed = [NSMutableSet set];
    if ([ADAuthPassed containsObject:bid]) { [ADAuthPassed removeObject:bid]; return NO; }
    Class ctxClass = NSClassFromString(@"LAContext");
    if (!ctxClass) return NO;
    id<ADLAContext> ctx = [[ctxClass alloc] init];
    SEL canSel = @selector(canEvaluatePolicy:error:);
    SEL evalSel = @selector(evaluatePolicy:localizedReason:reply:);
    if (![ctx respondsToSelector:canSel] || ![ctx respondsToSelector:evalSel]) return NO;
    // LAPolicyDeviceOwnerAuthentication = 2（生物识别或密码）
    if (![ctx canEvaluatePolicy:2 error:nil]) return NO;
    [ctx evaluatePolicy:2 localizedReason:@"打开此应用需要验证" reply:^(BOOL success, NSError *error) {
        if (success) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [ADAuthPassed addObject:bid];
                if (retry) retry();
            });
        }
    }];
    return YES;
}
// 点击图标打开前的拦截：禁止打开/重定向被打开/验证。返回 YES 表示已拦截。
static BOOL ADShouldBlockTap(NSString *bid, dispatch_block_t retry) {
    if (!bid.length) return NO;
    if (ADInSet(bid, ADBlockedLaunchApps) || [ADRedirectRulesFor(bid) containsObject:@"blockBeingOpened"]) {
        ADToastIfEnabled(@"此应用已被禁止打开");
        return YES;
    }
    if (ADRequireAuth(bid, retry)) return YES;
    return NO;
}


static BOOL ADOffloadInsteadOfUninstall(NSString *bid) {
    if (!bid.length || ![ADFeatureStore boolForKey:ADOffloadModeEnabled defaultValue:NO]) return NO;
    Class coord = NSClassFromString(@"IXAppInstallCoordinator");
    SEL sel = @selector(demoteAppToPlaceholderWithBundleID:forReason:waitForDeletion:completion:);
    if (!coord || ![coord respondsToSelector:sel]) return NO;
    [coord demoteAppToPlaceholderWithBundleID:bid forReason:0 waitForDeletion:NO completion:^(NSError *error) {
        ADToastIfEnabled(error ? @"卸载保留数据失败" : @"已卸载应用，数据保留");
    }];
    return YES;
}

static NSString *ADBundleIDOfContainer(id container) {
    NSString *bid = nil;
    @try {
        id layout = [container respondsToSelector:@selector(appLayout)] ? [container performSelector:@selector(appLayout)] : nil;
        id roles = [layout respondsToSelector:@selector(rolesToLayoutItemsMap)] ? [layout performSelector:@selector(rolesToLayoutItemsMap)] : nil;
        for (id item in [roles allValues]) {
            if ([item respondsToSelector:@selector(bundleIdentifier)]) { bid = [item bundleIdentifier]; break; }
        }
    } @catch (id e) {}
    return bid;
}


%group FEATURE_HOOKS

%hook SBIconView
- (void)_handleTap {
    NSString *bid = ADBundleIDOfIcon(self.icon);
    __weak SBIconView *weakSelf = self;
    if (ADShouldBlockTap(bid, ^{ [weakSelf _handleTap]; })) return;
    %orig;
}
%end




%hook SBNCAlertingController
- (BOOL)alertOnPresentationForNotificationRequest:(id)request presentingDestination:(id)destination {
    NSString *bid = nil;
    @try {
        id section = [request respondsToSelector:@selector(sectionIdentifier)] ? [request sectionIdentifier] : nil;
        if ([section isKindOfClass:NSString.class]) bid = section;
    } @catch (id e) {}
    if (ADInSet(bid, ADBlockedNotifications)) return NO;
    if (ADInSet(bid, ADMutedNotifications)) return NO;
    return %orig;
}
%end

%hook SBFluidSwitcherViewController
- (void)didSelectContainer:(id)container modifierFlags:(long long)flags {
    NSString *bid = ADBundleIDOfContainer(container);
    if (bid.length && ADShouldBlockTap(bid, nil)) return;
    %orig;
}
// 真后台：后台卡片上滑清不掉（锁定/前台名单）。killContainer:forReason:
// 是 iOS 16+ 多任务上滑杀卡的入口；真机若仍能清掉，说明入口已改名，需日志核对。
- (void)killContainer:(id)container forReason:(long long)reason {
    NSString *bid = ADBundleIDOfContainer(container);
    if (bid.length && [ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES] &&
        (ADInSet(bid, ADImmortalLockedApps) || ADInSet(bid, ADImmortalForegroundApps))) {
        ADToastIfEnabled(@"真后台锁定中，后台卡片清不掉");
        return;
    }
    %orig;
}
%end

%hook SpringBoard
- (void)frontDisplayDidChange:(id)display {
    %orig;
    [ADFeatureEngine refresh];
}
- (BOOL)launchApplicationWithIdentifier:(NSString *)bid suspended:(BOOL)suspended {
    // 重定向拦截：当前前台应用设了规则时，禁止它打开其他应用/App Store/Safari
    @try {
        id front = [self respondsToSelector:@selector(_accessibilityFrontMostApplication)]
            ? [self _accessibilityFrontMostApplication] : nil;
        NSString *frontID = [front respondsToSelector:@selector(bundleIdentifier)] ? [front bundleIdentifier] : nil;
        if (frontID.length && bid.length && ![frontID isEqualToString:bid]) {
            NSArray *rules = ADRedirectRulesFor(frontID);
            BOOL isStore = [bid isEqualToString:@"com.apple.AppStore"];
            BOOL isSafari = [bid isEqualToString:@"com.apple.mobilesafari"];
            if ([rules containsObject:@"blockOpeningOthers"] ||
                (isStore && [rules containsObject:@"blockAppStore"]) ||
                (isSafari && [rules containsObject:@"blockSafari"])) {
                ADToastIfEnabled(@"已拦截此应用打开其他应用");
                return NO;
            }
            id custom = [ADFeatureStore dictForKey:CustomBlockedApplications][frontID];
            if ([custom isKindOfClass:NSArray.class] && [custom containsObject:bid]) {
                ADToastIfEnabled(@"已拦截此应用打开该应用");
                return NO;
            }
        }
    } @catch (id e) {}
    if (ADInSet(bid, ADBlockedLaunchApps)) { ADToastIfEnabled(@"此应用已被禁止打开"); return NO; }
    return %orig;
}
%end

%end


// 以下三组只在对应功能真开启时才装 hook：没开启时零 hook、零开销。
// （hook 本身是跨进程往返，桌面滑动/图标布局时会高频触发，不能常驻。）
%group UNINSTALL_HOOKS
%hook SBHIconManager
- (void)uninstallIcon:(id)icon {
    if (ADInSet(ADBundleIDOfIcon(icon), ADBlockedUninstallApps)) { ADToastIfEnabled(@"此应用已被禁止卸载"); return; }
    if (ADOffloadInsteadOfUninstall(ADBundleIDOfIcon(icon))) return;
    %orig;
}
- (void)uninstallIcon:(id)icon animate:(BOOL)animate {
    if (ADInSet(ADBundleIDOfIcon(icon), ADBlockedUninstallApps)) { ADToastIfEnabled(@"此应用已被禁止卸载"); return; }
    if (ADOffloadInsteadOfUninstall(ADBundleIDOfIcon(icon))) return;
    %orig;
}
- (void)uninstallIcon:(id)icon animate:(BOOL)animate completion:(id)completion {
    if (ADInSet(ADBundleIDOfIcon(icon), ADBlockedUninstallApps)) {
        ADToastIfEnabled(@"此应用已被禁止卸载");
        if (completion) ((void (^)(void))completion)();
        return;
    }
    %orig;
}
%end

%hook SBLeafIcon
- (BOOL)isUninstallSupported {
    if (ADInSet(ADBundleIDOfIcon(self), ADBlockedUninstallApps)) return NO;
    return %orig;
}
%end
%end

%group HIDDEN_HOOKS
%hook SBHIconModel
- (BOOL)isIconVisible:(id)icon {
    if ([ADFeatureStore hasHiddenApps] && ADInSet(ADBundleIDOfIcon(icon), ADHiddenApps)) return NO;
    return %orig;
}
- (id)visibleIconIdentifiers {
    if (![ADFeatureStore hasHiddenApps]) return %orig;
    id ids = %orig;
    NSSet *hidden = [ADFeatureStore setForKey:ADHiddenApps];
    if (!hidden.count || ![ids isKindOfClass:NSSet.class]) return ids;
    NSMutableSet *visible = [ids mutableCopy];
    [visible minusSet:hidden];
    return visible;
}
%end

%hook SBIconController
- (BOOL)isIconVisibleForBundleIdentifier:(NSString *)bid {
    if ([ADFeatureStore hasHiddenApps] && ADInSet(bid, ADHiddenApps)) return NO;
    return %orig;
}
%end
%end

%group BADGE_HOOKS
%hook SBApplication
- (id)badgeValue {
    if (![ADFeatureStore hasCustomBadges]) return %orig;
    NSString *bid = [self respondsToSelector:@selector(bundleIdentifier)] ? [self bundleIdentifier] : nil;
    id custom = bid.length ? [ADFeatureStore dictForKey:ADCustomBadges][bid] : nil;
    if ([custom isKindOfClass:NSNumber.class]) {
        return [custom integerValue] > 0 ? custom : nil;
    }
    return %orig;
}
- (void)setBadgeValue:(id)value {
    NSString *bid = [self respondsToSelector:@selector(bundleIdentifier)] ? [self bundleIdentifier] : nil;
    if (bid.length && [value isKindOfClass:NSNumber.class])
        [ADFeatureStore setDictValue:value forKey:ADRealBadges bundleID:bid];
    %orig;
}
%end
%end

static void ADEnableConditionalHooks(void) {
    static BOOL uninstallOn, hiddenOn, badgeOn;
    if (!uninstallOn && ([ADFeatureStore setForKey:ADBlockedUninstallApps].count ||
        [ADFeatureStore boolForKey:ADOffloadModeEnabled defaultValue:NO])) {
        %init(UNINSTALL_HOOKS); uninstallOn = YES;
    }
    if (!hiddenOn && [ADFeatureStore hasHiddenApps]) { %init(HIDDEN_HOOKS); hiddenOn = YES; }
    if (!badgeOn && [ADFeatureStore hasCustomBadges]) { %init(BADGE_HOOKS); badgeOn = YES; }
}

%ctor {
    [ADCustomization reload];
    if ([ADCustomization hasNames]) ADEnableNameCustomization();
    if ([ADCustomization hasIcons]) ADEnableIconCustomization();
    [MLGMAppDataSettings observePreferencesWithAppearanceUpdate:^{
        [ADDataViewController refreshAppearance];
    } swipeUpdate:^{
        // 任意 AppData 偏好变化都走这里：补装条件 hook + 同步可见图标（手势/🔒）。
        ADEnableConditionalHooks();
        ADRefreshVisibleSwipes();
    }];
    %init(SHARED_HOOKS);
    [ADFeatureStore reload];
    [ADFeatureEngine start];
    %init(FEATURE_HOOKS);
    ADEnableConditionalHooks();
    dispatch_async(dispatch_get_main_queue(), ^{
        ADRefreshVisibleSwipes(); // 同步上滑手势 + 真后台🔒指示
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
