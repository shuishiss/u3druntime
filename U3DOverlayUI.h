#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// 安装游戏内 `U3D` 悬浮按钮与检视面板窗口（不向 Documents 写入持久文件）。
/// 自动等待应用激活的 UIWindowScene，并在 `initialDelaySeconds` 后执行首次内存采集。
void U3DInstallInGameOverlay(NSTimeInterval initialDelaySeconds);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
