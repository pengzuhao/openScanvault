# Auto-detect full Xcode when active xcode-select points to CommandLineTools
XCODE_DEV_DIR := $(shell if [ -d /Applications/Xcode.app/Contents/Developer ]; then echo /Applications/Xcode.app/Contents/Developer; else xcode-select -p; fi)
DEVELOPER_DIR ?= $(XCODE_DEV_DIR)
export DEVELOPER_DIR

PROJECT := ScanVault.xcodeproj
SCHEME := ScanVault
CORE_PKG := Packages/ScanVaultCore
DERIVED_DATA := .build/DerivedData

.PHONY: test build-sim clean

test:
	@echo "==> Running ScanVaultCore Swift 6 unit tests (DEVELOPER_DIR=$(DEVELOPER_DIR))"
	cd $(CORE_PKG) && swift test -Xswiftc -warnings-as-errors

build-sim:
	@echo "==> Building ScanVault iOS Simulator target (DEVELOPER_DIR=$(DEVELOPER_DIR))"
	xcodebuild \
		-project $(PROJECT) \
		-scheme $(SCHEME) \
		-configuration Debug \
		-sdk iphonesimulator \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath $(DERIVED_DATA) \
		CODE_SIGNING_ALLOWED=NO \
		SWIFT_TREAT_WARNINGS_AS_ERRORS=YES \
		build

clean:
	@echo "==> Cleaning build artifacts"
	rm -rf .build $(CORE_PKG)/.build
