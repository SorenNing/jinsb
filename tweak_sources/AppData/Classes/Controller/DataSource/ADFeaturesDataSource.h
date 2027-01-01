//
//  ADFeaturesDataSource.h
//  AppData
//
//  本应用功能开关列表的数据源，供设置页与面板内嵌共用。
//  行顺序遵守 ADFeatureStore 的 ADFeatureListItems（图标布局页可拖动调整）。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 功能标识（写入 ADFeatureListItems 排序数组的稳定字符串，不要改名）
extern NSString *const ADFeatureImmortalLocked;
extern NSString *const ADFeatureImmortalForeground;
extern NSString *const ADFeatureImmortalNotif;
extern NSString *const ADFeatureKeepAwake;
extern NSString *const ADFeatureBlockedLaunch;
extern NSString *const ADFeatureBlockedUninstall;
extern NSString *const ADFeatureBlockedUpdate;
extern NSString *const ADFeatureHidden;
extern NSString *const ADFeatureRequireAuth;
extern NSString *const ADFeatureBlockedNotifications;
extern NSString *const ADFeatureMutedNotifications;
extern NSString *const ADFeatureMutedLaunch;
extern NSString *const ADFeatureAutoClearCache;
extern NSString *const ADFeatureCustomBadge;
extern NSString *const ADFeatureLaunchBrightness;
extern NSString *const ADFeatureRedirectRules;

// 重定向拦截选项标识（写入 ADRedirectRules[bundleID] 数组）
extern NSString *const ADRedirectBlockOpeningOthers;
extern NSString *const ADRedirectBlockBeingOpened;
extern NSString *const ADRedirectBlockAppStore;
extern NSString *const ADRedirectBlockSafari;

@interface ADFeaturesDataSource : UIResponder <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, copy, readonly) NSString *bundleID;
@property (nonatomic, copy, readonly, nullable) NSString *appName;
// 弹出输入框/子页面时用；为空时沿响应链从表格向上找。
@property (nonatomic, weak, nullable) UIViewController *presentingViewController;

- (instancetype)initWithBundleID:(NSString *)bundleID appName:(nullable NSString *)name;

// 默认功能顺序（13 个开关 + 角标/亮度/重定向）
+ (NSArray<NSString *> *)defaultFeatureOrder;
// 按 ADFeatureListItems 排序后的完整顺序（未知项丢弃、缺失项按默认顺序补尾）
+ (NSArray<NSString *> *)orderedFeatureIdentifiers;
+ (NSString *)titleForFeatureIdentifier:(NSString *)identifier;
+ (NSString *)subtitleForFeatureIdentifier:(NSString *)identifier;
// YES = UISwitch 行；NO = 点开编辑的行（角标/亮度/重定向）
+ (BOOL)isSwitchFeatureIdentifier:(NSString *)identifier;

// 重新读取排序（布局页改完顺序后调用），并刷新最近一次绑定的表格
- (void)reload;

@end

NS_ASSUME_NONNULL_END
