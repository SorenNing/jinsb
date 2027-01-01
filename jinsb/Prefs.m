//  Prefs.m - preferences of the tweaks, kept and edited in this app.
//
//  A tweak's code runs in this app (RLTweak.h), so its settings need no preference bundle and no file SpringBoard
//  has to read: the tweak asks rl_pref_*() and is told when a value changes (rl_pref_changed). What a tweak offers is
//  listed in Schema() below; the "Tweaks" tab builds its rows from that list. Values are stored in this app's
//  defaults as "pref.<tweak>.<key>"; a key without a stored value has the default of the list.
#import "Prefs.h"
#import "Bridge.h"
#import "Sources.h"
// The folders in Documents/Themes, read when the settings are first asked for. The folder is made here, so that it shows
// up in the Files app.
static NSArray<NSString *> *theme_options(void) {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Themes"]; NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]; NSMutableArray *a = [NSMutableArray arrayWithObject:@"None"];
    for (NSString *n in [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) { BOOL d = NO; if ([fm fileExistsAtPath:[[dir stringByAppendingPathComponent:n] stringByAppendingPathComponent:@"IconBundles"] isDirectory:&d] && d) [a addObject:n]; }
    return a;
}
NSArray<NSString *> *jinsb_cylinder_options(void);     // Cylinder/CylinderDriver.m

static NSDictionary *row(NSString *key, NSString *title, PrefKind kind, id def, NSDictionary *more) {
    NSMutableDictionary *d = [@{ @"key": key, @"title": title, @"kind": @(kind), @"default": def } mutableCopy];
    if (more) [d addEntriesFromDictionary:more];
    return d;
}
#define SW(k, t, d)                 row(k, t, PrefSwitch, @(d), nil)
#define SL(k, t, d, lo, hi, st)     row(k, t, PrefSlider, @(d), @{ @"min": @(lo), @"max": @(hi), @"step": @(st) })
#define TX(k, t, d)                 row(k, t, PrefText, d, nil)
#define CH(k, t, d, ...)            row(k, t, PrefChoice, d, @{ @"options": @[__VA_ARGS__] })
#define NOTE(t)                     row(@"", t, PrefNote, @"", nil)

static NSDictionary *group(NSString *title, NSDictionary *first) {
    NSMutableDictionary *item = [first mutableCopy];
    item[@"group"] = title;
    return item;
}

static NSDictionary *appList(NSString *key, NSString *title, BOOL ordered) {
    return row(key, title, PrefText, @"", @{@"appPicker": @YES, @"ordered": @(ordered)});
}



// Set while Schema()'s dispatch_once block runs on this thread. Anything the schema
// builders call (e.g. ADLocalizedString) must not read preferences back through
// prefs_schema/find, or it recurses into the same dispatch_once and deadlocks.
static _Thread_local BOOL gBuildingSchema;

static NSDictionary *poInfoRow(NSString *title, NSString *subtitle) {
    return row(@"", title, PrefNote, @"", @{@"poSubtitle": subtitle});
}

static NSDictionary *poLink(NSString *title, NSString *avatar, NSString *url) {
    return row(@"", title, PrefNote, @"", @{@"poURL": url, @"poAvatar": avatar});
}

static NSDictionary<NSString *, NSArray<NSDictionary *> *> *Schema(void) {
    extern NSString *ADLocalizedString(NSString *key);
    static NSDictionary *schema; static dispatch_once_t once;
    dispatch_once(&once, ^{ gBuildingSchema = YES; schema = @{
        @"2nd": @[
            TX(@"timeFormat", @"时间格式", @"HH:mm"),
            TX(@"dateFormat", @"日期格式", @"E dd/MM/yyyy"),
            SL(@"timeSize", @"时间字号", 15, 8, 24, 0.5),
            SL(@"dateSize", @"日期字号", 8, 5, 16, 0.5),
            CH(@"timeWeight", @"时间字重", @"半粗", @"常规", @"中等", @"半粗", @"粗体"),
            NOTE(@"格式使用 Unicode 日期模式：HH:mm、h:mm a、E dd/MM/yyyy、EEEE d MMM 等"),
        ],
        @"AppData": @[
            SW(@"SwipeUpEnabled", ADLocalizedString(@"Swipe Up on Icon"), YES),
            SW(@"ForceTouchMenuEnabled", ADLocalizedString(@"Long Press on Icon"), NO),
            CH(@"kAppearance", ADLocalizedString(@"Appearance"), @"Dark", @"Dark", @"Light", @"Automatic"),
            CH(@"PreferredFileManager", ADLocalizedString(@"File manager"), @"Filza", @"Filza", @"Fila"),
            NOTE(ADLocalizedString(@"Keep at least one way to open AppData enabled. The file manager preference applies when both Filza and Fila are installed.")),
            SW(@"ADImmortalEnabled", @"真后台总开关", YES),
            SW(@"ADImmortalIndicatorEnabled", @"真后台指示器", YES),
            SW(@"ADImmortalLockIndicatorEnabled", @"真后台锁定指示器", YES),
            SW(@"ADImmortalToastEnabled", @"真后台提示", YES),
            SW(@"RunningIndicatorEnabled", @"运行指示器", NO),
            SW(@"ADOffloadModeEnabled", @"卸载模式（保留数据）", NO),
            CH(@"ADLanguage", @"语言", @"跟随系统", @"跟随系统", @"简体中文", @"English"),
            NOTE(@"每个应用的功能在桌面上滑图标打开面板后，点「功能与设置」里逐项开关：真后台、防息屏、禁止打开/卸载/更新、隐藏、验证、通知、自动清缓存、角标、亮度、重定向等。"),
        ],
        @"NetHUD": @[
            CH(@"form", @"布局", @"自动", @"自动", @"铃铛旁", @"顶部一行"),
            SL(@"fontSize", @"文字大小", 9, 6, 14, 0.5),
            SL(@"topOffset", @"距顶部距离", 2, 0, 80, 1),
            NOTE(@"“自动”在 iPhone Duo 上是“铃铛旁”，其他设备上是顶部一行；布局在插件启动时选定。文字大小和距顶部距离只用于顶部一行布局，修改立即生效。"),
        ],
        @"DuoMirror": @[
            SW(@"leftHanded", @"Dock 在左侧", YES),
            SW(@"moveGrid", @"在图标网格中留空", YES),
            SW(@"reach", @"便捷访问", YES),
            CH(@"reachStyle", @"便捷访问移动屏幕方式", @"横向（iOS 27.3）", @"横向（iOS 27.3）", @"向下"),
            SL(@"reachEdge", @"点击边缘宽度（pt）", 16, 8, 32, 2),
            SL(@"reachAmount", @"下移幅度（屏幕 %）", 40, 20, 60, 5),
            SL(@"reachTimeout", @"自动返回（秒）", 8, 3, 30, 1),
            NOTE(@"Dock 会移动；时钟、状态图标和灵动岛保持原位。\n便捷访问用于外屏，移动方式与 iOS 27.3 相同（横向 152 pt，缩放至 84%）。双击屏幕左边缘或右边缘，屏幕会移向那一侧；点黑色区域，或再双击边缘，即可返回。边缘会拦截从该处开始的触摸，建议保持较窄。"),
        ],
        @"Atria": @[
            SW(@"hideLabels", @"Hide icon names on the home screen", YES),
            SW(@"hideLabelsFolders", @"Hide icon names in folders", YES),
            SW(@"hideLabelsAppLibrary", @"Hide icon names in the App Library", YES),
            SW(@"showWelcome", @"Welcome text on the first page", YES),
            SW(@"showWeatherIcon", @"Weather icon next to the welcome text", YES),
            NOTE(@"These take effect at the next injection. Everything else is set in Atria's own editor on the home screen."),
        ],
        @"RealActionButton": @[
            CH(@"single", @"One press", @"Flashlight", @"Nothing", @"As when held", @"Flashlight", @"Camera", @"Silent mode", @"Screenshot", @"Lock", @"ClipLog", @"App", @"Shortcut"),
            TX(@"singleTarget", @"App or shortcut", @""),
            CH(@"double", @"Two presses", @"Camera", @"Nothing", @"As when held", @"Flashlight", @"Camera", @"Silent mode", @"Screenshot", @"Lock", @"ClipLog", @"App", @"Shortcut"),
            TX(@"doubleTarget", @"App or shortcut", @""),
            SL(@"timeout", @"Time for the second press (s)", 0.3, 0.2, 1, 0.05),
            NOTE(@"Holding the button does what is set in iOS. For \"App\" enter the bundle identifier (com.google.ios.youtube), for \"Shortcut\" its name."),
        ],
        @"ClipLog": @[
            SW(@"images", @"Keep images", YES),
            SW(@"paste", @"Paste at once", YES),
            CH(@"open", @"Opens with a swipe up", @"On the keyboard", @"On the keyboard", @"At the right edge", @"At the left edge", @"Off"),
            SL(@"items", @"Entries kept", 100, 20, 300, 10),
            NOTE(@"A long swipe up that starts on the keyboard opens the list over any app, or give the Action button \"ClipLog\". Tap an entry to copy it again; swipe it for favourites and delete. Everything copied is kept, passwords too, unless the app marks them. The list stays on this device, in jinsb's folder."),
        ],
        @"Themes": @[
            row(@"theme", @"Theme", PrefChoice, @"None", @{ @"options": theme_options() }),
            NOTE(@"Icon themes made for SnowBoard or Anemone. In the Files app put the theme's folder (the one with \"IconBundles\" in it) into On My iPhone > jinsb > Themes, then open this app again. Icons on the home screen, in the dock and in the App Library change; folder previews do not."),
        ],
        @"Cylinder": @[
            row(@"effect", @"效果", PrefChoice, @"Cube", @{ @"options": jinsb_cylinder_options() }),
            NOTE(@"在主屏幕页面之间滑动。效果会按你的图标布局录制，布局变化时会重新录制；注销前一直有效。效果来自 Cylinder 与 Cylinder Reborn 的作者。"),
        ],
        @"FPSNative": @[
            NOTE(@"帧率显示（原生版）：顶部网速左边显示真实刷新帧率。默认关闭，打开开关后重新注入生效。"),
        ],
        @"HighFPSNative": @[
            SL(@"fps", @"强制帧率", 120, 60, 120, 1),
            NOTE(@"120Hz 强制（原生版）：hook 系统动画帧率设置，强制桌面动画和刷新跑满所选帧率。默认关闭，打开开关后重新注入生效；只作用于桌面，不作用于第三方 app 内部。"),
        ],
        @"iPadDock": @[
            CH(@"style", @"Dock 样式", @"iPad 悬浮", @"iPad 悬浮", @"方形", @"圆角", @"传统全宽"),
            SL(@"iconCount", @"图标数量", 6, 4, 8, 1),
            SL(@"recentCount", @"最近应用数量", 3, 0, 3, 1),
            SW(@"divider", @"显示分割线", YES),
            SW(@"background", @"显示背景", YES),
            CH(@"bgColor", @"背景颜色", @"玻璃", @"玻璃", @"深色", @"浅色", @"蓝色", @"紫色", @"粉色", @"透明"),
            SW(@"folders", @"显示文件夹", YES),
            SW(@"swipeReveal", @"应用内底部上滑唤出", YES),
            SW(@"inSwitcher", @"多任务里显示", YES),
            SW(@"hideStock", @"隐藏原 Dock", YES),
            appList(@"favorites", @"补充应用（原 Dock 不够时补齐）", YES),
            NOTE(@"iPad 悬浮 Dock：左边是原 Dock 的应用（不够用补充应用补齐到图标数量），分割线右边是最近用过的应用。默认关闭，打开上面的开关后重新注入生效；设置改完立即生效。文件夹点开可看到里面的应用。"),
        ],
        @"CleanDrawer": @[
            appList(@"favorites", @"收藏应用（不选则用原 Dock 应用）", YES),
            CH(@"launchMode", @"应用打开方式", @"全屏打开", @"全屏打开", @"悬浮分屏打开", @"ScreenCore 分屏打开", @"Myrtle 分屏打开", @"FloatingView 分屏打开", @"TrollOpen 分屏打开"),
            SL(@"iconSize", @"抽屉图标大小", 56.5, 40, 64, 0.5),
            SL(@"gridOffsetX", @"图标整体左右位置", 0, -100, 100, 1),
            SW(@"showBadges", @"显示应用角标", NO),
            SW(@"leftHandMode", @"左手模式", NO),
            SW(@"bothSidesEnabled", @"双侧呼出", NO),
            SL(@"drawerPosition", @"触发位置（图标跟随）", 0.50, 0.15, 0.85, 0.01),
            SL(@"gestureHeightFraction", @"侧滑有效范围高度", 0.86, 0.20, 1.0, 0.01),
            NOTE(@"侧边抽屉启动器（CleanDrawer）：从屏幕侧边向内滑呼出抽屉，拖到图标上松手打开，松在空白处或点背景关闭。默认关闭，打开上面的开关后重新注入生效；设置改完立即生效。「悬浮分屏打开」需同时开启悬浮分屏；ScreenCore/Myrtle/FloatingView/TrollOpen 是其他插件的接口，本环境没有时自动全屏打开。"),
        ],
        @"PullOverX": @[
            poInfoRow(@"PullOver X", @"Simple floating windows for multitasking on iOS"),
            SW(@"enabled", @"Enable Floating Window", YES),

            group(@"Quick Switch", CH(@"style", @"App display", @"Recent Apps", @"Recent Apps", @"Favorite Apps")),
            SL(@"quickSwitchAppSlots", @"Application slots", 8, 1, 99, 1),
            SL(@"recentAppsCount", @"Recent apps", 12, 1, 99, 1),
            appList(@"favorites", @"Select Favorite Apps", YES),
            NOTE(@"Touch and hold the handle, then slide to select an app."),

            group(@"Appearance", SW(@"hideOnScreenshot", @"Hide handle when taking a screenshot", YES)),
            SL(@"windowSizePercentage", @"Floating window size", 100, 50, 100, 1),
            SL(@"cornerRadiusPercentage", @"Floating window corner radius", 100, 0, 200, 1),
            NOTE(@"100% keeps the original floating window size and corner radius."),
            SL(@"handleSize", @"Handle size", 34, 34, 50, 1),
            SL(@"nubHiddenPercentage", @"Hidden portion", 67, 0, 80, 1),

            group(@"Behavior", SW(@"handleActivationGuard", @"Handle activation guard", NO)),
            SW(@"autoNub", @"Auto-nub handle when inactive", NO),
            SL(@"autoNub-time", @"Nub after (seconds)", 0, 0, 120, 1),
            SW(@"leftHanded", @"Left-handed", NO),

            group(@"Landscape and Keyboard", CH(@"landscapeBehavior", @"When landscape", @"Rotate", @"Rotate", @"Lock", @"Hide")),
            CH(@"landscapeWindowRatio", @"Landscape floating window ratio", @"Original", @"Original", @"9:16", @"3:4"),
            SW(@"keyboardAvoiding", @"Keyboard avoiding", YES),
            SW(@"landscapeKeyboardZoom", @"Enlarge keyboard in landscape", YES),

            group(@"Feedback", SW(@"hapticFeedback", @"Haptic feedback", YES)),
            SW(@"soundFeedback", @"Sound feedback", YES),

            group(@"App Links", SW(@"externalURLRoutingEnabled", @"URL routing", NO)),
            appList(@"externalURLRoutingWhitelist", @"URL Routing Allowlist", NO),
            NOTE(@"When URL routing is on, links to selected apps can open in a floating window."),

            group(@"More Information", poLink(@"Follow @c1d3rDev (Original Developer)", @"c1d3rDev", @"https://twitter.com/c1d3rdev")),
            poLink(@"mlgm (Current Developer)", @"mlgm", @"https://x.com/mlgm66"),
            NOTE(@"This version was modified by mlgm based on PullOver Pro."),
        ],
    }; gBuildingSchema = NO; });
    return schema;
}

// a tweak compiled into the app, else a tweak installed from a source (its package lists its settings)
NSArray<NSDictionary *> *prefs_schema(NSString *tweak) { return !tweak || gBuildingSchema ? nil : Schema()[tweak] ?: sources_prefs_schema(tweak); }
static NSString *store_key(NSString *tweak, NSString *key) { return [NSString stringWithFormat:@"pref.%@.%@", tweak, key]; }
static NSDictionary *find(NSString *tweak, NSString *key) { for (NSDictionary *r in prefs_schema(tweak)) if ([r[@"key"] isEqualToString:key]) return r; return nil; }

id prefs_get(NSString *tweak, NSString *key) {
    if (!tweak || !key) return nil;
    return [NSUserDefaults.standardUserDefaults objectForKey:store_key(tweak, key)] ?: find(tweak, key)[@"default"];
}

// ---- what a tweak is told ----
static NSMutableDictionary<NSString *, NSMutableArray *> *gHandlers;
static NSMutableSet<NSString *> *gPending;
void rl_pref_changed(const char *tweak, void (^handler)(void)) {
    if (!tweak || !handler) return;
    static dispatch_once_t once; dispatch_once(&once, ^{ gHandlers = [NSMutableDictionary dictionary]; });
    @synchronized (gHandlers) { NSMutableArray *a = gHandlers[@(tweak)]; if (!a) gHandlers[@(tweak)] = a = [NSMutableArray array]; [a addObject:[handler copy]]; }
}
// A slider sends a value with every point it moves: the handlers of a tweak run once, a moment after the last one.
static void notify(NSString *tweak) {
    static dispatch_once_t once; dispatch_once(&once, ^{ gPending = [NSMutableSet set]; });
    @synchronized (gPending) { if ([gPending containsObject:tweak]) return; [gPending addObject:tweak]; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), rl_tweak_queue(), ^{
        @synchronized (gPending) { [gPending removeObject:tweak]; }
        if (!g_rl_ready) return;                    // nothing runs in SpringBoard yet: the tweak reads the value when it starts
        NSArray *handlers; @synchronized (gHandlers) { handlers = [gHandlers[tweak] copy]; }
        for (void (^h)(void) in handlers) { @try { h(); } @catch (__unused id e) { rl_log(@"[PREFS] exception in %@'s handler", tweak); } }
    });
}
void prefs_store(NSString *tweak, NSString *key, id value) {
    if (!tweak || !key) return;
    NSString *name = store_key(tweak, key);
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (value) [defaults setObject:value forKey:name];
    else [defaults removeObjectForKey:name];
}

void prefs_set(NSString *tweak, NSString *key, id value) {
    if (!tweak || !key) return;
    prefs_store(tweak, key, value);
    notify(tweak);
}
void prefs_reset(NSString *tweak) {
    for (NSDictionary *r in prefs_schema(tweak)) if ([r[@"key"] length]) [NSUserDefaults.standardUserDefaults removeObjectForKey:store_key(tweak, r[@"key"])];
    notify(tweak);
}

// ---- what a tweak asks (RLTweak.h) ----
id rl_pref(const char *tweak, const char *key) { return tweak && key ? prefs_get(@(tweak), @(key)) : nil; }
BOOL rl_pref_bool(const char *tweak, const char *key) { id v = rl_pref(tweak, key); return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO; }
double rl_pref_double(const char *tweak, const char *key) { id v = rl_pref(tweak, key); return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0; }
NSString *rl_pref_string(const char *tweak, const char *key) { id v = rl_pref(tweak, key); return [v isKindOfClass:NSString.class] ? v : [v description]; }
// the position of a choice among its options (0 = the first), -1 if the stored text is none of them
int rl_pref_choice(const char *tweak, const char *key) {
    if (!tweak || !key) return -1;
    NSArray *options = find(@(tweak), @(key))[@"options"]; NSString *v = rl_pref_string(tweak, key);
    NSUInteger i = v ? [options indexOfObject:v] : NSNotFound; return i == NSNotFound ? -1 : (int)i;
}

// ---- a copy of the settings in a file of our own ----
// Reported from an iPhone 11 with 27.0.1: every setting back to its default after a respring, although the app's
// folder was untouched. So the settings (switches, tweak settings, sources) are also written to a file as soon as they
// change, and what the defaults have lost is taken from there when the app starts.
static NSString *copy_path(void) { NSString *d = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil]; return [d stringByAppendingPathComponent:@"settings.plist"]; }
static BOOL ours(NSString *key) { return [key hasPrefix:@"pref."] || [key hasPrefix:@"tweak."] || [key hasPrefix:@"krw."] || [key isEqualToString:@"sources"]; }
static NSDictionary *stored(void) {
    NSDictionary *all = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier] ?: @{}; NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSString *k in all) if (ours(k)) m[k] = all[k]; return m;
}
void prefs_keep_copy(void) {
    static BOOL done; if (done) return; done = YES;      // (main thread: the window or a shortcut, whichever is first)
    NSDictionary *copy = [NSDictionary dictionaryWithContentsOfFile:copy_path()], *now = stored();
    for (NSString *k in copy) if (ours(k) && !now[k]) [NSUserDefaults.standardUserDefaults setObject:copy[k] forKey:k];
    __block NSDictionary *last = stored(); static dispatch_queue_t q; q = dispatch_queue_create("rl.settings", DISPATCH_QUEUE_SERIAL);
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_async(q, ^{ NSDictionary *d = stored(); if ([d isEqual:last]) return; last = d; [d writeToFile:copy_path() atomically:YES]; }); }];
    dispatch_async(q, ^{ [last writeToFile:copy_path() atomically:YES]; });
}
