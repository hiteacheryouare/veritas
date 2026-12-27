import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// The invariant audit's findings (R-REL-2). Nothing here is fixed for you.
struct IntegrityReportSheet: View {
	let report: IntegrityReport?
	var dismissOldScale: (() async -> Void)?
	@Environment(\.dismissTakeover) private var dismiss

	var body: some View {
		TakeoverDialog("Budget check") {
			content
		} footer: {
			Button("Close") { dismiss() }
				.buttonStyle(.secondary)
				.keyboardShortcut(.defaultAction)
		}
		.containerIdentifier("sheet.integrityReport")
	}

	@ViewBuilder private var content: some View {
		switch report {
		case .budget(nil), nil:
			ScreenState(kind: .loading)
				.frame(minHeight: 120)
		case .budget(let findings?):
			if findings.isEmpty {
				Moment("No problems found", emoji: "✅")
					.foregroundStyle(.textSecondary)
			} else {
				FindingRows(findings: findings, dismissOldScale: dismissOldScale)
			}
		case .refusedImport:
			Text("We didn't import this file because it's damaged. Export the budget from Actual again and import the new copy.")
				.fixedSize(horizontal: false, vertical: true)
		case .export(let findings):
			Text("We saved the export, and the budget check found these problems.")
				.foregroundStyle(.textSecondary)
			FindingRows(findings: findings)
		}
	}
}

private struct FindingRows: View {
	let findings: [AuditFinding]
	var dismissOldScale: (() async -> Void)?

	var body: some View {
		ScrollView {
			GroupedRows {
				ForEach(Array(findings.enumerated()), id: \.offset) { index, finding in
					HStack {
						VStack(alignment: .leading, spacing: Spacing.s0) {
							Text(finding.check.title)
							if let place = finding.detail ?? Self.place(finding.table) {
								Text(place)
									.font(.text(.caption))
									.foregroundStyle(.textSecondary)
							}
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.accessibilityElement(children: .combine)
						if finding.check == .oldScaleAmounts, let dismissOldScale {
							Button("Dismiss") { Task { await dismissOldScale() } }
							.buttonStyle(.secondary)
							.controlSize(.small)
								.accessibilityIdentifier("oldScaleAmounts.dismiss")
						}
					}
					.padding(.horizontal, Spacing.s4)
					.padding(.vertical, Spacing.s2)
					if index < findings.count - 1 {
						Divider().padding(.leading, Spacing.s4)
					}
				}
			}
		}
		.frame(maxHeight: 360)
		.fixedSize(horizontal: false, vertical: true)
	}

	/// Where a finding without SQLite's own words sits, named the way the app
	/// names it. A table with no plain name shows no line.
	static func place(_ table: String) -> String? {
		switch table {
		case "transactions", "veritas_transaction_meta", "veritas_loan_payment_part": "In transactions"
		case "accounts", "veritas_account_meta", "veritas_account_identity", "asset_valuations", "veritas_import_source": "In accounts"
		case "categories", "category_mapping", "veritas_category_meta", "veritas_category_emoji": "In envelopes"
		case "category_groups": "In envelope groups"
		case "payees", "payee_mapping": "In payees"
		case "schedules", "veritas_schedule_meta": "In bills, paychecks and scheduled transactions"
		case "rules": "In rules"
		case "zero_budgets", "reflect_budgets": "In the budget"
		case "veritas_goal": "In goals"
		case "dashboard", "widget", "veritas_widget_override": "In dashboards"
		case "veritas_ai_proposal_decision": "In Suggestions"
		case "cards": "In the Wallet"
		case "veritas_tax_tag": "In tax buckets"
		case "sqlite": "In the budget file"
		default: nil
		}
	}
}
