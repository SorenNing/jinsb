# FPSNative - built for jinsb with tools/add_tweak.sh (only read to decide ARC).
TARGET := iphone:clang:latest:15.0
ARCHS = arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = FPSNative
FPSNative_FILES = Tweak.x
FPSNative_CFLAGS = -fobjc-arc
FPSNative_FRAMEWORKS = UIKit QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
