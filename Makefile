SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c
APP = iTunes Scrobbler
PROJECT = $(APP).xcodeproj/project.pbxproj
MODELS = $(APP)/stuff/iTunes_Scrobbler.xcdatamodeld
SOURCES = '$(APP)/'*.swift '$(APP)/services/'*.swift '$(APP)/views/'*.swift
SWIFT = xcrun swiftc -swift-version 5 -target $(shell uname -m)-apple-macosx26.0
FORMAT_CONFIG = '{"indentation":{"spaces":4},"lineLength":120}'

.PHONY: check format lint typecheck test
check: format lint typecheck test

format:
	git diff --check HEAD
	xcrun swift-format lint --strict --configuration $(FORMAT_CONFIG) '$(APP)/ListenBrainz.swift' Tests/ListenBrainzChecks.swift

lint:
	plutil -lint '$(PROJECT)' '$(MODELS)/.xccurrentversion' '$(APP)/stuff/'*.lproj/Localizable.strings
	xmllint --noout '$(MODELS)/'*.xcdatamodel/contents
	awk '/private let snapshotScript = AppleScript/ { reading = 1; next } /^"""\)/ { reading = 0 } reading' '$(APP)/services/MusicService.swift' | osacompile -o /dev/null

typecheck:
	$(SWIFT) -typecheck $(SOURCES)
	$(SWIFT) -parse-as-library -typecheck '$(APP) Launcher/AppDelegate.swift'

test:
	@dir=$$(mktemp -d) && trap 'rm -rf "$$dir"' EXIT && \
	$(SWIFT) -parse-as-library '$(APP)/ListenBrainz.swift' '$(APP)/DatabaseFacade.swift' '$(APP)/SongMetadata.swift' Tests/ListenBrainzChecks.swift -o "$$dir/checks" && \
	"$$dir/checks" '$(MODELS)' "$$dir"
