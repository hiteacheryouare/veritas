#![allow(clippy::unwrap_used, clippy::panic)]

use veritas_vault::{Cost, DataKey, Header, Sealed, Secret, VaultError, change_password, create};

/// The least argon2 takes, so a test that isn't about the cost doesn't pay it.
const CHEAP: Cost = Cost {
	memory_kib: 8,
	passes: 1,
	lanes: 1,
};

fn secret(text: &str) -> Secret {
	Secret::new(text.to_owned())
}

fn vault() -> (Header, DataKey) {
	create(&secret("garden kettle seven"), CHEAP).unwrap()
}

/// `Secret` and `DataKey` have no `Debug` on purpose, so `unwrap_err` can't
/// be used on them.
fn refused<T>(result: Result<T, VaultError>) -> VaultError {
	match result {
		Ok(_) => panic!("it opened"),
		Err(error) => error,
	}
}

#[test]
fn what_is_sealed_opens_again_with_the_password() {
	let (header, key) = vault();
	let sealed = key
		.seal("card", "number", &secret("6006 4900 1234"))
		.unwrap();
	drop(key);
	let key = header.open(&secret("garden kettle seven")).unwrap();
	assert_eq!(
		key.open("card", "number", &sealed).unwrap().expose(),
		"6006 4900 1234"
	);
}

#[test]
fn the_standard_cost_works_and_is_within_what_a_file_may_ask() {
	let password = secret("garden kettle seven");
	let (header, _) = create(&password, Cost::STANDARD).unwrap();
	assert!(header.open(&password).is_ok());
}

#[test]
fn a_wrong_password_opens_nothing() {
	let (header, _) = vault();
	for wrong in [
		"Garden kettle seven",
		"garden kettle seven ",
		"x",
		"garden kettle seven\0",
	] {
		assert_eq!(
			refused(header.open(&secret(wrong))),
			VaultError::WrongPassword
		);
	}
	assert_eq!(refused(header.open(&secret(""))), VaultError::EmptyPassword);
	assert_eq!(
		refused(create(&secret(""), CHEAP)),
		VaultError::EmptyPassword
	);
}

#[test]
fn one_password_makes_two_vaults_that_share_nothing() {
	let (first, first_key) = vault();
	let (second, second_key) = vault();
	assert_ne!(first.salt, second.salt);
	assert_ne!(first.wrapped_key, second.wrapped_key);
	let sealed = first_key.seal("card", "pin", &secret("4821")).unwrap();
	assert_eq!(
		refused(second_key.open("card", "pin", &sealed)),
		VaultError::Damaged
	);
}

#[test]
fn sealing_the_same_text_twice_looks_different() {
	let (_, key) = vault();
	let first = key.seal("card", "pin", &secret("4821")).unwrap();
	let second = key.seal("card", "pin", &secret("4821")).unwrap();
	assert_ne!(first.nonce, second.nonce);
	assert_ne!(first.ciphertext, second.ciphertext);
}

#[test]
fn a_field_moved_to_another_card_or_field_is_noticed() {
	let (_, key) = vault();
	let sealed = key.seal("card-a", "pin", &secret("4821")).unwrap();
	for (card, field) in [
		("card-b", "pin"),
		("card-a", "number"),
		("card-ap", "in"),
		("card-", "apin"),
		("", "card-apin"),
	] {
		assert_eq!(
			refused(key.open(card, field, &sealed)),
			VaultError::Damaged,
			"{card} {field}"
		);
	}
}

#[test]
fn any_changed_byte_is_noticed() {
	let (header, key) = vault();
	let password = secret("garden kettle seven");
	let sealed = key.seal("card", "pin", &secret("4821")).unwrap();
	for index in 0..sealed.ciphertext.len() {
		let mut changed = sealed.clone();
		changed.ciphertext[index] ^= 1;
		assert_eq!(
			refused(key.open("card", "pin", &changed)),
			VaultError::Damaged
		);
	}
	for index in 0..sealed.nonce.len() {
		let mut changed = sealed.clone();
		changed.nonce[index] ^= 1;
		assert_eq!(
			refused(key.open("card", "pin", &changed)),
			VaultError::Damaged
		);
	}
	let changes: [fn(&mut Header); 4] = [
		|header| header.salt[0] ^= 1,
		|header| header.nonce[0] ^= 1,
		|header| header.wrapped_key[40] ^= 1,
		|header| header.cost.passes = 2,
	];
	for change in changes {
		let mut changed = header.clone();
		change(&mut changed);
		assert_eq!(refused(changed.open(&password)), VaultError::WrongPassword);
	}
}

#[test]
fn a_cut_or_stretched_record_is_refused_and_never_panics() {
	let (header, key) = vault();
	let password = secret("garden kettle seven");
	let sealed = key.seal("card", "pin", &secret("4821")).unwrap();
	for length in 0..sealed.ciphertext.len() {
		let cut = Sealed {
			ciphertext: sealed.ciphertext[..length].to_vec(),
			..sealed.clone()
		};
		assert_eq!(refused(key.open("card", "pin", &cut)), VaultError::Damaged);
	}
	for length in [0, 23, 25] {
		let odd = Sealed {
			nonce: vec![7; length],
			..sealed.clone()
		};
		assert_eq!(refused(key.open("card", "pin", &odd)), VaultError::Damaged);
	}
	let changes: [fn(&mut Header); 5] = [
		|header| header.salt.clear(),
		|header| header.salt.push(1),
		|header| header.nonce.truncate(12),
		|header| header.wrapped_key.clear(),
		|header| header.wrapped_key.push(0),
	];
	for change in changes {
		let mut changed = header.clone();
		change(&mut changed);
		assert_eq!(refused(changed.open(&password)), VaultError::Damaged);
	}
}

#[test]
fn a_crafted_file_cannot_ask_for_all_the_memory_or_time() {
	let (header, _) = vault();
	for cost in [
		Cost {
			memory_kib: u32::MAX,
			..CHEAP
		},
		Cost {
			memory_kib: 1024 * 1024 + 1,
			..CHEAP
		},
		Cost {
			passes: 17,
			..CHEAP
		},
		Cost { lanes: 5, ..CHEAP },
		Cost {
			memory_kib: 0,
			..CHEAP
		},
		Cost { passes: 0, ..CHEAP },
		Cost { lanes: 0, ..CHEAP },
	] {
		let crafted = Header {
			cost,
			..header.clone()
		};
		assert_eq!(
			refused(crafted.open(&secret("garden kettle seven"))),
			VaultError::Damaged,
			"{cost:?}"
		);
	}
	let newer = Header {
		version: 2,
		..header
	};
	assert_eq!(
		refused(newer.open(&secret("garden kettle seven"))),
		VaultError::Unsupported
	);
}

#[test]
fn a_new_password_opens_the_old_fields_and_the_old_one_no_longer_does() {
	let (header, key) = vault();
	let sealed = key.seal("card", "number", &secret("6006490012")).unwrap();
	let old = secret("garden kettle seven");
	let new = secret("lamp orchard nine");
	assert_eq!(
		refused(change_password(&header, &new, &old, CHEAP)),
		VaultError::WrongPassword
	);
	let changed = change_password(&header, &old, &new, CHEAP).unwrap();
	assert_ne!(changed.salt, header.salt);
	assert_eq!(refused(changed.open(&old)), VaultError::WrongPassword);
	let key = changed.open(&new).unwrap();
	assert_eq!(
		key.open("card", "number", &sealed).unwrap().expose(),
		"6006490012"
	);
}

#[test]
fn the_ciphertext_does_not_say_how_long_the_text_is() {
	let (_, key) = vault();
	let lengths: Vec<usize> = ["1", "4821", "48213377", "6006 4900 1234 5678 901"]
		.iter()
		.map(|text| {
			key.seal("card", "number", &secret(text))
				.unwrap()
				.ciphertext
				.len()
		})
		.collect();
	assert!(
		lengths.iter().all(|length| *length == lengths[0]),
		"{lengths:?}"
	);
}

#[test]
fn text_of_any_kind_and_length_up_to_the_limit_comes_back_exactly() {
	let (_, key) = vault();
	for text in [
		String::new(),
		"0042".to_owned(),
		"\u{5361}\u{756A}\u{53F7} 12\0 34".to_owned(),
		"9".repeat(59),
		"9".repeat(60),
		"9".repeat(61),
		"9".repeat(1024),
	] {
		let sealed = key.seal("card", "number", &secret(&text)).unwrap();
		assert_eq!(key.open("card", "number", &sealed).unwrap().expose(), text);
	}
	assert_eq!(
		key.seal("card", "number", &secret(&"9".repeat(1025))),
		Err(VaultError::TooLong)
	);
}

/// Bytes an earlier build wrote. If this fails, budgets already saved no
/// longer open: raise the version instead of changing what these say.
#[test]
fn a_vault_from_an_earlier_build_still_opens() {
	let hex = |text: &str| -> Vec<u8> {
		(0..text.len())
			.step_by(2)
			.map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap())
			.collect()
	};
	let header = Header {
		version: 1,
		salt: hex("0ae18fd9dec61e762deddcc1dd3c0efb"),
		cost: Cost {
			memory_kib: 1024,
			passes: 2,
			lanes: 1,
		},
		nonce: hex("7fb30b86bdfa840079cd5ad08361d306bd7ce37003b0a123"),
		wrapped_key: hex(
			"f238dab64189ca9d9caa98db2fa4ed67c46ed5252b02b19b6984a1610fd4376609adfc4aeadbc7142914fc43d580c7e5",
		),
	};
	let sealed = Sealed {
		nonce: hex("49463450fac3585403b416e66fd3414b58b3c7adbd0cc1af"),
		ciphertext: hex(
			"82fd35373d8ee67c3124c5a7b142e901b208b30bf19f246678c471795d868041192aace5a0a0a31a9b4ad555fe64e43e6a23877771546703c109cf23ff2edf4b0c540fd25ef884ae11e10933764e03a6",
		),
	};
	let key = header.open(&secret("garden kettle seven")).unwrap();
	assert_eq!(
		key.open("card-1", "number", &sealed).unwrap().expose(),
		"6006 4900 1234"
	);
}
