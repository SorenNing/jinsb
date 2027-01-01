#import "MLGMAppDataSettings.h"
#import "Bridge.h"
#import "ADFeatureStore.h"

static BOOL ADPullOverXEnabled;
static BOOL ADSwipeEnabled;
static BOOL ADMenuEnabled;

// ADLocalizedString is called while Prefs.m builds its schema inside a dispatch_once;
// reading rl_pref there recurses into that same dispatch_once and deadlocks (the Tweaks
// tab froze and was watchdog-killed). So the language is cached here and only refreshed
// from preference observation, never read on demand.
static NSString *ADLanguageCache;
static void ADRefreshLanguageCache(void) {
    id v = rl_pref("AppData", "ADLanguage");
    @synchronized ([MLGMAppDataSettings class]) { ADLanguageCache = [v isKindOfClass:NSString.class] ? v : nil; }
}

NSString *ADLocalizedString(NSString *key) {
    static NSDictionary<NSString *, NSString *> *chineseStrings;
    static NSDictionary<NSString *, NSString *> *englishStrings;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        static const char chinese[] = {
#embed "../../Resources/zh-Hans.lproj/Localizable.strings" suffix(,)
            0
        };
        static const char english[] = {
#embed "../../Resources/en.lproj/Localizable.strings" suffix(,)
            0
        };
        chineseStrings = [[NSString stringWithUTF8String:chinese] propertyListFromStringsFileFormat];
        englishStrings = [[NSString stringWithUTF8String:english] propertyListFromStringsFileFormat];
    });
    // 语言设置：ADLanguage = 简体中文 / English / 跟随系统（默认），读缓存，见上
    NSString *language;
    @synchronized ([MLGMAppDataSettings class]) { language = ADLanguageCache; }
    BOOL useChinese;
    if ([language isEqual:@"简体中文"] || [language isEqual:@"zh-Hans"]) useChinese = YES;
    else if ([language isEqual:@"English"] || [language isEqual:@"en"]) useChinese = NO;
    else {
        NSArray *languages = CFBridgingRelease(CFBundleCopyLocalizationsForPreferences(
            (__bridge CFArrayRef)@[@"en", @"zh-Hans"], (__bridge CFArrayRef)NSLocale.preferredLanguages));
        useChinese = [languages.firstObject isEqualToString:@"zh-Hans"];
    }
    NSDictionary *strings = useChinese ? chineseStrings : englishStrings;
    return strings[key] ?: key;
}

@implementation MLGMAppDataSettings

+ (BOOL)swipeUpEnabled {
    return ADSwipeEnabled;
}

+ (BOOL)forceTouchMenuEnabled {
    return ADMenuEnabled;
}

+ (BOOL)pullOverXEnabled {
    return ADPullOverXEnabled;
}

+ (ADAppearanceStyle)appearanceStyle {
    switch (rl_pref_choice("AppData", "kAppearance")) {
        case 1: return ADAppearanceStyleLight;
        case 2: return ADAppearanceStyleAutomatic;
        default: return ADAppearanceStyleDark;
    }
}

+ (ADFileManager)preferredFileManager {
    return rl_pref_choice("AppData", "PreferredFileManager") == 1 ? ADFileManagerFila : ADFileManagerFilza;
}

+ (void)observePreferencesWithAppearanceUpdate:(dispatch_block_t)update swipeUpdate:(dispatch_block_t)swipeUpdate {
    ADRefreshLanguageCache();
    ADPullOverXEnabled = rl_tweak_on(@"PullOverX");
    ADSwipeEnabled = rl_pref_bool("AppData", "SwipeUpEnabled");
    ADMenuEnabled = rl_pref_bool("AppData", "ForceTouchMenuEnabled");
    __block ADAppearanceStyle style = self.appearanceStyle;
    rl_pref_changed("AppData", ^{
        [ADFeatureStore reload];
        ADRefreshLanguageCache();
        BOOL newSwipe = rl_pref_bool("AppData", "SwipeUpEnabled");
        ADMenuEnabled = rl_pref_bool("AppData", "ForceTouchMenuEnabled");
        ADAppearanceStyle newStyle = self.appearanceStyle;
        ADSwipeEnabled = newSwipe;
        // 任意偏好变化都通知：真后台名单/指示器/条件 hook 都靠它即时生效，
        // 否则开了真后台图标上不出现🔒、要等重新注入。
        swipeUpdate();
        if (style != newStyle) {
            style = newStyle;
            update();
        }
    });
}

@end
