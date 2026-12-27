APP := dist/DesktopDudes.app
MACOS := $(APP)/Contents/MacOS
RESOURCES := $(APP)/Contents/Resources
BLOOD ?= $(CURDIR)/.build/toolchain/blood
CFLAGS := -fobjc-arc -O2 -Wall -Wextra -mmacosx-version-min=15.0 -I.build -Imacos
RENDER := macos/Model.m macos/Render.m .build/libdudes.a
FRAMEWORKS := -framework AppKit -framework CoreGraphics -framework QuartzCore

.PHONY: all app run test check sheet
all: app

$(CURDIR)/.build/toolchain/blood:
	sh scripts/bootstrap-blood.sh

.build/libdudes.a: $(wildcard engine/*.blood) $(BLOOD)
	@mkdir -p .build
	cd engine && "$(BLOOD)" build dudes --release --emit staticlib --emit-header ../.build/dudes.h -o ../$@

.build/art: scripts/art.m macos/Render.h $(RENDER)
	clang $(CFLAGS) scripts/art.m $(RENDER) -framework Foundation -framework CoreGraphics -framework ImageIO -o $@

.build/DesktopDudes.icns: .build/art scripts/icon.sh
	.build/art icon .build/icon.png
	sh scripts/icon.sh

.build/DesktopDudes: macos/App.m macos/Render.h $(RENDER)
	clang $(CFLAGS) macos/App.m $(RENDER) $(FRAMEWORKS) -o $@

app: $(APP)
	codesign --verify --strict --verbose=2 "$(APP)"

$(APP): .build/DesktopDudes .build/DesktopDudes.icns macos/Info.plist
	@mkdir -p "$(MACOS)" "$(RESOURCES)"
	install -m 755 .build/DesktopDudes "$(MACOS)/DesktopDudes"
	cp .build/DesktopDudes.icns "$(RESOURCES)/"
	cp macos/Info.plist "$(APP)/Contents/"
	plutil -lint "$(APP)/Contents/Info.plist"
	codesign --force --sign - --timestamp=none "$(APP)"
	touch "$(APP)"

run: app
	open "$(APP)"

check: $(BLOOD)
	cd engine && "$(BLOOD)" check && "$(BLOOD)" lint

sheet: .build/art
	.build/art sheet .build/sheet.png

test: check sheet
	cd engine && "$(BLOOD)" test

.build/preview: scripts/preview.m macos/Render.h $(RENDER)
	clang $(CFLAGS) scripts/preview.m $(RENDER) -framework Foundation -framework CoreGraphics -framework ImageIO -o $@

.PHONY: gifs
gifs: .build/preview
	@mkdir -p dist/animation
	.build/preview dist/animation 50 384 gif

.build/world: scripts/world.m macos/Render.h $(RENDER)
	clang $(CFLAGS) scripts/world.m $(RENDER) -framework Foundation -framework CoreGraphics -framework ImageIO \
		-framework AVFoundation -framework CoreMedia -framework CoreVideo -o $@

.PHONY: world
world: .build/world
	@mkdir -p dist
	.build/world dist/DesktopDudes-Explore.mp4 50 0 2026

# Fetches Blood's own verify package, which the app itself never needs.
.PHONY: prove
prove: $(BLOOD)
	rm -rf .build/proofs/*.blood
	@mkdir -p .build/proofs
	cp $(filter-out engine/tests.blood,$(wildcard engine/*.blood)) .build/proofs/
	cp proofs/*.blood proofs/package.lock .build/proofs/
	cd .build/proofs && "$(BLOOD)" pkg fetch && "$(BLOOD)" check && "$(BLOOD)" lint && "$(BLOOD)" test
