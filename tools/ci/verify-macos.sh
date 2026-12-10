#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
if [[ "$(uname -s)" != Darwin ]]; then
    printf 'macOS with Xcode 27 is required.\n' >&2
    exit 2
fi

derived_data="${VESPER_DERIVED_DATA_PATH:-$PWD/DerivedData}"
packages="${VESPER_PACKAGES_PATH:-$derived_data/SourcePackages}"
reports="${VESPER_REPORTS_PATH:-$derived_data/CI}"
mkdir -p "$reports"
run_reports=$(mktemp -d "$reports/run.XXXXXX")
printf 'Validation logs: %s\n' "$run_reports"
xcodebuild -version | tee "$run_reports/environment.log"
sw_vers | tee -a "$run_reports/environment.log"
uname -m | tee -a "$run_reports/environment.log"

common=(-project PrivateCinema.xcodeproj -scheme PrivateCinema
        -derivedDataPath "$derived_data" -clonedSourcePackagesDirPath "$packages"
        -onlyUsePackageVersionsFromResolvedFile)
xcodebuild "${common[@]}" -resolvePackageDependencies 2>&1 | tee "$run_reports/resolve.log"
xcodebuild "${common[@]}" -disableAutomaticPackageResolution \
    -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
    -parallel-testing-enabled NO -resultBundlePath "$run_reports/tests.xcresult" \
    test 2>&1 | tee "$run_reports/tests.log"
xcodebuild "${common[@]}" -disableAutomaticPackageResolution \
    -configuration Release -destination 'generic/platform=macOS' \
    'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
    build 2>&1 | tee "$run_reports/release.log"
