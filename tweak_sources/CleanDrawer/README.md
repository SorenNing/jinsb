# CleanDrawer（侧边抽屉）— jinsb 内置版

原插件：CleanDrawer 1.2，作者半生年华，「丝滑的APP启动器」。本目录是按
用户提供的 1.2 V4.1 真机验证修复源码适配到 jinsb 的版本，默认关闭。

## 与原版的对应关系

原版跑在 SpringBoard 里：系统手势注册（FBSystemGestureManager）+ 前台
app 内的 GestureShield + 独立全屏抽屉窗口 + CFPreferences 设置。
jinsb 的插件代码跑在 jinsb 进程里，因此改为：

- 触发：激活区域（20pt 宽、位置/高度可调）上的本地透明边缘条窗口接
  向内滑动手势，桌面和 app 内都能呼出；不再注册系统手势、不再注入
  前台 app。边缘条只占激活区域，该区域内的触摸会被它接管（与原版
  shield 行为一致）。
- 抽屉：本地全屏窗口（level 100），不显示时 hidden，不挡触摸；
  竖屏几何沿用 V4.1 的 fixedCoordinateSpace 方案。
- 设置：jinsb 插件页 schema（Prefs.m），改完立即生效。收藏应用用
  有序 app 选择器；不选时用原 Dock 应用兜底，开箱可用。
- 打开方式：全屏 / 悬浮分屏（jinsb 内置 PullOverX 的 POXExternalAPI，
  失败自动回退全屏）/ ScreenCore / Myrtle / FloatingView / TrollOpen
  （后四者是其他插件接口，本环境没有时自动全屏打开，不会点了没反应）。
- 角标：抽屉打开时逐个远程读 SpringBoard 图标角标（有界、仅打开时）。

## 不卡不注销

零 hook、零轮询。SpringBoard 只在抽屉打开（锁屏检查、角标、Dock 兜底
列表，30 秒缓存）和点击打开时被调用，不堵桌面主线程。
