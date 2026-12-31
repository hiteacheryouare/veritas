import Foundation
import VeritasCore

/// Clean budget changes of one reply that share a card, with the ones that are checked (docs/finance/proposals.md PROP-11).
public struct SuggestionGroup: Identifiable, Equatable, Sendable {
	/// A reply has one group a month.
	public struct ID: Hashable, Sendable {
		public let proposalId: String
		public let month: Month
	}

	public let id: ID
	public let suggestions: [Suggestion]
	public let checked: [Suggestion.ID]
	/// The core's answer for the checked changes, or for the ones before them while that is still being read.
	public let shown: ProposalGroup
	public let isCurrent: Bool

	/// What its controls are named after.
	public var name: String { suggestions[0].card.changeId }
	public func isChecked(_ suggestion: Suggestion) -> Bool { checked.contains(suggestion.id) }
}

/// A card on the page: one suggestion, or a group.
public enum SuggestionItem: Identifiable, Equatable, Sendable {
	case single(Suggestion)
	case group(SuggestionGroup)

	public enum ID: Hashable, Sendable {
		case single(Suggestion.ID)
		case group(SuggestionGroup.ID)
	}

	public var id: ID {
		switch self {
		case .single(let suggestion): .single(suggestion.id)
		case .group(let group): .group(group.id)
		}
	}

	public var suggestions: [Suggestion] {
		switch self {
		case .single(let suggestion): [suggestion]
		case .group(let group): group.suggestions
		}
	}
}

extension ProposalsModel {
	/// The cards of a reply, in the order their first changes came.
	public func items(in batch: SuggestionBatch) -> [SuggestionItem] {
		let groups = groups(in: batch)
		return batch.suggestions.compactMap { suggestion in
			guard let group = groups.first(where: { $0.suggestions.contains(suggestion) }) else { return .single(suggestion) }
			return group.suggestions.first == suggestion ? .group(group) : nil
		}
	}

	public var items: [SuggestionItem] { waiting.flatMap(items(in:)) }

	public func group(_ id: SuggestionGroup.ID) -> SuggestionGroup? {
		waiting.first { $0.id == id.proposalId }.flatMap { groups(in: $0).first { $0.id == id } }
	}

	private func groups(in batch: SuggestionBatch) -> [SuggestionGroup] {
		(details[batch.id]?.groups ?? []).compactMap { all in
			let suggestions = batch.suggestions.filter { all.changeIds.contains($0.card.changeId) }
			guard suggestions.count > 1 else { return nil }
			let id = SuggestionGroup.ID(proposalId: batch.id, month: all.month)
			let checked = suggestions.map(\.id).filter { !unchecked.contains($0) }
			if checked.count == all.changeIds.count {
				return SuggestionGroup(id: id, suggestions: suggestions, checked: checked, shown: all, isCurrent: true)
			}
			let part = partial[id]
			return SuggestionGroup(id: id, suggestions: suggestions, checked: checked, shown: part?.group ?? all, isCurrent: part?.isFor(checked, of: all) ?? false)
		}
	}
}
