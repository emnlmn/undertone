.PHONY: build test app run install log clean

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
	-osascript -e 'quit app "Undertone"'
	rm -rf /Applications/Undertone.app
	cp -R build/Undertone.app /Applications/
	open /Applications/Undertone.app

# The app's own log, live.
log:
	log stream --predicate 'subsystem == "Undertone"' --level info

clean:
	rm -rf .build build
