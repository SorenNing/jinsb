// 120Hz 高刷新率（ProMotion）
// 原理：iOS 的 ProMotion 由系统 plist 的 ProMotionEnabled 控制，
// 配合 CADisableMinimumFrameDurationOnPhone 关闭最低帧率限制。
// 仅 Pro 机型（120Hz 屏幕）有效；非 Pro 机型开启无副作用。

(function () {
  var PLIST = "/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist";
  var MIN_FPS_PLIST = "/var/mobile/Library/Preferences/com.apple.CoreAnimation.plist";

  function apply() {
    var ok = true;
    // ProMotion 开关
    ok = jb.plistSet(PLIST, "ProMotionEnabled", true) && ok;
    // 关闭 iPhone 最低帧率限制，允许 120fps
    ok = jb.plistSet(MIN_FPS_PLIST, "CADisableMinimumFrameDurationOnPhone", true) && ok;
    // 部分机型需要同时关闭 ProMotion 低功耗限制
    jb.plistSet(PLIST, "ProMotionLowPowerEnabled", false);
    return ok;
  }

  function remove() {
    jb.plistSet(PLIST, "ProMotionEnabled", false);
    jb.plistSet(MIN_FPS_PLIST, "CADisableMinimumFrameDurationOnPhone", false);
    return true;
  }

  jb.onApply = function () {
    if (apply()) {
      jb.log("120Hz 高刷新率已开启，请注销/重启生效");
      return true;
    }
    jb.log("开启失败：无法写入系统 plist");
    return false;
  };

  jb.onRemove = function () {
    remove();
    jb.log("120Hz 高刷新率已关闭，请注销/重启生效");
    return true;
  };
})();
