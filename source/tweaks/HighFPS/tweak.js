// 120Hz: keep a display link at max rate so SpringBoard animations run at 120Hz
let link = null;
function apply(on) {
  if (on && !link) {
    const wins = views("UIWindow");
    if (!wins.length) return;
    link = cls("CADisplayLink").displayLinkWithTarget_selector_(wins[0], "setNeedsLayout");
    link.setPreferredFrameRateRange_([80, 120, 120]);
    link.addToRunLoop_forMode_(cls("NSRunLoop").mainRunLoop(), "NSRunLoopCommonModes");
  } else if (!on && link) { link.invalidate(); link = null; }
}
let on = true; apply(on);
every(3, () => { if (on && !link) apply(on); });
onSwitch(state => { on = state; apply(on); });
