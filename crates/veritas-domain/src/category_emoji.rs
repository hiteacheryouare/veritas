/// Keywords in a category's name, in priority order, and the emoji each
/// suggests. A keyword matches a whole word, or that word with an `s` or
/// `es` added; a keyword of several words matches those words in a row. The
/// first entry with a match wins, so a specific phrase sits above the word it
/// contains ("gas bill" above "gas").
const SUGGESTIONS: &[(&[&str], &str)] = &[
	(&["rent", "mortgage", "hoa"], "🏠"),
	(
		&[
			"gas bill",
			"natural gas",
			"electric",
			"electricity",
			"utility",
			"utilities",
			"power bill",
		],
		"💡",
	),
	(&["water", "sewer", "trash", "garbage"], "🚰"),
	(&["internet", "wifi", "broadband"], "🌐"),
	(&["phone", "cell", "mobile", "wireless"], "📱"),
	(&["grocery", "groceries", "supermarket"], "🛒"),
	(
		&[
			"restaurant",
			"dining",
			"eating out",
			"takeout",
			"take out",
			"delivery",
			"doordash",
		],
		"🍽️",
	),
	(&["coffee", "cafe", "starbucks"], "☕"),
	(
		&["alcohol", "bar", "pub", "drinks", "beer", "wine", "liquor"],
		"🍻",
	),
	(&["fast food"], "🍔"),
	(&["food", "lunch", "dinner", "breakfast", "snack"], "🍴"),
	(&["gas", "gasoline", "fuel"], "⛽"),
	(&["parking", "toll"], "🅿️"),
	(&["car payment", "auto loan"], "🚗"),
	(&["car insurance", "auto insurance"], "🚗"),
	(
		&[
			"car wash",
			"car maintenance",
			"car repair",
			"auto repair",
			"auto maintenance",
			"oil change",
			"tires",
			"mechanic",
		],
		"🔧",
	),
	(&["car", "auto", "vehicle"], "🚗"),
	(
		&[
			"transit",
			"bus",
			"subway",
			"train",
			"metro",
			"commute",
			"transportation",
		],
		"🚇",
	),
	(&["uber", "lyft", "rideshare", "taxi"], "🚕"),
	(&["flight", "airfare", "airline", "airlines"], "✈️"),
	(
		&["travel", "vacation", "trip", "holiday", "hotel", "airbnb"],
		"🧳",
	),
	(
		&[
			"health insurance",
			"dental insurance",
			"life insurance",
			"insurance",
		],
		"🛡️",
	),
	(
		&[
			"doctor",
			"medical",
			"health",
			"healthcare",
			"hospital",
			"copay",
			"clinic",
		],
		"🩺",
	),
	(
		&["pharmacy", "prescription", "medicine", "medication"],
		"💊",
	),
	(&["dentist", "dental"], "🦷"),
	(&["vision", "glasses", "optometrist"], "👓"),
	(&["gym", "fitness", "workout", "yoga"], "🏋️"),
	(&["haircut", "salon", "barber", "hair"], "💇"),
	(
		&["personal care", "beauty", "cosmetics", "skincare", "spa"],
		"🧴",
	),
	(
		&["clothes", "clothing", "apparel", "shoes", "fashion"],
		"👕",
	),
	(&["shopping", "amazon", "target", "retail"], "🛍️"),
	(
		&["home improvement", "hardware", "repairs", "maintenance"],
		"🔨",
	),
	(&["furniture", "household", "home goods", "decor"], "🛋️"),
	(&["garden", "lawn", "yard"], "🌱"),
	(&["pet", "pets", "dog", "cat", "vet", "veterinarian"], "🐾"),
	(
		&["child care", "childcare", "daycare", "babysitter", "nanny"],
		"🧸",
	),
	(&["kids", "baby", "children", "diapers"], "🍼"),
	(
		&[
			"tuition",
			"school",
			"college",
			"education",
			"student loan",
			"student loans",
			"books",
			"textbooks",
		],
		"🎓",
	),
	(
		&[
			"subscription",
			"subscriptions",
			"streaming",
			"netflix",
			"spotify",
			"hulu",
			"disney",
		],
		"📺",
	),
	(&["music"], "🎵"),
	(&["movie", "movies", "cinema", "theater", "theatre"], "🎬"),
	(
		&[
			"games",
			"gaming",
			"video games",
			"steam",
			"xbox",
			"playstation",
		],
		"🎮",
	),
	(
		&[
			"entertainment",
			"fun",
			"hobby",
			"hobbies",
			"leisure",
			"events",
			"concert",
			"concerts",
		],
		"🎉",
	),
	(
		&[
			"gift",
			"gifts",
			"present",
			"presents",
			"birthday",
			"birthdays",
			"christmas",
		],
		"🎁",
	),
	(
		&["charity", "donation", "donations", "tithe", "giving"],
		"🤲",
	),
	(&["emergency", "rainy day"], "🚨"),
	(&["savings", "saving", "nest egg"], "🐖"),
	(&["retirement", "401k", "ira", "pension", "roth"], "🌅"),
	(
		&["investment", "investments", "brokerage", "stocks", "stock"],
		"📈",
	),
	(&["credit card", "debt", "loan", "loans"], "💳"),
	(&["bank fee", "bank fees", "fees", "fee", "interest"], "🏦"),
	(&["tax", "taxes", "irs"], "🧾"),
	(
		&[
			"paycheck",
			"salary",
			"wages",
			"income",
			"bonus",
			"payroll",
			"side hustle",
		],
		"💵",
	),
	(
		&["laundry", "dry cleaning", "cleaning", "cleaner", "cleaners"],
		"🧺",
	),
	(&["office", "work", "supplies", "business"], "💼"),
	(&["software", "apps", "app", "hosting", "domain"], "💻"),
	(&["electronics", "computer", "gadgets", "tech"], "🖥️"),
	(&["wedding"], "💒"),
	(
		&[
			"misc",
			"miscellaneous",
			"other",
			"uncategorized",
			"everything else",
		],
		"📦",
	),
];

/// A category's suggested emoji from its name, or `None` when no keyword
/// matches. Compares letters and digits only, in lowercase.
pub fn suggest_category_emoji(name: &str) -> Option<&'static str> {
	let lowered = name.to_lowercase();
	let words: Vec<&str> = lowered
		.split(|c: char| !c.is_alphanumeric())
		.filter(|word| !word.is_empty())
		.collect();
	let padded = format!(" {} ", words.join(" "));
	SUGGESTIONS
		.iter()
		.find(|(keywords, _)| keywords.iter().any(|keyword| names(&padded, keyword)))
		.map(|(_, emoji)| *emoji)
}

/// `padded` holds ` {keyword} `, ` {keyword}s ` or ` {keyword}es `. Called for
/// every keyword of every category on each list, so it allocates nothing.
fn names(padded: &str, keyword: &str) -> bool {
	let step = keyword.chars().next().map_or(1, char::len_utf8);
	let mut from = 0;
	while let Some(found) = padded.get(from..).and_then(|rest| rest.find(keyword)) {
		let start = from + found;
		let end = start + keyword.len();
		let rest = &padded[end..];
		if padded[..start].ends_with(' ')
			&& (rest.starts_with(' ') || rest.starts_with("s ") || rest.starts_with("es "))
		{
			return true;
		}
		from = start + step;
	}
	false
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::is_single_emoji;

	#[test]
	fn every_suggestion_is_one_emoji() {
		for (_, emoji) in SUGGESTIONS {
			assert!(is_single_emoji(emoji), "{emoji}");
		}
	}

	#[test]
	fn names_map_to_their_emoji() {
		for (name, emoji) in [
			("Groceries", "🛒"),
			("groceries", "🛒"),
			("Gas", "⛽"),
			("Gas & Fuel", "⛽"),
			("Gas Bill", "💡"),
			("Rent/Mortgage", "🏠"),
			("Rent", "🏠"),
			("Dining Out", "🍽️"),
			("Restaurants", "🍽️"),
			("Eating out", "🍽️"),
			("Car Insurance", "🚗"),
			("Pet Supplies", "🐾"),
			("Student Loan", "🎓"),
			("Student Loans", "🎓"),
			("Emergency Fund", "🚨"),
			("Internet", "🌐"),
			("Paycheck", "💵"),
		] {
			assert_eq!(suggest_category_emoji(name), Some(emoji), "{name}");
		}
	}

	#[test]
	fn a_keyword_inside_another_word_doesnt_match() {
		assert_eq!(suggest_category_emoji("Garbagepail"), None);
		assert_eq!(suggest_category_emoji("Carpool"), None);
		assert_eq!(suggest_category_emoji("Heating"), None);
		assert_eq!(suggest_category_emoji(""), None);
		assert_eq!(suggest_category_emoji("Zzyzx"), None);
	}
}
