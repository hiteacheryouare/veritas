import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import VeritasCore
@testable import VeritasKit

final class IdentityFakeSession: BudgetSession, @unchecked Sendable {
	let canExport = true
	@Guarded var commands: [Command] = []
	@Guarded var identityViews: [AccountIdentityView] = []
	@Guarded var emojiViews: [CategoryEmojiView] = []
	@Guarded var refuses: String?

	func overview() async throws -> BudgetOverview {
		BudgetOverview(name: "Household", document: URL(filePath: "/tmp/budget"), readOnly: nil, accountGroups: [])
	}
	func undo() async throws {}
	func redo() async throws {}
	func maintain() async throws {}
	func exportActualZip(to destination: URL, options: ActualExportOptions) async throws -> [AuditFinding] { [] }
	func observeChanges(_ changed: @escaping @Sendable () -> Void) async throws {}
	func close() async {}
	func perform(_ command: Command) async throws {
		if let refuses { throw FfiError.Invalid(message: refuses) }
		commands.append(command)
	}
	func accountIdentities() async throws -> [AccountIdentityView] { identityViews }
	func categoryEmojis() async throws -> [CategoryEmojiView] { emojiViews }
}

private final class IdentityFakeLibrary: BudgetLibrary, @unchecked Sendable {
	let session: IdentityFakeSession
	init(session: IdentityFakeSession) { self.session = session }
	func newBudgetDirectory() -> URL { URL(filePath: "/tmp/budgets/new") }
	func open(document: URL) async throws -> any BudgetSession { session }
	func importActualZip(_ zip: URL, saveAs document: URL) async throws -> any BudgetSession { session }
	func createBudget(_ budget: NewBudget, saveAs document: URL) async throws -> any BudgetSession { session }
	func currencies() async throws -> [CurrencyOption] { FakeAmounts.currencies }
	func evaluateAmount(_ text: String, style: NumberStyle) async throws -> Int64 { try FakeAmounts.evaluate(text) }
}

func png(width: Int, height: Int) throws -> Data {
	let context = try #require(CGContext(
		data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
		space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
	))
	context.setFillColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1)
	context.fill(CGRect(x: 0, y: 0, width: width, height: height))
	let image = try #require(context.makeImage())
	let output = NSMutableData()
	let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
	CGImageDestinationAddImage(destination, image, nil)
	#expect(CGImageDestinationFinalize(destination))
	return output as Data
}

/// A noisy 16-bit RGBA PNG, the kind whose 128 by 128 version would pass the core's cap.
private func noisy16BitPNG(side: Int) throws -> Data {
	let bytesPerRow = side * 8
	var pixels = [UInt8](repeating: 0, count: bytesPerRow * side)
	var generator = SystemRandomNumberGenerator()
	for index in pixels.indices { pixels[index] = UInt8.random(in: 0...255, using: &generator) }
	let image: CGImage = try pixels.withUnsafeMutableBytes { buffer in
		let context = try #require(CGContext(
			data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 16, bytesPerRow: bytesPerRow,
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Big.rawValue
		))
		return try #require(context.makeImage())
	}
	let output = NSMutableData()
	let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
	CGImageDestinationAddImage(destination, image, nil)
	#expect(CGImageDestinationFinalize(destination))
	return output as Data
}

struct IdentityImageTests {
	@Test func aSixteenBitImageComesOutEightBitAndUnderTheCoresCap() throws {
		let source = try noisy16BitPNG(side: 256)
		#expect(IdentityImage.bitDepth(of: source) == 16)
		let scaled = try IdentityImage.png(from: source)
		#expect(IdentityImage.bitDepth(of: scaled) == 8)
		#expect(scaled.count <= IdentityImage.maxOutputBytes)
		let size = try #require(IdentityImage.pixelSize(of: scaled))
		#expect(size.width == 128 && size.height == 128)
	}

	@Test func anInputOverTheByteLimitIsRefusedBeforeDecoding() {
		let huge = Data(count: IdentityImage.maxInputBytes + 1)
		#expect(throws: IdentityImage.Failure.fileTooLarge) { try IdentityImage.png(from: huge) }
	}

	@Test func aFileOverTheByteLimitIsRefusedWithoutBeingRead() throws {
		let file = FileManager.default.temporaryDirectory.appending(path: "identity-big-\(UUID().uuidString).png")
		FileManager.default.createFile(atPath: file.path, contents: nil)
		let handle = try FileHandle(forWritingTo: file)
		try handle.truncate(atOffset: UInt64(IdentityImage.maxInputBytes + 1))
		try handle.close()
		defer { try? FileManager.default.removeItem(at: file) }
		#expect(throws: IdentityImage.Failure.fileTooLarge) { try IdentityImage.png(fileAt: file) }
	}

	@Test func anImageWiderThanTheSideLimitIsRefusedForItsDimensionsNotItsBytes() throws {
		let wide = try png(width: IdentityImage.maxInputSide + 1, height: 1)
		#expect(wide.count < IdentityImage.maxInputBytes)
		#expect(throws: IdentityImage.Failure.dimensionsTooLarge) { try IdentityImage.png(from: wide) }
	}

	@Test func dimensionsAreCheckedBeforeAnyPixelIsDecoded() {
		#expect(IdentityImage.acceptsDimensions(width: 4000, height: 3000))
		#expect(IdentityImage.acceptsDimensions(width: 20_000, height: 3_000))
		#expect(!IdentityImage.acceptsDimensions(width: 20_001, height: 10))
		#expect(!IdentityImage.acceptsDimensions(width: 10_000, height: 10_000))
		#expect(!IdentityImage.acceptsDimensions(width: 0, height: 10))
	}

	@Test func aLargeImageIsScaledToFitAndKeepsItsShape() throws {
		let scaled = try IdentityImage.png(from: png(width: 640, height: 320))
		let size = try #require(IdentityImage.pixelSize(of: scaled))
		#expect(size.width == 128)
		#expect(size.height == 64)
	}

	@Test func aSquareImageBecomesExactlyTheLimit() throws {
		let size = try #require(IdentityImage.pixelSize(of: IdentityImage.png(from: png(width: 1000, height: 1000))))
		#expect(size.width == 128 && size.height == 128)
	}

	@Test func aSmallImageIsNotScaledUp() throws {
		let size = try #require(IdentityImage.pixelSize(of: IdentityImage.png(from: png(width: 40, height: 30))))
		#expect(size.width == 40 && size.height == 30)
	}

	@Test func theResultIsAPNGTheCoreAccepts() throws {
		let scaled = try IdentityImage.png(from: png(width: 300, height: 300))
		#expect(Array(scaled.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
		#expect(scaled.count <= 128 * 1024)
	}

	@Test func aFileThatIsNotAnImageIsRefused() {
		#expect(throws: IdentityImage.Failure.unreadable) {
			try IdentityImage.png(from: Data("not an image".utf8))
		}
	}
}

@MainActor
struct IdentityModelTests {
	let session = IdentityFakeSession()

	func workspace() async -> WorkspaceModel {
		let workspace = WorkspaceModel(library: IdentityFakeLibrary(session: session), format: MoneyFormat())
		await workspace.reopen(document: URL(filePath: "/tmp/budget"))
		return workspace
	}

	@Test func anAccountTheDirectoryLacksShowsTheCoresInitials() {
		let directory = IdentityDirectory.empty
		#expect(directory.shown(forAccount: "new", name: "Joint Checking") == .monogram(initials: "JC"))
		#expect(directory.isChosen(account: "new") == false)
	}

	@Test func theDirectoryServesWhatTheCoreResolved() async {
		session.identityViews = [
			AccountIdentityView(accountId: "a", shown: .logo(logoId: "chase"), chosen: true),
			AccountIdentityView(accountId: "b", shown: .monogram(initials: "SA"), chosen: false)
		]
		session.emojiViews = [CategoryEmojiView(categoryId: "groceries", emoji: "🛒", source: .suggested)]
		let workspace = await workspace()
		#expect(workspace.identities.shown(forAccount: "a", name: "Anything") == .logo(logoId: "chase"))
		#expect(workspace.identities.isChosen(account: "a"))
		#expect(workspace.identities.isChosen(account: "b") == false)
		#expect(workspace.identities.emoji(forCategory: "groceries") == "🛒")
		#expect(workspace.identities.categorySource("groceries") == .suggested)
		#expect(workspace.identities.emoji(forCategory: "missing") == nil)
	}

	@Test func pickingEachKindSendsOneCommand() async {
		let model = AccountIdentityPickerModel(workspace: await workspace(), accountID: "checking")
		await model.chooseEmoji("  🏦 ")
		await model.chooseLogo("chase")
		await model.useInitials()
		#expect(session.commands == [
			.setAccountIdentity(accountId: "checking", pick: .emoji(emoji: "🏦")),
			.setAccountIdentity(accountId: "checking", pick: .logo(logoId: "chase")),
			.setAccountIdentity(accountId: "checking", pick: .monogram)
		])
	}

	@Test func anUploadIsScaledBeforeItReachesTheCore() async throws {
		let file = FileManager.default.temporaryDirectory.appending(path: "identity-\(UUID().uuidString).png")
		try png(width: 900, height: 900).write(to: file)
		defer { try? FileManager.default.removeItem(at: file) }
		let model = AccountIdentityPickerModel(workspace: await workspace(), accountID: "checking")
		#expect(await model.chooseImage(at: file))
		guard case .setAccountIdentity(_, .image(let sent)) = session.commands.last else {
			Issue.record("no image command: \(session.commands)")
			return
		}
		let size = IdentityImage.pixelSize(of: sent)
		#expect(size?.width == 128 && size?.height == 128)
	}

	@Test func anOversizedFileSendsNothingAndSaysWhy() async throws {
		let file = FileManager.default.temporaryDirectory.appending(path: "identity-big-\(UUID().uuidString).png")
		FileManager.default.createFile(atPath: file.path, contents: nil)
		let handle = try FileHandle(forWritingTo: file)
		try handle.truncate(atOffset: UInt64(IdentityImage.maxInputBytes + 1))
		try handle.close()
		defer { try? FileManager.default.removeItem(at: file) }
		let model = AccountIdentityPickerModel(workspace: await workspace(), accountID: "checking")
		#expect(await model.chooseImage(at: file) == false)
		#expect(session.commands.isEmpty)
		#expect(model.problem?.contains("over 20 MB") == true)
	}

	@Test func aFileThatIsNotAnImageSendsNothingAndSaysSo() async throws {
		let file = FileManager.default.temporaryDirectory.appending(path: "identity-\(UUID().uuidString).txt")
		try Data("hello".utf8).write(to: file)
		defer { try? FileManager.default.removeItem(at: file) }
		let model = AccountIdentityPickerModel(workspace: await workspace(), accountID: "checking")
		#expect(await model.chooseImage(at: file) == false)
		#expect(session.commands.isEmpty)
		#expect(model.problem != nil)
	}

	@Test func theCoresRefusalShowsInThePickerAndNowhereElse() async {
		session.refuses = "Choose one emoji."
		let workspace = await workspace()
		let model = AccountIdentityPickerModel(workspace: workspace, accountID: "checking")
		#expect(await model.chooseEmoji("abc") == false)
		#expect(model.problem == "Choose one emoji.")
	}

	@Test func searchingTheLogosUsesTheCoresMatching() async {
		let model = AccountIdentityPickerModel(workspace: await workspace(), accountID: "checking")
		let everything = model.logos.count
		#expect(everything > 0)
		model.query = "chase"
		#expect(model.logos.contains { $0.id == "chase" })
		#expect(model.logos.count < everything)
		model.query = "zzzzzzz"
		#expect(model.logos.isEmpty)
		model.query = ""
		#expect(model.logos.count == everything)
	}

	@Test func aCategoryEmojiIsAPickNoneOrTheSuggestion() async {
		let model = CategoryEmojiModel(workspace: await workspace(), categoryID: "groceries")
		await model.choose("🥕")
		await model.clear()
		await model.useSuggestion()
		#expect(session.commands == [
			.setCategoryEmoji(categoryId: "groceries", pick: .emoji(emoji: "🥕")),
			.setCategoryEmoji(categoryId: "groceries", pick: .none),
			.setCategoryEmoji(categoryId: "groceries", pick: .suggested)
		])
	}
}
