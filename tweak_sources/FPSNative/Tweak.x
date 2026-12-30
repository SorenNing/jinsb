// FPSNative - native FPS meter for jinsb. CADisplayLink counts real refreshes,
// label at top-left of NetHUD speed line (x90 y2), clear of Dynamic Island.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

@interface FPSMeter : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic) NSInteger frames;
@property (nonatomic) CFTimeInterval last;
@end
@implementation FPSMeter
- (void)tick:(CADisplayLink *)link {
    self.frames++;
    CFTimeInterval now = link.timestamp;
    if (self.last == 0) { self.last = now; return; }
    if (now - self.last >= 0.5) {
        double fps = self.frames / (now - self.last);
        self.label.text = [NSString stringWithFormat:@"%.0f FPS", fps];
        self.frames = 0; self.last = now;
    }
}
- (void)start {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)s; if (s.activationState == UISceneActivationStateForegroundActive) break; }
    self.window = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.frame = CGRectMake(90, 2, 70, 16);
    self.window.windowLevel = 100000001.0;
    self.window.backgroundColor = UIColor.clearColor;
    self.window.userInteractionEnabled = NO;
    self.label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 70, 16)];
    self.label.text = @"-- FPS";
    self.label.textColor = UIColor.greenColor;
    self.label.backgroundColor = UIColor.clearColor;
    self.label.font = [UIFont boldSystemFontOfSize:11];
    self.label.textAlignment = NSTextAlignmentCenter;
    [self.window addSubview:self.label];
    self.window.hidden = NO;
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    if (@available(iOS 15.0, *)) self.link.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    rl_log(@"[FPSNative] started");
}
@end

static FPSMeter *meter;
%ctor {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        meter = [FPSMeter new];
        [meter start];
    });
}
