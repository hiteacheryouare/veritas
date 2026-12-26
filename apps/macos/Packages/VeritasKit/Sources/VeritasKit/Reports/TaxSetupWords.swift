/// The words of the Tax screen's bucket dialog, from Fred's TAX-10 (docs/finance/tax-buckets.md).
public enum TaxSetupWords {
	public static let button = "Choose Envelopes and Tags…"
	public static let title = "Tax buckets for envelopes and tags"
	public static let envelopes = "Envelopes"
	public static let envelopesIntro = "An envelope's bucket counts its transactions in every year, and a tag in a transaction's note overrides it for that transaction."
	public static let mixedNote = "A bucket counts everything in its envelope. When an envelope holds costs that belong in a bucket alongside ones that don't, like doctor bills and gym fees in Health, leave it without a bucket and tag the ones that belong, or give the others their own envelope."
	public static let tags = "Tags"
	public static let tagsIntro = "A tag in a transaction's note, like #medical, counts the transaction in the bucket you pick. Leave out removes it from every total, and a transaction tagged for two buckets isn't counted until you keep one."
	public static let noTags = "No transaction has a tag yet."
	public static let hidden = "Hidden"
	public static let archived = "Archived"
	public static let explainer = "A tax bucket adds up a year's transactions for one line of your taxes, ready to hand to whoever prepares them."
	public static let undecided = "Needs a decision"
	public static let undecidedNote = "These transactions are tagged for more than one tax bucket, and no total counts them until each one keeps a single tag."
	public static let bucket = "Tax bucket"
	public static let bucketHelp = "Each bucket has its own total for the year. We don't add buckets together, because some are money in and some are money out."
	public static func buckets(_ year: Int32) -> String { "Buckets in \(String(year))" }
	public static let emptyMessage = "Once an envelope or a tag is in a tax bucket, its transactions add up here."
}
