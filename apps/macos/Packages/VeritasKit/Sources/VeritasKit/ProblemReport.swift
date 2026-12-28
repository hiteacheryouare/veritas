import Foundation

/// Where Help sends a bug report. The browser opens the page, so the app
/// itself never goes online.
public enum ProblemReport {
	public static let page = URL(string: "https://github.com/hiteacheryouare/veritas/issues")

	public static let title = "Report a Problem…"
}
