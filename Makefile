# Command Line Tools (no Xcode) ship Swift Testing outside the default search paths.
CLT_DEV := /Library/Developer/CommandLineTools/Library/Developer
TEST_FLAGS :=
ifeq ($(shell xcode-select -p),/Library/Developer/CommandLineTools)
TEST_FLAGS := -Xswiftc -F -Xswiftc $(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT_DEV)/usr/lib
endif

# Suites tagged `.slow` are named *PerformanceTests; they run alone so budgets don't flake.
test:
	swift test $(TEST_FLAGS) --skip PerformanceTests
	swift test $(TEST_FLAGS) --filter PerformanceTests --no-parallel

app:
	./scripts/bundle.sh

# make run ARGS='--open /tmp'
run: app
	open build/MacExplorer.app --args $(ARGS)

install: app
	mkdir -p ~/Applications
	@# Removes the copy installed under the old name, but no one else's Explorer.app.
	id=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' ~/Applications/Explorer.app/Contents/Info.plist 2>/dev/null); \
	if [ "$$id" = local.explorer.app ]; then rm -rf ~/Applications/Explorer.app; fi
	rm -rf ~/Applications/MacExplorer.app
	cp -R build/MacExplorer.app ~/Applications/

# Redraws Resources/AppIcon.icns.
icon:
	mkdir -p build/screens
	swift scripts/make-icon.swift build/AppIcon.iconset build/screens/icon-1024.png
	iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns

fixtures:
	./scripts/make-fixtures.sh

# make ui-check SCENARIO=00-launch
ui-check: app fixtures
	./scripts/ui-check.sh

# Retakes docs/images/ from a made-up demo folder in /private/tmp.
readme-shots: app
	./scripts/readme-shots.sh

bench: app fixtures
	./scripts/bench.sh

clean:
	[ ! -d build/fixtures/Locked ] || chmod 755 build/fixtures/Locked
	rm -rf build .build

.PHONY: test app run install icon fixtures ui-check readme-shots bench clean
