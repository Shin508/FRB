#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift --version
swift scripts/configure-firebase.swift
arch="$(uname -m)"
device="${SIMULATOR_ID:-$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=json.load(sys.stdin)["devices"]; print(next(d["udid"] for runtime,rows in sorted(devices.items(), reverse=True) if ".iOS-" in runtime for d in rows if d["name"].startswith("iPhone") and d.get("isAvailable")))')}"
# Wait for system services before XCTest starts its launch timeout on a fresh runner.
if [[ "${GITHUB_ACTIONS:-}" == true && -z "${SIMULATOR_ID:-}" ]]; then
  xcrun simctl bootstatus "$device" -b
fi
mode="${1:-all}"
emulated=false
if [[ "${FIRESTORE_EMULATOR_HOST:-}" == 127.0.0.1:8080 && "${FIREBASE_AUTH_EMULATOR_HOST:-}" == 127.0.0.1:9099 ]]; then
  emulated=true
fi
if [[ "$mode" != ui && "$mode" != check ]]; then
  flags=()
  if [[ "$mode" == build || "$emulated" == true ]]; then
    flags+=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG FRB_INTEGRATION')
  fi
  xcodebuild build-for-testing ${flags[@]+"${flags[@]}"} -project FRB.xcodeproj -scheme FRB -destination "platform=iOS Simulator,id=$device,arch=$arch" -parallel-testing-enabled NO -derivedDataPath build/DerivedData
fi
if [[ "$mode" == build ]]; then exit 0; fi
if [[ "$mode" == check && "$emulated" != true ]]; then exit 2; fi
if [[ "$mode" != ui ]]; then
  xcodebuild test-without-building -project FRB.xcodeproj -scheme FRB \
    -destination "platform=iOS Simulator,id=$device,arch=$arch" \
    -only-testing:FRBTests -parallel-testing-enabled NO -derivedDataPath build/DerivedData \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180
fi
if [[ "$mode" == unit || "$mode" == check ]]; then exit 0; fi
xcodebuild test-without-building -project FRB.xcodeproj -scheme FRB \
  -destination "platform=iOS Simulator,id=$device,arch=$arch" \
  -only-testing:FRBUITests -parallel-testing-enabled NO -derivedDataPath build/DerivedData

# Controlla anche le azioni locali e le fonti della chat su iPad.
if [[ -z "${SIMULATOR_ID:-}" ]]; then
  tablet="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; devices=json.load(sys.stdin)["devices"]; print(next((d["udid"] for runtime,rows in sorted(devices.items(), reverse=True) if ".iOS-" in runtime for d in rows if d["name"].startswith("iPad") and d.get("isAvailable")), ""))')"
  if [[ -n "$tablet" ]]; then
    if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
      # Release the iPhone's memory before booting the second simulator.
      xcrun simctl shutdown "$device" || echo "Simulatore iPhone già spento o non disponibile."
      xcrun simctl bootstatus "$tablet" -b
    fi
    xcodebuild test-without-building -project FRB.xcodeproj -scheme FRB \
      -destination "platform=iOS Simulator,id=$tablet,arch=$arch" \
      -only-testing:FRBUITests/FRBNavigationTests/testCloudFormsWithoutNetwork \
      -only-testing:FRBUITests/FRBNavigationTests/testCloudAccessExamples \
      -only-testing:FRBUITests/FRBNavigationTests/testProtectedProfileAndCorrection \
      -only-testing:FRBUITests/FRBNavigationTests/testStudySections \
      -only-testing:FRBUITests/FRBNavigationTests/testCreateAssignmentAndSeeItOnDashboard \
      -only-testing:FRBUITests/FRBNavigationTests/testCircularAnswerOffline \
      -only-testing:FRBUITests/FRBNavigationTests/testDocumentPreviewAndImportMenu \
      -only-testing:FRBUITests/FRBNavigationTests/testPersonalArchiveWithoutChat \
      -only-testing:FRBUITests/FRBNavigationTests/testChatReminderOffline \
      -only-testing:FRBUITests/FRBNavigationTests/testReplayJumpAndSkipTutorial \
      -only-testing:FRBUITests/FRBNavigationTests/testCreateCollectionFromChatOffline \
      -parallel-testing-enabled NO -derivedDataPath build/DerivedData
  else
    echo "Nessun simulatore iPad disponibile."
  fi
fi
