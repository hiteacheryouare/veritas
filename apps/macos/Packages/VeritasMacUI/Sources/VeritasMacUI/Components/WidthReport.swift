import SwiftUI

extension EnvironmentValues {
	/// Told the laid-out width of each view marked `reportsWidth`, for the fit tests.
	@Entry var widthReported: (@MainActor (String, CGFloat) -> Void)?
}

extension View {
	func reportsWidth(_ id: String) -> some View {
		modifier(WidthReport(id: id))
	}
}

private struct WidthReport: ViewModifier {
	let id: String
	@Environment(\.widthReported) private var report

	func body(content: Content) -> some View {
		content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { report?(id, $0) }
	}
}
