APP      := build/MakeShot.app
IDENTITY ?= Apple Development
DEST     ?= $(HOME)/Applications

.PHONY: build app install run clean icon release

build:
	swift build -c release

# A stable signing identity keeps the Screen Recording permission across rebuilds.
app: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp .build/release/MakeShot $(APP)/Contents/MacOS/MakeShot
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp Resources/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	cp -R Resources/Fonts $(APP)/Contents/Resources/Fonts
	codesign --force --options runtime --entitlements Resources/MakeShot.entitlements --sign "$(IDENTITY)" $(APP)

install: app
	-pkill -x MakeShot
	mkdir -p $(DEST)
	rm -rf $(DEST)/MakeShot.app
	cp -R $(APP) $(DEST)/MakeShot.app

run: install
	open $(DEST)/MakeShot.app

clean:
	rm -rf .build build

# Re-render Resources/AppIcon.icns after changing scripts/make-icon.swift.
icon:
	rm -rf build/AppIcon.iconset
	swift scripts/make-icon.swift build/AppIcon.iconset
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

# Signed, notarized universal build uploaded to GitHub Releases (see scripts/release.sh).
release:
	scripts/release.sh
