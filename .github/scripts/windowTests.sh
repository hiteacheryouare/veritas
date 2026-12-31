#!/bin/bash
# windowTests.sh <a|b|rest> [<minutes> <log>]
# Runs one shard of VeritasMacUI's tests, or without a log only prints its swift test arguments. `a` and `b` name their
# suites and `rest` takes every other one, so a new suite runs there until it's worth moving.
set -euo pipefail

a=(
	WalletScreenshotTests AppIconResolutionTests StatementPacketOnRealBudgetTests MultiMonthWindowFitTests PageInMinimumWindowTests
	SettingsCatalogTests MoreMenuLabelTests MultiMonthFirstOpenTests ClippedTextTests AxisLabelSweepTests OnboardingWindowFitTests
	BalanceGraphTimeAxisTests GoalWordsTests ComponentBehaviorTests ChartColorTests DrainBarRoomTests BudgetFieldOnRealBudgetTests
	TakeoverRealFitTests SidebarTests RegisterAmountFitTests RegisterCellTruncationTests TaxPDFTests PaycheckCoinContrastTests
	BudgetScreenshotTests
)
b=(
	InterestFitTests AccountIdentityTests CoachMarkPlacementTests ReportLayoutTests ReportScreenshotTests SeasonalTimingTests
	NoticeJourneyTests OnboardingViewTests WithoutColorScreenshotTests BudgetNarrowingRealBudgetTests AddEnvelopeFromMenuTests
	PageHistoryRealUseTests AccountsColumnFitTests BookmarkedBudgetSettingsTests DropHoldTests PayeeMergeKeyTests RulesScreenshotTests
	MagicMoneyScreenshotTests TypedInItsRowTests ImportDialogKeyTests MonthAxisScreenshotTests ReconcileBarFitTests
	LaunchHandoffInWindowTests PromptPresentationTests ForecastScreenshotTests SettingsSheetScreenshotTests TaxScreenshotTests
)

# These run in a process of their own, in steps of their own.
alone=(
	'\.ToolbarSegmentKeyboardTests/' '\.SettingsSearchFocusTests/' '\.InterestTypingTests/'
	'\.AccentSystemControlsTests/everyCheckboxIsDrawnOnTheFill'
)
# The tour card draws no readable text on the hosted image, so its two text checks run locally only.
localOnly=('\.TourScreenshotTests/(theCardSaysItsStepAndPosition|theLongestCardDrawsAllOfItsWords)')

suites() {
	local IFS='|'
	echo "\\.($*)/"
}

case ${1-} in
a) arguments=(--filter "$(suites "${a[@]}")") ;;
b) arguments=(--filter "$(suites "${b[@]}")") ;;
rest) arguments=(--skip "$(suites "${a[@]}" "${b[@]}")") ;;
*)
	echo "windowTests.sh: no shard called '${1-}'" >&2
	exit 1
	;;
esac
for tests in "${alone[@]}" "${localOnly[@]}"; do arguments+=(--skip "$tests"); done

if [ $# -eq 1 ]; then
	printf '%s\n' "${arguments[@]}"
else
	exec "$(dirname "$0")/swiftTests.sh" "$2" "$3" 1 "${arguments[@]}"
fi
