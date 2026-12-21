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
		guard let report = await workspace.report({ try await $0.wrapped(year: year, today: today) }) else { return }
		self.report = report
		index = min(index, max(moments.count - 1, 0))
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

	/// "Wrapped 2026", "Wrapped 2026 so far".
	public var title: String {
		(story?.isYearToDate ?? !season.isArchived(year)) ? "Wrapped \(year) so far" : "Wrapped \(year)"
	}

	public func shareCard() -> WrappedShareCard? {
		moment.map { WrappedShareCard(model: self, kind: $0.kind) }
	}

	/// The story as the PDF writes it: amounts and names each as chosen.
	public func pdfStory(_ choice: WrappedPDFChoice) -> WrappedStory? {
		story(redacted: !choice.showsAmounts, hidesNames: !choice.showsNames)
	}

	/// "Wrapped 2026.pdf", "Wrapped 2026 with amounts.pdf", "Wrapped 2026 without names.pdf",
	/// "Wrapped 2026 with amounts, without names.pdf".
	public func pdfFileName(_ choice: WrappedPDFChoice) -> String {
		let parts = [choice.showsAmounts ? "with amounts" : nil, choice.showsNames ? nil : "without names"].compactMap(\.self)
		return (["Wrapped \(year)"] + [parts.joined(separator: ", ")].filter { !$0.isEmpty }).joined(separator: " ") + ".pdf"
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

/// The card for one moment. Dollar amounts and names stay off it until each
/// is turned on, whatever the story on screen shows.
@MainActor
@Observable
public final class WrappedShareCard: Identifiable {
	public let kind: WrappedMoment.Kind
	public var showsAmounts = false
	public var showsNames = false

	@ObservationIgnored private let model: WrappedModel

	init(model: WrappedModel, kind: WrappedMoment.Kind) {
		self.model = model
		self.kind = kind
	}

	public var story: WrappedStory? {
		model.story(redacted: !showsAmounts, hidesNames: !showsNames)
	}

	public var moment: WrappedMoment? { story?.moment(kind) }

	public var credit: String { story?.credit ?? "" }

	/// A moment with no names to show has nothing for the Names switch to do.
	public var hasNames: Bool {
		switch kind {
		case .opening, .payee, .goals: true
		default: false
		}
	}

	public var hasAmounts: Bool {
		guard let shown = model.story(redacted: false, hidesNames: !showsNames)?.moment(kind),
			let hidden = model.story(redacted: true, hidesNames: !showsNames)?.moment(kind)
		else { return false }
		return shown.text != hidden.text
	}

	/// "Wrapped 2026 in and out.png", "Wrapped 2026 in and out with amounts.png".
	public var fileName: String {
		let name = moment?.title.lowercased() ?? "card"
		return "Wrapped \(model.year) \(name)\(showsAmounts ? " with amounts" : "").png"
	}
}
