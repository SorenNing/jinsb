// HighFPSNative v4 (prepared 2026-12-31, NOT pushed/compiled yet)
// Changes vs v3 (no crash, max 60) and v1/v2 (120 hooks, crash returning home):
// 1. Add back ONLY CADisplayLink setPreferredFrameRateRange: (the effective key),
//    do NOT hook CAAnimation's range setter (animation hot path, bulk-created
//    when returning home - prime crash suspect in v1/v2).
// 2. Range follows CAHighFPS for display-max: minimum 30, preferred/maximum 120
//    (v1/v2 used minimum 80; FPSNative meter link also uses 80/120/120).
// 3. setPreferredFramesPerSecond: -> 0 (= display maximum, CAHighFPS way)
//    instead of 120. QuartzCore on phone otherwise raises a 120 request to a
//    60Hz interval unless CADisableMinimumFrameDurationOnPhone is YES.
// 4. Keep NSBundle CADisableMinimumFrameDurationOnPhone -> YES (解除60限制, 不去掉).
// 5. Range hook logs first call only, with incoming values, for crash定位.
#import <QuartzCore/QuartzCore.h>

static BOOL hfLoggedInterval, hfLoggedFPS, hfLoggedRange, hfLoggedBundle;

%hook CADisplayLink
- (void)setFrameInterval:(NSInteger)interval {
    if (!hfLoggedInterval) { hfLoggedInterval = YES; rl_log(@"[HighFPSNative] setFrameInterval first call"); }
    %orig(1);
}
- (void)setPreferredFramesPerSecond:(NSInteger)fps {
    if (!hfLoggedFPS) { hfLoggedFPS = YES; rl_log(@"[HighFPSNative] setPreferredFramesPerSecond first call"); }
    %orig(0);
}
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
    if (!hfLoggedRange) { hfLoggedRange = YES; rl_log(@"[HighFPSNative] setPreferredFrameRateRange first call min=%.0f max=%.0f pref=%.0f", range.minimum, range.maximum, range.preferred); }
    if (range.preferred >= 120) { %orig(range); return; }
    %orig(CAFrameRateRangeMake(30, 120, 120));
}
%end

%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if ([key isKindOfClass:[NSString class]] &&
        ([key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"] ||
         [key isEqualToString:@"CADisableMinimumFrameDuration"])) {
        if (!hfLoggedBundle) { hfLoggedBundle = YES; rl_log(@"[HighFPSNative] CADisableMinimumFrameDuration answered YES"); }
        return @YES;
    }
    return %orig(key);
}
%end

%ctor {
    rl_log(@"[HighFPSNative] v4 forcing 120 Hz (displaylink range only, no CAAnimation hook)");
}
