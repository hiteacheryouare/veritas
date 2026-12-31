//! CLS-13.1's name key (docs/finance/classification.md), which decides when
//! two names mean the same envelope.

/// A payee's or a lender's name as it's compared with another. Case and spacing
/// make no difference.
pub fn payee_key(name: &str) -> String {
	let words: Vec<&str> = name.split_whitespace().collect();
	words.join(" ").to_lowercase()
}

/// Lowercase letters of Latin-1 Supplement and Latin Extended-A and -B with
/// their base letters, generated once from the Unicode decompositions and
/// written out here, plus the letters that have no decomposition (ß, æ, ǣ,
/// ǽ, œ, ø, ǿ, đ, ł, ħ, ı, ŋ, þ, ð and the rest). Four entries (ɗ, ɠ, ɲ, ʈ)
/// are IPA Extensions letters, the lowercase forms of Latin Extended-B
/// capitals. Sorted by code point for binary search.
const LATIN_FOLDS: &[(char, &str)] = &[
	('ß', "ss"),
	('à', "a"),
	('á', "a"),
	('â', "a"),
	('ã', "a"),
	('ä', "a"),
	('å', "a"),
	('æ', "ae"),
	('ç', "c"),
	('è', "e"),
	('é', "e"),
	('ê', "e"),
	('ë', "e"),
	('ì', "i"),
	('í', "i"),
	('î', "i"),
	('ï', "i"),
	('ð', "d"),
	('ñ', "n"),
	('ò', "o"),
	('ó', "o"),
	('ô', "o"),
	('õ', "o"),
	('ö', "o"),
	('ø', "o"),
	('ù', "u"),
	('ú', "u"),
	('û', "u"),
	('ü', "u"),
	('ý', "y"),
	('þ', "th"),
	('ÿ', "y"),
	('ā', "a"),
	('ă', "a"),
	('ą', "a"),
	('ć', "c"),
	('ĉ', "c"),
	('ċ', "c"),
	('č', "c"),
	('ď', "d"),
	('đ', "d"),
	('ē', "e"),
	('ĕ', "e"),
	('ė', "e"),
	('ę', "e"),
	('ě', "e"),
	('ĝ', "g"),
	('ğ', "g"),
	('ġ', "g"),
	('ģ', "g"),
	('ĥ', "h"),
	('ħ', "h"),
	('ĩ', "i"),
	('ī', "i"),
	('ĭ', "i"),
	('į', "i"),
	('ı', "i"),
	('ĳ', "ij"),
	('ĵ', "j"),
	('ķ', "k"),
	('ĸ', "k"),
	('ĺ', "l"),
	('ļ', "l"),
	('ľ', "l"),
	('ŀ', "l"),
	('ł', "l"),
	('ń', "n"),
	('ņ', "n"),
	('ň', "n"),
	('ŉ', "n"),
	('ŋ', "ng"),
	('ō', "o"),
	('ŏ', "o"),
	('ő', "o"),
	('œ', "oe"),
	('ŕ', "r"),
	('ŗ', "r"),
	('ř', "r"),
	('ś', "s"),
	('ŝ', "s"),
	('ş', "s"),
	('š', "s"),
	('ţ', "t"),
	('ť', "t"),
	('ŧ', "t"),
	('ũ', "u"),
	('ū', "u"),
	('ŭ', "u"),
	('ů', "u"),
	('ű', "u"),
	('ų', "u"),
	('ŵ', "w"),
	('ŷ', "y"),
	('ź', "z"),
	('ż', "z"),
	('ž', "z"),
	('ſ', "s"),
	('ƀ', "b"),
	('ƈ', "c"),
	('ƒ', "f"),
	('ƕ', "hv"),
	('ƙ', "k"),
	('ƚ', "l"),
	('ƞ', "n"),
	('ơ', "o"),
	('ƣ', "oi"),
	('ƥ', "p"),
	('ƫ', "t"),
	('ƭ', "t"),
	('ư', "u"),
	('ƴ', "y"),
	('ƶ', "z"),
	('ǆ', "dz"),
	('ǉ', "lj"),
	('ǌ', "nj"),
	('ǎ', "a"),
	('ǐ', "i"),
	('ǒ', "o"),
	('ǔ', "u"),
	('ǖ', "u"),
	('ǘ', "u"),
	('ǚ', "u"),
	('ǜ', "u"),
	('ǟ', "a"),
	('ǡ', "a"),
	('ǣ', "ae"),
	('ǥ', "g"),
	('ǧ', "g"),
	('ǩ', "k"),
	('ǫ', "o"),
	('ǭ', "o"),
	('ǰ', "j"),
	('ǳ', "dz"),
	('ǵ', "g"),
	('ǹ', "n"),
	('ǻ', "a"),
	('ǽ', "ae"),
	('ǿ', "o"),
	('ȁ', "a"),
	('ȃ', "a"),
	('ȅ', "e"),
	('ȇ', "e"),
	('ȉ', "i"),
	('ȋ', "i"),
	('ȍ', "o"),
	('ȏ', "o"),
	('ȑ', "r"),
	('ȓ', "r"),
	('ȕ', "u"),
	('ȗ', "u"),
	('ș', "s"),
	('ț', "t"),
	('ȟ', "h"),
	('ȣ', "ou"),
	('ȥ', "z"),
	('ȧ', "a"),
	('ȩ', "e"),
	('ȫ', "o"),
	('ȭ', "o"),
	('ȯ', "o"),
	('ȱ', "o"),
	('ȳ', "y"),
	('ȴ', "l"),
	('ȵ', "n"),
	('ȶ', "t"),
	('ȷ', "j"),
	('ȼ', "c"),
	('ȿ', "s"),
	('ɀ', "z"),
	('ɇ', "e"),
	('ɉ', "j"),
	('ɋ', "q"),
	('ɍ', "r"),
	('ɏ', "y"),
	('ɗ', "d"),
	('ɠ', "g"),
	('ɲ', "n"),
	('ʈ', "t"),
];

/// Case and accents folded: Latin-1 Supplement and Latin Extended-A and -B
/// letters, and the IPA Extensions lowercase forms of Extended-B capitals, to
/// their base letters (`LATIN_FOLDS`), and combining marks
/// (U+0300 to U+036F) dropped. Other scripts are lowercased only.
pub fn fold_name(name: &str) -> String {
	let mut folded = String::with_capacity(name.len());
	for c in name.chars().flat_map(char::to_lowercase) {
		if ('\u{0300}'..='\u{036F}').contains(&c) {
			continue;
		}
		match LATIN_FOLDS.binary_search_by(|(letter, _)| letter.cmp(&c)) {
			Ok(index) => folded.push_str(LATIN_FOLDS[index].1),
			Err(_) => folded.push(c),
		}
	}
	folded
}

/// A name's words: folded, "&" read as "and", anything that isn't a letter
/// or digit a word break, each word made singular.
pub fn name_words(text: &str) -> Vec<String> {
	fold_name(text)
		.replace('&', " and ")
		.split(|c: char| !c.is_alphanumeric())
		.filter(|word| !word.is_empty())
		.map(singular)
		.collect()
}

fn singular(word: &str) -> String {
	let letters = word.chars().count();
	if letters > 4 && word.ends_with("ies") {
		format!("{}y", &word[..word.len() - 3])
	} else if letters > 3 && word.ends_with('s') && !word.ends_with("ss") {
		word[..word.len() - 1].to_owned()
	} else {
		word.to_owned()
	}
}

pub const NAME_ARTICLES: [&str; 3] = ["the", "my", "our"];

/// CLS-13.1's name key: the words, with a leading "the", "my" or "our"
/// dropped when other words follow.
pub fn name_key(name: &str) -> String {
	let mut words = name_words(name);
	if words.len() > 1 && NAME_ARTICLES.contains(&words[0].as_str()) {
		words.remove(0);
	}
	words.join(" ")
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn the_table_is_sorted_and_lowercase() {
		assert!(LATIN_FOLDS.windows(2).all(|pair| pair[0].0 < pair[1].0));
		assert!(
			LATIN_FOLDS
				.iter()
				.all(|(letter, base)| letter.is_lowercase()
					&& base.chars().all(|c| c.is_ascii_lowercase()))
		);
	}
}
