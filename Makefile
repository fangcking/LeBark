# QMDeclutter — QQ音乐界面净化（巨魔 / TrollStore 注入）
#
# 阶段 3（当前）：「我的」页自绘壳层（简洁版风格）。
#   - hook QMMyMusicRootViewControllerV3 的 viewDidAppear，盖一层自绘视图
#   - 数据从官方视图树提取（昵称/VIP/头像/封面），点击转发回官方入口
#   - 保留 v0.3.1 的固定区域隐藏 + 显式排除（默认全显示）
#   - 悬浮球 + 面板：诊断 / 板块管理 / 各开关
# 不依赖 Substrate，只产出 dylib，用 TrollFools 注入 QQ音乐（按用户要求不再生成 deb）。

THEOS_PACKAGE_SCHEME = rootless
ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:14.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = QMDeclutter

SRC = Source

QMDeclutter_FILES = $(SRC)/Tweak.m \
                    $(SRC)/QMReport.m \
                    $(SRC)/QMRules.m \
                    $(SRC)/QMOverlay.m \
                    $(SRC)/QMShell.m \
                    $(SRC)/QMTouchEngine.m

QMDeclutter_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
QMDeclutter_CFLAGS = -fobjc-arc -O2 -Wall -Wno-unused-parameter -Wno-deprecated-declarations

QMDeclutter_USE_SUBSTRATE = 0

include $(THEOS_MAKE_PATH)/tweak.mk
