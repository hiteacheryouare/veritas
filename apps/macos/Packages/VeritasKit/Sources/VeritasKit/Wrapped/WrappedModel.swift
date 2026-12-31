import Foundation
import Observation
import VeritasCore

/// One year's Wrapped story (R-WRAP-1, R-WRAP-2): the moment on screen, the
/// way through them, and the share card for the moment being looked at. The
/// core computes every figure and share; a year is always the live computation.
@MainActor
@Observable
public final class WrappedModel {
	public let year: Int32
	public private(set) var report: WrappedReport?
	public private(set) var failure: LoadFailure?
	public private(set) var index = 0
	/// After the last moment every moment comes back as a tile on one screen.
	public private(set) var isOnWall = false
	/// Set when the story is advanced past the wall.
	public private(set) var isFinished = false
	/// Hide amounts in the story itself, for a screen someone else can see.
	public var hidesAmounts = false

	@ObservationIgnored let workspace: WorkspaceModel
	@ObservationIgnored private var written: (report: WrappedReport, format: MoneyFormat, stories: [Variant: WrappedStory])?
	@ObservationIgnored public let today: String
	@ObservationIgnored public let season: WrappedSeason

	struct Variant: Hashable {
		let redacted: Bool
		let hidesNames: Bool
	}

	public init(workspace: WorkspaceModel, year: Int32, today: String? = nil) {
		self.workspace = workspace
		self.year = year
		let today = today ?? WorkspaceModel.today()
		self.today = today
		season = WrappedSeason(today: today)
	}

	public var format: MoneyFormat { workspace.format }

	public func load() async {
		let year = year, today = today
		switch await workspace.attempt({ try await $0.wrapped(year: year, today: today) }) {
		case .success(let report):
			self.report = report
			failure = nil
			index = min(index, max(moments.count - 1, 0))
		case .failure(let error): failure = LoadFailure(error, loading: .wrapped, after: failure)
		case nil: break
		}
	}

	/// The story as written for a mode, read from what was written for this
	/// report and format so a turn or a mode switch doesn't rebuild it.
	public func story(redacted: Bool, hidesNames: Bool = false) -> WrappedStory? {
		guard let report else { return nil }
		let format = format
		let variant = Variant(redacted: redacted, hidesNames: hidesNames)
		if var current = written, current.report == report, current.format == format {
			if let story = current.stories[variant] { return story }
			let story = WrappedStory(report: report, format: format, redacted: redacted, hidesNames: hidesNames)
			current.stories[variant] = story
			written = current
			return story
		}
		let story = WrappedStory(report: report, format: format, redacted: redacted, hidesNames: hidesNames)
		written = (report, format, [variant: story])
		return story
	}

	public var story: WrappedStory? { story(redacted: hidesAmounts) }

	public var moments: [WrappedMoment] { story?.moments ?? [] }

	public var moment: WrappedMoment? {
		let moments = moments
		return moments.indices.contains(index) ? moments[index] : nil
	}

	public var canGoBack: Bool { isOnWall || index > 0 }
	public var canGoForward: Bool { index < moments.count - 1 }

	public func previous() {
		if isOnWall {
			isOnWall = false
		} else if index > 0 {
			index -= 1
		}
	}

	/// The next moment, the wall after the last one, and the end of the story after the wall.
	public func advance() {
		if isOnWall {
			isFinished = true
		} else if canGoForward {
			index += 1
		} else if !moments.isEmpty {
			isOnWall = true
		}
	}

	public func show(_ index: Int) {
		guard moments.indices.contains(index) else { return }
		self.index = index
		isOnWall = false
	}

	public func showWall() {
		if !moments.isEmpty { isOnWall = true }
	}

	/// What VoiceOver says when a moment comes up: its place, then its headline.
	public var announcement: String? {
		if isOnWall { return WrappedWords.wallTitle(year) }
		return moment.map { moment in
			let headline = [moment.figure, moment.line].compactMap(\.self).joined(separator: " ")
			return "Moment \(index + 1) of \(moments.count). \(headline)"
		}
	}

	/// "2026 Wrapped", "2026 Wrapped so far".
	public var title: String {
		(story?.isYearToDate ?? !season.isArchived(year)) ? "\(year) Wrapped so far" : "\(year) Wrapped"
	}

	public func shareCard() -> WrappedShareCard? {
		if isOnWall { return story == nil ? nil : WrappedShareCard(model: self, subject: .wall) }
		return moment.map { WrappedShareCard(model: self, subject: .moment($0.kind)) }
	}

	/// The story as the PDF writes it: amounts and names each as chosen.
	public func pdfStory(_ choice: WrappedPDFChoice) -> WrappedStory? {
		story(redacted: !choice.showsAmounts, hidesNames: !choice.showsNames)
	}

	/// "2026 Wrapped.pdf", "2026 Wrapped with amounts.pdf", "2026 Wrapped without names.pdf",
	/// "2026 Wrapped with amounts, without names.pdf".
	public func pdfFileName(_ choice: WrappedPDFChoice) -> String {
		let parts = [choice.showsAmounts ? "with amounts" : nil, choice.showsNames ? nil : "without names"].compactMap(\.self)
		return (["\(year) Wrapped"] + [parts.joined(separator: ", ")].filter { !$0.isEmpty }).joined(separator: " ") + ".pdf"
	}
}

/// What the PDF shows. It is the user's own file, so names start on and
/// amounts off; each applies to every page.
@MainActor
@Observable
public final class WrappedPDFChoice {
	public var showsAmounts = false
	public var showsNames = true

	public init() {}
}

/// The card for one moment, or one picture of the whole wall. Dollar amounts
/// and names stay off it until each is turned on, whatever the story on screen shows.
@MainActor
@Observable
public final class WrappedShareCard: Identifiable {
	public enum Subject: Equatable, Sendable {
		case moment(WrappedMoment.Kind)
		case wall
	}

	public let subject: Subject
	public var showsAmounts = false
	public var showsNames = false

	@ObservationIgnored private let model: WrappedModel

	init(model: WrappedModel, subject: Subject) {
		self.model = model
		self.subject = subject
	}

	public var kind: WrappedMoment.Kind? {
		if case let .moment(kind) = subject { kind } else { nil }
	}

	public var isWall: Bool { subject == .wall }

	public var year: Int32 { model.year }

	public var story: WrappedStory? {
		model.story(redacted: !showsAmounts, hidesNames: !showsNames)
	}

	public var moment: WrappedMoment? { kind.flatMap { story?.moment($0) } }

	/// The wall's tiles: every moment after the opening.
	public var wallMoments: [WrappedMoment] { Self.wall(story) }

	public var credit: String { story?.credit ?? "" }

	public var title: String { isWall ? "Share the year" : "Share this card" }

	/// A moment with no names to show has nothing for the Names switch to do.
	public var hasNames: Bool {
		let kinds: [WrappedMoment.Kind] = isWall ? wallMoments.map(\.kind) : kind.map { [$0] } ?? []
		return kinds.contains { [.opening, .payee, .goals].contains($0) }
	}

	public var hasAmounts: Bool {
		guard let shown = model.story(redacted: false, hidesNames: !showsNames),
			let hidden = model.story(redacted: true, hidesNames: !showsNames)
		else { return false }
		return text(in: shown) != text(in: hidden)
	}

	/// "2026 Wrapped in and out.png", "2026 Wrapped the whole year with amounts.png".
	public var fileName: String {
		let name = isWall ? "the whole year" : moment?.title.lowercased() ?? "card"
		return "\(model.year) Wrapped \(name)\(showsAmounts ? " with amounts" : "").png"
	}

	private func text(in story: WrappedStory) -> [String] {
		isWall ? Self.wall(story).flatMap(\.text) : kind.flatMap { story.moment($0) }?.text ?? []
	}

	private static func wall(_ story: WrappedStory?) -> [WrappedMoment] {
		story?.moments.filter { $0.kind != .opening } ?? []
	}
}
