import Foundation

/// The website article the lesson and the Help menu point to.
public enum LearnArticle {
	public static let route = "/learn/zero-sum-budgeting/"

	/// The article's full address. The site has no production domain yet, so
	/// there is no address and the app shows no link. Set it here when there is one.
	public static let zeroSumBudgeting: URL? = nil

	public static let linkTitle = "Read more about zero-sum budgeting"
}
