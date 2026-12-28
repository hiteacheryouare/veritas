//! WAL-6.3a: a picture on a gift or transit card can show its number, so it
//! never leaves the budget. One on a credit or debit card does.

use std::path::Path;

use veritas_domain::{CardKind, NewAccountKind};
use veritas_session::wallet::{
	CardLook, NewCard, NewCardBody, Printed, WalletCommand, card_picture,
};

use crate::books::*;
use crate::details::{NativeSession, back_up, export_everything, files};

const TODAY: &str = "2027-03-31";
const PIXELS: [(&str, &[u8]); 3] = [
	("g", b"tin lantern pixels in a row"),
	("t", b"copper kettle pixels in a row"),
	("face", b"two owl pixels in a row"),
];

/// A 1 x 1 JPEG whose picture data can be searched for.
fn jpeg(pixels: &[u8]) -> Vec<u8> {
	let mut picture = vec![
		0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x00, 0x01, 0x00, 0x01, 0x01, 0x01, 0x11, 0x00,
		0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00,
	];
	picture.extend_from_slice(pixels);
	picture.extend([0xFF, 0xD9]);
	picture
}

fn base64(bytes: &[u8]) -> String {
	const LETTERS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	let mut text = String::new();
	for part in bytes.as_chunks::<3>().0 {
		let bits = part
			.iter()
			.fold(0usize, |bits, byte| bits << 8 | usize::from(*byte));
		for shift in [18, 12, 6, 0] {
			text.push(char::from(LETTERS[bits >> shift & 63]));
		}
	}
	text
}

#[test]
fn a_look_never_prints_its_picture() {
	let look = CardLook {
		picture: Some(vec![211, 212, 213]),
		..CardLook::default()
	};
	let printed = format!("{look:?}");
	assert!(
		printed.contains("has_picture: true") && !printed.contains("211"),
		"{printed}"
	);
}

/// Each way the pixels of `at` could be written: as they are, and as base64
/// from any of its three starting places.
fn traces(at: usize) -> Vec<Vec<u8>> {
	let pixels = PIXELS[at].1;
	let mut traces = vec![pixels.to_vec()];
	traces.extend((0..3).map(|skip| base64(&pixels[skip..]).into_bytes()));
	traces
}

fn holds(dir: &Path, at: usize) -> Vec<String> {
	let traces = traces(at);
	files(dir)
		.into_iter()
		.filter(|(_, bytes)| {
			traces.iter().any(|trace| {
				bytes
					.windows(trace.len())
					.any(|found| found == trace.as_slice())
			})
		})
		.map(|(path, _)| path.display().to_string())
		.collect()
}

#[test]
fn a_gift_or_transit_picture_is_in_no_export_and_a_credit_card_picture_is() {
	let mut books = crate::details::with_card();
	books.stored(CardKind::Transit, "t", 100, "2027-03-01", "transit");
	books.account(VISA, NewAccountKind::CreditCard);
	let visa = books.acct(VISA);
	books.run(WalletCommand::AddCard(NewCard {
		id: card("face"),
		name: "Everyday".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Face {
			kind: CardKind::Credit,
			account: visa,
			printed: Printed::default(),
		},
	}));
	for (id, pixels) in PIXELS {
		books.run(WalletCommand::ChangeDesign {
			card: card(id),
			look: CardLook {
				picture: Some(jpeg(pixels)),
				..look()
			},
		});
	}
	let out = books.root.path().join("out");
	let (exports, backups) = (out.join("exports"), out.join("backups"));
	export_everything(&mut books, &exports);
	back_up(&mut books, &backups);
	for at in [0, 1] {
		assert_eq!(holds(&exports, at), [""; 0], "{}", PIXELS[at].0);
		assert!(
			!holds(&backups, at).is_empty(),
			"the budget's own copy has it"
		);
	}
	assert!(!holds(&exports, 2).is_empty());

	// The card comes back whole, on the design it had under its picture.
	let zip = exports.join("actual.zip");
	let back = NativeSession::import_actual_zip(&zip, &out.join("back"), options(TODAY)).unwrap();
	let data = back.data().unwrap();
	for id in ["g", "t"] {
		let (was, is) = (&books.data().cards[&card(id)], &data.cards[&card(id)]);
		assert!(card_picture(books.data(), &card(id)).is_some());
		assert_eq!(card_picture(data, &card(id)), None);
		let without = veritas_domain::Card {
			picture: None,
			..was.clone()
		};
		assert_eq!(*is, without);
		assert_eq!(is.design, "coffee");
	}
	assert!(card_picture(data, &card("face")).is_some());
}
