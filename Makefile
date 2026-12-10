APP      := build/SuperShot.app
IDENTITY ?= Apple Development
DEST     ?= $(HOME)/Applications

.PHONY: build app install run clean icon

build:
	swift build -c release

# A stable signing identity keeps the Screen Recording permission across rebuilds.
app: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp .build/release/SuperShot $(APP)/Contents/MacOS/SuperShot
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp Resources/AppIcon.icns $(APP)/Contents/Resources/AppIcon.icns
	codesign --force --options runtime --sign "$(IDENTITY)" $(APP)

install: app
	-pkill -x SuperShot
	mkdir -p $(DEST)
	rm -rf $(DEST)/SuperShot.app
	cp -R $(APP) $(DEST)/SuperShot.app

run: install
	open $(DEST)/SuperShot.app

clean:
	rm -rf .build build

# Re-render Resources/AppIcon.icns after changing scripts/make-icon.swift.
icon:
	rm -rf build/AppIcon.iconset
	swift scripts/make-icon.swift build/AppIcon.iconset
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
