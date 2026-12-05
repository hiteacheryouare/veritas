//! R-ACC: an account's picture and a category's emoji live in Veritas-only
//! tables. They survive export and import, the uploaded image comes back byte
//! for byte, and Actual's own tables carry nothing of them.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use common::{Scratch, fixture, imported};
use veritas_domain::{AccountIdentity, CategoryEmoji, CategoryId};
use veritas_interop::{
	ExportOutcome, canonical_dump_of_actual_tables, export_actual_zip, import_actual_zip,
};
use veritas_store::{Access, Store};

fn png_128() -> Vec<u8> {
	let mut bytes = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
	bytes.extend_from_slice(b"IHDR");
	bytes.extend_from_slice(&128u32.to_be_bytes());
	bytes.extend_from_slice(&128u32.to_be_bytes());
	bytes.extend((0..=255u8).cycle().take(3000));
	bytes
}

#[test]
fn an_accounts_picture_and_a_categorys_emoji_survive_export_and_import_r_acc() {
	let scratch = Scratch::new("account-identity");
	let budget = imported(import_actual_zip(
		&fixture("all-features"),
		&scratch.join("budget"),
	));
	let mut store = Store::open(&budget.db_path, Access::ReadWrite).unwrap();
	store.adopt().unwrap();
	let data = store.load().unwrap().data;

	let mut live = data.accounts.values().filter(|account| !account.tombstone);
	let first = live.next().unwrap().id.clone();
	let second = live.next().unwrap().id.clone();
	let third = live.next().unwrap().id.clone();
	let categories: Vec<CategoryId> = data
		.categories
		.values()
		.filter(|category| !category.tombstone)
		.take(2)
		.map(|category| category.id.clone())
		.collect();

	let upload = png_128();
	let emoji_row = AccountIdentity {
		emoji: Some("🏦".to_owned()),
		..AccountIdentity::default()
	};
	let logo_row = AccountIdentity {
		logo: Some("chase".to_owned()),
		..AccountIdentity::default()
	};
	let image_row = AccountIdentity {
		image: Some(upload.clone()),
		..AccountIdentity::default()
	};
	let chosen = CategoryEmoji {
		emoji: Some("🥕".to_owned()),
	};
	let cleared = CategoryEmoji { emoji: None };

	let mut writer = store.writer().unwrap();
	writer
		.put_account_identity(&first, None, Some(&emoji_row))
		.unwrap();
	writer
		.put_account_identity(&second, None, Some(&logo_row))
		.unwrap();
	writer
		.put_account_identity(&third, None, Some(&image_row))
		.unwrap();
	writer
		.put_category_emoji(&categories[0], None, Some(&chosen))
		.unwrap();
	writer
		.put_category_emoji(&categories[1], None, Some(&cleared))
		.unwrap();
	writer.commit().unwrap();

	let exported = scratch.join("exported.zip");
	match export_actual_zip(&store, &budget.metadata_path, &exported).unwrap() {
		ExportOutcome::Exported(audit) => assert!(audit.is_clean(), "{audit:?}"),
		refused => panic!("export refused: {refused:?}"),
	}

	let reimported = imported(import_actual_zip(&exported, &scratch.join("again")));
	assert!(reimported.audit.is_clean(), "{:?}", reimported.audit);
	let mut again = Store::open(&reimported.db_path, Access::ReadWrite).unwrap();
	again.adopt().unwrap();
	let back = again.load().unwrap().data;

	assert_eq!(back.account_identities[&first], emoji_row);
	assert_eq!(back.account_identities[&second], logo_row);
	assert_eq!(
		back.account_identities[&third].image.as_deref(),
		Some(&upload[..])
	);
	assert_eq!(back.category_emoji[&categories[0]], chosen);
	assert_eq!(back.category_emoji[&categories[1]], cleared);
	assert_eq!(back.account_identities.len(), 3);
	assert_eq!(back.category_emoji.len(), 2);

	// Nothing about it reaches Actual's tables: names and every other column
	// match an export of the same budget with no pictures.
	let plain = imported(import_actual_zip(
		&fixture("all-features"),
		&scratch.join("plain"),
	));
	let mut plain_store = Store::open(&plain.db_path, Access::ReadWrite).unwrap();
	plain_store.adopt().unwrap();
	let plain_zip = scratch.join("plain.zip");
	match export_actual_zip(&plain_store, &plain.metadata_path, &plain_zip).unwrap() {
		ExportOutcome::Exported(audit) => assert!(audit.is_clean(), "{audit:?}"),
		refused => panic!("export refused: {refused:?}"),
	}
	assert_eq!(
		canonical_dump_of_actual_tables(&exported).unwrap(),
		canonical_dump_of_actual_tables(&plain_zip).unwrap()
	);
	for (id, account) in &data.accounts {
		assert_eq!(back.accounts[id].name, account.name);
	}
}
