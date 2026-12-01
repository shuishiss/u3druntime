#pragma once

#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void Il2CppDomain;
typedef void Il2CppThread;
typedef void Il2CppAssembly;
typedef void Il2CppImage;
typedef void Il2CppClass;
typedef void Il2CppType;
typedef void Il2CppObject;
typedef void Il2CppArray;
typedef void Il2CppString;
typedef void Il2CppException;
typedef void FieldInfo;

// Unity 2018 - Unity 6 中 MethodInfo 的首个指针字段固定为 methodPointer
typedef struct Il2CppMethodInfoMinimal {
    void *methodPointer;
} MethodInfo;

typedef struct U3DVector3 {
    float x;
    float y;
    float z;
} U3DVector3;

typedef struct U3DQuaternion {
    float x;
    float y;
    float z;
    float w;
} U3DQuaternion;

typedef struct U3DBounds {
    U3DVector3 center;
    U3DVector3 extents;
} U3DBounds;

typedef struct U3DMatrix4x4 {
    float m[16];
} U3DMatrix4x4;

#define IL2CPP_FIELD_ATTR_STATIC  0x0010
#define IL2CPP_FIELD_ATTR_LITERAL 0x0040

typedef struct U3DIL2CPPApi {
    bool resolved;
    void *imageHandle;
    uintptr_t moduleBase;
    char moduleName[128];

    Il2CppDomain *(*domain_get)(void);
    Il2CppThread *(*thread_attach)(Il2CppDomain *domain);
    void (*thread_detach)(Il2CppThread *thread);
    Il2CppThread *(*thread_current)(void);

    const Il2CppAssembly **(*domain_get_assemblies)(const Il2CppDomain *domain, size_t *size);
    const Il2CppImage *(*assembly_get_image)(const Il2CppAssembly *assembly);
    const char *(*image_get_name)(const Il2CppImage *image);
    size_t (*image_get_class_count)(const Il2CppImage *image);
    const Il2CppClass *(*image_get_class)(const Il2CppImage *image, size_t index);

    Il2CppClass *(*class_from_name)(const Il2CppImage *image, const char *namespaze, const char *name);
    const char *(*class_get_name)(Il2CppClass *klass);
    const char *(*class_get_namespace)(Il2CppClass *klass);
    Il2CppClass *(*class_get_parent)(Il2CppClass *klass);
    Il2CppClass *(*class_get_interfaces)(Il2CppClass *klass, void **iter);
    bool (*class_is_valuetype)(const Il2CppClass *klass);
    bool (*class_is_enum)(const Il2CppClass *klass);
    bool (*class_is_interface)(const Il2CppClass *klass);
    bool (*class_is_generic)(const Il2CppClass *klass);

    FieldInfo *(*class_get_fields)(Il2CppClass *klass, void **iter);
    FieldInfo *(*class_get_field_from_name)(Il2CppClass *klass, const char *name);
    const char *(*field_get_name)(FieldInfo *field);
    const Il2CppType *(*field_get_type)(FieldInfo *field);
    size_t (*field_get_offset)(FieldInfo *field);
    int (*field_get_flags)(FieldInfo *field);
    void (*field_static_get_value)(FieldInfo *field, void *value);
    void (*field_static_set_value)(FieldInfo *field, void *value);

    const MethodInfo *(*class_get_methods)(Il2CppClass *klass, void **iter);
    const MethodInfo *(*class_get_method_from_name)(Il2CppClass *klass, const char *name, int argsCount);
    const char *(*method_get_name)(const MethodInfo *method);
    uint32_t (*method_get_param_count)(const MethodInfo *method);
    const Il2CppType *(*method_get_param)(const MethodInfo *method, uint32_t index);
    const char *(*method_get_param_name)(const MethodInfo *method, uint32_t index);
    const Il2CppType *(*method_get_return_type)(const MethodInfo *method);
    uint32_t (*method_get_flags)(const MethodInfo *method, uint32_t *iflags);
    uint32_t (*method_get_token)(const MethodInfo *method);

    char *(*type_get_name)(const Il2CppType *type);
    const Il2CppType *(*class_get_type)(Il2CppClass *klass);
    Il2CppObject *(*type_get_object)(const Il2CppType *type);
    Il2CppClass *(*class_from_type)(const Il2CppType *type);
    int32_t (*class_value_size)(Il2CppClass *klass, uint32_t *align);
    bool (*type_is_byref)(const Il2CppType *type);
    void (*free_mem)(void *ptr);

    Il2CppArray *(*array_new)(Il2CppClass *elementTypeInfo, uintptr_t length);
    uint32_t (*array_length)(Il2CppArray *array);
    uint16_t *(*string_chars)(Il2CppString *str);
    int32_t (*string_length)(Il2CppString *str);

    Il2CppObject *(*runtime_invoke)(const MethodInfo *method, void *obj, void **params, Il2CppException **exc);
    void *(*object_unbox)(Il2CppObject *obj);
    Il2CppClass *(*object_get_class)(Il2CppObject *obj);
    void *(*resolve_icall)(const char *name);
} U3DIL2CPPApi;

static inline bool U3DResolveIL2CPPApi(U3DIL2CPPApi *api) {
    if (!api) return false;
    memset(api, 0, sizeof(U3DIL2CPPApi));

    const char *targetPath = NULL;
    uintptr_t targetBase = 0;
    uint32_t imgCount = _dyld_image_count();

    for (uint32_t i = 0; i < imgCount; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, "UnityFramework.framework/UnityFramework") != NULL) {
            targetPath = name;
            targetBase = (uintptr_t)_dyld_get_image_header(i);
            strncpy(api->moduleName, "UnityFramework", sizeof(api->moduleName) - 1);
            break;
        }
    }

    if (targetBase == 0 && imgCount > 0) {
        targetPath = _dyld_get_image_name(0);
        targetBase = (uintptr_t)_dyld_get_image_header(0);
        if (targetPath) {
            const char *slash = strrchr(targetPath, '/');
            strncpy(api->moduleName, slash ? (slash + 1) : targetPath, sizeof(api->moduleName) - 1);
        } else {
            strncpy(api->moduleName, "MainExecutable", sizeof(api->moduleName) - 1);
        }
    }

    api->moduleBase = targetBase;

    void *handle = RTLD_DEFAULT;
    if (targetPath) {
        void *loaded = dlopen(targetPath, RTLD_NOLOAD | RTLD_LAZY);
        if (loaded) {
            handle = loaded;
        }
    }
    api->imageHandle = handle;

    #define RESOLVE_SYM(field, symName) \
        do { \
            void *p = dlsym(handle, symName); \
            if (!p && handle != RTLD_DEFAULT) p = dlsym(RTLD_DEFAULT, symName); \
            api->field = (__typeof__(api->field))p; \
        } while (0)

    RESOLVE_SYM(domain_get, "il2cpp_domain_get");
    RESOLVE_SYM(thread_attach, "il2cpp_thread_attach");
    RESOLVE_SYM(thread_detach, "il2cpp_thread_detach");
    RESOLVE_SYM(thread_current, "il2cpp_thread_current");

    RESOLVE_SYM(domain_get_assemblies, "il2cpp_domain_get_assemblies");
    RESOLVE_SYM(assembly_get_image, "il2cpp_assembly_get_image");
    RESOLVE_SYM(image_get_name, "il2cpp_image_get_name");
    RESOLVE_SYM(image_get_class_count, "il2cpp_image_get_class_count");
    RESOLVE_SYM(image_get_class, "il2cpp_image_get_class");

    RESOLVE_SYM(class_from_name, "il2cpp_class_from_name");
    RESOLVE_SYM(class_get_name, "il2cpp_class_get_name");
    RESOLVE_SYM(class_get_namespace, "il2cpp_class_get_namespace");
    RESOLVE_SYM(class_get_parent, "il2cpp_class_get_parent");
    RESOLVE_SYM(class_get_interfaces, "il2cpp_class_get_interfaces");
    RESOLVE_SYM(class_is_valuetype, "il2cpp_class_is_valuetype");
    RESOLVE_SYM(class_is_enum, "il2cpp_class_is_enum");
    RESOLVE_SYM(class_is_interface, "il2cpp_class_is_interface");
    RESOLVE_SYM(class_is_generic, "il2cpp_class_is_generic");

    RESOLVE_SYM(class_get_fields, "il2cpp_class_get_fields");
    RESOLVE_SYM(class_get_field_from_name, "il2cpp_class_get_field_from_name");
    RESOLVE_SYM(field_get_name, "il2cpp_field_get_name");
    RESOLVE_SYM(field_get_type, "il2cpp_field_get_type");
    RESOLVE_SYM(field_get_offset, "il2cpp_field_get_offset");
    RESOLVE_SYM(field_get_flags, "il2cpp_field_get_flags");
    RESOLVE_SYM(field_static_get_value, "il2cpp_field_static_get_value");
    RESOLVE_SYM(field_static_set_value, "il2cpp_field_static_set_value");

    RESOLVE_SYM(class_get_methods, "il2cpp_class_get_methods");
    RESOLVE_SYM(class_get_method_from_name, "il2cpp_class_get_method_from_name");
    RESOLVE_SYM(method_get_name, "il2cpp_method_get_name");
    RESOLVE_SYM(method_get_param_count, "il2cpp_method_get_param_count");
    RESOLVE_SYM(method_get_param, "il2cpp_method_get_param");
    RESOLVE_SYM(method_get_param_name, "il2cpp_method_get_param_name");
    RESOLVE_SYM(method_get_return_type, "il2cpp_method_get_return_type");
    RESOLVE_SYM(method_get_flags, "il2cpp_method_get_flags");
    RESOLVE_SYM(method_get_token, "il2cpp_method_get_token");

    RESOLVE_SYM(type_get_name, "il2cpp_type_get_name");
    RESOLVE_SYM(class_get_type, "il2cpp_class_get_type");
    RESOLVE_SYM(type_get_object, "il2cpp_type_get_object");
    RESOLVE_SYM(class_from_type, "il2cpp_class_from_type");
    RESOLVE_SYM(class_value_size, "il2cpp_class_value_size");
    RESOLVE_SYM(type_is_byref, "il2cpp_type_is_byref");
    RESOLVE_SYM(free_mem, "il2cpp_free");

    RESOLVE_SYM(array_new, "il2cpp_array_new");
    RESOLVE_SYM(array_length, "il2cpp_array_length");
    RESOLVE_SYM(string_chars, "il2cpp_string_chars");
    RESOLVE_SYM(string_length, "il2cpp_string_length");

    RESOLVE_SYM(runtime_invoke, "il2cpp_runtime_invoke");
    RESOLVE_SYM(object_unbox, "il2cpp_object_unbox");
    RESOLVE_SYM(object_get_class, "il2cpp_object_get_class");
    RESOLVE_SYM(resolve_icall, "il2cpp_resolve_icall");

    #undef RESOLVE_SYM

    api->resolved = (api->domain_get != NULL &&
                     api->domain_get_assemblies != NULL &&
                     api->assembly_get_image != NULL &&
                     api->class_get_name != NULL);
    return api->resolved;
}

static inline bool U3DSafeReadMemory(uintptr_t addr, void *dst, size_t len) {
    if (addr < 0x10000 || !dst || len == 0 || addr > UINTPTR_MAX - len) return false;
    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(),
                                         (vm_address_t)addr,
                                         (vm_size_t)len,
                                         (vm_address_t)dst,
                                         &outSize);
    return (kr == KERN_SUCCESS && outSize == len);
}

static inline bool U3DSafeWriteMemory(uintptr_t addr, const void *src, size_t len) {
    if (addr < 0x10000 || !src || len == 0 || len > 4096 || addr > UINTPTR_MAX - len) return false;
    uint8_t probe[64];
    size_t probed = 0;
    while (probed < len) {
        size_t chunk = len - probed;
        if (chunk > sizeof(probe)) chunk = sizeof(probe);
        if (!U3DSafeReadMemory(addr + probed, probe, chunk)) return false;
        probed += chunk;
    }
    kern_return_t kr = vm_write(mach_task_self(),
                                (vm_address_t)addr,
                                (vm_offset_t)src,
                                (mach_msg_type_number_t)len);
    return (kr == KERN_SUCCESS);
}

static inline bool U3DResolveAddressLocation(const U3DIL2CPPApi *api,
                                             uintptr_t va,
                                             uintptr_t *outModuleBase,
                                             uintptr_t *outRVA,
                                             char *outModuleName,
                                             size_t outModuleNameCap,
                                             bool *outIsExternalModule) {
    if (outModuleBase) *outModuleBase = 0;
    if (outRVA) *outRVA = 0;
    if (outModuleName && outModuleNameCap > 0) outModuleName[0] = '\0';
    if (outIsExternalModule) *outIsExternalModule = false;
    if (va < 0x10000) return false;

    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (dladdr((const void *)va, &info) != 0 && info.dli_fbase != NULL) {
        uintptr_t base = (uintptr_t)info.dli_fbase;
        if (va >= base) {
            if (outModuleBase) *outModuleBase = base;
            if (outRVA) *outRVA = va - base;
            if (outModuleName && outModuleNameCap > 0 && info.dli_fname) {
                const char *slash = strrchr(info.dli_fname, '/');
                const char *baseName = slash ? (slash + 1) : info.dli_fname;
                strncpy(outModuleName, baseName, outModuleNameCap - 1);
                outModuleName[outModuleNameCap - 1] = '\0';
            }
            if (outIsExternalModule && api && api->moduleBase != 0) {
                *outIsExternalModule = (base != api->moduleBase);
            }
            return true;
        }
    }

    if (api && api->moduleBase != 0 && va >= api->moduleBase && (va - api->moduleBase) < 0x40000000ULL) {
        if (outModuleBase) *outModuleBase = api->moduleBase;
        if (outRVA) *outRVA = va - api->moduleBase;
        if (outModuleName && outModuleNameCap > 0) {
            strncpy(outModuleName, api->moduleName, outModuleNameCap - 1);
            outModuleName[outModuleNameCap - 1] = '\0';
        }
        return true;
    }
    return false;
}

extern int *U3DThreadAttachDepthPtr(void);

static inline Il2CppThread *U3DAttachThreadIfNeeded(const U3DIL2CPPApi *api, bool *outDidAttach) {
    if (outDidAttach) *outDidAttach = false;
    if (!api || !api->resolved || !api->domain_get || !api->thread_attach) return NULL;
    if (api->thread_current) {
        Il2CppThread *cur = api->thread_current();
        if (cur) return cur;
    }
    int *depthPtr = U3DThreadAttachDepthPtr();
    Il2CppDomain *domain = api->domain_get();
    if (!domain) return NULL;
    Il2CppThread *attached = api->thread_attach(domain);
    // 缺失 thread_current 时绝不能将应用/Unity 主线程标记为新附加线程，否则退出时误 detach 主线程会直接崩溃
    // 同时用线程局部深度防止嵌套调用在内层提前 detach 外层仍在使用的线程
    if (attached && pthread_main_np() == 0) {
        if (*depthPtr == 0 && outDidAttach) {
            *outDidAttach = true;
        }
        (*depthPtr)++;
    }
    return attached;
}

static inline bool U3DClassIsOrSubclassOf(const U3DIL2CPPApi *api, Il2CppClass *klass, Il2CppClass *expectedClass) {
    if (!klass || (uintptr_t)klass < 0x10000) return false;
    if (!expectedClass) return true;
    if (klass == expectedClass) return true;
    if (!api || !api->class_get_parent) return false;

    Il2CppClass *cur = klass;
    for (int depth = 0; depth < 32 && cur && (uintptr_t)cur >= 0x10000; depth++) {
        if (cur == expectedClass) return true;
        uintptr_t probe = 0;
        if (!U3DSafeReadMemory((uintptr_t)cur, &probe, sizeof(probe))) return false;
        Il2CppClass *parent = api->class_get_parent(cur);
        if (parent == cur) break;
        cur = parent;
    }
    return false;
}

static inline bool U3DVerifyManagedObject(uintptr_t managedPtr,
                                          Il2CppClass *expectedClass,
                                          bool allowSubclass,
                                          const U3DIL2CPPApi *api,
                                          size_t cachedPtrOffset,
                                          uintptr_t expectedNativePtr,
                                          uintptr_t *outNativePtr) {
    if (outNativePtr) *outNativePtr = 0;
    if (managedPtr < 0x10000) return false;

    uintptr_t liveKlass = 0;
    if (!U3DSafeReadMemory(managedPtr, &liveKlass, sizeof(liveKlass)) || liveKlass < 0x10000) {
        return false;
    }
    if (expectedClass) {
        if (allowSubclass) {
            if (!U3DClassIsOrSubclassOf(api, (Il2CppClass *)liveKlass, expectedClass)) {
                return false;
            }
        } else if (liveKlass != (uintptr_t)expectedClass) {
            return false;
        }
    }

    if (cachedPtrOffset > 0) {
        uintptr_t liveNative = 0;
        if (!U3DSafeReadMemory(managedPtr + cachedPtrOffset, &liveNative, sizeof(liveNative)) || liveNative < 0x10000) {
            return false;
        }
        if (expectedNativePtr >= 0x10000 && liveNative != expectedNativePtr) {
            return false;
        }
        if (outNativePtr) *outNativePtr = liveNative;
    }
    return true;
}

static inline const MethodInfo *U3DFindMethodWithParamNames(const U3DIL2CPPApi *api,
                                                            Il2CppClass *klass,
                                                            const char *methodName,
                                                            uint32_t paramCount,
                                                            const char *const *paramTypeNames) {
    if (!api || !klass || !methodName) return NULL;
    if (api->class_get_methods && api->method_get_name && api->method_get_param_count &&
        (paramCount == 0 || (api->method_get_param && api->type_get_name))) {
        void *iter = NULL;
        const MethodInfo *m = NULL;
        while ((m = api->class_get_methods(klass, &iter)) != NULL) {
            const char *mname = api->method_get_name(m);
            if (!mname || strcmp(mname, methodName) != 0) continue;
            if (api->method_get_param_count(m) != paramCount) continue;

            bool allMatch = true;
            for (uint32_t i = 0; i < paramCount; i++) {
                const Il2CppType *pt = api->method_get_param(m, i);
                char *ptName = pt ? api->type_get_name(pt) : NULL;
                bool match = (ptName != NULL && paramTypeNames && paramTypeNames[i] != NULL &&
                              strcmp(ptName, paramTypeNames[i]) == 0);
                if (ptName) {
                    if (api->free_mem) api->free_mem(ptName);
                    else free(ptName);
                }
                if (!match) {
                    allMatch = false;
                    break;
                }
            }
            if (allMatch) {
                return m;
            }
        }
        return NULL;
    }
    return api->class_get_method_from_name ? api->class_get_method_from_name(klass, methodName, (int)paramCount) : NULL;
}

static inline void U3DDetachThreadIfAttached(const U3DIL2CPPApi *api, Il2CppThread *thread, bool didAttach) {
    if (!thread || !api || pthread_main_np() != 0) return;
    int *depthPtr = U3DThreadAttachDepthPtr();
    if (*depthPtr > 0) {
        (*depthPtr)--;
        if (*depthPtr > 0) {
            return;
        }
    }
    if (didAttach && api->thread_detach) {
        api->thread_detach(thread);
    }
}

static inline Il2CppClass *U3DFindClassByName(const U3DIL2CPPApi *api, const char *ns, const char *name) {
    if (!api || !api->domain_get || !api->domain_get_assemblies || !api->assembly_get_image || !api->class_from_name) {
        return NULL;
    }
    Il2CppDomain *domain = api->domain_get();
    if (!domain) return NULL;
    size_t asmCount = 0;
    const Il2CppAssembly **assemblies = api->domain_get_assemblies(domain, &asmCount);
    if (!assemblies || asmCount > 4096) return NULL;

    for (size_t i = 0; i < asmCount; i++) {
        const Il2CppImage *img = api->assembly_get_image(assemblies[i]);
        if (!img) continue;
        Il2CppClass *klass = api->class_from_name(img, ns, name);
        if (klass) return klass;
    }
    return NULL;
}

static inline Il2CppObject *U3DInvokeObjectSafe(const U3DIL2CPPApi *api,
                                                const MethodInfo *method,
                                                Il2CppObject *instance,
                                                void **params) {
    if (!api || !api->runtime_invoke || !method) return NULL;
    Il2CppException *exc = NULL;
    Il2CppObject *ret = api->runtime_invoke(method, instance, params, &exc);
    return (exc == NULL) ? ret : NULL;
}

static inline bool U3DInvokeUnboxSafe(const U3DIL2CPPApi *api,
                                      const MethodInfo *method,
                                      Il2CppObject *instance,
                                      void **params,
                                      void *outBuf,
                                      size_t outSize) {
    if (!api || !api->runtime_invoke || !api->object_unbox || !method || !outBuf || outSize == 0) return false;
    Il2CppException *exc = NULL;
    Il2CppObject *boxed = api->runtime_invoke(method, instance, params, &exc);
    if (exc != NULL || !boxed) return false;
    void *raw = api->object_unbox(boxed);
    if (!raw) return false;
    return U3DSafeReadMemory((uintptr_t)raw, outBuf, outSize);
}

#ifdef __cplusplus
}
#endif

#ifdef __OBJC__
static inline NSString *U3DCopyTypeNameSafe(const U3DIL2CPPApi *api, const Il2CppType *type) {
    if (!api || !api->type_get_name || !type) return @"unknown";
    char *raw = api->type_get_name(type);
    if (!raw) return @"unknown";
    NSString *s = [NSString stringWithUTF8String:raw] ?: @"unknown";
    if (api->free_mem) {
        api->free_mem(raw);
    } else {
        free(raw);
    }
    return s;
}

static inline NSString *U3DReadIl2CppStringSafe(const U3DIL2CPPApi *api, Il2CppString *strObj, int32_t maxChars) {
    uintptr_t addr = (uintptr_t)strObj;
    if (addr < 0x10000 || maxChars <= 0) return @"";

    struct {
        uintptr_t klass;
        uintptr_t monitor;
        int32_t length;
    } hdr = {0, 0, 0};
    if (!U3DSafeReadMemory(addr, &hdr, sizeof(hdr)) || hdr.klass < 0x10000 || hdr.length <= 0 || hdr.length > 1000000) {
        return @"";
    }

    int32_t len = 0;
    uintptr_t charsAddr = 0;
    if (api && api->string_chars && api->string_length) {
        len = api->string_length(strObj);
        charsAddr = (uintptr_t)api->string_chars(strObj);
    } else {
        len = hdr.length;
        charsAddr = addr + 0x14;
    }

    if (len <= 0 || charsAddr < 0x10000) {
        return @"";
    }
    if (len > maxChars) {
        len = maxChars;
    }

    size_t byteCount = (size_t)len * sizeof(unichar);
    unichar stackBuf[512];
    unichar *heapBuf = NULL;
    unichar *dst = stackBuf;
    if (len > 512) {
        heapBuf = (unichar *)malloc(byteCount);
        if (!heapBuf) return @"";
        dst = heapBuf;
    }

    NSString *result = @"";
    if (U3DSafeReadMemory(charsAddr, dst, byteCount)) {
        result = [[NSString alloc] initWithCharacters:dst length:(NSUInteger)len] ?: @"";
    }
    if (heapBuf) free(heapBuf);
    return result;
}

static inline NSArray<NSValue *> *U3DExtractObjectArraySafe(const U3DIL2CPPApi *api, Il2CppArray *arr, NSUInteger cap) {
    uintptr_t addr = (uintptr_t)arr;
    if (addr < 0x10000 || cap == 0) return @[];

    struct {
        uintptr_t klass;
        uintptr_t monitor;
        uintptr_t bounds;
        uintptr_t maxLength;
    } arrHdr = {0, 0, 0, 0};
    if (!U3DSafeReadMemory(addr, &arrHdr, sizeof(arrHdr)) || arrHdr.klass < 0x10000) {
        return @[];
    }

    uint32_t count = 0;
    if (api && api->array_length) {
        count = api->array_length(arr);
    } else {
        count = (arrHdr.maxLength > (uintptr_t)cap) ? (uint32_t)cap : (uint32_t)arrHdr.maxLength;
    }
    if (count == 0) return @[];
    if (count > cap) count = (uint32_t)cap;

    NSMutableArray<NSValue *> *out = [NSMutableArray arrayWithCapacity:count];
    for (uint32_t i = 0; i < count; i++) {
        uintptr_t elem = 0;
        if (U3DSafeReadMemory(addr + 0x20 + (size_t)i * sizeof(uintptr_t), &elem, sizeof(elem)) && elem >= 0x10000) {
            [out addObject:[NSValue valueWithPointer:(void *)elem]];
        }
    }
    return out;
}
#endif
