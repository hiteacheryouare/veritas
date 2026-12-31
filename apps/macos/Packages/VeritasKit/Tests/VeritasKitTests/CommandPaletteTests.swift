import Testing
import VeritasKit

struct CommandPaletteTests {
	let index = PaletteIndex(
		accounts: [
			SidebarAccount(id: "chk", name: "Checking", balance: 214_018),
			SidebarAccount(id: "sav", name: "Savings", balance: 841_200),
			SidebarAccount(id: "car", name: "Car loan", balance: -980_000)
		],
		format: MoneyFormat()
	)

	@Test func anEmptyQueryListsCommandsThenScreensThenAccountsThenTheBudgetFile() throws {
		let titles = index.results(for: "  ").map(\.title)
		#expect(titles.prefix(4) == ["Add Transaction", "Move Money", "Add Card", "New Bill"])
		#expect(titles.contains("Net profit"))
		let carLoan = try #require(titles.firstIndex(of: "Car loan"))
		#expect(titles[carLoan + 1] == "New Budget")
		#expect(titles.last == "Close Budget")
	}

	@Test func aTitlePrefixRanksAboveAWordPrefixAboveAMatchInside() {
		#expect(index.results(for: "s").map(\.title).prefix(2) == ["Statements", "Settings"])
		#expect(index.results(for: "lo").map(\.title) == ["Car loan", "Money flow", "Close Budget"])
		#expect(index.results(for: "ank").map(\.title) == ["Import a Bank File"])
	}

	@Test func theMoneyFlowReportIsFoundByTheNameOfItsChart() {
		#expect(index.results(for: "sankey").map(\.title) == ["Money flow"])
		#expect(index.results(for: "reports").map(\.title).contains("Money flow"))
	}

	@Test func matchingIgnoresCaseAndAccents() {
		#expect(index.results(for: "NET").first?.title == "Net profit")
		#expect(index.results(for: "chéck").first?.title == "Checking")
	}

	@Test func theCombinedRegistersAreReachableByName() throws {
		let all = try #require(index.results(for: "all acc").first)
		#expect(all.target == .go(.combined(.all)))
		#expect(index.results(for: "off bud").first?.target == .go(.combined(.offBudget)))
		#expect(index.results(for: "on bud").first?.target == .go(.combined(.onBudget)))
	}

	@Test func accountsGoToTheirRegisterAndShowTheirBalance() throws {
		let checking = try #require(index.results(for: "check").first)
		#expect(checking.target == .go(.account(id: "chk")))
		#expect(checking.detail == "2,140.18")
	}

	@Test func everySidebarSectionAndPageIsFoundByName() {
		for section in Screen.sections {
			let reached = Set(index.results(for: section.title).compactMap { item -> Screen? in
				if case .go(.screen(let screen)) = item.target { screen } else { nil }
			})
			#expect(reached.contains(section), "\(section.title) reaches \(reached)")
			for page in section.pages {
				#expect(index.results(for: page.title).first?.target == .go(.screen(page)), "\(page.title)")
			}
		}
	}

	@Test func addTransactionShowsItsShortcut() {
		#expect(index.results(for: "add").first?.detail == "⌘N")
		#expect(index.results(for: "add").first?.target == .perform(.addTransaction))
	}

	@Test func nothingMatchesNonsense() {
		#expect(index.results(for: "zzzz").isEmpty)
		#expect(index.results(for: "…").isEmpty)
	}

	@Test(arguments: ["copy snapshot", "snapshot ai", "Copy snapshot for AI", "share with ai", "export for"])
	func theSnapshotIsFoundByItsWordsAndItsEarlierNames(_ query: String) {
		#expect(index.results(for: query).first?.target == .perform(.copySnapshot))
	}

	@Test func aKeywordRanksBelowEveryTitleMatch() {
		#expect(index.results(for: "transfer").map(\.target) == [.perform(.moveMoney)])
		#expect(index.results(for: "integrity").first?.target == .perform(.checkBudget))
		#expect(index.results(for: "check").first?.target == .go(.account(id: "chk")))
	}
}
