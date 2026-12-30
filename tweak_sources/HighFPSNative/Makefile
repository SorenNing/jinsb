# HighFPSNative - built for jinsb with tools/add_tweak.sh (only read to decide ARC).
TARGET := iphone:clang:latest:15.0
ARCHS = arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = HighFPSNative
HighFPSNative_FILES = Tweak.x
HighFPSNative_CFLAGS = -fobjc-arc
HighFPSNative_FRAMEWORKS = UIKit QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
