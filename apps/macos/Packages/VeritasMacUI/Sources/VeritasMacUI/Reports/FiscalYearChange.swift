import SwiftUI
import VeritasKit

/// Runs `action` when Settings changes the fiscal year, so an open Year or
/// Quarter range moves to the fiscal year that holds it (ST-13.1).
private struct FiscalYearChange: ViewModifier {
	@AppStorage(DatePreferences.fiscalYearStartKey, store: AppPreferences.store) private var start = 1
	let action: () async -> Void

	func body(content: Content) -> some View {
		content.onChange(of: start) { Task { await action() } }
	}
}

extension View {
	func onFiscalYearChange(_ action: @escaping () async -> Void) -> some View {
		modifier(FiscalYearChange(action: action))
	}
}
