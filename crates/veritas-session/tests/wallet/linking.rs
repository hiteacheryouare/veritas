//! Two imported rows offered as one transfer when a side of it is a card:
//! what the offer says (CSV-10.4, YNAB-7.4), and what linking then does.

use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, CardKind, CategoryId, CategoryKind, CategoryMeta, CategoryMetaRow, ImportSource,
	ImportSourceRow, NewAccountKind, Row, SplitRole, Transaction,
};
use veritas_session::csv_import::TransferPair;
use veritas_session::make_transfer::make_transfers;

use crate::books::{Books, CHK, GIFT, cat, cents, day, household, txn};

const TODAY: &str = "2027-03-31";
const MARCH: &str = "2027-03";

/// Two gift cards that share an envelope, and a loan whose payments are filed
/// in "taxes".
fn with_cards() -> Books {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	books.gift("h", 5_000, "2027-03-01");
	books.account("loan", NewAccountKind::PersonalLoan);
	books.stored(CardKind::Transit, "metro", 5_000, "2027-03-01", "transit");
	books.write(|data| {
		let kind = |id: &CategoryId, kind| {
			let meta = CategoryMeta {
				kind: Some(kind),
				tax_bucket: None,
				archived_on: None,
			};
			Row::CategoryMeta(CategoryMetaRow {
				category: id.clone(),
				meta,
			})
		};
		let others = data
			.categories
			.keys()
			.filter(|id| data.category_kind(id) == CategoryKind::DebtPrincipal)
			.map(|id| kind(id, CategoryKind::Expense));
		let taxes = kind(&cat("taxes"), CategoryKind::DebtPrincipal);
		Ok(others.chain([taxes]).collect())
	});
	books
}

fn bring_in(books: &mut Books, from_csv: bool, sides: [(&str, Option<&str>); 2]) {
	let sides = sides.map(|(account, envelope)| (books.acct(account), envelope.map(cat)));
	books.write(move |_| {
		let mut rows = Vec::new();
		for (id, amount, (account, category)) in
			[("out", -2_000, &sides[0]), ("in", 2_000, &sides[1])]
		{
			rows.push(Row::Transaction(Transaction {
				id: txn(id),
				account: account.clone(),
				date: day("2027-03-10"),
				amount: cents(amount),
				payee: None,
				imported_payee: Some("Transfer : Another".to_owned()),
				category: category.clone(),
				notes: None,
				cleared: true,
				reconciled: false,
				split: SplitRole::None,
				transfer: None,
				schedule: None,
				starting_balance: false,
				sort_order: 1_000.0,
				tombstone: false,
				split_error: None,
			}));
			if from_csv {
				rows.push(Row::ImportSource(ImportSourceRow {
					transaction: txn(id),
					value: Some(source(account)),
				}));
			}
		}
		Ok(rows)
	});
}

fn source(account: &AccountId) -> ImportSource {
	ImportSource {
		provider: "csv".to_owned(),
		account: account.clone(),
		external_id: None,
		fingerprint: None,
		batch: "file".to_owned(),
	}
}

fn offered(books: &Books, from_csv: bool) -> TransferPair {
	let pairs = if from_csv {
		veritas_session::csv_import::transfer_pairs(
			books.data(),
			"file",
			&BTreeSet::new(),
			day(TODAY),
		)
	} else {
		veritas_session::ynab_import::transfer_pairs(books.data(), day(TODAY))
	};
	let [pair] = &pairs.unwrap()[..] else {
		panic!("one pair");
	};
	pair.clone()
}

#[test]
fn the_link_message_is_true_when_a_side_is_a_card() {
	let clears = |account: &str| format!("Linking clears the envelope on {account}.");
	let g = "the g card row";
	let cases = [
		(
			[(CHK, Some("dining")), ("g", Some("gifts"))],
			clears("both rows"),
		),
		([(CHK, Some("dining")), ("g", None)], clears("the chk row")),
		([("g", Some("dining")), (CHK, None)], clears(g)),
		([("g", Some("dining")), ("h", None)], clears(g)),
		([("metro", None), ("g", Some("gifts"))], clears(g)),
		(
			[("g", Some("taxes")), ("loan", None)],
			"Linking keeps the envelope on the g card row.".to_owned(),
		),
		(
			[("loan", None), ("g", Some("presents"))],
			"Linking moves the g card row out of My presents and into My taxes.".to_owned(),
		),
		(
			[("loan", None), ("g", None)],
			"Linking puts the g card row in My taxes.".to_owned(),
		),
	];
	for (sides, said) in cases {
		for from_csv in [true, false] {
			let what = format!("{sides:?}, from a CSV file: {from_csv}");
			let mut books = with_cards();
			bring_in(&mut books, from_csv, sides);
			let pair = offered(&books, from_csv);
			assert_eq!((&pair.first, &pair.second), (&txn("out"), &txn("in")));

			let before = books.data().clone();
			let ids = [pair.first, pair.second];
			books.write(move |data| make_transfers(data, std::slice::from_ref(&ids), day(TODAY)));
			assert_eq!(pair.message.as_deref(), Some(said.as_str()), "{what}");
			let after = |id: &str| {
				let row = books.row(id);
				assert!(row.transfer.is_some());
				row.category.as_ref().map(|id| id.as_str().to_owned())
			};
			let loan_row = |side: usize| sides[side].0 == "loan";
			let filed = (loan_row(0) || loan_row(1)).then(|| "taxes".to_owned());
			let expected = |side| if loan_row(side) { None } else { filed.clone() };
			assert_eq!(
				[after("out"), after("in")],
				[expected(0), expected(1)],
				"{what}"
			);

			for (envelope, cards) in [(GIFT, &["g", "h"][..]), ("transit", &["metro"])] {
				let held: i64 = cards.iter().map(|card| books.balance(card)).sum();
				assert_eq!(books.available(MARCH, envelope), held, "{envelope}: {what}");
			}
			books.check_undo(&before);
		}
	}
}
