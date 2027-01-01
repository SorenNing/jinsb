//
//  ADFeaturesDataSource.m
//  AppData
//

#import "ADFeaturesDataSource.h"
#import "Classes/Controller/ADSettingsViewController.h"
#import "Classes/Helpers/ADAppearance.h"
#import "Classes/Helpers/ADFeatureStore.h"
#import "Classes/Helpers/ADFeatureEngine.h"

NSString *const ADFeatureImmortalLocked = @"immortalLocked";
NSString *const ADFeatureImmortalForeground = @"immortalForeground";
NSString *const ADFeatureImmortalNotif = @"immortalNotif";
NSString *const ADFeatureKeepAwake = @"keepAwake";
NSString *const ADFeatureBlockedLaunch = @"blockedLaunch";
NSString *const ADFeatureBlockedUninstall = @"blockedUninstall";
NSString *const ADFeatureBlockedUpdate = @"blockedUpdate";
NSString *const ADFeatureHidden = @"hidden";
NSString *const ADFeatureRequireAuth = @"requireAuth";
NSString *const ADFeatureBlockedNotifications = @"blockedNotifications";
NSString *const ADFeatureMutedNotifications = @"mutedNotifications";
NSString *const ADFeatureMutedLaunch = @"mutedLaunch";
NSString *const ADFeatureAutoClearCache = @"autoClearCache";
NSString *const ADFeatureCustomBadge = @"customBadge";
NSString *const ADFeatureLaunchBrightness = @"launchBrightness";
NSString *const ADFeatureRedirectRules = @"redirectRules";

NSString *const ADRedirectBlockOpeningOthers = @"blockOpeningOthers";
NSString *const ADRedirectBlockBeingOpened = @"blockBeingOpened";
NSString *const ADRedirectBlockAppStore = @"blockAppStore";
NSString *const ADRedirectBlockSafari = @"blockSafari";

#pragma mark - 重定向拦截多选页（内部）

@interface ADRedirectOptionsViewController : ADGlassTableViewController
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSArray<NSString *> *options;
@property (nonatomic, strong) NSMutableSet<NSString *> *selected;
@property (nonatomic, copy) void (^onChange)(void);
- (instancetype)initWithBundleID:(NSString *)bundleID;
@end

@implementation ADRedirectOptionsViewController

- (instancetype)initWithBundleID:(NSString *)bundleID {
    if (self = [super init]) {
        _bundleID = [bundleID copy];
        _options = @[ADRedirectBlockOpeningOthers, ADRedirectBlockBeingOpened,
                     ADRedirectBlockAppStore, ADRedirectBlockSafari];
        NSArray *stored = [ADFeatureStore dictForKey:ADRedirectRules][bundleID];
        _selected = [NSMutableSet setWithArray:[stored isKindOfClass:NSArray.class] ? stored : @[]];
        self.title = @"重定向拦截";
    }
    return self;
}

+ (NSString *)titleForOption:(NSString *)option {
    if ([option isEqualToString:ADRedirectBlockOpeningOthers]) return @"禁止打开其他应用";
    if ([option isEqualToString:ADRedirectBlockBeingOpened]) return @"禁止被其他应用打开";
    if ([option isEqualToString:ADRedirectBlockAppStore]) return @"禁止打开 App Store";
    if ([option isEqualToString:ADRedirectBlockSafari]) return @"禁止打开 Safari";
    return option;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.options.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"拦截该应用通过链接或跳转打开其他应用的行为，可多选。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADRedirectOptionCell"
                                                style:UITableViewCellStyleDefault];
    NSString *option = self.options[indexPath.row];
    cell.textLabel.text = [self.class titleForOption:option];
    cell.accessoryType = [self.selected containsObject:option]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = ADAppearance.sharedInstance.primaryTextColor;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *option = self.options[indexPath.row];
    if ([self.selected containsObject:option]) [self.selected removeObject:option];
    else [self.selected addObject:option];
    // 按固定选项顺序落盘，避免集合顺序抖动
    NSMutableArray *ordered = [NSMutableArray array];
    for (NSString *item in self.options) {
        if ([self.selected containsObject:item]) [ordered addObject:item];
    }
    [ADFeatureStore setDictValue:ordered.count ? ordered.copy : nil
                          forKey:ADRedirectRules bundleID:self.bundleID];
    [ADFeatureEngine refresh];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
    if (self.onChange) self.onChange();
}

@end

#pragma mark - 功能定义

@interface ADFeaturesDataSource ()
@property (nonatomic, copy, readwrite) NSString *bundleID;
@property (nonatomic, copy, readwrite) NSString *appName;
@property (nonatomic, copy) NSArray<NSString *> *orderedIdentifiers;
@property (nonatomic, weak) UITableView *boundTableView;
@end

@implementation ADFeaturesDataSource

- (instancetype)initWithBundleID:(NSString *)bundleID appName:(NSString *)name {
    if (self = [super init]) {
        _bundleID = [bundleID copy];
        _appName = [name copy];
        _orderedIdentifiers = [self.class orderedFeatureIdentifiers];
    }
    return self;
}

+ (NSArray<NSDictionary *> *)definitions {
    static NSArray *definitions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // storeKey 为空表示点开编辑的行（角标/亮度/重定向）
        definitions = @[
            @{@"id": ADFeatureImmortalLocked, @"title": @"真后台锁定",
              @"subtitle": @"锁定后不被系统杀掉，常驻后台", @"storeKey": ADImmortalLockedApps},
            @{@"id": ADFeatureImmortalForeground, @"title": @"真后台前台",
              @"subtitle": @"切到后台仍按前台状态运行", @"storeKey": ADImmortalForegroundApps},
            @{@"id": ADFeatureImmortalNotif, @"title": @"真后台通知",
              @"subtitle": @"真后台期间保持通知接收", @"storeKey": ADImmortalNotifApps},
            @{@"id": ADFeatureKeepAwake, @"title": @"防息屏（KeepAwake）",
              @"subtitle": @"该应用在前台时屏幕不自动熄灭", @"storeKey": ADKeepAwakeApps},
            @{@"id": ADFeatureBlockedLaunch, @"title": @"禁止打开",
              @"subtitle": @"点图标也打不开该应用", @"storeKey": ADBlockedLaunchApps},
            @{@"id": ADFeatureBlockedUninstall, @"title": @"禁止卸载",
              @"subtitle": @"长按图标不出现卸载入口", @"storeKey": ADBlockedUninstallApps},
            @{@"id": ADFeatureBlockedUpdate, @"title": @"禁止更新",
              @"subtitle": @"不让该应用被 App Store 更新", @"storeKey": ADBlockedUpdateApps},
            @{@"id": ADFeatureHidden, @"title": @"隐藏应用",
              @"subtitle": @"从主屏幕隐藏该应用图标", @"storeKey": ADHiddenApps},
            @{@"id": ADFeatureRequireAuth, @"title": @"打开需验证",
              @"subtitle": @"打开前先过面容/指纹/密码验证", @"storeKey": ADRequireAuthApps},
            @{@"id": ADFeatureBlockedNotifications, @"title": @"屏蔽通知",
              @"subtitle": @"该应用的通知一律不显示", @"storeKey": ADBlockedNotifications},
            @{@"id": ADFeatureMutedNotifications, @"title": @"通知静音",
              @"subtitle": @"通知照常显示，但不响铃不震动", @"storeKey": ADMutedNotifications},
            @{@"id": ADFeatureMutedLaunch, @"title": @"打开静音",
              @"subtitle": @"打开该应用时自动静音", @"storeKey": ADMutedLaunchApps},
            @{@"id": ADFeatureAutoClearCache, @"title": @"自动清缓存",
              @"subtitle": @"退出该应用后自动清理缓存", @"storeKey": ADAutoClearCacheApps},
            @{@"id": ADFeatureCustomBadge, @"title": @"自定义角标",
              @"subtitle": @"点开输入数字，留空恢复真实角标"},
            @{@"id": ADFeatureLaunchBrightness, @"title": @"启动亮度",
              @"subtitle": @"打开该应用时设定的屏幕亮度"},
            @{@"id": ADFeatureRedirectRules, @"title": @"重定向拦截",
              @"subtitle": @"拦截跳转打开其他应用，可多选"},
        ];
    });
    return definitions;
}

+ (NSDictionary *)definitionForIdentifier:(NSString *)identifier {
    for (NSDictionary *definition in self.definitions) {
        if ([definition[@"id"] isEqualToString:identifier]) return definition;
    }
    return nil;
}

+ (NSArray<NSString *> *)defaultFeatureOrder {
    NSMutableArray *order = [NSMutableArray array];
    for (NSDictionary *definition in self.definitions) [order addObject:definition[@"id"]];
    return order.copy;
}

+ (NSArray<NSString *> *)orderedFeatureIdentifiers {
    NSArray *stored = [ADFeatureStore arrayForKey:ADFeatureListItems];
    NSArray *defaults = self.defaultFeatureOrder;
    if (![stored isKindOfClass:NSArray.class] || stored.count == 0) return defaults;
    NSMutableArray *ordered = [NSMutableArray array];
    for (id item in stored) {
        if ([item isKindOfClass:NSString.class] && [defaults containsObject:item]
            && ![ordered containsObject:item]) {
            [ordered addObject:item];
        }
    }
    for (NSString *item in defaults) {
        if (![ordered containsObject:item]) [ordered addObject:item];
    }
    return ordered.copy;
}

+ (NSString *)titleForFeatureIdentifier:(NSString *)identifier {
    return [self definitionForIdentifier:identifier][@"title"] ?: identifier;
}

+ (NSString *)subtitleForFeatureIdentifier:(NSString *)identifier {
    return [self definitionForIdentifier:identifier][@"subtitle"] ?: @"";
}

+ (BOOL)isSwitchFeatureIdentifier:(NSString *)identifier {
    return [self definitionForIdentifier:identifier][@"storeKey"] != nil;
}

- (void)reload {
    self.orderedIdentifiers = [self.class orderedFeatureIdentifiers];
    [self.boundTableView reloadData];
}

- (NSString *)identifierAtRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.orderedIdentifiers.count) return nil;
    return self.orderedIdentifiers[row];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    self.boundTableView = tableView;
    return (NSInteger)self.orderedIdentifiers.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    self.boundTableView = tableView;
    NSString *identifier = [self identifierAtRow:indexPath.row];
    NSDictionary *definition = [self.class definitionForIdentifier:identifier];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ADFeatureCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"ADFeatureCell"];
    }
    cell.backgroundColor = UIColor.clearColor;
    cell.textLabel.text = definition[@"title"];
    cell.textLabel.font = [UIFont systemFontOfSize:16];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.5];
    cell.detailTextLabel.numberOfLines = 0;
    [ADAppearance applyStylesToCell:cell];

    NSString *storeKey = definition[@"storeKey"];
    if (storeKey) {
        cell.detailTextLabel.text = definition[@"subtitle"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = [ADFeatureStore contains:self.bundleID inKey:storeKey];
        toggle.tag = indexPath.row;
        [toggle addTarget:self action:@selector(featureSwitchChanged:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.detailTextLabel.text = [self valueSummaryForIdentifier:identifier]
            ?: definition[@"subtitle"];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryView = ADAppearance.sharedInstance.tableCellChevronImageView;
    }
    return cell;
}

- (NSString *)valueSummaryForIdentifier:(NSString *)identifier {
    if ([identifier isEqualToString:ADFeatureCustomBadge]) {
        id value = [ADFeatureStore dictForKey:ADCustomBadges][self.bundleID];
        return value ? [NSString stringWithFormat:@"当前角标：%@", value] : nil;
    }
    if ([identifier isEqualToString:ADFeatureLaunchBrightness]) {
        id value = [ADFeatureStore dictForKey:ADAppBrightness][self.bundleID];
        if ([value respondsToSelector:@selector(doubleValue)]) {
            return [NSString stringWithFormat:@"当前亮度：%.0f%%", [value doubleValue] * 100];
        }
        return nil;
    }
    if ([identifier isEqualToString:ADFeatureRedirectRules]) {
        NSArray *rules = [ADFeatureStore dictForKey:ADRedirectRules][self.bundleID];
        if ([rules isKindOfClass:NSArray.class] && rules.count) {
            return [NSString stringWithFormat:@"已启用 %lu 项拦截", (unsigned long)rules.count];
        }
        return nil;
    }
    return nil;
}

- (void)featureSwitchChanged:(UISwitch *)sender {
    NSString *identifier = [self identifierAtRow:sender.tag];
    NSString *storeKey = [self.class definitionForIdentifier:identifier][@"storeKey"];
    if (!storeKey || self.bundleID.length == 0) return;
    [ADFeatureStore set:self.bundleID inKey:storeKey enabled:sender.isOn];
    [ADFeatureEngine refresh];
}

#pragma mark - UITableViewDelegate

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 56;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *identifier = [self identifierAtRow:indexPath.row];
    if ([self.class isSwitchFeatureIdentifier:identifier]) return;
    if ([identifier isEqualToString:ADFeatureCustomBadge]) {
        [self editCustomBadgeAtIndexPath:indexPath];
    } else if ([identifier isEqualToString:ADFeatureLaunchBrightness]) {
        [self editLaunchBrightnessAtIndexPath:indexPath];
    } else if ([identifier isEqualToString:ADFeatureRedirectRules]) {
        [self openRedirectOptionsAtIndexPath:indexPath];
    }
}

#pragma mark - 编辑行

- (UIViewController *)hostViewController {
    if (self.presentingViewController) return self.presentingViewController;
    UIResponder *responder = self.boundTableView;
    while (responder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

- (void)reloadRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.boundTableView) return;
    // 设置页里本数据源只是其中一个分组，行号相同、分组不同时整表刷新更稳妥
    if (indexPath.section == 0
        && [self.boundTableView.dataSource isEqual:self]) {
        [self.boundTableView reloadRowsAtIndexPaths:@[indexPath]
                                   withRowAnimation:UITableViewRowAnimationNone];
    } else {
        [self.boundTableView reloadData];
    }
}

- (void)editCustomBadgeAtIndexPath:(NSIndexPath *)indexPath {
    UIViewController *host = [self hostViewController];
    if (!host) return;
    id current = [ADFeatureStore dictForKey:ADCustomBadges][self.bundleID];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"自定义角标"
        message:@"输入要显示的角标数字，留空恢复真实角标。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.placeholder = @"例如 99";
        field.text = current ? [NSString stringWithFormat:@"%@", current] : @"";
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    UITextField *field = alert.textFields.firstObject;
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            ADFeaturesDataSource *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSString *text = [field.text stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (text.length == 0) {
                [ADFeatureStore setDictValue:nil forKey:ADCustomBadges
                                    bundleID:strongSelf.bundleID];
            } else {
                NSScanner *scanner = [NSScanner scannerWithString:text];
                NSInteger value = 0;
                if (![scanner scanInteger:&value] || !scanner.isAtEnd || value < 0) {
                    [strongSelf showInvalidInputMessage:@"角标必须是大于等于 0 的整数。"];
                    return;
                }
                [ADFeatureStore setDictValue:@(value) forKey:ADCustomBadges
                                    bundleID:strongSelf.bundleID];
            }
            [ADFeatureEngine refresh];
            [strongSelf reloadRowAtIndexPath:indexPath];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)editLaunchBrightnessAtIndexPath:(NSIndexPath *)indexPath {
    UIViewController *host = [self hostViewController];
    if (!host) return;
    id current = [ADFeatureStore dictForKey:ADAppBrightness][self.bundleID];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"启动亮度"
        message:@"输入 0.0 到 1.0 之间的亮度值（1.0 为最亮），留空取消设定。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeDecimalPad;
        field.placeholder = @"例如 0.8";
        field.text = [current respondsToSelector:@selector(doubleValue)]
            ? [NSString stringWithFormat:@"%.2f", [current doubleValue]] : @"";
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    UITextField *field = alert.textFields.firstObject;
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            ADFeaturesDataSource *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSString *text = [field.text stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (text.length == 0) {
                [ADFeatureStore setDictValue:nil forKey:ADAppBrightness
                                    bundleID:strongSelf.bundleID];
            } else {
                NSScanner *scanner = [NSScanner scannerWithString:text];
                double value = 0;
                if (![scanner scanDouble:&value] || !scanner.isAtEnd
                    || value < 0.0 || value > 1.0) {
                    [strongSelf showInvalidInputMessage:@"亮度必须是 0.0 到 1.0 之间的数字。"];
                    return;
                }
                [ADFeatureStore setDictValue:@(value) forKey:ADAppBrightness
                                    bundleID:strongSelf.bundleID];
            }
            [ADFeatureEngine refresh];
            [strongSelf reloadRowAtIndexPath:indexPath];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)openRedirectOptionsAtIndexPath:(NSIndexPath *)indexPath {
    UIViewController *host = [self hostViewController];
    if (!host) return;
    ADRedirectOptionsViewController *controller =
        [[ADRedirectOptionsViewController alloc] initWithBundleID:self.bundleID];
    __weak typeof(self) weakSelf = self;
    controller.onChange = ^{
        [weakSelf reloadRowAtIndexPath:indexPath];
    };
    if ([host isKindOfClass:ADGlassTableViewController.class]) {
        controller.embeddedInPanel = ((ADGlassTableViewController *)host).embeddedInPanel;
    }
    if (host.navigationController) {
        [host.navigationController pushViewController:controller animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc]
                                       initWithRootViewController:controller];
        nav.modalPresentationStyle = UIModalPresentationOverFullScreen;
        nav.view.backgroundColor = UIColor.clearColor;
        [host presentViewController:nav animated:YES completion:nil];
    }
}

- (void)showInvalidInputMessage:(NSString *)message {
    UIViewController *host = [self hostViewController];
    if (!host) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"输入不正确"
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [host presentViewController:alert animated:YES completion:nil];
}

@end
