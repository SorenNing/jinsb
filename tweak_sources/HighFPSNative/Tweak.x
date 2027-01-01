// HighFPSNative v5 (2027-01-01) - force the desktop to the chosen rate (default 120).
//
// Why v4 could still sit at 60 on device: its hooks only fire when SpringBoard
// *sets* a rate. Display links and animations created before injection keep the
// 60 Hz cap they were born with, and links whose creator never sets a range keep
// the phone default. v5 covers the creation points too and drives the panel:
//   1. CADisplayLink setters (frameInterval / preferredFramesPerSecond /
//      preferredFrameRateRange) rewritten to the target - preferredFramesPerSecond
//      now passes the target itself, not 0 (0 = "display maximum", which the phone
//      cap can still read as 60).
//   2. +[CADisplayLink displayLinkWithTarget:selector:] - every new SpringBoard
//      display link gets the target range immediately, even if its creator never
//      sets one. Link creation is rare, so the extra bridge call is cheap.
//   3. -[CAAnimation setPreferredFrameRateRange:] rewritten the same way, so new
//      animations are sampled at the target. Body is minimal and the fps value is
//      cached (v1/v2 crashed returning home with per-call pref reads and an 80 Hz
//      minimum; minimum here is 30 and nothing is read per call).
//   4. NSBundle CADisableMinimumFrameDurationOnPhone -> YES (解除60限制, 不去掉):
//      without it QuartzCore clamps a 120 request back to a 60 Hz interval.
//   5. A local CADisplayLink in the jinsb process running at the target rate, kept
//      alive while the tweak is on: the panel refresh is global, so this holds the
//      display at 120 for SpringBoard's compositing too (same reason the FPSNative
//      meter link reads real refreshes). It also measures and logs the achieved
//      rate once, so the log shows whether 120 really engaged.
// The fps setting (60-120) is honoured and cached; changing it re-applies live.
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

static float hfTarget = 120;
static BOOL hfLoggedRange, hfLoggedAnimation;
static unsigned long hfAnimationCalls;

static CAFrameRateRange hfRange(void) {
    float t = hfTarget;
    return CAFrameRateRangeMake(t > 30 ? 30 : t, t, t);
}
static void hfReadTarget(void) {
    double v = rl_pref_double("HighFPSNative", "fps");
    if (v < 60 || v > 120) v = 120;
    hfTarget = (float)v;
}

%hook CADisplayLink
+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector {
    CADisplayLink *link = %orig;
    @try { [link setPreferredFrameRateRange:hfRange()]; } @catch (NSException *e) {}
    return link;
}
- (void)setFrameInterval:(NSInteger)interval {
    %orig(1);
}
- (void)setPreferredFramesPerSecond:(NSInteger)fps {
    %orig((NSInteger)hfTarget);
}
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
    if (!hfLoggedRange) {
        hfLoggedRange = YES;
        rl_log(@"[HighFPSNative] displaylink range first call min=%.0f max=%.0f pref=%.0f -> %.0f",
               range.minimum, range.maximum, range.preferred, hfTarget);
    }
    if (range.preferred >= hfTarget && range.maximum >= hfTarget) { %orig(range); return; }
    %orig(hfRange());
}
%end

%hook CAAnimation
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
    if (!hfLoggedAnimation) {
        hfLoggedAnimation = YES;
        rl_log(@"[HighFPSNative] animation range first call min=%.0f max=%.0f pref=%.0f -> %.0f",
               range.minimum, range.maximum, range.preferred, hfTarget);
    }
    if (++hfAnimationCalls == 1000)
        rl_log(@"[HighFPSNative] animation range calls: 1000 (hook is on a hot path if this races)");
    if (range.preferred >= hfTarget && range.maximum >= hfTarget) { %orig(range); return; }
    %orig(hfRange());
}
%end

%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if ([key isKindOfClass:[NSString class]] &&
        ([key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"] ||
         [key isEqualToString:@"CADisableMinimumFrameDuration"]))
        return @YES;
    return %orig(key);
}
%end

// Local 120 Hz driver + one-shot measurement (runs in the jinsb process, like
// FPSNative's meter; not a SpringBoard object).
@interface HFDriver : NSObject
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic) NSInteger frames;
@property (nonatomic) CFTimeInterval last;
@property (nonatomic) BOOL reported;
@end
@implementation HFDriver
- (void)tick:(CADisplayLink *)link {
    self.frames++;
    CFTimeInterval now = link.timestamp;
    if (self.last == 0) { self.last = now; return; }
    if (!self.reported && now - self.last >= 3.0) {
        self.reported = YES;
        rl_log(@"[HighFPSNative] measured %.0f FPS (target %.0f)",
               self.frames / (now - self.last), hfTarget);
        self.frames = 0; self.last = now;
    }
}
- (void)start {
    if (self.link) [self.link invalidate];
    self.frames = 0; self.last = 0; self.reported = NO;
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    if (@available(iOS 15.0, *)) self.link.preferredFrameRateRange = hfRange();
    self.link.preferredFramesPerSecond = (NSInteger)hfTarget;
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
@end

static HFDriver *hfDriver;

%ctor {
    hfReadTarget();
    rl_log(@"[HighFPSNative] v5 forcing %.0f Hz (displaylink + animation + local driver)", hfTarget);
    rl_pref_changed("HighFPSNative", ^{
        hfReadTarget();
        rl_log(@"[HighFPSNative] target now %.0f Hz", hfTarget);
        dispatch_async(dispatch_get_main_queue(), ^{ [hfDriver start]; });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        hfDriver = [HFDriver new];
        [hfDriver start];
    });
}
