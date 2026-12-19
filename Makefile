APP = .build/Auto-TUNetwork.app
BIN = $(APP)/Contents/MacOS/Auto-TUNetwork
SWIFT = xcrun swiftc -swift-version 5 -target $(shell uname -m)-apple-macos13.0 \
        -module-cache-path .build/modules -import-objc-header Sources/WiredHTTP.h
CORE = Sources/WiredLink.swift Sources/SRun.swift Sources/Portal.swift Sources/Monitor.swift Sources/Keychain.swift

.PHONY: all test check install
all: $(BIN)

.build/WiredHTTP.o: Sources/WiredHTTP.c Sources/WiredHTTP.h
	mkdir -p .build
	xcrun clang -mmacosx-version-min=13.0 -Wall -Wextra -O2 -c $< -o $@

$(BIN): $(CORE) Sources/App.swift Sources/Settings.swift .build/WiredHTTP.o Info.plist Makefile
	mkdir -p $(APP)/Contents/MacOS
	plutil -lint Info.plist
	cp Info.plist $(APP)/Contents/
	$(SWIFT) -O $(CORE) Sources/App.swift Sources/Settings.swift .build/WiredHTTP.o -lcurl -o $@
	codesign --force --sign - --options runtime $(APP)
	codesign --verify --strict $(APP)

.build/tests: $(CORE) Tests/Tests.swift .build/WiredHTTP.o Makefile
	$(SWIFT) $(CORE) Tests/Tests.swift .build/WiredHTTP.o -lcurl -o $@

test: .build/tests
	.build/tests

check: $(BIN)
	$(BIN) --check

install: $(BIN)
	mkdir -p "$(HOME)/Applications"
	ditto "$(APP)" "$(HOME)/Applications/Auto-TUNetwork.app"
	codesign --verify --strict "$(HOME)/Applications/Auto-TUNetwork.app"
