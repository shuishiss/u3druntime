ARCHS = arm64
TARGET := iphone:clang:latest:13.0
INSTALL_TARGET_PROCESSES =

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = u3druntime

u3druntime_USE_SUBSTRATE = 0
u3druntime_FILES = Tweak.x U3DCameraProbe.mm U3DSceneProbe.mm U3DDumper.mm U3DOverlayUI.mm
u3druntime_FRAMEWORKS = Foundation UIKit QuartzCore
u3druntime_CFLAGS = -fobjc-arc -Wno-unused-function
u3druntime_CCFLAGS = -std=c++17
u3druntime_LDFLAGS = -Wl,-install_name,@rpath/u3druntime.dylib -weak_framework PhotosUI -weak_framework UniformTypeIdentifiers

include $(THEOS_MAKE_PATH)/tweak.mk
