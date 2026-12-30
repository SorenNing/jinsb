// HighFPSNative - force 120Hz in SpringBoard, CAHighFPS-style (PoomSmart/CAHighFPS principle,
// reimplemented for jinsb's built-in tweak channel; not copied code).
// The JS version could only *request* a rate on its own display link. This hooks the setters
// themselves, so every display link / animation SpringBoard creates is rewritten to 120:
//   - CADisplayLink frameInterval -> 1, preferredFramesPerSecond -> 120,
//     preferredFrameRateRange -> {80, 120, 120}
//   - CAAnimation preferredFrameRateRange -> {80, 120, 120}
//   - CADisableMinimumFrameDurationOnPhone answered YES, so QuartzCore does not clamp
//     a 120 request back to a 60Hz interval on iPhone (the key CAHighFPS answers too).
// Existing display links keep their old rate until recreated: re-inject / respring after toggling.
//
// Crash fix (2026-12-31, SpringBoard died returning to home screen with this on):
// hook bodies run in the jinsb app and every call crosses the bridge into SpringBoard,
// so keep them minimal and never do work per-call that can block or recurse:
//   - fps is read once in %ctor and cached; the setters no longer call rl_pref_double
//     on every display-link/animation creation (a hot path during home-screen return).
//   - NSBundle hook: type-check the key before messaging it, answer @YES only for the
//     two CADisableMinimumFrameDuration keys, everything else goes straight to %orig
//     with the untouched argument. No logging, no pref reads, no allocation beyond @YES.
#import <QuartzCore/QuartzCore.h>

static float hfCachedFPS = 120;
static CAFrameRateRange hfRange(void) {
    float fps = hfCachedFPS;
    CAFrameRateRange r = { fps > 80 ? 80 : fps, fps, fps };
    return r;
}

%hook CADisplayLink
- (void)setFrameInterval:(NSInteger)interval { %orig(1); }
- (void)setPreferredFramesPerSecond:(NSInteger)fps { %orig((NSInteger)hfCachedFPS); }
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range { %orig(hfRange()); }
%end

%hook CAAnimation
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range { %orig(hfRange()); }
%end

%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if ([key isKindOfClass:[NSString class]] &&
        ([key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"] ||
         [key isEqualToString:@"CADisableMinimumFrameDuration"])) return @YES;
    return %orig(key);
}
%end

%ctor {
    double v = rl_pref_double("HighFPSNative", "fps");
    if (v < 60 || v > 120) v = 120;
    hfCachedFPS = (float)v;
    rl_log(@"[HighFPSNative] forcing %.0f Hz (display link + animation hooks)", hfCachedFPS);
}
