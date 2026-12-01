#import "U3DDumper.h"
#import <UIKit/UIKit.h>
#include <mach-o/dyld.h>
#include <stdio.h>

@implementation U3DAssemblySummary
@end

@implementation U3DClassEntry
@end

@implementation U3DICallEntry
@end

static void U3DWriteJSONEscapedCString(FILE *fp, const char *str) {
    if (!fp) return;
    if (!str) {
        fputs("\"\"", fp);
        return;
    }
    fputc('"', fp);
    for (const unsigned char *p = (const unsigned char *)str; *p != '\0'; p++) {
        unsigned char c = *p;
        switch (c) {
            case '"':  fputs("\\\"", fp); break;
            case '\\': fputs("\\\\", fp); break;
            case '\b': fputs("\\b", fp);  break;
            case '\f': fputs("\\f", fp);  break;
            case '\n': fputs("\\n", fp);  break;
            case '\r': fputs("\\r", fp);  break;
            case '\t': fputs("\\t", fp);  break;
            default:
                if (c < 0x20) {
                    fprintf(fp, "\\u%04x", (unsigned int)c);
                } else if (c < 0x80) {
                    fputc((int)c, fp);
                } else {
                    // 校验 UTF-8 多字节序列，防止混淆后的原始字节破坏 JSON 解析
                    size_t seqLen = 0;
                    if ((c & 0xE0) == 0xC0 && (p[1] & 0xC0) == 0x80) seqLen = 2;
                    else if ((c & 0xF0) == 0xE0 && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80) seqLen = 3;
                    else if ((c & 0xF8) == 0xF0 && (p[1] & 0xC0) == 0x80 && (p[2] & 0xC0) == 0x80 && (p[3] & 0xC0) == 0x80) seqLen = 4;

                    if (seqLen > 0) {
                        for (size_t k = 0; k < seqLen; k++) {
                            fputc((int)p[k], fp);
                        }
                        p += (seqLen - 1);
                    } else {
                        fputc('?', fp);
                    }
                }
                break;
        }
    }
    fputc('"', fp);
}

@implementation U3DRuntimeSnapshot

- (NSString *)buildSummaryText {
    NSMutableString *s = [NSMutableString string];
    [s appendString:@"============================================================\n"];
    [s appendString:@"u3druntime — Unity IL2CPP Runtime Dump Summary\n"];
    [s appendString:@"============================================================\n"];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    [s appendFormat:@"Captured At   : %@\n", [fmt stringFromDate:self.capturedAt ?: [NSDate date]]];
    [s appendFormat:@"Primary Module: %@ (base=0x%lx, slide=0x%lx)\n",
                    self.moduleName ?: @"Unknown",
                    (unsigned long)self.moduleBase,
                    (unsigned long)self.moduleSlide];
    [s appendFormat:@"Assemblies    : %lu\n", (unsigned long)self.totalAssemblies];
    [s appendFormat:@"Classes       : %lu\n\n", (unsigned long)self.totalClasses];

    if (self.machOImagesReport.length > 0) {
        [s appendString:self.machOImagesReport];
        [s appendString:@"\n"];
    }
    if (self.cameraSnapshot) {
        [s appendString:[self.cameraSnapshot formattedReport]];
        [s appendString:@"\n"];
    }
    if (self.allCameras.count > 1) {
        [s appendFormat:@"=== Discovered Unity Cameras (%lu) ===\n", (unsigned long)self.allCameras.count];
        for (U3DCameraSnapshot *cam in self.allCameras) {
            [s appendFormat:@"  %@\n", [cam compactLineSummary]];
        }
        [s appendString:@"\n"];
    }
    if (self.icallProbeReport.length > 0) {
        [s appendString:self.icallProbeReport];
        [s appendString:@"\n"];
    }

    [s appendString:@"=== Loaded IL2CPP Assemblies ===\n"];
    for (U3DAssemblySummary *a in self.assemblies) {
        NSString *asmName = a.name ?: @"Unknown";
        [s appendFormat:@"  • %-44s (%lu classes)\n", asmName.UTF8String, (unsigned long)a.classCount];
    }
    return s;
}

- (nullable NSData *)buildCameraJSONData {
    if (!self.cameraSnapshot) return nil;
    NSMutableDictionary *dict = [[self.cameraSnapshot toJSONDictionary] mutableCopy];
    if (!dict) return nil;
    if (self.allCameras.count > 0) {
        NSMutableArray<NSDictionary *> *camList = [NSMutableArray arrayWithCapacity:self.allCameras.count];
        for (U3DCameraSnapshot *c in self.allCameras) {
            NSDictionary *cd = [c toJSONDictionary];
            if (cd) [camList addObject:cd];
        }
        dict[@"allCameras"] = camList;
    }
    if (![NSJSONSerialization isValidJSONObject:dict]) return nil;
    return [NSJSONSerialization dataWithJSONObject:dict
                                           options:NSJSONWritingPrettyPrinted
                                             error:nil];
}

@end

static NSString *U3DBundleImagesReport(uintptr_t primaryBase, intptr_t *outUnitySlide) {
    NSMutableString *out = [NSMutableString string];
    uint32_t count = _dyld_image_count();
    intptr_t fallbackSlide = 0;
    BOOL foundUnityFrameworkSlide = NO;
    [out appendFormat:@"Loaded Mach-O Images (%u total, app bundle):\n", count];
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        uintptr_t header = (uintptr_t)_dyld_get_image_header(i);
        intptr_t slide = _dyld_get_image_vmaddr_slide(i);
        if (primaryBase != 0 && header == primaryBase) {
            fallbackSlide = slide;
        } else if (i == 0 && fallbackSlide == 0) {
            fallbackSlide = slide;
        }
        if (strstr(name, ".app/") != NULL || strstr(name, "UnityFramework") != NULL) {
            if (outUnitySlide && strstr(name, "UnityFramework.framework/UnityFramework") != NULL) {
                *outUnitySlide = slide;
                foundUnityFrameworkSlide = YES;
            }
            const char *shortName = strrchr(name, '/');
            [out appendFormat:@"  [%3u] base=0x%lx slide=0x%lx  %s\n",
                              i, (unsigned long)header, (unsigned long)slide,
                              shortName ? (shortName + 1) : name];
        }
    }
    if (outUnitySlide && !foundUnityFrameworkSlide) {
        *outUnitySlide = fallbackSlide;
    }
    return out;
}

static void U3DWriteClassToFILE(const U3DIL2CPPApi *api, Il2CppClass *klass, FILE *fp) {
    if (!api || !klass || !fp || (uintptr_t)klass < 0x10000) return;
    uintptr_t probe = 0;
    if (!U3DSafeReadMemory((uintptr_t)klass, &probe, sizeof(probe))) return;

    const char *ns = api->class_get_namespace ? api->class_get_namespace(klass) : "";
    const char *cname = api->class_get_name ? api->class_get_name(klass) : "Unnamed";
    const char *safeCName = (cname && cname[0] != '\0') ? cname : "Unnamed";
    const char *kind = "class";
    if (api->class_is_enum && api->class_is_enum(klass)) kind = "enum";
    else if (api->class_is_interface && api->class_is_interface(klass)) kind = "interface";
    else if (api->class_is_valuetype && api->class_is_valuetype(klass)) kind = "struct";

    Il2CppClass *parent = api->class_get_parent ? api->class_get_parent(klass) : NULL;
    const char *parentName = (parent && api->class_get_name) ? api->class_get_name(parent) : NULL;

    NSMutableArray<NSString *> *bases = [NSMutableArray array];
    if (parentName && parentName[0] != '\0') {
        [bases addObject:[NSString stringWithUTF8String:parentName] ?: @""];
    }
    if (api->class_get_interfaces && api->class_get_name) {
        void *iIter = NULL;
        Il2CppClass *iface = NULL;
        int ifaceGuard = 0;
        while ((iface = api->class_get_interfaces(klass, &iIter)) != NULL && ifaceGuard < 32) {
            const char *iname = api->class_get_name(iface);
            if (iname && iname[0] != '\0') {
                NSString *s = [NSString stringWithUTF8String:iname];
                if (s) [bases addObject:s];
            }
            ifaceGuard++;
        }
    }

    if (ns && ns[0] != '\0') {
        fprintf(fp, "%s %s.%s", kind, ns, safeCName);
    } else {
        fprintf(fp, "%s %s", kind, safeCName);
    }
    if (bases.count > 0) {
        fprintf(fp, " : %s", [[bases componentsJoinedByString:@", "] UTF8String]);
    }
    fprintf(fp, " {\n");

    if (api->class_get_fields) {
        void *fIter = NULL;
        FieldInfo *field = NULL;
        int fieldGuard = 0;
        while ((field = api->class_get_fields(klass, &fIter)) != NULL && fieldGuard < 16384) {
            fieldGuard++;
            const char *fname = api->field_get_name ? api->field_get_name(field) : "field";
            const char *safeFName = (fname && fname[0] != '\0') ? fname : "field";
            const Il2CppType *ftype = api->field_get_type ? api->field_get_type(field) : NULL;
            NSString *ftName = U3DCopyTypeNameSafe(api, ftype);
            size_t foff = api->field_get_offset ? api->field_get_offset(field) : 0;
            int fflags = api->field_get_flags ? api->field_get_flags(field) : 0;
            bool isStatic = (fflags & IL2CPP_FIELD_ATTR_STATIC) != 0;
            bool isLiteral = (fflags & IL2CPP_FIELD_ATTR_LITERAL) != 0;

            if (isLiteral) {
                fprintf(fp, "    const %s %s; // const\n", ftName.UTF8String, safeFName);
            } else if (isStatic) {
                if (foff == (size_t)-1 || foff == (size_t)UINT32_MAX) {
                    fprintf(fp, "    static %s %s; // thread_static\n",
                            ftName.UTF8String, safeFName);
                } else {
                    fprintf(fp, "    static %s %s; // static_fields +0x%zx\n",
                            ftName.UTF8String, safeFName, foff);
                }
            } else {
                fprintf(fp, "    %s %s; // +0x%zx\n",
                        ftName.UTF8String, safeFName, foff);
            }
        }
    }

    if (api->class_get_methods) {
        void *mIter = NULL;
        const MethodInfo *method = NULL;
        int methodGuard = 0;
        while ((method = api->class_get_methods(klass, &mIter)) != NULL && methodGuard < 16384) {
            methodGuard++;
            const char *mname = api->method_get_name ? api->method_get_name(method) : "method";
            const char *safeMName = (mname && mname[0] != '\0') ? mname : "method";
            uintptr_t va = (uintptr_t)method->methodPointer;
            uintptr_t rva = 0;
            char ownerMod[128] = {0};
            bool isExternal = false;
            U3DResolveAddressLocation(api, va, NULL, &rva, ownerMod, sizeof(ownerMod), &isExternal);
            uint32_t token = api->method_get_token ? api->method_get_token(method) : 0;
            uint32_t mflags = api->method_get_flags ? api->method_get_flags(method, NULL) : 0;
            bool isStatic = (mflags & 0x0010) != 0;

            NSString *retType = U3DCopyTypeNameSafe(api, api->method_get_return_type ? api->method_get_return_type(method) : NULL);
            if (isExternal && ownerMod[0] != '\0') {
                fprintf(fp, "    // RVA: 0x%lx | VA: 0x%lx | Token: 0x%08X | Module: %s\n",
                        (unsigned long)rva, (unsigned long)va, token, ownerMod);
            } else {
                fprintf(fp, "    // RVA: 0x%lx | VA: 0x%lx | Token: 0x%08X\n",
                        (unsigned long)rva, (unsigned long)va, token);
            }
            fprintf(fp, "    %s%s %s(", isStatic ? "static " : "", retType.UTF8String, safeMName);

            uint32_t pCount = api->method_get_param_count ? api->method_get_param_count(method) : 0;
            if (pCount > 64) pCount = 64;
            for (uint32_t p = 0; p < pCount; p++) {
                NSString *pType = U3DCopyTypeNameSafe(api, api->method_get_param ? api->method_get_param(method, p) : NULL);
                const char *pName = api->method_get_param_name ? api->method_get_param_name(method, p) : NULL;
                if (p > 0) fprintf(fp, ", ");
                if (pName && pName[0] != '\0') {
                    fprintf(fp, "%s %s", pType.UTF8String, pName);
                } else {
                    fprintf(fp, "%s arg%u", pType.UTF8String, p);
                }
            }
            fprintf(fp, ") { }\n");
        }
    }

    fprintf(fp, "}\n\n");
}

@interface U3DDumperEngine ()
@property (nonatomic, assign) U3DIL2CPPApi api;
@property (nonatomic, assign) BOOL apiReady;
@property (nonatomic, strong) NSLock *apiLock;
@property (nonatomic, strong) NSMutableArray<void (^)(U3DRuntimeSnapshot *)> *pendingCaptureCompletions;
@property (nonatomic, assign) BOOL isCapturing;
@property (atomic, strong, nullable) U3DRuntimeSnapshot *latestSnapshot;
@property (nonatomic, strong) NSArray<U3DSceneObjectEntry *> *latestSceneObjects;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@end

@implementation U3DDumperEngine

+ (instancetype)shared {
    static U3DDumperEngine *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[U3DDumperEngine alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _workerQueue = dispatch_queue_create("com.u3druntime.worker", DISPATCH_QUEUE_SERIAL);
        _apiLock = [[NSLock alloc] init];
        _pendingCaptureCompletions = [NSMutableArray array];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillTerminateNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(__unused NSNotification *note) {
            [[NSFileManager defaultManager] removeItemAtPath:[self tempExportRootDir] error:nil];
        }];
    }
    return self;
}

- (BOOL)ensureAPIBound {
    [self.apiLock lock];
    if (!_apiReady || !_api.resolved) {
        _apiReady = U3DResolveIL2CPPApi(&_api);
    }
    BOOL ready = _apiReady;
    [self.apiLock unlock];
    return ready;
}

- (U3DIL2CPPApi)apiSnapshot {
    [self.apiLock lock];
    U3DIL2CPPApi copy = _api;
    [self.apiLock unlock];
    return copy;
}

- (NSString *)tempExportRootDir {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"u3druntime_export"];
}

- (NSString *)tempExportDir {
    NSString *root = [self tempExportRootDir];
    NSString *subDir = [root stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    [[NSFileManager defaultManager] createDirectoryAtPath:subDir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return subDir;
}

- (void)cleanupTempExports {
    // 仅清理超过 600 秒的旧临时目录，避免打断正在读取分享文件的系统面板
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [self tempExportRootDir];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:root error:nil];
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-600.0];
    for (NSString *item in items) {
        NSString *full = [root stringByAppendingPathComponent:item];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        NSDate *mtime = attrs[NSFileModificationDate];
        if (!mtime || [mtime compare:cutoff] == NSOrderedAscending) {
            [fm removeItemAtPath:full error:nil];
        }
    }
}

- (void)captureSnapshotWithCompletion:(nullable void (^)(U3DRuntimeSnapshot *snapshot))completion {
    [self.apiLock lock];
    if (completion) {
        [self.pendingCaptureCompletions addObject:[completion copy]];
    }
    if (self.isCapturing) {
        [self.apiLock unlock];
        return;
    }
    self.isCapturing = YES;
    [self.apiLock unlock];

    void (^finishWithSnapshot)(U3DRuntimeSnapshot *) = ^(U3DRuntimeSnapshot *snap) {
        [self.apiLock lock];
        NSArray<void (^)(U3DRuntimeSnapshot *)> *callbacks = [self.pendingCaptureCompletions copy];
        [self.pendingCaptureCompletions removeAllObjects];
        self.isCapturing = NO;
        [self.apiLock unlock];

        for (void (^cb)(U3DRuntimeSnapshot *) in callbacks) {
            cb(snap);
        }
    };

    dispatch_async(self.workerQueue, ^{
        U3DRuntimeSnapshot *snap = [[U3DRuntimeSnapshot alloc] init];
        snap.capturedAt = [NSDate date];

        if (![self ensureAPIBound]) {
            snap.ready = NO;
            snap.errorMessage = @"未能解析到 il2cpp_* 导出符号（可能非 IL2CPP 包，或 UnityFramework 尚未完成加载）。";
            dispatch_async(dispatch_get_main_queue(), ^{
                self.latestSnapshot = snap;
                finishWithSnapshot(snap);
            });
            return;
        }

        U3DIL2CPPApi api = [self apiSnapshot];
        Il2CppDomain *domain = NULL;
        for (int attempt = 0; attempt < 20; attempt++) {
            domain = api.domain_get();
            if (domain != NULL) break;
            [NSThread sleepForTimeInterval:0.5];
        }
        if (!domain) {
            snap.ready = NO;
            snap.errorMessage = @"il2cpp_domain_get() 仍为空，Unity 运行时尚未初始化。";
            dispatch_async(dispatch_get_main_queue(), ^{
                self.latestSnapshot = snap;
                finishWithSnapshot(snap);
            });
            return;
        }

        bool didAttach = false;
        Il2CppThread *attached = U3DAttachThreadIfNeeded(&api, &didAttach);

        intptr_t slide = 0;
        snap.moduleName = [NSString stringWithUTF8String:api.moduleName] ?: @"UnityFramework";
        snap.moduleBase = api.moduleBase;
        snap.machOImagesReport = U3DBundleImagesReport(api.moduleBase, &slide);
        snap.moduleSlide = slide;

        size_t totalAssemblies = 0;
        const Il2CppAssembly **assemblies = api.domain_get_assemblies(domain, &totalAssemblies);
        if (!assemblies) totalAssemblies = 0;
        NSMutableArray<U3DAssemblySummary *> *asmList = [NSMutableArray arrayWithCapacity:totalAssemblies];
        NSMutableArray<U3DClassEntry *> *classList = [NSMutableArray arrayWithCapacity:8192];

        for (size_t a = 0; a < totalAssemblies; a++) {
            @autoreleasepool {
                const Il2CppImage *img = api.assembly_get_image(assemblies[a]);
                if (!img) continue;
                const char *imgName = api.image_get_name ? api.image_get_name(img) : "UnknownImage";
                size_t classCount = api.image_get_class_count ? api.image_get_class_count(img) : 0;

                U3DAssemblySummary *asmObj = [[U3DAssemblySummary alloc] init];
                asmObj.name = [NSString stringWithUTF8String:(imgName ?: "UnknownImage")] ?: @"UnknownImage";
                asmObj.classCount = classCount;
                asmObj.rawImage = img;
                [asmList addObject:asmObj];

                if (!api.image_get_class) continue;
                for (size_t c = 0; c < classCount; c++) {
                    @autoreleasepool {
                        Il2CppClass *klass = (Il2CppClass *)api.image_get_class(img, c);
                        if (!klass) continue;

                        const char *ns = api.class_get_namespace ? api.class_get_namespace(klass) : "";
                        const char *cname = api.class_get_name ? api.class_get_name(klass) : "Unnamed";
                        const char *kind = "class";
                        if (api.class_is_enum && api.class_is_enum(klass)) kind = "enum";
                        else if (api.class_is_interface && api.class_is_interface(klass)) kind = "interface";
                        else if (api.class_is_valuetype && api.class_is_valuetype(klass)) kind = "struct";

                        Il2CppClass *parent = api.class_get_parent ? api.class_get_parent(klass) : NULL;
                        const char *parentName = (parent && api.class_get_name) ? api.class_get_name(parent) : "";

                        U3DClassEntry *entry = [[U3DClassEntry alloc] init];
                        entry.assemblyName = asmObj.name;
                        entry.namespaceName = [NSString stringWithUTF8String:(ns ?: "")] ?: @"";
                        entry.className = [NSString stringWithUTF8String:(cname ?: "Unnamed")] ?: @"Unnamed";
                        entry.fullName = entry.namespaceName.length > 0
                            ? [NSString stringWithFormat:@"%@.%@", entry.namespaceName, entry.className]
                            : entry.className;
                        entry.kind = [NSString stringWithUTF8String:kind];
                        entry.parentName = [NSString stringWithUTF8String:(parentName ?: "")] ?: @"";
                        entry.lowercaseSearchKey = [[NSString stringWithFormat:@"%@ %@", entry.fullName, entry.assemblyName] lowercaseString];
                        entry.rawClass = klass;
                        [classList addObject:entry];
                    }
                }
            }
        }

        U3DDetachThreadIfAttached(&api, attached, didAttach);

        snap.assemblies = asmList;
        snap.classes = classList;
        snap.totalAssemblies = asmList.count;
        snap.totalClasses = classList.count;
        snap.icallProbeReport = [self formatICallProbeReport:[self probeBuiltinICalls]];
        snap.ready = YES;

        dispatch_async(dispatch_get_main_queue(), ^{
            U3DIL2CPPApi mainApi = [self apiSnapshot];
            NSArray<U3DCameraSnapshot *> *cams = U3DProbeAllCamerasOnMainThread(&mainApi);
            snap.allCameras = cams;
            snap.cameraSnapshot = cams.firstObject ?: [[U3DCameraSnapshot alloc] init];
            self.latestSnapshot = snap;
            finishWithSnapshot(snap);
        });
    });
}

- (void)refreshCameraOnlyWithCompletion:(nullable void (^)(NSArray<U3DCameraSnapshot *> *cameras))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self ensureAPIBound]) {
            U3DCameraSnapshot *empty = [[U3DCameraSnapshot alloc] init];
            empty.diagnosticNote = @"IL2CPP API 未就绪";
            if (completion) completion(@[empty]);
            return;
        }
        U3DIL2CPPApi api = [self apiSnapshot];
        NSArray<U3DCameraSnapshot *> *cams = U3DProbeAllCamerasOnMainThread(&api);
        if (self.latestSnapshot) {
            self.latestSnapshot.allCameras = cams;
            self.latestSnapshot.cameraSnapshot = cams.firstObject ?: [[U3DCameraSnapshot alloc] init];
            self.latestSnapshot.capturedAt = [NSDate date];
        }
        if (completion) completion(cams);
    });
}

- (NSString *)formatDetailForClass:(U3DClassEntry *)entry {
    if (!entry || !entry.rawClass || ![self ensureAPIBound]) {
        return @"// 无法读取类详情";
    }
    U3DIL2CPPApi apiVal = [self apiSnapshot];
    const U3DIL2CPPApi *api = &apiVal;
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);

    Il2CppClass *klass = entry.rawClass;
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"// Assembly: %@\n", entry.assemblyName ?: @"Unknown"];
    if (entry.parentName.length > 0) {
        [out appendFormat:@"%@ %@ : %@ {\n", entry.kind ?: @"class", entry.fullName ?: @"Unnamed", entry.parentName];
    } else {
        [out appendFormat:@"%@ %@ {\n", entry.kind ?: @"class", entry.fullName ?: @"Unnamed"];
    }

    BOOL hasFields = NO;
    if (api->class_get_fields) {
        void *fIter = NULL;
        FieldInfo *field = NULL;
        int fieldGuard = 0;
        while ((field = api->class_get_fields(klass, &fIter)) != NULL && fieldGuard < 16384) {
            fieldGuard++;
            if (!hasFields) {
                [out appendString:@"\n    // --- Fields ---\n"];
                hasFields = YES;
            }
            const char *fname = api->field_get_name ? api->field_get_name(field) : "field";
            const char *safeFName = (fname && fname[0] != '\0') ? fname : "field";
            const Il2CppType *ftype = api->field_get_type ? api->field_get_type(field) : NULL;
            NSString *ftName = U3DCopyTypeNameSafe(api, ftype);
            size_t foff = api->field_get_offset ? api->field_get_offset(field) : 0;
            int fflags = api->field_get_flags ? api->field_get_flags(field) : 0;
            bool isStatic = (fflags & IL2CPP_FIELD_ATTR_STATIC) != 0;
            bool isLiteral = (fflags & IL2CPP_FIELD_ATTR_LITERAL) != 0;

            if (isLiteral) {
                [out appendFormat:@"    const %@ %s; // const\n", ftName, safeFName];
            } else if (isStatic) {
                if (foff == (size_t)-1 || foff == (size_t)UINT32_MAX) {
                    [out appendFormat:@"    static %@ %s; // thread_static\n", ftName, safeFName];
                } else {
                    [out appendFormat:@"    static %@ %s; // static_fields +0x%zx\n", ftName, safeFName, foff];
                }
            } else {
                [out appendFormat:@"    %@ %s; // +0x%zx\n", ftName, safeFName, foff];
            }
        }
    }

    BOOL hasMethods = NO;
    if (api->class_get_methods) {
        void *mIter = NULL;
        const MethodInfo *method = NULL;
        int methodGuard = 0;
        while ((method = api->class_get_methods(klass, &mIter)) != NULL && methodGuard < 16384) {
            methodGuard++;
            if (!hasMethods) {
                [out appendString:@"\n    // --- Methods ---\n"];
                hasMethods = YES;
            }
            const char *mname = api->method_get_name ? api->method_get_name(method) : "method";
            const char *safeMName = (mname && mname[0] != '\0') ? mname : "method";
            uintptr_t va = (uintptr_t)method->methodPointer;
            uintptr_t rva = 0;
            char ownerMod[128] = {0};
            bool isExternal = false;
            U3DResolveAddressLocation(api, va, NULL, &rva, ownerMod, sizeof(ownerMod), &isExternal);
            uint32_t token = api->method_get_token ? api->method_get_token(method) : 0;
            uint32_t mflags = api->method_get_flags ? api->method_get_flags(method, NULL) : 0;
            bool isStatic = (mflags & 0x0010) != 0;

            NSString *retType = U3DCopyTypeNameSafe(api, api->method_get_return_type ? api->method_get_return_type(method) : NULL);
            if (isExternal && ownerMod[0] != '\0') {
                [out appendFormat:@"    // RVA: 0x%lx | VA: 0x%lx | Token: 0x%08X | Module: %s\n",
                                  (unsigned long)rva, (unsigned long)va, token, ownerMod];
            } else {
                [out appendFormat:@"    // RVA: 0x%lx | VA: 0x%lx | Token: 0x%08X\n",
                                  (unsigned long)rva, (unsigned long)va, token];
            }
            [out appendFormat:@"    %@%@ %s(", isStatic ? @"static " : @"", retType, safeMName];

            uint32_t pCount = api->method_get_param_count ? api->method_get_param_count(method) : 0;
            if (pCount > 64) pCount = 64;
            for (uint32_t p = 0; p < pCount; p++) {
                NSString *pType = U3DCopyTypeNameSafe(api, api->method_get_param ? api->method_get_param(method, p) : NULL);
                const char *pName = api->method_get_param_name ? api->method_get_param_name(method, p) : NULL;
                if (p > 0) [out appendString:@", "];
                if (pName && pName[0] != '\0') {
                    [out appendFormat:@"%@ %s", pType, pName];
                } else {
                    [out appendFormat:@"%@ arg%u", pType, p];
                }
            }
            [out appendString:@") { }\n"];
        }
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
    [out appendString:@"}\n"];
    return out;
}

- (nullable NSURL *)writeTempCSDumpForAssembly:(nullable U3DAssemblySummary *)assembly
                                      snapshot:(U3DRuntimeSnapshot *)snapshot {
    if (!snapshot || !snapshot.ready || ![self ensureAPIBound]) return nil;

    U3DIL2CPPApi apiVal = [self apiSnapshot];
    const U3DIL2CPPApi *api = &apiVal;
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);

    NSString *fileName = assembly
        ? [NSString stringWithFormat:@"%@.cs", assembly.name ?: @"Assembly"]
        : @"dump_runtime.cs";
    NSString *safeName = [[[fileName stringByReplacingOccurrencesOfString:@"/" withString:@"_"]
                           stringByReplacingOccurrencesOfString:@"\\" withString:@"_"]
                          stringByReplacingOccurrencesOfString:@".." withString:@"_"];
    NSString *path = [[self tempExportDir] stringByAppendingPathComponent:safeName];

    FILE *fp = fopen(path.UTF8String, "wb");
    if (!fp) {
        U3DDetachThreadIfAttached(api, attached, didAttach);
        return nil;
    }

    NSString *modName = snapshot.moduleName ?: @"Unknown";
    fprintf(fp, "// ============================================================\n");
    fprintf(fp, "// Generated by u3druntime (In-Game Runtime IL2CPP Dumper)\n");
    fprintf(fp, "// Module: %s | Base: 0x%lx | Slide: 0x%lx\n",
            modName.UTF8String,
            (unsigned long)snapshot.moduleBase,
            (unsigned long)snapshot.moduleSlide);
    if (assembly) {
        NSString *asmName = assembly.name ?: @"Unknown";
        fprintf(fp, "// Scope: %s (%lu classes)\n",
                asmName.UTF8String, (unsigned long)assembly.classCount);
    } else {
        fprintf(fp, "// Scope: ALL (%lu assemblies, %lu classes)\n",
                (unsigned long)snapshot.totalAssemblies, (unsigned long)snapshot.totalClasses);
    }
    fprintf(fp, "// ============================================================\n\n");

    if (assembly) {
        for (U3DClassEntry *entry in snapshot.classes) {
            @autoreleasepool {
                if ([entry.assemblyName isEqualToString:assembly.name] && entry.rawClass) {
                    U3DWriteClassToFILE(api, entry.rawClass, fp);
                }
            }
        }
    } else {
        NSString *lastAsm = nil;
        for (U3DClassEntry *entry in snapshot.classes) {
            @autoreleasepool {
                NSString *curAsm = entry.assemblyName ?: @"Unknown";
                if (!lastAsm || ![lastAsm isEqualToString:curAsm]) {
                    lastAsm = curAsm;
                    fprintf(fp, "// ============================================================\n");
                    fprintf(fp, "// Assembly: %s\n", lastAsm.UTF8String);
                    fprintf(fp, "// ============================================================\n\n");
                }
                if (entry.rawClass) {
                    U3DWriteClassToFILE(api, entry.rawClass, fp);
                }
            }
        }
    }

    fclose(fp);
    U3DDetachThreadIfAttached(api, attached, didAttach);
    return [NSURL fileURLWithPath:path];
}

- (void)writeTempCSDumpForAssembly:(nullable U3DAssemblySummary *)assembly
                          snapshot:(U3DRuntimeSnapshot *)snapshot
                        completion:(nullable void (^)(NSURL * _Nullable fileURL))completion {
    dispatch_async(self.workerQueue, ^{
        NSURL *url = [self writeTempCSDumpForAssembly:assembly snapshot:snapshot];
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(url);
            });
        }
    });
}

- (nullable NSURL *)writeTempSummaryForSnapshot:(U3DRuntimeSnapshot *)snapshot {
    if (!snapshot) return nil;
    NSString *path = [[self tempExportDir] stringByAppendingPathComponent:@"summary.txt"];
    BOOL ok = [[snapshot buildSummaryText] writeToFile:path
                                           atomically:YES
                                             encoding:NSUTF8StringEncoding
                                                error:nil];
    return ok ? [NSURL fileURLWithPath:path] : nil;
}

- (nullable NSURL *)writeTempCameraJSONForSnapshot:(U3DRuntimeSnapshot *)snapshot {
    NSData *data = [snapshot buildCameraJSONData];
    if (!data) return nil;
    NSString *path = [[self tempExportDir] stringByAppendingPathComponent:@"camera_snapshot.json"];
    return [data writeToFile:path atomically:YES] ? [NSURL fileURLWithPath:path] : nil;
}

- (void)probeSceneObjectsWithMaxCount:(NSUInteger)maxCount
                           completion:(nullable void (^)(NSArray<U3DSceneObjectEntry *> *objects))completion {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![self ensureAPIBound]) {
            self.latestSceneObjects = @[];
            if (completion) completion(@[]);
            return;
        }
        U3DIL2CPPApi api = [self apiSnapshot];
        NSArray<U3DSceneObjectEntry *> *objs = U3DProbeSceneObjectsOnMainThread(&api, maxCount);
        self.latestSceneObjects = objs;
        if (completion) completion(objs);
    });
}

- (NSString *)inspectComponentsForSceneObject:(U3DSceneObjectEntry *)entry {
    if (![self ensureAPIBound]) return @"// IL2CPP API 未就绪";
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DInspectSceneObjectComponentsOnMainThread(&api, entry);
}

- (NSString *)formatLiveStaticFieldsForClass:(U3DClassEntry *)entry {
    if (!entry || !entry.rawClass || ![self ensureAPIBound]) return @"// 无法读取静态字段";
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DFormatLiveStaticFields(&api, entry.rawClass, entry.fullName);
}

- (nullable NSURL *)writeTempSceneReportForObjects:(NSArray<U3DSceneObjectEntry *> *)objects {
    if (!objects) return nil;
    NSString *path = [[self tempExportDir] stringByAppendingPathComponent:@"scene_objects.txt"];
    BOOL ok = [U3DBuildSceneReportText(objects) writeToFile:path
                                                 atomically:YES
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    return ok ? [NSURL fileURLWithPath:path] : nil;
}

- (U3DICallEntry *)resolveICallByName:(NSString *)icallName {
    U3DICallEntry *entry = [[U3DICallEntry alloc] init];
    entry.category = @"Custom";
    entry.icallName = icallName ?: @"";
    entry.moduleName = @"";
    if (icallName.length == 0 || ![self ensureAPIBound]) return entry;

    U3DIL2CPPApi api = [self apiSnapshot];
    if (!api.resolve_icall) return entry;

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(&api, &didAttach);
    void *fnPtr = api.resolve_icall(icallName.UTF8String);
    U3DDetachThreadIfAttached(&api, attached, didAttach);

    uintptr_t va = (uintptr_t)fnPtr;
    if (va >= 0x10000) {
        entry.resolved = YES;
        entry.va = va;
        uintptr_t rva = 0;
        char modBuf[128] = {0};
        bool isExt = false;
        U3DResolveAddressLocation(&api, va, NULL, &rva, modBuf, sizeof(modBuf), &isExt);
        entry.rva = rva;
        entry.moduleName = modBuf[0] != '\0' ? ([NSString stringWithUTF8String:modBuf] ?: @"") : (api.moduleName[0] != '\0' ? [NSString stringWithUTF8String:api.moduleName] : @"UnityFramework");
        entry.isExternalModule = isExt ? YES : NO;
    }
    return entry;
}

- (NSArray<U3DICallEntry *> *)probeBuiltinICalls {
    NSArray<NSArray<NSString *> *> *targets = @[
        @[@"Camera", @"UnityEngine.Camera::get_worldToCameraMatrix_Injected"],
        @[@"Camera", @"UnityEngine.Camera::get_projectionMatrix_Injected"],
        @[@"Camera", @"UnityEngine.Camera::get_cameraToWorldMatrix_Injected"],
        @[@"Camera", @"UnityEngine.Camera::get_main"],
        @[@"Camera", @"UnityEngine.Camera::get_current"],
        @[@"Camera", @"UnityEngine.Camera::get_allCamerasCount"],
        @[@"Camera", @"UnityEngine.Camera::ViewportPointToRay_Injected"],
        @[@"Camera", @"UnityEngine.Camera::ScreenPointToRay_Injected"],
        @[@"Camera", @"UnityEngine.Camera::WorldToScreenPoint_Injected"],
        @[@"Transform", @"UnityEngine.Transform::get_position_Injected"],
        @[@"Transform", @"UnityEngine.Transform::set_position_Injected"],
        @[@"Transform", @"UnityEngine.Transform::get_localPosition_Injected"],
        @[@"Transform", @"UnityEngine.Transform::get_rotation_Injected"],
        @[@"Transform", @"UnityEngine.Transform::get_localRotation_Injected"],
        @[@"Transform", @"UnityEngine.Transform::get_forward_Injected"],
        @[@"Transform", @"UnityEngine.Transform::get_root"],
        @[@"Transform", @"UnityEngine.Transform::get_parent"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_Raycast_Injected"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_RaycastTest_Injected"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_RaycastNonAlloc_Injected"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_RaycastAll_Injected"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_SphereCast_Injected"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_BoxCast_Injected"],
        @[@"Physics", @"UnityEngine.PhysicsScene::Internal_CapsuleCast_Injected"],
        @[@"Physics", @"UnityEngine.Physics::Raycast_Injected"],
        @[@"Physics", @"UnityEngine.Physics::Internal_RaycastAll"],
        @[@"Runtime", @"UnityEngine.Screen::get_width"],
        @[@"Runtime", @"UnityEngine.Screen::get_height"],
        @[@"Runtime", @"UnityEngine.Time::get_timeScale"],
        @[@"Runtime", @"UnityEngine.Time::set_timeScale"],
        @[@"Runtime", @"UnityEngine.Time::get_deltaTime"],
        @[@"Scene", @"UnityEngine.GameObject::Find"],
        @[@"Scene", @"UnityEngine.Object::FindObjectsOfType"],
        @[@"Scene", @"UnityEngine.SceneManagement.SceneManager::GetActiveScene_Injected"]
    ];
    NSMutableArray<U3DICallEntry *> *results = [NSMutableArray arrayWithCapacity:targets.count];
    for (NSArray<NSString *> *pair in targets) {
        U3DICallEntry *e = [self resolveICallByName:pair[1]];
        e.category = pair[0];
        [results addObject:e];
    }
    return results;
}

- (NSString *)formatICallProbeReport:(NSArray<U3DICallEntry *> *)entries {
    NSMutableString *out = [NSMutableString string];
    [out appendString:@"============================================================\n"];
    [out appendString:@"u3druntime — IL2CPP Internal Call (ICALL) Native 实测定位\n"];
    [out appendString:@"============================================================\n\n"];
    NSUInteger hitCount = 0;
    NSString *lastCat = nil;
    for (U3DICallEntry *e in entries) {
        NSString *cat = e.category.length > 0 ? e.category : @"General";
        if (!lastCat || ![lastCat isEqualToString:cat]) {
            lastCat = cat;
            [out appendFormat:@"--- [%@] ---\n", cat];
        }
        if (e.resolved) {
            hitCount++;
            [out appendFormat:@"[HIT] %@\n      RVA: 0x%-8lx | VA: 0x%-12lx | Module: %@%@\n\n",
                              e.icallName,
                              (unsigned long)e.rva,
                              (unsigned long)e.va,
                              e.moduleName ?: @"Unknown",
                              e.isExternalModule ? @" (External)" : @""];
        } else {
            [out appendFormat:@"[MISS] %@\n\n", e.icallName];
        }
    }
    [out appendFormat:@"命中统计: %lu / %lu\n", (unsigned long)hitCount, (unsigned long)entries.count];
    return out;
}

- (void)sampleScenePositionsForEntries:(NSArray<U3DSceneObjectEntry *> *)entries maxEntries:(NSUInteger)maxEntries {
    [self sampleScenePositionsForEntries:entries sampleSkeleton:NO maxEntries:maxEntries];
}

- (void)sampleScenePositionsForEntries:(NSArray<U3DSceneObjectEntry *> *)entries
                        sampleSkeleton:(BOOL)sampleSkeleton
                            maxEntries:(NSUInteger)maxEntries {
    if (![self ensureAPIBound] || entries.count == 0) return;
    U3DIL2CPPApi api = [self apiSnapshot];
    U3DSampleSceneObjectPositionsAndSkeletonOnMainThread(&api, entries, maxEntries, sampleSkeleton);
}

- (NSArray<U3DSceneObjectEntry *> *)probeVisibleRenderersCharactersOnly:(BOOL)charactersOnly maxResults:(NSUInteger)maxResults {
    return [self probeVisibleRenderersCharactersOnly:charactersOnly includeSkeleton:NO maxResults:maxResults];
}

- (NSArray<U3DSceneObjectEntry *> *)probeVisibleRenderersCharactersOnly:(BOOL)charactersOnly
                                                      includeSkeleton:(BOOL)includeSkeleton
                                                           maxResults:(NSUInteger)maxResults {
    return [self probeVisibleRenderersCharactersOnly:charactersOnly
                                     includeSkeleton:includeSkeleton
                                          maxResults:maxResults
                                     previousEntries:nil
                                         maxBudgetMs:0.0
                                 hasPendingDiscovery:NULL];
}

- (NSArray<U3DSceneObjectEntry *> *)probeVisibleRenderersCharactersOnly:(BOOL)charactersOnly
                                                      includeSkeleton:(BOOL)includeSkeleton
                                                           maxResults:(NSUInteger)maxResults
                                                      previousEntries:(nullable NSArray<U3DSceneObjectEntry *> *)previousEntries
                                                          maxBudgetMs:(double)maxBudgetMs
                                                  hasPendingDiscovery:(nullable BOOL *)outHasPending {
    if (![self ensureAPIBound]) {
        if (outHasPending) *outHasPending = NO;
        return @[];
    }
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DProbeVisibleRenderersIncrementalOnMainThread(&api,
                                                           charactersOnly,
                                                           includeSkeleton,
                                                           maxResults,
                                                           previousEntries,
                                                           maxBudgetMs,
                                                           outHasPending);
}

- (BOOL)fastRefreshCameraSnapshot:(U3DCameraSnapshot *)cam {
    if (![self ensureAPIBound] || !cam) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DFastRefreshCameraSnapshotOnMainThread(&api, cam);
}

- (BOOL)getTimeScale:(float *)outScale {
    if (![self ensureAPIBound]) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DGetTimeScaleOnMainThread(&api, outScale);
}

- (BOOL)setTimeScale:(float)scale {
    if (![self ensureAPIBound]) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DSetTimeScaleOnMainThread(&api, scale);
}

- (BOOL)setCamera:(U3DCameraSnapshot *)cam fieldOfView:(float)fov {
    if (![self ensureAPIBound] || !cam) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DSetCameraFOVOnMainThread(&api, cam, fov);
}

- (BOOL)aimCamera:(U3DCameraSnapshot *)cam atWorldPoint:(U3DVector3)targetWorldPos smoothFactor:(float)smoothFactor {
    if (![self ensureAPIBound] || !cam) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DAimCameraAtWorldPointOnMainThread(&api, cam, targetWorldPos, smoothFactor);
}

- (void)pauseCameraAim {
    U3DPauseCameraAimOnMainThread();
}

- (BOOL)restoreCameraAimState:(U3DCameraSnapshot *)cam {
    if (![self ensureAPIBound] || !cam) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DRestoreCameraAimStateOnMainThread(&api, cam);
}

- (BOOL)updateBulletTrackWithCamera:(nullable U3DCameraSnapshot *)cam
                        targetPoint:(U3DVector3)targetWorldPos
                            enabled:(BOOL)enabled
                           modeNote:(NSString * _Nullable * _Nullable)outModeNote {
    if (![self ensureAPIBound]) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DUpdateBulletTrackOnMainThread(&api, cam, targetWorldPos, enabled, outModeNote);
}

- (void)disableBulletTrack {
    U3DDisableBulletTrackOnMainThread();
}

- (BOOL)setTransformPtr:(uintptr_t)managedTransformPtr position:(U3DVector3)pos {
    if (![self ensureAPIBound] || managedTransformPtr < 0x10000) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DSetTransformPositionOnMainThread(&api, managedTransformPtr, pos);
}

- (NSArray<U3DFieldSnapshotItem *> *)captureFieldSnapshotForSceneObject:(U3DSceneObjectEntry *)entry {
    if (![self ensureAPIBound] || !entry) return @[];
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DCaptureSceneObjectFieldSnapshotOnMainThread(&api, entry);
}

- (NSArray<U3DFieldSnapshotItem *> *)captureStaticFieldSnapshotForClass:(U3DClassEntry *)entry {
    if (![self ensureAPIBound] || !entry || !entry.rawClass) return @[];
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DCaptureClassStaticFieldSnapshotOnMainThread(&api, entry.rawClass);
}

- (BOOL)writeFieldItem:(U3DFieldSnapshotItem *)item valueText:(NSString *)valueText error:(NSString * _Nullable * _Nullable)outError {
    if (![self ensureAPIBound] || !item) return NO;
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DWriteFieldItemValueOnMainThread(&api, item, valueText, outError);
}

- (NSArray<NSDictionary *> *)listZeroArgMethodsForClass:(U3DClassEntry *)entry staticOnly:(BOOL)staticOnly {
    if (![self ensureAPIBound] || !entry || !entry.rawClass) return @[];
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DListZeroArgMethodsForClass(&api, entry.rawClass, staticOnly);
}

- (NSArray<NSDictionary *> *)listMethodsForClass:(U3DClassEntry *)entry maxCount:(NSUInteger)maxCount {
    if (![self ensureAPIBound] || !entry || !entry.rawClass) return @[];
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DListAllMethodsForClass(&api, entry.rawClass, maxCount);
}

- (NSString *)invokeZeroArgMethod:(const MethodInfo *)method onInstance:(uintptr_t)instancePtr {
    if (![self ensureAPIBound] || !method) return @"<无效方法>";
    U3DIL2CPPApi api = [self apiSnapshot];
    return U3DInvokeZeroArgMethodOnMainThread(&api, instancePtr, method);
}

- (nullable NSURL *)writeTempScriptJSONForSnapshot:(U3DRuntimeSnapshot *)snapshot {
    if (!snapshot || !snapshot.ready || ![self ensureAPIBound]) return nil;

    U3DIL2CPPApi apiVal = [self apiSnapshot];
    const U3DIL2CPPApi *api = &apiVal;
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);

    NSString *path = [[self tempExportDir] stringByAppendingPathComponent:@"script_runtime.json"];
    FILE *fp = fopen(path.UTF8String, "wb");
    if (!fp) {
        U3DDetachThreadIfAttached(api, attached, didAttach);
        return nil;
    }

    NSArray<U3DICallEntry *> *icalls = [self probeBuiltinICalls];
    U3DCameraSnapshot *cam = snapshot.cameraSnapshot;

    fprintf(fp, "{\n");
    fprintf(fp, "  \"ImageBase\": %llu,\n", (unsigned long long)snapshot.moduleBase);
    fprintf(fp, "  \"ModuleName\": ");
    U3DWriteJSONEscapedCString(fp, (snapshot.moduleName ?: @"UnityFramework").UTF8String);
    fprintf(fp, ",\n");
    fprintf(fp, "  \"Slide\": %lld,\n", (long long)snapshot.moduleSlide);
    fprintf(fp, "  \"NativeCameraOffsets\": {\n");
    fprintf(fp, "    \"m_CachedPtr\": %zu,\n", cam ? cam.cachedPtrFieldOffset : (size_t)0x10);
    fprintf(fp, "    \"worldToCameraMatrix\": %ld,\n", cam ? (long)cam.probedNativeWorldToCameraOffset : -1L);
    fprintf(fp, "    \"projectionMatrix\": %ld\n", cam ? (long)cam.probedNativeProjectionOffset : -1L);
    fprintf(fp, "  },\n");

    fprintf(fp, "  \"ICalls\": [\n");
    BOOL firstICall = YES;
    for (U3DICallEntry *ic in icalls) {
        if (!ic.resolved) continue;
        if (!firstICall) fprintf(fp, ",\n");
        firstICall = NO;
        fprintf(fp, "    {\"Name\": ");
        U3DWriteJSONEscapedCString(fp, ic.icallName.UTF8String);
        fprintf(fp, ", \"Address\": %llu, \"VA\": %llu, \"Module\": ",
                (unsigned long long)ic.rva, (unsigned long long)ic.va);
        U3DWriteJSONEscapedCString(fp, (ic.moduleName ?: @"").UTF8String);
        fprintf(fp, "}");
    }
    fprintf(fp, "\n  ],\n");

    fprintf(fp, "  \"ScriptMethod\": [\n");
    BOOL firstMethod = YES;
    if (api->class_get_methods) {
        for (U3DClassEntry *entry in snapshot.classes) {
            @autoreleasepool {
                Il2CppClass *klass = entry.rawClass;
                if (!klass || (uintptr_t)klass < 0x10000) continue;
                uintptr_t probe = 0;
                if (!U3DSafeReadMemory((uintptr_t)klass, &probe, sizeof(probe))) continue;

                void *mIter = NULL;
                const MethodInfo *method = NULL;
                int methodGuard = 0;
                while ((method = api->class_get_methods(klass, &mIter)) != NULL && methodGuard < 16384) {
                    methodGuard++;
                    uintptr_t va = (uintptr_t)method->methodPointer;
                    if (va < 0x10000) continue;
                    uintptr_t rva = 0;
                    char ownerMod[128] = {0};
                    bool isExt = false;
                    if (!U3DResolveAddressLocation(api, va, NULL, &rva, ownerMod, sizeof(ownerMod), &isExt)) {
                        continue;
                    }
                    const char *mname = api->method_get_name ? api->method_get_name(method) : "method";
                    const char *safeMName = (mname && mname[0] != '\0') ? mname : "method";
                    NSString *symName = [NSString stringWithFormat:@"%@.%s", entry.fullName ?: @"Unnamed", safeMName];
                    NSString *retType = U3DCopyTypeNameSafe(api, api->method_get_return_type ? api->method_get_return_type(method) : NULL);
                    NSMutableString *sig = [NSMutableString stringWithFormat:@"%@ %@(", retType, symName];
                    uint32_t pCount = api->method_get_param_count ? api->method_get_param_count(method) : 0;
                    if (pCount > 64) pCount = 64;
                    for (uint32_t p = 0; p < pCount; p++) {
                        NSString *pType = U3DCopyTypeNameSafe(api, api->method_get_param ? api->method_get_param(method, p) : NULL);
                        if (p > 0) [sig appendString:@", "];
                        [sig appendString:pType];
                    }
                    [sig appendString:@")"];

                    if (!firstMethod) fprintf(fp, ",\n");
                    firstMethod = NO;
                    fprintf(fp, "    {\"Address\": %llu, \"VA\": %llu, \"Name\": ",
                            (unsigned long long)rva, (unsigned long long)va);
                    U3DWriteJSONEscapedCString(fp, symName.UTF8String);
                    fprintf(fp, ", \"Signature\": ");
                    U3DWriteJSONEscapedCString(fp, sig.UTF8String);
                    if (isExt && ownerMod[0] != '\0') {
                        fprintf(fp, ", \"Module\": ");
                        U3DWriteJSONEscapedCString(fp, ownerMod);
                    }
                    fprintf(fp, "}");
                }
            }
        }
    }
    fprintf(fp, "\n  ],\n  \"ScriptString\": []\n}\n");

    fclose(fp);
    U3DDetachThreadIfAttached(api, attached, didAttach);
    return [NSURL fileURLWithPath:path];
}

- (void)writeTempScriptJSONForSnapshot:(U3DRuntimeSnapshot *)snapshot
                            completion:(nullable void (^)(NSURL * _Nullable fileURL))completion {
    dispatch_async(self.workerQueue, ^{
        NSURL *url = [self writeTempScriptJSONForSnapshot:snapshot];
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(url);
            });
        }
    });
}

@end
