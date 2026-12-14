APP_NAME = nxshell
DIST_DIR = dist
APP_BUNDLE = $(DIST_DIR)/$(APP_NAME).app
CONTENTS = $(APP_BUNDLE)/Contents
MACOS_DIR = $(CONTENTS)/MacOS
RES_DIR = $(CONTENTS)/Resources
ICON = Resources/AppIcon.icns
SOURCES = $(shell find Sources -name '*.swift' | sort)
DOCS = README.md LICENSE THIRD_PARTY_NOTICES.md

.PHONY: all app run test verify install clean icon

all: app

app: $(APP_BUNDLE)

$(ICON): Resources/nxshell.svg
	@rm -rf Resources/AppIcon.iconset
	@mkdir -p Resources/AppIcon.iconset
	@rsvg-convert -w 1024 -h 1024 Resources/nxshell.svg -o /tmp/nxshell-icon-1024.png
	@for n in 16 32 128 256 512; do \
		sips -z $$n $$n /tmp/nxshell-icon-1024.png --out Resources/AppIcon.iconset/icon_$${n}x$${n}.png >/dev/null; \
		sips -z $$((n*2)) $$((n*2)) /tmp/nxshell-icon-1024.png --out Resources/AppIcon.iconset/icon_$${n}x$${n}@2x.png >/dev/null; \
	done
	@iconutil -c icns Resources/AppIcon.iconset -o $(ICON)
	@rm -rf Resources/AppIcon.iconset /tmp/nxshell-icon-1024.png

$(APP_BUNDLE): Package.swift $(SOURCES) Resources/Info.plist Resources/nxshell.entitlements $(ICON) $(DOCS)
	swift build -c release --product $(APP_NAME)
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(MACOS_DIR) $(RES_DIR)
	@cp "$$(swift build -c release --show-bin-path)/$(APP_NAME)" $(MACOS_DIR)/$(APP_NAME)
	@cp Resources/Info.plist $(CONTENTS)/Info.plist
	@cp $(ICON) $(RES_DIR)/AppIcon.icns
	@cp README.md LICENSE THIRD_PARTY_NOTICES.md $(RES_DIR)/
	@printf 'APPL????' > $(CONTENTS)/PkgInfo
	@codesign --force --sign - --entitlements Resources/nxshell.entitlements $(APP_BUNDLE)
	@echo "Built $(APP_BUNDLE)"

icon: $(ICON)

run: app
	open $(APP_BUNDLE)

test:
	swift test

verify:
	swift build -c release --product $(APP_NAME) -Xswiftc -warnings-as-errors
	swift test

install: app
	@rm -rf /Applications/$(APP_NAME).app
	@cp -R $(APP_BUNDLE) /Applications/$(APP_NAME).app
	@codesign --force --sign - --entitlements Resources/nxshell.entitlements /Applications/$(APP_NAME).app
	@echo "Installed /Applications/$(APP_NAME).app"

clean:
	@rm -rf .build $(DIST_DIR)
