#!/usr/bin/env bash
set -euo pipefail

SIMULATOR="${RECOLLECT_SIMULATOR:-platform=iOS Simulator,name=iPhone 16 Pro Max}"

echo "Running Recollect E2E Unit, Integration & UI Test Suite on: ${SIMULATOR}"
xcodebuild test \
  -project Recollect.xcodeproj \
  -scheme Recollect \
  -testPlan Recollect \
  -destination "${SIMULATOR}" \
  -enableCodeCoverage YES \
  CODE_SIGNING_ALLOWED=NO
