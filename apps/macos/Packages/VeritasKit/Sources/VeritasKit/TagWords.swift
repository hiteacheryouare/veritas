public enum TagWords {
	public static let title = "Tags"
	public static let summary = "Add, recolor, rename, hide and delete your tags."
	public static let add = "Add New Tag"
	public static let filter = "Filter tags…"
	public static let more = "More for tags"
	public static let showHidden = "Show Hidden Tags"
	public static let discover = "Discover New Tags"
	public static let nameColumn = "Tag"
	public static let descriptionColumn = "Description"
	public static let countColumn = "Transactions"
	public static let selectAll = "Select all"
	public static let newName = "New tag"
	public static let newDescription = "Tag description"
	public static let chooseColor = "Choose Color"
	public static let changeColor = "Change color"
	public static let cancel = "Cancel"
	public static let save = "Add"
	public static let noDescription = "No description"
	public static let rename = "Rename"
	public static let hide = "Hide"
	public static let unhide = "Unhide"
	public static let delete = "Delete"
	public static let viewTransactions = "View Transactions"
	public static let allHiddenMessage = "Every tag is hidden."
	public static let nothingToDiscover = "No new tags in your notes"

	public static func noMatch(_ search: String) -> String { "No tags match “\(search)”" }

	public static func selected(_ count: Int) -> String { count == 1 ? "1 Tag" : "\(count) Tags" }

	public static func transactions(_ count: UInt64) -> String { count == 1 ? "1 transaction" : "\(count) transactions" }

	public static func select(_ tag: String) -> String { "Select #\(tag)" }

	public static func moreFor(_ tag: String) -> String { "More for #\(tag)" }

	public static func changeColor(of tag: String) -> String { "#\(tag), change color" }

	public static func description(of tag: String) -> String { "Description of #\(tag)" }

	public static func newName(for tag: String) -> String { "New name for #\(tag)" }

	public static func delete(_ count: Int) -> String { count == 1 ? delete : "Delete \(count) Tags" }

	public static func hide(_ count: Int) -> String { count == 1 ? hide : "Hide \(count) Tags" }

	public static func unhide(_ count: Int) -> String { count == 1 ? unhide : "Unhide \(count) Tags" }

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
