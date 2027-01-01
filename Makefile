THEOS ?= $(HOME)/theos
export ENCORE_MIN_IOS := 16.0
ifneq ($(wildcard Resources/Components.json),)
ifeq ($(shell python3 -c 'import json; print(json.load(open("Resources/Components.json"))["component_keys"] == ["15"])'),True)
export ENCORE_MIN_IOS := 15.0
EXTRA_NOTICES := docs/licenses/libavif.txt docs/licenses/dav1d.txt
endif
endif
TARGET := iphone:clang:17.3.1:$(ENCORE_MIN_IOS)
ARCHS := arm64
PACKAGE_FORMAT := ipa
FINALPACKAGE := 1
DEBUG := 0
PREFIX := $(dir $(shell xcrun --find clang))
SYSROOT := $(THEOS)/sdks/iPhoneOS17.3.1.sdk
ISYSROOT := $(SYSROOT)
SWIFT_BUILD := $(CURDIR)/.build/theos
TARGET_PRIVATE_FRAMEWORK_PATH := $(SWIFT_BUILD)/Frameworks
export SDKROOT := $(SYSROOT)
export CLANG_MODULE_CACHE_PATH := $(SWIFT_BUILD)/clang
TARGET_LD := $(PREFIX)clang++
TARGET_CODESIGN := $(THEOS)/bin/ldid
TARGET_CODESIGN_FLAGS := -S
include $(THEOS)/makefiles/common.mk

APPLICATION_NAME := EncoreIPA
EncoreIPA_FILES := $(wildcard Native/Core/*.cpp) Native/Target.mm Native/Image.cpp Native/ELBridge.mm
EncoreIPA_OBJ_FILES := $(SWIFT_BUILD)/EncoreIPA.o $(SWIFT_BUILD)/ZIPFoundation.o
EncoreIPA_RESOURCE_FILES := $(EXTRA_NOTICES) Resources/Components.xz Resources/Components.json $(addprefix Tools/Theos/Resources/,Info.plist PrivacyInfo.xcprivacy ZIPFoundation-LICENSE.txt) $(wildcard Tools/Theos/Resources/*.png)
EncoreIPA_FRAMEWORKS := UIKit Foundation SwiftUI UniformTypeIdentifiers CryptoKit
EncoreIPA_LIBRARIES := z compression
EncoreIPA_OBJCFLAGS := -fobjc-arc
EncoreIPA_CCFLAGS := -std=c++17 -fexceptions
EncoreIPA_LDFLAGS := -L$(SYSROOT)/usr/lib/swift -Wl,-rpath,/usr/lib/swift
include $(THEOS_MAKE_PATH)/application.mk

before-all::
	@test -f Resources/Components.xz && test -f Resources/Components.json || { echo '首次构建请先执行 python3 -B Tools/prepare_assets.py --deb /path/to/package.deb'; exit 1; }
	@python3 -B Tools/Theos/build_swift.py

after-clean::
	@rm -rf "$(CURDIR)/.build/theos"

before-package::
	@plutil -replace MinimumOSVersion -string "$(ENCORE_MIN_IOS)" "$(THEOS_STAGING_DIR)/Applications/EncoreIPA.app/Info.plist"
	@plutil -convert binary1 "$(THEOS_STAGING_DIR)/Applications/EncoreIPA.app/Info.plist"
	@python3 -B Tools/sign_app.py "$(THEOS_STAGING_DIR)/Applications/EncoreIPA.app"
	@codesign --verify --strict "$(THEOS_STAGING_DIR)/Applications/EncoreIPA.app"
	@rm -f "$(_THEOS_IPA_PACKAGE_FILENAME)"

after-package::
	@python3 -B Tests/check_ipa.py "$(_THEOS_IPA_PACKAGE_FILENAME)"
