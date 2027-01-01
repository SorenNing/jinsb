//  ADFeatureEngine.m
//  AppData
//
//  运行环境：代码在 jinsb app 内，操作的是 SpringBoard 代理对象
//  （NSClassFromString 等已被 RLTweak.h 重定向到 SpringBoard）。
//  私有类一律运行时查找，缺失/异常一律静默跳过，绝不拖垮宿主。
//

#import "ADFeatureEngine.h"
#import "ADFeatureStore.h"
#import "Headers.h"
#import "Classes/Model/ADAppData.h"
#import <UIKit/UIKit.h>

// 私有接口声明（写法与 jinsb/Bridge.m 的 keep-alive 保持一致）。
@interface NSObject (ADFeaturePrivate)
+ (id)sharedInstance;
+ (id)targetWithPid:(int)pid;
+ (id)grantWithResistance:(unsigned char)resistance;
+ (id)grantWithBand:(NSUInteger)band;
+ (id)attributeWithDomain:(NSString *)domain name:(NSString *)name;
- (id)initWithExplanation:(NSString *)explanation target:(id)target attributes:(id)attributes;
- (BOOL)acquireWithError:(void *)error;
- (id)initWithPID:(int)pid flags:(unsigned)flags reason:(unsigned)reason name:(NSString *)name withHandler:(id)handler;
- (BOOL)acquire;
- (void)invalidate;
+ (id)sharedAVSystemController;
- (BOOL)getVolume:(float *)volume forCategory:(NSString *)category;
- (BOOL)setVolumeTo:(float)volume forCategory:(NSString *)category;
@end

@interface UIApplication (ADFeaturePrivate)
- (id)_accessibilityFrontMostApplication;
@end

static dispatch_source_t ADTimer;
static NSMutableDictionary<NSNumber *, NSDictionary *> *ADAssertions; // pid -> {bundleID, assertions:[...]}
static NSMutableDictionary<NSNumber *, NSDate *> *ADAssertionFailures; // pid -> 上次失败时间（节流重试）
static NSSet<NSString *> *ADPrevAutoClearRunning;
static NSInteger ADIdleTimerApplied = -1; // -1 未知 / 0 已恢复 / 1 已禁用息屏
static NSString *ADBrightnessBundleID;
static double ADSavedBrightness = -1;
static double ADAppliedBrightness = -1;
static NSString *ADMutedBundleID;
static float ADSavedVolume = -1;
static UIView *ADToastView;

@implementation ADFeatureEngine

#pragma mark - 公开 API

+ (void)updateWorkState {
    BOOL work = [ADFeatureStore hasEngineWork];
    @synchronized (self) {
        if (!work) {
            if (ADTimer) { dispatch_source_cancel(ADTimer); ADTimer = nil; }
        } else if (!ADTimer) {
            // dispatch_get_main_queue 在 tweak 环境已被重定向为 tweak 队列，
            // 与 hook/面板同一队列，避免与 SpringBoard 代理对象并发访问。
            ADTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
            if (!ADTimer) return;
            dispatch_source_set_timer(ADTimer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                                      4 * NSEC_PER_SEC, NSEC_PER_SEC);
            dispatch_source_set_event_handler(ADTimer, ^{
                [ADFeatureEngine tick];
            });
            dispatch_resume(ADTimer);
        }
    }
    // 有活立即跑一轮；没活也跑一轮，把残留断言/息屏/亮度/音量恢复掉，
    // 之后定时器已停，零唤醒。
    dispatch_async(dispatch_get_main_queue(), ^{
        [ADFeatureEngine tick];
    });
}

+ (void)refresh {
    // 前台切换高频触发：不要全量重读偏好（27 个 rl_pref 跨桥），
    // 配置变化走 rl_pref_changed 回调 reload，这里只跑一轮 tick。
    if (![ADFeatureStore hasEngineWork]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [ADFeatureEngine tick];
    });
}

+ (BOOL)isImmortalLocked:(NSString *)bundleID {
    if (!bundleID.length) return NO;
    if (![ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES]) return NO;
    return [ADFeatureStore contains:bundleID inKey:ADImmortalLockedApps];
}

+ (void)showToast:(NSString *)text {
    if (!text.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [ADFeatureEngine showToastOnWindow:text];
        } @catch (id e) {
        }
    });
}

#pragma mark - 轮询主流程

+ (void)tick {
    if (![ADFeatureStore hasEngineWork] && !ADAssertions.count &&
        ADIdleTimerApplied != 1 && !ADBrightnessBundleID && !ADMutedBundleID) return;
    @synchronized (self) {
        // 每项只在对应名单非空时跑：查前台应用/逐个应用查 pid 都是
        // 跨进程调用，只开真后台时不该顺带把防息屏/亮度/清缓存全查一遍。
        if ([ADFeatureStore hasImmortalApps] || ADAssertions.count)
            @try { [self maintainImmortalAssertions]; } @catch (id e) {}
        if ([ADFeatureStore hasFrontWork] || ADIdleTimerApplied == 1 ||
            ADBrightnessBundleID || ADMutedBundleID) {
            NSString *front = nil;
            @try { front = [self frontmostBundleID]; } @catch (id e) {}
            if (front.length) {
                @try { [self applyKeepAwakeForFrontmost:front]; } @catch (id e) {}
                @try { [self applyBrightnessForFrontmost:front]; } @catch (id e) {}
                @try { [self applyMuteForFrontmost:front]; } @catch (id e) {}
            }
        }
        if ([ADFeatureStore hasAutoClearWork])
            @try { [self checkAutoClearCache]; } @catch (id e) {}
    }
}

#pragma mark - SpringBoard 应用查询

+ (SBApplication *)sbApplicationForBundleID:(NSString *)bundleID {
    @try {
        static id controller;
        if (!controller) {
            Class cls = NSClassFromString(@"SBApplicationController");
            if (!cls || ![cls respondsToSelector:@selector(sharedInstance)]) return nil;
            controller = [cls sharedInstance];
            if (![controller respondsToSelector:@selector(applicationWithBundleIdentifier:)]) {
                controller = nil;
                return nil;
            }
        }
        return [controller applicationWithBundleIdentifier:bundleID];
    } @catch (id e) {
        return nil;
    }
}

// 正在运行返回 pid，否则返回 0。
+ (int)runningPidForBundleID:(NSString *)bundleID {
    SBApplication *app = [self sbApplicationForBundleID:bundleID];
    if (!app || ![app respondsToSelector:@selector(processState)]) return 0;
    @try {
        SBApplicationProcessState *state = [app processState];
        if (!state) return 0;
        if ([state respondsToSelector:@selector(isRunning)] && ![state isRunning]) return 0;
        int pid = [state respondsToSelector:@selector(pid)] ? [state pid] : 0;
        return pid > 0 ? pid : 0;
    } @catch (id e) {
        return 0;
    }
}

+ (NSString *)frontmostBundleID {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app || ![app respondsToSelector:@selector(_accessibilityFrontMostApplication)]) return nil;
    id front = [app _accessibilityFrontMostApplication];
    if (!front || ![front respondsToSelector:@selector(bundleIdentifier)]) return nil;
    id bundleID = [front bundleIdentifier];
    return [bundleID isKindOfClass:NSString.class] && [bundleID length] ? bundleID : nil;
}

#pragma mark - 真后台断言

+ (void)releaseAssertionEntry:(NSDictionary *)entry {
    for (id assertion in entry[@"assertions"] ?: @[]) {
        @try {
            if ([assertion respondsToSelector:@selector(invalidate)]) [assertion invalidate];
        } @catch (id e) {
        }
    }
}

// 为 pid 创建保活断言，成功返回持有断言对象的数组，失败返回 nil。
+ (NSArray *)createAssertionsForPid:(int)pid {
    @try {
        Class assertionCls = NSClassFromString(@"RBSAssertion");
        Class targetCls = NSClassFromString(@"RBSTarget");
        if (assertionCls && targetCls &&
            [targetCls respondsToSelector:@selector(targetWithPid:)]) {
            id target = [targetCls targetWithPid:pid];
            NSMutableArray *attributes = [NSMutableArray array];
            Class resistCls = NSClassFromString(@"RBSResistTerminationGrant");
            if (resistCls && [resistCls respondsToSelector:@selector(grantWithResistance:)]) {
                id grant = [resistCls grantWithResistance:40];
                if (grant) [attributes addObject:grant];
            }
            Class jetsamCls = NSClassFromString(@"RBSJetsamPriorityGrant");
            if (jetsamCls && [jetsamCls respondsToSelector:@selector(grantWithBand:)]) {
                id grant = [jetsamCls grantWithBand:90];
                if (grant) [attributes addObject:grant];
            }
            Class domainCls = NSClassFromString(@"RBSDomainAttribute");
            if (domainCls && [domainCls respondsToSelector:@selector(attributeWithDomain:name:)]) {
                id attr = [domainCls attributeWithDomain:@"com.apple.common"
                                                     name:@"FinishTaskUninterruptable"];
                if (attr) [attributes addObject:attr];
            }
            if (target && attributes.count) {
                id assertion = [[assertionCls alloc] initWithExplanation:@"AppData Immortal"
                                                                  target:target
                                                              attributes:attributes];
                if (assertion && [assertion acquireWithError:NULL]) return @[assertion];
            }
        }
    } @catch (id e) {
    }
    // RunningBoard 不可用/被拒时回退 BackBoardServices 进程断言。
    @try {
        Class bksCls = NSClassFromString(@"BKSProcessAssertion");
        if (bksCls) {
            id assertion = [[bksCls alloc] initWithPID:pid
                                                 flags:0xF
                                                reason:7
                                                  name:@"AppData Immortal"
                                           withHandler:nil];
            if (assertion && [assertion acquire]) return @[assertion];
        }
    } @catch (id e) {
    }
    return nil;
}

+ (void)maintainImmortalAssertions {
    if (!ADAssertions) ADAssertions = [NSMutableDictionary dictionary];
    if (!ADAssertionFailures) ADAssertionFailures = [NSMutableDictionary dictionary];

    NSMutableDictionary<NSNumber *, NSString *> *desired = [NSMutableDictionary dictionary];
    if ([ADFeatureStore boolForKey:ADImmortalEnabled defaultValue:YES]) {
        NSMutableSet<NSString *> *wanted = [NSMutableSet set];
        [wanted unionSet:[ADFeatureStore setForKey:ADImmortalLockedApps]];
        [wanted unionSet:[ADFeatureStore setForKey:ADImmortalForegroundApps]];
        for (NSString *bundleID in wanted) {
            int pid = [self runningPidForBundleID:bundleID];
            if (pid > 0) desired[@(pid)] = bundleID;
        }
    }

    // 释放已退出 / 已移出名单 / pid 被复用的断言。
    for (NSNumber *pid in ADAssertions.allKeys) {
        NSDictionary *entry = ADAssertions[pid];
        if (![desired[pid] isEqualToString:entry[@"bundleID"]]) {
            [self releaseAssertionEntry:entry];
            [ADAssertions removeObjectForKey:pid];
        }
    }
    // 清掉不再需要的失败记录。
    for (NSNumber *pid in ADAssertionFailures.allKeys) {
        if (!desired[pid]) [ADAssertionFailures removeObjectForKey:pid];
    }

    for (NSNumber *pid in desired) {
        if (ADAssertions[pid]) continue;
        NSDate *lastFailure = ADAssertionFailures[pid];
        if (lastFailure && [lastFailure timeIntervalSinceNow] > -30) continue; // 失败后 30 秒再重试
        NSArray *assertions = [self createAssertionsForPid:pid.intValue];
        if (assertions.count) {
            ADAssertions[pid] = @{@"bundleID": desired[pid], @"assertions": assertions};
            [ADAssertionFailures removeObjectForKey:pid];
        } else {
            ADAssertionFailures[pid] = [NSDate date];
        }
    }
}

#pragma mark - 防息屏

+ (void)applyKeepAwakeForFrontmost:(NSString *)front {
    BOOL desired = [ADFeatureStore contains:front inKey:ADKeepAwakeApps];
    if (ADIdleTimerApplied == (desired ? 1 : 0)) return;
    [UIApplication sharedApplication].idleTimerDisabled = desired;
    ADIdleTimerApplied = desired ? 1 : 0;
}

#pragma mark - 应用亮度

+ (void)restoreBrightnessIfNeeded {
    if (!ADBrightnessBundleID) return;
    if (ADSavedBrightness >= 0) {
        [UIScreen mainScreen].brightness = ADSavedBrightness;
    }
    ADBrightnessBundleID = nil;
    ADSavedBrightness = -1;
    ADAppliedBrightness = -1;
}

+ (void)applyBrightnessForFrontmost:(NSString *)front {
    id raw = [ADFeatureStore dictForKey:ADAppBrightness][front];
    if (![raw isKindOfClass:NSNumber.class]) {
        [self restoreBrightnessIfNeeded];
        return;
    }
    double value = MIN(1.0, MAX(0.0, [raw doubleValue]));
    if (![ADBrightnessBundleID isEqualToString:front]) {
        [self restoreBrightnessIfNeeded];
        ADSavedBrightness = [UIScreen mainScreen].brightness;
        ADBrightnessBundleID = [front copy];
        ADAppliedBrightness = -1;
    }
    if (ADAppliedBrightness != value) {
        [UIScreen mainScreen].brightness = value;
        ADAppliedBrightness = value;
    }
}

#pragma mark - 启动静音

+ (id)avSystemController {
    @try {
        Class cls = NSClassFromString(@"AVSystemController");
        if (!cls || ![cls respondsToSelector:@selector(sharedAVSystemController)]) return nil;
        id controller = [cls sharedAVSystemController];
        if (![controller respondsToSelector:@selector(getVolume:forCategory:)] ||
            ![controller respondsToSelector:@selector(setVolumeTo:forCategory:)]) return nil;
        return controller;
    } @catch (id e) {
        return nil;
    }
}

+ (void)restoreVolumeIfNeeded {
    if (!ADMutedBundleID) return;
    if (ADSavedVolume >= 0) {
        id controller = [self avSystemController];
        @try {
            [controller setVolumeTo:ADSavedVolume forCategory:@"Audio/Video"];
        } @catch (id e) {
        }
    }
    ADMutedBundleID = nil;
    ADSavedVolume = -1;
}

+ (void)applyMuteForFrontmost:(NSString *)front {
    if (![ADFeatureStore contains:front inKey:ADMutedLaunchApps]) {
        [self restoreVolumeIfNeeded];
        return;
    }
    if ([ADMutedBundleID isEqualToString:front]) return; // 已静音，不重复保存/设置
    [self restoreVolumeIfNeeded];
    id controller = [self avSystemController];
    if (!controller) return;
    float volume = -1;
    BOOL ok = NO;
    @try {
        ok = [controller getVolume:&volume forCategory:@"Audio/Video"];
    } @catch (id e) {
    }
    if (!ok || volume < 0) return; // 拿不到原音量就不静音，避免恢复不了
    @try {
        if ([controller setVolumeTo:0 forCategory:@"Audio/Video"]) {
            ADSavedVolume = volume;
            ADMutedBundleID = [front copy];
        }
    } @catch (id e) {
    }
}

#pragma mark - 自动清缓存

+ (void)checkAutoClearCache {
    NSSet<NSString *> *listed = [ADFeatureStore setForKey:ADAutoClearCacheApps];
    NSMutableSet<NSString *> *running = [NSMutableSet set];
    for (NSString *bundleID in listed) {
        if ([self runningPidForBundleID:bundleID] > 0) [running addObject:bundleID];
    }
    if (ADPrevAutoClearRunning) {
        NSMutableSet<NSString *> *exited = [ADPrevAutoClearRunning mutableCopy];
        [exited intersectSet:listed]; // 已移出名单的不清
        [exited minusSet:running];
        for (NSString *bundleID in exited) {
            @try {
                ADAppData *data = [ADAppData appDataForBundleIdentifier:bundleID iconImage:nil];
                [data clearAppCachesWithCompletion:^(NSError *error) {
                    (void)data; // 保持存活到清理完成
                }];
            } @catch (id e) {
            }
        }
    }
    ADPrevAutoClearRunning = [running copy];
}

#pragma mark - Toast

+ (UIWindow *)toastWindow {
    UIApplication *app = [UIApplication sharedApplication];
    UIWindow *window = nil;
    @try {
        window = app.keyWindow;
    } @catch (id e) {
    }
    if (!window) {
        @try {
            for (UIWindow *candidate in app.windows) {
                if (!candidate.hidden && candidate.alpha > 0) { window = candidate; break; }
            }
        } @catch (id e) {
        }
    }
    return window;
}

+ (void)showToastOnWindow:(NSString *)text {
    UIWindow *window = [self toastWindow];
    if (!window) return;

    [ADToastView removeFromSuperview];
    ADToastView = nil;

    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    label.textColor = [UIColor whiteColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;

    CGFloat maxWidth = MAX(80, window.bounds.size.width - 64);
    CGSize textSize = [label sizeThatFits:CGSizeMake(maxWidth, 64)];
    CGFloat width = MIN(maxWidth + 32, textSize.width + 32);
    CGFloat height = textSize.height + 20;

    UIVisualEffectView *capsule = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    capsule.frame = CGRectMake((window.bounds.size.width - width) / 2,
                               window.bounds.size.height - window.safeAreaInsets.bottom - height - 72,
                               width, height);
    capsule.layer.cornerRadius = height / 2;
    capsule.layer.masksToBounds = YES;
    capsule.layer.borderWidth = 0.5;
    capsule.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    capsule.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    capsule.userInteractionEnabled = NO;
    capsule.alpha = 0;
    capsule.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                               UIViewAutoresizingFlexibleRightMargin |
                               UIViewAutoresizingFlexibleTopMargin;

    label.frame = CGRectInset(capsule.bounds, 16, 10);
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [capsule.contentView addSubview:label];
    [window addSubview:capsule];
    ADToastView = capsule;

    [UIView animateWithDuration:0.2 animations:^{
        capsule.alpha = 1;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.3 animations:^{
            capsule.alpha = 0;
        } completion:^(BOOL finished) {
            [capsule removeFromSuperview];
            if (ADToastView == capsule) ADToastView = nil;
        }];
    });
}

@end
