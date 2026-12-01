#import "U3DCameraProbe.h"
#include <math.h>
#include <float.h>
#include <os/lock.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <array>
#include <utility>

static NSInteger U3DScanMatrixOffsetInNativeObject(uintptr_t nativeObj, const U3DMatrix4x4 *targetMat, BOOL *outTransposed) {
    if (outTransposed) *outTransposed = NO;
    if (nativeObj < 0x10000 || !targetMat) return -1;
    bool nonZero = false;
    for (int i = 0; i < 16; i++) {
        if (fabsf(targetMat->m[i]) > 1e-6f) { nonZero = true; break; }
    }
    if (!nonZero) return -1;

    const size_t scanSize = 0x800;
    const size_t chunkSize = 64;
    alignas(16) uint8_t buf[scanSize];
    size_t readableSize = 0;
    while (readableSize < scanSize) {
        if (!U3DSafeReadMemory(nativeObj + readableSize, buf + readableSize, chunkSize)) {
            break;
        }
        readableSize += chunkSize;
    }
    if (readableSize < sizeof(U3DMatrix4x4)) {
        return -1;
    }

    for (size_t off = 0; off + sizeof(U3DMatrix4x4) <= readableSize; off += 4) {
        const float *cand = (const float *)(buf + off);
        bool match = true;
        for (int i = 0; i < 16; i++) {
            if (isnan(cand[i]) || isinf(cand[i]) || fabsf(cand[i] - targetMat->m[i]) > 1e-4f) {
                match = false;
                break;
            }
        }
        if (match) {
            return (NSInteger)off;
        }
    }

    for (size_t off = 0; off + sizeof(U3DMatrix4x4) <= readableSize; off += 4) {
        const float *cand = (const float *)(buf + off);
        bool matchT = true;
        for (int r = 0; r < 4 && matchT; r++) {
            for (int c = 0; c < 4; c++) {
                float cv = cand[r * 4 + c];
                float tv = targetMat->m[c * 4 + r];
                if (isnan(cv) || isinf(cv) || fabsf(cv - tv) > 1e-4f) {
                    matchT = false;
                    break;
                }
            }
        }
        if (matchT) {
            if (outTransposed) *outTransposed = YES;
            return (NSInteger)off;
        }
    }
    return -1;
}

@implementation U3DCameraSnapshot

- (instancetype)init {
    self = [super init];
    if (self) {
        _source = @"none";
        _cameraName = @"";
        _probedNativeWorldToCameraOffset = -1;
        _probedNativeProjectionOffset = -1;
        _diagnosticNote = @"";
    }
    return self;
}

static NSString *FormatMatrix(const U3DMatrix4x4 *mat) {
    return [NSString stringWithFormat:
            @"  [ %9.4f, %9.4f, %9.4f, %9.4f ]\n"
             "  [ %9.4f, %9.4f, %9.4f, %9.4f ]\n"
             "  [ %9.4f, %9.4f, %9.4f, %9.4f ]\n"
             "  [ %9.4f, %9.4f, %9.4f, %9.4f ]",
            mat->m[0], mat->m[4], mat->m[8],  mat->m[12],
            mat->m[1], mat->m[5], mat->m[9],  mat->m[13],
            mat->m[2], mat->m[6], mat->m[10], mat->m[14],
            mat->m[3], mat->m[7], mat->m[11], mat->m[15]];
}

static inline NSNumber *U3DSafeJSONFloat(float v) {
    return isfinite(v) ? @(v) : @(0.0f);
}

static NSArray<NSNumber *> *MatrixToArray(const U3DMatrix4x4 *mat) {
    NSMutableArray<NSNumber *> *arr = [NSMutableArray arrayWithCapacity:16];
    for (int i = 0; i < 16; i++) {
        [arr addObject:U3DSafeJSONFloat(mat->m[i])];
    }
    return arr;
}

- (NSString *)compactLineSummary {
    if (!self.found) {
        return [NSString stringWithFormat:@"[%lu] <not found: %@>",
                (unsigned long)self.cameraIndex, self.diagnosticNote ?: @"none"];
    }
    NSString *projKind = self.orthographic
        ? [NSString stringWithFormat:@"Ortho(%.2f)", isfinite(self.orthographicSize) ? self.orthographicSize : 0.0f]
        : [NSString stringWithFormat:@"Persp(%.1f°)", isfinite(self.fieldOfView) ? self.fieldOfView : 0.0f];
    return [NSString stringWithFormat:@"[%lu] %@ | en=%@ RT=%@ %@ depth=%.1f %dx%d mask=0x%08x native=0x%lx",
            (unsigned long)self.cameraIndex,
            self.cameraName.length > 0 ? self.cameraName : @"<unnamed>",
            self.isEnabled ? @"Y" : @"N",
            self.hasRenderTarget ? @"Y" : @"N",
            projKind,
            isfinite(self.depth) ? self.depth : 0.0f,
            self.pixelWidth,
            self.pixelHeight,
            (uint32_t)self.cullingMask,
            (unsigned long)self.nativeCameraPtr];
}

- (NSString *)formattedReport {
    NSMutableString *s = [NSMutableString string];
    [s appendString:@"=== Unity Camera & Matrix4x4 Runtime Snapshot ===\n"];
    [s appendFormat:@"Found: %@ (%@)\n", self.found ? @"YES" : @"NO", self.source];
    [s appendFormat:@"Screen: %d x %d\n", self.screenWidth, self.screenHeight];
    if (!self.found) {
        if (self.diagnosticNote.length > 0) {
            [s appendFormat:@"Note: %@\n", self.diagnosticNote];
        }
        return s;
    }

    if (self.cameraName.length > 0) {
        [s appendFormat:@"Name: %@ (%lu/%lu) | Enabled: %@ | RT: %@ | Depth: %.1f | Mask: 0x%08x\n",
                        self.cameraName,
                        (unsigned long)(self.cameraIndex + 1),
                        (unsigned long)MAX(1, self.totalCameraCount),
                        self.isEnabled ? @"YES" : @"NO",
                        self.hasRenderTarget ? @"YES" : @"NO",
                        self.depth,
                        (uint32_t)self.cullingMask];
    }
    [s appendFormat:@"Managed Camera*: 0x%lx | Transform*: 0x%lx | Root*: 0x%lx\n",
                    (unsigned long)self.managedCameraPtr,
                    (unsigned long)self.cameraTransformPtr,
                    (unsigned long)self.rootTransformPtr];
    [s appendFormat:@"m_CachedPtr Field Offset: +0x%zx -> Native Camera*: 0x%lx\n",
                    self.cachedPtrFieldOffset, (unsigned long)self.nativeCameraPtr];
    if (self.orthographic) {
        [s appendFormat:@"Mode: Orthographic (Size %.3f, Aspect %.3f) | Pixel: %d x %d | Near: %.4f | Far: %.2f\n",
                        self.orthographicSize, self.aspect, self.pixelWidth, self.pixelHeight, self.nearClipPlane, self.farClipPlane];
    } else {
        [s appendFormat:@"Mode: Perspective (FOV %.2f, Aspect %.3f) | Pixel: %d x %d | Near: %.4f | Far: %.2f\n",
                        self.fieldOfView, self.aspect, self.pixelWidth, self.pixelHeight, self.nearClipPlane, self.farClipPlane];
    }

    if (self.hasPosition) {
        [s appendFormat:@"Transform.position: (%.4f, %.4f, %.4f)\n",
                        self.position.x, self.position.y, self.position.z];
    }
    if (self.hasForward) {
        [s appendFormat:@"Transform.forward : (%.4f, %.4f, %.4f)\n",
                        self.forward.x, self.forward.y, self.forward.z];
    }
    if (self.hasWorldToCamera) {
        NSString *w2cLoc = self.probedNativeWorldToCameraOffset >= 0
            ? [NSString stringWithFormat:@"nativeCam + 0x%lx%@",
               (long)self.probedNativeWorldToCameraOffset,
               self.probedNativeWorldToCameraTransposed ? @" [row-major]" : @""]
            : @"not matched in [0..0x800]";
        [s appendFormat:@"\nworldToCameraMatrix (column-major, probed native offset: %@):\n%@\n",
                        w2cLoc, FormatMatrix(&_worldToCameraMatrix)];
    }
    if (self.hasProjection) {
        NSString *projLoc = self.probedNativeProjectionOffset >= 0
            ? [NSString stringWithFormat:@"nativeCam + 0x%lx%@",
               (long)self.probedNativeProjectionOffset,
               self.probedNativeProjectionTransposed ? @" [row-major]" : @""]
            : @"not matched in [0..0x800]";
        [s appendFormat:@"\nprojectionMatrix (column-major, probed native offset: %@):\n%@\n",
                        projLoc, FormatMatrix(&_projectionMatrix)];
    }
    if (self.hasCameraToWorld) {
        [s appendFormat:@"\ncameraToWorldMatrix (column-major):\n%@\n",
                        FormatMatrix(&_cameraToWorldMatrix)];
    }
    return s;
}

- (NSDictionary *)toJSONDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"found"] = @(self.found);
    d[@"source"] = self.source ?: @"none";
    d[@"cameraName"] = self.cameraName ?: @"";
    d[@"enabled"] = @(self.isEnabled);
    d[@"hasRenderTarget"] = @(self.hasRenderTarget);
    d[@"orthographic"] = @(self.orthographic);
    d[@"orthographicSize"] = U3DSafeJSONFloat(self.orthographicSize);
    d[@"depth"] = U3DSafeJSONFloat(self.depth);
    d[@"cullingMask"] = @(self.cullingMask);
    d[@"aspect"] = U3DSafeJSONFloat(self.aspect);
    d[@"screenWidth"] = @(self.screenWidth);
    d[@"screenHeight"] = @(self.screenHeight);
    d[@"managedCameraPtr"] = [NSString stringWithFormat:@"0x%lx", (unsigned long)self.managedCameraPtr];
    d[@"nativeCameraPtr"] = [NSString stringWithFormat:@"0x%lx", (unsigned long)self.nativeCameraPtr];
    d[@"cameraTransformPtr"] = [NSString stringWithFormat:@"0x%lx", (unsigned long)self.cameraTransformPtr];
    d[@"rootTransformPtr"] = [NSString stringWithFormat:@"0x%lx", (unsigned long)self.rootTransformPtr];
    d[@"cachedPtrFieldOffset"] = [NSString stringWithFormat:@"0x%zx", self.cachedPtrFieldOffset];
    d[@"pixelWidth"] = @(self.pixelWidth);
    d[@"pixelHeight"] = @(self.pixelHeight);
    d[@"fieldOfView"] = U3DSafeJSONFloat(self.fieldOfView);
    d[@"nearClipPlane"] = U3DSafeJSONFloat(self.nearClipPlane);
    d[@"farClipPlane"] = U3DSafeJSONFloat(self.farClipPlane);
    if (self.hasPosition) {
        d[@"position"] = @[U3DSafeJSONFloat(self.position.x), U3DSafeJSONFloat(self.position.y), U3DSafeJSONFloat(self.position.z)];
    }
    if (self.hasForward) {
        d[@"forward"] = @[U3DSafeJSONFloat(self.forward.x), U3DSafeJSONFloat(self.forward.y), U3DSafeJSONFloat(self.forward.z)];
    }
    if (self.hasWorldToCamera) {
        d[@"worldToCameraMatrix"] = MatrixToArray(&_worldToCameraMatrix);
        if (self.probedNativeWorldToCameraOffset >= 0) {
            d[@"probedNativeWorldToCameraOffset"] = [NSString stringWithFormat:@"0x%lx", (long)self.probedNativeWorldToCameraOffset];
            d[@"probedNativeWorldToCameraTransposed"] = @(self.probedNativeWorldToCameraTransposed);
        }
    }
    if (self.hasProjection) {
        d[@"projectionMatrix"] = MatrixToArray(&_projectionMatrix);
        if (self.probedNativeProjectionOffset >= 0) {
            d[@"probedNativeProjectionOffset"] = [NSString stringWithFormat:@"0x%lx", (long)self.probedNativeProjectionOffset];
            d[@"probedNativeProjectionTransposed"] = @(self.probedNativeProjectionTransposed);
        }
    }
    if (self.hasCameraToWorld) {
        d[@"cameraToWorldMatrix"] = MatrixToArray(&_cameraToWorldMatrix);
    }
    if (self.diagnosticNote.length > 0) {
        d[@"note"] = self.diagnosticNote;
    }
    return d;
}

@end

static void U3DBuildCameraMatricesFromTransform(U3DVector3 pos,
                                              U3DVector3 right,
                                              U3DVector3 up,
                                              U3DVector3 fwd,
                                              BOOL orthographic,
                                              float fovDeg,
                                              float orthoSize,
                                              float aspect,
                                              float nearClip,
                                              float farClip,
                                              U3DMatrix4x4 *outView,
                                              U3DMatrix4x4 *outProj,
                                              U3DMatrix4x4 *outCamToWorld) {
    auto norm3 = [](U3DVector3 v, U3DVector3 defV) -> U3DVector3 {
        float l = sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
        if (isnan(l) || isinf(l) || l < 1e-5f) return defV;
        return (U3DVector3){ v.x / l, v.y / l, v.z / l };
    };
    fwd = norm3(fwd, (U3DVector3){0, 0, 1});
    float rLen2 = right.x * right.x + right.y * right.y + right.z * right.z;
    if (isnan(rLen2) || isinf(rLen2) || rLen2 < 1e-6f) {
        U3DVector3 worldUp = (fabsf(fwd.y) < 0.99f) ? (U3DVector3){0, 1, 0} : (U3DVector3){0, 0, 1};
        right = (U3DVector3){
            worldUp.y * fwd.z - worldUp.z * fwd.y,
            worldUp.z * fwd.x - worldUp.x * fwd.z,
            worldUp.x * fwd.y - worldUp.y * fwd.x
        };
    }
    right = norm3(right, (U3DVector3){1, 0, 0});
    float uLen2 = up.x * up.x + up.y * up.y + up.z * up.z;
    if (isnan(uLen2) || isinf(uLen2) || uLen2 < 1e-6f) {
        up = (U3DVector3){
            fwd.y * right.z - fwd.z * right.y,
            fwd.z * right.x - fwd.x * right.z,
            fwd.x * right.y - fwd.y * right.x
        };
    }
    up = norm3(up, (U3DVector3){0, 1, 0});

    if (outView) {
        U3DMatrix4x4 v = {};
        // Unity 相机空间朝向 -Z，其中 +X=右、+Y=上、+Z=-前
        v.m[0] = right.x;  v.m[4] = right.y;  v.m[8]  = right.z;  v.m[12] = -(right.x * pos.x + right.y * pos.y + right.z * pos.z);
        v.m[1] = up.x;     v.m[5] = up.y;     v.m[9]  = up.z;     v.m[13] = -(up.x * pos.x + up.y * pos.y + up.z * pos.z);
        v.m[2] = -fwd.x;   v.m[6] = -fwd.y;   v.m[10] = -fwd.z;   v.m[14] =  (fwd.x * pos.x + fwd.y * pos.y + fwd.z * pos.z);
        v.m[3] = 0.0f;     v.m[7] = 0.0f;     v.m[11] = 0.0f;     v.m[15] = 1.0f;
        *outView = v;
    }

    if (outCamToWorld) {
        U3DMatrix4x4 c2w = {};
        c2w.m[0] = right.x; c2w.m[4] = up.x; c2w.m[8]  = -fwd.x; c2w.m[12] = pos.x;
        c2w.m[1] = right.y; c2w.m[5] = up.y; c2w.m[9]  = -fwd.y; c2w.m[13] = pos.y;
        c2w.m[2] = right.z; c2w.m[6] = up.z; c2w.m[10] = -fwd.z; c2w.m[14] = pos.z;
        c2w.m[3] = 0.0f;    c2w.m[7] = 0.0f; c2w.m[11] = 0.0f;   c2w.m[15] = 1.0f;
        *outCamToWorld = c2w;
    }

    if (outProj) {
        U3DMatrix4x4 p = {};
        float asp = (!isnan(aspect) && aspect > 0.1f && aspect < 10.0f) ? aspect : (16.0f / 9.0f);
        float zNear = (!isnan(nearClip) && nearClip > 0.001f) ? nearClip : 0.03f;
        float zFar = (!isnan(farClip) && farClip > zNear + 0.1f) ? farClip : 1000.0f;
        if (orthographic) {
            float halfH = (!isnan(orthoSize) && orthoSize > 0.01f) ? orthoSize : 5.0f;
            float halfW = halfH * asp;
            p.m[0]  = 1.0f / halfW;
            p.m[5]  = 1.0f / halfH;
            p.m[10] = -2.0f / (zFar - zNear);
            p.m[14] = -(zFar + zNear) / (zFar - zNear);
            p.m[15] = 1.0f;
        } else {
            float fov = (!isnan(fovDeg) && fovDeg > 1.0f && fovDeg < 179.0f) ? fovDeg : 60.0f;
            float halfRad = fov * 0.5f * (float)(M_PI / 180.0);
            float f = 1.0f / tanf(halfRad);
            p.m[0]  = f / asp;
            p.m[5]  = f;
            p.m[10] = -(zFar + zNear) / (zFar - zNear);
            p.m[11] = -1.0f;
            p.m[14] = -(2.0f * zFar * zNear) / (zFar - zNear);
        }
        *outProj = p;
    }
}

typedef void (*U3DIcallCamGetMat4Fn)(Il2CppObject *cam, U3DMatrix4x4 *outMat);
typedef void (*U3DIcallTransGetVec3Fn)(Il2CppObject *tr, U3DVector3 *outVec);
typedef void (*U3DIcallTransGetQuatFn)(Il2CppObject *tr, U3DQuaternion *outQuat);

static inline U3DVector3 U3DRotateLocalAxis(U3DQuaternion q, U3DVector3 v) {
    float l = sqrtf(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    if (l > 1e-6f) { q.x /= l; q.y /= l; q.z /= l; q.w /= l; }
    else { return v; }
    float tx = 2.0f * (q.y * v.z - q.z * v.y);
    float ty = 2.0f * (q.z * v.x - q.x * v.z);
    float tz = 2.0f * (q.x * v.y - q.y * v.x);
    return (U3DVector3){
        v.x + q.w * tx + (q.y * tz - q.z * ty),
        v.y + q.w * ty + (q.z * tx - q.x * tz),
        v.z + q.w * tz + (q.x * ty - q.y * tx)
    };
}

static U3DCameraSnapshot *U3DPopulateSnapshotForCamera(const U3DIL2CPPApi *api,
                                                      Il2CppClass *camCls,
                                                      Il2CppClass *objCls,
                                                      Il2CppClass *behCls,
                                                      Il2CppClass *compCls,
                                                      Il2CppClass *transCls,
                                                      Il2CppObject *camObj,
                                                      NSString *sourceLabel,
                                                      int screenW,
                                                      int screenH,
                                                      size_t cachedOff) {
    U3DCameraSnapshot *snap = [[U3DCameraSnapshot alloc] init];
    snap.found = YES;
    snap.source = sourceLabel;
    snap.screenWidth = screenW;
    snap.screenHeight = screenH;
    snap.managedCameraPtr = (uintptr_t)camObj;
    snap.cachedPtrFieldOffset = cachedOff;

    uintptr_t nativeCam = 0;
    if (U3DSafeReadMemory((uintptr_t)camObj + cachedOff, &nativeCam, sizeof(nativeCam))) {
        snap.nativeCameraPtr = nativeCam;
    }

    if (objCls && api->class_get_method_from_name) {
        const MethodInfo *mGetName = api->class_get_method_from_name(objCls, "get_name", 0);
        if (mGetName) {
            Il2CppObject *nameStr = U3DInvokeObjectSafe(api, mGetName, camObj, NULL);
            if (nameStr) {
                snap.cameraName = U3DReadIl2CppStringSafe(api, (Il2CppString *)nameStr, 4095);
            }
        }
    }

    bool enabledVal = true;
    if (behCls && api->class_get_method_from_name) {
        const MethodInfo *mEnabled = api->class_get_method_from_name(behCls, "get_enabled", 0);
        uint8_t b = 1;
        if (mEnabled && U3DInvokeUnboxSafe(api, mEnabled, camObj, NULL, &b, sizeof(b))) {
            enabledVal = (b != 0);
        }
    }
    snap.isEnabled = enabledVal;

    if (api->class_get_method_from_name) {
        const MethodInfo *mGetTargetTex = api->class_get_method_from_name(camCls, "get_targetTexture", 0);
        if (mGetTargetTex) {
            Il2CppObject *rt = U3DInvokeObjectSafe(api, mGetTargetTex, camObj, NULL);
            uintptr_t rtNative = 0;
            if (rt && U3DSafeReadMemory((uintptr_t)rt + cachedOff, &rtNative, sizeof(rtNative)) && rtNative >= 0x10000) {
                snap.hasRenderTarget = YES;
            }
        }
    }

    float fVal = 0;
    int iVal = 0;
    uint8_t bVal = 0;
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_orthographic", 0), camObj, NULL, &bVal, sizeof(bVal))) {
        snap.orthographic = (bVal != 0);
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_orthographicSize", 0), camObj, NULL, &fVal, sizeof(fVal))) {
        snap.orthographicSize = fVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_depth", 0), camObj, NULL, &fVal, sizeof(fVal))) {
        snap.depth = fVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_cullingMask", 0), camObj, NULL, &iVal, sizeof(iVal))) {
        snap.cullingMask = iVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_fieldOfView", 0), camObj, NULL, &fVal, sizeof(fVal))) {
        snap.fieldOfView = fVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_nearClipPlane", 0), camObj, NULL, &fVal, sizeof(fVal))) {
        snap.nearClipPlane = fVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_farClipPlane", 0), camObj, NULL, &fVal, sizeof(fVal))) {
        snap.farClipPlane = fVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_pixelWidth", 0), camObj, NULL, &iVal, sizeof(iVal))) {
        snap.pixelWidth = iVal;
    }
    if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(camCls, "get_pixelHeight", 0), camObj, NULL, &iVal, sizeof(iVal))) {
        snap.pixelHeight = iVal;
    }

    U3DMatrix4x4 mat;
    const MethodInfo *mGetW2C = api->class_get_method_from_name(camCls, "get_worldToCameraMatrix", 0);
    const MethodInfo *mGetProj = api->class_get_method_from_name(camCls, "get_projectionMatrix", 0);
    const MethodInfo *mGetC2W = api->class_get_method_from_name(camCls, "get_cameraToWorldMatrix", 0);
    U3DIcallCamGetMat4Fn icW2C = api->resolve_icall ? (U3DIcallCamGetMat4Fn)api->resolve_icall("UnityEngine.Camera::get_worldToCameraMatrix_Injected") : NULL;
    U3DIcallCamGetMat4Fn icProj = api->resolve_icall ? (U3DIcallCamGetMat4Fn)api->resolve_icall("UnityEngine.Camera::get_projectionMatrix_Injected") : NULL;
    U3DIcallCamGetMat4Fn icC2W = api->resolve_icall ? (U3DIcallCamGetMat4Fn)api->resolve_icall("UnityEngine.Camera::get_cameraToWorldMatrix_Injected") : NULL;

    bool gotW2CFromIcall = false, gotProjFromIcall = false;
    if (mGetW2C && U3DInvokeUnboxSafe(api, mGetW2C, camObj, NULL, &mat, sizeof(mat))) {
        snap.hasWorldToCamera = YES;
        snap.worldToCameraMatrix = mat;
    } else if (icW2C) {
        icW2C(camObj, &mat);
        if (!isnan(mat.m[0]) && !isnan(mat.m[15])) {
            snap.hasWorldToCamera = YES;
            snap.worldToCameraMatrix = mat;
            gotW2CFromIcall = true;
        }
    }
    if (snap.hasWorldToCamera && nativeCam != 0) {
        U3DMatrix4x4 tmpM = snap.worldToCameraMatrix;
        BOOL w2cTransposed = NO;
        snap.probedNativeWorldToCameraOffset = U3DScanMatrixOffsetInNativeObject(nativeCam, &tmpM, &w2cTransposed);
        snap.probedNativeWorldToCameraTransposed = w2cTransposed;
    }

    if (mGetProj && U3DInvokeUnboxSafe(api, mGetProj, camObj, NULL, &mat, sizeof(mat))) {
        snap.hasProjection = YES;
        snap.projectionMatrix = mat;
    } else if (icProj) {
        icProj(camObj, &mat);
        if (!isnan(mat.m[0]) && !isnan(mat.m[5])) {
            snap.hasProjection = YES;
            snap.projectionMatrix = mat;
            gotProjFromIcall = true;
        }
    }
    if (snap.hasProjection && nativeCam != 0) {
        U3DMatrix4x4 tmpM = snap.projectionMatrix;
        BOOL projTransposed = NO;
        snap.probedNativeProjectionOffset = U3DScanMatrixOffsetInNativeObject(nativeCam, &tmpM, &projTransposed);
        snap.probedNativeProjectionTransposed = projTransposed;
    }

    if (mGetC2W && U3DInvokeUnboxSafe(api, mGetC2W, camObj, NULL, &mat, sizeof(mat))) {
        snap.hasCameraToWorld = YES;
        snap.cameraToWorldMatrix = mat;
    } else if (icC2W) {
        icC2W(camObj, &mat);
        if (!isnan(mat.m[0]) && !isnan(mat.m[15])) {
            snap.hasCameraToWorld = YES;
            snap.cameraToWorldMatrix = mat;
        }
    }

    float aspectVal = 0.0f;
    const MethodInfo *mAspect = api->class_get_method_from_name(camCls, "get_aspect", 0);
    if (mAspect && U3DInvokeUnboxSafe(api, mAspect, camObj, NULL, &fVal, sizeof(fVal)) && !isnan(fVal) && fVal > 0.1f && fVal < 10.0f) {
        aspectVal = fVal;
    } else if (snap.pixelWidth > 0 && snap.pixelHeight > 0) {
        aspectVal = (float)snap.pixelWidth / (float)snap.pixelHeight;
    } else if (screenW > 0 && screenH > 0) {
        aspectVal = (float)screenW / (float)screenH;
    }
    snap.aspect = aspectVal;

    if (compCls && transCls) {
        const MethodInfo *mGetTrans = api->class_get_method_from_name(compCls, "get_transform", 0);
        const MethodInfo *mGetParent = api->class_get_method_from_name(transCls, "get_parent", 0);
        const MethodInfo *mGetNameTr = (objCls && api->class_get_method_from_name) ? api->class_get_method_from_name(objCls, "get_name", 0) : NULL;
        Il2CppObject *transObj = U3DInvokeObjectSafe(api, mGetTrans, camObj, NULL);
        if (transObj) {
            snap.cameraTransformPtr = (uintptr_t)transObj;
            const MethodInfo *mGetRoot = api->class_get_method_from_name(transCls, "get_root", 0);
            if (mGetRoot) {
                Il2CppObject *rootObj = U3DInvokeObjectSafe(api, mGetRoot, transObj, NULL);
                if (rootObj) {
                    snap.rootTransformPtr = (uintptr_t)rootObj;
                }
            }
            NSMutableArray<NSNumber *> *ancestors = [NSMutableArray arrayWithObject:@((uintptr_t)transObj)];
            Il2CppObject *curAnc = transObj;
            for (int depth = 0; depth < 3 && mGetParent; depth++) {
                Il2CppObject *parentTr = U3DInvokeObjectSafe(api, mGetParent, curAnc, NULL);
                if (!U3DVerifyManagedObject((uintptr_t)parentTr, transCls, true, api, cachedOff, 0, NULL)) break;
                if (mGetNameTr) {
                    Il2CppObject *pNameObj = U3DInvokeObjectSafe(api, mGetNameTr, parentTr, NULL);
                    NSString *pName = pNameObj ? [U3DReadIl2CppStringSafe(api, (Il2CppString *)pNameObj, 128) lowercaseString] : @"";
                    if ([pName isEqualToString:@"game"] || [pName isEqualToString:@"level"] ||
                        [pName isEqualToString:@"world"] || [pName isEqualToString:@"scene"] ||
                        [pName isEqualToString:@"map"] || [pName isEqualToString:@"stage"] ||
                        [pName isEqualToString:@"entities"] || [pName isEqualToString:@"players"] ||
                        [pName isEqualToString:@"enemies"] || [pName containsString:@"gamemanager"]) {
                        break;
                    }
                }
                [ancestors addObject:@((uintptr_t)parentTr)];
                curAnc = parentTr;
            }
            snap.closeAncestorTransformPtrs = ancestors;

            U3DVector3 pos = {0, 0, 0}, right = {0, 0, 0}, up = {0, 0, 0}, fwd = {0, 0, 0};
            U3DIcallTransGetVec3Fn icPos = api->resolve_icall ? (U3DIcallTransGetVec3Fn)api->resolve_icall("UnityEngine.Transform::get_position_Injected") : NULL;
            U3DIcallTransGetQuatFn icRot = api->resolve_icall ? (U3DIcallTransGetQuatFn)api->resolve_icall("UnityEngine.Transform::get_rotation_Injected") : NULL;
            if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(transCls, "get_position", 0), transObj, NULL, &pos, sizeof(pos))) {
                snap.hasPosition = YES;
                snap.position = pos;
            } else if (icPos) {
                icPos(transObj, &pos);
                if (!isnan(pos.x) && !isnan(pos.y) && !isnan(pos.z)) {
                    snap.hasPosition = YES;
                    snap.position = pos;
                }
            }

            if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(transCls, "get_forward", 0), transObj, NULL, &fwd, sizeof(fwd))) {
                snap.hasForward = YES;
                snap.forward = fwd;
            }
            U3DInvokeUnboxSafe(api, api->class_get_method_from_name(transCls, "get_right", 0), transObj, NULL, &right, sizeof(right));
            U3DInvokeUnboxSafe(api, api->class_get_method_from_name(transCls, "get_up", 0), transObj, NULL, &up, sizeof(up));
            if (!snap.hasForward) {
                U3DQuaternion rot = {0, 0, 0, 1};
                bool gotRot = U3DInvokeUnboxSafe(api, api->class_get_method_from_name(transCls, "get_rotation", 0), transObj, NULL, &rot, sizeof(rot));
                if (!gotRot && icRot) { icRot(transObj, &rot); gotRot = !isnan(rot.w); }
                if (gotRot) {
                    right = U3DRotateLocalAxis(rot, (U3DVector3){1, 0, 0});
                    up    = U3DRotateLocalAxis(rot, (U3DVector3){0, 1, 0});
                    fwd   = U3DRotateLocalAxis(rot, (U3DVector3){0, 0, 1});
                    snap.hasForward = YES;
                    snap.forward = fwd;
                }
            }

            if ((!snap.hasWorldToCamera || !snap.hasProjection) && snap.hasPosition && snap.hasForward) {
                U3DMatrix4x4 recView = {}, recProj = {}, recC2W = {};
                U3DBuildCameraMatricesFromTransform(snap.position, right, up, snap.forward,
                                                    snap.orthographic, snap.fieldOfView, snap.orthographicSize,
                                                    aspectVal, snap.nearClipPlane, snap.farClipPlane,
                                                    &recView, &recProj, &recC2W);
                bool usedFallback = false;
                if (!snap.hasWorldToCamera) {
                    snap.worldToCameraMatrix = recView;
                    snap.hasWorldToCamera = YES;
                    usedFallback = true;
                }
                if (!snap.hasProjection) {
                    snap.projectionMatrix = recProj;
                    snap.hasProjection = YES;
                    usedFallback = true;
                }
                if (!snap.hasCameraToWorld) {
                    snap.cameraToWorldMatrix = recC2W;
                    snap.hasCameraToWorld = YES;
                }
                if (usedFallback) {
                    snap.source = [snap.source stringByAppendingString:@" [TR+FOV]"];
                }
            } else if (gotW2CFromIcall || gotProjFromIcall) {
                snap.source = [snap.source stringByAppendingString:@" [ICALL]"];
            }
        }
    }

    return snap;
}

static BOOL U3DIsOverlayCameraName(NSString *name) {
    if (name.length == 0) return NO;
    NSString *low = [name lowercaseString];
    return ([low containsString:@"wpon"] ||
            [low containsString:@"weapon"] ||
            [low containsString:@"viewmodel"] ||
            [low containsString:@"uicamera"] ||
            [low containsString:@"ui_cam"] ||
            [low containsString:@"hud"] ||
            [low containsString:@"minimap"] ||
            [low containsString:@"radar"] ||
            [low containsString:@"shadow"] ||
            [low containsString:@"skybox"]);
}

NSArray<U3DCameraSnapshot *> *U3DProbeAllCamerasOnMainThread(const U3DIL2CPPApi *api) {
    if (!api || !api->resolved || !api->runtime_invoke) {
        U3DCameraSnapshot *err = [[U3DCameraSnapshot alloc] init];
        err.diagnosticNote = @"IL2CPP runtime_invoke 不可用";
        return @[err];
    }

    bool didAttach = false;
    Il2CppThread *attachedThread = U3DAttachThreadIfNeeded(api, &didAttach);

    int screenW = 0, screenH = 0;
    Il2CppClass *screenCls = U3DFindClassByName(api, "UnityEngine", "Screen");
    if (screenCls && api->class_get_method_from_name) {
        int w = 0, h = 0;
        if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(screenCls, "get_width", 0), NULL, NULL, &w, sizeof(w))) screenW = w;
        if (U3DInvokeUnboxSafe(api, api->class_get_method_from_name(screenCls, "get_height", 0), NULL, NULL, &h, sizeof(h))) screenH = h;
    }

    Il2CppClass *camCls = U3DFindClassByName(api, "UnityEngine", "Camera");
    if (!camCls || !api->class_get_method_from_name) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        U3DCameraSnapshot *err = [[U3DCameraSnapshot alloc] init];
        err.screenWidth = screenW;
        err.screenHeight = screenH;
        err.diagnosticNote = @"未找到 UnityEngine.Camera 类";
        return @[err];
    }

    Il2CppClass *objCls = U3DFindClassByName(api, "UnityEngine", "Object");
    Il2CppClass *behCls = U3DFindClassByName(api, "UnityEngine", "Behaviour");
    Il2CppClass *compCls = U3DFindClassByName(api, "UnityEngine", "Component");
    Il2CppClass *transCls = U3DFindClassByName(api, "UnityEngine", "Transform");
    Il2CppClass *resCls = U3DFindClassByName(api, "UnityEngine", "Resources");

    size_t cachedOff = 0x10;
    if (objCls && api->class_get_field_from_name && api->field_get_offset) {
        FieldInfo *fCached = api->class_get_field_from_name(objCls, "m_CachedPtr");
        if (fCached) cachedOff = api->field_get_offset(fCached);
    }

    NSMutableOrderedSet<NSNumber *> *seenPtrs = [NSMutableOrderedSet orderedSet];
    NSMutableDictionary<NSNumber *, NSString *> *sourceByPtr = [NSMutableDictionary dictionary];

    void (^addCam)(Il2CppObject *, NSString *) = ^(Il2CppObject *obj, NSString *src) {
        if (!obj) return;
        uintptr_t p = (uintptr_t)obj;
        if (p < 0x10000) return;
        uintptr_t nativePtr = 0;
        if (!U3DSafeReadMemory(p + cachedOff, &nativePtr, sizeof(nativePtr)) || nativePtr < 0x10000) {
            return;
        }
        NSNumber *key = @(p);
        if (![seenPtrs containsObject:key]) {
            [seenPtrs addObject:key];
            sourceByPtr[key] = src;
        }
    };

    const MethodInfo *mGetMain = api->class_get_method_from_name(camCls, "get_main", 0);
    if (mGetMain) {
        addCam(U3DInvokeObjectSafe(api, mGetMain, NULL, NULL), @"Camera.main");
    }

    const MethodInfo *mGetCurrent = api->class_get_method_from_name(camCls, "get_current", 0);
    if (mGetCurrent) {
        addCam(U3DInvokeObjectSafe(api, mGetCurrent, NULL, NULL), @"Camera.current");
    }

    const MethodInfo *mAllCams = api->class_get_method_from_name(camCls, "get_allCameras", 0);
    if (mAllCams) {
        Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mAllCams, NULL, NULL);
        for (NSValue *v in U3DExtractObjectArraySafe(api, arr, 64)) {
            addCam((Il2CppObject *)v.pointerValue, @"Camera.allCameras");
        }
    } else if (api->array_new) {
        const MethodInfo *mCount = api->class_get_method_from_name(camCls, "get_allCamerasCount", 0);
        const MethodInfo *mFill = api->class_get_method_from_name(camCls, "GetAllCameras", 1);
        int camCount = 0;
        if (mCount && mFill && U3DInvokeUnboxSafe(api, mCount, NULL, NULL, &camCount, sizeof(camCount)) && camCount > 0) {
            if (camCount > 64) camCount = 64;
            Il2CppArray *arr = api->array_new(camCls, (uintptr_t)camCount);
            if (arr) {
                void *args[1] = { arr };
                int filled = 0;
                if (U3DInvokeUnboxSafe(api, mFill, NULL, args, &filled, sizeof(filled))) {
                    for (NSValue *v in U3DExtractObjectArraySafe(api, arr, 64)) {
                        addCam((Il2CppObject *)v.pointerValue, @"Camera.GetAllCameras");
                    }
                }
            }
        }
    }

    if (api->class_get_type && api->type_get_object) {
        const Il2CppType *camType = api->class_get_type(camCls);
        Il2CppObject *sysTypeObj = camType ? api->type_get_object(camType) : NULL;
        if (sysTypeObj) {
            if (objCls) {
                const char *find2Types[2] = { "System.Type", "System.Boolean" };
                const MethodInfo *mFind2 = U3DFindMethodWithParamNames(api, objCls, "FindObjectsOfType", 2, find2Types);
                if (mFind2) {
                    uint8_t includeInactive = 1;
                    void *args[2] = { sysTypeObj, &includeInactive };
                    Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mFind2, NULL, args);
                    for (NSValue *v in U3DExtractObjectArraySafe(api, arr, 64)) {
                        addCam((Il2CppObject *)v.pointerValue, @"FindObjectsOfType");
                    }
                } else {
                    const char *find1Types[1] = { "System.Type" };
                    const MethodInfo *mFind1 = U3DFindMethodWithParamNames(api, objCls, "FindObjectsOfType", 1, find1Types);
                    if (mFind1) {
                        void *args[1] = { sysTypeObj };
                        Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mFind1, NULL, args);
                        for (NSValue *v in U3DExtractObjectArraySafe(api, arr, 64)) {
                            addCam((Il2CppObject *)v.pointerValue, @"FindObjectsOfType");
                        }
                    }
                }
            }
            if (seenPtrs.count == 0 && resCls) {
                const MethodInfo *mResAll = api->class_get_method_from_name(resCls, "FindObjectsOfTypeAll", 1);
                if (mResAll) {
                    void *args[1] = { sysTypeObj };
                    Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mResAll, NULL, args);
                    for (NSValue *v in U3DExtractObjectArraySafe(api, arr, 64)) {
                        addCam((Il2CppObject *)v.pointerValue, @"Resources.FindObjectsOfTypeAll");
                    }
                }
            }
        }
    }

    if (seenPtrs.count == 0) {
        U3DDetachThreadIfAttached(api, attachedThread, didAttach);
        U3DCameraSnapshot *none = [[U3DCameraSnapshot alloc] init];
        none.screenWidth = screenW;
        none.screenHeight = screenH;
        none.diagnosticNote = @"Camera.main / allCameras / FindObjectsOfType 均为空（可能处于纯加载过渡帧，请稍后刷新）";
        return @[none];
    }

    NSMutableArray<U3DCameraSnapshot *> *results = [NSMutableArray arrayWithCapacity:seenPtrs.count];
    for (NSNumber *ptrNum in seenPtrs) {
        Il2CppObject *camObj = (Il2CppObject *)(uintptr_t)ptrNum.unsignedLongLongValue;
        NSString *src = sourceByPtr[ptrNum] ?: @"Camera";
        U3DCameraSnapshot *snap = U3DPopulateSnapshotForCamera(api, camCls, objCls, behCls, compCls, transCls,
                                                               camObj, src, screenW, screenH, cachedOff);
        [results addObject:snap];
    }

    U3DDetachThreadIfAttached(api, attachedThread, didAttach);

    [results sortUsingComparator:^NSComparisonResult(U3DCameraSnapshot *a, U3DCameraSnapshot *b) {
        if (a.isEnabled != b.isEnabled) return a.isEnabled ? NSOrderedAscending : NSOrderedDescending;
        if (a.hasRenderTarget != b.hasRenderTarget) return !a.hasRenderTarget ? NSOrderedAscending : NSOrderedDescending;
        BOOL aOvl = U3DIsOverlayCameraName(a.cameraName);
        BOOL bOvl = U3DIsOverlayCameraName(b.cameraName);
        if (aOvl != bOvl) return !aOvl ? NSOrderedAscending : NSOrderedDescending;
        BOOL aHasArea = (a.pixelWidth > 0 && a.pixelHeight > 0);
        BOOL bHasArea = (b.pixelWidth > 0 && b.pixelHeight > 0);
        if (aHasArea != bHasArea) return aHasArea ? NSOrderedAscending : NSOrderedDescending;
        if (a.orthographic != b.orthographic) return !a.orthographic ? NSOrderedAscending : NSOrderedDescending;
        BOOL aMain = [a.source containsString:@"Camera.main"];
        BOOL bMain = [b.source containsString:@"Camera.main"];
        if (aMain != bMain) return aMain ? NSOrderedAscending : NSOrderedDescending;
        long long areaA = (long long)a.pixelWidth * (long long)a.pixelHeight;
        long long areaB = (long long)b.pixelWidth * (long long)b.pixelHeight;
        if (areaA != areaB) return areaA > areaB ? NSOrderedAscending : NSOrderedDescending;
        if (a.depth != b.depth) return a.depth > b.depth ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];

    for (NSUInteger i = 0; i < results.count; i++) {
        results[i].cameraIndex = i;
        results[i].totalCameraCount = results.count;
    }
    return results;
}

U3DCameraSnapshot *U3DProbeMainCameraOnMainThread(const U3DIL2CPPApi *api) {
    NSArray<U3DCameraSnapshot *> *all = U3DProbeAllCamerasOnMainThread(api);
    return all.firstObject ?: [[U3DCameraSnapshot alloc] init];
}

BOOL U3DFastRefreshCameraSnapshotOnMainThread(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam) {
    if (!api || !api->resolved || !api->runtime_invoke || !cam || !cam.found || cam.managedCameraPtr < 0x10000) {
        return NO;
    }

    static uintptr_t sCachedModuleBase = 0;
    static Il2CppClass *sObjCls = NULL;
    static Il2CppClass *sCamCls = NULL;
    static Il2CppClass *sBehCls = NULL;
    static Il2CppClass *sCompCls = NULL;
    static Il2CppClass *sTransCls = NULL;
    static size_t sCachedOff = 0x10;
    static const MethodInfo *sMGetW2C = NULL;
    static const MethodInfo *sMGetProj = NULL;
    static const MethodInfo *sMGetEnabled = NULL;
    static const MethodInfo *sMGetTrans = NULL;
    static const MethodInfo *sMGetPos = NULL;
    static const MethodInfo *sMGetRight = NULL;
    static const MethodInfo *sMGetUp = NULL;
    static const MethodInfo *sMGetFwd = NULL;
    static const MethodInfo *sMGetRot = NULL;
    static const MethodInfo *sMGetFOV = NULL;
    static const MethodInfo *sMGetNear = NULL;
    static const MethodInfo *sMGetFar = NULL;
    static const MethodInfo *sMGetAspect = NULL;
    static U3DIcallCamGetMat4Fn sIcallW2C = NULL;
    static U3DIcallCamGetMat4Fn sIcallProj = NULL;
    static U3DIcallTransGetVec3Fn sIcallPos = NULL;
    static U3DIcallTransGetQuatFn sIcallRot = NULL;

    if (sCachedModuleBase != api->moduleBase || !sCamCls) {
        sCachedModuleBase = api->moduleBase;
        sObjCls = U3DFindClassByName(api, "UnityEngine", "Object");
        sCamCls = U3DFindClassByName(api, "UnityEngine", "Camera");
        sBehCls = U3DFindClassByName(api, "UnityEngine", "Behaviour");
        sCompCls = U3DFindClassByName(api, "UnityEngine", "Component");
        sTransCls = U3DFindClassByName(api, "UnityEngine", "Transform");
        sCachedOff = 0x10;
        if (sObjCls && api->class_get_field_from_name && api->field_get_offset) {
            FieldInfo *f = api->class_get_field_from_name(sObjCls, "m_CachedPtr");
            if (f) sCachedOff = api->field_get_offset(f);
        }
        sMGetW2C = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "get_worldToCameraMatrix", 0) : NULL;
        sMGetProj = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "get_projectionMatrix", 0) : NULL;
        sMGetEnabled = (sBehCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sBehCls, "get_enabled", 0) : NULL;
        sMGetTrans = (sCompCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCompCls, "get_transform", 0) : NULL;
        sMGetPos = (sTransCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sTransCls, "get_position", 0) : NULL;
        sMGetRight = (sTransCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sTransCls, "get_right", 0) : NULL;
        sMGetUp = (sTransCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sTransCls, "get_up", 0) : NULL;
        sMGetFwd = (sTransCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sTransCls, "get_forward", 0) : NULL;
        sMGetRot = (sTransCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sTransCls, "get_rotation", 0) : NULL;
        sMGetFOV = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "get_fieldOfView", 0) : NULL;
        sMGetNear = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "get_nearClipPlane", 0) : NULL;
        sMGetFar = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "get_farClipPlane", 0) : NULL;
        sMGetAspect = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "get_aspect", 0) : NULL;
        sIcallW2C = api->resolve_icall ? (U3DIcallCamGetMat4Fn)api->resolve_icall("UnityEngine.Camera::get_worldToCameraMatrix_Injected") : NULL;
        sIcallProj = api->resolve_icall ? (U3DIcallCamGetMat4Fn)api->resolve_icall("UnityEngine.Camera::get_projectionMatrix_Injected") : NULL;
        sIcallPos = api->resolve_icall ? (U3DIcallTransGetVec3Fn)api->resolve_icall("UnityEngine.Transform::get_position_Injected") : NULL;
        sIcallRot = api->resolve_icall ? (U3DIcallTransGetQuatFn)api->resolve_icall("UnityEngine.Transform::get_rotation_Injected") : NULL;
    }

    if (!sCamCls) return NO;

    if (cam.nativeCameraPtr < 0x10000 ||
        !U3DVerifyManagedObject(cam.managedCameraPtr, sCamCls, true, api, sCachedOff, cam.nativeCameraPtr, NULL)) {
        return NO;
    }

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    Il2CppObject *camObj = (Il2CppObject *)cam.managedCameraPtr;

    if (sMGetEnabled) {
        uint8_t en = 1;
        if (U3DInvokeUnboxSafe(api, sMGetEnabled, camObj, NULL, &en, sizeof(en)) && en == 0) {
            U3DDetachThreadIfAttached(api, attached, didAttach);
            return NO;
        }
    }

    bool gotW2C = false, gotProj = false;
    U3DMatrix4x4 mat = {};
    if (sIcallW2C) {
        sIcallW2C(camObj, &mat);
        if (!isnan(mat.m[0]) && !isnan(mat.m[5]) && !isnan(mat.m[15]) &&
            (fabsf(mat.m[0]) + fabsf(mat.m[5]) + fabsf(mat.m[10]) + fabsf(mat.m[15])) > 1e-4f) {
            cam.hasWorldToCamera = YES;
            cam.worldToCameraMatrix = mat;
            gotW2C = true;
        }
    }
    if (!gotW2C && sMGetW2C && U3DInvokeUnboxSafe(api, sMGetW2C, camObj, NULL, &mat, sizeof(mat))) {
        cam.hasWorldToCamera = YES;
        cam.worldToCameraMatrix = mat;
        gotW2C = true;
    }

    mat = (U3DMatrix4x4){};
    if (sIcallProj) {
        sIcallProj(camObj, &mat);
        if (!isnan(mat.m[0]) && !isnan(mat.m[5]) && fabsf(mat.m[0]) > 1e-5f && fabsf(mat.m[5]) > 1e-5f) {
            cam.hasProjection = YES;
            cam.projectionMatrix = mat;
            gotProj = true;
        }
    }
    if (!gotProj && sMGetProj && U3DInvokeUnboxSafe(api, sMGetProj, camObj, NULL, &mat, sizeof(mat))) {
        cam.hasProjection = YES;
        cam.projectionMatrix = mat;
        gotProj = true;
    }

    if (gotW2C && !cam.orthographic) {
        const U3DMatrix4x4 &m = cam.worldToCameraMatrix;
        float fwdLenSq = m.m[2] * m.m[2] + m.m[6] * m.m[6] + m.m[10] * m.m[10];
        if (!isnan(fwdLenSq) && fwdLenSq > 0.5f && fwdLenSq < 2.0f) {
            float invF = 1.0f / sqrtf(fwdLenSq);
            cam.forward = (U3DVector3){ -m.m[2] * invF, -m.m[6] * invF, -m.m[10] * invF };
            cam.hasForward = YES;
            U3DVector3 derivedPos = {
                -(m.m[0] * m.m[12] + m.m[1] * m.m[13] + m.m[2] * m.m[14]),
                -(m.m[4] * m.m[12] + m.m[5] * m.m[13] + m.m[6] * m.m[14]),
                -(m.m[8] * m.m[12] + m.m[9] * m.m[13] + m.m[10] * m.m[14])
            };
            if (!isnan(derivedPos.x) && !isnan(derivedPos.y) && !isnan(derivedPos.z)) {
                cam.position = derivedPos;
                cam.hasPosition = YES;
            }
        }
    }

    if (!gotW2C || !gotProj || cam.orthographic) {
        Il2CppObject *trObj = sMGetTrans ? U3DInvokeObjectSafe(api, sMGetTrans, camObj, NULL) : NULL;
        if (trObj && U3DVerifyManagedObject((uintptr_t)trObj, sTransCls, true, api, sCachedOff, 0, NULL)) {
            U3DVector3 pos = {0, 0, 0}, right = {0, 0, 0}, up = {0, 0, 0}, fwd = {0, 0, 0};
            bool gotPos = (sMGetPos && U3DInvokeUnboxSafe(api, sMGetPos, trObj, NULL, &pos, sizeof(pos)));
            if (!gotPos && sIcallPos) {
                sIcallPos(trObj, &pos);
                gotPos = (!isnan(pos.x) && !isnan(pos.y) && !isnan(pos.z));
            }
            if (gotPos) {
                cam.hasPosition = YES;
                cam.position = pos;
            }
            if (!gotW2C || !gotProj) {
                bool gotFwd = (sMGetFwd && U3DInvokeUnboxSafe(api, sMGetFwd, trObj, NULL, &fwd, sizeof(fwd)));
                if (sMGetRight) U3DInvokeUnboxSafe(api, sMGetRight, trObj, NULL, &right, sizeof(right));
                if (sMGetUp) U3DInvokeUnboxSafe(api, sMGetUp, trObj, NULL, &up, sizeof(up));
                if (!gotFwd) {
                    U3DQuaternion rot = {0, 0, 0, 1};
                    bool gotRot = (sMGetRot && U3DInvokeUnboxSafe(api, sMGetRot, trObj, NULL, &rot, sizeof(rot)));
                    if (!gotRot && sIcallRot) {
                        sIcallRot(trObj, &rot);
                        gotRot = !isnan(rot.w);
                    }
                    if (gotRot) {
                        right = U3DRotateLocalAxis(rot, (U3DVector3){1, 0, 0});
                        up    = U3DRotateLocalAxis(rot, (U3DVector3){0, 1, 0});
                        fwd   = U3DRotateLocalAxis(rot, (U3DVector3){0, 0, 1});
                        gotFwd = true;
                    }
                }
                if (gotPos && gotFwd) {
                    cam.hasForward = YES;
                    cam.forward = fwd;
                    float fTmp = 0.0f;
                    if (sMGetFOV && U3DInvokeUnboxSafe(api, sMGetFOV, camObj, NULL, &fTmp, sizeof(fTmp)) && fTmp > 1.0f && fTmp < 179.0f) {
                        cam.fieldOfView = fTmp;
                    }
                    if (sMGetNear && U3DInvokeUnboxSafe(api, sMGetNear, camObj, NULL, &fTmp, sizeof(fTmp)) && fTmp > 0.001f) {
                        cam.nearClipPlane = fTmp;
                    }
                    if (sMGetFar && U3DInvokeUnboxSafe(api, sMGetFar, camObj, NULL, &fTmp, sizeof(fTmp)) && fTmp > cam.nearClipPlane) {
                        cam.farClipPlane = fTmp;
                    }
                    float asp = 0.0f;
                    if (sMGetAspect && U3DInvokeUnboxSafe(api, sMGetAspect, camObj, NULL, &fTmp, sizeof(fTmp)) && fTmp > 0.1f && fTmp < 10.0f) {
                        asp = fTmp;
                    } else if (cam.pixelWidth > 0 && cam.pixelHeight > 0) {
                        asp = (float)cam.pixelWidth / (float)cam.pixelHeight;
                    } else if (cam.screenWidth > 0 && cam.screenHeight > 0) {
                        asp = (float)cam.screenWidth / (float)cam.screenHeight;
                    }
                    U3DMatrix4x4 recV = {}, recP = {}, recC2W = {};
                    U3DBuildCameraMatricesFromTransform(pos, right, up, fwd,
                                                        cam.orthographic, cam.fieldOfView, cam.orthographicSize,
                                                        asp, cam.nearClipPlane, cam.farClipPlane,
                                                        &recV, &recP, &recC2W);
                    if (!gotW2C) {
                        cam.worldToCameraMatrix = recV;
                        cam.hasWorldToCamera = YES;
                        gotW2C = true;
                    }
                    if (!gotProj) {
                        cam.projectionMatrix = recP;
                        cam.hasProjection = YES;
                        gotProj = true;
                    }
                    cam.cameraToWorldMatrix = recC2W;
                    cam.hasCameraToWorld = YES;
                }
            }
        }
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
    return (gotW2C && gotProj) ? YES : NO;
}

BOOL U3DSetCameraFOVOnMainThread(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam, float fov) {
    if (!api || !api->resolved || !api->runtime_invoke || !cam || !cam.found || cam.managedCameraPtr < 0x10000 || cam.nativeCameraPtr < 0x10000) {
        return NO;
    }
    if (cam.orthographic) return NO;
    float clamped = fminf(130.0f, fmaxf(20.0f, fov));

    static uintptr_t sCachedModuleBase = 0;
    static Il2CppClass *sObjCls = NULL;
    static Il2CppClass *sCamCls = NULL;
    static size_t sCachedOff = 0x10;
    static const MethodInfo *sMSetFOV = NULL;

    if (sCachedModuleBase != api->moduleBase || !sCamCls || !sMSetFOV) {
        sCachedModuleBase = api->moduleBase;
        sObjCls = U3DFindClassByName(api, "UnityEngine", "Object");
        sCamCls = U3DFindClassByName(api, "UnityEngine", "Camera");
        sCachedOff = 0x10;
        if (sObjCls && api->class_get_field_from_name && api->field_get_offset) {
            FieldInfo *f = api->class_get_field_from_name(sObjCls, "m_CachedPtr");
            if (f) sCachedOff = api->field_get_offset(f);
        }
        sMSetFOV = (sCamCls && api->class_get_method_from_name) ? api->class_get_method_from_name(sCamCls, "set_fieldOfView", 1) : NULL;
    }

    if (!sCamCls || !sMSetFOV) return NO;
    if (!U3DVerifyManagedObject(cam.managedCameraPtr, sCamCls, true, api, sCachedOff, cam.nativeCameraPtr, NULL)) {
        return NO;
    }

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    void *args[1] = { &clamped };
    Il2CppException *exc = NULL;
    api->runtime_invoke(sMSetFOV, (void *)cam.managedCameraPtr, args, &exc);
    if (!exc) {
        cam.fieldOfView = clamped;
    }
    U3DDetachThreadIfAttached(api, attached, didAttach);
    return (exc == NULL);
}

static U3DQuaternion U3DLookRotationQuaternion(float fx, float fy, float fz) {
    float ux = 0.0f, uy = 1.0f, uz = 0.0f;
    float rx = uy * fz - uz * fy;
    float ry = uz * fx - ux * fz;
    float rz = ux * fy - uy * fx;
    float rLen = sqrtf(rx * rx + ry * ry + rz * rz);
    if (rLen < 1e-5f) {
        rx = 1.0f; ry = 0.0f; rz = 0.0f;
    } else {
        rx /= rLen; ry /= rLen; rz /= rLen;
    }
    float vx = fy * rz - fz * ry;
    float vy = fz * rx - fx * rz;
    float vz = fx * ry - fy * rx;

    float m00 = rx, m01 = vx, m02 = fx;
    float m10 = ry, m11 = vy, m12 = fy;
    float m20 = rz, m21 = vz, m22 = fz;

    U3DQuaternion q = {0, 0, 0, 1};
    float trace = m00 + m11 + m22;
    if (trace > 0.0f) {
        float s = sqrtf(trace + 1.0f) * 2.0f;
        q.w = 0.25f * s;
        q.x = (m21 - m12) / s;
        q.y = (m02 - m20) / s;
        q.z = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
        float s = sqrtf(1.0f + m00 - m11 - m22) * 2.0f;
        q.w = (m21 - m12) / s;
        q.x = 0.25f * s;
        q.y = (m01 + m10) / s;
        q.z = (m02 + m20) / s;
    } else if (m11 > m22) {
        float s = sqrtf(1.0f + m11 - m00 - m22) * 2.0f;
        q.w = (m02 - m20) / s;
        q.x = (m01 + m10) / s;
        q.y = 0.25f * s;
        q.z = (m12 + m21) / s;
    } else {
        float s = sqrtf(1.0f + m22 - m00 - m11) * 2.0f;
        q.w = (m10 - m01) / s;
        q.x = (m02 + m20) / s;
        q.y = (m12 + m21) / s;
        q.z = 0.25f * s;
    }
    return q;
}

static U3DQuaternion U3DQuaternionNlerp(U3DQuaternion a, U3DQuaternion b, float t) {
    if (t >= 0.99f) return b;
    if (t <= 0.0f) return a;
    float dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    if (dot < 0.0f) {
        b.x = -b.x; b.y = -b.y; b.z = -b.z; b.w = -b.w;
    }
    U3DQuaternion r = {
        a.x + (b.x - a.x) * t,
        a.y + (b.y - a.y) * t,
        a.z + (b.z - a.z) * t,
        a.w + (b.w - a.w) * t
    };
    float len = sqrtf(r.x * r.x + r.y * r.y + r.z * r.z + r.w * r.w);
    if (len > 1e-6f) {
        r.x /= len; r.y /= len; r.z /= len; r.w /= len;
        return r;
    }
    return b;
}

static U3DQuaternion U3DNormalizeQuat(U3DQuaternion q) {
    float len = sqrtf(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
    if (len > 1e-6f) {
        q.x /= len; q.y /= len; q.z /= len; q.w /= len;
        return q;
    }
    return (U3DQuaternion){0, 0, 0, 1};
}

static U3DQuaternion U3DQuatInverse(U3DQuaternion q) {
    q = U3DNormalizeQuat(q);
    return (U3DQuaternion){ -q.x, -q.y, -q.z, q.w };
}

static U3DQuaternion U3DQuatMul(U3DQuaternion a, U3DQuaternion b) {
    return (U3DQuaternion){
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
    };
}

typedef void (*U3DIcallGetVec3Fn)(Il2CppObject *self, U3DVector3 *outVec);
typedef void (*U3DIcallGetQuatFn)(Il2CppObject *self, U3DQuaternion *outQuat);
typedef void (*U3DIcallSetQuatFn)(Il2CppObject *self, const U3DQuaternion *inQuat);
typedef void (*U3DVoidMethod0Fn)(void *__this, const MethodInfo *method);

typedef struct U3DAimMetaCache {
    uintptr_t moduleBase;
    size_t cachedOff;
    Il2CppClass *objCls;
    Il2CppClass *camCls;
    Il2CppClass *compCls;
    Il2CppClass *transCls;
    Il2CppClass *mbCls;
    Il2CppClass *rbCls;
    Il2CppClass *charCtrlCls;
    Il2CppClass *navAgentCls;
    Il2CppClass *goCls;
    const MethodInfo *mFind2;
    const MethodInfo *mFind1;
    const MethodInfo *mFindWithTag;
    const MethodInfo *mGetTrans;
    const MethodInfo *mGetParent;
    const MethodInfo *mGetGO;
    const MethodInfo *mGetComps;
    const MethodInfo *mGetPos;
    const MethodInfo *mGetRot;
    const MethodInfo *mSetRot;
    const MethodInfo *mGetLocalRot;
    const MethodInfo *mSetLocalRot;
    const MethodInfo *mLookAtVec;
    const MethodInfo *mName;
    const MethodInfo *mRbGetVel;
    const MethodInfo *mRbSetVel;
    Il2CppObject *sysMBType;
    Il2CppObject *sysCompType;
    U3DIcallGetVec3Fn icallGetPos;
    U3DIcallGetQuatFn icallGetRot;
    U3DIcallSetQuatFn icallSetRot;
    U3DIcallGetQuatFn icallGetLocalRot;
    U3DIcallSetQuatFn icallSetLocalRot;
} U3DAimMetaCache;

static const U3DAimMetaCache *U3DGetAimMetaCache(const U3DIL2CPPApi *api) {
    static U3DAimMetaCache c = {0};
    if (!api || !api->resolved) return NULL;
    if (c.moduleBase == api->moduleBase && c.camCls && c.transCls && c.mGetTrans) {
        return &c;
    }
    memset(&c, 0, sizeof(c));
    c.moduleBase = api->moduleBase;
    c.objCls = U3DFindClassByName(api, "UnityEngine", "Object");
    c.camCls = U3DFindClassByName(api, "UnityEngine", "Camera");
    c.compCls = U3DFindClassByName(api, "UnityEngine", "Component");
    c.transCls = U3DFindClassByName(api, "UnityEngine", "Transform");
    c.mbCls = U3DFindClassByName(api, "UnityEngine", "MonoBehaviour");
    c.rbCls = U3DFindClassByName(api, "UnityEngine", "Rigidbody");
    c.charCtrlCls = U3DFindClassByName(api, "UnityEngine", "CharacterController");
    c.navAgentCls = U3DFindClassByName(api, "UnityEngine.AI", "NavMeshAgent");
    c.goCls = U3DFindClassByName(api, "UnityEngine", "GameObject");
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
        if (c.compCls) {
            c.mGetTrans = api->class_get_method_from_name(c.compCls, "get_transform", 0);
            c.mGetGO = api->class_get_method_from_name(c.compCls, "get_gameObject", 0);
        }
        if (c.mbCls && api->class_get_type && api->type_get_object) {
            c.sysMBType = api->type_get_object(api->class_get_type(c.mbCls));
        }
        if (c.compCls && api->class_get_type && api->type_get_object) {
            c.sysCompType = api->type_get_object(api->class_get_type(c.compCls));
        }
        if (c.goCls) {
            const char *t1[1] = { "System.Type" };
            c.mGetComps = U3DFindMethodWithParamNames(api, c.goCls, "GetComponents", 1, t1);
            c.mFindWithTag = api->class_get_method_from_name(c.goCls, "FindGameObjectWithTag", 1);
        }
        if (c.rbCls) {
            c.mRbGetVel = api->class_get_method_from_name(c.rbCls, "get_velocity", 0);
            c.mRbSetVel = api->class_get_method_from_name(c.rbCls, "set_velocity", 1);
        }
        if (c.transCls) {
            c.mGetParent = api->class_get_method_from_name(c.transCls, "get_parent", 0);
            c.mGetPos = api->class_get_method_from_name(c.transCls, "get_position", 0);
            c.mGetRot = api->class_get_method_from_name(c.transCls, "get_rotation", 0);
            c.mSetRot = api->class_get_method_from_name(c.transCls, "set_rotation", 1);
            c.mGetLocalRot = api->class_get_method_from_name(c.transCls, "get_localRotation", 0);
            c.mSetLocalRot = api->class_get_method_from_name(c.transCls, "set_localRotation", 1);
            const char *vec1[1] = { "UnityEngine.Vector3" };
            c.mLookAtVec = U3DFindMethodWithParamNames(api, c.transCls, "LookAt", 1, vec1);
        }
    }
    if (api->resolve_icall) {
        c.icallGetPos = (U3DIcallGetVec3Fn)api->resolve_icall("UnityEngine.Transform::get_position_Injected");
        c.icallGetRot = (U3DIcallGetQuatFn)api->resolve_icall("UnityEngine.Transform::get_rotation_Injected");
        c.icallSetRot = (U3DIcallSetQuatFn)api->resolve_icall("UnityEngine.Transform::set_rotation_Injected");
        c.icallGetLocalRot = (U3DIcallGetQuatFn)api->resolve_icall("UnityEngine.Transform::get_localRotation_Injected");
        c.icallSetLocalRot = (U3DIcallSetQuatFn)api->resolve_icall("UnityEngine.Transform::set_localRotation_Injected");
    }
    return &c;
}

static bool U3DTransformGetPosition(const U3DIL2CPPApi *api, const U3DAimMetaCache *mc, Il2CppObject *trObj, U3DVector3 *outPos) {
    if (!trObj || !outPos) return false;
    if (mc->mGetPos && U3DInvokeUnboxSafe(api, mc->mGetPos, trObj, NULL, outPos, sizeof(*outPos))) {
        return true;
    }
    if (mc->icallGetPos) {
        mc->icallGetPos(trObj, outPos);
        return (!isnan(outPos->x) && !isnan(outPos->y) && !isnan(outPos->z));
    }
    return false;
}

static bool U3DTransformGetRotation(const U3DIL2CPPApi *api, const U3DAimMetaCache *mc, Il2CppObject *trObj, U3DQuaternion *outRot) {
    if (!trObj || !outRot) return false;
    if (mc->mGetRot && U3DInvokeUnboxSafe(api, mc->mGetRot, trObj, NULL, outRot, sizeof(*outRot))) {
        *outRot = U3DNormalizeQuat(*outRot);
        return true;
    }
    if (mc->icallGetRot) {
        mc->icallGetRot(trObj, outRot);
        *outRot = U3DNormalizeQuat(*outRot);
        return true;
    }
    return false;
}

static bool U3DTransformSetRotation(const U3DIL2CPPApi *api,
                                    const U3DAimMetaCache *mc,
                                    Il2CppObject *trObj,
                                    U3DQuaternion worldQuat,
                                    const U3DVector3 *fallbackTargetWorldPos) {
    if (!trObj) return false;
    U3DQuaternion q = U3DNormalizeQuat(worldQuat);
    if (mc->mSetRot && api->runtime_invoke) {
        void *args[1] = { &q };
        Il2CppException *exc = NULL;
        api->runtime_invoke(mc->mSetRot, trObj, args, &exc);
        if (exc == NULL) return true;
    }
    if (mc->icallSetRot) {
        mc->icallSetRot(trObj, &q);
        return true;
    }
    if (mc->mSetLocalRot || mc->icallSetLocalRot) {
        U3DQuaternion localQ = q;
        if (mc->mGetParent) {
            Il2CppObject *parentObj = U3DInvokeObjectSafe(api, mc->mGetParent, trObj, NULL);
            if (U3DVerifyManagedObject((uintptr_t)parentObj, mc->transCls, true, api, mc->cachedOff, 0, NULL)) {
                U3DQuaternion parentRot = {0, 0, 0, 1};
                if (U3DTransformGetRotation(api, mc, parentObj, &parentRot)) {
                    localQ = U3DNormalizeQuat(U3DQuatMul(U3DQuatInverse(parentRot), q));
                }
            }
        }
        if (mc->mSetLocalRot && api->runtime_invoke) {
            void *args[1] = { &localQ };
            Il2CppException *exc = NULL;
            api->runtime_invoke(mc->mSetLocalRot, trObj, args, &exc);
            if (exc == NULL) return true;
        }
        if (mc->icallSetLocalRot) {
            mc->icallSetLocalRot(trObj, &localQ);
            return true;
        }
    }
    if (mc->mLookAtVec && fallbackTargetWorldPos && api->runtime_invoke) {
        U3DVector3 target = *fallbackTargetWorldPos;
        void *args[1] = { &target };
        Il2CppException *exc = NULL;
        api->runtime_invoke(mc->mLookAtVec, trObj, args, &exc);
        return (exc == NULL);
    }
    return false;
}

static os_unfair_lock sAimLock = OS_UNFAIR_LOCK_INIT;
static U3DIL2CPPApi sAimApiCopy = {0};
static bool sAimPendingActive = false;
static uintptr_t sAimCamPtr = 0;
static uintptr_t sAimCamNativePtr = 0;
static U3DQuaternion sAimDesiredWorldQuat = {0, 0, 0, 1};
static U3DVector3 sAimTargetWorldPos = {0, 0, 0};

static uintptr_t sAimOrigCamPtr = 0;
static U3DQuaternion sAimOrigCamLocalRot = {0, 0, 0, 1};
static bool sAimHasOrigCamLocalRot = false;

static U3DQuaternion sLastAppliedWorldQuat = {0, 0, 0, 1};
static bool sHasLastAppliedWorldQuat = false;
static int sOverwriteStreak = 0;
static bool sOverwriteDetected = false;
static bool sDidHookCamChain = false;
static bool sDidHookSceneCams = false;
static uintptr_t sHookedCamPtr = 0;

static constexpr int kMaxAimLateUpdateHooks = 48;
typedef struct U3DAimHookSlot {
    MethodInfo *method;
    U3DVoidMethod0Fn origPtr;
    bool active;
} U3DAimHookSlot;

static U3DAimHookSlot sAimHookSlots[kMaxAimLateUpdateHooks] = {};

static U3DVector3 U3DQuatRotateVec(U3DQuaternion q, U3DVector3 v) {
    U3DQuaternion n = U3DNormalizeQuat(q);
    float tx = 2.0f * (n.y * v.z - n.z * v.y);
    float ty = 2.0f * (n.z * v.x - n.x * v.z);
    float tz = 2.0f * (n.x * v.y - n.y * v.x);
    return (U3DVector3){
        v.x + n.w * tx + (n.y * tz - n.z * ty),
        v.y + n.w * ty + (n.z * tx - n.x * tz),
        v.z + n.w * tz + (n.x * ty - n.y * tx)
    };
}

static bool U3DGameObjectHasAnyComponent(const U3DIL2CPPApi *api,
                                         const U3DAimMetaCache *mc,
                                         Il2CppObject *trObj) {
    if (!api || !mc || !trObj || !mc->mGetGO || !mc->mGetComps || !mc->sysCompType) return false;
    Il2CppObject *go = U3DInvokeObjectSafe(api, mc->mGetGO, trObj, NULL);
    if (!U3DVerifyManagedObject((uintptr_t)go, NULL, false, api, mc->cachedOff, 0, NULL)) return false;
    void *args[1] = { mc->sysCompType };
    Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mGetComps, go, args);
    NSArray<NSValue *> *comps = U3DExtractObjectArraySafe(api, arr, 32);
    for (NSValue *v in comps) {
        Il2CppObject *comp = (Il2CppObject *)v.pointerValue;
        if (!comp || (uintptr_t)comp < 0x10000) continue;
        Il2CppClass *k = api->object_get_class ? api->object_get_class(comp) : NULL;
        if (!k) continue;
        if (k == mc->charCtrlCls || k == mc->navAgentCls || k == mc->rbCls) {
            return true;
        }
    }
    return false;
}

static bool U3DAimRotateTransformYawOnly(const U3DIL2CPPApi *api,
                                         const U3DAimMetaCache *mc,
                                         Il2CppObject *trObj,
                                         U3DVector3 targetWorldPos) {
    U3DVector3 ancPos = {0, 0, 0};
    U3DQuaternion curRot = {0, 0, 0, 1};
    if (!U3DTransformGetPosition(api, mc, trObj, &ancPos)) return false;
    if (!U3DTransformGetRotation(api, mc, trObj, &curRot)) return false;

    float tdx = targetWorldPos.x - ancPos.x;
    float tdz = targetWorldPos.z - ancPos.z;
    float tLen = sqrtf(tdx * tdx + tdz * tdz);
    if (isnan(tLen) || isinf(tLen) || tLen < 0.20f) return false;

    U3DVector3 curFwd = U3DQuatRotateVec(curRot, (U3DVector3){0.0f, 0.0f, 1.0f});
    float cLen = sqrtf(curFwd.x * curFwd.x + curFwd.z * curFwd.z);
    if (isnan(cLen) || isinf(cLen) || cLen < 1e-4f) return false;

    U3DQuaternion qTgtYaw = U3DLookRotationQuaternion(tdx / tLen, 0.0f, tdz / tLen);
    U3DQuaternion qCurYaw = U3DLookRotationQuaternion(curFwd.x / cLen, 0.0f, curFwd.z / cLen);
    float yawDot = (tdx / tLen) * (curFwd.x / cLen) + (tdz / tLen) * (curFwd.z / cLen);
    if (yawDot >= 0.90f) {
        return false;
    }
    U3DQuaternion qDeltaYaw = U3DQuatMul(qTgtYaw, U3DQuatInverse(qCurYaw));
    U3DQuaternion nextRot = U3DNormalizeQuat(U3DQuatMul(qDeltaYaw, curRot));
    return U3DTransformSetRotation(api, mc, trObj, nextRot, NULL);
}

static U3DQuaternion U3DClampQuaternionStep(U3DQuaternion cur, U3DQuaternion tgt, float maxRad) {
    U3DQuaternion a = U3DNormalizeQuat(cur);
    U3DQuaternion b = U3DNormalizeQuat(tgt);
    float dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    if (dot < 0.0f) {
        b.x = -b.x; b.y = -b.y; b.z = -b.z; b.w = -b.w;
        dot = -dot;
    }
    if (dot > 0.99995f) return b;
    float clampedDot = fminf(1.0f, fmaxf(-1.0f, dot));
    float angle = 2.0f * acosf(clampedDot);
    if (isnan(angle) || angle <= maxRad || angle < 1e-4f) return b;
    return U3DQuaternionNlerp(a, b, maxRad / angle);
}

static bool U3DAimApplyRigHierarchy(const U3DIL2CPPApi *api,
                                    const U3DAimMetaCache *mc,
                                    Il2CppObject *camTrObj,
                                    U3DVector3 camPos,
                                    U3DVector3 targetWorldPos,
                                    U3DQuaternion camWorldQuat) {
    if (!api || !mc || !camTrObj) return false;

    // 仅处理 0.20m 内且无物理/胶囊体组件的同心相机挂点，避免误拧动 CharacterController/Rigidbody 角色根节点
    if (mc->mGetParent) {
        Il2CppObject *p = U3DInvokeObjectSafe(api, mc->mGetParent, camTrObj, NULL);
        if (U3DVerifyManagedObject((uintptr_t)p, mc->transCls, true, api, mc->cachedOff, 0, NULL)) {
            U3DVector3 pPos = {0, 0, 0};
            if (U3DTransformGetPosition(api, mc, p, &pPos)) {
                float dx = pPos.x - camPos.x;
                float dy = pPos.y - camPos.y;
                float dz = pPos.z - camPos.z;
                float distSq = dx * dx + dy * dy + dz * dz;
                if (!isnan(distSq) && distSq < 0.04f && !U3DGameObjectHasAnyComponent(api, mc, p)) {
                    U3DTransformSetRotation(api, mc, p, camWorldQuat, &targetWorldPos);
                }
            }
        }
    }

    return U3DTransformSetRotation(api, mc, camTrObj, camWorldQuat, &targetWorldPos);
}

static void U3DAimHandleHookPostCall(void) {
    static thread_local bool tInHook = false;
    if (tInHook) return;

    os_unfair_lock_lock(&sAimLock);
    bool active = sAimPendingActive;
    uintptr_t camPtr = sAimCamPtr;
    uintptr_t camNativePtr = sAimCamNativePtr;
    U3DQuaternion desiredQuat = sAimDesiredWorldQuat;
    U3DVector3 targetPos = sAimTargetWorldPos;
    U3DIL2CPPApi api = sAimApiCopy;
    os_unfair_lock_unlock(&sAimLock);

    if (!active || !api.resolved || camPtr < 0x10000 || camNativePtr < 0x10000) return;
    const U3DAimMetaCache *mc = U3DGetAimMetaCache(&api);
    if (!mc || !mc->camCls || !mc->transCls || !mc->mGetTrans) return;
    if (!U3DVerifyManagedObject(camPtr, mc->camCls, true, &api, mc->cachedOff, camNativePtr, NULL)) {
        return;
    }

    tInHook = true;
    Il2CppObject *trObj = U3DInvokeObjectSafe(&api, mc->mGetTrans, (Il2CppObject *)camPtr, NULL);
    if (U3DVerifyManagedObject((uintptr_t)trObj, mc->transCls, true, &api, mc->cachedOff, 0, NULL)) {
        U3DVector3 liveCamPos = {0, 0, 0};
        if (U3DTransformGetPosition(&api, mc, trObj, &liveCamPos)) {
            float dx = targetPos.x - liveCamPos.x;
            float dy = targetPos.y - liveCamPos.y;
            float dz = targetPos.z - liveCamPos.z;
            float dist = sqrtf(dx * dx + dy * dy + dz * dz);
            if (!isnan(dist) && !isinf(dist) && dist >= 0.25f) {
                float fx = dx / dist;
                float fy = dy / dist;
                float fz = dz / dist;
                if (fabsf(fy) > 0.995f) {
                    float sign = (fy >= 0.0f) ? 1.0f : -1.0f;
                    float horiz = sqrtf(fx * fx + fz * fz);
                    if (horiz > 1e-4f) {
                        float maxY = 0.995f * sign;
                        float targetHoriz = sqrtf(1.0f - maxY * maxY);
                        fx = (fx / horiz) * targetHoriz;
                        fz = (fz / horiz) * targetHoriz;
                        fy = maxY;
                    }
                }
                U3DQuaternion liveTargetQuat = U3DNormalizeQuat(U3DLookRotationQuaternion(fx, fy, fz));
                float dot = fabsf(desiredQuat.x * liveTargetQuat.x + desiredQuat.y * liveTargetQuat.y +
                                  desiredQuat.z * liveTargetQuat.z + desiredQuat.w * liveTargetQuat.w);
                if (dot > 0.997f) {
                    desiredQuat = liveTargetQuat;
                }
            }
        }
        U3DAimApplyRigHierarchy(&api, mc, trObj, liveCamPos, targetPos, desiredQuat);
    }
    tInHook = false;
}

template <int N>
static void U3DAimHookTrampoline(void *__this, const MethodInfo *method) {
    os_unfair_lock_lock(&sAimLock);
    U3DVoidMethod0Fn orig = sAimHookSlots[N].origPtr;
    os_unfair_lock_unlock(&sAimLock);
    if (orig) {
        orig(__this, method);
    }
    U3DAimHandleHookPostCall();
}

template <size_t... Is>
static constexpr auto U3DMakeTrampolineTable(std::index_sequence<Is...>) {
    return std::array<U3DVoidMethod0Fn, sizeof...(Is)>{ &U3DAimHookTrampoline<Is>... };
}

static const auto sAimTrampolineTable = U3DMakeTrampolineTable(std::make_index_sequence<kMaxAimLateUpdateHooks>{});

static void U3DRemoveAllAimHooks(void) {
    os_unfair_lock_lock(&sAimLock);
    for (int i = 0; i < kMaxAimLateUpdateHooks; i++) {
        if (sAimHookSlots[i].active && sAimHookSlots[i].method && sAimHookSlots[i].origPtr) {
            void *orig = (void *)sAimHookSlots[i].origPtr;
            U3DSafeWriteMemory((uintptr_t)&sAimHookSlots[i].method->methodPointer, &orig, sizeof(orig));
        }
        sAimHookSlots[i].active = false;
        // 保留 method 与 origPtr 以便并发中的调用仍可安全转发并避免同槽位重入覆盖
    }
    sAimPendingActive = false;
    sDidHookCamChain = false;
    sDidHookSceneCams = false;
    sHookedCamPtr = 0;
    os_unfair_lock_unlock(&sAimLock);
}

static bool U3DTryInstallAimHookForMethod(const U3DIL2CPPApi *api, Il2CppClass *klass, const char *methodName) {
    if (!api || !klass || !methodName || !api->class_get_method_from_name) return false;
    const MethodInfo *m = api->class_get_method_from_name(klass, methodName, 0);
    if (!m || (uintptr_t)m < 0x10000) return false;
    if (api->method_get_param_count && api->method_get_param_count(m) != 0) return false;
    if (api->method_get_flags && (api->method_get_flags(m, NULL) & 0x0010) != 0) return false;
    if (api->method_get_return_type && api->type_get_name) {
        NSString *ret = U3DCopyTypeNameSafe(api, api->method_get_return_type(m));
        if (![ret isEqualToString:@"System.Void"]) return false;
    }

    uintptr_t origAddr = 0;
    if (!U3DSafeReadMemory((uintptr_t)&((MethodInfo *)m)->methodPointer, &origAddr, sizeof(origAddr)) || origAddr < 0x10000) {
        return false;
    }

    os_unfair_lock_lock(&sAimLock);
    int reuseIdx = -1;
    int freeIdx = -1;
    for (int i = 0; i < kMaxAimLateUpdateHooks; i++) {
        if (sAimHookSlots[i].method == (MethodInfo *)m) {
            if (sAimHookSlots[i].active) {
                os_unfair_lock_unlock(&sAimLock);
                return true;
            }
            reuseIdx = i;
            break;
        }
        if (!sAimHookSlots[i].active && sAimHookSlots[i].method == NULL && freeIdx < 0) {
            freeIdx = i;
        }
    }
    if (reuseIdx < 0 && freeIdx < 0) {
        for (int i = 0; i < kMaxAimLateUpdateHooks; i++) {
            if (!sAimHookSlots[i].active) {
                freeIdx = i;
                break;
            }
        }
    }
    int slotIdx = (reuseIdx >= 0) ? reuseIdx : freeIdx;
    if (slotIdx < 0) {
        os_unfair_lock_unlock(&sAimLock);
        return false;
    }

    void *trampoline = (void *)sAimTrampolineTable[(size_t)slotIdx];
    if (origAddr == (uintptr_t)trampoline) {
        if (sAimHookSlots[slotIdx].origPtr != NULL) {
            sAimHookSlots[slotIdx].active = true;
            os_unfair_lock_unlock(&sAimLock);
            return true;
        }
        os_unfair_lock_unlock(&sAimLock);
        return false;
    }
    sAimHookSlots[slotIdx].method = (MethodInfo *)m;
    sAimHookSlots[slotIdx].origPtr = (U3DVoidMethod0Fn)origAddr;
    sAimHookSlots[slotIdx].active = true;
    int freeIdxAssigned = slotIdx;
    os_unfair_lock_unlock(&sAimLock);

    if (!U3DSafeWriteMemory((uintptr_t)&((MethodInfo *)m)->methodPointer, &trampoline, sizeof(trampoline))) {
        os_unfair_lock_lock(&sAimLock);
        sAimHookSlots[freeIdxAssigned].active = false;
        sAimHookSlots[freeIdx].method = NULL;
        sAimHookSlots[freeIdx].origPtr = NULL;
        os_unfair_lock_unlock(&sAimLock);
        return false;
    }
    return true;
}

static bool U3DShouldHookSceneControllerClass(const char *ns, const char *cn) {
    if (!cn || cn[0] == '\0') return false;
    if (ns && strncmp(ns, "UnityEngine", 11) == 0) return false;
    if (ns && strcasestr(ns, "Cinemachine") != NULL) return true;
    return (strcasestr(cn, "Camera") != NULL ||
            strcasestr(cn, "Cam") != NULL ||
            strcasestr(cn, "Look") != NULL ||
            strcasestr(cn, "Aim") != NULL ||
            strcasestr(cn, "Cinemachine") != NULL ||
            strcasestr(cn, "ThirdPerson") != NULL ||
            strcasestr(cn, "FirstPerson") != NULL ||
            strcasestr(cn, "PlayerControl") != NULL ||
            strcasestr(cn, "PlayerMove") != NULL);
}

static int U3DHookMonoBehavioursOnGameObject(const U3DIL2CPPApi *api,
                                             const U3DAimMetaCache *mc,
                                             Il2CppObject *goObj) {
    if (!mc->mGetComps || !mc->sysMBType || !goObj) return 0;
    void *args[1] = { mc->sysMBType };
    Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mGetComps, goObj, args);
    NSArray<NSValue *> *mbs = U3DExtractObjectArraySafe(api, arr, 32);
    int hooked = 0;
    for (NSValue *v in mbs) {
        Il2CppObject *mb = (Il2CppObject *)v.pointerValue;
        if (!mb || (uintptr_t)mb < 0x10000) continue;
        Il2CppClass *k = api->object_get_class ? api->object_get_class(mb) : NULL;
        if (!k || k == mc->mbCls) continue;
        const char *ns = api->class_get_namespace ? api->class_get_namespace(k) : "";
        if (ns && strncmp(ns, "UnityEngine", 11) == 0) continue;
        if (U3DTryInstallAimHookForMethod(api, k, "LateUpdate")) {
            hooked++;
        }
        if (U3DTryInstallAimHookForMethod(api, k, "Update")) {
            hooked++;
        }
    }
    return hooked;
}

static void U3DEnsureCameraControllersHooked(const U3DIL2CPPApi *api,
                                             const U3DAimMetaCache *mc,
                                             Il2CppObject *trObj,
                                             uintptr_t camPtr,
                                             bool allowSceneScan) {
    if (sHookedCamPtr != camPtr) {
        U3DRemoveAllAimHooks();
        sHookedCamPtr = camPtr;
    }
    if (!sDidHookCamChain && trObj && mc->mGetGO) {
        sDidHookCamChain = true;
        Il2CppObject *curTr = trObj;
        for (int depth = 0; depth < 6 && curTr; depth++) {
            if (!U3DVerifyManagedObject((uintptr_t)curTr, mc->transCls, true, api, mc->cachedOff, 0, NULL)) break;
            Il2CppObject *go = U3DInvokeObjectSafe(api, mc->mGetGO, curTr, NULL);
            if (U3DVerifyManagedObject((uintptr_t)go, NULL, false, api, mc->cachedOff, 0, NULL)) {
                U3DHookMonoBehavioursOnGameObject(api, mc, go);
            }
            curTr = mc->mGetParent ? U3DInvokeObjectSafe(api, mc->mGetParent, curTr, NULL) : NULL;
        }
    }
    if (allowSceneScan && !sDidHookSceneCams && mc->sysMBType && (mc->mFind1 || mc->mFind2)) {
        sDidHookSceneCams = true;
        Il2CppArray *arr = NULL;
        if (mc->mFind1) {
            void *args[1] = { mc->sysMBType };
            arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mFind1, NULL, args);
        } else if (mc->mFind2) {
            uint8_t inactive = 0;
            void *args[2] = { mc->sysMBType, &inactive };
            arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mFind2, NULL, args);
        }
        NSArray<NSValue *> *mbs = U3DExtractObjectArraySafe(api, arr, 512);
        int sceneHooked = 0;
        for (NSValue *v in mbs) {
            if (sceneHooked >= 8) break;
            Il2CppObject *mb = (Il2CppObject *)v.pointerValue;
            if (!mb || (uintptr_t)mb < 0x10000) continue;
            Il2CppClass *k = api->object_get_class ? api->object_get_class(mb) : NULL;
            if (!k || k == mc->mbCls) continue;
            const char *ns = api->class_get_namespace ? api->class_get_namespace(k) : "";
            const char *cn = api->class_get_name ? api->class_get_name(k) : "";
            if (!U3DShouldHookSceneControllerClass(ns, cn)) continue;
            if (U3DTryInstallAimHookForMethod(api, k, "LateUpdate")) sceneHooked++;
            if (sceneHooked < 8 && U3DTryInstallAimHookForMethod(api, k, "Update")) sceneHooked++;
        }
    }
}

BOOL U3DAimCameraAtWorldPointOnMainThread(const U3DIL2CPPApi *api,
                                          U3DCameraSnapshot *cam,
                                          U3DVector3 targetWorldPos,
                                          float smoothFactor) {
    if (!api || !api->resolved || !cam || !cam.found ||
        cam.managedCameraPtr < 0x10000 || cam.nativeCameraPtr < 0x10000 || cam.orthographic) {
        return NO;
    }
    float t = fminf(1.0f, fmaxf(0.05f, smoothFactor));
    const U3DAimMetaCache *mc = U3DGetAimMetaCache(api);
    if (!mc || !mc->camCls || !mc->transCls || !mc->mGetTrans) {
        return NO;
    }
    if (!mc->mSetRot && !mc->icallSetRot && !mc->mSetLocalRot && !mc->icallSetLocalRot && !mc->mLookAtVec) {
        return NO;
    }
    if (!U3DVerifyManagedObject(cam.managedCameraPtr, mc->camCls, true, api, mc->cachedOff, cam.nativeCameraPtr, NULL)) {
        return NO;
    }

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    Il2CppObject *camObj = (Il2CppObject *)cam.managedCameraPtr;

    Il2CppObject *trObj = U3DInvokeObjectSafe(api, mc->mGetTrans, camObj, NULL);
    if (!U3DVerifyManagedObject((uintptr_t)trObj, mc->transCls, true, api, mc->cachedOff, 0, NULL)) {
        U3DDetachThreadIfAttached(api, attached, didAttach);
        return NO;
    }

    if (!sAimHasOrigCamLocalRot || sAimOrigCamPtr != cam.managedCameraPtr) {
        U3DQuaternion origLocal = {0, 0, 0, 1};
        bool gotLocal = false;
        if (mc->mGetLocalRot && U3DInvokeUnboxSafe(api, mc->mGetLocalRot, trObj, NULL, &origLocal, sizeof(origLocal))) {
            gotLocal = true;
        } else if (mc->icallGetLocalRot) {
            mc->icallGetLocalRot(trObj, &origLocal);
            gotLocal = true;
        }
        if (gotLocal) {
            sAimOrigCamPtr = cam.managedCameraPtr;
            sAimOrigCamLocalRot = origLocal;
            sAimHasOrigCamLocalRot = true;
        }
        sHasLastAppliedWorldQuat = false;
        sOverwriteStreak = 0;
        sOverwriteDetected = false;
    }

    U3DVector3 camPos = {0, 0, 0};
    if (!U3DTransformGetPosition(api, mc, trObj, &camPos)) {
        U3DDetachThreadIfAttached(api, attached, didAttach);
        return NO;
    }
    cam.hasPosition = YES;
    cam.position = camPos;

    float dx = targetWorldPos.x - camPos.x;
    float dy = targetWorldPos.y - camPos.y;
    float dz = targetWorldPos.z - camPos.z;
    float dist = sqrtf(dx * dx + dy * dy + dz * dz);
    if (isnan(dist) || isinf(dist) || dist < 0.25f) {
        U3DDetachThreadIfAttached(api, attached, didAttach);
        return NO;
    }

    float fx = dx / dist;
    float fy = dy / dist;
    float fz = dz / dist;
    if (fabsf(fy) > 0.995f) {
        float sign = (fy >= 0.0f) ? 1.0f : -1.0f;
        float horiz = sqrtf(fx * fx + fz * fz);
        if (horiz > 1e-4f) {
            float maxY = 0.995f * sign;
            float targetHoriz = sqrtf(1.0f - maxY * maxY);
            fx = (fx / horiz) * targetHoriz;
            fz = (fz / horiz) * targetHoriz;
            fy = maxY;
        }
    }

    U3DQuaternion targetQuat = U3DNormalizeQuat(U3DLookRotationQuaternion(fx, fy, fz));
    U3DQuaternion curRot = {0, 0, 0, 1};
    bool hasCurRot = U3DTransformGetRotation(api, mc, trObj, &curRot);

    if (hasCurRot && sHasLastAppliedWorldQuat) {
        float dot = fabsf(curRot.x * sLastAppliedWorldQuat.x +
                          curRot.y * sLastAppliedWorldQuat.y +
                          curRot.z * sLastAppliedWorldQuat.z +
                          curRot.w * sLastAppliedWorldQuat.w);
        if (dot < 0.9945f) {
            sOverwriteStreak++;
            if (sOverwriteStreak >= 2) {
                sOverwriteDetected = true;
            }
        } else {
            sOverwriteStreak = 0;
        }
    }

    if (sOverwriteDetected) {
        bool allowScene = sDidHookCamChain && (sOverwriteStreak >= 4);
        U3DEnsureCameraControllersHooked(api, mc, trObj, cam.managedCameraPtr, allowScene);
    }

    U3DQuaternion nextQuat = targetQuat;
    U3DQuaternion stepBase = hasCurRot ? curRot : targetQuat;
    if (sOverwriteDetected && sHasLastAppliedWorldQuat) {
        stepBase = sLastAppliedWorldQuat;
    }
    if (t < 0.99f && (hasCurRot || (sOverwriteDetected && sHasLastAppliedWorldQuat))) {
        nextQuat = U3DQuaternionNlerp(stepBase, targetQuat, t);
    }
    if (hasCurRot || (sOverwriteDetected && sHasLastAppliedWorldQuat)) {
        nextQuat = U3DClampQuaternionStep(stepBase, nextQuat, 6.0f * (float)(M_PI / 180.0));
    }

    os_unfair_lock_lock(&sAimLock);
    sAimApiCopy = *api;
    sAimCamPtr = cam.managedCameraPtr;
    sAimCamNativePtr = cam.nativeCameraPtr;
    sAimDesiredWorldQuat = nextQuat;
    sAimTargetWorldPos = targetWorldPos;
    sAimPendingActive = true;
    os_unfair_lock_unlock(&sAimLock);

    BOOL ok = U3DAimApplyRigHierarchy(api, mc, trObj, camPos, targetWorldPos, nextQuat) ? YES : NO;
    if (ok) {
        sLastAppliedWorldQuat = nextQuat;
        sHasLastAppliedWorldQuat = true;
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
    return ok;
}

void U3DPauseCameraAimOnMainThread(void) {
    os_unfair_lock_lock(&sAimLock);
    sAimPendingActive = false;
    os_unfair_lock_unlock(&sAimLock);
    sHasLastAppliedWorldQuat = false;
}

BOOL U3DRestoreCameraAimStateOnMainThread(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam) {
    bool wasOverwritten = sOverwriteDetected;
    U3DRemoveAllAimHooks();
    sHasLastAppliedWorldQuat = false;
    sOverwriteStreak = 0;
    sOverwriteDetected = false;

    if (!sAimHasOrigCamLocalRot || !api || !api->resolved || !cam ||
        cam.managedCameraPtr < 0x10000 || cam.managedCameraPtr != sAimOrigCamPtr) {
        sAimHasOrigCamLocalRot = false;
        sAimOrigCamPtr = 0;
        return NO;
    }

    if (wasOverwritten) {
        sAimHasOrigCamLocalRot = false;
        sAimOrigCamPtr = 0;
        return YES;
    }

    const U3DAimMetaCache *mc = U3DGetAimMetaCache(api);
    if (!mc || !mc->camCls || !mc->transCls || !mc->mGetTrans || (!mc->mSetLocalRot && !mc->icallSetLocalRot) ||
        !U3DVerifyManagedObject(cam.managedCameraPtr, mc->camCls, true, api, mc->cachedOff, cam.nativeCameraPtr, NULL)) {
        sAimHasOrigCamLocalRot = false;
        sAimOrigCamPtr = 0;
        return NO;
    }

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    Il2CppObject *trObj = U3DInvokeObjectSafe(api, mc->mGetTrans, (Il2CppObject *)cam.managedCameraPtr, NULL);
    BOOL restored = NO;
    if (U3DVerifyManagedObject((uintptr_t)trObj, mc->transCls, true, api, mc->cachedOff, 0, NULL)) {
        U3DQuaternion q = sAimOrigCamLocalRot;
        if (mc->mSetLocalRot && api->runtime_invoke) {
            void *args[1] = { &q };
            Il2CppException *exc = NULL;
            api->runtime_invoke(mc->mSetLocalRot, trObj, args, &exc);
            restored = (exc == NULL);
        } else if (mc->icallSetLocalRot) {
            mc->icallSetLocalRot(trObj, &q);
            restored = YES;
        }
    }
    U3DDetachThreadIfAttached(api, attached, didAttach);
    sAimHasOrigCamLocalRot = false;
    sAimOrigCamPtr = 0;
    return restored;
}

typedef struct U3DVector2 {
    float x;
    float y;
} U3DVector2;

typedef struct U3DRay {
    U3DVector3 origin;
    U3DVector3 direction;
} U3DRay;

typedef void (*U3DCamPointToRayInjectedFn)(Il2CppObject *cam, const U3DVector2 *pos, int32_t eye, U3DRay *outRay);
typedef bool (*U3DPhysicsSceneRaycastInjectedFn)(const void *physicsScene,
                                                 const U3DRay *ray,
                                                 float maxDistance,
                                                 void *hitInfo,
                                                 int32_t layerMask,
                                                 int32_t queryTriggerInteraction);
typedef bool (*U3DPhysicsSceneRaycastTestInjectedFn)(const void *physicsScene,
                                                     const U3DRay *ray,
                                                     float maxDistance,
                                                     int32_t layerMask,
                                                     int32_t queryTriggerInteraction);
typedef bool (*U3DPhysicsSceneSphereCastInjectedFn)(const void *physicsScene,
                                                    const U3DVector3 *origin,
                                                    float radius,
                                                    const U3DVector3 *direction,
                                                    void *hitInfo,
                                                    float maxDistance,
                                                    int32_t layerMask,
                                                    int32_t queryTriggerInteraction);

static os_unfair_lock sBulletLock = OS_UNFAIR_LOCK_INIT;
static bool sBulletTrackActive = false;
static uintptr_t sBulletCamPtr = 0;
static U3DVector3 sBulletCamPos = {0, 0, 0};
static U3DVector3 sBulletCamForward = {0, 0, 1};
static U3DVector3 sBulletTargetPos = {0, 0, 0};
static float sBulletScreenW = 0.0f;
static float sBulletScreenH = 0.0f;
static float sBulletPixelW = 0.0f;
static float sBulletPixelH = 0.0f;

static U3DCamPointToRayInjectedFn sOrigViewportToRay = NULL;
static U3DCamPointToRayInjectedFn sOrigScreenToRay = NULL;
static U3DPhysicsSceneRaycastInjectedFn sOrigPhysicsSceneRaycast = NULL;
static U3DPhysicsSceneRaycastTestInjectedFn sOrigPhysicsSceneRaycastTest = NULL;
static U3DPhysicsSceneSphereCastInjectedFn sOrigPhysicsSceneSphereCast = NULL;

static constexpr int kMaxBulletDataPatches = 32;
typedef struct U3DBulletDataPatch {
    uintptr_t slotAddr;
    uintptr_t origVal;
    bool active;
} U3DBulletDataPatch;

static U3DBulletDataPatch sBulletPatches[kMaxBulletDataPatches] = {};
static bool sBulletHooksInstalled = false;
static uintptr_t sBulletHookedModuleBase = 0;

typedef bool (*U3DManagedRay3Fn)(U3DVector3 origin, U3DVector3 direction, float maxDistance, const MethodInfo *method);
typedef bool (*U3DManagedRay4MaskFn)(U3DVector3 origin, U3DVector3 direction, float maxDistance, int32_t layerMask, const MethodInfo *method);
typedef bool (*U3DManagedRay4HitFn)(U3DVector3 origin, U3DVector3 direction, void *hitInfo, float maxDistance, const MethodInfo *method);
typedef bool (*U3DManagedRay5HitMaskFn)(U3DVector3 origin, U3DVector3 direction, void *hitInfo, float maxDistance, int32_t layerMask, const MethodInfo *method);

static U3DManagedRay3Fn sOrigManagedRay3 = NULL;
static U3DManagedRay4MaskFn sOrigManagedRay4Mask = NULL;
static U3DManagedRay4HitFn sOrigManagedRay4Hit = NULL;
static U3DManagedRay5HitMaskFn sOrigManagedRay5HitMask = NULL;

static inline U3DVector3 U3DNormalizeDirection(U3DVector3 d, bool *outOk) {
    float len = sqrtf(d.x * d.x + d.y * d.y + d.z * d.z);
    if (isnan(len) || isinf(len) || len < 1e-4f) {
        if (outOk) *outOk = false;
        return (U3DVector3){0, 0, 1};
    }
    if (outOk) *outOk = true;
    return (U3DVector3){ d.x / len, d.y / len, d.z / len };
}

static inline U3DVector3 U3DMaybeRedirectRayDir(U3DVector3 origin, U3DVector3 direction, float maxDistance) {
    os_unfair_lock_lock(&sBulletLock);
    bool active = sBulletTrackActive;
    U3DVector3 camPos = sBulletCamPos;
    U3DVector3 camFwd = sBulletCamForward;
    U3DVector3 targetPos = sBulletTargetPos;
    os_unfair_lock_unlock(&sBulletLock);

    if (active && maxDistance >= 0.5f && !isnan(origin.x) && !isnan(direction.x)) {
        float ox = origin.x - camPos.x;
        float oy = origin.y - camPos.y;
        float oz = origin.z - camPos.z;
        if (ox * ox + oy * oy + oz * oz <= 144.0f) {
            bool dOk = false;
            U3DVector3 nRayDir = U3DNormalizeDirection(direction, &dOk);
            float fwdDot = dOk ? (nRayDir.x * camFwd.x + nRayDir.y * camFwd.y + nRayDir.z * camFwd.z) : 0.0f;
            if (fwdDot >= 0.35f) {
                bool tOk = false;
                U3DVector3 aimDir = U3DNormalizeDirection((U3DVector3){
                    targetPos.x - origin.x,
                    targetPos.y - origin.y,
                    targetPos.z - origin.z
                }, &tOk);
                if (tOk) return aimDir;
            }
        }
    }
    return direction;
}

static bool U3DHookedManagedRay3(U3DVector3 origin, U3DVector3 direction, float maxDistance, const MethodInfo *method) {
    U3DManagedRay3Fn orig = __atomic_load_n(&sOrigManagedRay3, __ATOMIC_ACQUIRE);
    direction = U3DMaybeRedirectRayDir(origin, direction, maxDistance);
    return orig ? orig(origin, direction, maxDistance, method) : false;
}

static bool U3DHookedManagedRay4Mask(U3DVector3 origin, U3DVector3 direction, float maxDistance, int32_t layerMask, const MethodInfo *method) {
    U3DManagedRay4MaskFn orig = __atomic_load_n(&sOrigManagedRay4Mask, __ATOMIC_ACQUIRE);
    direction = U3DMaybeRedirectRayDir(origin, direction, maxDistance);
    return orig ? orig(origin, direction, maxDistance, layerMask, method) : false;
}

static bool U3DHookedManagedRay4Hit(U3DVector3 origin, U3DVector3 direction, void *hitInfo, float maxDistance, const MethodInfo *method) {
    U3DManagedRay4HitFn orig = __atomic_load_n(&sOrigManagedRay4Hit, __ATOMIC_ACQUIRE);
    direction = U3DMaybeRedirectRayDir(origin, direction, maxDistance);
    return orig ? orig(origin, direction, hitInfo, maxDistance, method) : false;
}

static bool U3DHookedManagedRay5HitMask(U3DVector3 origin, U3DVector3 direction, void *hitInfo, float maxDistance, int32_t layerMask, const MethodInfo *method) {
    U3DManagedRay5HitMaskFn orig = __atomic_load_n(&sOrigManagedRay5HitMask, __ATOMIC_ACQUIRE);
    direction = U3DMaybeRedirectRayDir(origin, direction, maxDistance);
    return orig ? orig(origin, direction, hitInfo, maxDistance, layerMask, method) : false;
}

static bool U3DPatchSlotWithRecord(uintptr_t slotAddr, uintptr_t origVal, uintptr_t hookVal) {
    if (slotAddr < 0x10000 || origVal < 0x10000 || hookVal < 0x10000) return false;
    int freeIdx = -1;
    for (int k = 0; k < kMaxBulletDataPatches; k++) {
        if (sBulletPatches[k].active && sBulletPatches[k].slotAddr == slotAddr) return true;
        if (!sBulletPatches[k].active && freeIdx < 0) freeIdx = k;
    }
    if (freeIdx < 0) return false;
    if (U3DSafeWriteMemory(slotAddr, &hookVal, sizeof(hookVal))) {
        sBulletPatches[freeIdx].slotAddr = slotAddr;
        sBulletPatches[freeIdx].origVal = origVal;
        sBulletPatches[freeIdx].active = true;
        return true;
    }
    return false;
}

static void U3DHookedViewportPointToRay(Il2CppObject *cam, const U3DVector2 *pos, int32_t eye, U3DRay *outRay) {
    U3DCamPointToRayInjectedFn orig = __atomic_load_n(&sOrigViewportToRay, __ATOMIC_ACQUIRE);
    if (orig) orig(cam, pos, eye, outRay);
    if (!outRay || !pos) return;

    os_unfair_lock_lock(&sBulletLock);
    bool active = sBulletTrackActive;
    uintptr_t targetCam = sBulletCamPtr;
    U3DVector3 targetPos = sBulletTargetPos;
    os_unfair_lock_unlock(&sBulletLock);

    if (!active || (uintptr_t)cam != targetCam) return;
    if (fabsf(pos->x - 0.5f) <= 0.28f && fabsf(pos->y - 0.5f) <= 0.28f) {
        bool ok = false;
        U3DVector3 dir = U3DNormalizeDirection((U3DVector3){
            targetPos.x - outRay->origin.x,
            targetPos.y - outRay->origin.y,
            targetPos.z - outRay->origin.z
        }, &ok);
        if (ok) {
            outRay->direction = dir;
        }
    }
}

static void U3DHookedScreenPointToRay(Il2CppObject *cam, const U3DVector2 *pos, int32_t eye, U3DRay *outRay) {
    U3DCamPointToRayInjectedFn orig = __atomic_load_n(&sOrigScreenToRay, __ATOMIC_ACQUIRE);
    if (orig) orig(cam, pos, eye, outRay);
    if (!outRay || !pos) return;

    os_unfair_lock_lock(&sBulletLock);
    bool active = sBulletTrackActive;
    uintptr_t targetCam = sBulletCamPtr;
    U3DVector3 targetPos = sBulletTargetPos;
    float sw = sBulletScreenW, sh = sBulletScreenH;
    float pw = sBulletPixelW, ph = sBulletPixelH;
    os_unfair_lock_unlock(&sBulletLock);

    if (!active || (uintptr_t)cam != targetCam) return;
    bool nearPixelCenter = (pw > 10.0f && ph > 10.0f &&
                            fabsf(pos->x - pw * 0.5f) <= pw * 0.28f &&
                            fabsf(pos->y - ph * 0.5f) <= ph * 0.28f);
    bool nearScreenCenter = (sw > 10.0f && sh > 10.0f &&
                             fabsf(pos->x - sw * 0.5f) <= sw * 0.28f &&
                             fabsf(pos->y - sh * 0.5f) <= sh * 0.28f);
    if (nearPixelCenter || nearScreenCenter) {
        bool ok = false;
        U3DVector3 dir = U3DNormalizeDirection((U3DVector3){
            targetPos.x - outRay->origin.x,
            targetPos.y - outRay->origin.y,
            targetPos.z - outRay->origin.z
        }, &ok);
        if (ok) {
            outRay->direction = dir;
        }
    }
}

static bool U3DHookedPhysicsSceneRaycast(const void *physicsScene,
                                         const U3DRay *ray,
                                         float maxDistance,
                                         void *hitInfo,
                                         int32_t layerMask,
                                         int32_t queryTriggerInteraction) {
    U3DPhysicsSceneRaycastInjectedFn orig = __atomic_load_n(&sOrigPhysicsSceneRaycast, __ATOMIC_ACQUIRE);
    if (!orig) return false;
    if (!ray) return orig(physicsScene, ray, maxDistance, hitInfo, layerMask, queryTriggerInteraction);

    U3DRay modRay = *ray;
    os_unfair_lock_lock(&sBulletLock);
    bool active = sBulletTrackActive;
    U3DVector3 camPos = sBulletCamPos;
    U3DVector3 camFwd = sBulletCamForward;
    U3DVector3 targetPos = sBulletTargetPos;
    os_unfair_lock_unlock(&sBulletLock);

    if (active && maxDistance >= 0.5f && !isnan(modRay.origin.x) && !isnan(modRay.direction.x)) {
        float ox = modRay.origin.x - camPos.x;
        float oy = modRay.origin.y - camPos.y;
        float oz = modRay.origin.z - camPos.z;
        float originDistSq = ox * ox + oy * oy + oz * oz;
        if (originDistSq <= 144.0f) {
            bool dOk = false;
            U3DVector3 nRayDir = U3DNormalizeDirection(modRay.direction, &dOk);
            float fwdDot = dOk ? (nRayDir.x * camFwd.x + nRayDir.y * camFwd.y + nRayDir.z * camFwd.z) : 0.0f;
            if (fwdDot >= 0.35f) {
                bool tOk = false;
                U3DVector3 aimDir = U3DNormalizeDirection((U3DVector3){
                    targetPos.x - modRay.origin.x,
                    targetPos.y - modRay.origin.y,
                    targetPos.z - modRay.origin.z
                }, &tOk);
                if (tOk) {
                    modRay.direction = aimDir;
                }
            }
        }
    }

    return orig(physicsScene, &modRay, maxDistance, hitInfo, layerMask, queryTriggerInteraction);
}

static bool U3DHookedPhysicsSceneRaycastTest(const void *physicsScene,
                                             const U3DRay *ray,
                                             float maxDistance,
                                             int32_t layerMask,
                                             int32_t queryTriggerInteraction) {
    U3DPhysicsSceneRaycastTestInjectedFn orig = __atomic_load_n(&sOrigPhysicsSceneRaycastTest, __ATOMIC_ACQUIRE);
    if (!orig) return false;
    if (!ray) return orig(physicsScene, ray, maxDistance, layerMask, queryTriggerInteraction);

    U3DRay modRay = *ray;
    os_unfair_lock_lock(&sBulletLock);
    bool active = sBulletTrackActive;
    U3DVector3 camPos = sBulletCamPos;
    U3DVector3 camFwd = sBulletCamForward;
    U3DVector3 targetPos = sBulletTargetPos;
    os_unfair_lock_unlock(&sBulletLock);

    if (active && maxDistance >= 0.5f && !isnan(modRay.origin.x) && !isnan(modRay.direction.x)) {
        float ox = modRay.origin.x - camPos.x;
        float oy = modRay.origin.y - camPos.y;
        float oz = modRay.origin.z - camPos.z;
        if (ox * ox + oy * oy + oz * oz <= 144.0f) {
            bool dOk = false;
            U3DVector3 nRayDir = U3DNormalizeDirection(modRay.direction, &dOk);
            float fwdDot = dOk ? (nRayDir.x * camFwd.x + nRayDir.y * camFwd.y + nRayDir.z * camFwd.z) : 0.0f;
            if (fwdDot >= 0.35f) {
                bool tOk = false;
                U3DVector3 aimDir = U3DNormalizeDirection((U3DVector3){
                    targetPos.x - modRay.origin.x,
                    targetPos.y - modRay.origin.y,
                    targetPos.z - modRay.origin.z
                }, &tOk);
                if (tOk) modRay.direction = aimDir;
            }
        }
    }
    return orig(physicsScene, &modRay, maxDistance, layerMask, queryTriggerInteraction);
}

static bool U3DHookedPhysicsSceneSphereCast(const void *physicsScene,
                                            const U3DVector3 *origin,
                                            float radius,
                                            const U3DVector3 *direction,
                                            void *hitInfo,
                                            float maxDistance,
                                            int32_t layerMask,
                                            int32_t queryTriggerInteraction) {
    U3DPhysicsSceneSphereCastInjectedFn orig = __atomic_load_n(&sOrigPhysicsSceneSphereCast, __ATOMIC_ACQUIRE);
    if (!orig) return false;
    if (!origin || !direction) {
        return orig(physicsScene, origin, radius, direction, hitInfo, maxDistance, layerMask, queryTriggerInteraction);
    }

    U3DVector3 modDir = *direction;
    os_unfair_lock_lock(&sBulletLock);
    bool active = sBulletTrackActive;
    U3DVector3 camPos = sBulletCamPos;
    U3DVector3 camFwd = sBulletCamForward;
    U3DVector3 targetPos = sBulletTargetPos;
    os_unfair_lock_unlock(&sBulletLock);

    if (active && maxDistance >= 0.5f && !isnan(origin->x) && !isnan(modDir.x)) {
        float ox = origin->x - camPos.x;
        float oy = origin->y - camPos.y;
        float oz = origin->z - camPos.z;
        if (ox * ox + oy * oy + oz * oz <= 144.0f) {
            bool dOk = false;
            U3DVector3 nRayDir = U3DNormalizeDirection(modDir, &dOk);
            float fwdDot = dOk ? (nRayDir.x * camFwd.x + nRayDir.y * camFwd.y + nRayDir.z * camFwd.z) : 0.0f;
            if (fwdDot >= 0.35f) {
                bool tOk = false;
                U3DVector3 aimDir = U3DNormalizeDirection((U3DVector3){
                    targetPos.x - origin->x,
                    targetPos.y - origin->y,
                    targetPos.z - origin->z
                }, &tOk);
                if (tOk) modDir = aimDir;
            }
        }
    }
    return orig(physicsScene, origin, radius, &modDir, hitInfo, maxDistance, layerMask, queryTriggerInteraction);
}

static int U3DPatchDataPointersInSegment(const struct mach_header_64 *mh,
                                         const char *segName,
                                         uintptr_t targetAddr,
                                         uintptr_t hookAddr) {
    unsigned long dataSize = 0;
    const uint8_t *dataSeg = getsegmentdata(mh, segName, &dataSize);
    if (!dataSeg || dataSize < sizeof(uintptr_t) || dataSize > 128UL * 1024UL * 1024UL) return 0;

    int patched = 0;
    uint8_t pageBuf[4096];
    uintptr_t segStart = (uintptr_t)dataSeg;
    for (unsigned long off = 0; off + sizeof(uintptr_t) <= dataSize; off += sizeof(pageBuf)) {
        size_t chunk = (size_t)MIN((unsigned long)sizeof(pageBuf), dataSize - off);
        if (!U3DSafeReadMemory(segStart + off, pageBuf, chunk)) continue;
        for (size_t j = 0; j + sizeof(uintptr_t) <= chunk; j += sizeof(uintptr_t)) {
            uintptr_t val = 0;
            memcpy(&val, pageBuf + j, sizeof(val));
            if (val != targetAddr) continue;

            uintptr_t slotAddr = segStart + off + j;
            int freeIdx = -1;
            for (int k = 0; k < kMaxBulletDataPatches; k++) {
                if (sBulletPatches[k].active && sBulletPatches[k].slotAddr == slotAddr) {
                    freeIdx = -2;
                    break;
                }
                if (!sBulletPatches[k].active && freeIdx < 0) freeIdx = k;
            }
            if (freeIdx < 0) continue;

            if (U3DSafeWriteMemory(slotAddr, &hookAddr, sizeof(hookAddr))) {
                sBulletPatches[freeIdx].slotAddr = slotAddr;
                sBulletPatches[freeIdx].origVal = targetAddr;
                sBulletPatches[freeIdx].active = true;
                patched++;
            }
        }
    }
    return patched;
}

static int U3DPatchWritableDataPointer(uintptr_t moduleBase, uintptr_t targetAddr, uintptr_t hookAddr) {
    if (moduleBase < 0x10000 || targetAddr < 0x10000 || hookAddr < 0x10000) return 0;
    uint32_t magic = 0;
    if (!U3DSafeReadMemory(moduleBase, &magic, sizeof(magic)) || magic != MH_MAGIC_64) return 0;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)moduleBase;
    int total = 0;
    total += U3DPatchDataPointersInSegment(mh, "__DATA", targetAddr, hookAddr);
    total += U3DPatchDataPointersInSegment(mh, "__DATA_DIRTY", targetAddr, hookAddr);
    return total;
}

static NSTimeInterval sLastBulletHookAttemptTime = 0;

static void U3DWarmupAndInstallBulletDataHooks(const U3DIL2CPPApi *api, U3DCameraSnapshot *cam) {
    if (!api || !api->resolved || !api->resolve_icall) return;
    if (sBulletHookedModuleBase != 0 && sBulletHookedModuleBase != api->moduleBase) {
        U3DDisableBulletTrackOnMainThread();
    }
    NSTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (sBulletHooksInstalled && sBulletHookedModuleBase == api->moduleBase) return;
    if (sBulletHookedModuleBase == api->moduleBase && (now - sLastBulletHookAttemptTime < 2.5)) return;

    sLastBulletHookAttemptTime = now;
    sBulletHookedModuleBase = api->moduleBase;

    const U3DAimMetaCache *mc = U3DGetAimMetaCache(api);
    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);

    // 先触发调用以预热 __DATA,__bss 中的懒解析 _il2cpp_icall_func 槽位，再扫描 __DATA / __DATA_DIRTY
    if (mc && mc->camCls && api->runtime_invoke && api->class_get_method_from_name &&
        cam && U3DVerifyManagedObject(cam.managedCameraPtr, mc->camCls, true, api, mc->cachedOff, cam.nativeCameraPtr, NULL)) {
        const MethodInfo *mVp = api->class_get_method_from_name(mc->camCls, "ViewportPointToRay", 1);
        if (mVp && api->method_get_param_count && api->method_get_param_count(mVp) == 1) {
            U3DVector3 v = {0.5f, 0.5f, 0.0f};
            void *args[1] = { &v };
            U3DRay r = {{0,0,0},{0,0,1}};
            U3DInvokeUnboxSafe(api, mVp, (Il2CppObject *)cam.managedCameraPtr, args, &r, sizeof(r));
        }
        const MethodInfo *mSp = api->class_get_method_from_name(mc->camCls, "ScreenPointToRay", 1);
        if (mSp && api->method_get_param_count && api->method_get_param_count(mSp) == 1) {
            U3DVector3 v = {0.0f, 0.0f, 0.0f};
            void *args[1] = { &v };
            U3DRay r = {{0,0,0},{0,0,1}};
            U3DInvokeUnboxSafe(api, mSp, (Il2CppObject *)cam.managedCameraPtr, args, &r, sizeof(r));
        }
    }

    Il2CppClass *physCls = U3DFindClassByName(api, "UnityEngine", "Physics");
    if (physCls && api->runtime_invoke) {
        U3DVector3 orig = {0.0f, -9999.0f, 0.0f};
        U3DVector3 dir = {0.0f, 1.0f, 0.0f};
        float maxD = 0.01f;
        const char *ray3[3] = { "UnityEngine.Vector3", "UnityEngine.Vector3", "System.Single" };
        const MethodInfo *mRay = U3DFindMethodWithParamNames(api, physCls, "Raycast", 3, ray3);
        if (mRay) {
            void *args[3] = { &orig, &dir, &maxD };
            uint8_t hit = 0;
            U3DInvokeUnboxSafe(api, mRay, NULL, args, &hit, sizeof(hit));
        }
        const char *ray4Hit[4] = { "UnityEngine.Vector3", "UnityEngine.Vector3", "UnityEngine.RaycastHit&", "System.Single" };
        const MethodInfo *mRayHit = U3DFindMethodWithParamNames(api, physCls, "Raycast", 4, ray4Hit);
        if (mRayHit) {
            alignas(8) uint8_t hitInfoBuf[128] = {0};
            void *args[4] = { &orig, &dir, hitInfoBuf, &maxD };
            uint8_t hit = 0;
            U3DInvokeUnboxSafe(api, mRayHit, NULL, args, &hit, sizeof(hit));
        }
        const char *sph5Hit[5] = { "UnityEngine.Vector3", "System.Single", "UnityEngine.Vector3", "UnityEngine.RaycastHit&", "System.Single" };
        const MethodInfo *mSphHit = U3DFindMethodWithParamNames(api, physCls, "SphereCast", 5, sph5Hit);
        if (mSphHit) {
            float rad = 0.05f;
            alignas(8) uint8_t hitInfoBuf[128] = {0};
            void *args[5] = { &orig, &rad, &dir, hitInfoBuf, &maxD };
            uint8_t hit = 0;
            U3DInvokeUnboxSafe(api, mSphHit, NULL, args, &hit, sizeof(hit));
        }
    }

    int patchedCount = 0;
    if (mc && mc->camCls && api->class_get_method_from_name && api->method_get_param_count) {
        const MethodInfo *mVpInj = api->class_get_method_from_name(mc->camCls, "ViewportPointToRay_Injected", 3);
        if (mVpInj && api->method_get_param_count(mVpInj) == 3) {
            void *ic = api->resolve_icall("UnityEngine.Camera::ViewportPointToRay_Injected");
            if ((uintptr_t)ic >= 0x10000) {
                __atomic_store_n(&sOrigViewportToRay, (U3DCamPointToRayInjectedFn)ic, __ATOMIC_RELEASE);
                patchedCount += U3DPatchWritableDataPointer(api->moduleBase, (uintptr_t)ic, (uintptr_t)&U3DHookedViewportPointToRay);
            }
        }
        const MethodInfo *mSpInj = api->class_get_method_from_name(mc->camCls, "ScreenPointToRay_Injected", 3);
        if (mSpInj && api->method_get_param_count(mSpInj) == 3) {
            void *ic = api->resolve_icall("UnityEngine.Camera::ScreenPointToRay_Injected");
            if ((uintptr_t)ic >= 0x10000) {
                __atomic_store_n(&sOrigScreenToRay, (U3DCamPointToRayInjectedFn)ic, __ATOMIC_RELEASE);
                patchedCount += U3DPatchWritableDataPointer(api->moduleBase, (uintptr_t)ic, (uintptr_t)&U3DHookedScreenPointToRay);
            }
        }
    }

    bool raycastPatched = false;
    Il2CppClass *physSceneCls = U3DFindClassByName(api, "UnityEngine", "PhysicsScene");
    if (physSceneCls && api->class_get_method_from_name && api->method_get_param_count) {
        const MethodInfo *mRayInj = api->class_get_method_from_name(physSceneCls, "Internal_Raycast_Injected", 6);
        if (mRayInj && api->method_get_param_count(mRayInj) == 6) {
            void *ic = api->resolve_icall("UnityEngine.PhysicsScene::Internal_Raycast_Injected");
            if ((uintptr_t)ic >= 0x10000) {
                __atomic_store_n(&sOrigPhysicsSceneRaycast, (U3DPhysicsSceneRaycastInjectedFn)ic, __ATOMIC_RELEASE);
                int c = U3DPatchWritableDataPointer(api->moduleBase, (uintptr_t)ic, (uintptr_t)&U3DHookedPhysicsSceneRaycast);
                patchedCount += c;
                if (c > 0) raycastPatched = true;
            }
        }
        const MethodInfo *mRayTestInj = api->class_get_method_from_name(physSceneCls, "Internal_RaycastTest_Injected", 5);
        if (mRayTestInj && api->method_get_param_count(mRayTestInj) == 5) {
            void *ic = api->resolve_icall("UnityEngine.PhysicsScene::Internal_RaycastTest_Injected");
            if ((uintptr_t)ic >= 0x10000) {
                __atomic_store_n(&sOrigPhysicsSceneRaycastTest, (U3DPhysicsSceneRaycastTestInjectedFn)ic, __ATOMIC_RELEASE);
                int c = U3DPatchWritableDataPointer(api->moduleBase, (uintptr_t)ic, (uintptr_t)&U3DHookedPhysicsSceneRaycastTest);
                patchedCount += c;
                if (c > 0) raycastPatched = true;
            }
        }
        const MethodInfo *mSphereInj = api->class_get_method_from_name(physSceneCls, "Internal_SphereCast_Injected", 8);
        if (mSphereInj && api->method_get_param_count(mSphereInj) == 8) {
            void *ic = api->resolve_icall("UnityEngine.PhysicsScene::Internal_SphereCast_Injected");
            if ((uintptr_t)ic >= 0x10000) {
                __atomic_store_n(&sOrigPhysicsSceneSphereCast, (U3DPhysicsSceneSphereCastInjectedFn)ic, __ATOMIC_RELEASE);
                patchedCount += U3DPatchWritableDataPointer(api->moduleBase, (uintptr_t)ic, (uintptr_t)&U3DHookedPhysicsSceneSphereCast);
            }
        }
    }

    if (!raycastPatched && physCls && api->method_get_param_count) {
        auto tryHookManaged = [&](const MethodInfo *m, int expectedParams, void **outOrig, void *hookFn) {
            if (!m || (uintptr_t)m < 0x10000 || api->method_get_param_count(m) != expectedParams) return;
            uintptr_t origAddr = 0;
            uintptr_t slotAddr = (uintptr_t)&((MethodInfo *)m)->methodPointer;
            if (!U3DSafeReadMemory(slotAddr, &origAddr, sizeof(origAddr)) || origAddr < 0x10000 || origAddr == (uintptr_t)hookFn) return;
            __atomic_store_n(outOrig, (void *)origAddr, __ATOMIC_RELEASE);
            if (U3DPatchSlotWithRecord(slotAddr, origAddr, (uintptr_t)hookFn)) {
                raycastPatched = true;
            }
        };
        const char *p3[3] = { "UnityEngine.Vector3", "UnityEngine.Vector3", "System.Single" };
        const char *p4m[4] = { "UnityEngine.Vector3", "UnityEngine.Vector3", "System.Single", "System.Int32" };
        const char *p4h[4] = { "UnityEngine.Vector3", "UnityEngine.Vector3", "UnityEngine.RaycastHit&", "System.Single" };
        const char *p5hm[5] = { "UnityEngine.Vector3", "UnityEngine.Vector3", "UnityEngine.RaycastHit&", "System.Single", "System.Int32" };
        tryHookManaged(U3DFindMethodWithParamNames(api, physCls, "Raycast", 3, p3), 3, (void **)&sOrigManagedRay3, (void *)&U3DHookedManagedRay3);
        tryHookManaged(U3DFindMethodWithParamNames(api, physCls, "Raycast", 4, p4m), 4, (void **)&sOrigManagedRay4Mask, (void *)&U3DHookedManagedRay4Mask);
        tryHookManaged(U3DFindMethodWithParamNames(api, physCls, "Raycast", 4, p4h), 4, (void **)&sOrigManagedRay4Hit, (void *)&U3DHookedManagedRay4Hit);
        tryHookManaged(U3DFindMethodWithParamNames(api, physCls, "Raycast", 5, p5hm), 5, (void **)&sOrigManagedRay5HitMask, (void *)&U3DHookedManagedRay5HitMask);
    }

    (void)patchedCount;
    int totalActive = 0;
    for (int i = 0; i < kMaxBulletDataPatches; i++) {
        if (sBulletPatches[i].active) totalActive++;
    }
    if (totalActive > 0 && raycastPatched) {
        sBulletHooksInstalled = true;
    }

    U3DDetachThreadIfAttached(api, attached, didAttach);
}

static bool U3DIsProjectileName(NSString *name) {
    if (name.length == 0) return false;
    NSString *low = [name lowercaseString];
    if ([low containsString:@"case"] || [low containsString:@"casing"] ||
        [low containsString:@"uibutton"] || [low containsString:@"uipanel"] || [low containsString:@"uicanvas"] ||
        [low containsString:@"icon"] || [low containsString:@"hud"] || [low containsString:@"button"] ||
        [low containsString:@"textmesh"] || [low containsString:@"particle"] ||
        [low containsString:@"trailrenderer"] || [low containsString:@"spawner"] ||
        [low containsString:@"manager"] || [low containsString:@"audio"] || [low containsString:@"sound"] ||
        [low containsString:@"pickup"] || [low containsString:@"ammo_box"] || [low containsString:@"ammobox"] ||
        [low containsString:@"prefab"]) {
        return false;
    }
    return ([low containsString:@"bullet"] ||
            [low containsString:@"projectile"] ||
            [low containsString:@"missile"] ||
            [low containsString:@"rocket"] ||
            [low containsString:@"arrow"] ||
            [low containsString:@"shell"] ||
            [low containsString:@"laser"] ||
            [low containsString:@"bolt"] ||
            [low containsString:@"fireball"]);
}

static int U3DSteerActiveProjectiles(const U3DIL2CPPApi *api,
                                     const U3DAimMetaCache *mc,
                                     U3DVector3 camPos,
                                     U3DVector3 targetWorldPos) {
    static NSMutableArray<NSDictionary *> *sCachedProjectiles = nil;
    static NSTimeInterval sLastProjectileScan = 0;

    if (!api || !mc || !mc->objCls || !mc->transCls || !mc->mGetTrans) return 0;
    Il2CppClass *goCls = mc->goCls ?: U3DFindClassByName(api, "UnityEngine", "GameObject");
    if (!goCls) return 0;
    const MethodInfo *mName = mc->mName ?: (api->class_get_method_from_name ? api->class_get_method_from_name(mc->objCls, "get_name", 0) : NULL);
    const MethodInfo *mGOTrans = api->class_get_method_from_name ? api->class_get_method_from_name(goCls, "get_transform", 0) : NULL;
    if (!mName || !mGOTrans) return 0;

    if (!sCachedProjectiles) sCachedProjectiles = [NSMutableArray array];
    NSTimeInterval now = CFAbsoluteTimeGetCurrent();

    if ((now - sLastProjectileScan >= 0.35) && api->class_get_type && api->type_get_object && mc->mFind1) {
        sLastProjectileScan = now;
        [sCachedProjectiles removeAllObjects];
        Il2CppObject *sysGOType = api->type_get_object(api->class_get_type(goCls));
        Il2CppObject *sysRbType = (mc->rbCls && mc->mGetComps) ? api->type_get_object(api->class_get_type(mc->rbCls)) : NULL;
        if (sysGOType) {
            void *args[1] = { sysGOType };
            Il2CppArray *arr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mFind1, NULL, args);
            NSArray<NSValue *> *gos = U3DExtractObjectArraySafe(api, arr, 600);
            for (NSValue *v in gos) {
                Il2CppObject *go = (Il2CppObject *)v.pointerValue;
                uintptr_t goPtr = (uintptr_t)go;
                uintptr_t goNative = 0;
                if (!U3DVerifyManagedObject(goPtr, goCls, false, api, mc->cachedOff, 0, &goNative)) continue;
                Il2CppObject *nameStr = U3DInvokeObjectSafe(api, mName, go, NULL);
                NSString *name = nameStr ? U3DReadIl2CppStringSafe(api, (Il2CppString *)nameStr, 128) : @"";
                if (!U3DIsProjectileName(name)) continue;

                Il2CppObject *tr = U3DInvokeObjectSafe(api, mGOTrans, go, NULL);
                uintptr_t trPtr = (uintptr_t)tr;
                uintptr_t trNative = 0;
                if (!U3DVerifyManagedObject(trPtr, mc->transCls, true, api, mc->cachedOff, 0, &trNative)) continue;

                uintptr_t rbPtr = 0;
                if (sysRbType && mc->mGetComps) {
                    void *rbArgs[1] = { sysRbType };
                    Il2CppArray *rArr = (Il2CppArray *)U3DInvokeObjectSafe(api, mc->mGetComps, go, rbArgs);
                    NSArray<NSValue *> *rbs = U3DExtractObjectArraySafe(api, rArr, 1);
                    if (rbs.count > 0) {
                        rbPtr = (uintptr_t)rbs.firstObject.pointerValue;
                    }
                }
                [sCachedProjectiles addObject:@{
                    @"trPtr": @(trPtr),
                    @"trNative": @(trNative),
                    @"rbPtr": @(rbPtr)
                }];
                if (sCachedProjectiles.count >= 12) break;
            }
        }
    }

    int steered = 0;
    for (NSDictionary *entry in sCachedProjectiles) {
        uintptr_t trPtr = (uintptr_t)[entry[@"trPtr"] unsignedLongLongValue];
        uintptr_t trNative = (uintptr_t)[entry[@"trNative"] unsignedLongLongValue];
        if (!U3DVerifyManagedObject(trPtr, mc->transCls, true, api, mc->cachedOff, trNative, NULL)) continue;
        Il2CppObject *trObj = (Il2CppObject *)trPtr;
        U3DVector3 pPos = {0, 0, 0};
        if (!U3DTransformGetPosition(api, mc, trObj, &pPos)) continue;

        float cdx = pPos.x - camPos.x, cdy = pPos.y - camPos.y, cdz = pPos.z - camPos.z;
        float camDistSq = cdx * cdx + cdy * cdy + cdz * cdz;
        if (camDistSq > 6400.0f) continue;

        bool dirOk = false;
        U3DVector3 dir = U3DNormalizeDirection((U3DVector3){
            targetWorldPos.x - pPos.x,
            targetWorldPos.y - pPos.y,
            targetWorldPos.z - pPos.z
        }, &dirOk);
        if (!dirOk) continue;

        U3DQuaternion q = U3DNormalizeQuat(U3DLookRotationQuaternion(dir.x, dir.y, dir.z));
        bool didSteer = U3DTransformSetRotation(api, mc, trObj, q, &targetWorldPos);

        uintptr_t rbPtr = (uintptr_t)[entry[@"rbPtr"] unsignedLongLongValue];
        if (rbPtr >= 0x10000 && mc->rbCls && mc->mRbGetVel && mc->mRbSetVel &&
            U3DVerifyManagedObject(rbPtr, mc->rbCls, true, api, mc->cachedOff, 0, NULL)) {
            U3DVector3 vel = {0, 0, 0};
            if (U3DInvokeUnboxSafe(api, mc->mRbGetVel, (Il2CppObject *)rbPtr, NULL, &vel, sizeof(vel))) {
                float speed = sqrtf(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z);
                if (!isnan(speed) && !isinf(speed) && speed > 0.5f) {
                    U3DVector3 newVel = { dir.x * speed, dir.y * speed, dir.z * speed };
                    void *vArgs[1] = { &newVel };
                    Il2CppException *exc = NULL;
                    api->runtime_invoke(mc->mRbSetVel, (void *)rbPtr, vArgs, &exc);
                    if (exc == NULL) didSteer = true;
                }
            }
        }
        if (didSteer) steered++;
    }
    return steered;
}

void U3DDisableBulletTrackOnMainThread(void) {
    os_unfair_lock_lock(&sBulletLock);
    sBulletTrackActive = false;
    os_unfair_lock_unlock(&sBulletLock);

    for (int i = 0; i < kMaxBulletDataPatches; i++) {
        if (sBulletPatches[i].active && sBulletPatches[i].slotAddr >= 0x10000 && sBulletPatches[i].origVal >= 0x10000) {
            uintptr_t orig = sBulletPatches[i].origVal;
            U3DSafeWriteMemory(sBulletPatches[i].slotAddr, &orig, sizeof(orig));
        }
        sBulletPatches[i].active = false;
        sBulletPatches[i].slotAddr = 0;
        sBulletPatches[i].origVal = 0;
    }
    sBulletHooksInstalled = false;
    sBulletHookedModuleBase = 0;
    sLastBulletHookAttemptTime = 0;
    // 保留 sOrigManagedRay* 原始函数指针，确保卸载瞬间仍在进行中的调用能安全转发
}

BOOL U3DUpdateBulletTrackOnMainThread(const U3DIL2CPPApi *api,
                                      U3DCameraSnapshot * _Nullable cam,
                                      U3DVector3 targetWorldPos,
                                      BOOL enabled,
                                      NSString * _Nullable * _Nullable outModeNote) {
    if (!enabled || !api || !api->resolved || !cam || !cam.found ||
        cam.managedCameraPtr < 0x10000 || cam.nativeCameraPtr < 0x10000) {
        os_unfair_lock_lock(&sBulletLock);
        sBulletTrackActive = false;
        os_unfair_lock_unlock(&sBulletLock);
        if (!enabled && outModeNote) *outModeNote = @"子弹追踪已关闭";
        return NO;
    }

    const U3DAimMetaCache *mc = U3DGetAimMetaCache(api);
    if (!mc || !mc->camCls || !mc->transCls || !mc->mGetTrans) return NO;

    U3DWarmupAndInstallBulletDataHooks(api, cam);

    U3DVector3 camPos = cam.position;
    U3DVector3 camFwd = cam.forward;
    if (cam.hasWorldToCamera) {
        camFwd = (U3DVector3){ -cam.worldToCameraMatrix.m[2], -cam.worldToCameraMatrix.m[6], -cam.worldToCameraMatrix.m[10] };
        bool fOk = false;
        camFwd = U3DNormalizeDirection(camFwd, &fOk);
    }

    bool didAttach = false;
    Il2CppThread *attached = U3DAttachThreadIfNeeded(api, &didAttach);
    Il2CppObject *trObj = U3DInvokeObjectSafe(api, mc->mGetTrans, (Il2CppObject *)cam.managedCameraPtr, NULL);
    if (U3DVerifyManagedObject((uintptr_t)trObj, mc->transCls, true, api, mc->cachedOff, 0, NULL)) {
        U3DTransformGetPosition(api, mc, trObj, &camPos);
    }

    os_unfair_lock_lock(&sBulletLock);
    sBulletTrackActive = true;
    sBulletCamPtr = cam.managedCameraPtr;
    sBulletCamPos = camPos;
    sBulletCamForward = camFwd;
    sBulletTargetPos = targetWorldPos;
    sBulletScreenW = (float)cam.screenWidth;
    sBulletScreenH = (float)cam.screenHeight;
    sBulletPixelW = (float)cam.pixelWidth;
    sBulletPixelH = (float)cam.pixelHeight;
    os_unfair_lock_unlock(&sBulletLock);

    int steered = U3DSteerActiveProjectiles(api, mc, camPos, targetWorldPos);
    U3DDetachThreadIfAttached(api, attached, didAttach);

    int patchCount = 0;
    for (int i = 0; i < kMaxBulletDataPatches; i++) {
        if (sBulletPatches[i].active) patchCount++;
    }
    if (outModeNote) {
        *outModeNote = [NSString stringWithFormat:@"射线Hook:%d | 实体弹道:%d", patchCount, steered];
    }
    return (patchCount > 0 || steered > 0);
}

BOOL U3DWorldToScreenProject(U3DVector3 worldPos,
                             U3DMatrix4x4 viewMat,
                             U3DMatrix4x4 projMat,
                             CGSize screenBounds,
                             CGPoint *outPoint,
                             float *outClipW) {
    if (screenBounds.width <= 0 || screenBounds.height <= 0) return NO;

    float vx = viewMat.m[0] * worldPos.x + viewMat.m[4] * worldPos.y + viewMat.m[8]  * worldPos.z + viewMat.m[12];
    float vy = viewMat.m[1] * worldPos.x + viewMat.m[5] * worldPos.y + viewMat.m[9]  * worldPos.z + viewMat.m[13];
    float vz = viewMat.m[2] * worldPos.x + viewMat.m[6] * worldPos.y + viewMat.m[10] * worldPos.z + viewMat.m[14];
    float vw = viewMat.m[3] * worldPos.x + viewMat.m[7] * worldPos.y + viewMat.m[11] * worldPos.z + viewMat.m[15];

    bool isOrtho = (fabsf(projMat.m[3]) < 1e-5f && fabsf(projMat.m[7]) < 1e-5f &&
                    fabsf(projMat.m[11]) < 1e-5f && fabsf(projMat.m[15] - 1.0f) < 1e-4f);
    if (isOrtho && vz > 0.0f) {
        if (outClipW) *outClipW = 0.0f;
        return NO;
    }

    float cx = projMat.m[0] * vx + projMat.m[4] * vy + projMat.m[8]  * vz + projMat.m[12] * vw;
    float cy = projMat.m[1] * vx + projMat.m[5] * vy + projMat.m[9]  * vz + projMat.m[13] * vw;
    float cw = projMat.m[3] * vx + projMat.m[7] * vy + projMat.m[11] * vz + projMat.m[15] * vw;

    if (outClipW) *outClipW = cw;
    if (isnan(cw) || isinf(cw) || cw <= 0.001f) return NO;

    float ndcX = cx / cw;
    float ndcY = cy / cw;
    if (isnan(ndcX) || isnan(ndcY) || isinf(ndcX) || isinf(ndcY)) return NO;

    CGFloat sx = (CGFloat)(ndcX * 0.5f + 0.5f) * screenBounds.width;
    CGFloat sy = (CGFloat)(0.5f - ndcY * 0.5f) * screenBounds.height;
    if (outPoint) *outPoint = CGPointMake(sx, sy);
    return YES;
}

BOOL U3DProjectBoundsToScreenRect(U3DBounds bounds,
                                  U3DMatrix4x4 viewMat,
                                  U3DMatrix4x4 projMat,
                                  CGSize screenBounds,
                                  CGRect *outRect,
                                  float *outCenterDepth) {
    if (screenBounds.width <= 0 || screenBounds.height <= 0) return NO;

    float ex = fabsf(bounds.extents.x);
    float ey = fabsf(bounds.extents.y);
    float ez = fabsf(bounds.extents.z);
    if (isnan(ex) || isnan(ey) || isnan(ez) || (ex < 0.01f && ey < 0.01f && ez < 0.01f)) {
        return NO;
    }

    bool isOrtho = (fabsf(projMat.m[3]) < 1e-5f && fabsf(projMat.m[7]) < 1e-5f &&
                    fabsf(projMat.m[11]) < 1e-5f && fabsf(projMat.m[15] - 1.0f) < 1e-4f);

    typedef struct U3DClipVert {
        float cx, cy, cw, vz;
        bool inside;
    } U3DClipVert;

    U3DClipVert verts[8];
    const float nearW = 0.08f;
    int insideCount = 0;
    int idx = 0;
    for (int sx = 0; sx < 2; sx++) {
        float dx = (sx == 0 ? -ex : ex);
        for (int sy = 0; sy < 2; sy++) {
            float dy = (sy == 0 ? -ey : ey);
            for (int sz = 0; sz < 2; sz++) {
                float dz = (sz == 0 ? -ez : ez);
                float wx = bounds.center.x + dx;
                float wy = bounds.center.y + dy;
                float wz = bounds.center.z + dz;

                float vx = viewMat.m[0] * wx + viewMat.m[4] * wy + viewMat.m[8]  * wz + viewMat.m[12];
                float vy = viewMat.m[1] * wx + viewMat.m[5] * wy + viewMat.m[9]  * wz + viewMat.m[13];
                float vz = viewMat.m[2] * wx + viewMat.m[6] * wy + viewMat.m[10] * wz + viewMat.m[14];
                float vw = viewMat.m[3] * wx + viewMat.m[7] * wy + viewMat.m[11] * wz + viewMat.m[15];

                float cx = projMat.m[0] * vx + projMat.m[4] * vy + projMat.m[8]  * vz + projMat.m[12] * vw;
                float cy = projMat.m[1] * vx + projMat.m[5] * vy + projMat.m[9]  * vz + projMat.m[13] * vw;
                float cw = projMat.m[3] * vx + projMat.m[7] * vy + projMat.m[11] * vz + projMat.m[15] * vw;

                bool ok = isOrtho
                    ? (vz <= 0.0f && !isnan(cw) && !isinf(cw) && fabsf(cw) > 1e-4f)
                    : (!isnan(cw) && !isinf(cw) && cw >= nearW);
                verts[idx] = (U3DClipVert){ cx, cy, cw, vz, ok };
                if (ok) insideCount++;
                idx++;
            }
        }
    }

    if (insideCount == 0) {
        return NO;
    }

    CGFloat minX = CGFLOAT_MAX, minY = CGFLOAT_MAX;
    CGFloat maxX = -CGFLOAT_MAX, maxY = -CGFLOAT_MAX;
    float minCornerW = FLT_MAX;
    int projectedPoints = 0;

    auto accumClip = [&](float cx, float cy, float cw) {
        if (isnan(cw) || isinf(cw) || cw <= 1e-4f) return;
        float ndcX = cx / cw;
        float ndcY = cy / cw;
        if (isnan(ndcX) || isnan(ndcY) || isinf(ndcX) || isinf(ndcY)) return;
        CGFloat px = (CGFloat)(ndcX * 0.5f + 0.5f) * screenBounds.width;
        CGFloat py = (CGFloat)(0.5f - ndcY * 0.5f) * screenBounds.height;
        if (px < minX) minX = px;
        if (py < minY) minY = py;
        if (px > maxX) maxX = px;
        if (py > maxY) maxY = py;
        if (cw < minCornerW) minCornerW = cw;
        projectedPoints++;
    };

    for (int i = 0; i < 8; i++) {
        if (verts[i].inside) {
            accumClip(verts[i].cx, verts[i].cy, verts[i].cw);
        }
    }

    // 对跨越近裁剪面的 12 条包围盒棱边进行齐次裁剪插值，避免近距离目标方框畸变或突然消失
    if (insideCount < 8) {
        static const uint8_t kEdges[12][2] = {
            {0,1},{2,3},{4,5},{6,7},
            {0,2},{1,3},{4,6},{5,7},
            {0,4},{1,5},{2,6},{3,7}
        };
        for (int e = 0; e < 12; e++) {
            const U3DClipVert &a = verts[kEdges[e][0]];
            const U3DClipVert &b = verts[kEdges[e][1]];
            if (a.inside == b.inside) continue;
            float denom = isOrtho ? (b.vz - a.vz) : (b.cw - a.cw);
            if (fabsf(denom) < 1e-6f) continue;
            float t = isOrtho ? ((0.0f - a.vz) / denom) : ((nearW - a.cw) / denom);
            if (t >= 0.0f && t <= 1.0f) {
                float cx = a.cx + (b.cx - a.cx) * t;
                float cy = a.cy + (b.cy - a.cy) * t;
                float cw = isOrtho ? (a.cw + (b.cw - a.cw) * t) : nearW;
                accumClip(cx, cy, cw);
            }
        }
    }

    if (projectedPoints == 0 || maxX <= minX || maxY <= minY) {
        return NO;
    }

    if (outCenterDepth) {
        float centerW = 0.0f;
        CGPoint centerPt = CGPointZero;
        if (U3DWorldToScreenProject(bounds.center, viewMat, projMat, screenBounds, &centerPt, &centerW)) {
            *outCenterDepth = centerW;
        } else {
            *outCenterDepth = minCornerW;
        }
    }

    CGFloat w = maxX - minX;
    CGFloat h = maxY - minY;
    if (w < 8.0) { minX -= (8.0 - w) * 0.5; w = 8.0; }
    if (h < 12.0) { minY -= (12.0 - h) * 0.5; h = 12.0; }
    if (outRect) *outRect = CGRectMake(minX, minY, w, h);
    return YES;
}
