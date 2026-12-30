// FPSMeter - count real display refreshes via hooked label redraw
let label = null, frames = 0, last = 0;
hook("UILabel", "setNeedsDisplay", (self, orig) => { orig(); if (label && String(self) === String(label)) frames++; });
function apply(on) {
  if (on && !label) {
    const wins = views("UIWindow");
    if (!wins.length) return;
    label = cls("UILabel").alloc().initWithFrame_([260, 20, 80, 20]);
    label.setText_("-- FPS");
    label.setTextColor_(cls("UIColor").greenColor());
    label.setBackgroundColor_(cls("UIColor").blackColor());
    label.setFont_(cls("UIFont").boldSystemFontOfSize_(14));
    wins[0].addSubview_(label);
    const link = cls("CADisplayLink").displayLinkWithTarget_selector_(label, "setNeedsDisplay");
    link.setPreferredFrameRateRange_([80, 120, 120]);
    link.addToRunLoop_forMode_(cls("NSRunLoop").mainRunLoop(), "NSRunLoopCommonModes");
    last = Date.now();
    every(0.5, () => { const now = Date.now(); if (label) label.setText_(Math.round(frames*1000/(now-last)) + " FPS"); frames = 0; last = now; });
  } else if (!on && label) { label.removeFromSuperview(); label = null; }
}
let on = true; apply(on);
every(3, () => { if (on && !label) apply(on); });
onSwitch(state => { on = state; apply(on); });
