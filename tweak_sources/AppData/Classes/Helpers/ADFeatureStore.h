//  ADFeatureStore.h
//  AppData
//
//  AppData 2.1.1 功能配置的统一存储层。键名沿用 2.1.1 原名，
//  实际读写走 jinsb 的 rl_pref / prefs_store（tweak 名 "AppData"），
//  本类只负责类型校验、内存缓存与线程安全。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - 集合键（bundleID 集合，落盘为排序后的 NSString 数组）

extern NSString *const ADImmortalLockedApps;       // 真后台·锁定保活
extern NSString *const ADImmortalForegroundApps;   // 真后台·前台保活
extern NSString *const ADImmortalNotifApps;        // 真后台·通知保活
extern NSString *const ADKeepAwakeApps;            // 防息屏
extern NSString *const ADBlockedLaunchApps;        // 禁止启动
extern NSString *const ADBlockedUninstallApps;     // 禁止卸载
extern NSString *const ADBlockedUpdateApps;        // 禁止更新
extern NSString *const ADHiddenApps;               // 隐藏应用
extern NSString *const ADRequireAuthApps;          // 启动需验证
extern NSString *const ADBlockedNotifications;     // 屏蔽通知
extern NSString *const ADMutedNotifications;       // 静音通知
extern NSString *const ADMutedLaunchApps;          // 启动静音
extern NSString *const ADAutoClearCacheApps;       // 退出自动清缓存

#pragma mark - 字典键（bundleID -> 值）

extern NSString *const ADCustomBadges;             // 自定义角标
extern NSString *const ADRealBadges;               // 真实角标备份
extern NSString *const ADAppBrightness;            // 应用亮度 0~1
extern NSString *const ADOriginalAppNames;         // 原始应用名备份
extern NSString *const ADRedirectRules;            // 跳转规则
extern NSString *const CustomBlockedApplications;  // 自定义屏蔽应用

#pragma mark - 布尔键

extern NSString *const ADImmortalEnabled;
extern NSString *const ADImmortalIndicatorEnabled;
extern NSString *const ADImmortalLockIndicatorEnabled;
extern NSString *const ADImmortalToastEnabled;
extern NSString *const ADOffloadModeEnabled;
extern NSString *const RunningIndicatorEnabled;

#pragma mark - 字符串键

extern NSString *const ADCurrentTheme;
extern NSString *const ADLanguage;
extern NSString *const RunningIndicatorColor;

#pragma mark - 数组键（NSString 数组）

extern NSString *const ADActionBarItems;
extern NSString *const ADFeatureListItems;

@interface ADFeatureStore : NSObject

/// 从 prefs 重新读全部已知键并刷新缓存。首次取数时会自动调用一次。
+ (void)reload;
/// 热路径早退标志（原子读、零锁）：指示器/引擎无活时 layout/轮询直接跳过。
+ (BOOL)hasIndicatorWork;
+ (BOOL)hasImmortalApps;
+ (BOOL)hasEngineWork;
+ (BOOL)hasHiddenApps;
+ (BOOL)hasCustomBadges;
/// 以下同为原子早退标志：对应功能全关时 hook 本体直接 %orig，
/// 不做任何跨进程调用；且 hook 组只在标志为真时才安装。
+ (BOOL)hasTapWork;        // 禁止打开 / 打开需验证 / 禁止被打开
+ (BOOL)hasNotifWork;      // 屏蔽 / 静音通知
+ (BOOL)hasLaunchWork;     // 禁止打开 / 重定向拦截
+ (BOOL)hasFrontWork;      // 防息屏 / 启动静音 / 应用亮度（需查前台应用）
+ (BOOL)hasAutoClearWork;  // 退出自动清缓存

#pragma mark 集合

/// 返回不可变副本（无配置时为空集合，不返回 nil）。
+ (NSSet<NSString *> *)setForKey:(NSString *)key;
+ (BOOL)contains:(NSString *)bundleID inKey:(NSString *)key;
+ (void)set:(NSString *)bundleID inKey:(NSString *)key enabled:(BOOL)enabled;

#pragma mark 布尔 / 字符串 / 数组

+ (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)def;
+ (void)setBool:(BOOL)value forKey:(NSString *)key;
/// 无配置时返回 nil。
+ (nullable NSString *)stringForKey:(NSString *)key;
/// value 为 nil 时删除该键。
+ (void)setString:(nullable NSString *)value forKey:(NSString *)key;
/// 返回不可变副本（无配置时为空数组，不返回 nil）。
+ (NSArray<NSString *> *)arrayForKey:(NSString *)key;
/// array 为 nil 时删除该键；空数组会如实落盘（与“未配置”区分）。
+ (void)setArray:(nullable NSArray<NSString *> *)array forKey:(NSString *)key;

#pragma mark 字典

/// 返回不可变浅拷贝（无配置时为空字典，不返回 nil）。
+ (NSDictionary *)dictForKey:(NSString *)key;
/// value 为 nil 时删除该 bundleID 的条目；value 必须是 plist 类型，否则忽略本次写入。
+ (void)setDictValue:(nullable id)value forKey:(NSString *)key bundleID:(NSString *)bundleID;

#pragma mark 汇总

/// 汇总所有集合键与字典键里出现过的 bundleID（去重、排序）。
+ (NSArray<NSString *> *)allConfiguredBundleIDs;

@end

NS_ASSUME_NONNULL_END
