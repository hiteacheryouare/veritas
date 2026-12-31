import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// Every account that waits on an answer about interest, one row each. An account's own page has the rest.
struct AccountsNeedsYou: View {
	let answers: InterestAnswers
	let accounts: [AccountDetail]
	/// The accounts that add interest by themselves.
	var adding: Set<String> = []
	let findRate: (AccountDetail) -> Void
	@FocusState private var focused: String?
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
		if workspace.interestFailed {
			GroupedRows {
				NeedsRow(title: LoadWords.partTitle, line: LoadWords.partMessage, identifier: "accounts.interest.failed", tile: .failed) {
					Button(LoadWords.tryAgain) { Task { await workspace.refresh() } }
						.accessibilityIdentifier("accounts.interest.tryAgain")
				}
			}
			.motionTransition(.reveal)
		} else if !asking.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionHeader(BillWords.needsYou) {
					if let all = workspace.interest?.canAdd, all.entries > 1 {
						Button(InterestWords.addAllInterest) { addAll(all) }
							.buttonStyle(.ghost)
							.controlSize(.small)
							.focused($focused, equals: "all")
							.disabled(!answers.canAnswer)
							.accessibilityIdentifier("accounts.addAllInterest")
					}
				}
				.padding(.leading, Spacing.s1)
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
			.containerIdentifier("accounts.needsYou")
		}
	}

	@ViewBuilder private func row(_ asking: Asking) -> some View {
		let account = asking.account, waiting = asking.waiting
		if let entry = waiting.waiting.first {
			InterestEntryRow(
				entry: entry, answers: answers,
				place: .accounts(tile: tile(account), name: account.name, count: waiting.waiting.count) { show(account) }, focus: $focused, addsItself: adding.contains(account.id),
				answered: { hadKeys in
					if hadKeys { moveOn(from: account.id) }
				}
			)
			.id(entry.id)
		} else if let question = waiting.question {
			NeedsRow(title: account.name, line: words.question(question), identifier: "accounts.interest.\(account.id)", tile: tile(account)) {
				Button(InterestWords.answer) { show(account) }
					.focused($focused, equals: account.id)
					.accessibilityIdentifier("accounts.interest.\(account.id).answer")
			}
		} else if let last = waiting.balanceDue {
			NeedsRow(
				title: account.name, line: "\(InterestWords.whatsTheBalance) \(words.was(last))", identifier: "accounts.interest.\(account.id)", tile: tile(account)
			) {
				Button(InterestWords.enterBalance) { findRate(account) }
					.focused($focused, equals: account.id)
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
		let hadKeys = focused != nil
		Task {
			guard let added = await answers.addAll(in: nil, count: all) else { return }
			toasts?.offerUndo(added, in: workspace)
			if hadKeys { moveOn(from: nil) }
		}
	}

	/// The keys stay on the account while it has more to answer, then go to the one after it.
	private func moveOn(from accountID: String?) {
		let asking = asking
		let place = accounts.firstIndex { $0.id == accountID } ?? 0
		let after = Set(accounts[min(place, accounts.count)...].map(\.id))
		let next = asking.first { after.contains($0.id) } ?? asking.last
		focused = next.map { $0.waiting.waiting.first?.id ?? $0.id }
	}
}
