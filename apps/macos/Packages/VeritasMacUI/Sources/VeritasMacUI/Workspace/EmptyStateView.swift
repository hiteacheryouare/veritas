import SwiftUI
import VeritasDesign

/// First launch, or after Close Budget: the splash, with two equal ways in
/// (D53), so neither is the default button. At launch the launch logo lands
/// on this lockup, and the rest arrives once it has.
struct EmptyStateView: View {
	let isWorking: Bool
	let newBudget: () -> Void
	let importActualZip: () -> Void
	/// The launch logo still covers the window.
	var isCovered = false
	/// Where the lockup draws, in global coordinates, for the launch logo to land on.
	var lockupMoved: (CGRect) -> Void = { _ in }

	static let lockupCapHeight: CGFloat = 36

	var body: some View {
		SplashContent(isWorking: isWorking, isCovered: isCovered, newBudget: newBudget, importActualZip: importActualZip, lockupMoved: lockupMoved)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background {
				LinearGradient(colors: [.brand, .brandDeep], startPoint: .top, endPoint: .bottom)
					.ignoresSafeArea()
			}
			.environment(\.colorScheme, .dark)
			.navigationTitle("Veritas")
			.toolbar(removing: .title)
	}
}

/// The lockup, the words and the two ways in.
struct SplashContent: View {
	let isWorking: Bool
	let isCovered: Bool
	let newBudget: () -> Void
	let importActualZip: () -> Void
	let lockupMoved: (CGRect) -> Void

	var body: some View {
		VStack(spacing: Spacing.s3) {
			VeritasLockup(capHeight: EmptyStateView.lockupCapHeight)
				.foregroundStyle(.textOnBrand)
				.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lockupMoved($0) }
				.padding(.bottom, Spacing.s5)
			VStack(spacing: Spacing.s3) {
				Text("No budget open")
					.font(.text(.title, weight: .semibold))
					.foregroundStyle(.textOnBrand)
				Text("Start a new budget, or import the .zip from Export data in Actual's settings.")
					.font(.text(.body))
					.foregroundStyle(.textOnBrandSecondary)
					.multilineTextAlignment(.center)
				HStack(spacing: Spacing.s3) {
					Button("New budget…", action: newBudget)
						.accessibilityIdentifier("newBudget")
					Button("Import from Actual…", action: importActualZip)
						.accessibilityIdentifier("importFromActual")
				}
				.buttonStyle(SplashButtonStyle())
				.disabled(isWorking)
				.padding(.top, Spacing.s2)
				ProgressView()
					.controlSize(.small)
					.opacity(isWorking ? 1 : 0)
					.accessibilityHidden(!isWorking)
			}
			.offset(y: isCovered ? Spacing.s3 : 0)
			.opacity(isCovered ? 0 : 1)
			.accessibilityHidden(isCovered)
			.motion(.sheet, value: isCovered)
		}
		.padding(Spacing.s6)
	}
}

/// A light-on-brand capsule. Both ways in look alike, so neither reads as the default.
/// It draws its own focus ring, a brighter border. The border is a filled ring:
/// a stroked one left hairlines at the capsule's ends.
struct SplashButtonStyle: ButtonStyle {
	static let fill = 0.14
	static let pressedFill = 0.24
	static let shape = RoundedRectangle(cornerRadius: Size.control / 2, style: .continuous)
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.isFocused) private var isFocused

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.font(.text(.body, weight: .medium))
			.foregroundStyle(.textOnBrand)
			.padding(.horizontal, Spacing.s4)
			.frame(height: Size.control)
			.background(Color.textOnBrand.opacity(configuration.isPressed ? Self.pressedFill : Self.fill), in: Self.shape)
			.overlay {
				let width: CGFloat = isFocused ? 2 : 1
				Self.shape.subtracting(Self.shape.inset(by: width)).fill(Color.textOnBrand.opacity(isFocused ? 0.9 : 0.28))
			}
			.contentShape(Self.shape)
			.focusEffectDisabled()
			.opacity(isEnabled ? 1 : 0.55)
	}
}
