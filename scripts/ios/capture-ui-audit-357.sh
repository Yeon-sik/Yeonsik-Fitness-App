#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
output="$PWD/build/audit-357"
mkdir -p "$output"
simulator="$(xcrun simctl list -j devices available | python3 -c '
import json, sys
rows = [(tuple(map(int,r.split(".iOS-")[1].split("-"))),d["udid"]) for r,ds in json.load(sys.stdin)["devices"].items() if ".iOS-" in r for d in ds if d["name"].startswith("iPhone")]
matches = [id for runtime,id in rows if runtime == (26, 2)]
print(max(rows)[1])')"
xcrun simctl bootstatus "$simulator" -b
xcrun simctl list devices | grep -E -- "-- iOS|$simulator" > "$output/simulator.txt"
xcodebuild -version >> "$output/simulator.txt"
args=(-project iosApp/iosApp.xcodeproj -scheme YeonsikIosProof -configuration Debug -destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$output/derived" -parallel-testing-enabled NO "ARCHS=$(uname -m)" CODE_SIGNING_ALLOWED=NO)
xcodebuild "${args[@]}" build-for-testing
for theme in Dark Light; do
    xcrun simctl bootstatus "$simulator" -b
    xcrun simctl uninstall "$simulator" com.yeonsik.fitness.iosproof >/dev/null 2>&1 || true
    xcodebuild "${args[@]}" -resultBundlePath "$output/$theme.xcresult" \
      "-only-testing:YeonsikIosProofUITests/WorkoutFlowTests/testAuditRoutes$theme" \
      test-without-building || echo "$theme: at least one test did not finish" >> "$output/test-issues.txt"
    mkdir -p "$output/$theme"
    xcrun xcresulttool export attachments --path "$output/$theme.xcresult" --output-path "$output/$theme"
done
if [[ -s "$output/test-issues.txt" ]]; then cat "$output/test-issues.txt"; exit 1; fi
xcrun simctl uninstall "$simulator" com.yeonsik.fitness.iosproof
xcodebuild "${args[@]}" -resultBundlePath "$output/Weight.xcresult" -only-testing:YeonsikIosProofUITests/WorkoutFlowTests/testSharedBodyEditorPersistsAndBackCancels test-without-building
