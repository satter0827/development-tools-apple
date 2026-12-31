SWIFT_INPUTS = Package.swift Sources Tests Templates/Package.swift Templates/Sources Templates/Tests \
	Tools/DeviceApproval/Package.swift Tools/DeviceApproval/Sources Tools/DeviceApproval/Tests
SWIFT_FLAGS = -j 2 -Xswiftc -warnings-as-errors
.PHONY: lint check check-full release
lint:
	swift format lint --strict -r $(SWIFT_INPUTS)
	shellcheck scripts/* Templates/scripts/apple-tools ci/*.sh ci/tests/*.sh Tools/DeviceApproval/bundle
	git diff --check

check: lint
	swift test $(SWIFT_FLAGS) --enable-code-coverage
	LLVM_PROFILE_FILE=/dev/null .build/debug/apple-tools coverage coverage.json .build/debug/codecov/*.json
	LLVM_PROFILE_FILE=/dev/null .build/debug/apple-tools docs
	bash ci/test.sh
	bash ci/tests/nightly.sh
	bash ci/tests/cache.sh

check-full: check
	scripts/test-install
ifeq ($(shell uname -s),Darwin)
	swift test --package-path Tools/DeviceApproval $(SWIFT_FLAGS) --disable-xctest
endif
release: check-full
	swift build $(SWIFT_FLAGS) -c release
ifeq ($(shell uname -s),Darwin)
	swift build --package-path Tools/DeviceApproval $(SWIFT_FLAGS) -c release
endif
