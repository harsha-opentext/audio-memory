#!/usr/bin/env bash
set -euo pipefail

# Manual-only UI automation runner (disabled by default in Recollect.xctestplan).
# Usage:
#   ./scripts/run_ui_automation.sh
#   ./scripts/run_ui_automation.sh RecollectUITests/TriageWorkflowUITests

SIMULATOR="${RECOLLECT_SIMULATOR:-platform=iOS Simulator,name=iPhone 16 Pro Max}"
RESULT_DIR="build/ui-automation-results"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
RESULT_BUNDLE="${RESULT_DIR}/RecollectUI-${TIMESTAMP}.xcresult"

mkdir -p "${RESULT_DIR}"

ONLY_ARG=()
if [[ $# -gt 0 ]]; then
  ONLY_ARG=(-only-testing:"$1")
fi

echo "Running Recollect Manual UI Automation Suite on: ${SIMULATOR}"
echo "Result bundle: ${RESULT_BUNDLE}"

xcodebuild test \
  -project Recollect.xcodeproj \
  -scheme Recollect \
  -testPlan RecollectUIAutomation \
  -destination "${SIMULATOR}" \
  -resultBundlePath "${RESULT_BUNDLE}" \
  "${ONLY_ARG[@]}" \
  CODE_SIGNING_ALLOWED=NO
