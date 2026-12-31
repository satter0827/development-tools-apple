SWIFT_INPUTS = Package.swift Sources Tests Templates/Package.swift Templates/Sources Templates/Tests
SWIFT_FLAGS = -j 2 -Xswiftc -warnings-as-errors
.PHONY: lint check check-full release
lint:
	swift format lint --strict -r $(SWIFT_INPUTS)
	shellcheck scripts/* Templates/scripts/apple-tools ci/*.sh ci/tests/*.sh
	git diff --check

check: lint
	swift test $(SWIFT_FLAGS) --enable-code-coverage
	LLVM_PROFILE_FILE=/dev/null .build/debug/apple-tools coverage coverage.json .build/debug/codecov/*.json
	LLVM_PROFILE_FILE=/dev/null .build/debug/apple-tools docs
	bash ci/test.sh
	bash ci/tests/nightly.sh

check-full: check
	scripts/test-install
release: check-full
	swift build $(SWIFT_FLAGS) -c release
