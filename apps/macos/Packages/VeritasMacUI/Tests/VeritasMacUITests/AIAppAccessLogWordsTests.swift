import Foundation
import Testing
@testable import VeritasMacUI

/// The access log holds whatever name veritas-mcp logged (crates/veritas-mcp/src/server.rs):
/// every tool in tools.rs, plus the snapshot resource and the proposal prompt.
@MainActor
struct AIAppAccessLogWordsTests {
	let mcp: URL

	init() {
		mcp = URL(filePath: #filePath)
			.deletingLastPathComponent()
			.appending(path: "../../../../../../crates/veritas-mcp/src")
			.standardizedFileURL
	}

	func names(in file: String, matching pattern: String) throws -> [String] {
		let source = try String(contentsOf: mcp.appending(path: file), encoding: .utf8)
		let regex = try Regex(pattern)
		return source.matches(of: regex).compactMap { $0.output[1].substring.map(String.init) }
	}

	@Test func everyNameTheHelperLogsIsShownInWords() throws {
		let tools = try names(in: "tools.rs", matching: #"name: "([a-z_]+)","#)
		let others = try names(in: "server.rs", matching: #"self\.log\("([a-z_]+)""#)
		#expect(tools.count >= 9, "found the tool list")
		#expect(!others.isEmpty, "found the non-tool log lines")
		for name in tools + others {
			let words = AIAppAccessDetails.toolWords(name)
			#expect(words != name, "\(name) reaches the access log but shows as its raw name")
			#expect(!words.contains("_"), "\(name): \(words)")
			#expect(words.first?.isUppercase == true, "\(name): \(words)")
		}
	}

	@Test func aNameWeDontKnowIsShownAsLogged() {
		#expect(AIAppAccessDetails.toolWords("budget_year") == "budget_year")
	}
}
