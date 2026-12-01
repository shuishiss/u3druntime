#pragma once

#import <Foundation/Foundation.h>
#import "IL2CPPRuntimeAPI.h"
#import "U3DCameraProbe.h"
#import "U3DSceneProbe.h"

NS_ASSUME_NONNULL_BEGIN

@interface U3DAssemblySummary : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSUInteger classCount;
@property (nonatomic, assign) const Il2CppImage *rawImage;
@end

@interface U3DClassEntry : NSObject
@property (nonatomic, copy) NSString *assemblyName;
@property (nonatomic, copy) NSString *namespaceName;
@property (nonatomic, copy) NSString *className;
@property (nonatomic, copy) NSString *fullName;
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, copy) NSString *parentName;
@property (nonatomic, copy) NSString *lowercaseSearchKey;
@property (nonatomic, assign) Il2CppClass *rawClass;
@end

@interface U3DICallEntry : NSObject
@property (nonatomic, copy) NSString *category;
@property (nonatomic, copy) NSString *icallName;
@property (nonatomic, assign) BOOL resolved;
@property (nonatomic, assign) uintptr_t va;
@property (nonatomic, assign) uintptr_t rva;
@property (nonatomic, copy) NSString *moduleName;
@property (nonatomic, assign) BOOL isExternalModule;
@end

@interface U3DRuntimeSnapshot : NSObject
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, copy) NSString *moduleName;
@property (nonatomic, assign) uintptr_t moduleBase;
@property (nonatomic, assign) intptr_t moduleSlide;
@property (nonatomic, assign) NSUInteger totalAssemblies;
@property (nonatomic, assign) NSUInteger totalClasses;
@property (nonatomic, copy) NSString *machOImagesReport;
@property (nonatomic, copy, nullable) NSString *icallProbeReport;
@property (atomic, strong) U3DCameraSnapshot *cameraSnapshot;
@property (atomic, strong) NSArray<U3DCameraSnapshot *> *allCameras;
@property (nonatomic, strong) NSArray<U3DAssemblySummary *> *assemblies;
@property (nonatomic, strong) NSArray<U3DClassEntry *> *classes;
@property (atomic, strong) NSDate *capturedAt;

- (NSString *)buildSummaryText;
- (nullable NSData *)buildCameraJSONData;
@end

@interface U3DDumperEngine : NSObject

+ (instancetype)shared;

@property (atomic, readonly, nullable) U3DRuntimeSnapshot *latestSnapshot;

/// 在纯内存中采集完整的运行时快照（不向沙盒写入持久文件）。
- (void)captureSnapshotWithCompletion:(nullable void (^)(U3DRuntimeSnapshot *snapshot))completion;

/// 在主线程快速刷新当前所有场景相机快照（适用于逐帧对比）。
- (void)refreshCameraOnlyWithCompletion:(nullable void (^)(NSArray<U3DCameraSnapshot *> *cameras))completion;

/// 按需格式化单个类的字段偏移与方法签名详情。
- (NSString *)formatDetailForClass:(U3DClassEntry *)entry;

/// 在主线程扫描当前 Unity 场景中激活的 GameObject。
- (void)probeSceneObjectsWithMaxCount:(NSUInteger)maxCount
                           completion:(nullable void (^)(NSArray<U3DSceneObjectEntry *> *objects))completion;

/// 检查指定 GameObject 上挂载的所有组件及实时实例字段值。
- (NSString *)inspectComponentsForSceneObject:(U3DSceneObjectEntry *)entry;

/// 通过 il2cpp_field_static_get_value 读取并格式化类的实时静态字段值。
- (NSString *)formatLiveStaticFieldsForClass:(U3DClassEntry *)entry;

/// 生成用于分享导出的临时 scene_objects.txt 文件。
- (nullable NSURL *)writeTempSceneReportForObjects:(NSArray<U3DSceneObjectEntry *> *)objects;

/// 为指定程序集（或传 nil 表示全部）生成临时 C# Dump 导出文件。
- (nullable NSURL *)writeTempCSDumpForAssembly:(nullable U3DAssemblySummary *)assembly
                                      snapshot:(U3DRuntimeSnapshot *)snapshot;

/// 在后台串行队列异步生成临时 C# Dump 导出文件。
- (void)writeTempCSDumpForAssembly:(nullable U3DAssemblySummary *)assembly
                          snapshot:(U3DRuntimeSnapshot *)snapshot
                        completion:(nullable void (^)(NSURL * _Nullable fileURL))completion;

/// 生成用于分享导出的临时 summary.txt 文件。
- (nullable NSURL *)writeTempSummaryForSnapshot:(U3DRuntimeSnapshot *)snapshot;

/// 生成用于分享导出的临时 camera_snapshot.json 文件。
- (nullable NSURL *)writeTempCameraJSONForSnapshot:(U3DRuntimeSnapshot *)snapshot;

/// 在后台队列异步生成兼容 MachKit / IDA 的 script_runtime.json 文件。
- (nullable NSURL *)writeTempScriptJSONForSnapshot:(U3DRuntimeSnapshot *)snapshot;
- (void)writeTempScriptJSONForSnapshot:(U3DRuntimeSnapshot *)snapshot
                            completion:(nullable void (^)(NSURL * _Nullable fileURL))completion;

/// 通过 il2cpp_resolve_icall 与 dladdr 解析内置及自定义 IL2CPP Internal Call 地址。
- (NSArray<U3DICallEntry *> *)probeBuiltinICalls;
- (U3DICallEntry *)resolveICallByName:(NSString *)icallName;
- (NSString *)formatICallProbeReport:(NSArray<U3DICallEntry *> *)entries;

/// 在主线程刷新可见场景条目的实时 3D Transform 坐标（用于 W2S 投影验证）。
- (void)sampleScenePositionsForEntries:(NSArray<U3DSceneObjectEntry *> *)entries maxEntries:(NSUInteger)maxEntries;
- (void)sampleScenePositionsForEntries:(NSArray<U3DSceneObjectEntry *> *)entries
                        sampleSkeleton:(BOOL)sampleSkeleton
                            maxEntries:(NSUInteger)maxEntries;

/// 在主线程发现当前相机可见且带世界空间 Bounds 的 3D Renderer 实体。
- (NSArray<U3DSceneObjectEntry *> *)probeVisibleRenderersCharactersOnly:(BOOL)charactersOnly maxResults:(NSUInteger)maxResults;
- (NSArray<U3DSceneObjectEntry *> *)probeVisibleRenderersCharactersOnly:(BOOL)charactersOnly
                                                      includeSkeleton:(BOOL)includeSkeleton
                                                           maxResults:(NSUInteger)maxResults;
- (NSArray<U3DSceneObjectEntry *> *)probeVisibleRenderersCharactersOnly:(BOOL)charactersOnly
                                                      includeSkeleton:(BOOL)includeSkeleton
                                                           maxResults:(NSUInteger)maxResults
                                                      previousEntries:(nullable NSArray<U3DSceneObjectEntry *> *)previousEntries
                                                          maxBudgetMs:(double)maxBudgetMs
                                                  hasPendingDiscovery:(nullable BOOL *)outHasPending;

/// 对已发现的激活相机执行逐帧超快矩阵刷新。
- (BOOL)fastRefreshCameraSnapshot:(U3DCameraSnapshot *)cam;

/// 全局 Unity 调试控制与实时内存交互辅助方法。
- (BOOL)getTimeScale:(float *)outScale;
- (BOOL)setTimeScale:(float)scale;
- (BOOL)setCamera:(U3DCameraSnapshot *)cam fieldOfView:(float)fov;
- (BOOL)aimCamera:(U3DCameraSnapshot *)cam atWorldPoint:(U3DVector3)targetWorldPos smoothFactor:(float)smoothFactor;
- (void)pauseCameraAim;
- (BOOL)restoreCameraAimState:(U3DCameraSnapshot *)cam;
- (BOOL)updateBulletTrackWithCamera:(nullable U3DCameraSnapshot *)cam
                        targetPoint:(U3DVector3)targetWorldPos
                            enabled:(BOOL)enabled
                           modeNote:(NSString * _Nullable * _Nullable)outModeNote;
- (void)disableBulletTrack;
- (BOOL)setTransformPtr:(uintptr_t)managedTransformPtr position:(U3DVector3)pos;
- (NSArray<U3DFieldSnapshotItem *> *)captureFieldSnapshotForSceneObject:(U3DSceneObjectEntry *)entry;
- (NSArray<U3DFieldSnapshotItem *> *)captureStaticFieldSnapshotForClass:(U3DClassEntry *)entry;
- (BOOL)writeFieldItem:(U3DFieldSnapshotItem *)item valueText:(NSString *)valueText error:(NSString * _Nullable * _Nullable)outError;
- (NSArray<NSDictionary *> *)listZeroArgMethodsForClass:(U3DClassEntry *)entry staticOnly:(BOOL)staticOnly;
- (NSArray<NSDictionary *> *)listMethodsForClass:(U3DClassEntry *)entry maxCount:(NSUInteger)maxCount;
- (NSString *)invokeZeroArgMethod:(const MethodInfo *)method onInstance:(uintptr_t)instancePtr;

/// 清理临时导出暂存目录。
- (void)cleanupTempExports;

@end

NS_ASSUME_NONNULL_END
