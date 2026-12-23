#!/bin/zsh

set -euo pipefail

script_dir=${0:A:h}
sitwell_dir=${script_dir:h}
project_root=${sitwell_dir:h}
project_path="$sitwell_dir/Sitwell.xcodeproj"
release_stamp=$(date '+%Y%m%d-%H%M%S')
release_root="$project_root/.release-output/$release_stamp"
build_root=$(mktemp -d "/tmp/SitwellRelease-$release_stamp.XXXXXX")
derived_data="$build_root/DerivedData"
archive_path="$build_root/Sitwell.xcarchive"
archive_log="$release_root/archive.log"

# The project lives in a File Provider-backed folder. Building there can attach
# FinderInfo/resource-fork metadata to .app/.appex bundles, which codesign rejects.
export COPYFILE_DISABLE=1

identities=$(security find-identity -v -p codesigning)

if ! print -r -- "$identities" | grep -q 'Apple Distribution'; then
    echo "Apple Distribution identity is not available to this Terminal session."
    echo "Open Xcode > Settings > Accounts > Manage Certificates, then retry."
    exit 1
fi

development_identity=$(print -r -- "$identities" | awk '/Apple Development/ { print $2; exit }')
if [[ -z "$development_identity" ]]; then
    echo "Apple Development identity is not available to this Terminal session."
    echo "Open Xcode > Settings > Accounts > Manage Certificates, then retry."
    exit 1
fi

mkdir -p "$release_root"

# Trigger private-key authorization before the long archive starts. If macOS asks
# whether codesign may use the key, choose Always Allow.
codesign_test="$release_root/codesign-preflight"
cp /usr/bin/true "$codesign_test"
echo "Checking Apple Development private-key access..."
codesign --force --sign "$development_identity" "$codesign_test"
codesign --verify --strict "$codesign_test"

(cd "$sitwell_dir" && xcodegen generate)

build_settings=$(xcodebuild \
    -project "$project_path" \
    -scheme Sitwell \
    -configuration Release \
    -showBuildSettings)
marketing_version=$(print -r -- "$build_settings" | awk -F ' = ' '/^[[:space:]]*MARKETING_VERSION = / { print $2; exit }')
build_number=$(print -r -- "$build_settings" | awk -F ' = ' '/^[[:space:]]*CURRENT_PROJECT_VERSION = / { print $2; exit }')

echo "Archiving Sitwell $marketing_version ($build_number)..."
xcodebuild \
    -project "$project_path" \
    -scheme Sitwell \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived_data" \
    -archivePath "$archive_path" \
    -allowProvisioningUpdates \
    archive 2>&1 | tee "$archive_log"

echo "Archive completed. Opening Xcode Organizer..."
open "$archive_path"
echo "Archive: $archive_path"
echo "Logs: $release_root"
echo "In Organizer, choose Distribute App > App Store Connect > Upload."
