# QMVersionSpoof — App 版本号可配置插件（巨魔 / TrollStore 注入）
# hook NSBundle 的 CFBundleShortVersionString / CFBundleVersion 读取，
# 让 package_info_plus 把配置的版本号上报给服务器。默认关闭、不干预。
# 不依赖 Substrate，只产出 dylib，用 TrollFools 注入。

THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = QMVersionSpoof

QMVersionSpoof_FILES = Source/Tweak.m Source/QMVHook.m Source/QMVPanel.m
QMVersionSpoof_FRAMEWORKS = UIKit Foundation
QMVersionSpoof_CFLAGS = -fobjc-arc -O2 -Wall -Wno-unused-parameter -Wno-deprecated-declarations

QMVersionSpoof_USE_SUBSTRATE = 0

include $(THEOS_MAKE_PATH)/tweak.mk
