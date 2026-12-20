#!/bin/bash
# The test suite: each harness compiles the shipped sources it guards. See docs/testing.md.

set -uo pipefail

# Absolute: the workers re-enter this script after the cd, where a relative $0 would not resolve.
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$0")/.." || exit 1

BIN="${TMPDIR:-/tmp}/tinycast-harness"
mkdir -p "$BIN"

# `--exec` is the worker half: xargs re-enters here once per queued harness.
if [ "${1:-}" = "--exec" ]; then
    shift
    name=$1 opt=$2
    shift 2
    : > "$BIN/$name.running"
    trap 'rm -f "$BIN/$name.running" "$BIN/$name.time"' EXIT
    fail() {
        printf '\033[31mFAIL\033[0m  %-25s %s\n' "$name" "$1"
        : > "$BIN/$name.failed"
        exit 0
    }
    TIMEFORMAT=%1R
    if ! compiled=$( { time swiftc -swift-version 6 "$opt" "$@" "Tests/$name.swift" -o "$BIN/$name" > "$BIN/$name.log" 2>&1; } 2>&1 ); then
        fail "did not compile"
    fi
    { time "$BIN/$name" > "$BIN/$name.log" 2>&1; } 2> "$BIN/$name.time" &
    pid=$!
    # macOS ships no `timeout`, so the worker polls; a wedged harness must fail, not stall.
    ticks=0
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$ticks" -ge $((TINYCAST_TEST_TIMEOUT * 5)) ]; then
            { pkill -KILL -P "$pid"; kill -KILL "$pid"; wait "$pid"; } 2>/dev/null
            printf '\n[run-tests] killed after %ss without finishing\n' "$TINYCAST_TEST_TIMEOUT" >> "$BIN/$name.log"
            fail "timed out after ${TINYCAST_TEST_TIMEOUT}s"
        fi
        ticks=$((ticks + 1))
        sleep 0.2
    done
    wait "$pid"
    status=$?
    took=$(< "$BIN/$name.time")
    if [ "$status" -gt 128 ]; then fail "crashed (signal $((status - 128))) after ${took}s"; fi
    if [ "$status" -ne 0 ]; then fail "assertion failed after ${took}s"; fi
    printf '\033[32mok\033[0m    %-25s %5ss  \033[2m(compile %ss)\033[0m\n' "$name" "$took" "$compiled"
    exit 0
fi

failed=()
ran=0
only="${1:-}"

QUEUE="$BIN/queue"
if [ -z "${TINYCAST_SUITE_LOCKED:-}" ]; then
    export TINYCAST_SUITE_LOCKED=1
    lockf -k -t 0 "$BIN/suite.lock" true 2>/dev/null || echo "Waiting for the suite already running…" >&2
    exec lockf -k "$BIN/suite.lock" "$SELF" "$@"
fi
: > "$QUEUE"
rm -f "$BIN"/*.failed "$BIN"/*.running

# `slow` dispatches in the first wave.
run() {
    local opt=-Onone pri=1
    while :; do
        case "$1" in
            slow)  pri=0; shift;;
            -O)    opt=-O; shift;;
            *)     break;;
        esac
    done
    local name=$1
    shift
    if [ -n "$only" ] && [ "$name" != "$only" ]; then return 0; fi
    ran=$((ran + 1))

    # xargs splits the queue on whitespace, so no harness source path may contain a space.
    printf '%s %s %s %s\n' "$pri" "$name" "$opt" "$*" >> "$QUEUE"
}

L=Tinycast/Features/Launcher/Model
run slow -O FuzzTests      $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $L/EntryNaming.swift $L/LauncherOrder.swift \
                           $L/LauncherRankingStore.swift $L/LauncherSuggestions.swift \
                           Tinycast/Platform/AppPaths.swift
run WindowSwitchTests      $L/SearchRelevance.swift \
                           Tinycast/Features/WindowSwitcher/Model/*.swift
run RankingTests           $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $L/LauncherRankingStore.swift \
                           Tinycast/Platform/AppPaths.swift
run AppNameTests           Tinycast/Platform/AppDisplayName.swift \
                           Tinycast/Platform/BundleLocalization.swift \
                           $L/SearchRelevance.swift
run FavoritesTests         $L/FavoriteSlots.swift
run AppInstallationTests   $L/SearchRelevance.swift $L/ScriptRomanization.swift \
                           $L/LauncherMatch.swift $L/EntryNaming.swift $L/LauncherOrder.swift \
                           $L/LauncherRankingStore.swift $L/LauncherSuggestions.swift \
                           Tinycast/Features/Launcher/Service/AppIndex.swift \
                           Tinycast/Features/SystemActions/Model/SystemAction.swift \
                           Tinycast/Features/Launcher/Service/AppLauncher.swift \
                           Tinycast/Features/Launcher/Service/RunningAppsMonitor.swift \
                           Tinycast/Features/Launcher/Service/FavoritesStore.swift \
                           Tinycast/Features/Launcher/Service/AliasStore.swift \
                           Tinycast/Features/Launcher/Service/VisibilityStore.swift \
                           Tinycast/Features/Launcher/Service/BundleNameCache.swift \
                           Tinycast/Platform/AppDisplayName.swift Tinycast/Platform/BundleLocalization.swift \
                           Tinycast/Platform/SystemLanguages.swift \
                           Tinycast/Platform/Images/FileIconStamp.swift Tinycast/Platform/Memo.swift \
                           Tinycast/Platform/Signposts.swift Tinycast/Platform/NotificationToken.swift \
                           Tinycast/Platform/LocalizedResource.swift \
                           Tinycast/Features/Launcher/UI/LauncherRows.swift \
                           Tinycast/Features/Launcher/Model/Fallback.swift \
                           Tinycast/Platform/AppPaths.swift
run LauncherFileTests      $L/LauncherFileFormat.swift \
                           Tinycast/Features/Settings/Model/SettingsFileJSON.swift
run LauncherSettingsFileTests \
                           $L/LauncherFileFormat.swift $L/CommandID.swift $L/CommandCatalog.swift \
                           Tinycast/Features/Launcher/Service/LauncherSettingsFile.swift \
                           Tinycast/Features/Launcher/Service/AliasStore.swift \
                           Tinycast/Features/Launcher/Service/VisibilityStore.swift \
                           Tinycast/Features/Settings/SettingsTab.swift \
                           Tinycast/Features/Settings/Model/*.swift \
                           Tinycast/Features/Settings/Service/SettingsFileRepository.swift \
                           Tinycast/Features/HotKeys/Service/HotKeySettingsFile.swift \
                           Tinycast/Features/HotKeys/Service/KeyShortcut.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyBinding.swift \
                           Tinycast/Features/HotKeys/Model/HotKeySpelling.swift \
                           Tinycast/Features/HotKeys/Model/DoubleTapModifier.swift \
                           Tinycast/Features/HotKeys/Model/ModifierKey.swift \
                           Tinycast/Features/HotKeys/Model/HyperKey.swift \
                           Tinycast/Features/HotKeys/Model/HIDKeyMapping.swift \
                           Tinycast/Platform/ASCIIKeyboardLayout.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkStore.swift \
                           Tinycast/Features/Quicklinks/Service/QuicklinkSettingsFile.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift \
                           Tinycast/Features/CustomCommands/Service/CustomCommandSettingsFile.swift \
                           Tinycast/Features/SystemActions/Model/SystemAction.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Platform/LocalizedResource.swift \
                           Tinycast/Features/HotKeys/Service/HotKeyManager.swift \
                           Tests/HotKeyFixtures.swift \
                           Tinycast/Platform/AppPaths.swift
run CalcTests              Tinycast/Features/Calculator/Model/*.swift
run ClipboardTests         Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                           Tinycast/Features/Clipboard/Model/ColorValue.swift \
                           Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                           Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                           Tinycast/Platform/AppPaths.swift
run ClipboardCoordinatorTests Tinycast/Features/Clipboard/UI/ClipboardCoordinator.swift \
                           Tinycast/Features/Clipboard/Model/*.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift \
                           Tinycast/Palette/PaletteState.swift Tinycast/Palette/PaletteMode.swift \
                           Tinycast/DesignSystem/Scrolling/ScrollIntent.swift \
                           Tinycast/Palette/HoverArming.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift \
                           Tinycast/Platform/AppPaths.swift
run ClipboardThumbnailTests Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                           Tinycast/Features/Clipboard/Model/ColorValue.swift \
                           Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                           Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                           Tinycast/Platform/ProcessExit.swift \
                           Tinycast/Platform/Images/ImageThumbnail.swift \
                           Tinycast/Platform/Images/ThumbnailCache.swift \
                           Tinycast/Platform/AppPaths.swift
# `Q` is the URL detector a drag payload builds its link with, rather than a second one.
Q=Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift
run ClipboardSearchTests   Tinycast/Features/Clipboard/Model/*.swift Tinycast/Platform/Images/ImageDerivative.swift $Q \
                           Tinycast/Platform/AppPaths.swift
run PasteSequenceTests     Tinycast/Features/Clipboard/Model/*.swift Tinycast/Platform/Images/ImageDerivative.swift $Q \
                           Tinycast/Platform/AppPaths.swift
run ClipboardTextTests     Tinycast/Features/Clipboard/Model/*.swift Tinycast/Platform/Images/ImageDerivative.swift $Q \
                           Tinycast/Features/Clipboard/Service/ClipboardTextExtractor.swift \
                           Tinycast/Features/Clipboard/Service/ClipboardTextIndexer.swift \
                           Tinycast/Features/Clipboard/Service/ClipboardTextWorker.swift \
                           Tinycast/Platform/ProcessExit.swift \
                           Tinycast/Platform/AppPaths.swift
run PasteboardTests        Tinycast/Platform/PasteboardFiles.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                           Tinycast/Features/Clipboard/Model/ColorValue.swift \
                           Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                           Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                           Tinycast/Features/Clipboard/Service/ClipboardManager.swift \
                           Tinycast/Features/Clipboard/Service/Paster.swift \
                           Tinycast/Platform/AppPaths.swift
run PaletteSelectionTests  Tinycast/Features/PaletteRowIndex.swift
run AppearanceTests        Tinycast/Platform/Appearance.swift \
                           Tinycast/DesignSystem/Theme.swift \
                           Tinycast/DesignSystem/InterfaceMetrics.swift \
                           Tinycast/Features/Settings/AppAppearance.swift
run LanguageTests          Tinycast/Features/Settings/AppLanguage.swift
run LocalizedResourceTests Tinycast/Platform/LocalizedResource.swift
run RelaunchTests          Tinycast/App/AppDelegate.swift Tinycast/Platform/RelaunchRunner.swift
run InterfaceSizeTests     Tinycast/Platform/Appearance.swift \
                           Tinycast/DesignSystem/Theme.swift \
                           Tinycast/DesignSystem/InterfaceMetrics.swift \
                           Tinycast/Features/Settings/InterfaceSize.swift
run PalettePlacementTests  Tinycast/Platform/Appearance.swift \
                           Tinycast/DesignSystem/Theme.swift \
                           Tinycast/DesignSystem/InterfaceMetrics.swift \
                           Tinycast/Features/Settings/InterfaceSize.swift \
                           Tinycast/Palette/PalettePlacement.swift
run PaletteMenuClickTests  Tinycast/Platform/Appearance.swift \
                           Tinycast/DesignSystem/Theme.swift \
                           Tinycast/Platform/WindowLevel.swift \
                           Tinycast/Platform/NotificationToken.swift \
                           Tinycast/DesignSystem/Interaction/KeyboardFocus.swift \
                           Tinycast/DesignSystem/Interaction/Motion.swift \
                           Tinycast/DesignSystem/Interaction/AnimatedPanel.swift \
                           Tinycast/Palette/PalettePanel.swift
run FormInputTests         Tinycast/Platform/Appearance.swift \
                           Tinycast/DesignSystem/Theme.swift \
                           Tinycast/DesignSystem/InterfaceMetrics.swift \
                           Tinycast/DesignSystem/FormTextInput.swift \
                           Tinycast/DesignSystem/FormTextArea.swift
run ScrollRevealTests      Tinycast/DesignSystem/Scrolling/SelectionReveal.swift
run KeyboardFocusTests     Tinycast/DesignSystem/Interaction/KeyboardFocus.swift
run CommandEscapeTapTests  Tinycast/Palette/CommandEscapeTap.swift
run PaletteEscapeTests     Tinycast/Palette/PaletteMode.swift \
                           Tinycast/Palette/PaletteEscapeAction.swift \
                           Tinycast/Palette/CommandEscapeTap.swift \
                           Tinycast/Features/Settings/EscapeKeyBehavior.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift
run PaletteNavigationTests Tinycast/Palette/PaletteState.swift \
                           Tinycast/Palette/PaletteCoordinator.swift \
                           Tinycast/DesignSystem/Scrolling/ScrollIntent.swift \
                           Tinycast/Palette/PaletteMode.swift \
                           Tinycast/Palette/HoverArming.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardStore.swift \
                           Tinycast/Platform/Images/ImageDerivative.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFilter.swift \
                           Tinycast/Features/Clipboard/Model/ClipboardFileKind.swift \
                           Tinycast/Features/Clipboard/Model/ColorValue.swift \
                           Tinycast/Features/Clipboard/Model/ColorFormat.swift \
                           Tinycast/Features/Clipboard/Model/ColorSpaces.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift \
                           Tinycast/Platform/AppPaths.swift
run PaletteFilterTests     Tinycast/Palette/PaletteMode.swift \
                           Tinycast/Palette/PaletteFilterAction.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift
run ActionMenuSearchTests  Tinycast/Palette/ActionMenuSearchQuery.swift \
                            Tinycast/Features/Launcher/Model/SearchRelevance.swift
run PaletteShortcutTests   Tinycast/Palette/PaletteShortcut.swift
run ASCIILayoutTests       Tinycast/Platform/ASCIIKeyboardLayout.swift
run PaletteTabTests        Tinycast/Palette/PaletteMode.swift \
                           Tinycast/Palette/PaletteTabAction.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift
run CompactBarTests        Tinycast/Features/Launcher/Model/CompactBarSelection.swift \
                           Tinycast/Features/Settings/AppSettingsKey.swift \
                           Tinycast/Features/Settings/Model/*.swift \
                           Tinycast/Features/Launcher/Model/CommandID.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/SystemActions/Model/SystemAction.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Platform/LocalizedResource.swift
run HotKeyTests            Tinycast/Features/HotKeys/Model/DoubleTapModifier.swift \
                           Tinycast/Features/HotKeys/Model/ModifierKey.swift \
                           Tinycast/Features/HotKeys/Model/ModifierKeyDetector.swift \
                           Tinycast/Features/HotKeys/Model/DoubleTapDetector.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyBinding.swift \
                           Tinycast/Features/HotKeys/Model/HotKeySpelling.swift \
                           Tinycast/Features/HotKeys/Model/HyperKey.swift \
                           Tinycast/Features/HotKeys/Model/HIDKeyMapping.swift \
                           Tinycast/Platform/ASCIIKeyboardLayout.swift \
                           Tinycast/Features/HotKeys/Service/KeyShortcut.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction.swift \
                           Tinycast/Features/Launcher/Model/CommandID.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/SystemActions/Model/SystemAction.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Platform/LocalizedResource.swift
run CalloutTests           Tinycast/Platform/Appearance.swift \
                           Tinycast/DesignSystem/Theme.swift \
                           Tinycast/DesignSystem/InterfaceMetrics.swift \
                           Tinycast/Features/HotKeys/UI/CalloutPlacement.swift
run IconCacheTests         Tinycast/Platform/Appearance.swift \
                           Tinycast/Platform/Images/IconCache.swift
run EntryIconTests         Tinycast/Platform/Appearance.swift \
                           Tinycast/Platform/Images/IconCache.swift \
                           Tinycast/Platform/Images/FileIconStamp.swift
run WindowCommandTests     Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCycle.swift \
                           Tinycast/Features/WindowManagement/Model/WindowPlacementEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowActionMemory.swift \
                           Tinycast/Platform/LocalizedResource.swift
run WindowPresetTests      Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowShortcutPreset.swift \
                           Tinycast/Features/HotKeys/Model/DoubleTapModifier.swift \
                           Tinycast/Features/HotKeys/Model/ModifierKey.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyBinding.swift \
                           Tinycast/Features/HotKeys/Model/HyperKey.swift \
                           Tinycast/Features/HotKeys/Model/HIDKeyMapping.swift \
                           Tinycast/Platform/ASCIIKeyboardLayout.swift \
                           Tinycast/Features/HotKeys/Service/KeyShortcut.swift \
                           Tinycast/Platform/LocalizedResource.swift
run SpaceGestureTests      Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/SpaceGesture.swift \
                           Tinycast/Platform/LocalizedResource.swift
run WindowLayoutTests      Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCycle.swift \
                           Tinycast/Features/WindowManagement/Model/WindowPlacementEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutAnchor.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutDisplay.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayout.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutGeometry.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutPlan.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutStore.swift \
                           Tinycast/Features/WindowManagement/Model/CustomWindowSize.swift \
                           Tinycast/Features/WindowManagement/Model/CustomWindowSizeStore.swift \
                           Tinycast/Platform/LocalizedResource.swift
run DeepLinkTests          Tinycast/Features/DeepLinks/Model/DeepLink.swift \
                           Tinycast/Features/DeepLinks/Model/DeepLinkInput.swift \
                           Tinycast/Features/DeepLinks/Model/DeepLinkConsentPolicy.swift \
                           Tinycast/Features/DeepLinks/Model/DeepLinkSource.swift \
                           Tinycast/Features/DeepLinks/Model/CustomWindowSize+DeepLink.swift \
                           Tinycast/Features/Settings/SettingsTab.swift \
                           Tinycast/Features/Launcher/Model/CommandID.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction+EntryID.swift \
                           Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/SystemActions/Model/SystemAction.swift \
                           Tinycast/Features/CustomCommands/Model/CustomCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCycle.swift \
                           Tinycast/Features/WindowManagement/Model/WindowPlacementEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutAnchor.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutDisplay.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayout.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutGeometry.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutKind.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutEngine.swift \
                           Tinycast/Features/WindowManagement/Model/RoomGrid.swift \
                           Tinycast/Features/WindowManagement/Model/RoomWindow.swift \
                           Tinycast/Features/WindowManagement/Model/Room.swift \
                           Tinycast/Features/WindowManagement/Model/CustomWindowSize.swift \
                           Tinycast/Platform/LocalizedResource.swift
run WindowRoomTests        Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCycle.swift \
                           Tinycast/Features/WindowManagement/Model/WindowPlacementEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutAnchor.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutDisplay.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayout.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutGeometry.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutPlan.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutKind.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutEngine.swift \
                           Tinycast/Features/WindowManagement/Model/RoomGrid.swift \
                           Tinycast/Features/WindowManagement/Model/RoomWindow.swift \
                           Tinycast/Features/WindowManagement/Model/Room.swift \
                           Tinycast/Features/WindowManagement/Model/RoomWindowMatcher.swift \
                           Tinycast/Features/WindowManagement/Model/RoomParking.swift \
                           Tinycast/Features/WindowManagement/Model/RoomPlan.swift \
                           Tinycast/Features/WindowManagement/Model/RoomArrangement.swift \
                           Tinycast/Features/WindowManagement/Model/RoomStore.swift \
                           Tinycast/Features/WindowManagement/Model/RoomMinimumSizeStore.swift \
                           Tinycast/Features/WindowManagement/Model/RoomParkingLedger.swift \
                           Tinycast/Platform/LocalizedResource.swift
run WindowFileTests        Tinycast/Features/WindowManagement/Model/WindowCommand.swift \
                           Tinycast/Features/WindowManagement/Model/WindowCycle.swift \
                           Tinycast/Features/WindowManagement/Model/WindowPlacementEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutAnchor.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutDisplay.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayout.swift \
                           Tinycast/Features/WindowManagement/Model/WindowLayoutGeometry.swift \
                           Tinycast/Features/WindowManagement/Model/CustomWindowSize.swift \
                           Tinycast/Features/WindowManagement/Model/Room.swift \
                           Tinycast/Features/WindowManagement/Model/RoomWindow.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutKind.swift \
                           Tinycast/Features/WindowManagement/Model/RoomGrid.swift \
                           Tinycast/Features/WindowManagement/Model/RoomLayoutEngine.swift \
                           Tinycast/Features/WindowManagement/Model/WindowManagementFileFormat.swift \
                           Tinycast/Features/Settings/Model/SettingsFileJSON.swift \
                           Tinycast/Features/Settings/Model/SettingsFileIdentity.swift \
                           Tinycast/Platform/LocalizedResource.swift
run QuicklinkTests         Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkStore.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkArchive.swift \
                           Tinycast/Features/Quicklinks/Model/RaycastQuicklinkImport.swift \
                           Tinycast/Platform/AppPaths.swift
run QuicklinkCoordinatorTests Tinycast/Features/Quicklinks/Model/Quicklink.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkDestination.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkStore.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkArchive.swift \
                           Tinycast/Features/Quicklinks/UI/QuicklinkCoordinator.swift \
                           Tinycast/Features/Quicklinks/UI/QuicklinkArgumentsAccessory.swift \
                           Tinycast/Features/Quicklinks/Model/QuicklinkTemplate.swift \
                           Tinycast/Platform/AppPaths.swift
run HyperKeyEngineTests    Tinycast/Features/HotKeys/Model/HyperKeyEngine.swift \
                           Tinycast/Features/HotKeys/Model/HyperKey.swift \
                           Tinycast/Features/HotKeys/Model/HIDKeyMapping.swift \
                           Tinycast/Features/HotKeys/Model/ModifierKey.swift \
                           Tinycast/Features/HotKeys/Model/DoubleTapModifier.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyBinding.swift \
                           Tinycast/Features/HotKeys/Service/KeyShortcut.swift \
                           Tinycast/Platform/ASCIIKeyboardLayout.swift
run HyperKeyTests          Tinycast/Features/HotKeys/Model/HIDKeyMapping.swift \
                           Tinycast/Features/HotKeys/Model/HyperKeyConflictPolicy.swift \
                           Tinycast/Features/HotKeys/Service/KeyboardRemapper.swift \
                           Tinycast/Features/HotKeys/Service/RemapInstanceLock.swift \
                           Tests/HyperKeyFixtures.swift
run HotKeyDispatchTests    Tinycast/Features/HotKeys/Model/DoubleTapModifier.swift \
                           Tinycast/Features/HotKeys/Model/ModifierKey.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyBinding.swift \
                           Tinycast/Features/HotKeys/Model/HyperKey.swift \
                           Tinycast/Features/HotKeys/Model/HIDKeyMapping.swift \
                           Tinycast/Features/HotKeys/Model/HotKeyAction.swift \
                           Tinycast/Features/HotKeys/Service/KeyShortcut.swift \
                           Tinycast/Features/HotKeys/Service/HotKeyManager.swift \
                           Tinycast/Platform/ASCIIKeyboardLayout.swift \
                           Tests/HotKeyDispatchFixtures.swift \
                           Tests/HotKeyFixtures.swift
run SettingsFileTests      Tinycast/Features/Settings/Model/*.swift \
                           Tinycast/Features/Settings/Service/SettingsFileRepository.swift \
                           Tinycast/Migrations/RetiredSettingsMigration.swift \
                           Tinycast/Platform/AppPaths.swift
run BundleIdentifierMigrationTests Tinycast/Migrations/BundleIdentifierMigration.swift

if [ "$ran" -eq 0 ]; then
    echo "No harness named '$only'." >&2
    exit 2
fi

# `sort -s` is stable, so the slow harnesses lead and everything else keeps its declaration order.
JOBS="${TINYCAST_TEST_JOBS:-4}"
export TINYCAST_TEST_TIMEOUT="${TINYCAST_TEST_TIMEOUT:-300}"
started=$SECONDS

# Numbers each result, and names what is still running whenever the output goes quiet.
report() {
    local finished=0 line asked running file
    while :; do
        asked=$SECONDS
        if IFS= read -r -t 15 line; then
            case "$line" in
                "dispatch "*)
                    [ "$finished" -eq "$ran" ] || return 1
                    return "${line#dispatch }";;
            esac
            finished=$((finished + 1))
            printf '[%*d/%d] %s\n' "${#ran}" "$finished" "$ran" "$line"
            continue
        fi
        # Bash 3.2 returns the same status for a timeout and EOF; only EOF comes back at once.
        if [ $((SECONDS - asked)) -lt 10 ]; then return 1; fi
        running=""
        for file in "$BIN"/*.running; do
            [ -e "$file" ] && running="$running $(basename "$file" .running)"
        done
        printf '        \033[2mstill running after %ds:%s\033[0m\n' $((SECONDS - started)) "$running"
    done
}

dispatch() {
    [ -s "$1" ] || return 0
    sort -s -k1,1n "$1" | cut -d' ' -f2- | xargs -P "$2" -L1 "$SELF" --exec
}

# Without this the suite reports "all passed" whenever dispatch itself dies and no harness ran.
if ! {
    dispatch "$QUEUE" "$JOBS"
    echo "dispatch $?"
} | report; then
    echo "harness dispatch failed; no result below can be trusted" >&2
    exit 1
fi
elapsed=$((SECONDS - started))

# A compiler diagnostic is far longer than PIPE_BUF, so the workers log it and it is replayed here.
while read -r _ name _; do
    if [ -f "$BIN/$name.failed" ]; then failed+=("$name"); fi
done < "$QUEUE"

if [ ${#failed[@]} -gt 0 ]; then
    for name in "${failed[@]}"; do
        printf '\n\033[31m--- %s ---\033[0m\n' "$name"
        cat "$BIN/$name.log"
    done
    printf '\n\033[31mFAILED\033[0m  %d of %d harness(es) failed in %ds: %s\n' \
        "${#failed[@]}" "$ran" "$elapsed" "${failed[*]}" >&2
    exit 1
fi
printf '\n\033[32mPASSED\033[0m  All %d harness(es) passed in %ds.\n' "$ran" "$elapsed"
