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
				Color.brand.ignoresSafeArea()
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
		case .fresh: "Start from scratch and answer a few questions to set it up."
		case .actual: "The .zip from Export data in Actual's settings."
		case .ynab: "The plan and register files from YNAB's export."
		case .bankFile: "An OFX, QFX or QIF file from your bank's website."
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
				}
				LazyVGrid(columns: columns, spacing: Spacing.s3) {
					ForEach(sources) { source in
						Button { choose(source) } label: { SourceTile(source: source) }
							.buttonStyle(.secondary)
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
		.containerIdentifier("screen.importFrom")
	}
}

private struct SourceTile: View {
	let source: BudgetSource

	var body: some View {
		HStack(alignment: .top, spacing: Spacing.s3) {
			Image(systemName: source.symbol)
				.font(.text(.heading, weight: .medium))
				.frame(width: 36, height: 36)
				.background(Color.textOnBrand.opacity(0.14), in: .rect(cornerRadius: Radius.control, style: .continuous))
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: Spacing.s0) {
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
