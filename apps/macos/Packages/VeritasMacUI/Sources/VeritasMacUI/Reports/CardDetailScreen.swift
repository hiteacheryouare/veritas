import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A dashboard card opened full size, as clicking a card in Actual opens its
/// report page: the card's own figures drawn large, with the card's editor.
/// A custom report opens on the report itself, with the report editor.
struct CardDetail: View {
	let card: DashboardCard
	@Bindable var workspace: WorkspaceModel
	let model: DashboardModel
	var morphSpace: Namespace.ID? = nil
	let configure: (DashboardCard) -> Void
	let close: () -> Void

	private var reportID: String? {
		guard case .customReport = card.content, let id = card.config.reportId, !id.isEmpty else { return nil }
		return id
	}

	var body: some View {
		Group {
			if let reportID {
				CustomReportFocus(workspace: workspace, reportID: reportID)
					.id(reportID)
			} else {
				ScrollView {
					VStack(alignment: .leading, spacing: Spacing.s4) {
						WidgetHeader(card: card, format: model.format)
						if case .monteCarlo = card.content {
						} else {
							WidgetBody(card: card, format: model.format, expanded: true)
								.frame(height: 440)
						}
						if case .monteCarlo = card.content, let settings = card.config.monteCarlo, !settings.lumpSums.isEmpty {
							LumpSumsList(settings: settings, format: model.format)
						}
						if case .monteCarlo = card.content {
							Divider()
							MonteCarloReportSection(workspace: workspace, widgetID: card.id)
								.id(card.id)
						}
						if case .balanceForecast(_, .schedules, _, _, _, _, _, _, _, _, true, _, _) = card.content {
							Text(CardWords.fromTodayNote)
								.font(.text(.caption))
								.foregroundStyle(.textSecondary)
								.fixedSize(horizontal: false, vertical: true)
						}
						if case .balanceForecast(_, _, _, _, _, _, _, _, _, _, _, _, let contributors?) = card.content {
							ForecastContributorsPanel(contributors: contributors, format: model.format) { id in
								workspace.pendingBillID = id
								workspace.go(to: .screen(.bills))
							}
						}
					}
					.padding(Spacing.s5)
					.background(.surfaceGrouped, in: .rect(cornerRadius: Radius.section))
					.overlay { RoundedRectangle(cornerRadius: Radius.section).strokeBorder(Color.edgeGrouped) }
					.morph(card.id, in: morphSpace)
					.padding(.top, Spacing.s2)
					.padding(.horizontal, Spacing.s5)
					.padding(.bottom, Spacing.s6)
				}
			}
		}
		.background(.surfaceWindow)
		.toolbar {
			ToolbarItem(placement: .navigation) {
				Button(action: close) {
					Label(Screen.reports.title, systemImage: "chevron.left")
				}
				.labelStyle(.titleAndIcon)
				.keyboardShortcut("[", modifiers: .command)
				.help("Back to Reports")
				.accessibilityIdentifier("cardDetail.back")
			}
			ToolbarItem(placement: .primaryAction) {
				ReportPinButton(workspace: workspace, report: .pinned(card: card))
			}
			if reportID == nil, model.canEdit, card.kind != nil {
				ToolbarItem(placement: .primaryAction) {
					Button {
						configure(card)
					} label: {
						Label("Edit card", systemImage: "slider.horizontal.3")
					}
					.labelStyle(.titleAndIcon)
					.accessibilityIdentifier("cardDetail.edit")
				}
			}
		}
		.containerIdentifier("screen.cardDetail")
	}
}

/// The plan's one-off withdrawals under the Monte Carlo fan, in settings
/// order, which is the order each year takes them.
private struct LumpSumsList: View {
	let settings: MonteCarloSettings
	let format: MoneyFormat

	var body: some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			Text("One-off withdrawals")
				.font(.text(.heading, weight: .semibold))
			Grid(alignment: .leading, horizontalSpacing: Spacing.s4, verticalSpacing: Spacing.s2) {
				ForEach(Array(settings.lumpSums.enumerated()), id: \.element.id) { index, lumpSum in
					GridRow {
						Text(CardWords.lumpSumName(lumpSum, index: index))
						Text("Age \(CardWords.number(lumpSum.age))")
							.foregroundStyle(.textSecondary)
						Text(format.amount(lumpSum.amount))
							.font(.figures(.body, weight: .medium))
							.gridColumnAlignment(.trailing)
						Text(settings.source(of: lumpSum).flatMap { pot in settings.sourceChoices.first { $0.id == pot.id }?.label } ?? CardWords.followWithdrawalOrder)
							.foregroundStyle(.textSecondary)
						Text(CardWords.lumpSumTax(lumpSum, usesTaxBands: settings.usesTaxBands))
							.foregroundStyle(.textSecondary)
					}
					.font(.text(.body))
					if let warning = settings.warning(for: lumpSum) {
						Text(warning)
							.font(.text(.caption))
							.foregroundStyle(.moneyLow)
							.gridCellColumns(5)
					}
				}
			}
			Text(CardWords.lumpSumsCaption)
				.font(.text(.caption))
				.foregroundStyle(.textSecondary)
		}
		.accessibilityIdentifier("cardDetail.lumpSums")
	}
}

/// The custom report behind a card, on the report page's own model, so it
/// edits and previews through `previewCustomReport` and saves through
/// `saveCustomReport` like the Custom reports page.
private struct CustomReportFocus: View {
	@Bindable var workspace: WorkspaceModel
	@State private var model: CustomReportsModel
	@State private var drilldown: DrilldownModel?

	init(workspace: WorkspaceModel, reportID: String) {
		self.workspace = workspace
		_model = State(initialValue: CustomReportsModel(workspace: workspace, choice: .custom(id: reportID)))
	}

	var body: some View {
		CustomReportPane(model: model) { drilldown = $0 }
			.toolbar {
				ToolbarItem(placement: .primaryAction) { CustomReportEditButton(model: model) }
			}
			.sheet(item: $drilldown) { DrilldownSheet(model: $0) }
			.task(id: workspace.changeCount) { await model.load() }
	}
}
