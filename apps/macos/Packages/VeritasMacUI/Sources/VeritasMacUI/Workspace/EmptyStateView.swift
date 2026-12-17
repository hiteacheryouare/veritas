import SwiftUI
import VeritasDesign

/// First launch, or after Close Budget: where the budget comes from. A fresh
/// budget and every importer Veritas has sit side by side as equals, so none
/// is the default button. At launch the launch logo lands on this lockup, and
/// the rest arrives once it has.
struct EmptyStateView: View {
	let isWorking: Bool
	let sources: [BudgetSource]
	let choose: (BudgetSource) -> Void
	/// The launch logo still covers the window.
	var isCovered = false
	/// Where the lockup draws, in global coordinates, for the launch logo to land on.
	var lockupMoved: (CGRect) -> Void = { _ in }

	static let lockupCapHeight: CGFloat = 36

	var body: some View {
		SplashContent(isWorking: isWorking, isCovered: isCovered, sources: sources, choose: choose, lockupMoved: lockupMoved)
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

/// The ways a budget can start, in the order the screen offers them.
enum BudgetSource: String, CaseIterable, Identifiable {
	case fresh
	case actual
	case ynab
	case bankFile
	case appCsv
	case veritas

	var id: String { rawValue }

	var title: String {
		switch self {
		case .fresh: "New budget"
		case .actual: "Actual"
		case .ynab: "YNAB"
		case .bankFile: "Bank file"
		case .appCsv: "Another app's CSV"
		case .veritas: "A Veritas budget"
		}
	}

	var line: String {
		switch self {
		case .fresh: "Start from scratch. A few questions set it up."
		case .actual: "The .zip from Export data in Actual's settings."
		case .ynab: "The plan and register files from YNAB's export."
		case .bankFile: "An OFX or QIF file from your bank's website."
		case .appCsv: "Mint, Monarch, Copilot, or any CSV with an account column."
		case .veritas: "A budget file saved by Veritas, on this Mac or a shared drive."
		}
	}

	var symbol: String {
		switch self {
		case .fresh: "sparkles"
		case .actual: "shippingbox"
		case .ynab: "tray.and.arrow.down"
		case .bankFile: "building.columns"
		case .appCsv: "tablecells"
		case .veritas: "folder"
		}
	}

	/// The identifiers UI tests already use stay on their tiles.
	var identifier: String {
		switch self {
		case .fresh: "newBudget"
		case .actual: "importFromActual"
		case .ynab: "importFromYnab"
		case .bankFile: "importBankFile"
		case .appCsv: "importAppCsv"
		case .veritas: "openVeritasBudget"
		}
	}
}

/// The lockup, the question and the tiles.
struct SplashContent: View {
	let isWorking: Bool
	let isCovered: Bool
	let sources: [BudgetSource]
	let choose: (BudgetSource) -> Void
	let lockupMoved: (CGRect) -> Void

	private let columns = [GridItem(.adaptive(minimum: 220, maximum: 260), spacing: Spacing.s3)]

	var body: some View {
		VStack(spacing: Spacing.s3) {
			VeritasLockup(capHeight: EmptyStateView.lockupCapHeight)
				.foregroundStyle(.textOnBrand)
				.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lockupMoved($0) }
				.padding(.bottom, Spacing.s5)
			VStack(spacing: Spacing.s4) {
				VStack(spacing: Spacing.s2) {
					Text("Where's your budget coming from?")
						.font(.text(.title, weight: .semibold))
						.foregroundStyle(.textOnBrand)
						.accessibilityAddTraits(.isHeader)
						.accessibilityIdentifier("importFrom.title")
					Text("Start fresh, or bring your history with you.")
						.font(.text(.body))
						.foregroundStyle(.textOnBrandSecondary)
						.multilineTextAlignment(.center)
				}
				LazyVGrid(columns: columns, spacing: Spacing.s3) {
					ForEach(sources) { source in
						Button { choose(source) } label: { SourceTile(source: source) }
							.buttonStyle(SplashTileStyle())
							.accessibilityLabel(source.title)
							.accessibilityHint(source.line)
							.accessibilityIdentifier(source.identifier)
					}
				}
				.frame(maxWidth: 800)
				.disabled(isWorking)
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
		.accessibilityIdentifier("screen.importFrom")
	}
}

private struct SourceTile: View {
	let source: BudgetSource

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s3) {
			Image(systemName: source.symbol)
				.font(.system(size: 18, weight: .medium))
				.frame(width: 36, height: 36)
				.background(Color.textOnBrand.opacity(0.14), in: .rect(cornerRadius: Radius.control, style: .continuous))
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(source.title)
					.font(.text(.body, weight: .semibold))
					.foregroundStyle(.textOnBrand)
				Text(source.line)
					.font(.text(.caption))
					.foregroundStyle(.textOnBrandSecondary)
					.fixedSize(horizontal: false, vertical: true)
					.multilineTextAlignment(.leading)
			}
			Spacer(minLength: 0)
		}
		.foregroundStyle(.textOnBrand)
		.padding(Spacing.s3)
		.frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
	}
}

/// A light-on-brand card for a tile: the same fill and focus border as the
/// splash's capsules, lifting a little under the pointer.
struct SplashTileStyle: ButtonStyle {
	static let shape = RoundedRectangle(cornerRadius: Radius.section, style: .continuous)
	@Environment(\.isEnabled) private var isEnabled
	@Environment(\.isFocused) private var isFocused
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var isHovering = false

	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.background(Color.textOnBrand.opacity(configuration.isPressed ? SplashButtonStyle.pressedFill : isHovering ? 0.18 : 0.1), in: Self.shape)
			.overlay {
				let width: CGFloat = isFocused ? 2 : 1
				Self.shape.subtracting(Self.shape.inset(by: width)).fill(Color.textOnBrand.opacity(isFocused ? 0.9 : isHovering ? 0.4 : 0.2))
			}
			.contentShape(Self.shape)
			.scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
			.motion(.press, value: configuration.isPressed)
			.motion(.instant, value: isHovering)
			.onHover { isHovering = isEnabled && $0 }
			.focusEffectDisabled()
			.opacity(isEnabled ? 1 : 0.55)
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
