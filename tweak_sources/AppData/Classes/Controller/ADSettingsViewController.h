//
//  ADSettingsViewController.h
//  AppData
//
//  功能设置页：本应用功能 / 全局开关 / 管理入口。
//  外观沿用现有液态玻璃面板（ADAppearance installPanelInView + 配色），不换样式。
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 玻璃面板风格的表格页基类：半透明深色底 + ADAppearance 玻璃容器 + 透明表格。
/// 子类只需实现 UITableViewDataSource/Delegate 并设置 self.title。
@interface ADGlassTableViewController : UIViewController <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, strong, readonly) UITableView *tableView;
/// 玻璃容器内容视图（表格已铺满；需要叠加搜索框等时加在这里）
@property (nonatomic, strong, readonly) UIView *panelContentView;
/// 关闭回调：内嵌在主面板时由主面板移除内嵌页、回到主面板内容
@property (nonatomic, copy, nullable) void (^onClose)(void);
/// 内嵌在主面板玻璃容器内呈现：不自建玻璃面板、不套内层卡片，
/// 列表直接放在外层玻璃上。须在 viewDidLoad 前设置。
@property (nonatomic) BOOL embeddedInPanel;

/// 取一个已套玻璃样式的 cell（透明底、ADAppearance 文字色）
- (UITableViewCell *)ad_cellForTableView:(UITableView *)tableView
                              identifier:(NSString *)identifier
                                   style:(UITableViewCellStyle)style;
/// 统一开关外观
- (UISwitch *)ad_switchWithOn:(BOOL)on target:(id)target action:(SEL)action tag:(NSInteger)tag;
/// 推入子页；没有导航栏时以页签形式呈现
- (void)ad_pushViewController:(UIViewController *)viewController;
/// 关闭整页（右上角关闭按钮）；被推入时则返回上一页
- (void)ad_close:(nullable id)sender;
- (void)ad_showMessage:(NSString *)message title:(NSString *)title;

@end

/// 功能设置主页。bundleID 为 nil 时只显示全局与管理入口。
@interface ADSettingsViewController : ADGlassTableViewController
- (instancetype)initWithBundleID:(nullable NSString *)bundleID appName:(nullable NSString *)name;
@end

/// 隐藏应用选择：已安装应用列表 + 搜索，勾选写入 ADHiddenApps。
@interface ADHiddenAppSelectorViewController : ADGlassTableViewController
@end

/// 已配置应用：列出 allConfiguredBundleIDs，左滑清除该应用全部配置，点行进其设置页。
@interface ADConfiguredAppsViewController : ADGlassTableViewController
@end

/// 主题管理：Documents/AppDataIcons/Themes 下的子文件夹为主题，点选应用、左滑删除、导入文件夹。
@interface ADThemeManagerViewController : ADGlassTableViewController
@end

/// 图标布局：拖动排序操作栏（ADActionBarItems）与功能列表（ADFeatureListItems）。
@interface ADIconLayoutSettingsViewController : ADGlassTableViewController
@end

NS_ASSUME_NONNULL_END
