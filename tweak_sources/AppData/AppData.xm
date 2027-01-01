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
// 偏好代数：只有手势/指示器相关配置变化才 +1（见 ADIconWorkSignature），
// 图标同步去重靠它判断要不要重跑；无关偏好变化不惊动图标。
static _Atomic unsigned ADPrefGeneration;
static BOOL ADIconWorkActive;   // 上次全量刷新时手势/指示器是否在工作
static BOOL ADSharedHooksOn;    // SHARED_HOOKS 是否已安装

// 跨进程模型下每一次远程调用都阻塞 SpringBoard 主线程。桌面滑动时
// 图标被批量复用，同步路径必须做到：同图标同代数重复触发零远程调用。
// bid 按对象代理指针本地缓存（代理按远程指针缓存、身份稳定），
// 图标/应用对象查过一次 bundle id 后永不再查。
static NSMutableDictionary *ADBidCache;   // 对象指针 -> bid（NSNull 表示无）
static NSString *ADCachedBundleID(id obj, SEL sel) {
    if (!obj) return nil;
    if (!ADBidCache) ADBidCache = [NSMutableDictionary dictionary];
    NSNumber *key = @((uintptr_t)obj);
    id cached = ADBidCache[key];
    if (cached) return cached == NSNull.null ? nil : cached;
    NSString *bid = nil;
    if ([obj respondsToSelector:sel]) {
        id raw = [obj performSelector:sel];
        if ([raw isKindOfClass:NSString.class] && [raw length]) bid = raw;
    }
    if (ADBidCache.count > 1024) [ADBidCache removeAllObjects];
    ADBidCache[key] = bid ?: NSNull.null;
    return bid;
}
static NSString *ADIconBundleID(id icon) {
    return ADCachedBundleID(icon, @selector(applicationBundleID));
}

// 手势对象本地缓存：adSwipeGestureRecognizer 属性 getter 本身是远程调用，
// 同步热路径不能每次都读它。旧注入留下的 Pan 只在首次同步时查一次属性清掉。
static NSMutableDictionary *ADSwipeByView;  // view 指针 -> 手势代理
static NSMutableSet *ADLegacyChecked;       // 已查过旧手势的 view 指针

static void ADSyncSwipe(SBIconView *view, NSString *bid) {
    if (!ADSwipeByView) ADSwipeByView = [NSMutableDictionary dictionary];
    if (!ADLegacyChecked) ADLegacyChecked = [NSMutableSet set];
    NSNumber *key = @((uintptr_t)view);
    UISwipeGestureRecognizer *swipe = ADSwipeByView[key];
    // 文件夹等无 bid 图标：没挂过手势就直接走，不查旧手势属性
    // （旧版只给有 bid 的图标挂过；桌面翻页时文件夹图标批量复用，
    // 每个都跨进程读一次属性纯属浪费）。
    if (!bid.length && !swipe) return;
    if (!swipe && ![ADLegacyChecked containsObject:key]) {
        [ADLegacyChecked addObject:key];
        if (ADLegacyChecked.count > 1024) [ADLegacyChecked removeAllObjects];
        // 旧版注入留下的 Pan 手势必须换掉，否则逐帧回调还在。
        UISwipeGestureRecognizer *legacy = view.adSwipeGestureRecognizer;
        if (legacy && [legacy isKindOfClass:UISwipeGestureRecognizer.class]) {
            swipe = legacy;
            ADSwipeByView[key] = swipe;
        } else if (legacy && legacy.view) {
            [view removeGestureRecognizer:legacy];
            view.adSwipeGestureRecognizer = nil;
        }
    }
    if (!MLGMAppDataSettings.swipeUpEnabled || !bid.length) {
        if (swipe) {
            if (swipe.view) [view removeGestureRecognizer:swipe];
            [ADSwipeByView removeObjectForKey:key];
            view.adSwipeGestureRecognizer = nil;
        }
        return;
    }
    if (swipe) return;  // 已挂好：不读 swipe.view/enabled，零远程调用
    // 必须用离散 Swipe，不能用 Pan：Pan 的 action/delegate 在手指滑动的
    // 每一帧（120Hz 触摸移动）都跨进程回调 jinsb，桌面左右滑动时手指
    // 压着图标，每帧十来次远程调用堵住 SpringBoard 主线程，又卡又烫。
    // Swipe 只在识别成功那一下回调一次；方向向上与左右翻页不冲突，
    // simultaneous delegate 保证不被翻页/长按手势吞掉（delegate 只在
    // 手势状态转换时问一次，不是逐帧）。
    swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:view action:@selector(appDataDidSwipeUp:)];
    swipe.direction = UISwipeGestureRecognizerDirectionUp;
    swipe.cancelsTouchesInView = NO;
    swipe.delegate = (id)view;
    view.adSwipeGestureRecognizer = swipe;
    ADSwipeByView[key] = swipe;
    rl_when_app_gone(swipe, @selector(setEnabled:), NO);
    [view addGestureRecognizer:swipe];
}

// 真后台🔒/运行指示器同步。只在 setIcon/偏好变化时调用，
// 绝不挂 layoutSubviews：插件代码在 jinsb 进程，hook 每次调用都是跨进程往返，
// 桌面滑动时每图标每帧 layout 会把 SpringBoard 主线程堵死。
// 🔒标签本地缓存：objc_getAssociatedObject 在跨进程模型下是远程调用，
// 每次 setIcon 同步都读一次，桌面翻页批量复用时全堵在 SpringBoard 主线程。
// 标签和上次显示状态都按 view 指针存本地，状态没变零远程调用。
static NSMutableDictionary *ADLockByView;    // view 指针 -> UILabel 代理
static NSMutableDictionary *ADLockState;     // view 指针 -> @0 无 / @1 🔒 / @2 ●
static void ADSyncIndicator(SBIconView *view, NSString *bid) {
    if (!ADLockByView) ADLockByView = [NSMutableDictionary dictionary];
    if (!ADLockState) ADLockState = [NSMutableDictionary dictionary];
    NSNumber *viewKey = @((uintptr_t)view);
    UILabel *lock = ADLockByView[viewKey];
    BOOL showLock = NO, showDot = NO;
    if ([ADFeatureStore hasIndicatorWork] && bid.length) {
        BOOL immortal = [ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES] &&
            ([ADFeatureStore contains:bid inKey:ADImmortalLockedApps] ||
             [ADFeatureStore contains:bid inKey:ADImmortalForegroundApps]);
        showLock = immortal && [ADFeatureStore boolForKey:ADImmortalLockIndicatorEnabled defaultValue:YES];
        if (!showLock && immortal && [ADFeatureStore boolForKey:ADImmortalIndicatorEnabled defaultValue:YES])
            showDot = YES;
        if (!showLock && !showDot &&
            [ADFeatureStore boolForKey:RunningIndicatorEnabled defaultValue:NO]) {
            static id controller;
            if (!controller)
                controller = [NSClassFromString(@"SBApplicationController") sharedInstance];
            id app = [controller applicationWithBundleIdentifier:bid];
            showDot = app && [[app processState] isRunning];
        }
    }
    NSInteger want = showLock ? 1 : showDot ? 2 : 0;
    if ([ADLockState[viewKey] integerValue] == want && (want == 0 || lock)) return;
    ADLockState[viewKey] = @(want);
    if (!want) {
        if (lock) { [lock removeFromSuperview]; [ADLockByView removeObjectForKey:viewKey]; }
        return;
    }
    BOOL created = NO;
    if (!lock) {
        lock = [[UILabel alloc] initWithFrame:CGRectMake(-4, -4, 20, 20)];
        lock.font = [UIFont systemFontOfSize:14];
        lock.textAlignment = NSTextAlignmentCenter;
        lock.userInteractionEnabled = NO;
        // 贴左上角，尺寸变化靠 autoresizing，不需要 layout 回调。
        lock.autoresizingMask = UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleBottomMargin;
        [view addSubview:lock];
        ADLockByView[viewKey] = lock;
        rl_when_app_gone(lock, @selector(removeFromSuperview), 0);
        created = YES;
    }
    lock.text = showLock ? @"🔒" : @"●";
    lock.textColor = UIColor.systemGreenColor;
    if (created) [view bringSubviewToFront:lock];
}

// 同步入口：view+icon+代数都没变就直接返回（零远程调用）。
// 桌面翻页时图标批量复用，setIcon 连发，靠这里把重复同步全挡掉；
// 手势/指示器相关偏好变化时代数 +1，立刻重跑，🔒开关即时生效。
static void ADSyncIconView(SBIconView *view, SBIcon *icon) {
    static NSMutableDictionary *synced;   // view 指针 -> @[代数, icon 指针]
    if (!synced) synced = [NSMutableDictionary dictionary];
    NSNumber *key = @((uintptr_t)view);
    NSArray *last = synced[key];
    unsigned gen = ADPrefGeneration;
    if (last && [last[0] unsignedIntValue] == gen &&
        [last[1] unsignedLongLongValue] == (uintptr_t)icon) return;
    if (synced.count > 512) [synced removeAllObjects];
    synced[key] = @[@(gen), @((uintptr_t)icon)];
    // 手势关、指示器无活、这个 view 上也没残留手势/🔒：连 bid 都不用查。
    if (!MLGMAppDataSettings.swipeUpEnabled && ![ADFeatureStore hasIndicatorWork] &&
        !ADSwipeByView[key] && !ADLockByView[key]) return;
    NSString *bid = ADIconBundleID(icon);
    ADSyncSwipe(view, bid);
    ADSyncIndicator(view, bid);
}

static void ADSyncListSwipes(UIView *list, Class iconClass, NSHashTable *seen) {
    for (UIView *child in list.subviews) {
        if ([seen containsObject:child]) continue;
        [seen addObject:child];
        if ([child isKindOfClass:iconClass]) {
            SBIconView *view = (SBIconView *)child;
            ADSyncIconView(view, view.icon);
        } else ADSyncListSwipes(child, iconClass, seen);
    }
}

// 单次查找最多返回 64 个视图，满额时按桌面分页补全。
static void ADRefreshVisibleSwipesNow(void) {
    if (!ADSharedHooksOn) return;
    // 手势关、指示器无活、且上次也 inactive：不用扫整个视图树
    // （rl_find_views 是跨进程遍历 SpringBoard 全部窗口，很贵）。
    // 从 active 变 inactive 的那一次仍要扫，把残留手势/🔒清掉。
    BOOL active = MLGMAppDataSettings.swipeUpEnabled || [ADFeatureStore hasIndicatorWork];
    if (!active && !ADIconWorkActive) return;
    ADIconWorkActive = active;
    NSArray *views = rl_find_views("SBIconView");
    for (SBIconView *view in views) ADSyncIconView(view, view.icon);
    if (views.count < 64) return;
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (SBIconView *view in views) [seen addObject:view];
    Class iconClass = NSClassFromString(@"SBIconView");
    for (UIView *list in rl_find_views("SBIconListView")) ADSyncListSwipes(list, iconClass, seen);
}

// 刷新防抖：多次触发只扫一遍。
static void ADRefreshVisibleSwipes(void) {
    static dispatch_block_t pending;
    if (pending) dispatch_block_cancel(pending);
    pending = dispatch_block_create((dispatch_block_flags_t)0, ^{ ADRefreshVisibleSwipesNow(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), pending);
}

// 手势/指示器相关配置签名：签名没变，偏好变化就不扫视图树、不惊动图标。
static NSString *ADIconWorkSignature(void) {
    NSMutableString *sig = [NSMutableString stringWithFormat:@"%d%d%d%d%d%d|",
        MLGMAppDataSettings.swipeUpEnabled,
        [ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES],
        [ADFeatureStore boolForKey:ADImmortalIndicatorEnabled defaultValue:YES],
        [ADFeatureStore boolForKey:ADImmortalLockIndicatorEnabled defaultValue:YES],
        [ADFeatureStore boolForKey:RunningIndicatorEnabled defaultValue:NO],
        [ADFeatureStore hasIndicatorWork]];
    for (NSString *key in @[ADImmortalLockedApps, ADImmortalForegroundApps]) {
        NSArray *sorted = [[ADFeatureStore setForKey:key] allObjects];
        [sig appendString:[[sorted sortedArrayUsingSelector:@selector(compare:)]
                           componentsJoinedByString:@","]];
        [sig appendString:@"|"];
    }
    return sig;
}

%group SHARED_HOOKS

%hook SBIconView

%property (nonatomic, retain) UISwipeGestureRecognizer *adSwipeGestureRecognizer;

// 只挂 setIcon: 一条（Themes 插件同款，桌面图标复用必走这里）。
// didMoveToWindow/setIcon:animated: 一并挂上等于每图标翻页时三次
// 跨进程往返；手势/🔒挂在 view 上不随窗口增减，setIcon 同步足够，
// 注入时已在桌面的图标由 ctor 全量刷新补齐。
// 注意：不要 hook layoutSubviews。桌面滑动时每图标每帧调用，
// 跨进程 hook 往返本身就足以造成整页滑动卡顿。
- (void)setIcon:(SBIcon *)icon {
    %orig;
    ADSyncIconView(self, icon);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    // 本地缓存比对，不读 adSwipeGestureRecognizer 属性（远程调用）。
    // 翻页时手势状态变化频繁问这里，每问一次跨进程往返就卡一帧。
    return gesture && ADSwipeByView[@((uintptr_t)self)] == gesture;
}

%new
- (void)appDataDidSwipeUp:(UISwipeGestureRecognizer *)gesture {
    // 离散手势只回调一次，这里不再做逐帧判断。
    if (!MLGMAppDataSettings.swipeUpEnabled || !self.window || !ADIsAppIcon(self.icon)) return;
    if ([self respondsToSelector:@selector(isEditing)] && [(id)self isEditing]) return;
    [ADDataViewController presentControllerFromSBIconView:self];
}

%end

%end

%group APPDATA_NAME_HOOKS
%hook SBLeafIcon
- (NSString *)displayNameForLocation:(NSString *)location {
    if ([ADCustomization hasNames]) {
        NSString *name = [ADCustomization nameForIdentifier:ADIconBundleID(self)];
        if (name) return name;
    }
    return %orig;
}
%end
%hook SBHApplicationIcon
- (NSString *)applicationDisplayName {
    if ([ADCustomization hasNames]) {
        NSString *name = [ADCustomization nameForIdentifier:ADIconBundleID(self)];
        if (name) return name;
    }
    return %orig;
}
%end
%end

%group APPDATA_ICON_HOOKS
%hook SBIconImageView
- (BOOL)shouldDisplayImageLayer {
    if ([ADCustomization hasIcons] && [ADIconManager customImageForBundleID:ADIconBundleID(self.icon)]) return NO;
    return %orig;
}
- (BOOL)shouldForceBitmapImages {
    if ([ADCustomization hasIcons] && [ADCustomization hasIconForIdentifier:ADIconBundleID(self.icon)]) return YES;
    return %orig;
}
- (void)updateImageContentsWithImage:(UIImage *)image imageAppearance:(id)appearance animated:(BOOL)animated shouldClearDisplayedLayer:(BOOL)clearLayer {
    UIImage *custom = [ADCustomization hasIcons] ? [ADIconManager customImageForBundleID:ADIconBundleID(self.icon)] : nil;
    if (custom) rl_when_app_gone(self, @selector(updateImageContentsAnimated:), NO);
    %orig(custom ?: image, appearance, animated, custom ? YES : clearLayer);
}
- (void)applyImageLayerView:(id)layerView animated:(BOOL)animated shouldClearDisplayedImage:(BOOL)clearImage {
    UIImage *custom = layerView && [ADCustomization hasIcons] ? [ADIconManager customImageForBundleID:ADIconBundleID(self.icon)] : nil;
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
    return ADIconBundleID(icon);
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

// 后台卡片容器 -> 全部 bundle id。
// iOS 16+ SBAppLayout 的结构变了：itemsToLayoutAttributesMap 的 key 才是
// SBDisplayItem（带 bundleIdentifier），旧的 rolesToLayoutItemsMap 在新系统
// 取不到值。上一轮只查 roles 图，bid 恒为 nil，killContainer 拦截永远
// 不命中，真机上滑照样清掉（Immortalizer 原版也是 iOS16+ 改查新图）。
static NSArray *ADBundleIDsOfContainer(id container) {
    NSMutableArray *bids = [NSMutableArray array];
    @try {
        id layout = [container respondsToSelector:@selector(appLayout)] ? [container performSelector:@selector(appLayout)] : nil;
        NSMutableArray *items = [NSMutableArray array];
        // iOS 16+：key 是 SBDisplayItem，value 是布局属性（保险起见都扫）
        id map = [layout respondsToSelector:@selector(itemsToLayoutAttributesMap)] ? [layout performSelector:@selector(itemsToLayoutAttributesMap)] : nil;
        if ([map isKindOfClass:NSDictionary.class]) {
            [items addObjectsFromArray:[map allKeys]];
            [items addObjectsFromArray:[map allValues]];
        }
        // 旧系统：rolesToLayoutItemsMap 的 value 是 SBDisplayItem
        id roles = [layout respondsToSelector:@selector(rolesToLayoutItemsMap)] ? [layout performSelector:@selector(rolesToLayoutItemsMap)] : nil;
        if ([roles isKindOfClass:NSDictionary.class]) [items addObjectsFromArray:[roles allValues]];
        // 兜底：allItems / 容器自身
        id all = [layout respondsToSelector:@selector(allItems)] ? [layout performSelector:@selector(allItems)] : nil;
        if ([all isKindOfClass:NSArray.class]) [items addObjectsFromArray:all];
        [items addObject:container ?: NSNull.null];
        for (id item in items) {
            if (![item respondsToSelector:@selector(bundleIdentifier)]) continue;
            id bid = [item bundleIdentifier];
            if ([bid isKindOfClass:NSString.class] && [bid length] && ![bids containsObject:bid])
                [bids addObject:bid];
        }
    } @catch (id e) {}
    return bids;
}
static NSString *ADBundleIDOfContainer(id container) {
    return ADBundleIDsOfContainer(container).firstObject;
}
static BOOL ADIsImmortalBid(NSString *bid) {
    return bid.length && [ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES] &&
        (ADInSet(bid, ADImmortalLockedApps) || ADInSet(bid, ADImmortalForegroundApps));
}
static BOOL ADContainerIsImmortal(id container) {
    for (NSString *bid in ADBundleIDsOfContainer(container))
        if (ADIsImmortalBid(bid)) return YES;
    return NO;
}


// 功能 hook 按组条件安装：对应名单全空时整组不装，零 hook 零开销；
// 装上后功能再关掉，body 第一行本地标志早退，不做跨进程调用。
%group TAP_HOOKS

%hook SBIconView
- (void)_handleTap {
    if (![ADFeatureStore hasTapWork]) { %orig; return; }
    NSString *bid = ADBundleIDOfIcon(self.icon);
    __weak SBIconView *weakSelf = self;
    if (ADShouldBlockTap(bid, ^{ [weakSelf _handleTap]; })) return;
    %orig;
}
%end




%end

%group NOTIF_HOOKS

%hook SBNCAlertingController
- (BOOL)alertOnPresentationForNotificationRequest:(id)request presentingDestination:(id)destination {
    if (![ADFeatureStore hasNotifWork]) return %orig;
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

%end

%group SWITCHER_HOOKS

%hook SBFluidSwitcherViewController
- (void)didSelectContainer:(id)container modifierFlags:(long long)flags {
    if (![ADFeatureStore hasTapWork]) { %orig; return; }
    NSString *bid = ADBundleIDOfContainer(container);
    if (bid.length && ADShouldBlockTap(bid, nil)) return;
    %orig;
}
// 真后台：后台卡片上滑清不掉（锁定/前台名单），第二道拦截。
// killContainer:forReason: 是多任务上滑杀卡入口（iOS 17 头文件仍在）；
// 第一道是下面 SBFluidSwitcherItemContainer setKillable:（Immortalizer
// 原版同款），卡片直接不可杀、上滑弹回。两道都靠 ADBundleIDsOfContainer
// 取 bid，上一轮取不到 bid 才是真机无效的根因。
- (void)killContainer:(id)container forReason:(long long)reason {
    if ([ADFeatureStore hasImmortalApps] && ADContainerIsImmortal(container)) {
        ADToastIfEnabled(@"真后台锁定中，后台卡片清不掉");
        return;
    }
    %orig;
}
%end

%hook SBFluidSwitcherItemContainer
// 真后台第一道拦截：锁定/前台名单的卡片设为不可杀，上滑清不掉。
// 只在名单命中时改 NO，其余原样透传；关掉真后台后下一次 setKillable
// 恢复 YES，不残留。
- (void)setKillable:(BOOL)killable {
    // 没开真后台名单时直接透传：ADBundleIDsOfContainer 要跨进程遍历
    // appLayout 全部条目，每个后台卡片创建都跑一遍纯属浪费。
    if (killable && [ADFeatureStore hasImmortalApps] && ADContainerIsImmortal(self)) {
        %orig(NO);
        return;
    }
    %orig;
}
%end

%end

%group SPRINGBOARD_HOOKS

%hook SpringBoard
- (void)frontDisplayDidChange:(id)display {
    %orig;
    if ([ADFeatureStore hasEngineWork]) [ADFeatureEngine refresh];
}
- (BOOL)launchApplicationWithIdentifier:(NSString *)bid suspended:(BOOL)suspended {
    if (![ADFeatureStore hasLaunchWork]) return %orig;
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
    NSString *bid = ADCachedBundleID(self, @selector(bundleIdentifier));
    id custom = bid.length ? [ADFeatureStore dictForKey:ADCustomBadges][bid] : nil;
    if ([custom isKindOfClass:NSNumber.class]) {
        return [custom integerValue] > 0 ? custom : nil;
    }
    return %orig;
}
- (void)setBadgeValue:(id)value {
    NSString *bid = ADCachedBundleID(self, @selector(bundleIdentifier));
    if (bid.length && [value isKindOfClass:NSNumber.class])
        [ADFeatureStore setDictValue:value forKey:ADRealBadges bundleID:bid];
    %orig;
}
%end
%end

// 全部 hook 组条件安装：功能没开就不装。装上后关掉靠 body 本地标志早退
// （hook 无法卸载）。偏好变化时补装新开启的功能。
static void ADEnableConditionalHooks(void) {
    static BOOL sharedOn, tapOn, notifOn, switcherOn, springboardOn;
    static BOOL uninstallOn, hiddenOn, badgeOn, menuOn;
    if (!sharedOn && (MLGMAppDataSettings.swipeUpEnabled || [ADFeatureStore hasIndicatorWork])) {
        %init(SHARED_HOOKS); sharedOn = YES; ADSharedHooksOn = YES;
    }
    if (!tapOn && [ADFeatureStore hasTapWork]) { %init(TAP_HOOKS); tapOn = YES; }
    if (!notifOn && [ADFeatureStore hasNotifWork]) { %init(NOTIF_HOOKS); notifOn = YES; }
    if (!switcherOn && ([ADFeatureStore hasImmortalApps] || [ADFeatureStore hasTapWork])) {
        %init(SWITCHER_HOOKS); switcherOn = YES;
    }
    if (!springboardOn && ([ADFeatureStore hasLaunchWork] || [ADFeatureStore hasEngineWork])) {
        %init(SPRINGBOARD_HOOKS); springboardOn = YES;
    }
    if (!uninstallOn && ([ADFeatureStore setForKey:ADBlockedUninstallApps].count ||
        [ADFeatureStore boolForKey:ADOffloadModeEnabled defaultValue:NO])) {
        %init(UNINSTALL_HOOKS); uninstallOn = YES;
    }
    if (!hiddenOn && [ADFeatureStore hasHiddenApps]) { %init(HIDDEN_HOOKS); hiddenOn = YES; }
    if (!badgeOn && [ADFeatureStore hasCustomBadges]) { %init(BADGE_HOOKS); badgeOn = YES; }
    if (!menuOn && MLGMAppDataSettings.forceTouchMenuEnabled) {
        Class menuProvider = NSClassFromString(@"SBHIconViewApplicationShortcutsContextMenuProvider");
        if ([menuProvider instancesRespondToSelector:@selector(effectiveApplicationShortcutItemsForIconView:)]
            && [menuProvider respondsToSelector:@selector(activateShortcut:withBundleIdentifier:forIconView:)]) {
            %init(CONTEXT_MENU_PROVIDER_HOOKS); menuOn = YES;
        } else {
            Class iconView = NSClassFromString(@"SBIconView");
            if ([iconView instancesRespondToSelector:@selector(effectiveApplicationShortcutItems)]
                && [iconView respondsToSelector:@selector(activateShortcut:withBundleIdentifier:forIconView:)]) {
                %init(ICON_VIEW_CONTEXT_MENU_HOOKS); menuOn = YES;
            }
        }
    }
}

%ctor {
    [ADCustomization reload];
    if ([ADCustomization hasNames]) ADEnableNameCustomization();
    if ([ADCustomization hasIcons]) ADEnableIconCustomization();
    [ADFeatureStore reload];
    __block NSString *iconSig = nil;
    [MLGMAppDataSettings observePreferencesWithAppearanceUpdate:^{
        [ADDataViewController refreshAppearance];
    } swipeUpdate:^{
        // 任意 AppData 偏好变化都走这里：补装条件 hook + 引擎启停；
        // 只有手势/指示器相关配置变了才惊动图标（代数 +1 + 扫视图树），
        // 改个无关开关不该让桌面全部图标重新同步一遍。
        ADEnableConditionalHooks();
        [ADFeatureEngine updateWorkState];
        NSString *sig = ADIconWorkSignature();
        if (![sig isEqualToString:iconSig]) {
            iconSig = sig;
            ADPrefGeneration++;
            ADRefreshVisibleSwipes();
        }
    }];
    ADEnableConditionalHooks();
    [ADFeatureEngine updateWorkState];
    iconSig = ADIconWorkSignature();
    dispatch_async(dispatch_get_main_queue(), ^{
        ADRefreshVisibleSwipes(); // 同步上滑手势 + 真后台🔒指示
        [ADIconManager refreshCustomizations];
    });
}
