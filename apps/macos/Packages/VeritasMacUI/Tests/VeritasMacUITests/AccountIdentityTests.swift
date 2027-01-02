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
		await workspace.reopen(document: StubLaunch.budgetDocument)
		return workspace
	}

	@Test func everyLogoTheCoreListsHasAFullLogoAndAnIconThatDraw() throws {
		let logos = try searchBankLogosByName(query: "")
		#expect(logos.count >= 100)
		for logo in logos {
			for (kind, image) in [("logo", BankLogoImages.image(logo.id)), ("icon", BankLogoImages.icon(logo.id))] {
				#expect(image != nil, "\(logo.id) has no bundled \(kind)")
				#expect((image?.size.width ?? 0) > 0 && (image?.size.height ?? 0) > 0, "\(logo.id) \(kind) is empty")
			}
		}
	}

	@Test func onlyLogosDrawnAllInWhiteGoOnTheDarkTile() throws {
		let white = try searchBankLogosByName(query: "").map(\.id).filter { id in try isDrawnAllInWhite(#require(BankLogoImages.image(id))) }
		#expect(Set(white) == BankLogoImages.whiteLogos)
	}

	private func isDrawnAllInWhite(_ image: NSImage) throws -> Bool {
		let bitmap = try #require(NSBitmapImageRep(
			bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
			colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
		))
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
		image.draw(in: CGRect(x: 0, y: 0, width: 160, height: 80))
		NSGraphicsContext.restoreGraphicsState()
		let solid = (0..<160).flatMap { x in (0..<80).compactMap { y in bitmap.colorAt(x: x, y: y) } }.filter { $0.alphaComponent > 0.9 }
		return !solid.isEmpty && solid.allSatisfy { min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.9 }
	}

	@Test func everyBundledLogoFileBelongsToACatalogBank() throws {
		let ids = Set(try searchBankLogosByName(query: "").map(\.id))
		let folder = try #require(Bundle.module.url(forResource: "BankLogos", withExtension: nil))
		for directory in [folder, folder.appending(path: "Icons")] {
			let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
				.filter { ["svg", "png"].contains($0.pathExtension) }
			#expect(!files.isEmpty, "\(directory.lastPathComponent) holds no files")
			for file in files {
				#expect(ids.contains(file.deletingPathExtension().lastPathComponent), "\(directory.lastPathComponent)/\(file.lastPathComponent) matches no catalog bank")
			}
		}
	}

	@Test func theBundledLogosStayReasonablySmall() throws {
		let folder = try #require(Bundle.module.url(forResource: "BankLogos", withExtension: nil))
		for (directory, budget) in [(folder, 4_000_000), (folder.appending(path: "Icons"), 16_000_000)] {
			let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
				.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
			let total = try files.reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
			#expect(total < budget, "\(directory.lastPathComponent) weighs \(total) bytes")
			for file in files where file.pathExtension == "svg" {
				#expect((try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 120_000, "\(file.lastPathComponent)")
			}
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
