#pragma once

#import <Foundation/Foundation.h>
#import "IL2CPPRuntimeAPI.h"

NS_ASSUME_NONNULL_BEGIN

#define U3D_SKELETON_BONE_COUNT 17

typedef struct U3DSkeletonData {
    uintptr_t boneTransformPtrs[U3D_SKELETON_BONE_COUNT];
    uintptr_t boneNativePtrs[U3D_SKELETON_BONE_COUNT];
    U3DVector3 bonePositions[U3D_SKELETON_BONE_COUNT];
    uint8_t boneValid[U3D_SKELETON_BONE_COUNT];
    uint8_t validCount;
} U3DSkeletonData;

@interface U3DSceneObjectEntry : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *tag;
@property (nonatomic, assign) int32_t layer;
@property (nonatomic, assign) BOOL activeInHierarchy;
@property (nonatomic, assign) BOOL hasPosition;
@property (nonatomic, assign) U3DVector3 position;
@property (nonatomic, assign) BOOL hasBounds;
@property (nonatomic, assign) U3DBounds worldBounds;
@property (nonatomic, assign) BOOL didResolveBoundsSource;
@property (nonatomic, assign) uintptr_t cachedBoundsComponentPtr;
@property (nonatomic, assign) uintptr_t cachedBoundsComponentNativePtr;
@property (nonatomic, assign) uintptr_t cachedBoundsComponentClassPtr;
@property (nonatomic, assign) BOOL boundsComponentIsCollider;
@property (nonatomic, assign) uintptr_t managedGameObjectPtr;
@property (nonatomic, assign) uintptr_t nativeGameObjectPtr;
@property (nonatomic, assign) uintptr_t managedTransformPtr;
@property (nonatomic, assign) uintptr_t nativeTransformPtr;
@property (nonatomic, assign) uintptr_t rootTransformPtr;
@property (nonatomic, assign) int32_t entityFaction; // 0=未知/中立，1=友方，2=敌方
@property (nonatomic, assign) int32_t teamId; // -1=未知，>=0=探测到的阵营/队伍 ID
@property (nonatomic, assign) BOOL isNPC;
@property (nonatomic, assign) BOOL hasHealth;
@property (nonatomic, assign) float healthValue;
@property (nonatomic, assign) BOOL isDead;
@property (nonatomic, assign) uintptr_t cachedHeadTransformPtr;
@property (nonatomic, assign) uintptr_t cachedHeadTransformNativePtr;
@property (nonatomic, assign) BOOL hasHeadPos;
@property (nonatomic, assign) U3DVector3 headPos;
@property (nonatomic, assign) uintptr_t cachedChestTransformPtr;
@property (nonatomic, assign) uintptr_t cachedChestTransformNativePtr;
@property (nonatomic, assign) BOOL hasChestPos;
@property (nonatomic, assign) U3DVector3 chestPos;
@property (nonatomic, assign) BOOL hasSkeleton;
@property (nonatomic, assign) BOOL didProbeSkeleton;
@property (nonatomic, assign) BOOL didProbeEntityMeta;
@property (nonatomic, assign) U3DSkeletonData skeleton;
@property (nonatomic, assign) uintptr_t cachedHealthComponentPtr;
@property (nonatomic, assign) uintptr_t cachedHealthComponentNativePtr;
@property (nonatomic, assign) uintptr_t cachedHealthComponentClassPtr;
@property (nonatomic, assign) size_t cachedHealthOffset;
@property (nonatomic, assign) BOOL cachedHealthIsInt;
@property (nonatomic, assign) uintptr_t cachedDeadFlagPtr;
@property (nonatomic, assign) uintptr_t cachedDeadFlagNativePtr;
@property (nonatomic, assign) uintptr_t cachedDeadFlagClassPtr;
@property (nonatomic, assign) size_t cachedDeadFlagOffset;
@property (nonatomic, assign) BOOL cachedDeadFlagInvert;
@end

@interface U3DFieldSnapshotItem : NSObject
@property (nonatomic, copy) NSString *componentName;
@property (nonatomic, assign) uintptr_t componentPtr;
@property (nonatomic, assign) uintptr_t componentNativePtr;
@property (nonatomic, assign) uintptr_t componentClassPtr;
@property (nonatomic, copy) NSString *fieldName;
@property (nonatomic, copy) NSString *typeName;
@property (nonatomic, assign) size_t offset;
@property (nonatomic, assign) BOOL isStatic;
@property (nonatomic, assign) uintptr_t rawFieldPtr;
@property (nonatomic, copy) NSString *formattedValue;
@property (nonatomic, assign) BOOL hasNumericValue;
@property (nonatomic, assign) double numericValue;
@property (nonatomic, assign) BOOL isEditable;
@end

/// 在主线程扫描当前 Unity 场景中激活的 GameObject（上限由 `maxCount` 控制）。
NSArray<U3DSceneObjectEntry *> *U3DProbeSceneObjectsOnMainThread(const U3DIL2CPPApi *api, NSUInteger maxCount);

/// 检查指定对象挂载的所有组件，并通过 vm_read_overwrite 安全读取实时字段值。
NSString *U3DInspectSceneObjectComponentsOnMainThread(const U3DIL2CPPApi *api, U3DSceneObjectEntry *entry);

/// 通过 il2cpp_field_static_get_value 读取指定类的实时静态字段值。
NSString *U3DFormatLiveStaticFields(const U3DIL2CPPApi *api, Il2CppClass *klass, NSString *fullName);

/// 格式化已发现场景对象的纯文本导出报告。
NSString *U3DBuildSceneReportText(NSArray<U3DSceneObjectEntry *> *objects);

/// 在主线程轻量采样已发现场景条目的实时坐标与骨骼位置（skipBoundsAndRoot=YES 时仅采样 bounds/位置/存活状态与骨骼）。
void U3DSampleSceneObjectPositionsOnMainThread(const U3DIL2CPPApi *api,
                                               NSArray<U3DSceneObjectEntry *> *entries,
                                               NSUInteger maxEntries);
void U3DSampleSceneObjectPositionsAndSkeletonOnMainThread(const U3DIL2CPPApi *api,
                                                          NSArray<U3DSceneObjectEntry *> *entries,
                                                          NSUInteger maxEntries,
                                                          BOOL sampleSkeleton);

/// 发现当前相机可见且带世界空间 Bounds 的 3D Renderer 实体（charactersOnly=YES 时优先 SkinnedMeshRenderer）。
NSArray<U3DSceneObjectEntry *> *U3DProbeVisibleRenderersOnMainThread(const U3DIL2CPPApi *api,
                                                                     BOOL charactersOnly,
                                                                     NSUInteger maxResults);
NSArray<U3DSceneObjectEntry *> *U3DProbeVisibleRenderersWithOptionsOnMainThread(const U3DIL2CPPApi *api,
                                                                                BOOL charactersOnly,
                                                                                BOOL includeSkeleton,
                                                                                NSUInteger maxResults);
NSArray<U3DSceneObjectEntry *> *U3DProbeVisibleRenderersIncrementalOnMainThread(const U3DIL2CPPApi *api,
                                                                                BOOL charactersOnly,
                                                                                BOOL includeSkeleton,
                                                                                NSUInteger maxResults,
                                                                                NSArray<U3DSceneObjectEntry *> * _Nullable previousEntries,
                                                                                double maxNewProbeBudgetMs,
                                                                                BOOL * _Nullable outHasPendingDiscovery);

/// 全局 Unity 调试控制（Time.timeScale 与 Transform.set_position）。
BOOL U3DGetTimeScaleOnMainThread(const U3DIL2CPPApi *api, float *outScale);
BOOL U3DSetTimeScaleOnMainThread(const U3DIL2CPPApi *api, float scale);
BOOL U3DSetTransformPositionOnMainThread(const U3DIL2CPPApi *api, uintptr_t managedTransformPtr, U3DVector3 pos);

/// 捕获结构化字段快照用于对比、写入与冻结调试。
NSArray<U3DFieldSnapshotItem *> *U3DCaptureSceneObjectFieldSnapshotOnMainThread(const U3DIL2CPPApi *api, U3DSceneObjectEntry *entry);
NSArray<U3DFieldSnapshotItem *> *U3DCaptureClassStaticFieldSnapshotOnMainThread(const U3DIL2CPPApi *api, Il2CppClass *klass);
BOOL U3DWriteFieldItemValueOnMainThread(const U3DIL2CPPApi *api,
                                        U3DFieldSnapshotItem *item,
                                        NSString *valueText,
                                        NSString * _Nullable * _Nullable outError);

/// 安全的 IL2CPP 方法枚举与 0 参数试调接口。
NSArray<NSDictionary *> *U3DListZeroArgMethodsForClass(const U3DIL2CPPApi *api, Il2CppClass *klass, BOOL staticOnly);
NSArray<NSDictionary *> *U3DListAllMethodsForClass(const U3DIL2CPPApi *api, Il2CppClass *klass, NSUInteger maxCount);
NSString *U3DInvokeZeroArgMethodOnMainThread(const U3DIL2CPPApi *api, uintptr_t instancePtr, const MethodInfo *method);

NS_ASSUME_NONNULL_END
