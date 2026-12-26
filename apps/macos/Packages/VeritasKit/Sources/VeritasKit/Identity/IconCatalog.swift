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
			CatalogIcon("house", "Home", "house", "rent", "mortgage", "landlord", "apartment", "housing", "hoa"),
			CatalogIcon("bolt", "Electricity", "electric", "power", "energy", "utilities", "utility"),
			CatalogIcon("drop", "Water", "sewer"),
			CatalogIcon("flame", "Gas", "heat", "heating", "propane"),
			CatalogIcon("trash", "Trash", "garbage", "waste", "recycling", "rubbish"),
			CatalogIcon("shield", "Insurance", "policy", "cover", "coverage"),
			CatalogIcon("lock", "Security", "alarm"),
			CatalogIcon("sofa", "Furniture", "storage"),
			CatalogIcon("leaf", "Garden", "gardening", "lawn", "yard", "plants", "landscaping"),
			CatalogIcon("washer", "Laundry", "appliance")
		]),
		IconGroup(name: "Services", icons: [
			CatalogIcon("wifi", "Internet", "broadband", "wi-fi", "fiber", "cable"),
			CatalogIcon("iphone", "Phone", "mobile", "cell", "wireless", "smartphone", "landline"),
			CatalogIcon("tv", "TV", "television", "streaming", "video", "movies"),
			CatalogIcon("music.note", "Music", "audio", "songs"),
			CatalogIcon("icloud", "Cloud storage", "backup", "cloud", "icloud"),
			CatalogIcon("laptopcomputer", "Computer", "software", "app", "laptop"),
			CatalogIcon("newspaper", "News", "newspaper", "magazine"),
			CatalogIcon("gamecontroller", "Games", "gaming", "game"),
			CatalogIcon("creditcard", "Credit card", "card", "credit", "visa", "mastercard", "amex"),
			CatalogIcon("building.columns", "Bank", "loan", "tax", "taxes", "fee")
		]),
		IconGroup(name: "Getting around", icons: [
			CatalogIcon("car", "Car", "auto", "vehicle", "lease", "truck"),
			CatalogIcon("fuelpump", "Fuel", "gasoline", "petrol", "diesel", "charging"),
			CatalogIcon("parkingsign", "Parking", "garage", "toll", "tolls"),
			CatalogIcon("tram", "Train", "transit", "metro", "subway", "rail", "commute"),
			CatalogIcon("bus", "Bus"),
			CatalogIcon("bicycle", "Bike", "bicycle", "cycling"),
			CatalogIcon("airplane", "Travel", "flight", "flights", "trip", "vacation", "holiday", "hotel"),
			CatalogIcon("wrench.and.screwdriver", "Repairs", "repair", "maintenance", "service", "tires", "mechanic")
		]),
		IconGroup(name: "Food", icons: [
			CatalogIcon("cart", "Groceries", "grocery", "supermarket", "food"),
			CatalogIcon("fork.knife", "Eating out", "restaurant", "restaurants", "dining", "meal", "meals", "lunch", "dinner"),
			CatalogIcon("cup.and.saucer", "Coffee", "cafe", "tea"),
			CatalogIcon("takeoutbag.and.cup.and.straw", "Takeout", "takeaway", "delivery")
		]),
		IconGroup(name: "Health", icons: [
			CatalogIcon("heart", "Health", "medical", "wellness", "healthcare"),
			CatalogIcon("cross.case", "Doctor", "dentist", "dental", "hospital", "clinic", "therapy", "copay"),
			CatalogIcon("pills", "Medicine", "pharmacy", "prescription", "prescriptions"),
			CatalogIcon("dumbbell", "Gym", "fitness", "workout", "yoga"),
			CatalogIcon("eyeglasses", "Glasses", "optician", "optometrist", "vision", "contacts"),
			CatalogIcon("scissors", "Haircut", "hair", "salon", "barber", "beauty")
		]),
		IconGroup(name: "Family and giving", icons: [
			CatalogIcon("gift", "Gift", "gifts", "present", "presents", "birthday", "christmas"),
			CatalogIcon("hands.sparkles", "Giving", "charity", "donation", "tithe", "church"),
			CatalogIcon("figure.and.child.holdinghands", "Children", "childcare", "daycare", "nanny", "babysitter", "kids", "child", "baby", "allowance"),
			CatalogIcon("graduationcap", "School", "tuition", "student", "college", "university", "lessons", "education"),
			CatalogIcon("pawprint", "Pets", "pet", "vet", "dog", "cat"),
			CatalogIcon("ticket", "Tickets", "club", "membership", "concert", "events", "entertainment")
		]),
		IconGroup(name: "Work and money", icons: [
			CatalogIcon("banknote", "Paycheck", "pay", "salary", "wages", "payroll", "income", "paycheque"),
			CatalogIcon("briefcase", "Work", "job", "freelance", "business", "employer", "gig"),
			CatalogIcon("dollarsign.circle", "Savings", "save", "transfer", "deposit"),
			CatalogIcon("chart.line.uptrend.xyaxis", "Investments", "investing", "brokerage", "stocks", "dividend", "retirement", "ira", "interest"),
			CatalogIcon("arrow.uturn.backward", "Refund", "rebate", "reimbursement", "return"),
			CatalogIcon("envelope", "Mail", "post", "postage", "shipping")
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
