import Testing
@testable import VeritasDesign

/// The window's notices and its page's share one count of two (design/components.md, Notices).
@MainActor
struct NoticeCountTests {
	private func item(_ id: String, _ kind: Notice.Kind) -> NoticeItem {
		NoticeItem(id: id, kind: kind, message: id) {}
	}

	/// What each stack shows, as the window and its page each work it out.
	private func shown(window: [NoticeItem], page: [NoticeItem]) -> (window: [String], page: [String]) {
		(NoticeStack.shown(window, below: page.map(\.kind)).map(\.id), NoticeStack.shown(page, above: window.map(\.kind)).map(\.id))
	}

	@Test func aPageWithTwoNoticesUnderAWindowWithTwoStillShowsTwo() {
		let both = shown(window: [item("w1", .warning), item("w2", .warning)], page: [item("p1", .warning), item("p2", .warning)])
		#expect(both.window == ["w1", "w2"] && both.page.isEmpty, "at the same tone the window's come first")
	}

	@Test func thePagesDangerComesBeforeTheWindowsNews() {
		let both = shown(window: [item("news", .info), item("done", .success)], page: [item("bad", .error)])
		#expect(both.window == ["news"] && both.page == ["bad"])
	}

	@Test func aPagesGoodNewsWaitsUntilTheWindowHasRoom() {
		let empty = item("wallet.usedUp", .success)
		#expect(shown(window: [item("backup", .warning), item("bill", .info)], page: [empty]).page.isEmpty)
		#expect(shown(window: [item("backup", .warning)], page: [empty]).page == ["wallet.usedUp"])
	}

	@Test func aStackAloneShowsItsOwnTwoWorstFirst() {
		let alone = shown(window: [item("a", .success), item("b", .warning), item("c", .error)], page: [])
		#expect(alone.window == ["c", "b"] && alone.page.isEmpty)
	}

	@Test(arguments: 0..<64) func neverMoreThanTwoAndNeverFewerThanThereIsRoomFor(pattern: Int) {
		let kinds: [Notice.Kind] = [.error, .warning, .action, .info]
		let window = (0..<(pattern & 3)).map { item("w\($0)", kinds[(pattern >> 2 + $0) & 3]) }
		let page = (0..<(pattern >> 4)).map { item("p\($0)", kinds[(pattern + $0) & 3]) }
		let both = shown(window: window, page: page)
		#expect(both.window.count + both.page.count == min(2, window.count + page.count))
	}
}
