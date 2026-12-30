// HighFPSNative - force 120Hz in SpringBoard, CAHighFPS-style (PoomSmart/CAHighFPS principle,
// reimplemented for jinsb's built-in tweak channel; not copied code).
//
// v3 (2026-12-31): SpringBoard still died returning home with the v2 hooks. Hook bodies run
// in the jinsb app and every call crosses the bridge, so this version keeps only the
// cheapest, safest hooks and drops the struct-argument ones entirely:
//   KEPT  CADisplayLink setFrameInterval: -> 1            (NSInteger arg)
//   KEPT  CADisplayLink setPreferredFramesPerSecond: -> 120 (NSInteger arg)
//   KEPT  NSBundle CADisableMinimumFrameDurationOnPhone -> YES (解除 60Hz 限制, key step)
//   DROPPED CADisplayLink/CAAnimation setPreferredFrameRateRange: (CAFrameRateRange struct
//           arg crossing the bridge on the animation hot path - prime crash suspect)
// The integer setters alone request 120; with the minimum-frame-duration clamp answered
// YES, QuartzCore does not press that back to 60. Each hook logs once on first call so a
// crash log shows which hooks were actually exercised. Existing display links keep their
// old rate until recreated: re-inject / respring after toggling.
#import <QuartzCore/QuartzCore.h>

static NSInteger hfCachedFPS = 120;
static BOOL hfLoggedInterval, hfLoggedFPS, hfLoggedBundle;

%hook CADisplayLink
- (void)setFrameInterval:(NSInteger)interval {
    if (!hfLoggedInterval) { hfLoggedInterval = YES; rl_log(@"[HighFPSNative] setFrameInterval first call"); }
    %orig(1);
}
- (void)setPreferredFramesPerSecond:(NSInteger)fps {
    if (!hfLoggedFPS) { hfLoggedFPS = YES; rl_log(@"[HighFPSNative] setPreferredFramesPerSecond first call"); }
    %orig(hfCachedFPS);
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
    double v = rl_pref_double("HighFPSNative", "fps");
    if (v < 60 || v > 120) v = 120;
    hfCachedFPS = (NSInteger)v;
    rl_log(@"[HighFPSNative] forcing %ld Hz (minimal hooks, no struct range)", (long)hfCachedFPS);
}
