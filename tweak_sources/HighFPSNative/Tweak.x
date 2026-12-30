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
#import <QuartzCore/QuartzCore.h>

static float hfFPS(void) {
    double v = rl_pref_double("HighFPSNative", "fps");
    if (v < 60) v = 120;
    if (v > 120) v = 120;
    return (float)v;
}
static CAFrameRateRange hfRange(void) {
    float fps = hfFPS();
    CAFrameRateRange r = { fps > 80 ? 80 : fps, fps, fps };
    return r;
}

%hook CADisplayLink
- (void)setFrameInterval:(NSInteger)interval { %orig(1); }
- (void)setPreferredFramesPerSecond:(NSInteger)fps { %orig((NSInteger)hfFPS()); }
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range { %orig(hfRange()); }
%end

%hook CAAnimation
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range { %orig(hfRange()); }
%end

%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if ([key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"] ||
        [key isEqualToString:@"CADisableMinimumFrameDuration"]) return @YES;
    return %orig;
}
%end

%ctor {
    rl_log(@"[HighFPSNative] forcing %.0f Hz (display link + animation hooks)", hfFPS());
}
