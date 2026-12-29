#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
testdir=$(mktemp -d /tmp/typecase-performance-tests.XXXXXX)
trap 'rm -rf "$testdir"' EXIT
sources=(typecase/{AppLanguage,AppSettings,BoundedCache,CachedSpecimenLine,DuplicateCleanup,FolderMonitor,FontActivations,FontCatalog,FontClassification,FontCoverage,FontFamilyDrop,FontLanguage,FontLibraryRows,FontModels,FontNameTable,FontPair,FontPreviewText,FontProvider,FontRegistrar,FontResolver,FontScanEngine,FontScanSnapshot,FontSimilarity,GlyphInventory,LibraryColumnLayout,LibraryFilterSnapshot,LibraryViewState,LiveColumnSplit,SidebarOutline,SourceIcon,Typesetting}.swift)
if [[ "${1:-}" == *LibraryListLazinessTests.swift ]]; then
  sources+=(typecase/{ContextMenuHighlight,FontFamilyDrag,FontLibraryTableView}.swift)
fi
xcrun swiftc -parse-as-library -swift-version 5 -default-isolation MainActor -target "$(uname -m)-apple-macos27.0" \
  -enable-upcoming-feature DisableOutwardActorInference \
  -enable-upcoming-feature InferSendableFromCaptures \
  -enable-upcoming-feature GlobalActorIsolatedTypesUsability \
  -enable-upcoming-feature MemberImportVisibility \
  -enable-upcoming-feature InferIsolatedConformances \
  -enable-upcoming-feature NonisolatedNonsendingByDefault \
  -module-cache-path "$testdir/modules" \
  "${sources[@]}" "${1:-Tests/PerformanceTests.swift}" -o "$testdir/tests"
"$testdir/tests"
