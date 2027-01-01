// 左滑返回 (SwipeBack) - runs inside each injected app ("app":"*" in package.json).
// 右边缘一条透明窄带接左滑手势 -> 返回上一页：有导航栈就 pop，
// 是弹窗呈现就 dismiss。手势的 target/action 用现成的
// traitCollectionDidChange:（JS 桥不能给类加新方法），hook 里靠参数
// 类型区分：真 trait 变化传 UITraitCollection，手势传 UIGestureRecognizer。
let strip = null, leftStrip = null, gesture = null, leftGesture = null, on = true;
let currentVC = null;

function goBack(vc) {
  try {
    const nav = vc.navigationController();
    if (nav && nav.viewControllers().length > 1) {
      nav.popViewControllerAnimated_(true);
      return;
    }
    if (vc.presentingViewController()) {
      vc.dismissViewControllerAnimated_completion_(true, null);
      return;
    }
    if (nav && nav.presentingViewController()) {
      nav.dismissViewControllerAnimated_completion_(true, null);
    }
  } catch (e) { log("左滑返回失败: " + e); }
}

hook("UIViewController", "traitCollectionDidChange:", (self, orig, arg) => {
  try {
    if (arg && String(arg.class()).indexOf("GestureRecognizer") >= 0) {
      if (on) goBack(self);
      return;
    }
  } catch (e) {}
  orig(arg);
});

function keyWindow() {
  const wins = views("UIWindow");
  for (const w of wins) { try { if (w.isKeyWindow()) return w; } catch (e) {} }
  return wins.length ? wins[0] : null;
}

function makeStrip(rightSide) {
  const w = keyWindow();
  if (!w) return null;
  const b = w.bounds();               // [x, y, width, height]
  const width = Math.max(12, Math.min(48, Number(pref("edgeWidth")) || 24));
  const x = rightSide ? b[2] - width : 0;
  const v = cls("UIView").alloc().initWithFrame_([x, 0, width, b[3]]);
  v.setBackgroundColor_(cls("UIColor").clearColor());
  v.setAutoresizingMask_(rightSide ? 1 : 32);   // flexible left / right margin
  const g = cls("UISwipeGestureRecognizer").alloc()
    .initWithTarget_action_(currentVC, "traitCollectionDidChange:");
  g.setDirection_(rightSide ? 2 : 1);           // Left / Right
  g.setCancelsTouchesInView_(false);
  v.addGestureRecognizer_(g);
  w.addSubview_(v);
  return { view: v, gesture: g };
}

function apply() {
  try {
    if (strip) { strip.removeFromSuperview(); strip = null; gesture = null; }
    if (leftStrip) { leftStrip.removeFromSuperview(); leftStrip = null; leftGesture = null; }
    if (!on || !currentVC) return;
    const r = makeStrip(true);
    if (r) { strip = r.view; gesture = r.gesture; }
    if (pref("alsoLeft")) {
      const l = makeStrip(false);
      if (l) { leftStrip = l.view; leftGesture = l.gesture; }
    }
  } catch (e) { log("左滑返回贴边失败: " + e); }
}

// 每次页面出现就把窄带移到最上层、手势改指当前页（返回目标才对）。
hook("UIViewController", "viewDidAppear:", (self, orig, animated) => {
  orig(animated);
  if (!on) return;
  try {
    // 只认占满窗口的页面，子控制器/容器里的子页不抢
    const v = self.view();
    const w = keyWindow();
    if (!v || !w) return;
    const vb = v.bounds(), wb = w.bounds();
    if (vb[2] < wb[2] * 0.8 || vb[3] < wb[3] * 0.8) return;
    currentVC = self;
    apply();
  } catch (e) {}
});

onSwitch(state => { on = state; apply(); });
onPrefs(() => apply());
log("左滑返回已注入，右边缘左滑返回上一页");
