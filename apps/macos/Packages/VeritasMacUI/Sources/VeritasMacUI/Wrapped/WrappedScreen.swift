import SwiftUI
import VeritasDesign
import VeritasKit

/// Wrapped under Insights (R-WRAP-1, design/wrapped-story.md): the years on
/// offer. In December this year's story waits at the top; every month, the
/// finished years are kept below, each to watch again or save as a PDF.
struct WrappedScreen: View {
	let workspace: WorkspaceModel
	@State private var archive: WrappedArchiveModel

	init(workspace: WorkspaceModel, archive: WrappedArchiveModel? = nil) {
		self.workspace = workspace
		_archive = State(initialValue: archive ?? WrappedArchiveModel(workspace: workspace))
	}

	var body: some View {
		Group {
			if !archive.isLoaded {
				ScreenState(kind: .loading)
			} else if archive.years.isEmpty {
				ScreenState(kind: .empty(title: "No past years yet.", message: "This year's Wrapped opens in December."), identifier: "wrapped.empty")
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
								.background(RoundedRectangle(cornerRadius: Radius.section).fill(.surfaceGrouped))
								.overlay(RoundedRectangle(cornerRadius: Radius.section).strokeBorder(.edgeGrouped))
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
				Button("Watch \(year) Wrapped") { workspace.openWrappedStory(year: year) }
					.controlSize(.large)
					.buttonStyle(.borderedProminent)
					.tint(theme.ink)
					.foregroundStyle(theme.background)
					.accessibilityIdentifier("wrapped.watch.\(year)")
				pdfMenu(year)
					.foregroundStyle(theme.ink)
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
				.accessibilityIdentifier("wrapped.watch.\(year)")
			pdfMenu(year)
		}
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s3)
		.accessibilityElement(children: .contain)
		.accessibilityIdentifier("wrapped.year.\(year)")
	}

	private func pdfMenu(_ year: Int32) -> some View {
		Menu("Save as PDF") {
			Button("Without Amounts…") { save(year, redacted: true) }
			Button("With Amounts…") { save(year, redacted: false) }
		}
		.menuStyle(.button)
		.fixedSize()
		.accessibilityIdentifier("wrapped.pdf.\(year)")
	}

	private func save(_ year: Int32, redacted: Bool) {
		Task { await WrappedExport.savePDF(year: year, redacted: redacted, workspace: workspace) }
	}
}
