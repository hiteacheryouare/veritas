import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// A dashboard card opened full size, as clicking a card in Actual opens its
/// report page. Veritas's own cards open on every line behind them, a custom
/// report opens on the report itself, and Actual's other cards draw large.
struct CardDetail: View {
	let card: DashboardCard
	@Bindable var workspace: WorkspaceModel
	let model: DashboardModel
	let desk: CardDesk
	var morphSpace: Namespace.ID? = nil
	let edit: (DashboardCard) -> Void
	var open: (DashboardCard) -> Void = { _ in }
	let close: () -> Void

	private var reportID: String? {
		guard case .customReport = card.content, let id = card.config.reportId, !id.isEmpty else { return nil }
		return id
	}

	private var moneyWent: DashboardCard? { model.sheet?.cards.first { $0.kind == .moneyWent } }
	private var isOwn: Bool { card.kind?.isOwn == true }

	var body: some View {
		Group {
			if let reportID {
				CustomReportFocus(workspace: workspace, reportID: reportID)
					.id(reportID)
			} else if isOwn {
				OwnCardDetail(card: card, workspace: workspace, desk: desk, openMoneyWent: moneyWent.map { found in { open(found) } })
					.id([AnyHashable(card.id), AnyHashable(card.config)])
			} else {
				imported
			}
		}
		.background(.surfaceWindow)
		.toolbar {
			ToolbarItem(placement: .navigation) {
				Button(action: close) {
					Label(Screen.reports.title, systemImage: "chevron.left")
				}
				.labelStyle(.titleAndIcon)
				.help("Back to Reports")
				.accessibilityIdentifier("cardDetail.back")
			}
			ToolbarItem(placement: .primaryAction) {
				MoreMenu(identifier: "cardDetail.more") {
					if reportID == nil, model.canEdit, card.kind != nil, !card.upgraded {
						Button(ReportCardWords.edit) { edit(card) }
							.accessibilityIdentifier("cardDetail.edit")
					}
					PinMenuButton(model: workspace, pin: .report(.pinned(card: card)))
				}
			}
		}
		.containerIdentifier("screen.cardDetail")
	}

	/// Monthly spending's figure is the difference itself, so its sentence is only read, never drawn beside it (ST-10.12).
	static func leadFigure(_ lead: WidgetLead, kind: WidgetKind?) -> SummaryFigure {
		SummaryFigure(id: "cardDetail.lead", label: lead.label, value: .figure(lead.text), showsLabel: kind != .spending || lead.text == CardWords.noFigure, color: lead.color)
	}

	private var imported: some View {
		PageScaffold(explainer: CardWords.caption(card)) {
			if let lead = WidgetLead(card, format: model.format) {
				PageSummary(card.title ?? card.rawKind, .lead(
					Self.leadFigure(lead, kind: card.kind),
					supporting: lead.second.map { [SummaryFigure(id: "cardDetail.second", label: $0.label, value: .figure($0.text))] } ?? [],
					context: [lead.note == lead.label ? nil : lead.note, card.kind == .spending ? nil : card.subtitle].compactMap(\.self).joined(separator: " · ").nilIfEmpty
				))
			}
		} sections: {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if case .monteCarlo = card.content {
					if let settings = card.config.monteCarlo, !settings.lumpSums.isEmpty {
						LumpSumsList(settings: settings, format: model.format)
						Divider()
					}
					MonteCarloReportSection(workspace: workspace, widgetID: card.id)
						.id(card.id)
				} else {
					WidgetBody(card: card, format: model.format, expanded: true)
						.frame(height: 440)
				}
				if case .netWorth = card.content {
					Text(CardWords.transferDateNote)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				if case .spending = card.content {
					Text(CardWords.spendingComparisonNote)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("cardDetail.spendingComparison")
				}
				if case .balanceForecast(_, .schedules, _, _, _, _, _, _, _, _, true, _, _) = card.content {
					Text(CardWords.fromTodayNote)
						.font(.text(.caption))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
				}
				if case .balanceForecast(_, _, _, _, _, _, _, _, _, _, _, _, let contributors?) = card.content {
					ForecastContributorsPanel(contributors: contributors, format: model.format) { id in
						Task { await workspace.openBill(id) }
					}
				}
			}
			.padding(Spacing.s4)
			.cardSurface()
			.morph(card.id, in: morphSpace)
		}
	}
}

private extension String {
	var nilIfEmpty: String? { isEmpty ? nil : self }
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

/// The custom report behind a card, on the report page's own model.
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
				ToolbarItem(placement: .primaryAction) {
					CustomReportEditButton(model: model)
				}
			}
			.takeover(item: $drilldown, size: .large) { DrilldownSheet(model: $0) }
			.reportEditor(model)
			.task(id: workspace.changeCount) { await model.load() }
	}
}
