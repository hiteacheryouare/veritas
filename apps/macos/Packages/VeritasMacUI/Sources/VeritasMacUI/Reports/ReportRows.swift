import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The reports the person has made or brought from Actual.
struct YourReports: View {
	let workspace: WorkspaceModel
	let reports: [CustomReportItem]
	let canCreate: Bool
	let create: () -> Void
	let edit: (CustomReportItem) -> Void
	/// MIG-3.4: a report one of our cards stands in for is left out until it's asked for.
	@State private var showsHidden = false

	private var listed: [CustomReportItem] { reports.filter { showsHidden || !$0.hidden } }

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionHeader(ReportCardWords.yourReports) {
				HStack(spacing: Spacing.s2) {
					if canCreate {
						Button(ReportCardWords.newReport, action: create)
							.buttonStyle(.ghost)
							.accessibilityIdentifier("customReport.new")
					}
					if reports.contains(where: \.hidden) {
						MoreMenu(identifier: "reports.more") {
							Toggle(ReportCardWords.showHidden, isOn: $showsHidden)
								.accessibilityIdentifier("reports.showHidden")
						}
					}
				}
			}
			.padding(.leading, Spacing.s1)
			if listed.isEmpty {
				Text(ReportCardWords.noReports)
					.foregroundStyle(.textSecondary)
					.padding(.leading, Spacing.s1)
					.accessibilityIdentifier("reports.none")
			} else {
				GroupedRows {
					ForEach(Array(listed.enumerated()), id: \.element.id) { index, report in
						if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
						ReportRowView(symbol: "chart.bar", title: report.name, detail: report.problem, id: ReportRef.custom(id: report.id).rawValue) {
							workspace.go(to: ReportRef.custom(id: report.id).destination, arrival: .drill)
						} menu: {
							if canCreate, report.problem == nil {
								Button(ReportCardWords.edit) { edit(report) }
									.accessibilityIdentifier("report.edit")
							}
							PinMenuButton(model: workspace, pin: .report(.custom(id: report.id)))
						}
					}
				}
			}
		}
		.containerIdentifier("reports.yours")
	}
}

/// Every report we have, with the question each one answers.
struct AllReports: View {
	let workspace: WorkspaceModel
	@State private var query = ""

	private struct Entry: Identifiable {
		let report: ReportRef
		let symbol: String
		let title: String
		let question: String
		var id: String { report.rawValue }
	}

	private var entries: [Entry] {
		let all = [
			Entry(report: .netProfit, symbol: "plusminus", title: Screen.netProfit.title, question: ReportCardWords.aboutNetProfit),
			Entry(report: .sankey, symbol: "arrow.triangle.branch", title: Screen.sankey.title, question: ReportCardWords.aboutSankey)
		] + StandardReport.allCases.map {
			Entry(report: .standard($0), symbol: Self.symbol($0), title: $0.title, question: ReportCardWords.about($0))
		}
		let words = query.trimmingCharacters(in: .whitespaces)
		return words.isEmpty ? all : all.filter { $0.title.localizedStandardContains(words) || $0.question.localizedStandardContains(words) }
	}

	private static func symbol(_ report: StandardReport) -> String {
		switch report {
		case .netWorth: "chart.line.uptrend.xyaxis"
		case .cashFlow: "arrow.left.arrow.right"
		case .spendingByCategory: "chart.bar.xaxis"
		case .incomeVsExpense: "scalemass"
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			SectionHeader(ReportCardWords.allReports) {
				SearchField(ReportCardWords.searchReports, text: $query, identifier: "reports.search")
					.frame(width: 220)
			}
			.padding(.leading, Spacing.s1)
			if entries.isEmpty {
				Text(ReportCardWords.noMatches(query))
					.foregroundStyle(.textSecondary)
					.padding(.leading, Spacing.s1)
					.accessibilityIdentifier("reports.noMatches")
			} else {
				GroupedRows {
					ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
						if index > 0 { Divider().overlay(Color.separator).padding(.leading, Spacing.s4) }
						ReportRowView(symbol: entry.symbol, title: entry.title, detail: entry.question, id: entry.id) {
							workspace.go(to: entry.report.destination, arrival: .drill)
						} menu: {
							PinMenuButton(model: workspace, pin: .report(entry.report))
						}
					}
				}
			}
		}
		.containerIdentifier("reports.all")
	}
}

private struct ReportRowView<MenuItems: View>: View {
	let symbol: String
	let title: String
	let detail: String?
	let id: String
	let open: () -> Void
	@ViewBuilder let menu: MenuItems
	@State private var isHovering = false

	var body: some View {
		HStack(spacing: Spacing.s1) {
			Button(action: open) {
				HStack(spacing: Spacing.s3) {
					Image(systemName: symbol)
						.foregroundStyle(.textSecondary)
						.frame(width: 20)
						.accessibilityHidden(true)
					VStack(alignment: .leading, spacing: 0) {
						Text(title)
							.font(.text(.body, weight: .medium))
							.lineLimit(1)
							.truncationMode(.tail)
						if let detail {
							Text(detail)
								.font(.text(.caption))
								.foregroundStyle(.textSecondary)
								.lineLimit(1)
								.truncationMode(.tail)
						}
					}
					Spacer(minLength: Spacing.s2)
				}
				.frame(maxHeight: .infinity)
				.contentShape(.rect)
			}
			.buttonStyle(.plain)
			.help(title)
			.accessibilityIdentifier("reportRow.\(id)")
			MoreMenu(ReportCardWords.moreAbout(title), identifier: "reportRow.\(id).more") { menu }
			Image(systemName: "chevron.right")
				.imageScale(.small)
				.foregroundStyle(.textTertiary)
				.accessibilityHidden(true)
		}
		.padding(.horizontal, Spacing.s4)
		.frame(height: 48)
		.background(isHovering ? Color.surfaceHover : .clear)
		.onHover { isHovering = $0 }
		.contextMenu { menu }
	}
}
