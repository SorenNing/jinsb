// FPSMeter - show current frame rate at top of SpringBoard
let label = null, link = null, frames = 0, last = 0;
function tick() {
  frames++;
  const now = Date.now();
  if (!last) last = now;
  if (now - last >= 500) {
    const fps = Math.round(frames * 1000 / (now - last));
    if (label) label.setText_(fps + " FPS");
    frames = 0; last = now;
  }
}
function apply(on) {
  if (on && !label) {
    const wins = views("UIWindow");
    if (!wins.length) return;
    label = UILabel.alloc().initWithFrame_({x: 150, y: 54, width: 90, height: 20});
    label.setText_("-- FPS");
    label.setTextColor_(UIColor.greenColor());
    label.setFont_(UIFont.boldSystemFontOfSize_(13));
    label.setTextAlignment_(1);
    wins[0].addSubview_(label);
    link = CADisplayLink.displayLinkWithTarget_selector_(this, "tick");
    link.addToRunLoop_forMode_(NSRunLoop.mainRunLoop(), NSRunLoopCommonModes);
  } else if (!on && label) {
    if (link) { link.invalidate(); link = null; }
    label.removeFromSuperview(); label = null;
  }
}
let on = true; apply(on);
every(3, () => { if (on && !label) apply(on); });
onSwitch(state => { on = state; apply(on); });
