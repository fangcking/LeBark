# QMDeclutter — QQ音乐界面净化（巨魔 / TrollStore 注入）
#
# 阶段 1（当前）：只读探测。挂一个悬浮球，打印 tab 结构、首页类名、
#                 已加载广告模块、可用 scheme，不修改任何行为。
# 不依赖 Substrate，产出 dylib + deb，用 TrollFools 注入 QQ音乐。

THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = QMDeclutter

SRC = Source

QMDeclutter_FILES = $(SRC)/Tweak.m \
                    $(SRC)/QMReport.m \
                    $(SRC)/QMOverlay.m

QMDeclutter_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
QMDeclutter_CFLAGS = -fobjc-arc -O2 -Wall -Wno-unused-parameter -Wno-deprecated-declarations

QMDeclutter_USE_SUBSTRATE = 0

include $(THEOS_MAKE_PATH)/tweak.mk
