// 抖音Pro (JS版) - runs in the Douyin app ("app" in package.json: com.ss.iphone.ugc.Aweme).
// 功能子集照抖音Pro 1.2 (dyyy魔改) 的常用项重写，hook 点取自开源 DYYY (huami1314, MIT, 适配抖音41.2.0)
// 的 AwemeHeaders.h / DYYY.xm。类名/方法名都是抖音真实的；抖音大版本更新后可能改名，失效看日志。

// ---------- 推荐流过滤：去广告 / 跳过直播 / 跳过图集 ----------
// DYYY 在 AWEHotListDataController 的 transferAwemeListIfNeededWithArray:isInitFetch: 里过滤同一批模型：
// 广告看 AWEAwemeModel.isAds，直播看 cellRoom 非空，图集看 awemeType==68 且 referString=="homepage_hot"。
function keepVideo(m) {
  try {
    if (pref("noads") && m.isAds()) return false;
    if (pref("skiplive") && m.cellRoom()) return false;
    if (pref("skipphoto") && m.awemeType() === 68 && String(m.referString()) === "homepage_hot") return false;
  } catch (e) { /* 字段读不到就放行，别误杀整批 */ }
  return true;
}
hook("AWEHotListDataController", "transferAwemeListIfNeededWithArray:isInitFetch:", (self, orig, list, isInit) => {
  const videos = orig(list, isInit);
  try {
    if (!videos || !videos.length) return videos;
    const kept = videos.filter(keepVideo);
    if (kept.length && kept.length < videos.length) {
      log("推荐流过滤掉 " + (videos.length - kept.length) + " 条");
      return kept;
    }
  } catch (e) { log("推荐流过滤失败: " + e); }
  return videos;
});

// ---------- 常量型开关：always(类, 方法, 0/1) ----------
const groups = {
  // 开屏广告：DYYY 直接让 TTAdSplashModel 分配不出来、AWEOriginalAdModel 初始化返回 nil
  noads: [
    ["+TTAdSplashModel", "alloc", 0],
    ["AWEOriginalAdModel", "init", 0],
  ],
  // 青少年模式弹窗：show 返回 NO 就不弹
  teenmode: [
    ["AWETeenModeAlertView", "show", 0],
    ["AWETeenModeSimpleAlertView", "show", 0],
  ],
  // 强制自动播放
  autoplay: [
    ["AWEFeedIPhoneAutoPlayManager", "isAutoPlayOpen", 1],
    ["AWEFeedModuleService", "getFeedIphoneAutoPlayState", 1],
  ],
};
const switches = {};
for (const key in groups) switches[key] = groups[key].map(([c, sel, v]) => always(c, sel, v));

// ---------- 长按倍速 ----------
// DYYY: AWEPlayInteractionSpeedController.longPressFastSpeedValue 是长按期间抖音持续读的值源；
// changeSpeed: 里 2.0 是长按触发值。滑杆 20 = 2.0 倍。
function speedValue() { const v = Number(pref("speed")) / 10; return v >= 1 ? v : 2.0; }
hook("AWEPlayInteractionSpeedController", "longPressFastSpeedValue", (self, orig) => speedValue());
hook("AWEPlayInteractionSpeedController", "changeSpeed:", (self, orig, speed) => {
  orig(speed === 2.0 ? speedValue() : speed);
});

// ---------- 清屏：藏右侧按钮 ----------
// DYYY 在 AWEFeedVideoButton.layoutSubviews 里按 accessibilityLabel（点赞/评论/分享/收藏）藏按钮。
// 这里只 setHidden 不 removeFromSuperview，开关关掉能恢复。
const rightLabels = ["点赞", "评论", "分享", "收藏"];
hook("AWEFeedVideoButton", "layoutSubviews", (self, orig) => {
  orig();
  try {
    if (rightLabels.includes(String(self.accessibilityLabel()))) self.setHidden_(!!pref("hideright"));
  } catch (e) { /* 读不到标签就不动 */ }
});

// ---------- 藏底部栏 ----------
hook("AWENormalModeTabBar", "layoutSubviews", (self, orig) => {
  orig();
  try { self.setHidden_(!!pref("hidetabbar")); } catch (e) {}
});

// ---------- 屏蔽版本更新提示（待真机验证，默认关） ----------
// DYYY hook AWEVersionUpdateManager.startVersionUpdateWorkflow:completion: 并回调 completion。
// JS 桥里 block 参数能不能直接调用未验证，所以先只吞掉调用、不回调；若抖音卡在启动检查，关掉此开关。
hook("AWEVersionUpdateManager", "startVersionUpdateWorkflow:completion:", (self, orig, arg, completion) => {
  if (pref("noupdates")) { log("已拦下版本更新检查"); return; }
  orig(arg, completion);
});

function apply() {
  for (const key in switches) for (const turn of switches[key]) turn(!!pref(key));
  // 已在屏上的底栏/右侧按钮立刻按新开关刷新，不等下一次 layout
  try { for (const bar of views("AWENormalModeTabBar")) bar.setHidden_(!!pref("hidetabbar")); } catch (e) {}
  try {
    for (const b of views("AWEFeedVideoButton"))
      if (rightLabels.includes(String(b.accessibilityLabel()))) b.setHidden_(!!pref("hideright"));
  } catch (e) {}
}
apply();
onPrefs(apply);
log("抖音Pro JS版已注入");
