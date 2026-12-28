import SwiftUI
import VeritasDesign
import VeritasKit

/// Wrapped under Reports (R-WRAP-1, design/wrapped-story.md): the years on
/// offer. In December this year's story waits at the top; every month, the
/// finished years are kept below, each to watch again or save as a PDF.
struct WrappedScreen: View {
	let workspace: WorkspaceModel
	@State private var archive: WrappedArchiveModel
	@State private var pdfYear: PDFYear?

	init(workspace: WorkspaceModel, archive: WrappedArchiveModel? = nil) {
		self.workspace = workspace
		_archive = State(initialValue: archive ?? WrappedArchiveModel(workspace: workspace))
	}

	var body: some View {
		Group {
			if !archive.isLoaded {
				Color.clear
			} else if archive.years.isEmpty {
				EmptyState(titles: DelightWords.Empty.wrappedArchiveTitles, symbol: "sparkles", message: DelightWords.Empty.wrappedArchiveMessage)
					.containerIdentifier("wrapped.empty")
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: Spacing.s6) {
						if let year = archive.currentYear {
							current(year)
						}
						if !archive.archived.isEmpty {
							VStack(alignment: .leading, spacing: Spacing.s3) {
								Text("Past years")
									.font(.text(.heading, weight: .semibold))
									.foregroundStyle(.textPrimary)
									.accessibilityAddTraits(.isHeader)
								LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.pastTile.width, maximum: Self.pastTile.width), spacing: Spacing.s5, alignment: .leading)], alignment: .leading, spacing: Spacing.s5) {
									ForEach(archive.archived, id: \.self) { year in
										pastYear(year)
									}
								}
							}
						}
					}
					.padding(Spacing.s6)
					.frame(maxWidth: .infinity, alignment: .leading)
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(.surfaceWindow)
		.loads(!archive.isLoaded, failure: archive.failure, in: workspace) { await archive.load() }
		.navigationTitle("Wrapped")
		.task(id: workspace.changeCount) { await archive.load() }
		.takeover(item: $pdfYear, size: .small) { pdf in
			WrappedPDFSheet(workspace: workspace, year: pdf.id)
		}
		.containerIdentifier("screen.wrapped")
	}

	static let bandHeight: CGFloat = 240
	static let pastTile = CGSize(width: 220, height: 160)

	private func current(_ year: Int32) -> some View {
		let theme = WrappedTheme.of(.opening)
		return HStack(alignment: .center, spacing: Spacing.s5) {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				Text(String(year))
					.font(WrappedType.figure(TextSize.hero.rawValue))
					.tracking(-TextSize.hero.rawValue * 0.03)
					.lineLimit(1)
					.minimumScaleFactor(0.5)
				Text("Through \(WrappedWords.day(archive.season.today)).")
					.font(WrappedType.line(TextSize.title.rawValue))
					.foregroundStyle(theme.ink.opacity(0.9))
			}
			.foregroundStyle(theme.ink)
			Spacer(minLength: Spacing.s5)
			HStack(spacing: Spacing.s3) {
				pdfButton(year)
					.buttonStyle(.secondary)
					.controlSize(.extraLarge)
				Button(WrappedWords.watch(year)) { workspace.openWrappedStory(year: year) }
					.buttonStyle(.primary)
					.controlSize(.extraLarge)
					.accessibilityIdentifier("wrapped.watch.\(year)")
			}
		}
		.padding(.horizontal, Spacing.s7)
		.frame(maxWidth: .infinity, minHeight: Self.bandHeight, alignment: .leading)
		.background(RoundedRectangle(cornerRadius: Radius.section).fill(theme.background))
		.environment(\.colorScheme, .dark)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.current")
	}

	private func pastYear(_ year: Int32) -> some View {
		let theme = WrappedTheme.of(.ledger)
		return Button { workspace.openWrappedStory(year: year) } label: {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				Text(String(year))
					.font(.system(size: TextSize.display.rawValue, weight: .semibold, design: .rounded))
				Text(WrappedWords.watch(year))
					.font(.text(.body, weight: .medium))
					.foregroundStyle(theme.ink.opacity(0.9))
			}
			.foregroundStyle(theme.ink)
			.padding(Spacing.s4)
			.frame(width: Self.pastTile.width, height: Self.pastTile.height, alignment: .bottomLeading)
			.background(theme.background, in: .rect(cornerRadius: Radius.section))
			.contentShape(.rect(cornerRadius: Radius.section))
		}
		.buttonStyle(.plain)
		.accessibilityLabel(WrappedWords.watch(year))
		.accessibilityIdentifier("wrapped.watch.\(year)")
		.overlay(alignment: .topTrailing) {
			pdfButton(year)
				.buttonStyle(.secondary)
				.controlSize(.small)
				.fixedSize()
				.padding(Spacing.s2)
				.environment(\.colorScheme, .dark)
		}
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.year.\(year)")
	}

	private func pdfButton(_ year: Int32) -> some View {
		Button(WrappedWords.saveAsPDF) { pdfYear = PDFYear(id: year) }
			.accessibilityIdentifier("wrapped.pdf.\(year)")
	}

	private struct PDFYear: Identifiable {
		let id: Int32
	}
}
