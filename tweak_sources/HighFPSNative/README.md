# HighFPSNative（120Hz 强制）

jinsb 内置原生插件，参考开源 CAHighFPS（PoomSmart）的原理重新实现：
hook CADisplayLink / CAAnimation 的帧率设置并改写为 120，
同时回答 CADisableMinimumFrameDurationOnPhone=YES，解除 iPhone 上
120 请求被压回 60Hz 的限制。只作用于 SpringBoard（jinsb 注入范围），
不作用于第三方 app 内部。开关后需重新注入/注销，已有的 display link
不会自动更新。
