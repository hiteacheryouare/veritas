import SwiftUI
import VeritasDesign
import VeritasKit

/// Wrapped under Insights (R-WRAP-1, design/wrapped-story.md): the years on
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
				ScreenState(kind: .loading)
			} else if archive.years.isEmpty {
				EmptyState("No past years yet", symbol: "sparkles", message: "This year's Wrapped opens in December. Finished years stay here to watch again.")
					.containerIdentifier("wrapped.empty")
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: Spacing.s5) {
						if let year = archive.currentYear {
							current(year)
						}
						if !archive.archived.isEmpty {
							VStack(alignment: .leading, spacing: Spacing.s2) {
								Text("Past years")
									.font(.text(.heading, weight: .semibold))
									.foregroundStyle(.textPrimary)
									.accessibilityAddTraits(.isHeader)
								VStack(spacing: 0) {
									ForEach(archive.archived, id: \.self) { year in
										row(year)
										if year != archive.archived.last { Divider() }
									}
								}
								.cardSurface()
							}
						}
					}
					.frame(maxWidth: 560, alignment: .leading)
					.padding(Spacing.s6)
					.frame(maxWidth: .infinity)
				}
			}
		}
		.background(.surfaceWindow)
		.navigationTitle("Wrapped")
		.task(id: workspace.changeCount) { await archive.load() }
		.sheet(item: $pdfYear) { pdf in
			WrappedPDFSheet(workspace: workspace, year: pdf.id)
		}
		.containerIdentifier("screen.wrapped")
	}

	private func current(_ year: Int32) -> some View {
		let theme = WrappedTheme.of(.opening)
		return VStack(alignment: .leading, spacing: Spacing.s3) {
			Text(String(year))
				.font(WrappedType.figure(72))
				.foregroundStyle(theme.ink)
			Text("Through \(WrappedWords.day(archive.season.today)).")
				.font(WrappedType.detail(17))
				.foregroundStyle(theme.ink.opacity(0.9))
			HStack(spacing: Spacing.s2) {
				Button(WrappedWords.watch(year)) { workspace.openWrappedStory(year: year) }
					.controlSize(.large)
					.buttonStyle(WrappedActionStyle(theme: theme, isProminent: true))
					.accessibilityIdentifier("wrapped.watch.\(year)")
				pdfButton(year)
					.controlSize(.large)
					.buttonStyle(WrappedActionStyle(theme: theme, isProminent: false))
			}
			.padding(.top, Spacing.s2)
		}
		.padding(Spacing.s5)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(RoundedRectangle(cornerRadius: Radius.section).fill(theme.background))
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.current")
	}

	private func row(_ year: Int32) -> some View {
		HStack {
			Text(String(year))
				.font(.text(.body, weight: .semibold))
				.foregroundStyle(.textPrimary)
			Spacer()
			Button("Watch") { workspace.openWrappedStory(year: year) }
				.buttonStyle(.secondary)
				.accessibilityIdentifier("wrapped.watch.\(year)")
			MoreMenu("More for \(String(year))", identifier: "wrapped.more.\(year)") {
				pdfButton(year)
			}
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.year.\(year)")
	}

	private func pdfButton(_ year: Int32) -> some View {
		Button("Save as PDF…") { pdfYear = PDFYear(id: year) }
			.accessibilityIdentifier("wrapped.pdf.\(year)")
	}

	private struct PDFYear: Identifiable {
		let id: Int32
	}
}
