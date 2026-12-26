import Foundation

/// Which source dropped files belong to, from their names and, for a zip, what's inside.
@MainActor
enum BudgetSourceFiles {
	static func source(of urls: [URL]) -> OnboardingFlow.Source? {
		guard let first = urls.first else { return nil }
		let extensions = Set(urls.map { $0.pathExtension.lowercased() })
		if extensions == [DocumentNames.fileExtension] { return .veritas }
		if extensions == ["zip"] { return holdsActualBudget(first) ? .actual : .ynab }
		if extensions.isSubset(of: OnboardingFlow.statementFileExtensions) { return .bankFile }
		guard extensions.isSubset(of: ["csv", "tsv", "txt"]) else { return nil }
		return urls.count > 1 || isYnabExport(first) ? .ynab : .appCsv
	}

	/// Actual's export always holds db.sqlite, and a zip lists its file names in the clear.
	private static func holdsActualBudget(_ zip: URL) -> Bool {
		let scoped = zip.startAccessingSecurityScopedResource()
		defer { if scoped { zip.stopAccessingSecurityScopedResource() } }
		guard let bytes = try? Data(contentsOf: zip, options: .mappedIfSafe) else { return true }
		return bytes.range(of: Data("db.sqlite".utf8), options: .backwards) != nil
	}

	/// YNAB ends its files' names with "- Register" and "- Plan".
	private static func isYnabExport(_ file: URL) -> Bool {
		let name = file.deletingPathExtension().lastPathComponent
		return ["Register", "Plan"].contains { name.hasSuffix("- \($0)") }
	}
}
