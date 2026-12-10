# QMDeclutter — QQ音乐界面净化（巨魔 / TrollStore 注入）
#
# 阶段 2（当前）：白名单加法模式。
#   - 信息流 cell：采集出现过的板块类型，用户勾选保留项，其余自动隐藏
#   - 固定区域：顶部乐馆/直播 tab、热搜词、任务中心等直接隐藏
#   - 悬浮球 + 面板：诊断 / 板块管理 / 各开关
# 不依赖 Substrate，产出 dylib + deb，用 TrollFools 注入 QQ音乐。

THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = QMDeclutter

SRC = Source

QMDeclutter_FILES = $(SRC)/Tweak.m \
                    $(SRC)/QMReport.m \
                    $(SRC)/QMRules.m \
                    $(SRC)/QMOverlay.m

QMDeclutter_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
QMDeclutter_CFLAGS = -fobjc-arc -O2 -Wall -Wno-unused-parameter -Wno-deprecated-declarations

QMDeclutter_USE_SUBSTRATE = 0

include $(THEOS_MAKE_PATH)/tweak.mk
