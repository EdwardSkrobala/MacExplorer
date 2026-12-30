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
	open build/Explorer.app --args $(ARGS)

install: app
	mkdir -p ~/Applications
	rm -rf ~/Applications/Explorer.app
	cp -R build/Explorer.app ~/Applications/

fixtures:
	./scripts/make-fixtures.sh

# make ui-check SCENARIO=00-launch
ui-check: app fixtures
	./scripts/ui-check.sh

bench: app fixtures
	./scripts/bench.sh

clean:
	[ ! -d build/fixtures/Locked ] || chmod 755 build/fixtures/Locked
	rm -rf build .build

.PHONY: test app run install fixtures ui-check bench clean
