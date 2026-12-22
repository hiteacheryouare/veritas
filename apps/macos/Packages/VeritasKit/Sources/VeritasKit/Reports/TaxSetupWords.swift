/// The words of the Tax screen's bucket dialog, from Fred's TAX-10 (docs/finance/tax-buckets.md).
public enum TaxSetupWords {
	public static let button = "Choose Envelopes and Tags…"
	public static let title = "Tax buckets for envelopes and tags"
	public static let envelopes = "Envelopes"
	public static let envelopesIntro = "Pick a bucket for each envelope. It counts every year, and a tag in a transaction's note overrides it."
	public static let mixedNote = "A bucket counts everything in the envelope. If one envelope mixes both, like doctor bills and gym fees in Health, leave it without a bucket and tag the transactions that belong, or give the others their own envelope."
	public static let tags = "Tags"
	public static let tagsIntro = "A tag in a transaction's note, like #medical, counts the transaction in the bucket you pick. Leave out removes it from every total, and a transaction tagged for two buckets isn't counted until you keep one."
	public static let noTags = "No transaction has a tag yet."
	public static let hidden = "Hidden"
	public static let archived = "Archived"
	public static let loadFailed = "We couldn't read the tax buckets for this budget."
	public static let tryAgain = "Try Again"
	public static let emptyMessage = "Put an envelope or a tag in a bucket and its transactions total here."
}
