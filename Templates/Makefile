.PHONY: check-metadata check check-development check-full release
check-metadata:
	scripts/apple-tools docs
	swift format lint --strict -r Package.swift Sources Tests
	grep -Eq '^MARKETING_VERSION = [0-9]+\.[0-9]+\.[0-9]+$$' App/Version.xcconfig
	grep -Eq '^CURRENT_PROJECT_VERSION = [1-9][0-9]*$$' App/Version.xcconfig

check:
	scripts/apple-tools check

check-development: check-metadata
	swift test -j 2 -Xswiftc -warnings-as-errors

check-full: check-metadata
	swift test -j 2 -Xswiftc -warnings-as-errors --enable-code-coverage
	scripts/apple-tools coverage coverage.json .build/debug/codecov/ExampleCore.json

release:
	swift build -j 2 -c release -Xswiftc -warnings-as-errors
