import SwiftUI
import VeritasCore
import VeritasDesign
import VeritasKit

/// What a change does to interest already on a loan, read before it is saved (design/layouts.md §23).
struct InterestChangesSheet: View {
	let review: InterestReview
	/// It was saved, and this is about to close.
	let saved: () -> Void
	@State private var press = SavePress()
	/// Only the press that opened it. Going back has nothing to read first.
	@State private var opened = OpeningPress()
	@AccessibilityFocusState private var isMainFocused: Bool
	@Environment(\.dismissTakeover) private var dismiss

	private var words: InterestWords { review.words }

	var body: some View {
		TakeoverDialog(InterestWords.changesTitle(review.accountName), scrollsWithKeys: true) {
			VStack(alignment: .leading, spacing: Spacing.s4) {
				if let problem = review.problem {
					ProblemNote(text: problem)
						.accessibilityIdentifier("changes.problem")
						.revealsInDialog("changes.problem")
				}
				if let changes = review.changes {
					summary(changes)
					sections(changes)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.onAppear {
				press.shown()
				opened.shown()
				Task { isMainFocused = true }
			}
		} footer: {
			Button(InterestWords.backButton(review.way), role: .cancel) {
				guard !opened.isStillArriving() else { return }
				dismiss()
			}
			.buttonStyle(.secondary)
			.accessibilityIdentifier("changes.back")
			Button(words.mainButton(review.way)) {
				guard let read = press.lines() else { return }
				Task { await save(having: read) }
			}
			.buttonStyle(.primary)
			.keyboardShortcut(.defaultAction)
			.disabled(review.isSaving)
			.accessibilityHint(review.changes.map { words.spokenNet($0.net) } ?? "")
			.accessibilityFocused($isMainFocused)
			.accessibilityIdentifier("changes.save")
		}
		.readsBeforeSaving(review.linesToRead, $press)
		.containerIdentifier("sheet.interestChanges")
	}

	private func save(having read: LinesToRead) async {
		if await review.save(having: read) {
			saved()
			dismiss()
		} else {
			// The list may be a new one, which a held key mustn't agree to.
			press.shownAgain()
			if let problem = review.problem { AccessibilityNotification.Announcement(problem).post() }
		}
	}

	private func summary(_ changes: InterestChanges) -> some View {
		VStack(alignment: .leading, spacing: Spacing.s2) {
			VStack(alignment: .leading, spacing: Spacing.s1) {
				HStack(alignment: .firstTextBaseline, spacing: Spacing.s4) {
					Text(InterestWords.net(changes.net))
						.font(.text(.heading, weight: .semibold))
					Spacer(minLength: 0)
					if changes.net != 0 {
						Text(words.amount(abs(changes.net)))
							.font(.figures(.title, weight: .semibold))
							.fixedSize()
					}
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(words.spokenNet(changes.net))
				.accessibilityIdentifier("changes.net")
				if let counts = InterestWords.counts(changes) {
					Text(counts)
						.font(.text(.body))
						.foregroundStyle(.textSecondary)
						.fixedSize(horizontal: false, vertical: true)
						.accessibilityIdentifier("changes.counts")
				}
			}
			if let warning = words.unsplit(changes.payments, withYear: true) {
				WarningLine(warning)
					.accessibilityIdentifier("changes.payments")
			}
		}
	}

	@ViewBuilder private func sections(_ changes: InterestChanges) -> some View {
		section(InterestWords.changedEntries, changes.changed, id: "changed") { change in
			row(
				BeforeAfter(words.full(change.was.date), words.full(change.now.date), isDate: true),
				BeforeAfter(words.amount(change.was.amount), words.amount(change.now.amount)), reason: kind(change.was), spoken: words.spoken(change)
			)
		}
		section(InterestWords.addedEntries, changes.added, id: "added") { entry(for: $0) }
		section(InterestWords.removedEntries, changes.removed, id: "removed") { entry(for: $0) }
		section(InterestWords.keptEntries, changes.kept, id: "kept") { kept in
			row(BeforeAfter(words.full(kept.entry.date), isDate: true), BeforeAfter(words.amount(kept.entry.amount)), reason: InterestWords.kept(kept), spoken: words.spoken(kept))
		}
	}

	@ViewBuilder private func section<Entry>(_ title: String, _ entries: [Entry], id: String, @ViewBuilder row: @escaping (Entry) -> some View) -> some View {
		if !entries.isEmpty {
			VStack(alignment: .leading, spacing: Spacing.s2) {
				SectionTitle(title)
				GroupedRows {
					Divided {
						ForEach(Array(entries.enumerated()), id: \.offset) { row($0.element) }
					}
				}
			}
			.containerIdentifier("changes.\(id)")
		}
	}

	private func entry(for entry: InterestFigure) -> some View {
		row(BeforeAfter(words.full(entry.date), isDate: true), BeforeAfter(words.amount(entry.amount)), reason: kind(entry), spoken: words.spoken(entry))
	}

	private func kind(_ entry: InterestFigure) -> String? { entry.isUnpaid ? InterestWords.unpaidInterest : nil }

	private func row(_ dates: BeforeAfter, _ amounts: BeforeAfter, reason: String? = nil, spoken: String) -> some View {
		let days = HStack(alignment: .firstTextBaseline, spacing: Spacing.s3) {
			dates
			if let reason {
				Text(reason)
					.foregroundStyle(.textSecondary)
					.fixedSize()
			}
		}
		return ViewThatFits(in: .horizontal) {
			HStack(alignment: .firstTextBaseline, spacing: 0) {
				days
				Spacer(minLength: Spacing.s4)
				amounts
			}
			VStack(alignment: .leading, spacing: Spacing.s0) {
				days
				amounts
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
		.font(.text(.body))
		.foregroundStyle(.textPrimary)
		.padding(.horizontal, Spacing.s4)
		.padding(.vertical, Spacing.s1)
		.frame(minHeight: Size.row)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(spoken)
	}
}
