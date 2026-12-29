.PHONY: build test privacy demo demo-en demo-zh assets install clean

APP_BIN := ./build/WayIsland.app/Contents/MacOS/WayIsland

build:
	./Scripts/build_app.sh

test:
	swift test

privacy:
	./Scripts/check_privacy.sh

demo: build
	$(APP_BIN) --demo

demo-en: build
	$(APP_BIN) --demo --lang en

demo-zh: build
	$(APP_BIN) --demo --lang zh

assets:
	DEV_ASSET_TOOLS=1 ./Scripts/build_app.sh
	$(APP_BIN) --render-island-hero ./docs/assets/island-showcase.png
	$(APP_BIN) --demo --lang en --record-demo ./docs/assets/demo-en.gif
	$(APP_BIN) --demo --lang zh --record-demo ./docs/assets/demo-zh.gif

install:
	./Scripts/build_app.sh --install

clean:
	rm -rf .build build
