# PullOver X (mlgm66/PullOver-X, GPL-3.0) as a jinsb built-in tweak.
# tools/add_tweak.sh only reads this file to decide ARC: upstream is ARC
# (CLANG_ENABLE_OBJC_ARC = YES in its Xcode project), so keep -fobjc-arc here.
ARCHS = arm64e
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PullOverX

PullOverX_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
PullOverX_FRAMEWORKS = UIKit CoreGraphics QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
