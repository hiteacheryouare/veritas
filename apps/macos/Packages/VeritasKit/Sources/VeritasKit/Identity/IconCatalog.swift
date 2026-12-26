import Foundation

/// A symbol the icon picker offers. `word` is what search matches first and VoiceOver reads;
/// `others` also match a search or a bill's name.
public struct CatalogIcon: Hashable, Identifiable, Sendable {
	public let symbol: String
	public let word: String
	public let others: [String]

	public var id: String { symbol }

	init(_ symbol: String, _ word: String, _ others: String...) {
		self.symbol = symbol
		self.word = word
		self.others = others
	}

	var words: [String] { [word] + others }
}

public struct IconGroup: Identifiable, Sendable {
	public let name: String
	public let icons: [CatalogIcon]
	public var id: String { name }
}

/// The bundled symbols, in the order bills want them: home and services first.
public enum IconCatalog {
	public static let groups = [
		IconGroup(name: "Home", icons: [
			CatalogIcon("house", "House", "rent", "home", "mortgage", "landlord", "apartment", "hoa"),
			CatalogIcon("bolt", "Electricity", "electric", "power", "energy", "utilities", "utility"),
			CatalogIcon("drop", "Water", "sewer"),
			CatalogIcon("flame", "Gas", "heat", "heating"),
			CatalogIcon("trash", "Trash", "garbage", "waste", "recycling"),
			CatalogIcon("shield", "Insurance", "policy", "cover"),
			CatalogIcon("lock", "Security", "alarm"),
			CatalogIcon("sofa", "Furniture", "storage"),
			CatalogIcon("leaf", "Garden", "lawn", "yard", "plants"),
			CatalogIcon("washer", "Laundry", "appliance")
		]),
		IconGroup(name: "Services", icons: [
			CatalogIcon("wifi", "Internet", "broadband", "wi-fi", "fiber", "cable"),
			CatalogIcon("iphone", "Phone", "mobile", "cell", "wireless"),
			CatalogIcon("tv", "TV", "television", "streaming", "video", "movies"),
			CatalogIcon("music.note", "Music", "audio", "songs"),
			CatalogIcon("icloud", "Cloud storage", "backup", "cloud"),
			CatalogIcon("laptopcomputer", "Computer", "software", "app", "laptop"),
			CatalogIcon("newspaper", "News", "newspaper", "magazine"),
			CatalogIcon("gamecontroller", "Games", "gaming", "game"),
			CatalogIcon("creditcard", "Card", "credit", "visa", "mastercard", "amex"),
			CatalogIcon("building.columns", "Bank", "loan", "tax", "taxes", "fee")
		]),
		IconGroup(name: "Transport", icons: [
			CatalogIcon("car", "Car", "auto", "vehicle", "lease"),
			CatalogIcon("fuelpump", "Fuel", "gasoline", "petrol", "charging"),
			CatalogIcon("parkingsign", "Parking", "garage"),
			CatalogIcon("tram", "Train", "transit", "metro", "subway", "rail", "commute"),
			CatalogIcon("bus", "Bus"),
			CatalogIcon("bicycle", "Bike", "bicycle", "cycling"),
			CatalogIcon("airplane", "Travel", "flight", "trip", "vacation", "holiday"),
			CatalogIcon("wrench.and.screwdriver", "Repairs", "repair", "maintenance", "service", "tires")
		]),
		IconGroup(name: "Food", icons: [
			CatalogIcon("cart", "Groceries", "grocery", "supermarket"),
			CatalogIcon("fork.knife", "Eating out", "restaurant", "dining", "meal", "meals"),
			CatalogIcon("cup.and.saucer", "Coffee", "cafe", "tea"),
			CatalogIcon("takeoutbag.and.cup.and.straw", "Takeout", "delivery")
		]),
		IconGroup(name: "Health", icons: [
			CatalogIcon("heart", "Health", "medical", "wellness"),
			CatalogIcon("cross.case", "Doctor", "dentist", "hospital", "clinic", "therapy"),
			CatalogIcon("pills", "Medicine", "pharmacy", "prescription"),
			CatalogIcon("dumbbell", "Gym", "fitness", "workout", "yoga"),
			CatalogIcon("eyeglasses", "Glasses", "optician", "vision", "contacts"),
			CatalogIcon("scissors", "Haircut", "hair", "salon", "barber")
		]),
		IconGroup(name: "Family and giving", icons: [
			CatalogIcon("gift", "Gift", "present", "birthday"),
			CatalogIcon("hands.sparkles", "Giving", "charity", "donation", "tithe", "church"),
			CatalogIcon("figure.and.child.holdinghands", "Children", "childcare", "daycare", "nanny", "kids", "child"),
			CatalogIcon("graduationcap", "School", "tuition", "student", "college", "university", "lessons"),
			CatalogIcon("pawprint", "Pets", "pet", "vet", "dog", "cat"),
			CatalogIcon("ticket", "Tickets", "club", "membership", "concert")
		]),
		IconGroup(name: "Work and money", icons: [
			CatalogIcon("banknote", "Pay", "paycheck", "salary", "wages", "payroll", "income"),
			CatalogIcon("briefcase", "Work", "job", "freelance", "business", "employer"),
			CatalogIcon("dollarsign.circle", "Savings", "save", "transfer", "deposit"),
			CatalogIcon("chart.line.uptrend.xyaxis", "Investments", "brokerage", "dividend", "retirement", "interest"),
			CatalogIcon("arrow.uturn.backward", "Refund", "rebate", "reimbursement"),
			CatalogIcon("envelope", "Mail", "post", "postage")
		])
	]

	static let all = groups.flatMap(\.icons)

	/// Only the groups with a match, keeping their order.
	public static func matching(_ query: String) -> [IconGroup] {
		let typed = fold(query).split(separator: " ")
		guard !typed.isEmpty else { return groups }
		return groups.compactMap { group in
			let icons = group.icons.filter { icon in
				let words = icon.words.flatMap(split)
				return typed.allSatisfy { part in words.contains { $0.hasPrefix(part) } }
			}
			return icons.isEmpty ? nil : IconGroup(name: group.name, icons: icons)
		}
	}

	public static func word(for symbol: String) -> String? {
		all.first { $0.symbol == symbol }?.word
	}

	/// A symbol for a new bill from the first word in its name, then its envelope's, that names one. The list is bundled.
	public static func suggestion(name: String, envelope: String?) -> String? {
		for text in [name, envelope ?? ""] {
			for word in split(text) {
				if let icon = all.first(where: { $0.words.contains { split($0) == [word] } }) { return icon.symbol }
			}
		}
		return nil
	}

	private static func fold(_ text: String) -> String {
		text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
	}

	private static func split(_ text: String) -> [String] {
		fold(text).split { !$0.isLetter && $0 != "-" }.map(String.init)
	}
}
