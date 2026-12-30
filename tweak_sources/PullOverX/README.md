# PullOverX（悬浮分屏）— jinsb 内置插件移植

上游：mlgm66/PullOver-X v2.0.2（commit aedac69），GPL-3.0，许可证见本目录 LICENSE。
基于 PullOver Pro（c1d3rDev）的悬浮窗口多任务工具。

## 包含 / 排除

- 包含本体：`SpringBoard/`、`Overlay/`、`SceneHosting/`、`QuickSwitch/`、`Shared/`、
  `Activation/`、`PrivateInterfaces/`（18 个 .m/.mm 源文件，约 1.29 万行）。
- 排除 `Preferences/` 设置包（依赖 AltList/preferenceloader，jinsb 里用插件页设置代替）。
- 排除 `Camera/` 相机子插件（注入 mediaserverd/cameracaptured，jinsb 只能桥
  SpringBoard；浮窗内相机不受支持，用户已确认不要）。
- 排除上游 Xcode 工程、layout、打包脚本。

## jinsb 适配补丁（均带 `jinsb port` 注释）

1. `SpringBoard/PullOverX.mm`
   - 去掉 `.linker_option "-framework", "CydiaSubstrate"`：MSHookMessageEx 由
     jinsb 本体提供（`jinsb/substrate.h`）。
   - 启动时机：注入时 SpringBoard 已运行，`applicationDidFinishLaunching:` 不再
     触发。抽出 `POStartPullOver()`（只跑一次），构造函数末尾延迟 2 秒手动调用，
     与 MilkyWay 的 `mw_runtimeActivate` 同法。
   - 设置变化：构造函数注册 `rl_pref_changed("PullOverX", …)`，插件页改设置后
     重新 `POApplyCurrentSettings()`。
2. `Shared/POApplicationHelper.m`
   - 去掉私有头 `<BaseBoard/BSPlatform.h>`（SDK 里没有）；
     `supportsLandscapeWindowRatio` 改用 home indicator 安全区判断无边框机型。
   - 收藏预设：微信 `com.tencent.xin`、QQ `com.tencent.mqq`、
     网易云音乐 `com.netease.cloudmusic`；快捷列表默认显示收藏（`style=Favorites`）。
   - 设置同步：`POJinsbSettingsOverlay()` 把插件页设置（`rl_pref`）覆盖到 suite
     快照上，`settings` / `reloadSettings` 都走它；收藏在插件页是逗号分隔的
     bundle id 文本（`favoritesText`）。
3. `Shared/POPPath.h`：rootless/roothide 头在 SDK 里不存在；无设置包，路径一律
   返回 nil，本地化回退原文。
4. `Makefile`：仅供 `tools/add_tweak.sh` 判断 ARC（上游为 ARC）。

## jinsb 侧注册

- `jinsb/Prefs.m`：`Schema()` 加 `PullOverX` 设置（左右手、收藏/最近、收藏文本、
  最近数量、把手大小、截图隐藏、隐藏名称、触感、声音、键盘避让）。
- `jinsb/PrefsUI.m`：中文名「悬浮分屏」（列表与设置页标题两处），
  Favorites/Recent Apps 选项中文显示。
- `jinsb/TweakRT.m`：`kTweaksOffByDefault` 加 `PullOverX`，默认关闭
  （与多窗口 MilkyWay 都 hook FBScene，不要同时开）。

## 生成汇编（必须在 macOS 上，本地 Linux 做不了）

`tools/add_tweak.sh` 需要 Theos 的 `logos.pl` 和 iPhoneOS SDK。注意本体源文件在
子目录里、跨目录 import，脚本只加了 `-I<源码根>` 和文件所在目录，需要用
`TWEAK_CFLAGS` 把子目录都加进头文件搜索路径：

```sh
# 在仓库根目录，THEOS 指向 theos（只需 bin/logos.pl）
export THEOS=$HOME/theos
SRC=$PWD/tweak_sources/PullOverX
export TWEAK_CFLAGS="-I$SRC/SpringBoard -I$SRC/Overlay -I$SRC/SceneHosting -I$SRC/QuickSwitch -I$SRC/Shared -I$SRC/Activation -I$SRC/PrivateInterfaces"
tools/add_tweak.sh tweak_sources/PullOverX PullOverX
# 产物：jinsb/Tweaks/PullOverX/PullOverX_*.s（18 个，预计 3–5 MB）
```

jinsb.xcodeproj 是同步文件夹（PBXFileSystemSynchronizedRootGroup），
`jinsb/Tweaks/PullOverX/*.s` 生成后会自动进工程，不用改 pbxproj；
插件列表由 `__rl_ctors` 自动生成，不用改列表代码。

### GitHub Actions workflow 步骤（加在 xcodebuild 之前）

本地仓库没有 `.github/workflows/`（workflow 只在远程 fork 上），所以这里只给
步骤说明，推送时加进远程 workflow 的 Build 步骤之前：

```yaml
- name: Generate PullOverX assembly
  run: |
    git clone --depth 1 https://github.com/theos/theos.git "$HOME/theos"
    SRC="$PWD/tweak_sources/PullOverX"
    export THEOS="$HOME/theos"
    export TWEAK_CFLAGS="-I$SRC/SpringBoard -I$SRC/Overlay -I$SRC/SceneHosting -I$SRC/QuickSwitch -I$SRC/Shared -I$SRC/Activation -I$SRC/PrivateInterfaces"
    tools/add_tweak.sh tweak_sources/PullOverX PullOverX
    ls -lh jinsb/Tweaks/PullOverX/
```

也可以在 Mac 上生成好 `.s` 后提交进仓库（MilkyWay 现在就是提交 `.s` 的做法），
CI 就不用再装 theos。二选一，不要两边都做。

## 已知风险（真机验证前不要宣称可用）

- 场景托管（FBScene）逻辑量大，iOS 27 私有接口是否与上游适配的 iOS 15+ 一致，
  只能真机验：把手是否出现、浮窗能否开/拖/关、触摸、横屏、键盘避让。
- 与 MilkyWay 同时开启大概率冲突，默认关、说明里已写二选一。
- 浮窗内相机不受支持（Camera 子插件未带入）。
- 本地化回退原文（无设置包 strings），本体界面英文残留待真机看。
- 收藏/白名单只能文本填 bundle id，没有选应用界面。
