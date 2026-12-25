import SwiftUI

extension EnvironmentValues {
	/// Told the window frame of each view marked `reportsFrame`, for the fit tests.
	@Entry var frameReported: (@MainActor (String, CGRect) -> Void)?
}

extension View {
	func reportsFrame(_ id: String) -> some View {
		modifier(FrameReport(id: id))
	}
}

private struct FrameReport: ViewModifier {
	let id: String
	@Environment(\.frameReported) private var report

	func body(content: Content) -> some View {
		content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { report?(id, $0) }
	}
}
