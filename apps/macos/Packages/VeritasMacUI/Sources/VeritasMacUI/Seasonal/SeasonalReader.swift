import SwiftUI
import VeritasDesign
import VeritasKit

/// Reads the seasonal state for a window: the clock, the settings, the budget's age on its birthday
/// and the years Wrapped has. It checks again each minute, so a touch starts or ends on time.
struct SeasonalReader<Content: View>: View {
	let model: WorkspaceModel
	@ViewBuilder let content: (SeasonalState) -> Content
	@State private var state = SeasonalState.none
	@State private var settings = SeasonalSettings.stored()

	var body: some View {
		content(state)
			.onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
				let stored = SeasonalSettings.stored()
				if stored != settings { settings = stored }
			}
			.task(id: "\(model.overview?.document.path() ?? "")\(settings)") {
				if state == .none { state = SeasonalState.resolve(budgetAge: nil) }
				while !Task.isCancelled {
					let today = WorkspaceModel.today()
					let age = await model.report { try await $0.budgetAge(today: today) } ?? nil
					var read = SeasonalState.resolve(budgetAge: age)
					if read.layers.contains(.wrappedRibbon) {
						let years = await model.report { try await $0.wrappedYears(today: today) } ?? []
						read.openWrapped(in: years.map(Int.init))
					}
					if Task.isCancelled { return }
					if read != state { state = read }
					try? await Task.sleep(for: .seconds(60))
				}
			}
	}
}
