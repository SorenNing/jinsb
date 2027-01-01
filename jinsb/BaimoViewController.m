// BaimoViewController.m - 「白巨魔」证书签名版：导入 IPA/证书/dylib，zsign 签名，semi-local 安装。
// 安装路线：本地 HTTP 服务器放签名 IPA，manifest 经 api.palera.in/genPlist 中转（plistserver），
// WKWebView 跳转 itms-services。IPA 和证书不上传，外部只生成 manifest。
#import "BaimoViewController.h"
#import "BaimoZip.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <WebKit/WebKit.h>
#import <Network/Network.h>
#import "jinsb-Swift.h"   // BaimoSigner (BaimoSigner.swift)

static NSString *bmDir(NSString *sub) {
    NSString *base = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
                      stringByAppendingPathComponent:@"Baimo"];
    NSString *dir = sub ? [base stringByAppendingPathComponent:sub] : base;
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

@interface BaimoViewController () <UIDocumentPickerDelegate>
@property (nonatomic) UILabel *ipaLabel, *certLabel, *dylibLabel, *statusLabel;
@property (nonatomic) UIImageView *iconView;
@property (nonatomic) UITextField *passwordField;
@property (nonatomic) NSString *ipaPath, *p12Path, *provPath, *dylibPath, *signedPath;
@property (nonatomic) NSDictionary *ipaInfo;   // name / bundleId / version
@property (nonatomic) NSInteger picking;       // 0 ipa, 1 p12, 2 prov, 3 dylib
@property (nonatomic) nw_listener_t listener;
@property (nonatomic) UIBackgroundTaskIdentifier bgTask;
@end

@implementation BaimoViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"白巨魔";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-32],
    ]];
    UILabel *tip = [self label:@"用你自己的证书签名安装 IPA。证书和 IPA 都只存在手机里，不上传。"];
    tip.textColor = UIColor.secondaryLabelColor; tip.font = [UIFont systemFontOfSize:13];
    [stack addArrangedSubview:tip];
    self.iconView = [UIImageView new];
    self.iconView.contentMode = UIViewContentModeScaleAspectFit;
    [self.iconView.heightAnchor constraintEqualToConstant:64].active = YES;
    [stack addArrangedSubview:self.iconView];
    self.ipaLabel = [self label:@"还没导入 IPA"];
    [stack addArrangedSubview:self.ipaLabel];
    [stack addArrangedSubview:[self button:@"导入 IPA" action:@selector(pickIPA)]];
    self.certLabel = [self label:@"还没导入证书（.p12 + 描述文件）"];
    [stack addArrangedSubview:self.certLabel];
    [stack addArrangedSubview:[self button:@"导入 .p12 证书" action:@selector(pickP12)]];
    [stack addArrangedSubview:[self button:@"导入描述文件 .mobileprovision" action:@selector(pickProv)]];
    self.passwordField = [UITextField new];
    self.passwordField.placeholder = @"证书密码（不保存）";
    self.passwordField.secureTextEntry = YES;
    self.passwordField.borderStyle = UITextBorderStyleRoundedRect;
    [stack addArrangedSubview:self.passwordField];
    self.dylibLabel = [self label:@"不注入插件（可选）"];
    [stack addArrangedSubview:self.dylibLabel];
    [stack addArrangedSubview:[self button:@"导入要注入的 dylib（可选）" action:@selector(pickDylib)]];
    [stack addArrangedSubview:[self button:@"签名" action:@selector(sign)]];
    [stack addArrangedSubview:[self button:@"签名并安装到手机" action:@selector(signAndInstall)]];
    [stack addArrangedSubview:[self button:@"导出签名好的 IPA" action:@selector(exportSigned)]];
    self.statusLabel = [self label:@""];
    self.statusLabel.font = [UIFont systemFontOfSize:13];
    [stack addArrangedSubview:self.statusLabel];
    [self restoreSaved];
}

- (UILabel *)label:(NSString *)text {
    UILabel *l = [UILabel new]; l.text = text; l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:15];
    return l;
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    b.backgroundColor = UIColor.secondarySystemBackgroundColor;
    b.layer.cornerRadius = 10;
    [b.heightAnchor constraintEqualToConstant:48].active = YES;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)status:(NSString *)text { dispatch_async(dispatch_get_main_queue(), ^{ self.statusLabel.text = text; }); }

- (void)restoreSaved {
    NSString *cert = bmDir(@"cert");
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:cert error:nil]) {
        if ([f hasSuffix:@".p12"]) self.p12Path = [cert stringByAppendingPathComponent:f];
        if ([f hasSuffix:@".mobileprovision"]) self.provPath = [cert stringByAppendingPathComponent:f];
    }
    [self refreshCertLabel];
}
- (void)refreshCertLabel {
    self.certLabel.text = [NSString stringWithFormat:@"证书：%@\n描述文件：%@",
        self.p12Path.lastPathComponent ?: @"未导入", self.provPath.lastPathComponent ?: @"未导入"];
}

// ---------- 导入 ----------
- (void)pickIPA { [self pick:0 ext:@"ipa"]; }
- (void)pickP12 { [self pick:1 ext:@"p12"]; }
- (void)pickProv { [self pick:2 ext:@"mobileprovision"]; }
- (void)pickDylib { [self pick:3 ext:@"dylib"]; }
- (void)pick:(NSInteger)kind ext:(NSString *)ext {
    self.picking = kind;
    UTType *type = [UTType typeWithFilenameExtension:ext] ?: UTTypeData;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[type, UTTypeData] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject; if (!url) return;
    NSString *sub = self.picking == 0 ? @"ipa" : (self.picking == 3 ? @"dylib" : @"cert");
    NSString *dst = [bmDir(sub) stringByAppendingPathComponent:url.lastPathComponent];
    [NSFileManager.defaultManager removeItemAtPath:dst error:nil];
    NSError *err = nil;
    if (![NSFileManager.defaultManager copyItemAtPath:url.path toPath:dst error:&err]) {
        [self status:[NSString stringWithFormat:@"导入失败：%@", err.localizedDescription]]; return;
    }
    switch (self.picking) {
        case 0: self.ipaPath = dst; [self parseIPA]; break;
        case 1: self.p12Path = dst; [self refreshCertLabel]; break;
        case 2: self.provPath = dst; [self refreshCertLabel]; break;
        case 3: self.dylibPath = dst; self.dylibLabel.text = [NSString stringWithFormat:@"注入：%@", dst.lastPathComponent]; break;
    }
}

- (void)parseIPA {
    [self status:@"正在读取 IPA…"];
    NSString *path = self.ipaPath;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *work = [bmDir(@"work") stringByAppendingPathComponent:@"preview"];
        [NSFileManager.defaultManager removeItemAtPath:work error:nil];
        NSError *err = nil;
        if (![BaimoZip extractZipAtPath:path toDirectory:work error:&err]) {
            [self status:[NSString stringWithFormat:@"读取 IPA 失败：%@", err.localizedDescription]]; return;
        }
        NSString *app = [self findAppIn:work];
        NSDictionary *info = app ? [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]] : nil;
        if (!info) { [self status:@"IPA 里找不到应用信息"]; return; }
        NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: path.lastPathComponent;
        self.ipaInfo = @{@"name": name,
                         @"bundleId": info[@"CFBundleIdentifier"] ?: @"",
                         @"version": info[@"CFBundleShortVersionString"] ?: info[@"CFBundleVersion"] ?: @"1.0"};
        UIImage *icon = nil;
        for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:app error:nil])
            if ([f hasPrefix:@"AppIcon"] && [f hasSuffix:@".png"]) { icon = [UIImage imageWithContentsOfFile:[app stringByAppendingPathComponent:f]]; if (icon) break; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.ipaLabel.text = [NSString stringWithFormat:@"%@\n%@ · 版本 %@", name, self.ipaInfo[@"bundleId"], self.ipaInfo[@"version"]];
            self.iconView.image = icon;
            self.statusLabel.text = @"IPA 已导入，选好证书就能签名";
        });
    });
}
- (NSString *)findAppIn:(NSString *)work {
    NSString *payload = [work stringByAppendingPathComponent:@"Payload"];
    for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:payload error:nil])
        if ([f hasSuffix:@".app"]) return [payload stringByAppendingPathComponent:f];
    return nil;
}

// ---------- 签名 ----------
- (void)sign { [self signThenInstall:NO]; }
- (void)signAndInstall { [self signThenInstall:YES]; }
- (void)signThenInstall:(BOOL)install {
    if (!self.ipaPath) { [self status:@"先导入 IPA"]; return; }
    if (!self.p12Path || !self.provPath) { [self status:@"先导入 .p12 证书和描述文件"]; return; }
    NSString *password = self.passwordField.text ?: @"";
    [self status:@"正在签名，稍等…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *work = [bmDir(@"work") stringByAppendingPathComponent:@"signing"];
        [NSFileManager.defaultManager removeItemAtPath:work error:nil];
        NSError *err = nil;
        if (![BaimoZip extractZipAtPath:self.ipaPath toDirectory:work error:&err]) {
            [self status:[NSString stringWithFormat:@"解包失败：%@", err.localizedDescription]]; return;
        }
        NSString *app = [self findAppIn:work];
        if (!app) { [self status:@"IPA 里找不到 .app"]; return; }
        if (self.dylibPath) {
            NSString *msg = [BaimoSigner injectDylib:self.dylibPath intoAppAtPath:app];
            if (msg) { [self status:msg]; return; }
        }
        [BaimoSigner signAppAtPath:app provisionPath:self.provPath p12Path:self.p12Path
                       p12Password:password completion:^(BOOL ok, NSString *msg) {
            if (!ok) { [self status:[NSString stringWithFormat:@"签名失败：%@", msg ?: @"证书或密码不对"]]; return; }
            NSString *outName = [NSString stringWithFormat:@"%@-签名.ipa",
                [self.ipaPath.lastPathComponent stringByDeletingPathExtension]];
            NSString *out = [bmDir(@"signed") stringByAppendingPathComponent:outName];
            NSError *zipErr = nil;
            if (![BaimoZip zipDirectory:work toPath:out error:&zipErr]) {
                [self status:[NSString stringWithFormat:@"打包失败：%@", zipErr.localizedDescription]]; return;
            }
            self.signedPath = out;
            [self status:@"签名好了"];
            if (install) dispatch_async(dispatch_get_main_queue(), ^{ [self installSigned]; });
        }];
    });
}
- (void)exportSigned {
    if (!self.signedPath) { [self status:@"先签名，签好才能导出"]; return; }
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:self.signedPath]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view;
    [self presentViewController:share animated:YES completion:nil];
}

// ---------- semi-local 安装 ----------
- (void)installSigned {
    if (!self.signedPath || !self.ipaInfo) { [self status:@"先签名"]; return; }
    [self startServer];
    NSString *fetch = @"http://127.0.0.1:8765/app.ipa";
    NSURLComponents *gen = [NSURLComponents componentsWithString:@"https://api.palera.in/genPlist"];
    gen.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"bundleid" value:self.ipaInfo[@"bundleId"]],
        [NSURLQueryItem queryItemWithName:@"name" value:self.ipaInfo[@"name"]],
        [NSURLQueryItem queryItemWithName:@"version" value:self.ipaInfo[@"version"]],
        [NSURLQueryItem queryItemWithName:@"fetchurl" value:fetch],
    ];
    NSString *plist = gen.URL.absoluteString;
    NSString *itms = [NSString stringWithFormat:@"itms-services://?action=download-manifest&url=%@",
        [plist stringByAddingPercentEncodingWithAllowedCharacters:
            [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"]]];
    // 本地页面跳转 itms-services（Feather semi-local 同款做法）
    NSString *html = [NSString stringWithFormat:
        @"<html><body><script>location.href='%@';</script>正在唤起安装…如果没反应，回到 jinsb 再点一次「签名并安装」。</body></html>", itms];
    [html writeToFile:[bmDir(nil) stringByAppendingPathComponent:@"install.html"]
           atomically:YES encoding:NSUTF8StringEncoding error:nil];
    WKWebView *web = [[WKWebView alloc] initWithFrame:self.view.bounds];
    UIViewController *host = [UIViewController new];
    host.view = web; host.title = @"安装";
    host.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
            target:self action:@selector(closeInstall)];
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"http://127.0.0.1:8765/install.html"]]];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:host]
                       animated:YES completion:nil];
    [self status:@"已唤起安装，系统弹窗点「安装」。装完前别关 jinsb。"];
}
- (void)closeInstall { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)startServer {
    if (self.listener) return;
    self.bgTask = [UIApplication.sharedApplication beginBackgroundTaskWithExpirationHandler:^{}];
    nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    self.listener = nw_listener_create_with_port("8765", params);
    __weak typeof(self) weak = self;
    nw_listener_set_new_connection_handler(self.listener, ^(nw_connection_t conn) {
        nw_connection_set_queue(conn, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
        nw_connection_start(conn);
        nw_connection_receive(conn, 1, 65536, ^(dispatch_data_t content, nw_content_context_t ctx, bool done, nw_error_t error) {
            NSString *req = content ? [[NSString alloc] initWithData:(NSData *)content encoding:NSUTF8StringEncoding] : @"";
            NSString *path = [req containsString:@"/install.html"] ? [bmDir(nil) stringByAppendingPathComponent:@"install.html"]
                                                                   : weak.signedPath;
            NSData *body = path ? [NSData dataWithContentsOfFile:path] : nil;
            NSString *type = [path hasSuffix:@".html"] ? @"text/html" : @"application/octet-stream";
            NSString *head = [NSString stringWithFormat:
                @"HTTP/1.1 %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
                body ? @"200 OK" : @"404 Not Found", type, (unsigned long)body.length];
            NSMutableData *resp = [[head dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
            if (body) [resp appendData:body];
            nw_connection_send(conn, (dispatch_data_t)resp, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true,
                               ^(nw_error_t e) { nw_connection_cancel(conn); });
        });
    });
    nw_listener_set_queue(self.listener, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    nw_listener_start(self.listener);
}
@end
