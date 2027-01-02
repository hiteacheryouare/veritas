public enum TagWords {
	public static let title = "Tags"
	public static let summary = "Your tags, their colors and descriptions, and which ones are hidden."
	public static let add = "New Tag"
	public static let filter = "Search tags"
	public static let more = "More for tags"
	public static let showHidden = "Show Hidden Tags"
	public static let discover = "Find Tags in Notes"
	public static let nameColumn = "Tag"
	public static let descriptionColumn = "Description"
	public static let countColumn = "Transactions"
	public static let selectAll = "Select all"
	public static let newName = "Tag name"
	public static let sampleName = "new-tag"
	public static let newDescription = "Description"
	public static let chooseColor = "Choose Color…"
	public static let changeColor = "Change color"
	public static let cancel = "Cancel"
	public static let save = "Add Tag"
	public static let noDescription = "No description"
	public static let rename = "Rename…"
	public static let hide = "Hide"
	public static let show = "Show"
	public static let delete = "Delete"
	public static let showTransactions = "Show Transactions"
	public static let allHiddenMessage = "All your tags are hidden"
	public static let nothingToDiscover = "Every tag in your notes is already here."

	public static func noMatch(_ search: String) -> String { "No tags match “\(search)”." }

	public static func selected(_ count: Int) -> String { count == 1 ? "1 tag selected" : "\(count) tags selected" }

	public static func transactions(_ count: UInt64) -> String { count == 1 ? "1 transaction" : "\(count) transactions" }

	public static func select(_ tag: String) -> String { "Select #\(tag)" }

	public static func moreFor(_ tag: String) -> String { "More for #\(tag)" }

	public static func changeColor(of tag: String) -> String { "#\(tag), change color" }

	public static func description(of tag: String) -> String { "Description of #\(tag)" }

	public static func newName(for tag: String) -> String { "New name for #\(tag)" }

	public static func delete(_ count: Int) -> String { count == 1 ? delete : "Delete \(count) Tags" }

	public static func hide(_ count: Int) -> String { count == 1 ? hide : "Hide \(count) Tags" }

	public static func show(_ count: Int) -> String { count == 1 ? show : "Show \(count) Tags" }

	public static func deleted(_ tags: [String]) -> String {
		tags.count == 1 ? "Deleted #\(tags[0])" : "Deleted \(tags.count) tags"
	}

	public static func discovered(_ count: Int) -> String {
		switch count {
		case 0: nothingToDiscover
		case 1: "Added 1 tag from your notes"
		default: "Added \(count) tags from your notes"
		}
	}
}
