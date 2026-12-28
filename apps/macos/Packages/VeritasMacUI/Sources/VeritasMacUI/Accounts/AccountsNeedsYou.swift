import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every account that waits on an answer about interest, one row each. An account's own page has the rest.
struct AccountsNeedsYou: View {
	let answers: InterestAnswers
	let accounts: [AccountDetail]
	let findRate: (AccountDetail) -> Void
	@FocusState private var focused: String?
	@State private var movesFocus = false
	@Environment(ToastCenter.self) private var toasts: ToastCenter?

	private var workspace: WorkspaceModel { answers.workspace }
	private var words: InterestWords { answers.words }

	private struct Asking: Identifiable {
		let account: AccountDetail
		let waiting: AccountInterestWaiting
		var id: String { account.id }
	}

	private var asking: [Asking] {
		let waiting = workspace.interest?.accounts ?? []
		return accounts.compactMap { account in
			waiting.first { $0.accountId == account.id && $0.needsAnswer }.map { Asking(account: account, waiting: $0) }
		}
	}

	var body: some View {
		let asking = asking
		if !asking.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionHeader(BillWords.needsYou) {
					if let all = workspace.interest?.canAdd, all.entries > 1 {
						Button(InterestWords.addAllInterest) { addAll(all) }
							.buttonStyle(.ghost)
							.controlSize(.small)
							.disabled(!answers.canAnswer)
							.accessibilityIdentifier("accounts.addAllInterest")
					}
				}
				GroupedRows {
					Divided {
						ForEach(asking) { row($0) }
					}
				}
				if let problem = answers.problems[""] {
					ProblemNote(text: problem)
						.accessibilityIdentifier("accounts.interest.problem")
				}
			}
			.motion(.settle, value: asking.map(\.id))
			.motionTransition(.reveal)
			.onChange(of: asking.compactMap { $0.waiting.waiting.first?.id }) { _, waiting in
				guard movesFocus else { return }
				movesFocus = false
				focused = waiting.first
			}
			.containerIdentifier("accounts.needsYou")
		}
	}

	@ViewBuilder private func row(_ asking: Asking) -> some View {
		let account = asking.account, waiting = asking.waiting
		if let entry = waiting.waiting.first {
			InterestEntryRow(
				entry: entry, answers: answers,
				place: .accounts(tile: tile(account), name: account.name, count: waiting.waiting.count) { show(account) }, focus: $focused
			) { movesFocus = focused != nil }
		} else if let question = waiting.question {
			NeedsRow(title: account.name, line: words.question(question), identifier: "accounts.interest.\(account.id)", tile: tile(account)) {
				Button(InterestWords.answer) { show(account) }
					.accessibilityIdentifier("accounts.interest.\(account.id).answer")
			}
		} else if let last = waiting.balanceDue {
			NeedsRow(
				title: account.name, line: "\(InterestWords.whatsTheBalance) \(words.was(last))", identifier: "accounts.interest.\(account.id)", tile: tile(account)
			) {
				Button(InterestWords.enterBalance) { findRate(account) }
					.disabled(!answers.canAnswer)
					.accessibilityIdentifier("accounts.interest.\(account.id).enterBalance")
			}
		}
	}

	private func tile(_ account: AccountDetail) -> AnyView {
		AnyView(AccountTile(shown: workspace.identities.shown(forAccount: account.id, name: account.name), size: 24, account: account.id, name: account.name))
	}

	private func show(_ account: AccountDetail) { workspace.go(to: .account(id: account.id), arrival: .drill) }

	private func addAll(_ all: InterestAdded) {
		guard !NSEvent.isRepeatClick() else { return }
		Task {
			if let added = await answers.addAll(in: nil, count: all) { toasts?.offerUndo(added, in: workspace) }
		}
	}
}
