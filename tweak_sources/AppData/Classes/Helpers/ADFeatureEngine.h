//  ADFeatureEngine.h
//  AppData
//
//  AppData 2.1.1 功能的运行时引擎：2 秒轮询维护真后台断言、防息屏、
//  应用亮度、启动静音与退出自动清缓存。配置全部经 ADFeatureStore 读取。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ADFeatureEngine : NSObject

/// 按当前配置启停轮询：无引擎工作（真后台/防息屏/静音/亮度/清缓存
/// 全关）时停表零唤醒；有工作才建 4 秒定时器。ctor 与偏好变化时调用。
+ (void)updateWorkState;

/// 配置变化后调用：重读配置并立即刷新一轮（断言/息屏/亮度/静音/清缓存检查）。
+ (void)refresh;

/// 该应用是否被真后台锁定（ADImmortalEnabled 开启且在 ADImmortalLockedApps 中）。
+ (BOOL)isImmortalLocked:(NSString *)bundleID;

/// 在 SpringBoard keyWindow 上短暂显示玻璃风小胶囊提示（约 2 秒消失）。
/// 是否受 ADImmortalToastEnabled 开关控制由调用方判断，本方法直接显示；
/// 无可用窗口或 text 为空时静默返回。
+ (void)showToast:(NSString *)text;

@end

NS_ASSUME_NONNULL_END
