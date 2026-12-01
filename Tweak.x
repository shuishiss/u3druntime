#import <Foundation/Foundation.h>
#import "U3DOverlayUI.h"

#ifndef U3D_DUMP_DELAY_SECONDS
#define U3D_DUMP_DELAY_SECONDS 10.0
#endif

__attribute__((constructor))
static void U3DRuntimeInit(void) {
    @autoreleasepool {
        U3DInstallInGameOverlay(U3D_DUMP_DELAY_SECONDS);
    }
}
