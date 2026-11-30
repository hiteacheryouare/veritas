import AppKit
import SwiftUI
import Testing
import VeritasCore
import VeritasKit
@testable import VeritasMacUI

/// R-ACC on the stub: the sidebar and the pickers read the same directory,
/// every bundled logo the core lists has a file that draws, and a picked
/// emoji or the default initials reach the screen.
@MainActor
struct AccountIdentityTests {
	private func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: StubLibrary(readOnly: nil, importError: nil), localSettings: InMemoryBudgetSettings(), format: MoneyFormat())
		await workspace.reopen(directory: StubLaunch.budgetDirectory)
		return workspace
	}

	@Test func everyLogoTheCoreListsHasAFileThatDraws() throws {
		let logos = try searchBankLogosByName(query: "")
		#expect(logos.count >= 70)
		for logo in logos {
			let image = BankLogoImages.image(logo.id)
			#expect(image != nil, "\(logo.id) has no bundled file")
			#expect((image?.size.width ?? 0) > 0 && (image?.size.height ?? 0) > 0, "\(logo.id) is empty")
		}
	}

	@Test func theBundledLogosStayReasonablySmall() throws {
		let folder = try #require(Bundle.module.url(forResource: "BankLogos", withExtension: nil))
		let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
		let total = try files.reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
		#expect(total < 4_000_000, "the logos weigh \(total) bytes")
		for file in files where file.pathExtension == "svg" {
			#expect((try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 80_000, "\(file.lastPathComponent)")
		}
	}

	@Test func theSidebarStartsWithInitialsThenShowsAChosenEmoji() async throws {
		let workspace = await workspace()
		#expect(workspace.identities.shown(forAccount: "checking", name: "Checking") == .monogram(initials: "CH"))
		let picker = AccountIdentityPickerModel(workspace: workspace, accountID: "checking")
		#expect(await picker.chooseEmoji("🏦"))
		#expect(workspace.identities.shown(forAccount: "checking", name: "Checking") == .emoji(emoji: "🏦"))
		#expect(await picker.useInitials())
		#expect(workspace.identities.isChosen(account: "checking") == false)
	}

	@Test func aCategoryStartsWithItsSuggestionAndCanBeClearedAndRestored() async {
		let workspace = await workspace()
		#expect(workspace.identities.emoji(forCategory: "groceries") == "🛒")
		let model = CategoryEmojiModel(workspace: workspace, categoryID: "groceries")
		#expect(await model.clear())
		#expect(workspace.identities.emoji(forCategory: "groceries") == nil)
		#expect(await model.useSuggestion())
		#expect(workspace.identities.emoji(forCategory: "groceries") == "🛒")
	}

	@Test func voiceOverHearsTheAccountOrTheBankAndNeverTheEmojiOrTheFileName() {
		#expect(AccountTile.spokenName(.emoji(emoji: "🏦"), accountName: "Joint") == "Joint")
		#expect(AccountTile.spokenName(.image(png: Data()), accountName: "Joint") == "Joint")
		#expect(AccountTile.spokenName(.monogram(initials: "JO"), accountName: "Joint") == "Joint")
		#expect(AccountTile.spokenName(.logo(logoId: "bank-of-america"), accountName: "Joint") == "Bank of America")
		#expect(AccountTile.spokenName(.logo(logoId: "no-such"), accountName: "Joint") == "Joint")
	}

	@Test func theKindIsReadableFromAnIdentifierOnly() {
		#expect(AccountTile.identifier(.emoji(emoji: "🏦")) == "emoji.🏦")
		#expect(AccountTile.identifier(.logo(logoId: "chase")) == "logo.chase")
		#expect(AccountTile.identifier(.image(png: Data())) == "image")
		#expect(AccountTile.identifier(.monogram(initials: "CH")) == "monogram.CH")
	}

	@Test func aTileDrawsEachKindAtItsSize() {
		let png = Data()
		for shown in [
			AccountIdentityShown.emoji(emoji: "🏦"), .logo(logoId: "chase"), .image(png: png), .monogram(initials: "CH")
		] {
			let host = NSHostingView(rootView: AccountTile(shown: shown, size: 32, account: "checking", name: "Checking"))
			host.layoutSubtreeIfNeeded()
			#expect(host.fittingSize == CGSize(width: 32, height: 32), "\(shown)")
		}
	}
}
