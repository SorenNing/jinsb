//
//  ADSettingsViewController.m
//  AppData
//
//  功能设置页与管理子页。外观沿用现有液态玻璃面板：
//  ADAppearance installPanelInView 玻璃容器 + 透明表格 + ADAppearance 配色。
//

#import "ADSettingsViewController.h"
#import "Classes/Controller/DataSource/ADFeaturesDataSource.h"
#import "Classes/Helpers/ADAppearance.h"
#import "Classes/Helpers/ADFeatureStore.h"
#import "Classes/Helpers/ADFeatureEngine.h"
#import "Classes/Helpers/ADIconManager.h"
#import "Classes/Helpers/ADPanelActions.h"
#import "Classes/Helpers/MLGMAppDataSettings.h"

#import <zlib.h>

// 外观键 kAppearance 与 jinsb 插件页共用（Prefs.m schema: Dark/Light/Automatic），
// 写要用 prefs_set 才会触发 rl_pref_changed -> 面板 refreshAppearance；
// prefs_store 只存不通知，调了面板不刷新。
extern void prefs_set(NSString *, NSString *, id);
extern id rl_pref(const char *, const char *);
// 最小 zip 解压（stored + deflate），供主题导入用，不依赖外部库。
static BOOL ADUnzipTheme(NSString *zipPath, NSString *destDir, NSError **error) {
    NSData *data = [NSData dataWithContentsOfFile:zipPath];
    if (data.length < 22) return NO;
    const uint8_t *bytes = data.bytes;
    // 找 End of Central Directory
    NSInteger eocd = -1;
    for (NSInteger i = (NSInteger)data.length - 22; i >= 0 && i >= (NSInteger)data.length - 22 - 65536; i--) {
        if (bytes[i] == 0x50 && bytes[i+1] == 0x4b && bytes[i+2] == 0x05 && bytes[i+3] == 0x06) { eocd = i; break; }
    }
    if (eocd < 0) return NO;
    uint16_t count = bytes[eocd+10] | (bytes[eocd+11] << 8);
    uint32_t cdOffset = bytes[eocd+16] | (bytes[eocd+17] << 8) | (bytes[eocd+18] << 16) | ((uint32_t)bytes[eocd+19] << 24);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSUInteger pos = cdOffset;
    for (uint16_t n = 0; n < count; n++) {
        if (pos + 46 > data.length || memcmp(bytes + pos, "PK\x01\x02", 4) != 0) return NO;
        uint16_t method = bytes[pos+10] | (bytes[pos+11] << 8);
        uint32_t compSize = bytes[pos+20] | (bytes[pos+21] << 8) | (bytes[pos+22] << 16) | ((uint32_t)bytes[pos+23] << 24);
        uint32_t rawSize = bytes[pos+24] | (bytes[pos+25] << 8) | (bytes[pos+26] << 16) | ((uint32_t)bytes[pos+27] << 24);
        uint16_t nameLen = bytes[pos+28] | (bytes[pos+29] << 8);
        uint16_t extraLen = bytes[pos+30] | (bytes[pos+31] << 8);
        uint16_t commentLen = bytes[pos+32] | (bytes[pos+33] << 8);
        uint32_t localOffset = bytes[pos+42] | (bytes[pos+43] << 8) | (bytes[pos+44] << 16) | ((uint32_t)bytes[pos+45] << 24);
        NSString *name = [[NSString alloc] initWithBytes:bytes+pos+46 length:nameLen encoding:NSUTF8StringEncoding];
        pos += 46 + nameLen + extraLen + commentLen;
        if (!name.length || [name hasPrefix:@"__MACOSX"] || [name containsString:@".."]) continue;
        if (localOffset + 30 > data.length || memcmp(bytes + localOffset, "PK\x03\x04", 4) != 0) continue;
        uint16_t lNameLen = bytes[localOffset+26] | (bytes[localOffset+27] << 8);
        uint16_t lExtraLen = bytes[localOffset+28] | (bytes[localOffset+29] << 8);
        NSUInteger dataPos = localOffset + 30 + lNameLen + lExtraLen;
        if (dataPos + compSize > data.length) continue;
        NSString *outPath = [destDir stringByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtPath:outPath withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }
        [fm createDirectoryAtPath:outPath.stringByDeletingLastPathComponent
            withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *out = nil;
        if (method == 0) {
            out = [NSData dataWithBytes:bytes+dataPos length:compSize];
        } else if (method == 8) {
            NSMutableData *buf = [NSMutableData dataWithLength:rawSize];
            z_stream stream = {0};
            stream.next_in = (Bytef *)(bytes + dataPos);
            stream.avail_in = compSize;
            stream.next_out = buf.mutableBytes;
            stream.avail_out = (uInt)rawSize;
            if (inflateInit2(&stream, -15) == Z_OK) {
                int rc = inflate(&stream, Z_FINISH);
                inflateEnd(&stream);
                if (rc == Z_STREAM_END || rc == Z_OK) { buf.length = stream.total_out; out = buf; }
            }
        }
        if (out) [out writeToFile:outPath atomically:YES];
    }
    return YES;
}


#pragma mark - 玻璃表格页基类

@interface ADGlassTableViewController ()
@property (nonatomic, strong, readwrite) UITableView *tableView;
@property (nonatomic, strong, readwrite) UIView *panelContentView;
@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, strong) UIButton *fallbackCloseButton;
@property (nonatomic, strong) UILabel *fallbackTitleLabel;
@property (nonatomic, strong) UIButton *fallbackBackButton;
@property (nonatomic, strong) UIButton *fallbackActionButton;
@end

@implementation ADGlassTableViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = ADAppearance.sharedInstance.panelInterfaceStyle;
    // 透明底：玻璃直接透出桌面，与主面板一致；旧版黑底+PageSheet 灰底叠成整页灰。
    self.view.backgroundColor = UIColor.clearColor;

    if (self.embeddedInPanel) {
        // 内嵌主面板：外层玻璃面板就是唯一一层，不再自建面板/玻璃，
        // 列表直接铺在外层玻璃上（标题与右上角❌走导航栏）。
        self.panelContentView = self.view;
    } else {
        // 兜底独立呈现也用主面板同款悬浮玻璃：贴底、底部留 5pt、
        // 高度为屏幕 2/3（iPad 一半居中）、宽度屏宽-10 上限 430，
        // 不顶到屏幕上部、不铺满全屏。标题与❌在面板顶部内侧。
        UIControl *backdrop = [[UIControl alloc] initWithFrame:self.view.bounds];
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.3];
        [backdrop addTarget:self action:@selector(ad_close:)
           forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:backdrop];
        self.panelView = [UIView new];
        self.panelView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:self.panelView];
        BOOL pad = IS_IPAD;
        NSLayoutConstraint *width = [self.panelView.widthAnchor
            constraintEqualToAnchor:self.view.widthAnchor
                         multiplier:pad ? 0.5 : 1.0
                           constant:pad ? 0 : -10];
        width.priority = UILayoutPriorityDefaultHigh;
        [NSLayoutConstraint activateConstraints:@[
            [self.panelView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
            width,
            [self.panelView.widthAnchor constraintLessThanOrEqualToConstant:430],
            [self.panelView.heightAnchor constraintEqualToAnchor:self.view.heightAnchor
                                                      multiplier:pad ? 0.5 : 2.0 / 3.0],
            pad ? [self.panelView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor]
                : [self.panelView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor
                                                              constant:-5],
        ]];
        self.panelContentView = [ADAppearance.sharedInstance installPanelInView:self.panelView];
        // 顶部小横条，与主面板一致。
        UIView *grabber = [UIView new];
        grabber.backgroundColor = UIColor.tertiaryLabelColor;
        grabber.layer.cornerRadius = 2.5;
        grabber.translatesAutoresizingMaskIntoConstraints = NO;
        [self.panelContentView addSubview:grabber];
        [NSLayoutConstraint activateConstraints:@[
            [grabber.centerXAnchor constraintEqualToAnchor:self.panelContentView.centerXAnchor],
            [grabber.topAnchor constraintEqualToAnchor:self.panelContentView.topAnchor constant:8],
            [grabber.widthAnchor constraintEqualToConstant:36],
            [grabber.heightAnchor constraintEqualToConstant:5],
        ]];
        // 标题居中、❌右上角都在面板顶部内侧，不用屏幕顶部的导航栏
        // （导航栏在 viewWillAppear 里隐藏，避免标题/❌跑到面板外层）。
        self.fallbackTitleLabel = [UILabel new];
        self.fallbackTitleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        self.fallbackTitleLabel.textColor = ADAppearance.sharedInstance.primaryTextColor;
        self.fallbackTitleLabel.textAlignment = NSTextAlignmentCenter;
        self.fallbackTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        self.fallbackTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self.panelContentView addSubview:self.fallbackTitleLabel];
        UIButtonConfiguration *closeConfig = UIButtonConfiguration.plainButtonConfiguration;
        closeConfig.image = [UIImage systemImageNamed:@"xmark"];
        closeConfig.preferredSymbolConfigurationForImage =
            [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold];
        closeConfig.background.backgroundColor = ADAppearance.sharedInstance.controlFillColor;
        closeConfig.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        closeConfig.baseForegroundColor = ADAppearance.sharedInstance.primaryTextColor;
        self.fallbackCloseButton = [UIButton buttonWithConfiguration:closeConfig primaryAction:nil];
        self.fallbackCloseButton.translatesAutoresizingMaskIntoConstraints = NO;
        self.fallbackCloseButton.accessibilityLabel = @"关闭";
        [self.fallbackCloseButton addTarget:self action:@selector(ad_close:)
                           forControlEvents:UIControlEventTouchUpInside];
        [self.panelContentView addSubview:self.fallbackCloseButton];
        UIButtonConfiguration *backConfig = UIButtonConfiguration.plainButtonConfiguration;
        backConfig.image = [UIImage systemImageNamed:@"chevron.backward"];
        backConfig.baseForegroundColor = ADAppearance.sharedInstance.primaryTextColor;
        self.fallbackBackButton = [UIButton buttonWithConfiguration:backConfig primaryAction:nil];
        self.fallbackBackButton.translatesAutoresizingMaskIntoConstraints = NO;
        self.fallbackBackButton.accessibilityLabel = @"返回";
        self.fallbackBackButton.hidden = YES;
        [self.fallbackBackButton addTarget:self action:@selector(ad_close:)
                          forControlEvents:UIControlEventTouchUpInside];
        [self.panelContentView addSubview:self.fallbackBackButton];
        self.fallbackActionButton = [UIButton buttonWithType:UIButtonTypeSystem];
        self.fallbackActionButton.titleLabel.font = [UIFont systemFontOfSize:16];
        self.fallbackActionButton.translatesAutoresizingMaskIntoConstraints = NO;
        self.fallbackActionButton.hidden = YES;
        [self.panelContentView addSubview:self.fallbackActionButton];
        [NSLayoutConstraint activateConstraints:@[
            [self.fallbackTitleLabel.topAnchor constraintEqualToAnchor:self.panelContentView.topAnchor constant:16],
            [self.fallbackTitleLabel.centerXAnchor constraintEqualToAnchor:self.panelContentView.centerXAnchor],
            [self.fallbackTitleLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.panelContentView.leadingAnchor constant:84],
            [self.fallbackTitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.panelContentView.trailingAnchor constant:-84],
            [self.fallbackTitleLabel.heightAnchor constraintEqualToConstant:44],
            [self.fallbackCloseButton.centerYAnchor constraintEqualToAnchor:self.fallbackTitleLabel.centerYAnchor],
            [self.fallbackCloseButton.trailingAnchor constraintEqualToAnchor:self.panelContentView.trailingAnchor constant:-16],
            [self.fallbackCloseButton.widthAnchor constraintEqualToConstant:32],
            [self.fallbackCloseButton.heightAnchor constraintEqualToConstant:32],
            [self.fallbackBackButton.centerYAnchor constraintEqualToAnchor:self.fallbackTitleLabel.centerYAnchor],
            [self.fallbackBackButton.leadingAnchor constraintEqualToAnchor:self.panelContentView.leadingAnchor constant:12],
            [self.fallbackBackButton.widthAnchor constraintEqualToConstant:36],
            [self.fallbackBackButton.heightAnchor constraintEqualToConstant:36],
            [self.fallbackActionButton.centerYAnchor constraintEqualToAnchor:self.fallbackTitleLabel.centerYAnchor],
            [self.fallbackActionButton.trailingAnchor constraintEqualToAnchor:self.fallbackCloseButton.leadingAnchor constant:-8],
        ]];
    }

    // 普通列表而非分组：分组样式会给每组套一层灰色圆角卡片（双层观感），
    // 这里只要透明列表直接放在玻璃上。
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.separatorColor = ADAppearance.sharedInstance.tableSeparatorColor;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 20, 0, 20);
    self.tableView.showsVerticalScrollIndicator = NO;
    // 去掉 iOS 26 滚动边缘模糊：标题区到列表顶部那层半透明模糊带就是它，
    // 导航栏透明外观管不到。标题区与列表同玻璃、无分界。
    for (NSString *key in @[@"topEdgeEffect", @"bottomEdgeEffect"]) {
        SEL sel = NSSelectorFromString(key);
        if ([self.tableView respondsToSelector:sel]) {
            id effect = [self.tableView performSelector:sel];
            if ([effect respondsToSelector:@selector(setHidden:)])
                [effect setHidden:YES];
        }
    }
    self.tableView.sectionFooterHeight = 6;
    self.tableView.estimatedSectionFooterHeight = 6;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.panelContentView addSubview:self.tableView];
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.panelContentView.topAnchor
                                                constant:self.embeddedInPanel ? 0 : 60],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.panelContentView.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.panelContentView.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.panelContentView.bottomAnchor],
    ]];

    // 兜底模式的标题/❌已在面板顶部内建好（见上），内嵌模式走导航栏。
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.overrideUserInterfaceStyle = ADAppearance.sharedInstance.panelInterfaceStyle;
    if (!self.embeddedInPanel) {
        // 兜底独立呈现：隐藏屏幕顶部导航栏，标题/❌用面板内自建的那排。
        [self.navigationController setNavigationBarHidden:YES animated:animated];
        self.fallbackTitleLabel.text = self.title;
        self.fallbackBackButton.hidden =
            self.navigationController.viewControllers.firstObject == self;
        UIBarButtonItem *actionItem = self.navigationItem.rightBarButtonItem;
        BOOL showAction = actionItem.title.length > 0;
        self.fallbackActionButton.hidden = !showAction;
        if (showAction) {
            [self.fallbackActionButton setTitle:actionItem.title forState:UIControlStateNormal];
            [self.fallbackActionButton removeTarget:nil action:NULL
                                   forControlEvents:UIControlEventTouchUpInside];
            [self.fallbackActionButton addTarget:actionItem.target action:actionItem.action
                                 forControlEvents:UIControlEventTouchUpInside];
        }
    }
    self.navigationController.view.backgroundColor = UIColor.clearColor;
    UINavigationBar *bar = self.navigationController.navigationBar;
    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithTransparentBackground];
    bar.standardAppearance = appearance;
    bar.scrollEdgeAppearance = appearance;
    bar.compactAppearance = appearance;
    bar.translucent = YES;
    bar.tintColor = ADAppearance.sharedInstance.primaryTextColor;
    bar.titleTextAttributes = @{NSForegroundColorAttributeName:
                                ADAppearance.sharedInstance.primaryTextColor};
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

#pragma mark 基类默认数据源（子类覆盖）

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self ad_cellForTableView:tableView identifier:@"ADGlassCell" style:UITableViewCellStyleDefault];
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
        header.contentView.backgroundColor = UIColor.clearColor;
        if (!header.backgroundView) header.backgroundView = [UIView new];
        header.backgroundView.backgroundColor = UIColor.clearColor;
        header.textLabel.textColor = ADAppearance.sharedInstance.tableHeaderTextColor;
        header.textLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    }
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section {
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *footer = (UITableViewHeaderFooterView *)view;
        footer.textLabel.textColor = ADAppearance.sharedInstance.secondaryTextColor;
        footer.textLabel.font = [UIFont systemFontOfSize:12.5];
    }
}

#pragma mark 工具

- (UITableViewCell *)ad_cellForTableView:(UITableView *)tableView
                              identifier:(NSString *)identifier
                                   style:(UITableViewCellStyle)style {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:identifier];
    }
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    if (!cell.backgroundView) cell.backgroundView = [UIView new];
    cell.backgroundView.backgroundColor = UIColor.clearColor;
    cell.textLabel.font = [UIFont systemFontOfSize:16];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.5];
    cell.detailTextLabel.numberOfLines = 0;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    [ADAppearance applyStylesToCell:cell];
    return cell;
}

- (UISwitch *)ad_switchWithOn:(BOOL)on target:(id)target action:(SEL)action tag:(NSInteger)tag {
    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.onTintColor = UIColor.systemGreenColor;
    toggle.tintColor = [UIColor.labelColor colorWithAlphaComponent:0.25];
    toggle.on = on;
    toggle.tag = tag;
    [toggle addTarget:target action:action forControlEvents:UIControlEventValueChanged];
    return toggle;
}

- (void)ad_pushViewController:(UIViewController *)viewController {
    // 子页跟随内嵌模式，继续在主面板同一容器里切换，不另起一页盖住主面板。
    if ([viewController isKindOfClass:ADGlassTableViewController.class]) {
        ((ADGlassTableViewController *)viewController).embeddedInPanel = self.embeddedInPanel;
    }
    if (self.navigationController) {
        [self.navigationController pushViewController:viewController animated:YES];
    } else {
        UINavigationController *nav = [[UINavigationController alloc]
                                       initWithRootViewController:viewController];
        // 透明全屏：只显示贴底悬浮玻璃面板，不套系统 sheet 外层大灰底。
        nav.modalPresentationStyle = UIModalPresentationOverFullScreen;
        nav.view.backgroundColor = UIColor.clearColor;
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)ad_close:(id)sender {
    UINavigationController *nav = self.navigationController;
    if (nav && nav.viewControllers.firstObject != self) {
        [nav popViewControllerAnimated:YES];
    } else if (self.embeddedInPanel && self.onClose) {
        // 内嵌主面板：❌只退出功能设置、回到主面板内容，不隐藏/不关闭主面板。
        self.onClose();
    } else if (nav && nav.presentingViewController) {
        void (^onClose)(void) = self.onClose;
        [nav dismissViewControllerAnimated:YES completion:^{ if (onClose) onClose(); }];
    } else {
        void (^onClose)(void) = self.onClose;
        [self dismissViewControllerAnimated:YES completion:^{ if (onClose) onClose(); }];
    }
}

- (void)ad_showMessage:(NSString *)message title:(NSString *)title {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - 已安装应用读取（隐藏选择/已配置共用）

// 返回 @[@{@"bundleID":…, @"name":…}]，读不到返回空数组；全程 @try 保护私有类。
static NSArray<NSDictionary *> *ADInstalledApplications(void) {
    NSMutableArray *apps = [NSMutableArray array];
    @try {
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = [workspaceClass performSelector:@selector(defaultWorkspace)];
        NSArray *proxies = [workspace performSelector:@selector(allInstalledApplications)];
        for (id proxy in proxies) {
            NSString *bundleID = nil;
            NSString *name = nil;
            @try {
                bundleID = [proxy performSelector:@selector(bundleIdentifier)];
                if ([proxy respondsToSelector:@selector(localizedName)]) {
                    name = [proxy performSelector:@selector(localizedName)];
                }
                if (![name isKindOfClass:NSString.class] || name.length == 0) {
                    if ([proxy respondsToSelector:@selector(localizedShortName)]) {
                        name = [proxy performSelector:@selector(localizedShortName)];
                    }
                }
                if (![name isKindOfClass:NSString.class] || name.length == 0) {
                    if ([proxy respondsToSelector:@selector(itemName)]) {
                        name = [proxy performSelector:@selector(itemName)];
                    }
                }
            } @catch (NSException *exception) {
                continue;
            }
            if (![bundleID isKindOfClass:NSString.class] || bundleID.length == 0) continue;
            if (![name isKindOfClass:NSString.class] || name.length == 0) name = bundleID;
            [apps addObject:@{@"bundleID": bundleID, @"name": name}];
        }
    } @catch (NSException *exception) {
        return @[];
    }
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    return apps.copy;
}

static NSString *ADAppNameForBundleID(NSString *bundleID) {
    @try {
        Class proxyClass = NSClassFromString(@"LSApplicationProxy");
        id proxy = [proxyClass performSelector:@selector(applicationProxyForIdentifier:)
                                    withObject:bundleID];
        NSString *name = nil;
        if ([proxy respondsToSelector:@selector(localizedShortName)]) {
            name = [proxy performSelector:@selector(localizedShortName)];
        }
        if (![name isKindOfClass:NSString.class] || name.length == 0) {
            if ([proxy respondsToSelector:@selector(itemName)]) {
                name = [proxy performSelector:@selector(itemName)];
            }
        }
        if ([name isKindOfClass:NSString.class] && name.length) return name;
    } @catch (NSException *exception) {
    }
    return bundleID;
}

#pragma mark - 功能设置主页

typedef NS_ENUM(NSInteger, ADSettingsSectionKind) {
    ADSettingsSectionFeatures = 0,
    ADSettingsSectionGlobal,
    ADSettingsSectionManage,
};

@interface ADSettingsViewController ()
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, strong) ADFeaturesDataSource *featuresDataSource;
@property (nonatomic, copy) NSArray<NSNumber *> *sections;
@property (nonatomic, copy) NSArray<NSDictionary *> *globalItems;
@property (nonatomic, copy) NSArray<NSDictionary *> *manageItems;
@end

@implementation ADSettingsViewController

- (instancetype)initWithBundleID:(NSString *)bundleID appName:(NSString *)name {
    if (self = [super init]) {
        _bundleID = [bundleID copy];
        _appName = [name copy];
        self.title = name.length ? [NSString stringWithFormat:@"%@ · 功能设置", name] : @"功能设置";

        NSMutableArray *sections = [NSMutableArray array];
        if (bundleID.length) {
            [sections addObject:@(ADSettingsSectionFeatures)];
            _featuresDataSource = [[ADFeaturesDataSource alloc] initWithBundleID:bundleID appName:name];
            _featuresDataSource.presentingViewController = self;
        }
        [sections addObject:@(ADSettingsSectionGlobal)];
        [sections addObject:@(ADSettingsSectionManage)];
        _sections = sections.copy;

        _globalItems = @[
            @{@"title": @"真后台总开关", @"subtitle": @"关闭后所有真后台锁定都不生效",
              @"key": ADImmortalEnabled, @"default": @YES},
            @{@"title": @"真后台指示器", @"subtitle": @"在图标上标示真后台状态",
              @"key": ADImmortalIndicatorEnabled, @"default": @YES},
            @{@"title": @"锁定指示器", @"subtitle": @"单独标示被锁定的应用",
              @"key": ADImmortalLockIndicatorEnabled, @"default": @YES},
            @{@"title": @"真后台提示（Toast）", @"subtitle": @"锁定/解锁时弹出小提示",
              @"key": ADImmortalToastEnabled, @"default": @YES},
            @{@"title": @"运行指示器", @"subtitle": @"标示正在运行的应用",
              @"key": RunningIndicatorEnabled, @"default": @NO},
            @{@"title": @"卸载模式（Offload）", @"subtitle": @"卸载时保留数据、只删应用本体",
              @"key": ADOffloadModeEnabled, @"default": @NO},
        ];

        _manageItems = @[
            @{@"title": @"隐藏应用选择", @"subtitle": @"勾选要从主屏幕隐藏的应用", @"action": @"hidden"},
            @{@"title": @"已配置应用", @"subtitle": @"查看或清除各应用的功能配置", @"action": @"configured"},
            @{@"title": @"主题管理", @"subtitle": @"应用整套自定义图标主题", @"action": @"themes"},
            @{@"title": @"图标布局", @"subtitle": @"拖动调整操作栏与功能列表顺序", @"action": @"layout"},
            @{@"title": @"语言", @"subtitle": @"界面语言", @"action": @"language"},
            @{@"title": @"外观", @"subtitle": @"深色 / 浅色 / 跟随系统", @"action": @"appearance"},
            @{@"title": @"Choicy 配置", @"subtitle": @"打开 Choicy 的插件注入配置（需已安装）", @"action": @"choicy"},
        ];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [ADFeatureStore reload];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                      target:self action:@selector(ad_close:)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 从子页（布局/隐藏选择等）回来后同步最新状态
    [self.featuresDataSource reload];
    [self.tableView reloadData];
}

- (ADSettingsSectionKind)kindForSection:(NSInteger)section {
    return (ADSettingsSectionKind)self.sections[section].integerValue;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch ([self kindForSection:section]) {
        case ADSettingsSectionFeatures:
            return [self.featuresDataSource tableView:tableView numberOfRowsInSection:0];
        case ADSettingsSectionGlobal:
            return (NSInteger)self.globalItems.count;
        case ADSettingsSectionManage:
            return (NSInteger)self.manageItems.count;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch ([self kindForSection:section]) {
        case ADSettingsSectionFeatures:
            return self.appName.length
                ? [NSString stringWithFormat:@"本应用功能 · %@", self.appName] : @"本应用功能";
        case ADSettingsSectionGlobal:
            return @"全局";
        case ADSettingsSectionManage:
            return @"管理";
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self kindForSection:section] == ADSettingsSectionFeatures) {
        return @"开关立即生效；功能顺序可在「图标布局」里拖动调整。";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    switch ([self kindForSection:indexPath.section]) {
        case ADSettingsSectionFeatures: {
            NSIndexPath *featurePath = [NSIndexPath indexPathForRow:indexPath.row inSection:0];
            return [self.featuresDataSource tableView:tableView cellForRowAtIndexPath:featurePath];
        }
        case ADSettingsSectionGlobal: {
            NSDictionary *item = self.globalItems[indexPath.row];
            UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADGlobalCell"
                                                        style:UITableViewCellStyleSubtitle];
            cell.textLabel.text = item[@"title"];
            cell.detailTextLabel.text = item[@"subtitle"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            BOOL on = [ADFeatureStore boolForKey:item[@"key"]
                                    defaultValue:[item[@"default"] boolValue]];
            cell.accessoryView = [self ad_switchWithOn:on target:self
                                                action:@selector(globalSwitchChanged:)
                                                   tag:indexPath.row];
            return cell;
        }
        case ADSettingsSectionManage: {
            NSDictionary *item = self.manageItems[indexPath.row];
            UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADManageCell"
                                                        style:UITableViewCellStyleSubtitle];
            cell.textLabel.text = item[@"title"];
            NSString *action = item[@"action"];
            if ([action isEqualToString:@"language"]) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"当前：%@",
                                             [self languageDisplayName]];
            } else if ([action isEqualToString:@"appearance"]) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"当前：%@",
                                             [self appearanceDisplayName]];
            } else {
                cell.detailTextLabel.text = item[@"subtitle"];
            }
            cell.accessoryView = ADAppearance.sharedInstance.tableCellChevronImageView;
            return cell;
        }
    }
    return [self ad_cellForTableView:tableView identifier:@"ADSettingsCell"
                               style:UITableViewCellStyleDefault];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 56;
}

- (void)globalSwitchChanged:(UISwitch *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.globalItems.count) return;
    NSDictionary *item = self.globalItems[sender.tag];
    [ADFeatureStore setBool:sender.isOn forKey:item[@"key"]];
    [ADFeatureEngine refresh];
}

- (NSString *)appearanceDisplayName {
    switch ([MLGMAppDataSettings appearanceStyle]) {
        case ADAppearanceStyleLight: return @"浅色";
        case ADAppearanceStyleAutomatic: return @"跟随系统";
        default: return @"深色";
    }
}

- (NSString *)languageDisplayName {
    NSString *language = [ADFeatureStore stringForKey:ADLanguage];
    if ([language isEqualToString:@"zh-Hans"]) return @"简体中文";
    if ([language isEqualToString:@"en"]) return @"English";
    return @"跟随系统";
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    switch ([self kindForSection:indexPath.section]) {
        case ADSettingsSectionFeatures: {
            NSIndexPath *featurePath = [NSIndexPath indexPathForRow:indexPath.row inSection:0];
            [self.featuresDataSource tableView:tableView didSelectRowAtIndexPath:featurePath];
            return;
        }
        case ADSettingsSectionGlobal:
            return;
        case ADSettingsSectionManage:
            break;
    }
    NSString *action = self.manageItems[indexPath.row][@"action"];
    if ([action isEqualToString:@"hidden"]) {
        [self ad_pushViewController:[ADHiddenAppSelectorViewController new]];
    } else if ([action isEqualToString:@"configured"]) {
        [self ad_pushViewController:[ADConfiguredAppsViewController new]];
    } else if ([action isEqualToString:@"themes"]) {
        [self ad_pushViewController:[ADThemeManagerViewController new]];
    } else if ([action isEqualToString:@"layout"]) {
        [self ad_pushViewController:[ADIconLayoutSettingsViewController new]];
    } else if ([action isEqualToString:@"language"]) {
        [self chooseLanguageFromCell:[tableView cellForRowAtIndexPath:indexPath]];
    } else if ([action isEqualToString:@"appearance"]) {
        [self chooseAppearanceFromCell:[tableView cellForRowAtIndexPath:indexPath]];
    } else if ([action isEqualToString:@"choicy"]) {
        NSURL *url = [NSURL URLWithString:@"prefs:root=Choicy"];
        if ([[UIApplication sharedApplication] canOpenURL:url]) {
            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        } else {
            [self ad_showMessage:@"未检测到 Choicy，装好后可从这里打开它的配置。" title:@"Choicy 配置"];
        }
    }
}

- (void)chooseAppearanceFromCell:(UITableViewCell *)cell {
    NSString *current = rl_pref("AppData", "kAppearance");
    if (![current isKindOfClass:NSString.class]) current = @"Dark";
    NSArray *options = @[
        @{@"title": @"深色", @"value": @"Dark"},
        @{@"title": @"浅色", @"value": @"Light"},
        @{@"title": @"跟随系统", @"value": @"Automatic"},
    ];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"外观"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *option in options) {
        NSString *title = [option[@"value"] isEqualToString:current]
            ? [NSString stringWithFormat:@"✓ %@", option[@"title"]] : option[@"title"];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                // prefs_set 触发 rl_pref_changed，面板走 refreshAppearance；
                // 本页的 override 是 viewDidLoad 时定的，立即同步一次不等回调。
                prefs_set(@"AppData", @"kAppearance", option[@"value"]);
                weakSelf.overrideUserInterfaceStyle =
                    ADAppearance.sharedInstance.panelInterfaceStyle;
                [weakSelf.tableView reloadData];
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)chooseLanguageFromCell:(UITableViewCell *)cell {
    NSString *current = [ADFeatureStore stringForKey:ADLanguage] ?: @"system";
    NSArray *options = @[
        @{@"title": @"跟随系统", @"value": @"system"},
        @{@"title": @"简体中文", @"value": @"zh-Hans"},
        @{@"title": @"English", @"value": @"en"},
    ];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"语言"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *option in options) {
        NSString *title = [option[@"value"] isEqualToString:current]
            ? [NSString stringWithFormat:@"✓ %@", option[@"title"]] : option[@"title"];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) {
                [ADFeatureStore setString:option[@"value"] forKey:ADLanguage];
                [ADFeatureEngine refresh];
                [weakSelf.tableView reloadData];
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

@end

#pragma mark - 隐藏应用选择

@interface ADHiddenAppSelectorViewController () <UISearchBarDelegate>
@property (nonatomic, copy) NSArray<NSDictionary *> *allApps;
@property (nonatomic, copy) NSArray<NSDictionary *> *visibleApps;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation ADHiddenAppSelectorViewController

- (instancetype)init {
    if (self = [super init]) {
        self.title = @"隐藏应用选择";
        _allApps = @[];
        _visibleApps = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 52)];
    self.searchBar.placeholder = @"搜索应用名称或包名";
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.delegate = self;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.tableView.tableHeaderView = self.searchBar;

    self.emptyLabel = [UILabel new];
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.font = [UIFont systemFontOfSize:15];
    self.emptyLabel.textColor = ADAppearance.sharedInstance.secondaryTextColor;

    // 已安装列表可能较慢，放后台读、回主线程刷新
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *apps = ADInstalledApplications();
        dispatch_async(dispatch_get_main_queue(), ^{
            ADHiddenAppSelectorViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.allApps = apps;
            [strongSelf applyFilter:strongSelf.searchBar.text];
        });
    });
}

- (void)applyFilter:(NSString *)query {
    NSString *trimmed = [query stringByTrimmingCharactersInSet:
                         NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) {
        self.visibleApps = self.allApps;
    } else {
        NSMutableArray *filtered = [NSMutableArray array];
        for (NSDictionary *app in self.allApps) {
            if ([app[@"name"] localizedCaseInsensitiveContainsString:trimmed]
                || [app[@"bundleID"] localizedCaseInsensitiveContainsString:trimmed]) {
                [filtered addObject:app];
            }
        }
        self.visibleApps = filtered.copy;
    }
    if (self.visibleApps.count == 0) {
        self.emptyLabel.text = self.allApps.count == 0
            ? @"未能读取已安装应用列表。\n请确认在主屏幕环境打开，或稍后再试。"
            : @"没有匹配的应用。";
        self.tableView.backgroundView = self.emptyLabel;
    } else {
        self.tableView.backgroundView = nil;
    }
    [self.tableView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    [self applyFilter:searchText];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.visibleApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (self.visibleApps.count == 0) return nil;
    NSSet *hidden = [ADFeatureStore setForKey:ADHiddenApps];
    return [NSString stringWithFormat:@"已隐藏 %lu 个应用，勾选立即生效。",
            (unsigned long)hidden.count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *app = self.visibleApps[indexPath.row];
    UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADHiddenAppCell"
                                                style:UITableViewCellStyleSubtitle];
    cell.textLabel.text = app[@"name"];
    cell.detailTextLabel.text = app[@"bundleID"];
    BOOL hidden = [ADFeatureStore contains:app[@"bundleID"] inKey:ADHiddenApps];
    cell.accessoryType = hidden ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = ADAppearance.sharedInstance.primaryTextColor;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.searchBar resignFirstResponder];
    NSDictionary *app = self.visibleApps[indexPath.row];
    BOOL hidden = [ADFeatureStore contains:app[@"bundleID"] inKey:ADHiddenApps];
    [ADFeatureStore set:app[@"bundleID"] inKey:ADHiddenApps enabled:!hidden];
    [ADFeatureEngine refresh];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - 已配置应用

@interface ADConfiguredAppsViewController ()
@property (nonatomic, copy) NSArray<NSString *> *bundleIDs;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation ADConfiguredAppsViewController

- (instancetype)init {
    if (self = [super init]) {
        self.title = @"已配置应用";
        _bundleIDs = @[];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.emptyLabel = [UILabel new];
    self.emptyLabel.text = @"还没有配置过任何应用。\n在应用面板里打开功能设置即可添加。";
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.font = [UIFont systemFontOfSize:15];
    self.emptyLabel.textColor = ADAppearance.sharedInstance.secondaryTextColor;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [ADFeatureStore reload];
    NSArray *ids = [ADFeatureStore allConfiguredBundleIDs] ?: @[];
    self.bundleIDs = [ids sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    self.tableView.backgroundView = self.bundleIDs.count ? nil : self.emptyLabel;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.bundleIDs.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.bundleIDs.count ? @"点行进入该应用的功能设置，左滑可清除它的全部配置。" : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *bundleID = self.bundleIDs[indexPath.row];
    UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADConfiguredAppCell"
                                                style:UITableViewCellStyleSubtitle];
    cell.textLabel.text = ADAppNameForBundleID(bundleID);
    cell.detailTextLabel.text = bundleID;
    cell.accessoryView = ADAppearance.sharedInstance.tableCellChevronImageView;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *bundleID = self.bundleIDs[indexPath.row];
    ADSettingsViewController *settings = [[ADSettingsViewController alloc]
        initWithBundleID:bundleID appName:ADAppNameForBundleID(bundleID)];
    [self ad_pushViewController:settings];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *bundleID = self.bundleIDs[indexPath.row];
    __weak typeof(self) weakSelf = self;
    UIContextualAction *delete = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive title:@"清除配置"
        handler:^(UIContextualAction *action, UIView *sourceView,
                  void (^completion)(BOOL)) {
            completion(YES);
            [weakSelf confirmClearConfigurationForBundleID:bundleID];
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

- (void)confirmClearConfigurationForBundleID:(NSString *)bundleID {
    NSString *name = ADAppNameForBundleID(bundleID);
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"清除全部配置"
        message:[NSString stringWithFormat:@"确定清除「%@」的所有功能配置吗？此操作不可撤销。", name]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"清除" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            [weakSelf clearConfigurationForBundleID:bundleID];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)clearConfigurationForBundleID:(NSString *)bundleID {
    // 遍历全部集合键与字典键，逐项移除该应用
    NSArray *setKeys = @[ADImmortalLockedApps, ADImmortalForegroundApps, ADImmortalNotifApps,
                         ADKeepAwakeApps, ADBlockedLaunchApps, ADBlockedUninstallApps,
                         ADBlockedUpdateApps, ADHiddenApps, ADRequireAuthApps,
                         ADBlockedNotifications, ADMutedNotifications, ADMutedLaunchApps,
                         ADAutoClearCacheApps];
    for (NSString *key in setKeys) {
        [ADFeatureStore set:bundleID inKey:key enabled:NO];
    }
    NSArray *dictKeys = @[ADCustomBadges, ADRealBadges, ADAppBrightness,
                          ADOriginalAppNames, ADRedirectRules, CustomBlockedApplications];
    for (NSString *key in dictKeys) {
        [ADFeatureStore setDictValue:nil forKey:key bundleID:bundleID];
    }
    [ADFeatureEngine refresh];
    [self viewWillAppear:NO];
}

@end

#pragma mark - 主题管理

@interface ADThemeManagerViewController () <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSArray<NSString *> *themeNames;
@property (nonatomic, strong) UILabel *emptyLabel;
@end

@implementation ADThemeManagerViewController

- (instancetype)init {
    if (self = [super init]) {
        self.title = @"主题管理";
        _themeNames = @[];
    }
    return self;
}

// 主题根目录：Documents/AppDataIcons/Themes，每个子文件夹是一套主题，
// 文件夹内以 bundleID 命名的 PNG（如 com.apple.mobilesafari.png）对应各应用图标。
- (NSString *)themesDirectory {
    NSString *documents = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [[documents stringByAppendingPathComponent:@"AppDataIcons"]
            stringByAppendingPathComponent:@"Themes"];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"导入" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(importTheme:)];
    self.emptyLabel = [UILabel new];
    self.emptyLabel.text = @"还没有主题。\n点右上角「导入」，选择装有图标 PNG 的文件夹。";
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.font = [UIFont systemFontOfSize:15];
    self.emptyLabel.textColor = ADAppearance.sharedInstance.secondaryTextColor;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadThemes];
}

- (void)reloadThemes {
    NSString *directory = [self themesDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory
                                                                            error:nil] ?: @[];
    NSMutableArray *themes = [NSMutableArray array];
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        BOOL isDirectory = NO;
        NSString *path = [directory stringByAppendingPathComponent:entry];
        if ([[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory]
            && isDirectory) {
            [themes addObject:entry];
        }
    }
    self.themeNames = [themes sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    self.tableView.backgroundView = self.themeNames.count ? nil : self.emptyLabel;
    [self.tableView reloadData];
}

// 主题文件夹内（含子文件夹）以 bundleID 命名的 PNG：bundleID -> 文件路径
- (NSDictionary<NSString *, NSString *> *)iconFilesInTheme:(NSString *)themeName {
    NSString *directory = [[self themesDirectory] stringByAppendingPathComponent:themeName];
    NSMutableDictionary *icons = [NSMutableDictionary dictionary];
    NSDirectoryEnumerator *enumerator =
        [[NSFileManager defaultManager] enumeratorAtPath:directory];
    for (NSString *relativePath in enumerator) {
        if (![relativePath.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
        if ([relativePath.lastPathComponent hasPrefix:@"."]) continue;
        NSString *bundleID = [relativePath.lastPathComponent stringByDeletingPathExtension];
        if (bundleID.length == 0 || icons[bundleID]) continue;
        icons[bundleID] = [directory stringByAppendingPathComponent:relativePath];
    }
    return icons.copy;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.themeNames.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.themeNames.count
        ? @"点选主题即把其中以包名命名的 PNG 设为对应应用的自定义图标；左滑可删除主题文件夹。"
        : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *themeName = self.themeNames[indexPath.row];
    UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADThemeCell"
                                                style:UITableViewCellStyleSubtitle];
    cell.textLabel.text = themeName;
    NSUInteger iconCount = [self iconFilesInTheme:themeName].count;
    BOOL isCurrent = [themeName isEqualToString:[ADFeatureStore stringForKey:ADCurrentTheme]];
    cell.detailTextLabel.text = isCurrent
        ? [NSString stringWithFormat:@"当前主题 · %lu 个图标", (unsigned long)iconCount]
        : [NSString stringWithFormat:@"%lu 个图标", (unsigned long)iconCount];
    cell.accessoryType = isCurrent ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = ADAppearance.sharedInstance.primaryTextColor;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self applyTheme:self.themeNames[indexPath.row]];
}

- (void)applyTheme:(NSString *)themeName {
    NSDictionary *icons = [self iconFilesInTheme:themeName];
    if (icons.count == 0) {
        [self ad_showMessage:@"这个主题文件夹里没有以包名命名的 PNG 图标，未做任何更改。"
                       title:@"主题管理"];
        return;
    }
    NSUInteger applied = 0;
    NSUInteger failed = 0;
    for (NSString *bundleID in icons) {
        NSData *data = [NSData dataWithContentsOfFile:icons[bundleID]];
        NSError *error = nil;
        if (data.length && [ADIconManager savePNG:data forBundleID:bundleID error:&error]) {
            applied++;
        } else {
            failed++;
        }
    }
    [ADFeatureStore setString:themeName forKey:ADCurrentTheme];
    [ADIconManager refreshCustomizations];
    [ADFeatureEngine refresh];
    [self.tableView reloadData];
    NSString *message = failed
        ? [NSString stringWithFormat:@"已应用主题「%@」：成功 %lu 个图标，失败 %lu 个。",
           themeName, (unsigned long)applied, (unsigned long)failed]
        : [NSString stringWithFormat:@"已应用主题「%@」，共 %lu 个图标。",
           themeName, (unsigned long)applied];
    [self ad_showMessage:message title:@"主题管理"];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *themeName = self.themeNames[indexPath.row];
    __weak typeof(self) weakSelf = self;
    UIContextualAction *delete = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive title:@"删除"
        handler:^(UIContextualAction *action, UIView *sourceView,
                  void (^completion)(BOOL)) {
            completion(YES);
            [weakSelf confirmDeleteTheme:themeName];
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[delete]];
}

- (void)confirmDeleteTheme:(NSString *)themeName {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"删除主题"
        message:[NSString stringWithFormat:@"确定删除主题「%@」的文件夹吗？已应用的图标不会自动恢复。", themeName]
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) {
            ADThemeManagerViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSString *path = [[strongSelf themesDirectory]
                              stringByAppendingPathComponent:themeName];
            NSError *error = nil;
            if ([[NSFileManager defaultManager] removeItemAtPath:path error:&error]) {
                if ([themeName isEqualToString:[ADFeatureStore stringForKey:ADCurrentTheme]]) {
                    [ADFeatureStore setString:nil forKey:ADCurrentTheme];
                }
                [ADFeatureEngine refresh];
                [strongSelf reloadThemes];
            } else {
                [strongSelf ad_showMessage:error.localizedDescription ?: @"删除失败。"
                                     title:@"主题管理"];
            }
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark 导入

- (void)importTheme:(id)sender {
    // 支持导入主题文件夹或 zip 压缩包（zip 用自带 zlib 解压）。
    NSArray *types = @[@"public.folder", @"public.zip-archive", @"com.pkware.zip-archive"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:types
                                                               inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    @try {
        NSString *extension = url.pathExtension.lowercaseString;
        if ([extension isEqualToString:@"zip"]) {
            // 用自带 zlib 解压主题 zip
            NSString *baseName = [url.lastPathComponent stringByDeletingPathExtension];
            if (!baseName.length) baseName = @"导入的主题";
            NSString *destination = [[self themesDirectory] stringByAppendingPathComponent:baseName];
            NSUInteger suffix = 2;
            while ([[NSFileManager defaultManager] fileExistsAtPath:destination]) {
                destination = [[self themesDirectory] stringByAppendingPathComponent:
                               [NSString stringWithFormat:@"%@ %lu", baseName, (unsigned long)suffix++]];
            }
            [[NSFileManager defaultManager] createDirectoryAtPath:destination
                                      withIntermediateDirectories:YES attributes:nil error:nil];
            NSError *zipError = nil;
            BOOL ok = ADUnzipTheme(url.path, destination, &zipError);
            if (ok) {
                [self reloadThemes];
                [self ad_showMessage:[NSString stringWithFormat:@"已导入主题「%@」，点选即可应用。",
                                      destination.lastPathComponent]
                               title:@"导入主题"];
            } else {
                [[NSFileManager defaultManager] removeItemAtPath:destination error:nil];
                [self ad_showMessage:zipError.localizedDescription ?: @"解压失败。"
                               title:@"导入主题"];
            }
            return;
        }
        BOOL isDirectory = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&isDirectory]
            || !isDirectory) {
            [self ad_showMessage:@"请选择装有图标 PNG 的主题文件夹。" title:@"导入主题"];
            return;
        }
        NSString *baseName = url.lastPathComponent.length ? url.lastPathComponent : @"导入的主题";
        NSString *destination = [[self themesDirectory] stringByAppendingPathComponent:baseName];
        NSUInteger suffix = 2;
        while ([[NSFileManager defaultManager] fileExistsAtPath:destination]) {
            destination = [[self themesDirectory] stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"%@ %lu", baseName, (unsigned long)suffix++]];
        }
        NSError *error = nil;
        if ([[NSFileManager defaultManager] copyItemAtPath:url.path toPath:destination error:&error]) {
            [self reloadThemes];
            [self ad_showMessage:[NSString stringWithFormat:@"已导入主题「%@」，点选即可应用。",
                                  destination.lastPathComponent]
                           title:@"导入主题"];
        } else {
            [self ad_showMessage:error.localizedDescription ?: @"导入失败。" title:@"导入主题"];
        }
    } @finally {
        if (scoped) [url stopAccessingSecurityScopedResource];
    }
}

@end

#pragma mark - 图标布局（拖动排序）

@interface ADIconLayoutSettingsViewController ()
@property (nonatomic, strong) NSMutableArray<NSString *> *actionOrder;
@property (nonatomic, strong) NSMutableArray<NSString *> *featureOrder;
@end

@implementation ADIconLayoutSettingsViewController

- (instancetype)init {
    if (self = [super init]) {
        self.title = @"图标布局";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self loadOrders];
    self.tableView.allowsSelection = NO;
    // 常开编辑模式显示拖动手柄；编辑样式为 None，不出现删除按钮
    [self.tableView setEditing:YES animated:NO];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"恢复默认" style:UIBarButtonItemStylePlain
                                        target:self action:@selector(restoreDefaults:)];
}

- (void)loadOrders {
    NSArray *storedActions = [ADFeatureStore arrayForKey:ADActionBarItems];
    self.actionOrder = [[ADPanelActions orderForValue:storedActions] mutableCopy];
    self.featureOrder = [[ADFeaturesDataSource orderedFeatureIdentifiers] mutableCopy];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)(section == 0 ? self.actionOrder.count : self.featureOrder.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"操作栏顺序" : @"功能列表顺序";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section == 0
        ? @"拖动手柄调整面板操作栏从左到右的顺序，改动立即保存。"
        : @"拖动手柄调整功能设置里各项的上下顺序，改动立即保存。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [self ad_cellForTableView:tableView identifier:@"ADLayoutCell"
                                                style:UITableViewCellStyleDefault];
    if (indexPath.section == 0) {
        NSString *action = self.actionOrder[indexPath.row];
        // 操作栏标题走现有本地化（角标/清缓存/清数据/权限/降级/卸载）
        NSString *title = ADLocalizedString([ADPanelActions titleKeyForAction:action]);
        cell.textLabel.text = [title stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        cell.imageView.image = [UIImage systemImageNamed:[ADPanelActions symbolForAction:action]];
        cell.imageView.tintColor = ADAppearance.sharedInstance.primaryTextColor;
    } else {
        NSString *identifier = self.featureOrder[indexPath.row];
        cell.textLabel.text = [ADFeaturesDataSource titleForFeatureIdentifier:identifier];
        cell.imageView.image = nil;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.showsReorderControl = YES;
    return cell;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView
           editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

// 只允许在同一分组内拖动
- (NSIndexPath *)tableView:(UITableView *)tableView
    targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath
                         toProposedIndexPath:(NSIndexPath *)proposedDestinationIndexPath {
    if (proposedDestinationIndexPath.section != sourceIndexPath.section) {
        NSInteger lastRow = [self tableView:tableView
                      numberOfRowsInSection:sourceIndexPath.section] - 1;
        NSInteger row = proposedDestinationIndexPath.section < sourceIndexPath.section ? 0 : lastRow;
        return [NSIndexPath indexPathForRow:row inSection:sourceIndexPath.section];
    }
    return proposedDestinationIndexPath;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
      toIndexPath:(NSIndexPath *)destinationIndexPath {
    if ([sourceIndexPath isEqual:destinationIndexPath]) return;
    NSMutableArray *order = sourceIndexPath.section == 0 ? self.actionOrder : self.featureOrder;
    NSString *item = order[sourceIndexPath.row];
    [order removeObjectAtIndex:sourceIndexPath.row];
    [order insertObject:item atIndex:destinationIndexPath.row];
    [self saveOrders];
}

- (void)saveOrders {
    [ADFeatureStore setArray:self.actionOrder.copy forKey:ADActionBarItems];
    // 面板操作栏实际读 PanelActionOrder，两键同步写
    extern void prefs_store(NSString *, NSString *, id);
    prefs_store(@"AppData", @"PanelActionOrder", self.actionOrder.copy);
    [ADFeatureStore setArray:self.featureOrder.copy forKey:ADFeatureListItems];
    [ADFeatureEngine refresh];
}

- (void)restoreDefaults:(id)sender {
    self.actionOrder = [ADPanelActions.defaultOrder mutableCopy];
    self.featureOrder = [[ADFeaturesDataSource defaultFeatureOrder] mutableCopy];
    [self saveOrders];
    [self.tableView reloadData];
    [ADFeatureEngine showToast:@"已恢复默认布局"];
}

@end
