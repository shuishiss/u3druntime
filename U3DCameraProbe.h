#pragma once

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "IL2CPPRuntimeAPI.h"

NS_ASSUME_NONNULL_BEGIN

@interface U3DCameraSnapshot : NSObject
@property (nonatomic, assign) BOOL found;
@property (nonatomic, copy) NSString *source;
@property (nonatomic, copy) NSString *cameraName;
@property (nonatomic, assign) BOOL isEnabled;
@property (nonatomic, assign) BOOL hasRenderTarget;
@property (nonatomic, assign) BOOL orthographic;
@property (nonatomic, assign) float orthographicSize;
@property (nonatomic, assign) float depth;
@property (nonatomic, assign) int32_t cullingMask;
@property (nonatomic, assign) NSUInteger cameraIndex;
@property (nonatomic, assign) NSUInteger totalCameraCount;

@property (nonatomic, assign) uintptr_t managedCameraPtr;
@property (nonatomic, assign) uintptr_t nativeCameraPtr;
@property (nonatomic, assign) uintptr_t cameraTransformPtr;
@property (nonatomic, assign) uintptr_t rootTransformPtr;
@property (nonatomic, copy) NSArray<NSNumber *> *closeAncestorTransformPtrs;
@property (nonatomic, assign) size_t cachedPtrFieldOffset;
@property (nonatomic, assign) float fieldOfView;
@property (nonatomic, assign) float aspect;
@property (nonatomic, assign) float nearClipPlane;
@property (nonatomic, assign) float farClipPlane;
@property (nonatomic, assign) int pixelWidth;
@property (nonatomic, assign) int pixelHeight;
@property (nonatomic, assign) int screenWidth;
@property (nonatomic, assign) int screenHeight;
@property (nonatomic, assign) BOOL hasPosition;
@property (nonatomic, assign) U3DVector3 position;
@property (nonatomic, assign) BOOL hasForward;
@property (nonatomic, assign) U3DVector3 forward;
@property (nonatomic, assign) BOOL hasWorldToCamera;
@property (nonatomic, assign) U3DMatrix4x4 worldToCameraMatrix;
@property (nonatomic, assign) BOOL hasProjection;
@property (nonatomic, assign) U3DMatrix4x4 projectionMatrix;
@property (nonatomic, assign) BOOL hasCameraToWorld;
@property (nonatomic, assign) U3DMatrix4x4 cameraToWorldMatrix;
@property (nonatomic, assign) NSInteger probedNativeWorldToCameraOffset; // 未匹配到则为 -1
@property (nonatomic, assign) BOOL probedNativeWorldToCameraTransposed;
@property (nonatomic, assign) NSInteger probedNativeProjectionOffset;    // 未匹配到则为 -1
@property (nonatomic, assign) BOOL probedNativeProjectionTransposed;
@property (nonatomic, copy) NSString *diagnosticNote;

- (NSString *)compactLineSummary;
- (NSString *)formattedReport;
- (NSDictionary *)toJSONDictionary;
@end

/// 在主线程发现当前 Unity 场景中的所有相机（Camera.main -> Camera.current -> Camera.allCameras -> FindObjectsOfType）。
NSArray<U3DCameraSnapshot *> *U3DProbeAllCamerasOnMainThread(const U3DIL2CPPApi *api);

/// 返回优先级最高的激活相机快照（未找到则返回带诊断信息的空快照）。
U3DCameraSnapshot *U3DProbeMainCameraOnMainThread(const U3DIL2CPPApi *api);

/// 对已发现的相机执行每帧轻量级矩阵与位置刷新（不触发 FindObjectsOfType 或内存扫描）。
BOOL U3DFastRefreshCameraSnapshotOnMainThread(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam);

/// 在主线程设置激活透视相机的 UnityEngine.Camera.fieldOfView。
BOOL U3DSetCameraFOVOnMainThread(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam, float fov);

/// 在主线程旋转激活相机的 Transform（及同心近邻枢纽）朝向目标世界坐标。
BOOL U3DAimCameraAtWorldPointOnMainThread(const U3DIL2CPPApi *api,
                                          U3DCameraSnapshot *cam,
                                          U3DVector3 targetWorldPos,
                                          float smoothFactor);

/// 暂停相机锁定状态而不卸载已挂接的控制器 Hook。
void U3DPauseCameraAimOnMainThread(void);

/// 恢复锁定前保存的相机 Transform 原始 localRotation。
BOOL U3DRestoreCameraAimStateOnMainThread(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam);

/// 在主线程启停或更新射线与弹道追踪状态。
BOOL U3DUpdateBulletTrackOnMainThread(const U3DIL2CPPApi *api,
                                      U3DCameraSnapshot * _Nullable cam,
                                      U3DVector3 targetWorldPos,
                                      BOOL enabled,
                                      NSString * _Nullable * _Nullable outModeNote);
void U3DDisableBulletTrackOnMainThread(void);

/// 使用 Unity 列主序 View 与 Projection 矩阵将 3D 世界坐标投影到 2D UIKit 屏幕坐标。
BOOL U3DWorldToScreenProject(U3DVector3 worldPos,
                             U3DMatrix4x4 viewMat,
                             U3DMatrix4x4 projMat,
                             CGSize screenBounds,
                             CGPoint *outPoint,
                             float * _Nullable outClipW);

/// 将 3D 世界空间包围盒（8 个顶点）投影为 2D UIKit 屏幕矩形。
BOOL U3DProjectBoundsToScreenRect(U3DBounds bounds,
                                  U3DMatrix4x4 viewMat,
                                  U3DMatrix4x4 projMat,
                                  CGSize screenBounds,
                                  CGRect *outRect,
                                  float * _Nullable outCenterDepth);

NS_ASSUME_NONNULL_END
