//  ADFeatureStore.m
//  AppData
//

#import "ADFeatureStore.h"

extern id rl_pref(const char *, const char *);
extern void prefs_store(NSString *, NSString *, id);
extern void prefs_set(NSString *, NSString *, id);

NSString *const ADImmortalLockedApps = @"ADImmortalLockedApps";
NSString *const ADImmortalForegroundApps = @"ADImmortalForegroundApps";
NSString *const ADImmortalNotifApps = @"ADImmortalNotifApps";
NSString *const ADKeepAwakeApps = @"ADKeepAwakeApps";
NSString *const ADBlockedLaunchApps = @"ADBlockedLaunchApps";
NSString *const ADBlockedUninstallApps = @"ADBlockedUninstallApps";
NSString *const ADBlockedUpdateApps = @"ADBlockedUpdateApps";
NSString *const ADHiddenApps = @"ADHiddenApps";
NSString *const ADRequireAuthApps = @"ADRequireAuthApps";
NSString *const ADBlockedNotifications = @"ADBlockedNotifications";
NSString *const ADMutedNotifications = @"ADMutedNotifications";
NSString *const ADMutedLaunchApps = @"ADMutedLaunchApps";
NSString *const ADAutoClearCacheApps = @"ADAutoClearCacheApps";

NSString *const ADCustomBadges = @"ADCustomBadges";
NSString *const ADRealBadges = @"ADRealBadges";
NSString *const ADAppBrightness = @"ADAppBrightness";
NSString *const ADOriginalAppNames = @"ADOriginalAppNames";
NSString *const ADRedirectRules = @"ADRedirectRules";
NSString *const CustomBlockedApplications = @"CustomBlockedApplications";

NSString *const ADImmortalEnabled = @"ADImmortalEnabled";
NSString *const ADImmortalIndicatorEnabled = @"ADImmortalIndicatorEnabled";
NSString *const ADImmortalLockIndicatorEnabled = @"ADImmortalLockIndicatorEnabled";
NSString *const ADImmortalToastEnabled = @"ADImmortalToastEnabled";
NSString *const ADOffloadModeEnabled = @"ADOffloadModeEnabled";
NSString *const RunningIndicatorEnabled = @"RunningIndicatorEnabled";

NSString *const ADCurrentTheme = @"ADCurrentTheme";
NSString *const ADLanguage = @"ADLanguage";
NSString *const RunningIndicatorColor = @"RunningIndicatorColor";

NSString *const ADActionBarItems = @"ADActionBarItems";
NSString *const ADFeatureListItems = @"ADFeatureListItems";

static NSArray<NSString *> *ADSetKeys(void) {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[ADImmortalLockedApps, ADImmortalForegroundApps, ADImmortalNotifApps,
                 ADKeepAwakeApps, ADBlockedLaunchApps, ADBlockedUninstallApps,
                 ADBlockedUpdateApps, ADHiddenApps, ADRequireAuthApps,
                 ADBlockedNotifications, ADMutedNotifications, ADMutedLaunchApps,
                 ADAutoClearCacheApps];
    });
    return keys;
}

static NSArray<NSString *> *ADDictKeys(void) {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[ADCustomBadges, ADRealBadges, ADAppBrightness,
                 ADOriginalAppNames, ADRedirectRules, CustomBlockedApplications];
    });
    return keys;
}

static NSArray<NSString *> *ADBoolKeys(void) {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[ADImmortalEnabled, ADImmortalIndicatorEnabled,
                 ADImmortalLockIndicatorEnabled, ADImmortalToastEnabled,
                 ADOffloadModeEnabled, RunningIndicatorEnabled];
    });
    return keys;
}

static NSArray<NSString *> *ADStringKeys(void) {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[ADCurrentTheme, ADLanguage, RunningIndicatorColor];
    });
    return keys;
}

static NSArray<NSString *> *ADArrayKeys(void) {
    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[ADActionBarItems, ADFeatureListItems];
    });
    return keys;
}

// 缓存：全部只在 @synchronized(self) 内读写，ADLoadedFlag 供快速判断。
static NSMutableDictionary<NSString *, NSSet<NSString *> *> *ADSets;
static NSMutableDictionary<NSString *, NSDictionary *> *ADDicts;
static NSMutableDictionary<NSString *, NSNumber *> *ADBools;
static NSMutableDictionary<NSString *, NSString *> *ADStrings;
static NSMutableDictionary<NSString *, NSArray<NSString *> *> *ADArrays;
static _Atomic BOOL ADLoadedFlag;
static _Atomic BOOL ADIndicatorWorkFlag;
static _Atomic BOOL ADImmortalAppsFlag;
static _Atomic BOOL ADEngineWorkFlag;
static _Atomic BOOL ADHiddenAppsFlag;
static _Atomic BOOL ADCustomBadgesFlag;
static _Atomic BOOL ADTapWorkFlag;
static _Atomic BOOL ADNotifWorkFlag;
static _Atomic BOOL ADLaunchWorkFlag;
static _Atomic BOOL ADFrontWorkFlag;
static _Atomic BOOL ADAutoClearWorkFlag;

// 调用前必须已持有锁。没开启的功能不让热路径/轮询干活。
static void ADUpdateWorkFlagsLocked(void) {
    BOOL immortalOn = ADBools[ADImmortalEnabled] ? ADBools[ADImmortalEnabled].boolValue : YES;
    BOOL indicatorOn = ADBools[ADImmortalIndicatorEnabled] ? ADBools[ADImmortalIndicatorEnabled].boolValue : YES;
    BOOL runningOn = ADBools[RunningIndicatorEnabled] ? ADBools[RunningIndicatorEnabled].boolValue : NO;
    BOOL immortalApps = ADSets[ADImmortalLockedApps].count || ADSets[ADImmortalForegroundApps].count;
    ADIndicatorWorkFlag = runningOn || (immortalOn && indicatorOn && immortalApps);
    ADImmortalAppsFlag = immortalOn && immortalApps;
    ADEngineWorkFlag = (immortalOn && immortalApps) ||
        ADSets[ADKeepAwakeApps].count || ADSets[ADMutedLaunchApps].count ||
        ADSets[ADAutoClearCacheApps].count || ADDicts[ADAppBrightness].count;
    ADHiddenAppsFlag = ADSets[ADHiddenApps].count > 0;
    ADCustomBadgesFlag = ADDicts[ADCustomBadges].count > 0;
    BOOL blockBeingOpened = NO;
    for (id rules in ADDicts[ADRedirectRules].allValues)
        if ([rules isKindOfClass:NSArray.class] && [rules containsObject:@"blockBeingOpened"])
            blockBeingOpened = YES;
    ADTapWorkFlag = ADSets[ADBlockedLaunchApps].count || ADSets[ADRequireAuthApps].count || blockBeingOpened;
    ADNotifWorkFlag = ADSets[ADBlockedNotifications].count || ADSets[ADMutedNotifications].count;
    ADLaunchWorkFlag = ADSets[ADBlockedLaunchApps].count ||
        ADDicts[ADRedirectRules].count || ADDicts[CustomBlockedApplications].count;
    ADFrontWorkFlag = ADSets[ADKeepAwakeApps].count || ADSets[ADMutedLaunchApps].count ||
        ADDicts[ADAppBrightness].count;
    ADAutoClearWorkFlag = ADSets[ADAutoClearCacheApps].count > 0;
}

static NSSet<NSString *> *ADValidatedSet(id raw) {
    NSMutableSet<NSString *> *valid = [NSMutableSet set];
    if ([raw isKindOfClass:NSArray.class] || [raw isKindOfClass:NSSet.class]) {
        for (id item in raw) {
            if ([item isKindOfClass:NSString.class] && [item length]) [valid addObject:item];
        }
    }
    return [valid copy];
}

static NSArray<NSString *> *ADValidatedStringArray(id raw) {
    NSMutableArray<NSString *> *valid = [NSMutableArray array];
    if ([raw isKindOfClass:NSArray.class]) {
        for (id item in raw) {
            if ([item isKindOfClass:NSString.class] && [item length]) [valid addObject:item];
        }
    }
    return [valid copy];
}

static NSDictionary *ADValidatedDict(id raw) {
    NSMutableDictionary *valid = [NSMutableDictionary dictionary];
    if ([raw isKindOfClass:NSDictionary.class]) {
        for (id key in raw) {
            if ([key isKindOfClass:NSString.class] && [key length] && raw[key]) valid[key] = raw[key];
        }
    }
    return [valid copy];
}

static BOOL ADIsPlistValue(id value) {
    if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class] ||
        [value isKindOfClass:NSData.class] || [value isKindOfClass:NSDate.class]) return YES;
    if ([value isKindOfClass:NSArray.class]) {
        for (id item in value) if (!ADIsPlistValue(item)) return NO;
        return YES;
    }
    if ([value isKindOfClass:NSDictionary.class]) {
        for (id key in value) {
            if (![key isKindOfClass:NSString.class] || !ADIsPlistValue(value[key])) return NO;
        }
        return YES;
    }
    return NO;
}

@implementation ADFeatureStore

// 调用前必须已持有 @synchronized(self)。
+ (void)reloadLocked {
    NSMutableDictionary *sets = [NSMutableDictionary dictionary];
    for (NSString *key in ADSetKeys()) {
        sets[key] = ADValidatedSet(rl_pref("AppData", key.UTF8String));
    }
    NSMutableDictionary *dicts = [NSMutableDictionary dictionary];
    for (NSString *key in ADDictKeys()) {
        dicts[key] = ADValidatedDict(rl_pref("AppData", key.UTF8String));
    }
    NSMutableDictionary *bools = [NSMutableDictionary dictionary];
    for (NSString *key in ADBoolKeys()) {
        id raw = rl_pref("AppData", key.UTF8String);
        if ([raw isKindOfClass:NSNumber.class]) bools[key] = raw;
    }
    NSMutableDictionary *strings = [NSMutableDictionary dictionary];
    for (NSString *key in ADStringKeys()) {
        id raw = rl_pref("AppData", key.UTF8String);
        if ([raw isKindOfClass:NSString.class]) strings[key] = raw;
    }
    NSMutableDictionary *arrays = [NSMutableDictionary dictionary];
    for (NSString *key in ADArrayKeys()) {
        id raw = rl_pref("AppData", key.UTF8String);
        if ([raw isKindOfClass:NSArray.class]) arrays[key] = ADValidatedStringArray(raw);
    }
    ADSets = sets;
    ADDicts = dicts;
    ADBools = bools;
    ADStrings = strings;
    ADArrays = arrays;
    ADLoadedFlag = YES;
    ADUpdateWorkFlagsLocked();
}

// 调用前必须已持有 @synchronized(self)。
+ (void)ensureLoadedLocked {
    if (!ADLoadedFlag) [self reloadLocked];
}

+ (void)reload {
    @synchronized (self) {
        [self reloadLocked];
    }
}

+ (BOOL)hasIndicatorWork {
    if (!ADLoadedFlag) [self reload];
    return ADIndicatorWorkFlag;
}

+ (BOOL)hasImmortalApps {
    if (!ADLoadedFlag) [self reload];
    return ADImmortalAppsFlag;
}

+ (BOOL)hasEngineWork {
    if (!ADLoadedFlag) [self reload];
    return ADEngineWorkFlag;
}

+ (BOOL)hasHiddenApps {
    if (!ADLoadedFlag) [self reload];
    return ADHiddenAppsFlag;
}

+ (BOOL)hasCustomBadges {
    if (!ADLoadedFlag) [self reload];
    return ADCustomBadgesFlag;
}

+ (BOOL)hasTapWork {
    if (!ADLoadedFlag) [self reload];
    return ADTapWorkFlag;
}

+ (BOOL)hasNotifWork {
    if (!ADLoadedFlag) [self reload];
    return ADNotifWorkFlag;
}

+ (BOOL)hasLaunchWork {
    if (!ADLoadedFlag) [self reload];
    return ADLaunchWorkFlag;
}

+ (BOOL)hasFrontWork {
    if (!ADLoadedFlag) [self reload];
    return ADFrontWorkFlag;
}

+ (BOOL)hasAutoClearWork {
    if (!ADLoadedFlag) [self reload];
    return ADAutoClearWorkFlag;
}

#pragma mark - 集合

+ (NSSet<NSString *> *)setForKey:(NSString *)key {
    if (!key.length) return [NSSet set];
    @synchronized (self) {
        [self ensureLoadedLocked];
        return ADSets[key] ?: [NSSet set];
    }
}

+ (BOOL)contains:(NSString *)bundleID inKey:(NSString *)key {
    if (!bundleID.length || !key.length) return NO;
    return [[self setForKey:key] containsObject:bundleID];
}

+ (void)set:(NSString *)bundleID inKey:(NSString *)key enabled:(BOOL)enabled {
    if (!bundleID.length || !key.length) return;
    @synchronized (self) {
        [self ensureLoadedLocked];
        NSMutableSet<NSString *> *set = [ADSets[key] mutableCopy] ?: [NSMutableSet set];
        if (enabled) [set addObject:bundleID];
        else [set removeObject:bundleID];
        ADSets[key] = [set copy];
        ADUpdateWorkFlagsLocked();
        // 必须 prefs_set 通知：面板里关真后台/移出名单走这里，prefs_store 只存
        // 不通知，rl_pref_changed 不触发，图标🔒同步不跑、关了还一直挂着。
        prefs_set(@"AppData", key,
                    set.count ? [set.allObjects sortedArrayUsingSelector:@selector(compare:)] : nil);
    }
}

#pragma mark - 布尔 / 字符串 / 数组

+ (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)def {
    if (!key.length) return def;
    @synchronized (self) {
        [self ensureLoadedLocked];
        NSNumber *value = ADBools[key];
        return value ? value.boolValue : def;
    }
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    if (!key.length) return;
    @synchronized (self) {
        [self ensureLoadedLocked];
        ADBools[key] = @(value);
        ADUpdateWorkFlagsLocked(); prefs_set(@"AppData", key, @(value)); // 通知图标同步，见上
    }
}

+ (NSString *)stringForKey:(NSString *)key {
    if (!key.length) return nil;
    @synchronized (self) {
        [self ensureLoadedLocked];
        return ADStrings[key];
    }
}

+ (void)setString:(NSString *)value forKey:(NSString *)key {
    if (!key.length) return;
    @synchronized (self) {
        [self ensureLoadedLocked];
        if (value) ADStrings[key] = [value copy];
        else [ADStrings removeObjectForKey:key];
        ADUpdateWorkFlagsLocked(); prefs_set(@"AppData", key, value);
    }
}

+ (NSArray<NSString *> *)arrayForKey:(NSString *)key {
    if (!key.length) return @[];
    @synchronized (self) {
        [self ensureLoadedLocked];
        return ADArrays[key] ?: @[];
    }
}

+ (void)setArray:(NSArray<NSString *> *)array forKey:(NSString *)key {
    if (!key.length) return;
    @synchronized (self) {
        [self ensureLoadedLocked];
        if (array) {
            NSArray<NSString *> *valid = ADValidatedStringArray(array);
            ADArrays[key] = valid;
            ADUpdateWorkFlagsLocked(); prefs_set(@"AppData", key, valid);
        } else {
            [ADArrays removeObjectForKey:key];
            ADUpdateWorkFlagsLocked(); prefs_set(@"AppData", key, nil);
        }
    }
}

#pragma mark - 字典

+ (NSDictionary *)dictForKey:(NSString *)key {
    if (!key.length) return @{};
    @synchronized (self) {
        [self ensureLoadedLocked];
        return ADDicts[key] ?: @{};
    }
}

+ (void)setDictValue:(id)value forKey:(NSString *)key bundleID:(NSString *)bundleID {
    if (!key.length || !bundleID.length) return;
    if (value && !ADIsPlistValue(value)) return;
    @synchronized (self) {
        [self ensureLoadedLocked];
        if ([ADDicts[key][bundleID] isEqual:value]) return; // 角标等热路径：没变不写盘
        NSMutableDictionary *dict = [ADDicts[key] mutableCopy] ?: [NSMutableDictionary dictionary];
        if (value) dict[bundleID] = value;
        else [dict removeObjectForKey:bundleID];
        ADDicts[key] = [dict copy];
        ADUpdateWorkFlagsLocked(); prefs_store(@"AppData", key, dict.count ? dict : nil); // 角标热路径只存不通知
    }
}

#pragma mark - 汇总

+ (NSArray<NSString *> *)allConfiguredBundleIDs {
    @synchronized (self) {
        [self ensureLoadedLocked];
        NSMutableSet<NSString *> *all = [NSMutableSet set];
        for (NSString *key in ADSetKeys()) [all unionSet:ADSets[key] ?: [NSSet set]];
        for (NSString *key in ADDictKeys()) [all addObjectsFromArray:(ADDicts[key] ?: @{}).allKeys];
        return [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
    }
}

@end
