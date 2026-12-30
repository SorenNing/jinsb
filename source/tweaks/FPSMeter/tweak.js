// FPSMeter - show current frame rate at very top, next to NetHUD
let label = null, frames = 0, last = 0, stopTimer = null;
function apply(on) {
  if (on && !label) {
    const wins = views("UIWindow");
    if (!wins.length) return;
    label = cls("UILabel").alloc().initWithFrame_([260, 20, 80, 20]);
    label.setText_("-- FPS");
    label.setTextColor_(cls("UIColor").greenColor());
    label.setFont_(cls("UIFont").boldSystemFontOfSize_(14));
    label.setTextAlignment_(1);
    wins[0].addSubview_(label); label.setBackgroundColor_(cls("UIColor").blackColor()); log("fps label added");
    last = Date.now(); frames = 0;
    stopTimer = every(0.5, () => {
      const now = Date.now();
      if (label && now > last) label.setText_(Math.round(frames * 1000 / (now - last)) + " FPS");
      frames = 0; last = now;
    });
    // count frames via a display link if available, else timer ticks
    try {
      const link = cls("CADisplayLink").displayLinkWithTarget_selector_(label, "setNeedsDisplay");
      link.addToRunLoop_forMode_(cls("NSRunLoop").mainRunLoop(), "NSRunLoopCommonModes");
    } catch (e) { log("fps link " + e); }
    every(1/60, () => { frames++; });
  } else if (!on && label) {
    label.removeFromSuperview(); label = null;
    if (stopTimer) { stopTimer(); stopTimer = null; }
  }
}
let on = true; apply(on);
every(3, () => { if (on && !label) apply(on); });
onSwitch(state => { on = state; apply(on); });
