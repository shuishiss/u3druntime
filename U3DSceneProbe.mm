#import "U3DSceneProbe.h"
#include <algorithm>
#include <unordered_map>
#include <vector>
#include <errno.h>
#include <math.h>

int *U3DThreadAttachDepthPtr(void) {
    static __thread int sAttachDepth = 0;
    return &sAttachDepth;
}

@implementation U3DSceneObjectEntry
- (instancetype)init {
    self = [super init];
    if (self) {
        _teamId = -1;
    }
    return self;
}
@end

@implementation U3DFieldSnapshotItem
@end

static NSString *U3DFormatValueFromMemory(const U3DIL2CPPApi *api, const Il2CppType *ftype, NSString *typeName, uintptr_t addr) {
    if (addr < 0x10000) return @"<unreadable>";
    if ([typeName isEqualToString:@"System.Boolean"]) {
        uint8_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? (v ? @"true" : @"false") : @"?";
    }
    if ([typeName isEqualToString:@"System.Byte"]) {
        uint8_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%u", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.SByte"]) {
        int8_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%d", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.Int16"]) {
        int16_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%d", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.UInt16"]) {
        uint16_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%u", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.Char"]) {
        uint16_t v = 0;
        if (!U3DSafeReadMemory(addr, &v, sizeof(v))) return @"?";
        if (v >= 0x20 && v < 0x7F) {
            return [NSString stringWithFormat:@"'%c' (0x%04x)", (char)v, v];
        }
        return [NSString stringWithFormat:@"0x%04x", v];
    }
    if ([typeName isEqualToString:@"System.Int32"]) {
        int32_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%d", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.UInt32"]) {
        uint32_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%u", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.Int64"]) {
        int64_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%lld", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.UInt64"]) {
        uint64_t v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%llu", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.Single"]) {
        float v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%.4f", v] : @"?";
    }
    if ([typeName isEqualToString:@"System.Double"]) {
        double v = 0;
        return U3DSafeReadMemory(addr, &v, sizeof(v)) ? [NSString stringWithFormat:@"%.4f", v] : @"?";
    }
    if ([typeName isEqualToString:@"UnityEngine.Vector3"]) {
        U3DVector3 v = {0, 0, 0};
        return U3DSafeReadMemory(addr, &v, sizeof(v))
            ? [NSString stringWithFormat:@"(%.3f, %.3f, %.3f)", v.x, v.y, v.z]
            : @"?";
    }
    if ([typeName isEqualToString:@"UnityEngine.Vector2"]) {
        float v[2] = {0, 0};
        return U3DSafeReadMemory(addr, v, sizeof(v))
            ? [NSString stringWithFormat:@"(%.3f, %.3f)", v[0], v[1]]
            : @"?";
    }
    if ([typeName isEqualToString:@"UnityEngine.Vector4"] ||
        [typeName isEqualToString:@"UnityEngine.Quaternion"] ||
        [typeName isEqualToString:@"UnityEngine.Color"]) {
        float v[4] = {0, 0, 0, 0};
        return U3DSafeReadMemory(addr, v, sizeof(v))
            ? [NSString stringWithFormat:@"(%.3f, %.3f, %.3f, %.3f)", v[0], v[1], v[2], v[3]]
            : @"?";
    }
    if (api && ftype && api->class_from_type) {
        Il2CppClass *fCls = api->class_from_type(ftype);
        if (fCls) {
            if (api->class_is_enum && api->class_is_enum(fCls)) {
                int32_t ev = 0;
                return U3DSafeReadMemory(addr, &ev, sizeof(ev))
                    ? [NSString stringWithFormat:@"%d (enum 0x%x)", ev, (uint32_t)ev]
                    : @"?";
            }
            if (api->class_is_valuetype && api->class_is_valuetype(fCls) && api->class_value_size) {
                uint32_t align = 0;
                int32_t sz = api->class_value_size(fCls, &align);
                if (sz > 0 && sz != (int32_t)sizeof(uintptr_t)) {
                    if (sz == 4) {
                        int32_t v = 0;
                        return U3DSafeReadMemory(addr, &v, sizeof(v))
                            ? [NSString stringWithFormat:@"%d (0x%x)", v, (uint32_t)v]
                            : @"?";
                    }
                    return [NSString stringWithFormat:@"<struct %dB>", sz];
                }
            }
        }
    }
    if ([typeName isEqualToString:@"System.String"]) {
        uintptr_t p = 0;
        if (!U3DSafeReadMemory(addr, &p, sizeof(p))) return @"?";
        if (p == 0) return @"null";
        NSString *s = U3DReadIl2CppStringSafe(api, (Il2CppString *)p, 1024);
        return [NSString stringWithFormat:@"\"%@\" (0x%lx)", s, (unsigned long)p];
    }
    uintptr_t ptr = 0;
    if (!U3DSafeReadMemory(addr, &ptr, sizeof(ptr))) return @"?";
    return ptr == 0 ? @"null" : [NSString stringWithFormat:@"0x%lx", (unsigned long)ptr];
}

static void U3DCollectInstanceFieldsUpHierarchy(const U3DIL2CPPApi *api,
                                                Il2CppClass *klass,
                                                int maxFields,
                                                void (^callback)(Il2CppClass *ownerCls,
                                                                 FieldInfo *field,
                                                                 size_t offset,
                                                                 const char *fname,
                                                                 const Il2CppType *ftype,
                                                                 NSString *ftName)) {
    if (!api || !klass || !api->class_get_fields || !callback || maxFields <= 0) return;

    NSMutableSet<NSString *> *seenKeys = [NSMutableSet set];
    Il2CppClass *cur = klass;
    int emitted = 0;

    for (int depth = 0; depth < 16 && cur && (uintptr_t)cur >= 0x10000 && emitted < maxFields; depth++) {
        uintptr_t probe = 0;
        if (!U3DSafeReadMemory((uintptr_t)cur, &probe, sizeof(probe))) break;

        if (depth > 0 && api->class_get_namespace && api->class_get_name) {
            const char *ns = api->class_get_namespace(cur);
            const char *cn = api->class_get_name(cur);
            if (ns && cn) {
                if ((strcmp(ns, "UnityEngine") == 0 && strcmp(cn, "Object") == 0) ||
                    (strcmp(ns, "System") == 0 && strcmp(cn, "Object") == 0)) {
                    break;
                }
            }
        }

        void *fIter = NULL;
        FieldInfo *field = NULL;
        while ((field = api->class_get_fields(cur, &fIter)) != NULL && emitted < maxFields) {
            int fflags = api->field_get_flags ? api->field_get_flags(field) : 0;
            if ((fflags & (IL2CPP_FIELD_ATTR_STATIC | IL2CPP_FIELD_ATTR_LITERAL)) != 0) continue;

            const char *fname = api->field_get_name ? api->field_get_name(field) : "field";
            const char *safeFName = (fname && fname[0] != '\0') ? fname : "field";
            size_t foff = api->field_get_offset ? api->field_get_offset(field) : 0;
            if (foff > 0x100000) continue;

            NSString *dedupKey = [NSString stringWithFormat:@"%zu|%s", foff, safeFName];
            if ([seenKeys containsObject:dedupKey]) continue;
            [seenKeys addObject:dedupKey];

            const Il2CppType *ftype = api->field_get_type ? api->field_get_type(field) : NULL;
            NSString *ftName = U3DCopyTypeNameSafe(api, ftype);
            callback(cur, field, foff, safeFName, ftype, ftName);
            emitted++;
        }

        Il2CppClass *parent = api->class_get_parent ? api->class_get_parent(cur) : NULL;
        if (parent == cur) break;
        cur = parent;
    }
}

static size_t U3DFallbackSafeStaticTypeSize(NSString *typeName) {
    if ([typeName isEqualToString:@"System.Boolean"] ||
        [typeName isEqualToString:@"System.Byte"] ||
        [typeName isEqualToString:@"System.SByte"]) return 1;
    if ([typeName isEqualToString:@"System.Int16"] ||
        [typeName isEqualToString:@"System.UInt16"] ||
        [typeName isEqualToString:@"System.Char"]) return 2;
    if ([typeName isEqualToString:@"System.Int32"] ||
        [typeName isEqualToString:@"System.UInt32"] ||
        [typeName isEqualToString:@"System.Single"]) return 4;
    if ([typeName isEqualToString:@"System.Int64"] ||
        [typeName isEqualToString:@"System.UInt64"] ||
        [typeName isEqualToString:@"System.Double"] ||
        [typeName isEqualToString:@"System.IntPtr"] ||
        [typeName isEqualToString:@"System.UIntPtr"] ||
        [typeName isEqualToString:@"System.String"]) return sizeof(uintptr_t);
    if ([typeName isEqualToString:@"UnityEngine.Vector2"]) return 8;
    if ([typeName isEqualToString:@"UnityEngine.Vector3"]) return 12;
    if ([typeName isEqualToString:@"UnityEngine.Vector4"] ||
        [typeName isEqualToString:@"UnityEngine.Quaternion"] ||
        [typeName isEqualToString:@"UnityEngine.Color"]) return 16;
    return 0;
}

static size_t U3DResolveStaticFieldValueSize(const U3DIL2CPPApi *api, const Il2CppType *ftype, NSString *ftName, bool *outTooLarge) {
    if (outTooLarge) *outTooLarge = false;
    if (api && ftype && api->type_is_byref && api->type_is_byref(ftype)) {
        return sizeof(uintptr_t);
    }
    if (api && ftype && api->class_from_type) {
        Il2CppClass *fKlass = api->class_from_type(ftype);
        if (fKlass) {
            bool isVal = (api->class_is_valuetype && api->class_is_valuetype(fKlass));
            if (!isVal) {
                return sizeof(uintptr_t);
            }
            if (api->class_value_size) {
                uint32_t align = 0;
                int32_t sz = api->class_value_size(fKlass, &align);
                if (sz <= 0 || sz > 4096) {
                    if (outTooLarge) *outTooLarge = (sz > 4096);
                    return 0;
                }
                return (size_t)sz;
            }
        }
    }
    return U3DFallbackSafeStaticTypeSize(ftName);
}

NSArray<U3DSceneObjectEntry *> *U3DProbeSceneObjectsOnMainThread(const U3DIL2CPPApi *api, NSUInteger maxCount) {
    if (!api || !api->resolved || !api->runtime_invoke || !api->class_get_type || !api->type_get_object) {
        return @[];
    }

    bool didAttach = false;
    Il2CppThread *attachedThread = U3DAttachThreadIfNeeded(api, &didAttach);

    Il2CppClass *objCls = U3DFindClassByName(api, "UnityEngine", "Object");
    Il2CppClass *goCls = U3DFindClassByName(api, "UnityEngine", "GameObject");
    Il2CppClass *transCls = U3DFindClassByName(api, "UnityEngine", "Transform");
    if (!objCls || !goCls || !transCls) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        return @[];
    }

    size_t cachedOff = 0x10;
    if (api->class_get_field_from_name && api->field_get_offset) {
        FieldInfo *f = api->class_get_field_from_name(objCls, "m_CachedPtr");
        if (f) cachedOff = api->field_get_offset(f);
    }

    const Il2CppType *goType = api->class_get_type(goCls);
    Il2CppObject *sysGoType = goType ? api->type_get_object(goType) : NULL;
    if (!sysGoType) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        return @[];
    }

    Il2CppArray *arr = NULL;
    const char *find1Types[1] = { "System.Type" };
    const MethodInfo *mFind1 = U3DFindMethodWithParamNames(api, objCls, "FindObjectsOfType", 1, find1Types);
    if (mFind1) {
        void *args[1] = { sysGoType };
        arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mFind1, NULL, args);
    }
    if (!arr) {
        const char *find2Types[2] = { "System.Type", "System.Boolean" };
        const MethodInfo *mFind2 = U3DFindMethodWithParamNames(api, objCls, "FindObjectsOfType", 2, find2Types);
        if (mFind2) {
            uint8_t includeInactive = 0;
            void *args[2] = { sysGoType, &includeInactive };
            arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mFind2, NULL, args);
        }
    }
    if (!arr) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        return @[];
    }

    NSArray<NSValue *> *objs = U3DExtractObjectArraySafe(api, arr, maxCount > 0 ? maxCount : 1500);
    const MethodInfo *mName = api->class_get_method_from_name(objCls, "get_name", 0);
    const MethodInfo *mTag = api->class_get_method_from_name(goCls, "get_tag", 0);
    const MethodInfo *mLayer = api->class_get_method_from_name(goCls, "get_layer", 0);
    const MethodInfo *mActive = api->class_get_method_from_name(goCls, "get_activeInHierarchy", 0);
    const MethodInfo *mTrans = api->class_get_method_from_name(goCls, "get_transform", 0);
    const MethodInfo *mTransRoot = api->class_get_method_from_name(transCls, "get_root", 0);
    const MethodInfo *mPos = api->class_get_method_from_name(transCls, "get_position", 0);

    NSMutableArray<U3DSceneObjectEntry *> *results = [NSMutableArray arrayWithCapacity:objs.count];
    for (NSValue *v in objs) {
        Il2CppObject *go = (Il2CppObject *)v.pointerValue;
        if (!go) continue;
        uintptr_t nativePtr = 0;
        if (!U3DSafeReadMemory((uintptr_t)go + cachedOff, &nativePtr, sizeof(nativePtr)) || nativePtr < 0x10000) {
            continue;
        }

        U3DSceneObjectEntry *e = [[U3DSceneObjectEntry alloc] init];
        e.managedGameObjectPtr = (uintptr_t)go;
        e.nativeGameObjectPtr = nativePtr;

        Il2CppObject *nameStr = U3DInvokeObjectSafe(api, mName, go, NULL);
        e.name = nameStr ? U3DReadIl2CppStringSafe(api, (Il2CppString *)nameStr, 1024) : @"<unnamed>";
        if (e.name.length == 0) e.name = @"<unnamed>";

        Il2CppObject *tagStr = U3DInvokeObjectSafe(api, mTag, go, NULL);
        e.tag = tagStr ? U3DReadIl2CppStringSafe(api, (Il2CppString *)tagStr, 1024) : @"";

        int32_t layerVal = 0;
        if (U3DInvokeUnboxSafe(api, mLayer, go, NULL, &layerVal, sizeof(layerVal))) {
            e.layer = layerVal;
        }
        uint8_t activeVal = 1;
        if (U3DInvokeUnboxSafe(api, mActive, go, NULL, &activeVal, sizeof(activeVal))) {
            e.activeInHierarchy = (activeVal != 0);
        }

        Il2CppObject *tr = U3DInvokeObjectSafe(api, mTrans, go, NULL);
        if (tr) {
            e.managedTransformPtr = (uintptr_t)tr;
            uintptr_t trNative = 0;
            if (U3DSafeReadMemory((uintptr_t)tr + cachedOff, &trNative, sizeof(trNative)) && trNative >= 0x10000) {
                e.nativeTransformPtr = trNative;
            }
            if (mTransRoot) {
                Il2CppObject *rootTr = U3DInvokeObjectSafe(api, mTransRoot, tr, NULL);
                e.rootTransformPtr = (uintptr_t)rootTr;
            }
            U3DVector3 pos = {0, 0, 0};
            if (U3DInvokeUnboxSafe(api, mPos, tr, NULL, &pos, sizeof(pos))) {
                e.hasPosition = YES;
                e.position = pos;
            }
        }
        [results addObject:e];
    }

    U3DDetachThreadIfAttached(api, attachedThread, didAttach);

    [results sortUsingComparator:^NSComparisonResult(U3DSceneObjectEntry *a, U3DSceneObjectEntry *b) {
        if (a.activeInHierarchy != b.activeInHierarchy) {
            return a.activeInHierarchy ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return results;
}

NSString *U3DInspectSceneObjectComponentsOnMainThread(const U3DIL2CPPApi *api, U3DSceneObjectEntry *entry) {
    if (!api || !api->resolved || !entry || entry.managedGameObjectPtr < 0x10000) {
        return @"// 无法读取对象组件";
    }

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"// GameObject : %@\n", entry.name ?: @"<unnamed>"];
    [out appendFormat:@"// Tag / Layer: %@ | Layer %d | Active: %@\n",
                      entry.tag.length > 0 ? entry.tag : @"Untagged",
                      entry.layer,
                      entry.activeInHierarchy ? @"YES" : @"NO"];
    [out appendFormat:@"// Managed GO*: 0x%lx | Native*: 0x%lx\n",
                      (unsigned long)entry.managedGameObjectPtr,
                      (unsigned long)entry.nativeGameObjectPtr];
    if (entry.hasPosition) {
        [out appendFormat:@"// Position   : (%.4f, %.4f, %.4f)\n",
                          entry.position.x, entry.position.y, entry.position.z];
    }

    bool didAttach = false;
    Il2CppThread *attachedThread = U3DAttachThreadIfNeeded(api, &didAttach);

    Il2CppClass *objCls = U3DFindClassByName(api, "UnityEngine", "Object");
    Il2CppClass *goCls = U3DFindClassByName(api, "UnityEngine", "GameObject");
    Il2CppClass *compCls = U3DFindClassByName(api, "UnityEngine", "Component");
    if (!goCls || !compCls || !api->class_get_type || !api->type_get_object) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        [out appendString:@"\n// 缺少 Component 反射符号\n"];
        return out;
    }

    size_t cachedOff = 0x10;
    if (objCls && api->class_get_field_from_name && api->field_get_offset) {
        FieldInfo *f = api->class_get_field_from_name(objCls, "m_CachedPtr");
        if (f) cachedOff = api->field_get_offset(f);
    }

    uintptr_t liveKlassPtr = 0;
    uintptr_t liveNativePtr = 0;
    if (!U3DSafeReadMemory(entry.managedGameObjectPtr, &liveKlassPtr, sizeof(liveKlassPtr)) ||
        liveKlassPtr != (uintptr_t)goCls ||
        !U3DSafeReadMemory(entry.managedGameObjectPtr + cachedOff, &liveNativePtr, sizeof(liveNativePtr)) ||
        liveNativePtr < 0x10000 ||
        (entry.nativeGameObjectPtr >= 0x10000 && liveNativePtr != entry.nativeGameObjectPtr)) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        [out appendString:@"\n// 对象已被场景销毁或回收，请返回并点击「刷新场景」重新扫描\n"];
        return out;
    }

    const Il2CppType *compType = api->class_get_type(compCls);
    Il2CppObject *sysCompType = compType ? api->type_get_object(compType) : NULL;
    const MethodInfo *mGetComps = api->class_get_method_from_name(goCls, "GetComponents", 1);
    if (!sysCompType || !mGetComps) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        [out appendString:@"\n// 未找到 GameObject.GetComponents(Type)\n"];
        return out;
    }

    void *args[1] = { sysCompType };
    Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mGetComps, (Il2CppObject *)entry.managedGameObjectPtr, args);
    NSArray<NSValue *> *comps = U3DExtractObjectArraySafe(api, arr, 64);
    [out appendFormat:@"\n// Attached Components (%lu):\n\n", (unsigned long)comps.count];

    for (NSUInteger i = 0; i < comps.count; i++) {
        Il2CppObject *compObj = (Il2CppObject *)comps[i].pointerValue;
        uintptr_t compAddr = (uintptr_t)compObj;
        if (compAddr < 0x10000) continue;

        uintptr_t kPtr = 0;
        if (!U3DSafeReadMemory(compAddr, &kPtr, sizeof(kPtr)) || kPtr < 0x10000) continue;

        uintptr_t compNativePtr = 0;
        if (!U3DSafeReadMemory(compAddr + cachedOff, &compNativePtr, sizeof(compNativePtr)) || compNativePtr < 0x10000) {
            continue;
        }

        uintptr_t klassImageProbe = 0;
        if (!U3DSafeReadMemory(kPtr, &klassImageProbe, sizeof(klassImageProbe))) continue;

        Il2CppClass *klass = api->object_get_class ? api->object_get_class(compObj) : (Il2CppClass *)kPtr;
        if (!klass || (uintptr_t)klass < 0x10000) continue;

        const char *ns = api->class_get_namespace ? api->class_get_namespace(klass) : "";
        const char *cn = api->class_get_name ? api->class_get_name(klass) : "Component";
        const char *safeCN = (cn && cn[0] != '\0') ? cn : "Component";
        NSString *full = (ns && ns[0] != '\0')
            ? [NSString stringWithFormat:@"%s.%s", ns, safeCN]
            : ([NSString stringWithUTF8String:safeCN] ?: @"Component");

        [out appendFormat:@"[%lu] %@  @ 0x%lx\n", (unsigned long)i, full, (unsigned long)compObj];

        if (api->class_get_fields) {
            U3DCollectInstanceFieldsUpHierarchy(api, klass, 96, ^(__unused Il2CppClass *ownerCls,
                                                                 __unused FieldInfo *field,
                                                                 size_t foff,
                                                                 const char *fname,
                                                                 const Il2CppType *ftype,
                                                                 NSString *ftName) {
                NSString *valStr = U3DFormatValueFromMemory(api, ftype, ftName, compAddr + foff);
                [out appendFormat:@"    +0x%-4zx %-22s %-28s = %@\n",
                                  foff, ftName.UTF8String, fname, valStr];
            });
        }
        [out appendString:@"\n"];
    }

    U3DDetachThreadIfAttached(api, attachedThread, didAttach);
    return out;
}

NSString *U3DFormatLiveStaticFields(const U3DIL2CPPApi *api, Il2CppClass *klass, NSString *fullName) {
    if (!api || !api->resolved || !klass || (uintptr_t)klass < 0x10000 ||
        !api->class_get_fields || !api->field_static_get_value) {
        return @"// 当前环境缺少 il2cpp_field_static_get_value 符号";
    }
    uintptr_t klassProbe = 0;
    if (!U3DSafeReadMemory((uintptr_t)klass, &klassProbe, sizeof(klassProbe))) {
        return @"// 类元数据指针不可读";
    }
    if (api->class_is_generic && api->class_is_generic(klass)) {
        return [NSString stringWithFormat:@"// %@ 为开放泛型定义，无运行时 static_fields 实例存储\n", fullName ?: @"Class"];
    }

    bool didAttach = false;
    Il2CppThread *attachedThread = U3DAttachThreadIfNeeded(api, &didAttach);

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"// Live Static Fields of %@\n\n", fullName ?: @"Class"];

    void *fIter = NULL;
    FieldInfo *field = NULL;
    int count = 0;
    int iterGuard = 0;
    while ((field = api->class_get_fields(klass, &fIter)) != NULL && iterGuard < 8192) {
        iterGuard++;
        int fflags = api->field_get_flags ? api->field_get_flags(field) : 0;
        if ((fflags & IL2CPP_FIELD_ATTR_STATIC) == 0 || (fflags & IL2CPP_FIELD_ATTR_LITERAL) != 0) {
            continue;
        }
        const char *fname = api->field_get_name ? api->field_get_name(field) : "field";
        const Il2CppType *ftype = api->field_get_type ? api->field_get_type(field) : NULL;
        NSString *ftName = U3DCopyTypeNameSafe(api, ftype);
        size_t foff = api->field_get_offset ? api->field_get_offset(field) : 0;

        bool isTLS = (foff == (size_t)-1 || foff == (size_t)UINT32_MAX);
        NSString *offLabel = isTLS
            ? @"TLS   "
            : [NSString stringWithFormat:@"+0x%-4zx", foff];

        if (isTLS) {
            [out appendFormat:@"static %@  %-24s  %-28s = <TLS static, skipped>\n",
                              offLabel, ftName.UTF8String, (fname && fname[0] != '\0') ? fname : "field"];
            count++;
            continue;
        }

        bool tooLarge = false;
        size_t valueSize = U3DResolveStaticFieldValueSize(api, ftype, ftName, &tooLarge);
        if (valueSize == 0) {
            NSString *skipNote = tooLarge ? @"<struct >4KB, skipped>" : @"<value size unknown, skipped>";
            [out appendFormat:@"static %@  %-24s  %-28s = %@\n",
                              offLabel, ftName.UTF8String, (fname && fname[0] != '\0') ? fname : "field", skipNote];
            count++;
            continue;
        }

        std::vector<uint8_t> valBuf(std::max<size_t>(32, valueSize), 0);
        api->field_static_get_value(field, valBuf.data());

        NSString *valStr = U3DFormatValueFromMemory(api, ftype, ftName, (uintptr_t)valBuf.data());

        [out appendFormat:@"static %@  %-24s  %-28s = %@\n",
                          offLabel, ftName.UTF8String, (fname && fname[0] != '\0') ? fname : "field", valStr];
        count++;
    }

    U3DDetachThreadIfAttached(api, attachedThread, didAttach);

    if (count == 0) {
        [out appendString:@"// 该类无非常量 static 字段\n"];
    }
    return out;
}

NSString *U3DBuildSceneReportText(NSArray<U3DSceneObjectEntry *> *objects) {
    NSMutableString *s = [NSMutableString string];
    [s appendString:@"============================================================\n"];
    [s appendFormat:@"u3druntime — Active Scene GameObjects (%lu)\n", (unsigned long)objects.count];
    [s appendString:@"============================================================\n\n"];
    for (NSUInteger i = 0; i < objects.count; i++) {
        U3DSceneObjectEntry *e = objects[i];
        NSString *safeName = (e.name.length > 0) ? e.name : @"<unnamed>";
        NSString *safeTag = (e.tag.length > 0) ? e.tag : @"Untagged";
        [s appendFormat:@"[%3lu] %-32s | Tag: %-14s | L%2d | Active:%@ | GO:0x%lx",
                        (unsigned long)i,
                        safeName.UTF8String,
                        safeTag.UTF8String,
                        e.layer,
                        e.activeInHierarchy ? @"Y" : @"N",
                        (unsigned long)e.managedGameObjectPtr];
        if (e.hasPosition) {
            [s appendFormat:@" | Pos(%.3f, %.3f, %.3f)", e.position.x, e.position.y, e.position.z];
        }
        [s appendString:@"\n"];
    }
    return s;
}

static const MethodInfo *U3DFindMethodBySingleSystemType(const U3DIL2CPPApi *api, Il2CppClass *klass, const char *methodName) {
    const char *types[1] = { "System.Type" };
    return U3DFindMethodWithParamNames(api, klass, methodName, 1, types);
}

typedef struct U3DSceneMetaCache {
    uintptr_t moduleBase;
    size_t cachedOff;
    Il2CppClass *objCls;
    Il2CppClass *goCls;
    Il2CppClass *compCls;
    Il2CppClass *transCls;
    Il2CppClass *rendCls;
    Il2CppClass *skinnedRendCls;
    Il2CppClass *particleRendCls;
    Il2CppClass *trailRendCls;
    Il2CppClass *lineRendCls;
    Il2CppClass *colCls;
    Il2CppClass *animCls;
    Il2CppClass *timeCls;
    const MethodInfo *mFind1;
    const MethodInfo *mFind2;
    const MethodInfo *mGetCompSelf;
    const MethodInfo *mGetCompChild;
    const MethodInfo *mGetCompParent;
    const MethodInfo *mGetComps;
    const MethodInfo *mTrans;
    const MethodInfo *mTransRoot;
    const MethodInfo *mPos;
    const MethodInfo *mSetPos;
    const MethodInfo *mRendBounds;
    const MethodInfo *mRendEnabled;
    const MethodInfo *mRendVisible;
    const MethodInfo *mColBounds;
    const MethodInfo *mGetGO;
    const MethodInfo *mName;
    const MethodInfo *mLayer;
    const MethodInfo *mTag;
    const MethodInfo *mGetBoneTransform;
    const MethodInfo *mSkinnedGetBones;
    const MethodInfo *mSkinnedGetRootBone;
    const MethodInfo *mTransChildCount;
    const MethodInfo *mTransGetChild;
    const MethodInfo *mGetTimeScale;
    const MethodInfo *mSetTimeScale;
    Il2CppObject *sysRendType;
    Il2CppObject *sysSkinnedRendType;
    Il2CppObject *sysColType;
    Il2CppObject *sysAnimType;
    Il2CppObject *sysCompType;
    void (*icallGetPos)(Il2CppObject *self, U3DVector3 *outPos);
    void (*icallGetRendBounds)(Il2CppObject *self, U3DBounds *outBounds);
    void (*icallGetColBounds)(Il2CppObject *self, U3DBounds *outBounds);
} U3DSceneMetaCache;

static const U3DSceneMetaCache *U3DGetSceneMetaCache(const U3DIL2CPPApi *api) {
    static U3DSceneMetaCache c = {0};
    if (!api || !api->resolved) return NULL;
    if (c.moduleBase == api->moduleBase && c.goCls && c.objCls) {
        return &c;
    }
    memset(&c, 0, sizeof(c));
    c.moduleBase = api->moduleBase;
    c.objCls = U3DFindClassByName(api, "UnityEngine", "Object");
    c.goCls = U3DFindClassByName(api, "UnityEngine", "GameObject");
    c.compCls = U3DFindClassByName(api, "UnityEngine", "Component");
    c.transCls = U3DFindClassByName(api, "UnityEngine", "Transform");
    c.rendCls = U3DFindClassByName(api, "UnityEngine", "Renderer");
    c.skinnedRendCls = U3DFindClassByName(api, "UnityEngine", "SkinnedMeshRenderer");
    c.particleRendCls = U3DFindClassByName(api, "UnityEngine", "ParticleSystemRenderer");
    c.trailRendCls = U3DFindClassByName(api, "UnityEngine", "TrailRenderer");
    c.lineRendCls = U3DFindClassByName(api, "UnityEngine", "LineRenderer");
    c.colCls = U3DFindClassByName(api, "UnityEngine", "Collider");
    c.animCls = U3DFindClassByName(api, "UnityEngine", "Animator");
    c.timeCls = U3DFindClassByName(api, "UnityEngine", "Time");
    c.cachedOff = 0x10;
    if (c.objCls && api->class_get_field_from_name && api->field_get_offset) {
        FieldInfo *f = api->class_get_field_from_name(c.objCls, "m_CachedPtr");
        if (f) c.cachedOff = api->field_get_offset(f);
    }
    if (api->class_get_method_from_name) {
        if (c.objCls) {
            const char *find1Types[1] = { "System.Type" };
            const char *find2Types[2] = { "System.Type", "System.Boolean" };
            c.mFind1 = U3DFindMethodWithParamNames(api, c.objCls, "FindObjectsOfType", 1, find1Types);
            c.mFind2 = U3DFindMethodWithParamNames(api, c.objCls, "FindObjectsOfType", 2, find2Types);
            c.mName = api->class_get_method_from_name(c.objCls, "get_name", 0);
        }
        if (c.goCls) {
            c.mGetCompSelf = U3DFindMethodBySingleSystemType(api, c.goCls, "GetComponent");
            c.mGetCompChild = U3DFindMethodBySingleSystemType(api, c.goCls, "GetComponentInChildren");
            c.mGetCompParent = U3DFindMethodBySingleSystemType(api, c.goCls, "GetComponentInParent");
            c.mGetComps = U3DFindMethodBySingleSystemType(api, c.goCls, "GetComponents");
            c.mTrans = api->class_get_method_from_name(c.goCls, "get_transform", 0);
            c.mLayer = api->class_get_method_from_name(c.goCls, "get_layer", 0);
            c.mTag = api->class_get_method_from_name(c.goCls, "get_tag", 0);
        }
        if (c.compCls) {
            c.mGetGO = api->class_get_method_from_name(c.compCls, "get_gameObject", 0);
        }
        if (c.transCls) {
            c.mPos = api->class_get_method_from_name(c.transCls, "get_position", 0);
            c.mSetPos = api->class_get_method_from_name(c.transCls, "set_position", 1);
            c.mTransRoot = api->class_get_method_from_name(c.transCls, "get_root", 0);
            c.mTransChildCount = api->class_get_method_from_name(c.transCls, "get_childCount", 0);
            c.mTransGetChild = api->class_get_method_from_name(c.transCls, "GetChild", 1);
        }
        if (c.rendCls) {
            c.mRendBounds = api->class_get_method_from_name(c.rendCls, "get_bounds", 0);
            c.mRendEnabled = api->class_get_method_from_name(c.rendCls, "get_enabled", 0);
            c.mRendVisible = api->class_get_method_from_name(c.rendCls, "get_isVisible", 0);
        }
        if (c.skinnedRendCls) {
            c.mSkinnedGetBones = api->class_get_method_from_name(c.skinnedRendCls, "get_bones", 0);
            c.mSkinnedGetRootBone = api->class_get_method_from_name(c.skinnedRendCls, "get_rootBone", 0);
        }
        if (c.colCls) {
            c.mColBounds = api->class_get_method_from_name(c.colCls, "get_bounds", 0);
        }
        if (c.animCls) {
            c.mGetBoneTransform = api->class_get_method_from_name(c.animCls, "GetBoneTransform", 1);
        }
        if (c.timeCls) {
            c.mGetTimeScale = api->class_get_method_from_name(c.timeCls, "get_timeScale", 0);
            c.mSetTimeScale = api->class_get_method_from_name(c.timeCls, "set_timeScale", 1);
        }
    }
    if (api->class_get_type && api->type_get_object) {
        if (c.rendCls) c.sysRendType = api->type_get_object(api->class_get_type(c.rendCls));
        if (c.skinnedRendCls) c.sysSkinnedRendType = api->type_get_object(api->class_get_type(c.skinnedRendCls));
        if (c.colCls) c.sysColType = api->type_get_object(api->class_get_type(c.colCls));
        if (c.animCls) c.sysAnimType = api->type_get_object(api->class_get_type(c.animCls));
        if (c.compCls) c.sysCompType = api->type_get_object(api->class_get_type(c.compCls));
    }
    if (api->resolve_icall) {
        c.icallGetPos = (void (*)(Il2CppObject *, U3DVector3 *))api->resolve_icall("UnityEngine.Transform::get_position_Injected");
        c.icallGetRendBounds = (void (*)(Il2CppObject *, U3DBounds *))api->resolve_icall("UnityEngine.Renderer::get_bounds_Injected");
        c.icallGetColBounds = (void (*)(Il2CppObject *, U3DBounds *))api->resolve_icall("UnityEngine.Collider::get_bounds_Injected");
    }
    return &c;
}

static inline bool U3DReadTransformPosFast(const U3DIL2CPPApi *api,
                                           const U3DSceneMetaCache *mc,
                                           Il2CppObject *trObj,
                                           U3DVector3 *outPos) {
    if (!trObj || !outPos) return false;
    if (mc->icallGetPos) {
        mc->icallGetPos(trObj, outPos);
        return (!isnan(outPos->x) && !isnan(outPos->y) && !isnan(outPos->z));
    }
    if (mc->mPos) {
        return U3DInvokeUnboxSafe(api, mc->mPos, trObj, NULL, outPos, sizeof(*outPos));
    }
    return false;
}

static inline bool U3DReadBoundsFast(const U3DIL2CPPApi *api,
                                     const U3DSceneMetaCache *mc,
                                     BOOL isCollider,
                                     Il2CppObject *compObj,
                                     U3DBounds *outBounds) {
    if (!compObj || !outBounds) return false;
    void (*icallFn)(Il2CppObject *, U3DBounds *) = isCollider ? mc->icallGetColBounds : mc->icallGetRendBounds;
    if (icallFn) {
        U3DBounds tmp = {{0, 0, 0}, {0, 0, 0}};
        icallFn(compObj, &tmp);
        if (!isnan(tmp.center.x) && !isnan(tmp.extents.x) &&
            (fabsf(tmp.extents.x) + fabsf(tmp.extents.y) + fabsf(tmp.extents.z)) > 1e-4f) {
            *outBounds = tmp;
            return true;
        }
    }
    const MethodInfo *mBounds = isCollider ? mc->mColBounds : mc->mRendBounds;
    return (mBounds && U3DInvokeUnboxSafe(api, mBounds, compObj, NULL, outBounds, sizeof(*outBounds)));
}

static void U3DRefreshEntryBonePositions(const U3DIL2CPPApi *api,
                                         const U3DSceneMetaCache *mc,
                                         size_t cachedOff,
                                         U3DSceneObjectEntry *e,
                                         BOOL sampleSkeleton) {
    if (e.cachedHealthComponentPtr >= 0x10000) {
        Il2CppClass *hpCls = (Il2CppClass *)e.cachedHealthComponentClassPtr;
        if (U3DVerifyManagedObject(e.cachedHealthComponentPtr, hpCls, true, api, cachedOff, e.cachedHealthComponentNativePtr, NULL)) {
            if (e.cachedHealthIsInt) {
                int32_t hv = 0;
                if (U3DSafeReadMemory(e.cachedHealthComponentPtr + e.cachedHealthOffset, &hv, sizeof(hv)) && hv >= -100 && hv <= 1000000) {
                    e.hasHealth = YES;
                    e.healthValue = (float)hv;
                    if (hv <= 0) e.isDead = YES;
                    else if (e.cachedDeadFlagPtr < 0x10000) e.isDead = NO;
                }
            } else {
                float hv = 0.0f;
                if (U3DSafeReadMemory(e.cachedHealthComponentPtr + e.cachedHealthOffset, &hv, sizeof(hv)) && !isnan(hv) && hv >= -100.0f && hv <= 1000000.0f) {
                    e.hasHealth = YES;
                    e.healthValue = hv;
                    if (hv <= 0.0f) e.isDead = YES;
                    else if (e.cachedDeadFlagPtr < 0x10000) e.isDead = NO;
                }
            }
        } else {
            e.cachedHealthComponentPtr = 0;
            e.cachedHealthComponentNativePtr = 0;
            e.cachedHealthComponentClassPtr = 0;
        }
    }
    if (e.cachedDeadFlagPtr >= 0x10000) {
        Il2CppClass *deadCls = (Il2CppClass *)e.cachedDeadFlagClassPtr;
        if (U3DVerifyManagedObject(e.cachedDeadFlagPtr, deadCls, true, api, cachedOff, e.cachedDeadFlagNativePtr, NULL)) {
            uint8_t bv = 0;
            if (U3DSafeReadMemory(e.cachedDeadFlagPtr + e.cachedDeadFlagOffset, &bv, sizeof(bv))) {
                e.isDead = e.cachedDeadFlagInvert ? (bv == 0) : (bv != 0);
            }
        } else {
            e.cachedDeadFlagPtr = 0;
            e.cachedDeadFlagNativePtr = 0;
            e.cachedDeadFlagClassPtr = 0;
        }
    }

    if (e.cachedHeadTransformPtr >= 0x10000) {
        if (U3DVerifyManagedObject(e.cachedHeadTransformPtr, mc->transCls, true, api, cachedOff, e.cachedHeadTransformNativePtr, NULL)) {
            U3DVector3 hPos = {0, 0, 0};
            if (U3DReadTransformPosFast(api, mc, (Il2CppObject *)e.cachedHeadTransformPtr, &hPos)) {
                e.hasHeadPos = YES;
                e.headPos = hPos;
            }
        } else {
            e.cachedHeadTransformPtr = 0;
            e.cachedHeadTransformNativePtr = 0;
            e.hasHeadPos = NO;
        }
    }
    if (e.cachedChestTransformPtr >= 0x10000) {
        if (U3DVerifyManagedObject(e.cachedChestTransformPtr, mc->transCls, true, api, cachedOff, e.cachedChestTransformNativePtr, NULL)) {
            U3DVector3 cPos = {0, 0, 0};
            if (U3DReadTransformPosFast(api, mc, (Il2CppObject *)e.cachedChestTransformPtr, &cPos)) {
                e.hasChestPos = YES;
                e.chestPos = cPos;
            }
        } else {
            e.cachedChestTransformPtr = 0;
            e.cachedChestTransformNativePtr = 0;
            e.hasChestPos = NO;
        }
    }
    if (sampleSkeleton && e.hasSkeleton) {
        U3DSkeletonData skel = e.skeleton;
        uint8_t validCount = 0;
        for (int b = 0; b < U3D_SKELETON_BONE_COUNT; b++) {
            uintptr_t bPtr = skel.boneTransformPtrs[b];
            if (bPtr < 0x10000) {
                skel.boneValid[b] = 0;
                continue;
            }
            if (b == 10 && bPtr == e.cachedHeadTransformPtr && e.hasHeadPos) {
                skel.bonePositions[b] = e.headPos;
                skel.boneValid[b] = 1;
                validCount++;
                continue;
            }
            if (b == 8 && bPtr == e.cachedChestTransformPtr && e.hasChestPos) {
                skel.bonePositions[b] = e.chestPos;
                skel.boneValid[b] = 1;
                validCount++;
                continue;
            }
            if (U3DVerifyManagedObject(bPtr, mc->transCls, true, api, cachedOff, skel.boneNativePtrs[b], NULL)) {
                U3DVector3 bPos = {0, 0, 0};
                if (U3DReadTransformPosFast(api, mc, (Il2CppObject *)bPtr, &bPos)) {
                    skel.bonePositions[b] = bPos;
                    skel.boneValid[b] = 1;
                    validCount++;
                    continue;
                }
            }
            skel.boneTransformPtrs[b] = 0;
            skel.boneNativePtrs[b] = 0;
            skel.boneValid[b] = 0;
        }
        skel.validCount = validCount;
        e.skeleton = skel;
        if (validCount < 2) {
            e.hasSkeleton = NO;
        }
    }
}

void U3DSampleSceneObjectPositionsOnMainThread(const U3DIL2CPPApi *api,
                                               NSArray<U3DSceneObjectEntry *> *entries,
                                               NSUInteger maxEntries) {
    U3DSampleSceneObjectPositionsAndSkeletonOnMainThread(api, entries, maxEntries, NO);
}

static void U3DProbeEntityFactionAndHead(const U3DIL2CPPApi *api,
                                         const U3DSceneMetaCache *mc,
                                         Il2CppObject *rendObj,
                                         Il2CppObject *goObj,
                                         Il2CppObject *rootGoObj,
                                         U3DSceneObjectEntry *e,
                                         BOOL includeSkeleton);

void U3DSampleSceneObjectPositionsAndSkeletonOnMainThread(const U3DIL2CPPApi *api,
                                                          NSArray<U3DSceneObjectEntry *> *entries,
                                                          NSUInteger maxEntries,
                                                          BOOL sampleSkeleton) {
    if (!api || !api->resolved || !api->runtime_invoke || entries.count == 0) return;
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    if (!mc || !mc->goCls || !mc->mTrans || !mc->mPos) return;

    bool didAttach = false;
    Il2CppThread *attachedThread = U3DAttachThreadIfNeeded(api, &didAttach);

    size_t cachedOff = mc->cachedOff;
    Il2CppClass *goCls = mc->goCls;
    const MethodInfo *mTrans = mc->mTrans;
    const MethodInfo *mGetCompSelf = mc->mGetCompSelf;
    const MethodInfo *mGetCompChild = mc->mGetCompChild;
    const MethodInfo *mRendBounds = mc->mRendBounds;
    const MethodInfo *mColBounds = mc->mColBounds;
    Il2CppObject *sysRendType = mc->sysRendType;
    Il2CppObject *sysColType = mc->sysColType;

    NSUInteger limit = maxEntries > 0 ? MIN(maxEntries, entries.count) : MIN((NSUInteger)35, entries.count);
    __block NSUInteger lazyProbedCount = 0;
    NSMutableSet<NSNumber *> *lazyProbedRoots = [NSMutableSet set];
    const CFAbsoluteTime lazyStartTime = CFAbsoluteTimeGetCurrent();

    auto maybeLazyProbe = ^(U3DSceneObjectEntry *e) {
        if (lazyProbedCount >= 4) return;
        BOOL needEntityMeta = !e.didProbeEntityMeta;
        BOOL needSkeleton = (sampleSkeleton && !e.hasSkeleton && !e.didProbeSkeleton);
        if (!needEntityMeta && !needSkeleton) return;
        if ((CFAbsoluteTimeGetCurrent() - lazyStartTime) > 0.0020) return;

        NSNumber *rk = @((e.rootTransformPtr >= 0x10000) ? e.rootTransformPtr : e.managedGameObjectPtr);
        if ([lazyProbedRoots containsObject:rk]) {
            e.didProbeEntityMeta = YES;
            if (sampleSkeleton) e.didProbeSkeleton = YES;
            return;
        }
        [lazyProbedRoots addObject:rk];
        lazyProbedCount++;
        Il2CppObject *rootGoObj = (e.rootTransformPtr >= 0x10000 && mc->mGetGO)
            ? U3DInvokeObjectSafe(api, mc->mGetGO, (Il2CppObject *)e.rootTransformPtr, NULL)
            : NULL;
        U3DProbeEntityFactionAndHead(api, mc, NULL, (Il2CppObject *)e.managedGameObjectPtr, rootGoObj, e, sampleSkeleton);
    };

    for (NSUInteger i = 0; i < limit; i++) {
        U3DSceneObjectEntry *e = entries[i];
        if (!U3DVerifyManagedObject(e.managedGameObjectPtr, goCls, false, api, cachedOff, e.nativeGameObjectPtr, NULL)) {
            e.hasPosition = NO;
            e.hasBounds = NO;
            continue;
        }

        if (e.didResolveBoundsSource && e.cachedBoundsComponentPtr >= 0x10000) {
            Il2CppClass *expectedBoundsCls = (Il2CppClass *)e.cachedBoundsComponentClassPtr ?: (e.boundsComponentIsCollider ? mc->colCls : mc->rendCls);
            if (U3DVerifyManagedObject(e.cachedBoundsComponentPtr, expectedBoundsCls, true, api, cachedOff, e.cachedBoundsComponentNativePtr, NULL)) {
                U3DBounds b = {{0, 0, 0}, {0, 0, 0}};
                if (U3DReadBoundsFast(api, mc, e.boundsComponentIsCollider, (Il2CppObject *)e.cachedBoundsComponentPtr, &b) &&
                    b.extents.x > 0.01f && b.extents.x < 200.0f &&
                    b.extents.y > 0.01f && b.extents.y < 200.0f &&
                    b.extents.z > 0.01f && b.extents.z < 200.0f) {
                    e.hasBounds = YES;
                    e.worldBounds = b;
                    e.hasPosition = YES;
                    e.position = b.center;
                    maybeLazyProbe(e);
                    U3DRefreshEntryBonePositions(api, mc, cachedOff, e, sampleSkeleton);
                    continue;
                }
            }
            e.cachedBoundsComponentPtr = 0;
            e.cachedBoundsComponentNativePtr = 0;
            e.cachedBoundsComponentClassPtr = 0;
        }

        uintptr_t trAddr = e.managedTransformPtr;
        if (trAddr < 0x10000) {
            Il2CppObject *trObj = U3DInvokeObjectSafe(api, mTrans, (Il2CppObject *)e.managedGameObjectPtr, NULL);
            trAddr = (uintptr_t)trObj;
            uintptr_t trNative = 0;
            if (U3DVerifyManagedObject(trAddr, mc->transCls, true, api, cachedOff, 0, &trNative)) {
                e.managedTransformPtr = trAddr;
                e.nativeTransformPtr = trNative;
            } else {
                trAddr = 0;
            }
        } else {
            uintptr_t trNative = 0;
            if (!U3DVerifyManagedObject(trAddr, mc->transCls, true, api, cachedOff, e.nativeTransformPtr, &trNative)) {
                trAddr = 0;
                e.managedTransformPtr = 0;
                e.nativeTransformPtr = 0;
            } else if (e.nativeTransformPtr == 0) {
                e.nativeTransformPtr = trNative;
            }
        }
        if (trAddr < 0x10000) {
            e.hasPosition = NO;
            e.hasBounds = NO;
            continue;
        }
        U3DVector3 pos = {0, 0, 0};
        if (U3DReadTransformPosFast(api, mc, (Il2CppObject *)trAddr, &pos)) {
            e.hasPosition = YES;
            e.position = pos;
        }

        if (!e.didResolveBoundsSource && (mGetCompSelf || mGetCompChild)) {
            e.didResolveBoundsSource = YES;
            const MethodInfo *lookupMethods[2] = { mGetCompSelf, mGetCompChild };
            for (int pass = 0; pass < 2 && e.cachedBoundsComponentPtr == 0; pass++) {
                const MethodInfo *mLookup = lookupMethods[pass];
                if (!mLookup) continue;
                if (sysColType && mColBounds) {
                    void *args[1] = { sysColType };
                    Il2CppObject *colObj = U3DInvokeObjectSafe(api, mLookup, (Il2CppObject *)e.managedGameObjectPtr, args);
                    uintptr_t colPtr = (uintptr_t)colObj;
                    uintptr_t colNative = 0;
                    if (U3DVerifyManagedObject(colPtr, mc->colCls, true, api, cachedOff, 0, &colNative)) {
                        e.cachedBoundsComponentPtr = colPtr;
                        e.cachedBoundsComponentNativePtr = colNative;
                        e.cachedBoundsComponentClassPtr = (uintptr_t)(api->object_get_class ? api->object_get_class(colObj) : mc->colCls);
                        e.boundsComponentIsCollider = YES;
                        break;
                    }
                }
                if (sysRendType && mRendBounds) {
                    void *args[1] = { sysRendType };
                    Il2CppObject *rendObj = U3DInvokeObjectSafe(api, mLookup, (Il2CppObject *)e.managedGameObjectPtr, args);
                    uintptr_t rendPtr = (uintptr_t)rendObj;
                    uintptr_t rendNative = 0;
                    if (U3DVerifyManagedObject(rendPtr, mc->rendCls, true, api, cachedOff, 0, &rendNative)) {
                        e.cachedBoundsComponentPtr = rendPtr;
                        e.cachedBoundsComponentNativePtr = rendNative;
                        e.cachedBoundsComponentClassPtr = (uintptr_t)(api->object_get_class ? api->object_get_class(rendObj) : mc->rendCls);
                        e.boundsComponentIsCollider = NO;
                        break;
                    }
                }
            }
        }

        e.hasBounds = NO;
        if (e.cachedBoundsComponentPtr >= 0x10000) {
            Il2CppClass *expectedBoundsCls = (Il2CppClass *)e.cachedBoundsComponentClassPtr ?: (e.boundsComponentIsCollider ? mc->colCls : mc->rendCls);
            if (U3DVerifyManagedObject(e.cachedBoundsComponentPtr, expectedBoundsCls, true, api, cachedOff, e.cachedBoundsComponentNativePtr, NULL)) {
                U3DBounds b = {{0, 0, 0}, {0, 0, 0}};
                if (U3DReadBoundsFast(api, mc, e.boundsComponentIsCollider, (Il2CppObject *)e.cachedBoundsComponentPtr, &b)) {
                    if (b.extents.x > 0.01f && b.extents.x < 200.0f &&
                        b.extents.y > 0.01f && b.extents.y < 200.0f &&
                        b.extents.z > 0.01f && b.extents.z < 200.0f) {
                        e.hasBounds = YES;
                        e.worldBounds = b;
                    }
                }
            } else {
                e.cachedBoundsComponentPtr = 0;
                e.cachedBoundsComponentNativePtr = 0;
                e.cachedBoundsComponentClassPtr = 0;
            }
        }

        maybeLazyProbe(e);
        U3DRefreshEntryBonePositions(api, mc, cachedOff, e, sampleSkeleton);
    }

    U3DDetachThreadIfAttached(api, attachedThread, didAttach);
}

static int U3DDetectBoneSide(NSString *low) {
    if ([low containsString:@"left"]) return -1;
    if ([low containsString:@"right"]) return 1;

    NSArray<NSString *> *leftMidTokens = @[@"_l_", @".l.", @"-l-", @" l ", @"(l)", @"[l]"];
    for (NSString *tok in leftMidTokens) {
        if ([low containsString:tok]) return -1;
    }
    NSArray<NSString *> *rightMidTokens = @[@"_r_", @".r.", @"-r-", @" r ", @"(r)", @"[r]"];
    for (NSString *tok in rightMidTokens) {
        if ([low containsString:tok]) return 1;
    }

    NSArray<NSString *> *leftTokens = @[@"_l", @".l", @"-l", @" l", @"l_", @"l.", @"l-", @"l "];
    for (NSString *tok in leftTokens) {
        if ([tok hasSuffix:@"_"] || [tok hasSuffix:@"."] || [tok hasSuffix:@"-"] || [tok hasSuffix:@" "]) {
            if ([low hasPrefix:tok]) return -1;
        } else {
            if ([low hasSuffix:tok] || [low containsString:[tok stringByAppendingString:@"_"]] ||
                [low containsString:[tok stringByAppendingString:@"."]] || [low containsString:[tok stringByAppendingString:@" "]] ||
                [low containsString:[tok stringByAppendingString:@"-"]]) {
                return -1;
            }
        }
    }
    NSArray<NSString *> *rightTokens = @[@"_r", @".r", @"-r", @" r", @"r_", @"r.", @"r-", @"r "];
    for (NSString *tok in rightTokens) {
        if ([tok hasSuffix:@"_"] || [tok hasSuffix:@"."] || [tok hasSuffix:@"-"] || [tok hasSuffix:@" "]) {
            if ([low hasPrefix:tok]) return 1;
        } else {
            if ([low hasSuffix:tok] || [low containsString:[tok stringByAppendingString:@"_"]] ||
                [low containsString:[tok stringByAppendingString:@"."]] || [low containsString:[tok stringByAppendingString:@" "]] ||
                [low containsString:[tok stringByAppendingString:@"-"]]) {
                return 1;
            }
        }
    }
    if ([low hasPrefix:@"lhand"] || [low hasPrefix:@"larm"] || [low hasPrefix:@"lforearm"] ||
        [low hasPrefix:@"lupperarm"] || [low hasPrefix:@"lthigh"] || [low hasPrefix:@"lcalf"] ||
        [low hasPrefix:@"lfoot"] || [low hasPrefix:@"lupleg"] || [low hasPrefix:@"llowleg"] ||
        [low hasSuffix:@"arml"] || [low hasSuffix:@"handl"] || [low hasSuffix:@"legl"] || [low hasSuffix:@"footl"] ||
        [low containsString:@"bip001 l "] || [low containsString:@"bip01 l "]) {
        return -1;
    }
    if ([low hasPrefix:@"rhand"] || [low hasPrefix:@"rarm"] || [low hasPrefix:@"rforearm"] ||
        [low hasPrefix:@"rupperarm"] || [low hasPrefix:@"rthigh"] || [low hasPrefix:@"rcalf"] ||
        [low hasPrefix:@"rfoot"] || [low hasPrefix:@"rupleg"] || [low hasPrefix:@"rlowleg"] ||
        [low hasSuffix:@"armr"] || [low hasSuffix:@"handr"] || [low hasSuffix:@"legr"] || [low hasSuffix:@"footr"] ||
        [low containsString:@"bip001 r "] || [low containsString:@"bip01 r "]) {
        return 1;
    }
    return 0;
}

static int U3DClassifyBoneSlotByName(NSString *rawName, int *outPriority) {
    if (outPriority) *outPriority = 0;
    if (rawName.length == 0) return -1;
    NSString *low = [rawName lowercaseString];

    if ([low containsString:@"finger"] || [low containsString:@"thumb"] || [low containsString:@"index"] ||
        [low containsString:@"middle"] || [low containsString:@"ring"] || [low containsString:@"pinky"] ||
        [low containsString:@"toe"] || [low containsString:@"nub"] || [low containsString:@"twist"] ||
        [low containsString:@"roll"] || [low containsString:@"_ik"] || [low containsString:@"ik_"] ||
        [low containsString:@"socket"] || [low containsString:@"weapon"] || [low containsString:@"gun"] ||
        [low containsString:@"attach"] || [low containsString:@"hair"] || [low containsString:@"cloth"] ||
        [low containsString:@"cape"] || [low containsString:@"skirt"] || [low containsString:@"jaw"] ||
        [low containsString:@"eye"]) {
        return -1;
    }

    int side = U3DDetectBoneSide(low);

    if (side == 0) {
        if ([low containsString:@"head"] && ![low containsString:@"headset"] && ![low containsString:@"headband"] && ![low containsString:@"headlight"]) {
            if (outPriority) *outPriority = [low isEqualToString:@"head"] ? 3 : 2;
            return 10;
        }
        if ([low containsString:@"neck"]) {
            if (outPriority) *outPriority = 2;
            return 9;
        }
        if ([low containsString:@"upperchest"] || [low containsString:@"chest"] || [low containsString:@"thorax"] ||
            [low containsString:@"torso"] || [low containsString:@"upperbody"] || [low containsString:@"upper_body"] ||
            [low containsString:@"spine2"] || [low containsString:@"spine_02"] || [low containsString:@"spine02"] ||
            [low containsString:@"spine_2"] || [low containsString:@"spine 2"]) {
            if (outPriority) *outPriority = ([low containsString:@"chest"] || [low containsString:@"torso"]) ? 3 : 2;
            return 8;
        }
        if ([low isEqualToString:@"body"] || [low containsString:@"body_mesh"] || [low containsString:@"bodymesh"]) {
            if (outPriority) *outPriority = 1;
            return 8;
        }
        if ([low containsString:@"spine1"] || [low containsString:@"spine_01"] || [low containsString:@"spine01"] ||
            [low containsString:@"spine"] || [low containsString:@"abdomen"] || [low containsString:@"stomach"] || [low containsString:@"waist"]) {
            if (outPriority) *outPriority = [low containsString:@"spine1"] ? 2 : 1;
            return 7;
        }
        if ([low containsString:@"hips"] || [low containsString:@"pelvis"] || [low containsString:@"crotch"] ||
            [low containsString:@"lowerbody"] || [low containsString:@"lower_body"] ||
            [low isEqualToString:@"hip"] || [low isEqualToString:@"bip001"] || [low isEqualToString:@"bip01"]) {
            if (outPriority) *outPriority = 2;
            return 0;
        }
        return -1;
    }

    if ([low containsString:@"hand"] || [low containsString:@"wrist"]) {
        if (outPriority) *outPriority = 2;
        return (side < 0) ? 15 : 16;
    }
    if ([low containsString:@"forearm"] || [low containsString:@"lowerarm"] || [low containsString:@"lower_arm"] ||
        [low containsString:@"lowarm"] || [low containsString:@"elbow"]) {
        if (outPriority) *outPriority = 2;
        return (side < 0) ? 13 : 14;
    }
    if ([low containsString:@"upperarm"] || [low containsString:@"upper_arm"] || [low containsString:@"uparm"] ||
        [low containsString:@"bicep"] || [low containsString:@"arm"]) {
        if (outPriority) *outPriority = [low containsString:@"upper"] ? 3 : 2;
        return (side < 0) ? 11 : 12;
    }
    if ([low containsString:@"shoulder"] || [low containsString:@"clavicle"] || [low containsString:@"deltoid"]) {
        if (outPriority) *outPriority = 1;
        return (side < 0) ? 11 : 12;
    }
    if ([low containsString:@"foot"] || [low containsString:@"ankle"]) {
        if (outPriority) *outPriority = 2;
        return (side < 0) ? 5 : 6;
    }
    if ([low containsString:@"thigh"] || [low containsString:@"upperleg"] || [low containsString:@"upper_leg"] ||
        [low containsString:@"upleg"] || [low containsString:@"hip"]) {
        if (outPriority) *outPriority = 2;
        return (side < 0) ? 1 : 2;
    }
    if ([low containsString:@"calf"] || [low containsString:@"shin"] || [low containsString:@"lowerleg"] ||
        [low containsString:@"lower_leg"] || [low containsString:@"lowleg"] || [low containsString:@"knee"] ||
        [low containsString:@"leg"]) {
        if (outPriority) *outPriority = [low containsString:@"leg"] ? 1 : 2;
        return (side < 0) ? 3 : 4;
    }
    return -1;
}

static void U3DCollectRootBoneTree(const U3DIL2CPPApi *api,
                                   const U3DSceneMetaCache *mc,
                                   Il2CppObject *trObj,
                                   NSMutableArray<NSValue *> *outTransforms,
                                   int depth) {
    if (!trObj || (uintptr_t)trObj < 0x10000 || outTransforms.count >= 96 || depth > 14) return;
    if (!U3DVerifyManagedObject((uintptr_t)trObj, mc->transCls, true, api, mc->cachedOff, 0, NULL)) return;
    [outTransforms addObject:[NSValue valueWithPointer:trObj]];
    if (!mc->mTransChildCount || !mc->mTransGetChild) return;

    int32_t childCount = 0;
    if (!U3DInvokeUnboxSafe(api, mc->mTransChildCount, trObj, NULL, &childCount, sizeof(childCount)) || childCount <= 0) {
        return;
    }
    if (childCount > 32) childCount = 32;
    for (int32_t i = 0; i < childCount && outTransforms.count < 96; i++) {
        void *args[1] = { &i };
        Il2CppObject *ch = U3DInvokeObjectSafe(api, mc->mTransGetChild, trObj, args);
        if (ch) {
            U3DCollectRootBoneTree(api, mc, ch, outTransforms, depth + 1);
        }
    }
}

static void U3DProbeSkeletonFromSkinnedRenderer(const U3DIL2CPPApi *api,
                                                const U3DSceneMetaCache *mc,
                                                Il2CppObject *rendObj,
                                                Il2CppObject *goObj,
                                                Il2CppObject *rootGoObj,
                                                U3DSceneObjectEntry *e,
                                                BOOL includeFullSkeleton) {
    if (!mc->skinnedRendCls || !mc->mName) return;

    Il2CppObject *skinnedObj = NULL;
    if (rendObj && U3DVerifyManagedObject((uintptr_t)rendObj, mc->skinnedRendCls, true, api, mc->cachedOff, 0, NULL)) {
        skinnedObj = rendObj;
    } else if (mc->sysSkinnedRendType) {
        if (mc->mGetCompSelf && goObj) {
            void *args[1] = { mc->sysSkinnedRendType };
            skinnedObj = U3DInvokeObjectSafe(api, mc->mGetCompSelf, goObj, args);
        }
        if (!skinnedObj && mc->mGetCompChild && rootGoObj) {
            void *args[1] = { mc->sysSkinnedRendType };
            skinnedObj = U3DInvokeObjectSafe(api, mc->mGetCompChild, rootGoObj, args);
        }
        if (skinnedObj && !U3DVerifyManagedObject((uintptr_t)skinnedObj, mc->skinnedRendCls, true, api, mc->cachedOff, 0, NULL)) {
            skinnedObj = NULL;
        }
    }
    if (!skinnedObj) return;

    NSArray<NSValue *> *boneTransforms = nil;
    if (mc->mSkinnedGetBones) {
        Il2CppArray *bonesArr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mSkinnedGetBones, skinnedObj, NULL);
        boneTransforms = U3DExtractObjectArraySafe(api, bonesArr, 96);
    }
    if (boneTransforms.count == 0 && mc->mSkinnedGetRootBone) {
        Il2CppObject *rootBone = U3DInvokeObjectSafe(api, mc->mSkinnedGetRootBone, skinnedObj, NULL);
        if (rootBone) {
            NSMutableArray<NSValue *> *collected = [NSMutableArray array];
            U3DCollectRootBoneTree(api, mc, rootBone, collected, 0);
            boneTransforms = collected;
        }
    }
    if (boneTransforms.count == 0) return;

    U3DSkeletonData skel;
    memset(&skel, 0, sizeof(skel));
    int bestPriority[U3D_SKELETON_BONE_COUNT] = {0};

    for (NSValue *bv in boneTransforms) {
        Il2CppObject *bTr = (Il2CppObject *)bv.pointerValue;
        uintptr_t bPtr = (uintptr_t)bTr;
        uintptr_t bNative = 0;
        if (!U3DVerifyManagedObject(bPtr, mc->transCls, true, api, mc->cachedOff, 0, &bNative)) continue;
        Il2CppObject *nameStr = U3DInvokeObjectSafe(api, mc->mName, bTr, NULL);
        if (!nameStr) continue;
        NSString *bName = U3DReadIl2CppStringSafe(api, (Il2CppString *)nameStr, 128);
        int prio = 0;
        int slot = U3DClassifyBoneSlotByName(bName, &prio);
        if (slot < 0 || slot >= U3D_SKELETON_BONE_COUNT) continue;
        if (!includeFullSkeleton && slot != 10 && slot != 8 && slot != 7) continue;

        if (skel.boneTransformPtrs[slot] == 0 || prio > bestPriority[slot]) {
            U3DVector3 pos = {0, 0, 0};
            if (U3DReadTransformPosFast(api, mc, bTr, &pos)) {
                skel.boneTransformPtrs[slot] = bPtr;
                skel.boneNativePtrs[slot] = bNative;
                skel.bonePositions[slot] = pos;
                skel.boneValid[slot] = 1;
                bestPriority[slot] = prio;
            }
        }
    }

    if (skel.boneValid[10] && !e.hasHeadPos) {
        e.cachedHeadTransformPtr = skel.boneTransformPtrs[10];
        e.cachedHeadTransformNativePtr = skel.boneNativePtrs[10];
        e.hasHeadPos = YES;
        e.headPos = skel.bonePositions[10];
        e.isNPC = YES;
    }
    int chestSlot = skel.boneValid[8] ? 8 : (skel.boneValid[7] ? 7 : -1);
    if (chestSlot >= 0 && !e.hasChestPos) {
        e.cachedChestTransformPtr = skel.boneTransformPtrs[chestSlot];
        e.cachedChestTransformNativePtr = skel.boneNativePtrs[chestSlot];
        e.hasChestPos = YES;
        e.chestPos = skel.bonePositions[chestSlot];
        e.isNPC = YES;
    }

    if (includeFullSkeleton) {
        uint8_t validCount = 0;
        for (int i = 0; i < U3D_SKELETON_BONE_COUNT; i++) {
            if (skel.boneValid[i]) validCount++;
        }
        if (validCount >= 2) {
            skel.validCount = validCount;
            e.hasSkeleton = YES;
            e.skeleton = skel;
            e.isNPC = YES;
        }
    }
}

static void U3DProbeSkeletonFromRootHierarchy(const U3DIL2CPPApi *api,
                                              const U3DSceneMetaCache *mc,
                                              Il2CppObject *rootTrObj,
                                              U3DSceneObjectEntry *e,
                                              BOOL includeFullSkeleton) {
    if (!api || !mc || !rootTrObj || !mc->transCls || !mc->mName || !mc->mTransChildCount || !mc->mTransGetChild) return;
    if (!U3DVerifyManagedObject((uintptr_t)rootTrObj, mc->transCls, true, api, mc->cachedOff, 0, NULL)) return;

    NSMutableArray<NSValue *> *collected = [NSMutableArray arrayWithCapacity:64];
    U3DCollectRootBoneTree(api, mc, rootTrObj, collected, 0);
    if (collected.count <= 1) return;

    U3DSkeletonData skel;
    memset(&skel, 0, sizeof(skel));
    int bestPriority[U3D_SKELETON_BONE_COUNT] = {0};

    for (NSValue *bv in collected) {
        Il2CppObject *bTr = (Il2CppObject *)bv.pointerValue;
        if (bTr == rootTrObj) continue;
        uintptr_t bPtr = (uintptr_t)bTr;
        uintptr_t bNative = 0;
        if (!U3DVerifyManagedObject(bPtr, mc->transCls, true, api, mc->cachedOff, 0, &bNative)) continue;
        Il2CppObject *nameStr = U3DInvokeObjectSafe(api, mc->mName, bTr, NULL);
        if (!nameStr) continue;
        NSString *bName = U3DReadIl2CppStringSafe(api, (Il2CppString *)nameStr, 128);
        int prio = 0;
        int slot = U3DClassifyBoneSlotByName(bName, &prio);
        if (slot < 0 || slot >= U3D_SKELETON_BONE_COUNT) continue;
        if (!includeFullSkeleton && slot != 10 && slot != 8 && slot != 7) continue;

        if (skel.boneTransformPtrs[slot] == 0 || prio > bestPriority[slot]) {
            U3DVector3 pos = {0, 0, 0};
            if (U3DReadTransformPosFast(api, mc, bTr, &pos)) {
                skel.boneTransformPtrs[slot] = bPtr;
                skel.boneNativePtrs[slot] = bNative;
                skel.bonePositions[slot] = pos;
                skel.boneValid[slot] = 1;
                bestPriority[slot] = prio;
            }
        }
    }

    if (skel.boneValid[10] && !e.hasHeadPos) {
        e.cachedHeadTransformPtr = skel.boneTransformPtrs[10];
        e.cachedHeadTransformNativePtr = skel.boneNativePtrs[10];
        e.hasHeadPos = YES;
        e.headPos = skel.bonePositions[10];
        e.isNPC = YES;
    }
    int chestSlot = skel.boneValid[8] ? 8 : (skel.boneValid[7] ? 7 : -1);
    if (chestSlot >= 0 && !e.hasChestPos) {
        e.cachedChestTransformPtr = skel.boneTransformPtrs[chestSlot];
        e.cachedChestTransformNativePtr = skel.boneNativePtrs[chestSlot];
        e.hasChestPos = YES;
        e.chestPos = skel.bonePositions[chestSlot];
        e.isNPC = YES;
    }
    if (includeFullSkeleton) {
        uint8_t validCount = 0;
        for (int i = 0; i < U3D_SKELETON_BONE_COUNT; i++) {
            if (skel.boneValid[i]) validCount++;
        }
        if (validCount >= 2) {
            skel.validCount = validCount;
            e.hasSkeleton = YES;
            e.skeleton = skel;
            e.isNPC = YES;
        }
    }
}

static void U3DProbeEntityFactionAndHead(const U3DIL2CPPApi *api,
                                         const U3DSceneMetaCache *mc,
                                         Il2CppObject *rendObj,
                                         Il2CppObject *goObj,
                                         Il2CppObject *rootGoObj,
                                         U3DSceneObjectEntry *e,
                                         BOOL includeSkeleton) {
    NSString *lowerTag = [e.tag lowercaseString] ?: @"";
    NSString *lowerName = [e.name lowercaseString] ?: @"";
    NSString *rootName = @"";
    if (rootGoObj && rootGoObj != goObj && mc->mName) {
        Il2CppObject *rn = U3DInvokeObjectSafe(api, mc->mName, rootGoObj, NULL);
        if (rn) rootName = [U3DReadIl2CppStringSafe(api, (Il2CppString *)rn, 256) lowercaseString] ?: @"";
    }
    NSString *combined = [NSString stringWithFormat:@"%@ %@ %@", lowerTag, lowerName, rootName];

    if ([combined containsString:@"enemy"] ||
        [combined containsString:@"bot"] ||
        [combined containsString:@"zombie"] ||
        [combined containsString:@"monster"] ||
        [combined containsString:@"hostile"] ||
        [combined containsString:@"terrorist"] ||
        [combined containsString:@"redteam"] ||
        [combined containsString:@"badguy"] ||
        [combined containsString:@"mob"] ||
        [combined containsString:@"boss"] ||
        [combined containsString:@"bandit"] ||
        [combined containsString:@"raider"] ||
        [combined containsString:@"scav"] ||
        [combined containsString:@"creep"] ||
        [combined containsString:@"minion"]) {
        e.entityFaction = 2;
        e.isNPC = YES;
    } else if ([combined containsString:@"ally"] ||
               [combined containsString:@"friendly"] ||
               [combined containsString:@"teammate"] ||
               [combined containsString:@"friend"] ||
               [combined containsString:@"blueteam"]) {
        e.entityFaction = 1;
        e.isNPC = YES;
    } else if ([combined containsString:@"npc"] ||
               [combined containsString:@"villager"] ||
               [combined containsString:@"merchant"] ||
               [combined containsString:@"vendor"] ||
               [combined containsString:@"shopkeeper"] ||
               [combined containsString:@"guard"] ||
               [combined containsString:@"soldier"] ||
               [combined containsString:@"civilian"] ||
               [combined containsString:@"citizen"] ||
               [combined containsString:@"quest"] ||
               [combined containsString:@"humanoid"] ||
               [combined containsString:@"ai_"] ||
               [combined containsString:@"_ai"]) {
        e.isNPC = YES;
    }
    if ([combined containsString:@"team1"] || [combined containsString:@"team_1"] || [combined containsString:@"teama"] ||
        [combined containsString:@"camp1"] || [combined containsString:@"faction1"] || [combined containsString:@"blueteam"]) {
        if (e.teamId < 0) e.teamId = 1;
    } else if ([combined containsString:@"team2"] || [combined containsString:@"team_2"] || [combined containsString:@"teamb"] ||
               [combined containsString:@"camp2"] || [combined containsString:@"faction2"] || [combined containsString:@"redteam"]) {
        if (e.teamId < 0) e.teamId = 2;
    } else if ([combined containsString:@"defender"] || [combined containsString:@"守卫"] || [combined containsString:@"保卫"]) {
        if (e.teamId < 0) e.teamId = 1;
    } else if ([combined containsString:@"attacker"] || [combined containsString:@"破坏"] || [combined containsString:@"潜伏"]) {
        if (e.teamId < 0) e.teamId = 2;
    }
    if ([combined containsString:@"dead"] ||
        [combined containsString:@"corpse"] ||
        [combined containsString:@"ragdoll"]) {
        e.isDead = YES;
    }

    if (mc->sysAnimType && mc->mGetBoneTransform) {
        Il2CppObject *animObj = NULL;
        void *aArgs[1] = { mc->sysAnimType };
        if (mc->mGetCompParent) {
            animObj = U3DInvokeObjectSafe(api, mc->mGetCompParent, goObj, aArgs);
        }
        if (!animObj && mc->mGetCompSelf) {
            animObj = U3DInvokeObjectSafe(api, mc->mGetCompSelf, goObj, aArgs);
        }
        if (!animObj && rootGoObj && rootGoObj != goObj && mc->mGetCompSelf) {
            animObj = U3DInvokeObjectSafe(api, mc->mGetCompSelf, rootGoObj, aArgs);
        }
        if (!animObj && rootGoObj && mc->mGetCompChild) {
            animObj = U3DInvokeObjectSafe(api, mc->mGetCompChild, rootGoObj, aArgs);
        }
        if (!animObj && mc->mGetCompChild) {
            animObj = U3DInvokeObjectSafe(api, mc->mGetCompChild, goObj, aArgs);
        }
        uintptr_t animPtr = (uintptr_t)animObj;
        uintptr_t animNative = 0;
        if (animPtr >= 0x10000 && U3DSafeReadMemory(animPtr + mc->cachedOff, &animNative, sizeof(animNative)) && animNative >= 0x10000) {
            int32_t headBone = 10;
            void *bArgs[1] = { &headBone };
            Il2CppObject *headTr = U3DInvokeObjectSafe(api, mc->mGetBoneTransform, animObj, bArgs);
            uintptr_t headTrPtr = (uintptr_t)headTr;
            uintptr_t headNative = 0;
            if (U3DVerifyManagedObject(headTrPtr, mc->transCls, true, api, mc->cachedOff, 0, &headNative)) {
                e.cachedHeadTransformPtr = headTrPtr;
                e.cachedHeadTransformNativePtr = headNative;
                e.isNPC = YES;
                U3DVector3 hPos = {0, 0, 0};
                if (U3DReadTransformPosFast(api, mc, headTr, &hPos)) {
                    e.hasHeadPos = YES;
                    e.headPos = hPos;
                }
            }

            int32_t chestCandidates[3] = { 8, 54, 7 };
            for (int bi = 0; bi < 3; bi++) {
                int32_t boneIdx = chestCandidates[bi];
                void *cArgs[1] = { &boneIdx };
                Il2CppObject *chestTr = U3DInvokeObjectSafe(api, mc->mGetBoneTransform, animObj, cArgs);
                uintptr_t chestTrPtr = (uintptr_t)chestTr;
                uintptr_t chestNative = 0;
                if (U3DVerifyManagedObject(chestTrPtr, mc->transCls, true, api, mc->cachedOff, 0, &chestNative)) {
                    e.cachedChestTransformPtr = chestTrPtr;
                    e.cachedChestTransformNativePtr = chestNative;
                    e.isNPC = YES;
                    U3DVector3 cPos = {0, 0, 0};
                    if (U3DReadTransformPosFast(api, mc, chestTr, &cPos)) {
                        e.hasChestPos = YES;
                        e.chestPos = cPos;
                    }
                    break;
                }
            }

            if (includeSkeleton) {
                static const int32_t kHumanBones[U3D_SKELETON_BONE_COUNT] = {
                    0,
                    1,
                    2,
                    3,
                    4,
                    5,
                    6,
                    7,
                    8,
                    9,
                    10,
                    13,
                    14,
                    15,
                    16,
                    17,
                    18
                };
                U3DSkeletonData skel;
                memset(&skel, 0, sizeof(skel));
                uint8_t validCount = 0;
                for (int si = 0; si < U3D_SKELETON_BONE_COUNT; si++) {
                    if (si == 10 && e.cachedHeadTransformPtr >= 0x10000) {
                        skel.boneTransformPtrs[si] = e.cachedHeadTransformPtr;
                        skel.boneNativePtrs[si] = e.cachedHeadTransformNativePtr;
                        if (e.hasHeadPos) {
                            skel.bonePositions[si] = e.headPos;
                            skel.boneValid[si] = 1;
                            validCount++;
                        }
                        continue;
                    }
                    if (si == 8 && e.cachedChestTransformPtr >= 0x10000) {
                        skel.boneTransformPtrs[si] = e.cachedChestTransformPtr;
                        skel.boneNativePtrs[si] = e.cachedChestTransformNativePtr;
                        if (e.hasChestPos) {
                            skel.bonePositions[si] = e.chestPos;
                            skel.boneValid[si] = 1;
                            validCount++;
                        }
                        continue;
                    }
                    int32_t boneIdx = kHumanBones[si];
                    void *sArgs[1] = { &boneIdx };
                    Il2CppObject *bTr = U3DInvokeObjectSafe(api, mc->mGetBoneTransform, animObj, sArgs);
                    uintptr_t bPtr = (uintptr_t)bTr;
                    uintptr_t bNative = 0;
                    if (U3DVerifyManagedObject(bPtr, mc->transCls, true, api, mc->cachedOff, 0, &bNative)) {
                        skel.boneTransformPtrs[si] = bPtr;
                        skel.boneNativePtrs[si] = bNative;
                        U3DVector3 bPos = {0, 0, 0};
                        if (U3DReadTransformPosFast(api, mc, bTr, &bPos)) {
                            skel.bonePositions[si] = bPos;
                            skel.boneValid[si] = 1;
                            validCount++;
                        }
                    }
                }
                if (validCount >= 2) {
                    skel.validCount = validCount;
                    e.hasSkeleton = YES;
                    e.skeleton = skel;
                }
            }
        }
    }

    if (!e.hasHeadPos || (includeSkeleton && !e.hasSkeleton)) {
        U3DProbeSkeletonFromSkinnedRenderer(api, mc, rendObj, goObj, rootGoObj, e, includeSkeleton);
    }
    if (!e.hasHeadPos || (includeSkeleton && !e.hasSkeleton)) {
        Il2CppObject *treeRootTr = (e.rootTransformPtr >= 0x10000)
            ? (Il2CppObject *)e.rootTransformPtr
            : ((e.managedTransformPtr >= 0x10000) ? (Il2CppObject *)e.managedTransformPtr : NULL);
        if (treeRootTr) {
            U3DProbeSkeletonFromRootHierarchy(api, mc, treeRootTr, e, includeSkeleton);
        }
    }
    if (includeSkeleton) {
        e.didProbeSkeleton = YES;
    }
    e.didProbeEntityMeta = YES;

    Il2CppObject *scriptHost = (rootGoObj && rootGoObj != goObj) ? rootGoObj : goObj;
    if (mc->mGetComps && mc->sysCompType && api->class_get_fields) {
        void *cArgs[1] = { mc->sysCompType };
        Il2CppArray *compArr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mGetComps, scriptHost, cArgs);
        NSArray<NSValue *> *comps = U3DExtractObjectArraySafe(api, compArr, 16);
        int inspected = 0;
        for (NSValue *cv in comps) {
            if (inspected >= 6) break;
            Il2CppObject *compObj = (Il2CppObject *)cv.pointerValue;
            uintptr_t compAddr = (uintptr_t)compObj;
            if (compAddr < 0x10000) continue;
            uintptr_t cNative = 0;
            if (!U3DSafeReadMemory(compAddr + mc->cachedOff, &cNative, sizeof(cNative)) || cNative < 0x10000) continue;

            Il2CppClass *k = api->object_get_class ? api->object_get_class(compObj) : NULL;
            if (!k) continue;
            const char *ns = api->class_get_namespace ? api->class_get_namespace(k) : "";
            const char *cn = api->class_get_name ? api->class_get_name(k) : "";
            if (cn && (strcmp(cn, "NavMeshAgent") == 0 || strcmp(cn, "CharacterController") == 0)) {
                e.isNPC = YES;
            }
            if (ns && strncmp(ns, "UnityEngine", 11) == 0) continue;
            inspected++;

            U3DCollectInstanceFieldsUpHierarchy(api, k, 40, ^(Il2CppClass *ownerCls,
                                                             __unused FieldInfo *field,
                                                             size_t foff,
                                                             const char *fn,
                                                             __unused const Il2CppType *ft,
                                                             NSString *ftn) {
                NSString *lfn = [[NSString stringWithUTF8String:fn] lowercaseString];
                if (lfn.length == 0) return;

                if (!e.hasHealth &&
                    ([lfn isEqualToString:@"hp"] ||
                     [lfn isEqualToString:@"health"] ||
                     [lfn isEqualToString:@"curhp"] ||
                     [lfn isEqualToString:@"currenthp"] ||
                     [lfn isEqualToString:@"currenthealth"] ||
                     [lfn isEqualToString:@"_hp"] ||
                     [lfn isEqualToString:@"_health"])) {
                    if ([ftn isEqualToString:@"System.Single"]) {
                        float v = 0;
                        if (U3DSafeReadMemory(compAddr + foff, &v, sizeof(v)) && !isnan(v) && v >= -100.0f && v <= 1000000.0f) {
                            e.hasHealth = YES;
                            e.healthValue = v;
                            e.isNPC = YES;
                            e.cachedHealthComponentPtr = compAddr;
                            e.cachedHealthComponentNativePtr = cNative;
                            e.cachedHealthComponentClassPtr = (uintptr_t)k;
                            e.cachedHealthOffset = foff;
                            e.cachedHealthIsInt = NO;
                            if (v <= 0.0f) e.isDead = YES;
                        }
                    } else if ([ftn isEqualToString:@"System.Int32"]) {
                        int32_t v = 0;
                        if (U3DSafeReadMemory(compAddr + foff, &v, sizeof(v)) && v >= -100 && v <= 1000000) {
                            e.hasHealth = YES;
                            e.healthValue = (float)v;
                            e.isNPC = YES;
                            e.cachedHealthComponentPtr = compAddr;
                            e.cachedHealthComponentNativePtr = cNative;
                            e.cachedHealthComponentClassPtr = (uintptr_t)k;
                            e.cachedHealthOffset = foff;
                            e.cachedHealthIsInt = YES;
                            if (v <= 0) e.isDead = YES;
                        }
                    }
                } else if ([ftn isEqualToString:@"System.Boolean"]) {
                    uint8_t bv = 0;
                    if (!U3DSafeReadMemory(compAddr + foff, &bv, sizeof(bv))) return;
                    if ([lfn containsString:@"isdead"] || [lfn isEqualToString:@"dead"]) {
                        e.cachedDeadFlagPtr = compAddr;
                        e.cachedDeadFlagNativePtr = cNative;
                        e.cachedDeadFlagClassPtr = (uintptr_t)k;
                        e.cachedDeadFlagOffset = foff;
                        e.cachedDeadFlagInvert = NO;
                        if (bv != 0) e.isDead = YES;
                    } else if ([lfn isEqualToString:@"isalive"] || [lfn isEqualToString:@"alive"]) {
                        e.cachedDeadFlagPtr = compAddr;
                        e.cachedDeadFlagNativePtr = cNative;
                        e.cachedDeadFlagClassPtr = (uintptr_t)k;
                        e.cachedDeadFlagOffset = foff;
                        e.cachedDeadFlagInvert = YES;
                        if (bv == 0) e.isDead = YES;
                    } else if (e.entityFaction == 0 && ([lfn containsString:@"isenemy"] || [lfn containsString:@"hostile"] || [lfn containsString:@"isred"])) {
                        e.entityFaction = (bv != 0) ? 2 : 1;
                        e.isNPC = YES;
                    } else if (e.entityFaction == 0 && ([lfn containsString:@"isally"] || [lfn containsString:@"isfriend"] || [lfn containsString:@"samecamp"] || [lfn containsString:@"islocalteam"] || [lfn containsString:@"isblue"] || [lfn containsString:@"isteammate"])) {
                        e.entityFaction = (bv != 0) ? 1 : 2;
                        e.isNPC = YES;
                    } else if ([lfn containsString:@"isnpc"]) {
                        if (bv != 0) e.isNPC = YES;
                    }
                } else if (e.teamId < 0 &&
                           ([lfn isEqualToString:@"team"] || [lfn isEqualToString:@"teamid"] || [lfn isEqualToString:@"team_id"] ||
                            [lfn isEqualToString:@"m_team"] || [lfn isEqualToString:@"_team"] ||
                            [lfn isEqualToString:@"camp"] || [lfn isEqualToString:@"campid"] || [lfn isEqualToString:@"camptype"] ||
                            [lfn isEqualToString:@"faction"] || [lfn isEqualToString:@"factionid"] || [lfn isEqualToString:@"side"] ||
                            [lfn isEqualToString:@"groupid"] || [lfn isEqualToString:@"role"])) {
                    int32_t tv = -1;
                    if ([ftn isEqualToString:@"System.Int32"] || [ftn hasSuffix:@"Type"] || [ftn hasSuffix:@"Team"] || [ftn hasSuffix:@"Camp"] || [ftn hasSuffix:@"Faction"] || [ftn hasSuffix:@"Side"]) {
                        U3DSafeReadMemory(compAddr + foff, &tv, sizeof(tv));
                    } else if ([ftn isEqualToString:@"System.Byte"] || [ftn isEqualToString:@"System.SByte"]) {
                        uint8_t btv = 0;
                        if (U3DSafeReadMemory(compAddr + foff, &btv, sizeof(btv))) tv = (int32_t)btv;
                    }
                    if (tv >= 0 && tv <= 32) {
                        e.teamId = tv;
                        e.isNPC = YES;
                    }
                }
            });
        }
    }
}

NSArray<U3DSceneObjectEntry *> *U3DProbeVisibleRenderersOnMainThread(const U3DIL2CPPApi *api,
                                                                     BOOL charactersOnly,
                                                                     NSUInteger maxResults) {
    return U3DProbeVisibleRenderersWithOptionsOnMainThread(api, charactersOnly, NO, maxResults);
}

NSArray<U3DSceneObjectEntry *> *U3DProbeVisibleRenderersWithOptionsOnMainThread(const U3DIL2CPPApi *api,
                                                                                BOOL charactersOnly,
                                                                                BOOL includeSkeleton,
                                                                                NSUInteger maxResults) {
    return U3DProbeVisibleRenderersIncrementalOnMainThread(api, charactersOnly, includeSkeleton, maxResults, nil, 0.0, NULL);
}

NSArray<U3DSceneObjectEntry *> *U3DProbeVisibleRenderersIncrementalOnMainThread(const U3DIL2CPPApi *api,
                                                                                BOOL charactersOnly,
                                                                                BOOL includeSkeleton,
                                                                                NSUInteger maxResults,
                                                                                NSArray<U3DSceneObjectEntry *> * _Nullable previousEntries,
                                                                                double maxNewProbeBudgetMs,
                                                                                BOOL * _Nullable outHasPendingDiscovery) {
    if (outHasPendingDiscovery) *outHasPendingDiscovery = NO;
    if (!api || !api->resolved || !api->runtime_invoke) return @[];
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    if (!mc || !mc->objCls || !mc->goCls || !mc->mFind1 || !mc->mRendBounds || !mc->mGetGO) {
        return @[];
    }

    std::unordered_map<uintptr_t, U3DSceneObjectEntry *> prevMap;
    if (previousEntries.count > 0) {
        prevMap.reserve(previousEntries.count);
        for (U3DSceneObjectEntry *pe in previousEntries) {
            if (pe.managedGameObjectPtr >= 0x10000) {
                prevMap[pe.managedGameObjectPtr] = pe;
            }
        }
    }

    const CFAbsoluteTime probeStartTime = CFAbsoluteTimeGetCurrent();
    bool didAttach = false;
    Il2CppThread *attachedThread = U3DAttachThreadIfNeeded(api, &didAttach);

    size_t cachedOff = mc->cachedOff;
    Il2CppArray *arr = NULL;
    if (charactersOnly && mc->sysSkinnedRendType) {
        void *args[1] = { mc->sysSkinnedRendType };
        arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mFind1, NULL, args);
    }
    BOOL usingSkinnedOnly = NO;
    if (arr) {
        NSArray<NSValue *> *tmp = U3DExtractObjectArraySafe(api, arr, 512);
        // 若 SkinnedMeshRenderer 数量 <= 6（可能仅包含第一人称手模/武器），回退扫描全部 Renderer 以兼容非蒙皮分块角色
        if (tmp.count > 6) {
            usingSkinnedOnly = YES;
        } else {
            arr = NULL;
        }
    }
    if (!arr && mc->sysRendType) {
        void *args[1] = { mc->sysRendType };
        arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mFind1, NULL, args);
    }
    if (!arr) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        return @[];
    }

    NSArray<NSValue *> *rends = U3DExtractObjectArraySafe(api, arr, usingSkinnedOnly ? 512 : 2400);
    NSUInteger cap = maxResults > 0 ? maxResults : 240;
    NSMutableArray<U3DSceneObjectEntry *> *out = [NSMutableArray arrayWithCapacity:MIN(cap, rends.count)];
    NSMutableSet<NSNumber *> *seenGOs = [NSMutableSet set];
    NSMutableSet<NSNumber *> *probedRootKeys = [NSMutableSet set];
    BOOL hasPending = NO;

    for (NSValue *v in rends) {
        Il2CppObject *rendObj = (Il2CppObject *)v.pointerValue;
        uintptr_t rendAddr = (uintptr_t)rendObj;
        if (rendAddr < 0x10000) continue;

        uintptr_t rendNative = 0;
        if (!U3DSafeReadMemory(rendAddr + cachedOff, &rendNative, sizeof(rendNative)) || rendNative < 0x10000) {
            continue;
        }
        if (!usingSkinnedOnly && api->object_get_class) {
            Il2CppClass *rc = api->object_get_class(rendObj);
            if (rc && (rc == mc->particleRendCls || rc == mc->trailRendCls || rc == mc->lineRendCls)) {
                continue;
            }
        }
        if (mc->mRendEnabled) {
            uint8_t en = 1;
            if (U3DInvokeUnboxSafe(api, mc->mRendEnabled, rendObj, NULL, &en, sizeof(en)) && en == 0) continue;
        }
        if (mc->mRendVisible) {
            uint8_t vis = 1;
            if (U3DInvokeUnboxSafe(api, mc->mRendVisible, rendObj, NULL, &vis, sizeof(vis)) && vis == 0) continue;
        }

        U3DBounds b = {{0, 0, 0}, {0, 0, 0}};
        if (!U3DReadBoundsFast(api, mc, NO, rendObj, &b)) continue;
        if (b.extents.x < 0.03f && b.extents.y < 0.03f && b.extents.z < 0.03f) continue;
        float maxExt = usingSkinnedOnly ? 8.0f : 6.0f;
        if (b.extents.x > maxExt || b.extents.y > 12.0f || b.extents.z > maxExt) continue;

        Il2CppObject *go = U3DInvokeObjectSafe(api, mc->mGetGO, rendObj, NULL);
        uintptr_t goAddr = (uintptr_t)go;
        if (goAddr < 0x10000) continue;
        uintptr_t goNative = 0;
        if (!U3DSafeReadMemory(goAddr + cachedOff, &goNative, sizeof(goNative)) || goNative < 0x10000) {
            continue;
        }

        NSNumber *goKey = @(goAddr);
        if ([seenGOs containsObject:goKey]) continue;
        [seenGOs addObject:goKey];

        auto prevIt = prevMap.find(goAddr);
        if (prevIt != prevMap.end()) {
            U3DSceneObjectEntry *existing = prevIt->second;
            if (existing && existing.nativeGameObjectPtr == goNative) {
                if (existing.layer == 5) continue;
                existing.activeInHierarchy = YES;
                existing.hasPosition = YES;
                existing.position = b.center;
                existing.hasBounds = YES;
                existing.worldBounds = b;
                existing.didResolveBoundsSource = YES;
                existing.cachedBoundsComponentPtr = rendAddr;
                existing.cachedBoundsComponentNativePtr = rendNative;
                existing.boundsComponentIsCollider = NO;
                // 仅用极轻量指针读取同步血量/存活/头胸，其余元数据完整复用
                U3DRefreshEntryBonePositions(api, mc, cachedOff, existing, NO);

                BOOL needMeta = !existing.didProbeEntityMeta;
                BOOL needSkel = (includeSkeleton && !existing.hasSkeleton && !existing.didProbeSkeleton);
                if (needMeta || needSkel) {
                    double elapsedMs = (CFAbsoluteTimeGetCurrent() - probeStartTime) * 1000.0;
                    if (maxNewProbeBudgetMs <= 0.0 || elapsedMs < maxNewProbeBudgetMs) {
                        uintptr_t rootKeyAddr = (existing.rootTransformPtr >= 0x10000) ? existing.rootTransformPtr : goAddr;
                        NSNumber *rootKey = @(rootKeyAddr);
                        BOOL shouldProbeRoot = (usingSkinnedOnly || (![probedRootKeys containsObject:rootKey] && probedRootKeys.count < 36));
                        if (shouldProbeRoot) {
                            [probedRootKeys addObject:rootKey];
                            Il2CppObject *rootGoObj = (existing.rootTransformPtr >= 0x10000)
                                ? U3DInvokeObjectSafe(api, mc->mGetGO, (Il2CppObject *)existing.rootTransformPtr, NULL)
                                : NULL;
                            U3DProbeEntityFactionAndHead(api, mc, rendObj, go, rootGoObj, existing, includeSkeleton && (usingSkinnedOnly || probedRootKeys.count <= 32));
                        } else {
                            existing.didProbeEntityMeta = YES;
                        }
                    } else {
                        hasPending = YES;
                    }
                }
                [out addObject:existing];
                if (out.count >= cap) break;
                continue;
            }
        }

        int32_t layerVal = 0;
        if (mc->mLayer && U3DInvokeUnboxSafe(api, mc->mLayer, go, NULL, &layerVal, sizeof(layerVal))) {
            if (layerVal == 5) continue;
        }

        U3DSceneObjectEntry *e = [[U3DSceneObjectEntry alloc] init];
        e.managedGameObjectPtr = goAddr;
        e.nativeGameObjectPtr = goNative;
        e.layer = layerVal;
        e.activeInHierarchy = YES;
        e.hasPosition = YES;
        e.position = b.center;
        e.hasBounds = YES;
        e.worldBounds = b;
        e.didResolveBoundsSource = YES;
        e.cachedBoundsComponentPtr = rendAddr;
        e.cachedBoundsComponentNativePtr = rendNative;
        e.cachedBoundsComponentClassPtr = (uintptr_t)(api->object_get_class ? api->object_get_class(rendObj) : mc->rendCls);
        e.boundsComponentIsCollider = NO;

        if (mc->mTrans) {
            Il2CppObject *trObj = U3DInvokeObjectSafe(api, mc->mTrans, go, NULL);
            e.managedTransformPtr = (uintptr_t)trObj;
            if (trObj) {
                uintptr_t trNative = 0;
                if (U3DSafeReadMemory((uintptr_t)trObj + cachedOff, &trNative, sizeof(trNative)) && trNative >= 0x10000) {
                    e.nativeTransformPtr = trNative;
                }
            }
            if (trObj && mc->mTransRoot) {
                Il2CppObject *rootObj = U3DInvokeObjectSafe(api, mc->mTransRoot, trObj, NULL);
                e.rootTransformPtr = (uintptr_t)rootObj;
            }
        }
        Il2CppObject *nameStr = mc->mName ? U3DInvokeObjectSafe(api, mc->mName, go, NULL) : NULL;
        e.name = nameStr ? U3DReadIl2CppStringSafe(api, (Il2CppString *)nameStr, 512) : @"Entity";
        if (e.name.length == 0) e.name = @"Entity";

        Il2CppObject *tagStr = mc->mTag ? U3DInvokeObjectSafe(api, mc->mTag, go, NULL) : NULL;
        e.tag = tagStr ? U3DReadIl2CppStringSafe(api, (Il2CppString *)tagStr, 256) : @"";

        uintptr_t rootKeyAddr = (e.rootTransformPtr >= 0x10000) ? e.rootTransformPtr : goAddr;
        NSNumber *rootKey = @(rootKeyAddr);
        BOOL shouldProbeRoot = (usingSkinnedOnly || (![probedRootKeys containsObject:rootKey] && probedRootKeys.count < 36));
        if (shouldProbeRoot) {
            double elapsedMs = (CFAbsoluteTimeGetCurrent() - probeStartTime) * 1000.0;
            if (maxNewProbeBudgetMs <= 0.0 || elapsedMs < maxNewProbeBudgetMs) {
                [probedRootKeys addObject:rootKey];
                Il2CppObject *rootGoObj = (e.rootTransformPtr >= 0x10000)
                    ? U3DInvokeObjectSafe(api, mc->mGetGO, (Il2CppObject *)e.rootTransformPtr, NULL)
                    : NULL;
                U3DProbeEntityFactionAndHead(api, mc, rendObj, go, rootGoObj, e, includeSkeleton && (usingSkinnedOnly || probedRootKeys.count <= 32));
            } else {
                hasPending = YES;
            }
        } else {
            e.didProbeEntityMeta = YES;
        }

        [out addObject:e];
        if (out.count >= cap) break;
    }

    int32_t localTeam = -1;
    for (U3DSceneObjectEntry *e in out) {
        if (e.teamId < 0) continue;
        NSString *ln = [e.name lowercaseString] ?: @"";
        if ([e.tag isEqualToString:@"Player"] || [ln containsString:@"localplayer"] ||
            [ln containsString:@"myplayer"] || [ln containsString:@"selfplayer"]) {
            localTeam = e.teamId;
            break;
        }
    }
    if (localTeam >= 0) {
        for (U3DSceneObjectEntry *e in out) {
            if (e.teamId >= 0 && e.entityFaction == 0) {
                e.entityFaction = (e.teamId == localTeam) ? 1 : 2;
            }
        }
    }

    U3DDetachThreadIfAttached(api, attachedThread, didAttach);
    if (outHasPendingDiscovery) *outHasPendingDiscovery = hasPending;
    return out;
}

BOOL U3DGetTimeScaleOnMainThread(const U3DIL2CPPApi *api, float *outScale) {
    if (!api || !api->resolved || !api->runtime_invoke) return NO;
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    if (!mc || !mc->mGetTimeScale) return NO;
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    float val = 1.0f;
    BOOL ok = U3DInvokeUnboxSafe(api, mc->mGetTimeScale, NULL, NULL, &val, sizeof(val));
    U3DDetachThreadIfAttached(api, attached, didAttach);
    if (ok && outScale) *outScale = val;
    return ok;
}

BOOL U3DSetTimeScaleOnMainThread(const U3DIL2CPPApi *api, float scale) {
    if (!api || !api->resolved || !api->runtime_invoke) return NO;
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    if (!mc || !mc->mSetTimeScale) return NO;
    float clamped = fminf(32.0f, fmaxf(0.0f, scale));
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    void *args[1] = { &clamped };
    Il2CppException *exc = NULL;
    api->runtime_invoke(mc->mSetTimeScale, NULL, args, &exc);
    U3DDetachThreadIfAttached(api, attached, didAttach);
    return (exc == NULL);
}

BOOL U3DSetTransformPositionOnMainThread(const U3DIL2CPPApi *api, uintptr_t managedTransformPtr, U3DVector3 pos) {
    if (!api || !api->resolved || !api->runtime_invoke || managedTransformPtr < 0x10000) return NO;
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    if (!mc || !mc->mSetPos || !mc->transCls) return NO;
    if (!U3DVerifyManagedObject(managedTransformPtr, mc->transCls, true, api, mc->cachedOff, 0, NULL)) {
        return NO;
    }
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    void *args[1] = { &pos };
    Il2CppException *exc = NULL;
    api->runtime_invoke(mc->mSetPos, (void *)managedTransformPtr, args, &exc);
    U3DDetachThreadIfAttached(api, attached, didAttach);
    return (exc == NULL);
}

static size_t U3DExpectedScalarReadSize(NSString *ftName) {
    if ([ftName isEqualToString:@"System.Boolean"] ||
        [ftName isEqualToString:@"System.Byte"] ||
        [ftName isEqualToString:@"System.SByte"]) return 1;
    if ([ftName isEqualToString:@"System.Int16"] ||
        [ftName isEqualToString:@"System.UInt16"]) return 2;
    if ([ftName isEqualToString:@"System.Int32"] ||
        [ftName isEqualToString:@"System.UInt32"] ||
        [ftName isEqualToString:@"System.Single"]) return 4;
    if ([ftName isEqualToString:@"System.Int64"] ||
        [ftName isEqualToString:@"System.UInt64"] ||
        [ftName isEqualToString:@"System.Double"]) return 8;
    if ([ftName isEqualToString:@"UnityEngine.Vector3"]) return sizeof(U3DVector3);
    return 0;
}

static void U3DPopulateNumericMeta(const U3DIL2CPPApi *api,
                                    NSString *ftName,
                                    const uint8_t *rawBytes,
                                    size_t rawLen,
                                    U3DFieldSnapshotItem *item) {
    item.hasNumericValue = NO;
    item.numericValue = 0.0;
    item.isEditable = NO;

    if ([ftName isEqualToString:@"System.Boolean"] && rawLen >= 1) {
        item.hasNumericValue = YES;
        item.numericValue = rawBytes[0] ? 1.0 : 0.0;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.Byte"] && rawLen >= 1) {
        item.hasNumericValue = YES;
        item.numericValue = (double)rawBytes[0];
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.SByte"] && rawLen >= 1) {
        int8_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.Int16"] && rawLen >= 2) {
        int16_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.UInt16"] && rawLen >= 2) {
        uint16_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.Int32"] && rawLen >= 4) {
        int32_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.UInt32"] && rawLen >= 4) {
        uint32_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.Int64"] && rawLen >= 8) {
        int64_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.UInt64"] && rawLen >= 8) {
        uint64_t v = 0; memcpy(&v, rawBytes, sizeof(v));
        item.hasNumericValue = YES;
        item.numericValue = (double)v;
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.Single"] && rawLen >= 4) {
        float v = 0; memcpy(&v, rawBytes, sizeof(v));
        if (!isnan(v) && !isinf(v)) {
            item.hasNumericValue = YES;
            item.numericValue = (double)v;
        }
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"System.Double"] && rawLen >= 8) {
        double v = 0; memcpy(&v, rawBytes, sizeof(v));
        if (!isnan(v) && !isinf(v)) {
            item.hasNumericValue = YES;
            item.numericValue = v;
        }
        item.isEditable = YES;
    } else if ([ftName isEqualToString:@"UnityEngine.Vector3"] && rawLen >= sizeof(U3DVector3)) {
        item.isEditable = YES;
    }
    (void)api;
}

NSArray<U3DFieldSnapshotItem *> *U3DCaptureSceneObjectFieldSnapshotOnMainThread(const U3DIL2CPPApi *api, U3DSceneObjectEntry *entry) {
    if (!api || !api->resolved || !entry || entry.managedGameObjectPtr < 0x10000) return @[];
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    if (!mc || !mc->goCls || !mc->mGetComps || !mc->sysCompType) return @[];

    if (!U3DVerifyManagedObject(entry.managedGameObjectPtr, mc->goCls, false, api, mc->cachedOff, entry.nativeGameObjectPtr, NULL)) {
        return @[];
    }

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);

    void *args[1] = { mc->sysCompType };
    Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mGetComps, (Il2CppObject *)entry.managedGameObjectPtr, args);
    NSArray<NSValue *> *comps = U3DExtractObjectArraySafe(api, arr, 64);

    NSMutableArray<U3DFieldSnapshotItem *> *items = [NSMutableArray array];
    for (NSValue *cv in comps) {
        Il2CppObject *compObj = (Il2CppObject *)cv.pointerValue;
        uintptr_t compAddr = (uintptr_t)compObj;
        if (compAddr < 0x10000) continue;

        uintptr_t compNativePtr = 0;
        if (!U3DVerifyManagedObject(compAddr, mc->compCls, true, api, mc->cachedOff, 0, &compNativePtr)) {
            continue;
        }
        Il2CppClass *klass = api->object_get_class ? api->object_get_class(compObj) : NULL;
        if (!klass || (uintptr_t)klass < 0x10000 || !api->class_get_fields) continue;

        const char *ns = api->class_get_namespace ? api->class_get_namespace(klass) : "";
        const char *cn = api->class_get_name ? api->class_get_name(klass) : "Component";
        NSString *compName = (ns && ns[0] != '\0')
            ? [NSString stringWithFormat:@"%s.%s", ns, cn ?: "Component"]
            : ([NSString stringWithUTF8String:(cn ?: "Component")] ?: @"Component");

        U3DCollectInstanceFieldsUpHierarchy(api, klass, 96, ^(__unused Il2CppClass *ownerCls,
                                                             FieldInfo *field,
                                                             size_t foff,
                                                             const char *fname,
                                                             const Il2CppType *ftype,
                                                             NSString *ftName) {
            U3DFieldSnapshotItem *item = [[U3DFieldSnapshotItem alloc] init];
            item.componentName = compName;
            item.componentPtr = compAddr;
            item.componentNativePtr = compNativePtr;
            item.componentClassPtr = (uintptr_t)klass;
            item.fieldName = [NSString stringWithUTF8String:fname] ?: @"field";
            item.typeName = ftName ?: @"unknown";
            item.offset = foff;
            item.isStatic = NO;
            item.rawFieldPtr = (uintptr_t)field;
            item.formattedValue = U3DFormatValueFromMemory(api, ftype, ftName, compAddr + foff);

            size_t readSz = U3DExpectedScalarReadSize(ftName);
            if (readSz > 0 && readSz <= 16) {
                uint8_t raw[16] = {0};
                if (U3DSafeReadMemory(compAddr + foff, raw, readSz)) {
                    U3DPopulateNumericMeta(api, ftName, raw, readSz, item);
                }
            }
            [items addObject:item];
        });
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
    return items;
}

NSArray<U3DFieldSnapshotItem *> *U3DCaptureClassStaticFieldSnapshotOnMainThread(const U3DIL2CPPApi *api, Il2CppClass *klass) {
    if (!api || !api->resolved || !klass || (uintptr_t)klass < 0x10000 ||
        !api->class_get_fields || !api->field_static_get_value) return @[];
    uintptr_t klassProbe = 0;
    if (!U3DSafeReadMemory((uintptr_t)klass, &klassProbe, sizeof(klassProbe))) return @[];
    if (api->class_is_generic && api->class_is_generic(klass)) return @[];

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);

    const char *ns = api->class_get_namespace ? api->class_get_namespace(klass) : "";
    const char *cn = api->class_get_name ? api->class_get_name(klass) : "Class";
    NSString *clsName = (ns && ns[0] != '\0')
        ? [NSString stringWithFormat:@"%s.%s", ns, cn ?: "Class"]
        : ([NSString stringWithUTF8String:(cn ?: "Class")] ?: @"Class");

    NSMutableArray<U3DFieldSnapshotItem *> *items = [NSMutableArray array];
    void *fIter = NULL;
    FieldInfo *field = NULL;
    int iterGuard = 0;
    while ((field = api->class_get_fields(klass, &fIter)) != NULL && iterGuard < 8192) {
        iterGuard++;
        int fflags = api->field_get_flags ? api->field_get_flags(field) : 0;
        if ((fflags & IL2CPP_FIELD_ATTR_STATIC) == 0 || (fflags & IL2CPP_FIELD_ATTR_LITERAL) != 0) continue;

        const char *fname = api->field_get_name ? api->field_get_name(field) : "field";
        const Il2CppType *ftype = api->field_get_type ? api->field_get_type(field) : NULL;
        NSString *ftName = U3DCopyTypeNameSafe(api, ftype);
        size_t foff = api->field_get_offset ? api->field_get_offset(field) : 0;

        bool tooLarge = false;
        size_t valueSize = U3DResolveStaticFieldValueSize(api, ftype, ftName, &tooLarge);
        if (valueSize == 0) continue;

        std::vector<uint8_t> valBuf(std::max<size_t>(32, valueSize), 0);
        api->field_static_get_value(field, valBuf.data());

        U3DFieldSnapshotItem *item = [[U3DFieldSnapshotItem alloc] init];
        item.componentName = clsName;
        item.componentClassPtr = (uintptr_t)klass;
        item.fieldName = [NSString stringWithUTF8String:(fname ?: "field")] ?: @"field";
        item.typeName = ftName ?: @"unknown";
        item.offset = foff;
        item.isStatic = YES;
        item.rawFieldPtr = (uintptr_t)field;
        U3DPopulateNumericMeta(api, ftName, valBuf.data(), valueSize, item);
        item.formattedValue = U3DFormatValueFromMemory(api, ftype, ftName, (uintptr_t)valBuf.data());
        [items addObject:item];
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
    return items;
}

BOOL U3DWriteFieldItemValueOnMainThread(const U3DIL2CPPApi *api,
                                        U3DFieldSnapshotItem *item,
                                        NSString *valueText,
                                        NSString * _Nullable * _Nullable outError) {
    if (!api || !api->resolved || !item || !item.isEditable) {
        if (outError) *outError = @"该字段类型暂不支持直接修改";
        return NO;
    }
    NSString *trimmed = [valueText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (outError) *outError = @"输入不能为空";
        return NO;
    }

    uint8_t buf[16] = {0};
    size_t writeLen = 0;
    NSString *ft = item.typeName;

    if ([ft isEqualToString:@"System.Boolean"]) {
        NSString *low = [trimmed lowercaseString];
        if ([low isEqualToString:@"true"] || [low isEqualToString:@"1"] || [low isEqualToString:@"yes"]) {
            buf[0] = 1;
        } else if ([low isEqualToString:@"false"] || [low isEqualToString:@"0"] || [low isEqualToString:@"no"]) {
            buf[0] = 0;
        } else {
            if (outError) *outError = @"Boolean 请输入 true/false 或 1/0";
            return NO;
        }
        writeLen = 1;
    } else if ([ft isEqualToString:@"System.Byte"]) {
        errno = 0;
        char *end = NULL;
        unsigned long long v = strtoull(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0' || v > UINT8_MAX) {
            if (outError) *outError = @"Byte 范围或格式无效 (0..255)";
            return NO;
        }
        buf[0] = (uint8_t)v;
        writeLen = 1;
    } else if ([ft isEqualToString:@"System.SByte"]) {
        errno = 0;
        char *end = NULL;
        long long v = strtoll(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0' || v < INT8_MIN || v > INT8_MAX) {
            if (outError) *outError = @"SByte 范围或格式无效 (-128..127)";
            return NO;
        }
        int8_t s8 = (int8_t)v;
        memcpy(buf, &s8, sizeof(s8));
        writeLen = sizeof(s8);
    } else if ([ft isEqualToString:@"System.Int16"]) {
        errno = 0;
        char *end = NULL;
        long long v = strtoll(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0' || v < INT16_MIN || v > INT16_MAX) {
            if (outError) *outError = @"Int16 范围或格式无效";
            return NO;
        }
        int16_t i16 = (int16_t)v;
        memcpy(buf, &i16, sizeof(i16));
        writeLen = sizeof(i16);
    } else if ([ft isEqualToString:@"System.UInt16"]) {
        errno = 0;
        char *end = NULL;
        unsigned long long v = strtoull(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0' || v > UINT16_MAX) {
            if (outError) *outError = @"UInt16 范围或格式无效";
            return NO;
        }
        uint16_t u16 = (uint16_t)v;
        memcpy(buf, &u16, sizeof(u16));
        writeLen = sizeof(u16);
    } else if ([ft isEqualToString:@"System.Int32"]) {
        errno = 0;
        char *end = NULL;
        long long v = strtoll(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0' || v < INT32_MIN || v > INT32_MAX) {
            if (outError) *outError = @"Int32 范围或格式无效";
            return NO;
        }
        int32_t i32 = (int32_t)v;
        memcpy(buf, &i32, sizeof(i32));
        writeLen = sizeof(i32);
    } else if ([ft isEqualToString:@"System.UInt32"]) {
        errno = 0;
        char *end = NULL;
        unsigned long long v = strtoull(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0' || v > UINT32_MAX) {
            if (outError) *outError = @"UInt32 范围或格式无效";
            return NO;
        }
        uint32_t u32 = (uint32_t)v;
        memcpy(buf, &u32, sizeof(u32));
        writeLen = sizeof(u32);
    } else if ([ft isEqualToString:@"System.Int64"]) {
        errno = 0;
        char *end = NULL;
        long long v = strtoll(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0') {
            if (outError) *outError = @"Int64 范围或格式无效";
            return NO;
        }
        int64_t i64 = (int64_t)v;
        memcpy(buf, &i64, sizeof(i64));
        writeLen = sizeof(i64);
    } else if ([ft isEqualToString:@"System.UInt64"]) {
        errno = 0;
        char *end = NULL;
        unsigned long long v = strtoull(trimmed.UTF8String, &end, 0);
        if (errno == ERANGE || end == trimmed.UTF8String || *end != '\0') {
            if (outError) *outError = @"UInt64 范围或格式无效";
            return NO;
        }
        uint64_t u64 = (uint64_t)v;
        memcpy(buf, &u64, sizeof(u64));
        writeLen = sizeof(u64);
    } else if ([ft isEqualToString:@"System.Single"]) {
        char *end = NULL;
        float v = strtof(trimmed.UTF8String, &end);
        if (end == trimmed.UTF8String || *end != '\0' || isnan(v) || isinf(v)) {
            if (outError) *outError = @"Single(float) 格式无效";
            return NO;
        }
        memcpy(buf, &v, sizeof(v));
        writeLen = sizeof(v);
    } else if ([ft isEqualToString:@"System.Double"]) {
        char *end = NULL;
        double v = strtod(trimmed.UTF8String, &end);
        if (end == trimmed.UTF8String || *end != '\0' || isnan(v) || isinf(v)) {
            if (outError) *outError = @"Double 格式无效";
            return NO;
        }
        memcpy(buf, &v, sizeof(v));
        writeLen = sizeof(v);
    } else if ([ft isEqualToString:@"UnityEngine.Vector3"]) {
        NSString *cleaned = [[trimmed stringByReplacingOccurrencesOfString:@"(" withString:@""]
                             stringByReplacingOccurrencesOfString:@")" withString:@""];
        cleaned = [cleaned stringByReplacingOccurrencesOfString:@"," withString:@" "];
        NSArray<NSString *> *parts = [cleaned componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSMutableArray<NSString *> *nums = [NSMutableArray array];
        for (NSString *p in parts) {
            if (p.length > 0) [nums addObject:p];
        }
        if (nums.count != 3) {
            if (outError) *outError = @"Vector3 请输入 3 个数字，例如 1.0, 2.0, 3.0";
            return NO;
        }
        float coords[3] = {0, 0, 0};
        for (int k = 0; k < 3; k++) {
            char *end = NULL;
            float val = strtof(nums[k].UTF8String, &end);
            if (end == nums[k].UTF8String || *end != '\0' || isnan(val) || isinf(val)) {
                if (outError) *outError = @"Vector3 分量包含无效数字";
                return NO;
            }
            coords[k] = val;
        }
        U3DVector3 vec = { coords[0], coords[1], coords[2] };
        memcpy(buf, &vec, sizeof(vec));
        writeLen = sizeof(vec);
    } else {
        if (outError) *outError = @"未支持的写入类型";
        return NO;
    }

    if (item.isStatic) {
        uintptr_t fieldProbe = 0;
        if (!api->field_static_set_value || item.rawFieldPtr < 0x10000 ||
            !U3DSafeReadMemory(item.rawFieldPtr, &fieldProbe, sizeof(fieldProbe))) {
            if (outError) *outError = @"缺少 il2cpp_field_static_set_value 符号或字段元数据无效";
            return NO;
        }
        bool didAttach = false;
        Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
        api->field_static_set_value((FieldInfo *)item.rawFieldPtr, buf);
        U3DDetachThreadIfAttached(api, attached, didAttach);
        return YES;
    }

    if (item.componentPtr < 0x10000 || item.offset > 0x100000) {
        if (outError) *outError = @"组件指针或偏移无效";
        return NO;
    }
    const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
    size_t cachedOff = mc ? mc->cachedOff : 0x10;
    Il2CppClass *expectedCls = (Il2CppClass *)item.componentClassPtr ?: (mc ? mc->compCls : NULL);
    if (!U3DVerifyManagedObject(item.componentPtr, expectedCls, true, api, cachedOff, item.componentNativePtr, NULL)) {
        if (outError) *outError = @"目标组件已被场景回收或类型已失效";
        return NO;
    }
    if (!U3DSafeWriteMemory(item.componentPtr + item.offset, buf, writeLen)) {
        if (outError) *outError = @"内存写入失败 (vm_write)";
        return NO;
    }
    return YES;
}

NSArray<NSDictionary *> *U3DListZeroArgMethodsForClass(const U3DIL2CPPApi *api, Il2CppClass *klass, BOOL staticOnly) {
    if (!api || !api->resolved || !klass || !api->class_get_methods || !api->method_get_name || !api->method_get_param_count) {
        return @[];
    }
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    void *iter = NULL;
    const MethodInfo *m = NULL;
    while ((m = api->class_get_methods(klass, &iter)) != NULL && out.count < 40) {
        const char *mname = api->method_get_name(m);
        if (!mname || mname[0] == '\0' || mname[0] == '.') continue;
        if (api->method_get_param_count(m) != 0) continue;
        uint32_t flags = api->method_get_flags ? api->method_get_flags(m, NULL) : 0;
        BOOL isStatic = (flags & 0x0010) != 0;
        if (staticOnly && !isStatic) continue;

        const Il2CppType *retType = api->method_get_return_type ? api->method_get_return_type(m) : NULL;
        NSString *retName = U3DCopyTypeNameSafe(api, retType);
        [out addObject:@{
            @"name": [NSString stringWithUTF8String:mname] ?: @"method",
            @"retType": retName ?: @"System.Void",
            @"methodPtr": @((uintptr_t)m),
            @"isStatic": @(isStatic)
        }];
    }
    return out;
}

NSArray<NSDictionary *> *U3DListAllMethodsForClass(const U3DIL2CPPApi *api, Il2CppClass *klass, NSUInteger maxCount) {
    if (!api || !api->resolved || !klass || !api->class_get_methods || !api->method_get_name || !api->method_get_param_count) {
        return @[];
    }
    NSUInteger cap = maxCount > 0 ? maxCount : 60;
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    void *iter = NULL;
    const MethodInfo *m = NULL;
    while ((m = api->class_get_methods(klass, &iter)) != NULL && out.count < cap) {
        const char *mname = api->method_get_name(m);
        if (!mname || mname[0] == '\0' || mname[0] == '.') continue;
        uint32_t paramCount = api->method_get_param_count(m);
        uint32_t flags = api->method_get_flags ? api->method_get_flags(m, NULL) : 0;
        BOOL isStatic = (flags & 0x0010) != 0;
        const Il2CppType *retType = api->method_get_return_type ? api->method_get_return_type(m) : NULL;
        NSString *retName = U3DCopyTypeNameSafe(api, retType);
        [out addObject:@{
            @"name": [NSString stringWithUTF8String:mname] ?: @"method",
            @"paramCount": @(paramCount),
            @"retType": retName ?: @"System.Void",
            @"methodPtr": @((uintptr_t)m),
            @"isStatic": @(isStatic)
        }];
    }
    return out;
}

NSString *U3DInvokeZeroArgMethodOnMainThread(const U3DIL2CPPApi *api, uintptr_t instancePtr, const MethodInfo *method) {
    if (!api || !api->resolved || !api->runtime_invoke || !method) {
        return @"<IL2CPP runtime_invoke 不可用>";
    }
    uint32_t flags = api->method_get_flags ? api->method_get_flags(method, NULL) : 0;
    BOOL isStatic = (flags & 0x0010) != 0;
    if (!isStatic) {
        if (instancePtr < 0x10000) {
            return @"<实例方法需要有效的对象指针>";
        }
        if (!U3DVerifyManagedObject(instancePtr, NULL, true, api, 0, 0, NULL)) {
            return @"<目标对象已失效或已被回收>";
        }
        const U3DSceneMetaCache *mc = U3DGetSceneMetaCache(api);
        Il2CppClass *instCls = api->object_get_class ? api->object_get_class((Il2CppObject *)instancePtr) : NULL;
        if (mc && mc->objCls && instCls && U3DClassIsOrSubclassOf(api, instCls, mc->objCls)) {
            if (!U3DVerifyManagedObject(instancePtr, mc->objCls, true, api, mc->cachedOff, 0, NULL)) {
                return @"<UnityEngine.Object 已销毁 (m_CachedPtr=0)>";
            }
        }
    }

    const Il2CppType *retType = api->method_get_return_type ? api->method_get_return_type(method) : NULL;
    NSString *retName = U3DCopyTypeNameSafe(api, retType);

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    Il2CppException *exc = NULL;
    Il2CppObject *retObj = api->runtime_invoke(method, isStatic ? NULL : (void *)instancePtr, NULL, &exc);

    NSString *resultStr = nil;
    if (exc != NULL) {
        resultStr = [NSString stringWithFormat:@"<抛出异常: 0x%lx>", (unsigned long)(uintptr_t)exc];
    } else if ([retName isEqualToString:@"System.Void"]) {
        resultStr = @"void (执行成功)";
    } else if (!retObj) {
        resultStr = @"null";
    } else if ([retName isEqualToString:@"System.String"]) {
        resultStr = [NSString stringWithFormat:@"\"%@\"", U3DReadIl2CppStringSafe(api, (Il2CppString *)retObj, 512)];
    } else if (api->object_unbox && ([retName isEqualToString:@"System.Boolean"] ||
                                     [retName isEqualToString:@"System.Int32"] ||
                                     [retName isEqualToString:@"System.UInt32"] ||
                                     [retName isEqualToString:@"System.Int64"] ||
                                     [retName isEqualToString:@"System.Single"] ||
                                     [retName isEqualToString:@"System.Double"] ||
                                     [retName isEqualToString:@"UnityEngine.Vector3"])) {
        void *raw = api->object_unbox(retObj);
        resultStr = raw ? U3DFormatValueFromMemory(api, retType, retName, (uintptr_t)raw) : @"<unbox 失败>";
    } else {
        resultStr = [NSString stringWithFormat:@"%@ @ 0x%lx", retName, (unsigned long)(uintptr_t)retObj];
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
    return resultStr ?: @"<未知返回>";
}
