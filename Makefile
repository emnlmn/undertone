.PHONY: build test app run install dev fresh fresh-back log clean

build:
	swift build

test:
	swift test

# build/Undertone.app, signed (scripts/bundle.sh says how).
app:
	scripts/bundle.sh

run: app
	-osascript -e 'quit app "Undertone"'
	open build/Undertone.app

# Into /Applications, where Launch at Login works best.
install: app
	scripts/install.sh

# The same with a debug build: seconds, for trying a change. `make install` puts the optimized one back.
dev:
	CONFIG=debug scripts/bundle.sh
	scripts/install.sh

# The welcome as on a new Mac, with the settings put aside; and the settings back.
fresh:
	scripts/fresh.sh
fresh-back:
	scripts/fresh.sh back

# The app's own log, live.
log:
	log stream --predicate 'subsystem == "Undertone"' --level info

clean:
	rm -rf .build build
