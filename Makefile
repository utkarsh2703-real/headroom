VERSION ?= 0.0.0

.PHONY: build test app update release

build:
	swift build

test:
	swift test --enable-code-coverage
	@bin_path="$$(swift build --show-bin-path)"; \
	prof="$$bin_path/codecov/default.profdata"; \
	if [ -f "$$bin_path/HeadroomPackageTests.xctest/Contents/MacOS/HeadroomPackageTests" ]; then \
		xcrun llvm-cov report "$$bin_path/HeadroomPackageTests.xctest/Contents/MacOS/HeadroomPackageTests" \
			-instr-profile "$$prof" Sources/HeadroomCore; \
	else \
		xcrun llvm-cov report "$$bin_path/HeadroomCoreTests.xctest/Contents/MacOS/HeadroomCoreTests" \
			-object "$$bin_path/HeadroomAppTests.xctest/Contents/MacOS/HeadroomAppTests" \
			-instr-profile "$$prof" Sources/HeadroomCore; \
	fi

app:
	Scripts/make-app.sh "$(VERSION)"

update: app
	Scripts/make-update.sh "$(VERSION)"

release:
	Scripts/release.sh
