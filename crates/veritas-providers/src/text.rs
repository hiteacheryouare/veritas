//! Text encodings, by hand (D86): UTF-8 with or without a byte order mark,
//! and Windows-1252, of which Latin-1 is a subset. A file that declares any
//! other encoding is refused by name.

use crate::ImportError;

/// The largest bank file a provider reads.
pub const MAX_INPUT_BYTES: usize = 64 * 1024 * 1024;

/// The largest Veritas JSON export. A budget with 100,000 transactions is
/// about 70 MB, and a file that can't be read back would be no backup.
pub const MAX_EXPORT_BYTES: usize = 1024 * 1024 * 1024;

/// What 0x80 to 0x9F mean in Windows-1252. The five bytes it leaves unassigned
/// stay the C1 controls Latin-1 gives them.
const WINDOWS_1252_HIGH: [char; 32] = [
	'\u{20AC}', '\u{0081}', '\u{201A}', '\u{0192}', '\u{201E}', '\u{2026}', '\u{2020}', '\u{2021}',
	'\u{02C6}', '\u{2030}', '\u{0160}', '\u{2039}', '\u{0152}', '\u{008D}', '\u{017D}', '\u{008F}',
	'\u{0090}', '\u{2018}', '\u{2019}', '\u{201C}', '\u{201D}', '\u{2022}', '\u{2013}', '\u{2014}',
	'\u{02DC}', '\u{2122}', '\u{0161}', '\u{203A}', '\u{0153}', '\u{009D}', '\u{017E}', '\u{0178}',
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Encoding {
	Utf8,
	Windows1252,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Decoded {
	pub text: String,
	pub encoding: Encoding,
}

pub fn decode(bytes: &[u8]) -> Result<Decoded, ImportError> {
	decode_up_to(bytes, MAX_INPUT_BYTES)
}

pub fn decode_up_to(bytes: &[u8], limit: usize) -> Result<Decoded, ImportError> {
	decode_with(bytes, limit, true)
}

/// UTF-8, else Windows-1252, and nothing else (CSV-2.1). A CSV cell can never
/// change how the file is decoded, so the OFX and XML declarations are not
/// read, and UTF-16 and UTF-32 are refused in the CSV wording.
pub fn decode_csv(bytes: &[u8]) -> Result<Decoded, ImportError> {
	decode_with(bytes, MAX_INPUT_BYTES, false).map_err(|error| match error {
		ImportError::UnsupportedEncoding(name) => ImportError::Unsupported(format!(
			"This file is {name}, so save it as CSV UTF-8 and try again."
		)),
		other => other,
	})
}

fn decode_with(bytes: &[u8], limit: usize, sniff: bool) -> Result<Decoded, ImportError> {
	if bytes.is_empty() {
		return Err(ImportError::Empty);
	}
	if bytes.len() > limit {
		return Err(ImportError::TooLarge {
			megabytes: (bytes.len() / (1024 * 1024)) as u64,
		});
	}
	if bytes.starts_with(&[0xFF, 0xFE, 0x00, 0x00]) || bytes.starts_with(&[0x00, 0x00, 0xFE, 0xFF])
	{
		return Err(ImportError::UnsupportedEncoding("UTF-32".to_owned()));
	}
	if bytes.starts_with(&[0xFF, 0xFE]) || bytes.starts_with(&[0xFE, 0xFF]) {
		return Err(ImportError::UnsupportedEncoding("UTF-16".to_owned()));
	}
	let (body, had_bom) = match bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
		Some(rest) => (rest, true),
		None => (bytes, false),
	};
	if body.contains(&0) {
		return Err(ImportError::NotText);
	}
	let declared = if had_bom || !sniff {
		None
	} else {
		declared(body)?
	};
	match declared {
		Some(Encoding::Windows1252) => Ok(windows_1252(body)),
		Some(Encoding::Utf8) => utf8(body).ok_or(ImportError::InvalidUtf8),
		None => Ok(utf8(body).unwrap_or_else(|| windows_1252(body))),
	}
}

fn utf8(bytes: &[u8]) -> Option<Decoded> {
	std::str::from_utf8(bytes).ok().map(|text| Decoded {
		text: text.to_owned(),
		encoding: Encoding::Utf8,
	})
}

fn windows_1252(bytes: &[u8]) -> Decoded {
	let text = bytes
		.iter()
		.map(|&byte| match byte {
			0x80..=0x9F => WINDOWS_1252_HIGH
				.get(usize::from(byte - 0x80))
				.copied()
				.unwrap_or('\u{FFFD}'),
			other => char::from(other),
		})
		.collect();
	Decoded {
		text,
		encoding: Encoding::Windows1252,
	}
}

/// The encoding an OFX header (`ENCODING:`, `CHARSET:`) or an XML declaration
/// (`encoding="..."`) names, from the first 1 KiB read as ASCII.
fn declared(body: &[u8]) -> Result<Option<Encoding>, ImportError> {
	let head: String = body
		.iter()
		.take(1024)
		.map(|&byte| {
			if byte.is_ascii() {
				char::from(byte)
			} else {
				'?'
			}
		})
		.collect();
	let upper = head.to_ascii_uppercase();
	if upper.trim_start().starts_with("<?XML")
		&& let Some(name) = quoted_after(&head, &upper, "ENCODING=")
	{
		return named(&name).map(Some);
	}
	if upper.trim_start().starts_with("OFXHEADER:") {
		let charset = header_value(&head, &upper, "CHARSET:");
		let encoding = header_value(&head, &upper, "ENCODING:");
		let none = |name: &str| name.eq_ignore_ascii_case("NONE");
		return match (charset, encoding) {
			(Some(charset), _) if !none(&charset) => named(&charset).map(Some),
			(_, Some(encoding)) if !none(&encoding) => named(&encoding).map(Some),
			_ => Ok(None),
		};
	}
	Ok(None)
}

fn header_value(head: &str, upper: &str, key: &str) -> Option<String> {
	let start = upper.find(key)? + key.len();
	let rest = head.get(start..)?;
	let end = rest.find(['\r', '\n', '<']).unwrap_or(rest.len());
	let value = rest.get(..end)?.trim();
	(!value.is_empty()).then(|| value.to_owned())
}

fn quoted_after(head: &str, upper: &str, key: &str) -> Option<String> {
	let start = upper.find(key)? + key.len();
	let rest = head.get(start..)?;
	let quote = rest.chars().next().filter(|c| *c == '"' || *c == '\'')?;
	let inner = rest.get(1..)?;
	let end = inner.find(quote)?;
	inner.get(..end).map(str::to_owned)
}

fn named(name: &str) -> Result<Encoding, ImportError> {
	let key: String = name
		.chars()
		.filter(|c| !matches!(c, '-' | '_' | ' '))
		.collect::<String>()
		.to_ascii_uppercase();
	match key.as_str() {
		"UTF8" => Ok(Encoding::Utf8),
		"USASCII" | "ASCII" | "1252" | "WINDOWS1252" | "CP1252" | "ISO88591" | "88591"
		| "LATIN1" | "ISOLATIN1" => Ok(Encoding::Windows1252),
		_ => Err(ImportError::UnsupportedEncoding(name.to_owned())),
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn utf8_with_and_without_a_byte_order_mark() {
		let plain = decode("café".as_bytes()).unwrap();
		assert_eq!(
			(plain.text.as_str(), plain.encoding),
			("café", Encoding::Utf8)
		);
		let mut with_bom = vec![0xEF, 0xBB, 0xBF];
		with_bom.extend_from_slice("café".as_bytes());
		assert_eq!(decode(&with_bom).unwrap().text, "café");
	}

	#[test]
	fn windows_1252_covers_the_whole_high_table() {
		let bytes: Vec<u8> = (0x80..=0x9F).collect();
		let decoded = decode(&bytes).unwrap();
		assert_eq!(decoded.encoding, Encoding::Windows1252);
		assert_eq!(decoded.text.chars().count(), 32);
		assert!(decoded.text.starts_with('€'));
		assert!(decoded.text.contains('™'));
		assert_eq!(decode(&[b'a', 0xE9, b'b']).unwrap().text, "aéb");
	}

	#[test]
	fn a_declared_encoding_decides() {
		let header =
			b"OFXHEADER:100\r\nDATA:OFXSGML\r\nENCODING:USASCII\r\nCHARSET:1252\r\n\r\n<OFX>\xE9";
		let decoded = decode(header).unwrap();
		assert_eq!(decoded.encoding, Encoding::Windows1252);
		assert!(decoded.text.ends_with('é'));
		let utf8 = decode(b"OFXHEADER:100\nENCODING:UTF-8\nCHARSET:NONE\n\n<OFX>").unwrap();
		assert_eq!(utf8.encoding, Encoding::Utf8);
		let lying = decode(b"OFXHEADER:100\nENCODING:UTF-8\nCHARSET:NONE\n\n<OFX>\xE9");
		assert_eq!(lying, Err(ImportError::InvalidUtf8));
	}

	#[test]
	fn an_xml_declaration_is_read_and_other_encodings_are_refused_by_name() {
		let ok = decode(b"<?xml version=\"1.0\" encoding=\"windows-1252\"?><OFX/>").unwrap();
		assert_eq!(ok.encoding, Encoding::Windows1252);
		let refused = decode(b"<?xml version=\"1.0\" encoding=\"Shift_JIS\"?><OFX/>");
		assert_eq!(
			refused,
			Err(ImportError::UnsupportedEncoding("Shift_JIS".to_owned()))
		);
		let refused = decode(b"OFXHEADER:100\r\nENCODING:USASCII\r\nCHARSET:932\r\n\r\n<OFX>");
		assert_eq!(
			refused,
			Err(ImportError::UnsupportedEncoding("932".to_owned()))
		);
		let message = ImportError::UnsupportedEncoding("Shift_JIS".to_owned()).to_string();
		assert!(message.contains("Shift_JIS"));
	}

	#[test]
	fn utf16_and_binary_files_are_refused() {
		assert_eq!(
			decode(&[0xFF, 0xFE, b'a', 0]),
			Err(ImportError::UnsupportedEncoding("UTF-16".to_owned()))
		);
		assert_eq!(
			decode(&[0xFF, 0xFE, 0, 0]),
			Err(ImportError::UnsupportedEncoding("UTF-32".to_owned()))
		);
		assert_eq!(decode(b"abc\0def"), Err(ImportError::NotText));
		assert_eq!(decode(b""), Err(ImportError::Empty));
	}
}
