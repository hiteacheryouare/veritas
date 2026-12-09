//! R-REL-7 for every parser: hostile bytes come back as a typed error or a
//! plan, never a panic or a hang.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use proptest::prelude::*;
use support::fixture_bytes;
use veritas_providers::{
	ImportInput, ImportOptions, ImportProvider, JsonImport, OfxImport, QifImport, decode,
	parse_amount, parse_amount_strict, parse_exact,
};

fn all_providers_survive(bytes: &[u8]) {
	let input = ImportInput {
		bytes,
		file_name: "x",
	};
	let options = ImportOptions::default();
	let _ = decode(bytes);
	let _ = OfxImport.parse(&input, &options);
	let _ = QifImport.parse(&input, &options);
	let _ = JsonImport.parse(&input, &options);
}

#[test]
fn hostile_shapes_return_typed_errors() {
	let big = "<A>".repeat(200_000);
	let long_line = "T".repeat(5_000_000);
	let many_entities = "&amp;".repeat(1_000_000);
	let unterminated = format!("<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><MEMO>{many_entities}");
	let cases: Vec<Vec<u8>> = vec![
		vec![],
		vec![0; 100],
		vec![0xFF; 100],
		b"<".to_vec(),
		b"<?xml".to_vec(),
		b"<?xml version=\"1.0\"?><!DOCTYPE lol [<!ENTITY a \"aaaa\">]><OFX>&a;</OFX>".to_vec(),
		b"<OFX><![CDATA[".to_vec(),
		b"<OFX><!--".to_vec(),
		b"OFXHEADER:100\nCHARSET:\n\n<OFX>".to_vec(),
		big.into_bytes(),
		format!("!Type:Bank\nD1/1/26\nT{long_line}\n^\n").into_bytes(),
		unterminated.into_bytes(),
		"!Type:Bank\n".repeat(100_000).into_bytes(),
		"D1/1/26\nT-1\n^\n".repeat(100_000).into_bytes(),
		b"{\"schema\":\"veritas.export/1\",\"budget\":".to_vec(),
		format!("{}1{}", "[".repeat(100_000), "]".repeat(100_000)).into_bytes(),
		b"{\"schema\":\"veritas.export/99\"}".to_vec(),
		b"{\"schema\":\"veritas.export/1\",\"budget\":{},\"extra\":1}".to_vec(),
	];
	for case in cases {
		all_providers_survive(&case);
	}
}

/// Each shape below took seconds at 40 KB when its parse was quadratic, so
/// minutes at these sizes. A linear parse takes well under a second even in a
/// debug build, and the bound leaves room for a slow machine.
const SLOW_LIMIT: std::time::Duration = std::time::Duration::from_secs(10);

fn finishes_quickly(label: &str, text: String) {
	assert!(text.len() >= 1_000_000, "{label} is a megabyte or more");
	let input = ImportInput {
		bytes: text.as_bytes(),
		file_name: "x",
	};
	let options = ImportOptions::default();
	let started = std::time::Instant::now();
	let _ = OfxImport.parse(&input, &options);
	let _ = QifImport.parse(&input, &options);
	assert!(
		started.elapsed() < SLOW_LIMIT,
		"{label} took {:?}",
		started.elapsed()
	);
}

#[test]
fn a_flood_of_stray_less_thans_ends_in_one_greater_than_in_linear_time() {
	finishes_quickly(
		"<3 then >",
		format!("<OFX><MEMO>{}>", "<3 ".repeat(500_000)),
	);
	finishes_quickly("<a then >", format!("<OFX><MEMO>{}>", "<a".repeat(600_000)));
}

#[test]
fn a_blank_leaf_followed_by_a_flood_of_stray_closers_is_linear() {
	finishes_quickly(
		"stray closers",
		format!(
			"<OFX><A>{}</Z>{}</OFX>",
			" ".repeat(400_000),
			"</Z>".repeat(200_000)
		),
	);
}

#[test]
fn a_flood_of_bare_ampersands_is_linear() {
	finishes_quickly(
		"bare ampersands",
		format!("<OFX><MEMO>{}</OFX>", "& ".repeat(1_000_000)),
	);
	finishes_quickly(
		"ampersands with a distant semicolon",
		format!("<OFX><MEMO>{};</OFX>", "&a".repeat(500_000)),
	);
}

fn qif_with_accounts(accounts: usize) -> String {
	(0..accounts)
		.map(|n| format!("!Account\nNaccount {n}\nTBank\n^\n!Type:Bank\nD1/1/26\nT-1\n^\n"))
		.collect()
}

fn qif_parse_time(text: &str) -> std::time::Duration {
	let input = ImportInput {
		bytes: text.as_bytes(),
		file_name: "x.qif",
	};
	let started = std::time::Instant::now();
	let _ = QifImport.parse(&input, &ImportOptions::default());
	started.elapsed()
}

/// The same accounts in one file and in sixteen files take the same time when
/// parsing is linear, and the one file takes 16x as long when it is quadratic,
/// so 4 separates them. Both take about as long and are timed in turns, so a
/// busy machine slows them alike. Comparing 4x and 8x sizes did not hold up:
/// an oversubscribed CPU gave 9.1x against a bound of 8 and 24.3x against 24,
/// while a quadratic lookup gives 12.9x to 15.6x at 4x.
#[test]
fn qif_parse_time_does_not_depend_on_how_the_accounts_are_split_across_files() {
	const PIECES: usize = 16;
	const PER_PIECE: usize = 5_000;
	let whole = qif_with_accounts(PIECES * PER_PIECE);
	let pieces = vec![qif_with_accounts(PER_PIECE); PIECES];
	let (mut one_file, mut sixteen_files) = (std::time::Duration::MAX, std::time::Duration::MAX);
	for _ in 0..5 {
		one_file = one_file.min(qif_parse_time(&whole));
		sixteen_files = sixteen_files.min(pieces.iter().map(|piece| qif_parse_time(piece)).sum());
	}
	let ratio = one_file.as_secs_f64() / sixteen_files.as_secs_f64();
	assert!(
		ratio < 4.0,
		"one file took {ratio:.1}x as long as sixteen ({one_file:?} against {sixteen_files:?})"
	);
}

#[test]
fn every_fixture_truncated_at_every_step_never_panics() {
	for name in [
		"providers/ofx/checking-sgml-1252.ofx",
		"providers/ofx/card-xml-2.ofx",
		"providers/ofx/savings-utf8-bom.qfx",
		"providers/qif/checking.qif",
	] {
		let bytes = fixture_bytes(name);
		for end in (0..bytes.len()).step_by(7) {
			all_providers_survive(&bytes[..end]);
		}
		for start in (0..bytes.len()).step_by(13) {
			all_providers_survive(&bytes[start..]);
		}
	}
}

proptest! {
	#![proptest_config(ProptestConfig::with_cases(512))]

	#[test]
	fn arbitrary_bytes(bytes in proptest::collection::vec(any::<u8>(), 0..2048)) {
		all_providers_survive(&bytes);
	}

	#[test]
	fn arbitrary_text_in_ofx_clothes(body in "[ -~\n\r]{0,1500}") {
		let sgml = format!("OFXHEADER:100\nENCODING:USASCII\nCHARSET:1252\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><BANKTRANLIST><STMTTRN>{body}</STMTTRN></BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>");
		all_providers_survive(sgml.as_bytes());
		let xml = format!("<?xml version=\"1.0\"?><OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><BANKTRANLIST><STMTTRN>{body}</STMTTRN></BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>");
		all_providers_survive(xml.as_bytes());
	}

	#[test]
	fn arbitrary_text_in_qif_clothes(body in "[ -~\n\r]{0,1500}") {
		all_providers_survive(format!("!Type:Bank\n{body}").as_bytes());
		all_providers_survive(format!("!Type:Bank\nD1/1/26\nT-1\n{body}\n^\n").as_bytes());
	}

	#[test]
	fn amount_text_never_panics_and_agrees_with_itself(text in "\\PC{0,24}") {
		let _ = parse_amount(&text);
		let _ = parse_exact(&text);
		if let Ok(strict) = parse_amount_strict(&text) {
			prop_assert_eq!(parse_amount(&text.replace(',', ".")).ok(), Some(strict));
		}
	}

	#[test]
	fn a_formatted_amount_parses_back(minor in -2_251_799_813_685_247_i64..=2_251_799_813_685_247) {
		let text = veritas_domain::Money::from_minor(minor).to_string();
		prop_assert_eq!(parse_amount(&text), Ok(minor));
		prop_assert_eq!(parse_amount_strict(&text), Ok(minor));
		prop_assert_eq!(parse_exact(&text), Some(minor));
	}
}
