//! WAL-6 and WAL-11.7: what happens to a card's number and PIN.

use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicI64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use chrono::{DateTime, TimeDelta, TimeZone, Utc};
use veritas_domain::{
	CardField, CardKind, CategoryGroup, CategoryMeta, CategoryMetaRow, PinRow, ReadOnlyReason, Row,
	StatementPacketRow,
};
use veritas_providers::{
	CsvExport, ExportOptions, ExportProvider, ExportScope, JsonExport, OfxExport, UtcInstant,
	YnabCsvExport,
};
use veritas_session::wallet::{
	CardDetailsError, CardEdit, CardEnvelope, ChangedPassword, Cost, DetailEdits, FieldEdit,
	NewCard, NewCardBody, Printed, Secret, WalletCommand, new_card_password,
};
use veritas_session::{
	ActualExportChoices, CancelToken, ChangeListener, ChangeSet, Session, SessionOptions,
	SnapshotReason, UndoName, run_backup,
};
use veritas_store::WorkingCopy;

use crate::books::*;
use crate::figures::face;

pub(crate) type NativeSession = Session<WorkingCopy>;

const TODAY: &str = "2027-03-31";
const NUMBER: &str = "6011734925580416";
const PIN: &str = "83519274";
const PASSWORD: &str = "tin lantern, two owls";
const NEXT: &str = "copper kettle";

/// Enough for these tests, which are about what is stored and when. The
/// standard cost has its own test in veritas-vault.
const QUICK: Cost = Cost {
	memory_kib: 64,
	passes: 1,
	lanes: 1,
};

/// A budget whose clock the test moves.
pub(crate) struct Household {
	books: Books,
	seconds: Arc<AtomicI64>,
}

impl std::ops::Deref for Household {
	type Target = Books;
	fn deref(&self) -> &Books {
		&self.books
	}
}

impl std::ops::DerefMut for Household {
	fn deref_mut(&mut self) -> &mut Books {
		&mut self.books
	}
}

fn starting() -> DateTime<Utc> {
	Utc.with_ymd_and_hms(2027, 3, 31, 12, 0, 0).unwrap()
}

fn clocked(seconds: &Arc<AtomicI64>) -> SessionOptions {
	let seconds = seconds.clone();
	SessionOptions {
		clock: Arc::new(move || {
			starting() + chrono::TimeDelta::seconds(seconds.load(Ordering::Relaxed))
		}),
		..SessionOptions::default()
	}
}

/// One gift card at 5,000, nothing saved on it.
pub(crate) fn with_card() -> Household {
	let mut books = household(TODAY);
	books.gift("g", 5_000, "2027-03-01");
	let BooksOn { session, root } = books;
	drop(session);
	let seconds = Arc::new(AtomicI64::new(0));
	let session = NativeSession::open(&root.path().join("budget"), clocked(&seconds)).unwrap();
	Household {
		books: Books { session, root },
		seconds,
	}
}

fn with_saved() -> Household {
	let mut books = with_card();
	// It reads the file, so the log can't be emptied until it ends.
	books.session.wait_for_open_check();
	books.set_password(PASSWORD);
	books.save("g", NUMBER, PIN);
	books
}

fn secret(text: &str) -> Secret {
	Secret::new(text.to_owned())
}

fn save(text: &str) -> FieldEdit {
	FieldEdit::Save(secret(text))
}

impl Household {
	fn dir(&self) -> PathBuf {
		self.root.path().join("budget")
	}

	fn pass(&self, seconds: i64) {
		self.seconds.fetch_add(seconds, Ordering::Relaxed);
	}

	fn set_password(&mut self, password: &str) {
		let new = new_card_password(&secret(password), QUICK).unwrap();
		self.session.set_card_password(new).unwrap();
	}

	fn unlock(&mut self, password: &str) -> Result<(), CardDetailsError> {
		let checked = self
			.session
			.check_card_password()?
			.check(&secret(password))?;
		self.session.unlock_cards(checked)
	}

	fn new_password(&self, old: &str, new: &str) -> Result<ChangedPassword, CardDetailsError> {
		self.session
			.check_card_password()?
			.change(&secret(old), &secret(new), QUICK)
	}

	fn change_password(&mut self, old: &str, new: &str) {
		let changed = self.new_password(old, new).unwrap();
		self.session.change_card_password(changed).unwrap();
	}

	fn edit(&self, id: &str) -> WalletCommand {
		let shown = self.data().cards[&card(id)].clone();
		WalletCommand::EditCard {
			card: card(id),
			edit: CardEdit {
				name: self.data().accounts[&self.acct(id)].name.clone(),
				look: look(),
				expiry: shown.expiry,
				printed: Printed::default(),
				envelope: CardEnvelope::Existing(shown.envelope.unwrap()),
				follows_purchases: shown.follows_purchases,
			},
		}
	}

	fn try_save(
		&mut self,
		id: &str,
		number: FieldEdit,
		pin: FieldEdit,
	) -> Result<ChangeSet, CardDetailsError> {
		let edit = self.edit(id);
		self.session
			.perform_with_details(&edit, DetailEdits { number, pin })
	}

	fn save(&mut self, id: &str, number: &str, pin: &str) {
		self.try_save(id, save(number), save(pin)).unwrap();
	}

	fn number(&mut self, id: &str) -> Result<String, CardDetailsError> {
		self.read(id, CardField::Number)
	}

	fn read(&mut self, id: &str, field: CardField) -> Result<String, CardDetailsError> {
		self.session
			.card_detail(&card(id), field)
			.map(|text| text.expose().to_owned())
	}

	fn saved(&mut self) -> usize {
		self.session.card_details().unwrap().saved.len()
	}

	fn unlocked(&mut self) -> bool {
		self.session.card_details().unwrap().unlocked()
	}

	/// The encrypted rows, read behind the session's back.
	fn sealed(&self) -> Vec<(String, String, Vec<u8>, Vec<u8>)> {
		sealed_in(&self.dir().join("db.sqlite"))
	}

	fn blob(&self, query: &str) -> String {
		rusqlite::Connection::open(self.dir().join("db.sqlite"))
			.unwrap()
			.query_row(&format!("SELECT hex(({query}))"), [], |row| row.get(0))
			.unwrap()
	}

	fn sql(&self, statement: &str) {
		rusqlite::Connection::open(self.dir().join("db.sqlite"))
			.unwrap()
			.execute_batch(statement)
			.unwrap();
	}
}

fn sealed_in(db: &Path) -> Vec<(String, String, Vec<u8>, Vec<u8>)> {
	let conn = rusqlite::Connection::open(db).unwrap();
	let mut statement = conn
		.prepare("SELECT card_id, field, nonce, ciphertext FROM card_secrets ORDER BY 1, 2")
		.unwrap();
	statement
		.query_map([], |row| {
			Ok((row.get(0)?, row.get(1)?, row.get(2)?, row.get(3)?))
		})
		.unwrap()
		.map(Result::unwrap)
		.collect()
}

#[test]
fn a_number_and_pin_are_read_back_only_while_unlocked() {
	let mut books = with_card();
	let state = books.session.card_details().unwrap();
	assert!(!state.has_password && !state.unlocked() && state.saved.is_empty());
	assert!(matches!(
		books.try_save("g", save(NUMBER), FieldEdit::Keep),
		Err(CardDetailsError::NoPassword)
	));

	books.set_password(PASSWORD);
	assert!(books.unlocked(), "a new password leaves them open");
	assert!(matches!(
		books.number("g"),
		Err(CardDetailsError::NothingSaved)
	));
	books.save("g", NUMBER, PIN);
	assert_eq!(books.session.undo_name(), Some(UndoName::EditCard));
	assert_eq!(books.number("g").unwrap(), NUMBER);
	assert_eq!(books.read("g", CardField::Pin).unwrap(), PIN);

	books.session.lock_cards();
	assert!(!books.unlocked());
	assert_eq!(books.saved(), 2, "locked still says what is saved");
	assert!(matches!(books.number("g"), Err(CardDetailsError::Locked)));
	assert!(matches!(
		books.try_save("g", save("1"), FieldEdit::Keep),
		Err(CardDetailsError::Locked)
	));
	assert!(matches!(
		books.unlock("tin lantern, two owl"),
		Err(CardDetailsError::WrongPassword)
	));
	assert!(matches!(
		books.unlock(""),
		Err(CardDetailsError::EmptyPassword | CardDetailsError::WrongPassword)
	));
	assert!(!books.unlocked());
	books.unlock(PASSWORD).unwrap();
	assert_eq!(books.number("g").unwrap(), NUMBER);
}

/// WAL-6.5: no figure depends on the password.
#[test]
fn a_locked_budget_reads_and_works_the_same() {
	let mut books = with_saved();
	let open = (books.page(), books.net_worth(TODAY));
	books.session.lock_cards();
	let _ = books.unlock("wrong");
	assert_eq!((books.page(), books.net_worth(TODAY)), open);
	books.enter("g", "meal", "2027-03-05", -1_000, Some("dining"));
	assert_eq!(books.recorded("meal"), Some(-1_000));
}

#[test]
fn five_minutes_without_use_locks() {
	let mut books = with_saved();
	books.pass(299);
	assert_eq!(books.number("g").unwrap(), NUMBER);
	books.pass(299);
	assert!(
		books.unlocked(),
		"reading one starts the five minutes again"
	);
	books.pass(1);
	books.session.lock_cards_if_idle();
	assert!(!books.unlocked());
	assert!(matches!(books.number("g"), Err(CardDetailsError::Locked)));

	books.unlock(PASSWORD).unwrap();
	books.pass(-3_600);
	assert!(!books.unlocked(), "a clock set back can't keep them open");
}

/// The app sets one timer from this, so the key goes when the five minutes do.
#[test]
fn the_time_they_lock_moves_with_each_use() {
	let mut books = with_saved();
	let locks_in = |books: &mut Household| {
		let now = starting() + TimeDelta::seconds(books.seconds.load(Ordering::Relaxed));
		let at = books.session.card_details().unwrap().locks_at;
		at.map(|at| (at - now).num_seconds())
	};
	assert_eq!(locks_in(&mut books), Some(300));
	books.pass(100);
	assert_eq!(locks_in(&mut books), Some(200), "looking isn't a use");
	let edit = books.edit("g");
	books.session.card_preview(&edit, day(TODAY)).unwrap();
	assert_eq!(locks_in(&mut books), Some(200), "nor is a preview");
	books.number("g").unwrap();
	assert_eq!(locks_in(&mut books), Some(300));
	books.pass(100);
	books.save("g", NUMBER, PIN);
	assert_eq!(locks_in(&mut books), Some(300));
	books.pass(300);
	assert_eq!(locks_in(&mut books), None);
}

#[test]
fn a_damaged_password_says_so_and_erasing_is_the_way_out() {
	const LOOSE: &str = "DROP TABLE card_vault;
		CREATE TABLE card_vault (id, version, salt, memory_kib, passes, lanes, nonce, wrapped_key);
		INSERT INTO card_vault VALUES (1, 1, zeroblob(16), 64, 1, 1, zeroblob(24), zeroblob(48));";
	let set = |what: &str| format!("UPDATE card_vault SET {what};");
	let mut damage: Vec<String> = ["memory_kib", "passes", "lanes"]
		.iter()
		.flat_map(|column| {
			["-1", "0", "4294967295", "4294967297", "9223372036854775807"]
				.map(|cost| set(&format!("{column} = {cost}")))
		})
		.collect();
	damage.extend(
		[
			"version = 0",
			"version = -1",
			"salt = x''",
			"nonce = x'00'",
			"wrapped_key = x'00'",
		]
		.map(set),
	);
	damage.extend(
		[
			"version = 'one'",
			"salt = NULL",
			"memory_kib = 'lots'",
			"passes = 1.5",
			"lanes = x'01'",
			"nonce = 'text'",
			"wrapped_key = 7",
		]
		.map(|what| format!("{LOOSE}{}", set(what))),
	);
	for damage in damage {
		let mut books = with_saved();
		books.sql(&damage);
		books.session.lock_cards();
		assert!(
			matches!(
				books.unlock(PASSWORD),
				Err(CardDetailsError::PasswordDamaged)
			),
			"{damage}"
		);
		assert!(matches!(
			books.new_password(PASSWORD, NEXT),
			Err(CardDetailsError::PasswordDamaged)
		));
		let state = books.session.card_details().unwrap();
		assert!(state.has_password && !state.unlocked(), "{damage}");
		assert_eq!(state.saved.len(), 2);
		assert!(matches!(books.number("g"), Err(CardDetailsError::Locked)));

		books.session.erase_card_details().unwrap();
		assert!(!books.session.card_details().unwrap().has_password);
		books.set_password(NEXT);
		books.save("g", NUMBER, PIN);
		books.session.lock_cards();
		books.unlock(NEXT).unwrap();
		assert_eq!(books.number("g").unwrap(), NUMBER, "{damage}");
	}
}

#[test]
fn a_saved_number_of_the_wrong_type_is_only_a_damaged_number() {
	let mut books = with_saved();
	books.sql(
		"CREATE TABLE loose AS SELECT * FROM card_secrets;
		DROP TABLE card_secrets;
		ALTER TABLE loose RENAME TO card_secrets;
		CREATE UNIQUE INDEX one_each ON card_secrets (card_id, field);
		UPDATE card_secrets SET ciphertext = 'text', nonce = 4 WHERE field = 'number';
		INSERT INTO card_secrets VALUES (7, x'00', x'00', x'00');",
	);
	assert_eq!(books.saved(), 2);
	assert!(matches!(books.number("g"), Err(CardDetailsError::Damaged)));
	assert_eq!(books.read("g", CardField::Pin).unwrap(), PIN);
	books.save("g", NUMBER, PIN);
	assert_eq!(books.number("g").unwrap(), NUMBER);
}

/// The computer went to sleep while the password was being checked.
#[test]
fn locking_during_a_password_check_wins() {
	let mut books = with_saved();
	books.session.lock_cards();
	let check = books.session.check_card_password().unwrap();
	books.session.lock_cards();
	let checked = check.check(&secret(PASSWORD)).unwrap();
	assert!(matches!(
		books.session.unlock_cards(checked),
		Err(CardDetailsError::Locked)
	));
	assert!(!books.unlocked());
	books.unlock(PASSWORD).unwrap();
	assert!(books.unlocked());
}

#[test]
fn putting_away_an_empty_card_with_its_number_erased_deletes_both_once() {
	let mut books = with_card();
	books.set_password(PASSWORD);
	books.stored(CardKind::Gift, "bare", 0, "2027-03-01", GIFT);
	books.save("bare", NUMBER, PIN);
	let saved = books.sealed();
	let away = WalletCommand::PutAway { card: card("bare") };
	books
		.session
		.perform_with_details(&away, DetailEdits::erase())
		.unwrap();
	assert!(!books.data().cards.contains_key(&card("bare")));
	assert_eq!(books.sealed(), []);
	books.session.undo().unwrap();
	assert_eq!(books.sealed(), saved);
}

#[test]
fn closing_restoring_and_reloading_lock() {
	let mut books = with_saved();
	books.session.reload().unwrap();
	assert!(!books.unlocked());

	books.unlock(PASSWORD).unwrap();
	let snapshot = books.session.snapshot(SnapshotReason::BulkEdit).unwrap();
	let id = snapshot.path.file_name().unwrap().to_str().unwrap();
	books.session.restore(id).unwrap();
	assert!(!books.unlocked());
	books.unlock(PASSWORD).unwrap();
	assert_eq!(books.number("g").unwrap(), NUMBER, "a snapshot holds them");

	let (dir, options) = (books.dir(), clocked(&books.seconds));
	let BooksOn { session, root } = books.books;
	drop(session);
	let mut session = NativeSession::open(&dir, options).unwrap();
	assert!(!session.card_details().unwrap().unlocked());
	drop(session);
	drop(root);
}

#[test]
fn each_save_or_erase_is_one_undo_step() {
	let mut books = with_saved();
	let saved = books.sealed();
	books.save("g", "4400", "1");
	let changed = books.sealed();
	books
		.try_save("g", FieldEdit::Keep, FieldEdit::Erase)
		.unwrap();
	assert_eq!(books.saved(), 1);
	assert_eq!(books.number("g").unwrap(), "4400", "the number was kept");

	// Undo needs no password: the bytes are still encrypted.
	books.session.lock_cards();
	let told = books.session.undo().unwrap();
	assert!(
		told.entities
			.contains(&veritas_domain::EntityRef::Card(card("g"))),
		"the card's page hears of it"
	);
	assert_eq!(books.sealed(), changed);
	books.session.undo().unwrap();
	assert_eq!(books.sealed(), saved);
	books.session.undo().unwrap();
	assert_eq!(books.sealed(), []);
	for _ in 0..3 {
		books.session.redo().unwrap();
	}
	assert_eq!(books.sealed(), changed[..1]);
	books.unlock(PASSWORD).unwrap();
	assert_eq!(books.number("g").unwrap(), "4400");
}

#[test]
fn adding_a_card_with_its_number_is_one_step() {
	let mut books = with_card();
	books.set_password(PASSWORD);
	let before = books.data().clone();
	let add = WalletCommand::AddCard(NewCard {
		id: card("new"),
		name: "Coffee card".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::StoredValue {
			kind: CardKind::Gift,
			load: Some(books.load(
				2_000,
				"2027-03-02",
				crate::gift_examples::income("presents"),
			)),
			envelope: CardEnvelope::GiftCards,
			follows_purchases: true,
		},
	});
	let with_number = || DetailEdits {
		number: save(NUMBER),
		pin: FieldEdit::Keep,
	};
	books
		.session
		.perform_with_details(&add, with_number())
		.unwrap();
	assert_eq!(books.number("new").unwrap(), NUMBER);
	assert!(
		books
			.session
			.perform_with_details(&add, with_number())
			.is_err(),
		"a second press"
	);
	assert_eq!(books.saved(), 1);
	books.session.undo().unwrap();
	same(books.data(), &before, "undo");
	assert_eq!(books.saved(), 0);
	books.session.redo().unwrap();
	assert_eq!(books.number("new").unwrap(), NUMBER);
}

#[test]
fn a_refused_save_changes_neither_the_card_nor_its_number() {
	let mut books = with_saved();
	let (data, sealed) = (books.data().clone(), books.sealed());
	let mut edit = books.edit("g");
	if let WalletCommand::EditCard { edit, .. } = &mut edit {
		edit.name = String::new();
	}
	let edits = DetailEdits {
		number: save("1"),
		pin: FieldEdit::Erase,
	};
	assert!(books.session.perform_with_details(&edit, edits).is_err());
	assert!(books.try_save("g", save(""), FieldEdit::Keep).is_err());
	assert_eq!(books.sealed(), sealed);
	assert!(*books.data() == data);
}

#[test]
fn putting_away_keeps_the_number_unless_asked_and_removing_erases_it() {
	let mut books = with_saved();
	books.says("g", "gone", 0);
	books.put_away("g");
	assert_eq!(books.saved(), 2, "GC-7.3: kept");
	assert_eq!(books.number("g").unwrap(), NUMBER);
	books.session.undo().unwrap();
	books
		.session
		.perform_with_details(
			&WalletCommand::PutAway { card: card("g") },
			DetailEdits::erase(),
		)
		.unwrap();
	assert_eq!(books.saved(), 0);
	assert_eq!(books.session.undo_name(), Some(UndoName::PutAwayCard));
	books.session.undo().unwrap();
	assert_eq!(books.saved(), 2, "an erase can be undone while open");
	assert!(books.data().cards[&card("g")].put_away_on.is_none());

	books.run(WalletCommand::AddCard(NewCard {
		id: card("bus"),
		name: "Bay card".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: CardEnvelope::Existing(cat("transit")),
		},
	}));
	let edit = WalletCommand::EditCard {
		card: card("bus"),
		edit: CardEdit {
			name: "Bay card".to_owned(),
			look: look(),
			expiry: None,
			printed: Printed::default(),
			envelope: CardEnvelope::Existing(cat("transit")),
			follows_purchases: false,
		},
	};
	let edits = DetailEdits {
		number: save("77001"),
		pin: FieldEdit::Keep,
	};
	books.session.perform_with_details(&edit, edits).unwrap();
	assert_eq!(books.saved(), 3);
	books.run(WalletCommand::RemoveCard { card: card("bus") });
	assert_eq!(books.saved(), 2, "a card that goes takes its number");
	books.session.undo().unwrap();
	assert_eq!(books.number("bus").unwrap(), "77001");
}

/// WAL-6.1.
#[test]
fn a_credit_or_debit_card_has_nowhere_to_keep_a_number() {
	let mut books = with_card();
	books.set_password(PASSWORD);
	let add = WalletCommand::AddCard(face("debit", CardKind::Debit, CHK));
	let number = || DetailEdits {
		number: save(NUMBER),
		pin: FieldEdit::Keep,
	};
	assert!(books.session.perform_with_details(&add, number()).is_err());
	assert!(!books.data().cards.contains_key(&card("debit")));
	books.run(add);
	let edit = WalletCommand::EditCard {
		card: card("debit"),
		edit: CardEdit {
			name: "Everyday".to_owned(),
			look: look(),
			expiry: None,
			printed: Printed {
				last_four: Some("4821".to_owned()),
				name_on_card: None,
			},
			envelope: CardEnvelope::None,
			follows_purchases: false,
		},
	};
	assert!(books.session.perform_with_details(&edit, number()).is_err());
	assert_eq!(books.saved(), 0);
	let ride = WalletCommand::BringBack { card: card("g") };
	assert!(books.session.perform_with_details(&ride, number()).is_err());
}

#[test]
fn a_password_opens_the_numbers_however_its_accents_were_typed() {
	let mut books = with_card();
	books.set_password("cafe\u{301} lantern");
	books.save("g", NUMBER, PIN);
	for typed in ["caf\u{E9} lantern", "cafe\u{301} lantern"] {
		books.session.lock_cards();
		books.unlock(typed).unwrap();
		assert_eq!(books.number("g").unwrap(), NUMBER);
	}
	books.session.lock_cards();
	assert!(matches!(
		books.unlock("cafe lantern"),
		Err(CardDetailsError::WrongPassword)
	));

	books.change_password("caf\u{E9} lantern", "\u{212B}ngstr\u{F6}m lamp");
	books.session.lock_cards();
	books.unlock("A\u{30A}ngstro\u{308}m lamp").unwrap();
	assert_eq!(books.number("g").unwrap(), NUMBER);

	// Seven characters typed as sixteen.
	assert!(matches!(
		new_card_password(
			&secret(
				"\u{1112}\u{1161}\u{11AB}\u{1100}\u{1173}\u{11AF} \u{1112}\u{1161}\u{11AB}\u{1100}\u{1173}\u{11AF} \u{1100}\u{1161}"
			),
			QUICK
		),
		Err(CardDetailsError::PasswordTooShort)
	));
}

#[test]
fn a_new_password_keeps_the_numbers_and_the_old_one_opens_only_old_copies() {
	let mut books = with_saved();
	let sealed = books.sealed();
	let older = books.session.snapshot(SnapshotReason::BulkEdit).unwrap();
	assert!(matches!(
		books.new_password("wrong", NEXT),
		Err(CardDetailsError::WrongPassword)
	));
	assert!(matches!(
		books.new_password(PASSWORD, ""),
		Err(CardDetailsError::PasswordTooShort)
	));
	let changed = books.new_password(PASSWORD, NEXT).unwrap();
	let late = books.new_password(PASSWORD, "another kettle").unwrap();
	let checked = books
		.session
		.check_card_password()
		.unwrap()
		.check(&secret(PASSWORD))
		.unwrap();
	assert!(
		books
			.session
			.change_card_password(changed)
			.unwrap()
			.everything,
		"the shell hears it has something to save"
	);
	assert!(matches!(
		books.session.change_card_password(late),
		Err(CardDetailsError::PasswordChanged)
	));
	assert_eq!(
		books.number("g").unwrap(),
		NUMBER,
		"they were unlocked before and still are"
	);
	books.session.lock_cards();
	assert!(
		matches!(
			books.session.unlock_cards(checked),
			Err(CardDetailsError::PasswordChanged)
		),
		"a check that finished after the change"
	);
	assert!(matches!(
		books.unlock(PASSWORD),
		Err(CardDetailsError::WrongPassword)
	));
	books.unlock(NEXT).unwrap();
	assert_eq!(books.number("g").unwrap(), NUMBER);
	assert_eq!(books.read("g", CardField::Pin).unwrap(), PIN);
	assert!(
		books
			.sealed()
			.iter()
			.zip(&sealed)
			.all(|(now, then)| (&now.0, &now.1) == (&then.0, &then.1) && now.3 != then.3),
		"every one was encrypted again"
	);

	let id = older.path.file_name().unwrap().to_str().unwrap();
	books.session.restore(id).unwrap();
	books.unlock(PASSWORD).unwrap();
	assert_eq!(books.number("g").unwrap(), NUMBER);
}

/// Someone with the old password and an older copy puts that copy's key back
/// into a newer file.
#[test]
fn an_old_password_and_an_old_copy_open_nothing_in_a_newer_file() {
	let mut books = with_saved();
	books.sql("CREATE TABLE kept AS SELECT * FROM card_vault");
	books.change_password(PASSWORD, NEXT);
	books.gift("h", 100, "2027-03-02");
	books.save("h", "1234", "5678");
	books.session.lock_cards();
	books
		.sql("DELETE FROM card_vault; INSERT INTO card_vault SELECT * FROM kept; DROP TABLE kept;");
	books.unlock(PASSWORD).unwrap();
	for id in ["g", "h"] {
		for field in CardField::ALL {
			assert!(matches!(
				books.read(id, field),
				Err(CardDetailsError::Damaged)
			));
		}
	}
}

#[test]
fn undo_and_redo_still_work_across_a_new_password() {
	let mut books = with_saved();
	books.save("g", "4400", "1");
	books.enter("g", "meal", "2027-03-05", -1_000, Some("dining"));
	books.save("g", "5500", "2");
	books.session.undo().unwrap();
	books.session.lock_cards();
	books.change_password(PASSWORD, NEXT);
	assert!(!books.unlocked(), "a locked budget stays locked");
	books.unlock(NEXT).unwrap();

	assert_eq!(books.number("g").unwrap(), "4400");
	books.session.redo().unwrap();
	assert_eq!(books.number("g").unwrap(), "5500");
	assert!(!books.session.can_redo());
	for (number, meal) in [("4400", Some(-1_000)), ("4400", None), (NUMBER, None)] {
		books.session.undo().unwrap();
		assert_eq!(books.number("g").unwrap(), number);
		assert_eq!(books.recorded("meal"), meal);
	}
	books.session.undo().unwrap();
	assert_eq!(books.sealed(), []);
	assert!(
		!books.session.can_undo(),
		"neither password is a step of its own"
	);
	for _ in 0..4 {
		books.session.redo().unwrap();
	}
	assert_eq!(books.number("g").unwrap(), "5500");
	assert_eq!(books.read("g", CardField::Pin).unwrap(), "2");
	assert_eq!(books.recorded("meal"), Some(-1_000));
}

#[test]
fn a_card_added_before_a_new_password_still_takes_its_number_when_undone() {
	let mut books = with_card();
	books.set_password(PASSWORD);
	let add = WalletCommand::AddCard(NewCard {
		id: card("bus"),
		name: "Bay card".to_owned(),
		look: look(),
		expiry: None,
		body: NewCardBody::Counted {
			envelope: CardEnvelope::Existing(cat("transit")),
		},
	});
	let edits = DetailEdits {
		number: save("77001"),
		pin: FieldEdit::Keep,
	};
	books.session.perform_with_details(&add, edits).unwrap();
	books.change_password(PASSWORD, NEXT);
	books.session.undo().unwrap();
	assert!(!books.data().cards.contains_key(&card("bus")));
	assert_eq!(books.sealed(), []);
	books.session.redo().unwrap();
	assert_eq!(books.number("bus").unwrap(), "77001");
}

#[test]
fn a_new_password_that_fails_partway_leaves_the_old_one_working() {
	let mut books = with_saved();
	books.gift("h", 100, "2027-03-02");
	books.save("h", "1234", "5678");
	let sealed = books.sealed();
	let last = "card_id = 'h' AND field = 'pin'";
	let hold = |table: &str, column: &str, row: &str| {
		let now = books.blob(&format!("SELECT {column} FROM {table} WHERE {row}"));
		(
			format!(
				"ALTER TABLE {table} ADD COLUMN full_disk INTEGER CHECK (NOT ({row}) OR {column} = x'{now}')"
			),
			format!("ALTER TABLE {table} DROP COLUMN full_disk"),
		)
	};
	for (halfway, (breaks, mends)) in [
		("the last number", hold("card_secrets", "ciphertext", last)),
		(
			"the old key going",
			(
				"CREATE TABLE full_disk (vault INTEGER REFERENCES card_vault (id)); INSERT INTO full_disk VALUES (1)"
					.to_owned(),
				"DROP TABLE full_disk".to_owned(),
			),
		),
		("the new key", hold("card_vault", "wrapped_key", "id = 1")),
	] {
		books.sql(&breaks);
		let changed = books.new_password(PASSWORD, NEXT).unwrap();
		assert!(books.session.change_card_password(changed).is_err());
		books.sql(&mends);
		assert_eq!(books.sealed(), sealed, "{halfway}");
		assert_eq!(books.number("h").unwrap(), "1234");
		books.session.lock_cards();
		assert!(matches!(
			books.unlock(NEXT),
			Err(CardDetailsError::WrongPassword)
		));
		books.unlock(PASSWORD).unwrap();
		assert_eq!(books.number("g").unwrap(), NUMBER);
	}
	books.session.undo().unwrap();
	books.session.redo().unwrap();
	assert_eq!(books.sealed(), sealed);
	books.change_password(PASSWORD, NEXT);
	assert_eq!(books.number("h").unwrap(), "1234");
}

#[test]
fn a_damaged_number_does_not_stop_a_new_password() {
	let mut books = with_saved();
	books.sql("UPDATE card_secrets SET ciphertext = zeroblob(80) WHERE field = 'pin'");
	books.change_password(PASSWORD, NEXT);
	assert_eq!(books.number("g").unwrap(), NUMBER);
	assert!(matches!(
		books.read("g", CardField::Pin),
		Err(CardDetailsError::Damaged)
	));
}

const CHANGING_DIR: &str = "VERITAS_WALLET_CHANGING_DIR";

#[test]
#[ignore = "helper process, spawned and killed by the password crash test"]
fn change_the_password_until_killed() {
	let Some(root) = std::env::var_os(CHANGING_DIR) else {
		return;
	};
	let seconds = Arc::new(AtomicI64::new(0));
	let mut session = NativeSession::open(Path::new(&root), clocked(&seconds)).unwrap();
	println!("\nchanging");
	let mut passwords = [PASSWORD, NEXT];
	loop {
		let changed = session
			.check_card_password()
			.unwrap()
			.change(&secret(passwords[0]), &secret(passwords[1]), QUICK)
			.unwrap();
		session.change_card_password(changed).unwrap();
		println!("changed");
		passwords.reverse();
	}
}

#[test]
fn a_crash_while_the_password_changes_leaves_one_password_that_opens_everything() {
	let mut books = with_saved();
	for id in 0..40 {
		let id = format!("card-{id}");
		books.stored(CardKind::Gift, &id, 0, "2027-03-01", GIFT);
		books.save(&id, NUMBER, PIN);
	}
	let Household { books, .. } = books;
	let BooksOn { session, root } = books;
	drop(session);
	let dir = root.path().join("budget");
	let mut opened_by = [0, 0];
	for kill in 0..24_u64 {
		let mut child = std::process::Command::new(std::env::current_exe().unwrap())
			.args([
				"--exact",
				"details::change_the_password_until_killed",
				"--ignored",
				"--nocapture",
				"--test-threads=1",
			])
			.env(CHANGING_DIR, &dir)
			.stdout(std::process::Stdio::piped())
			.stderr(std::process::Stdio::null())
			.spawn()
			.unwrap();
		let mut lines = BufReader::new(child.stdout.take().unwrap()).lines();
		assert!(lines.any(|line| line.unwrap() == "changing"));
		if kill % 2 == 1 {
			assert_eq!(lines.next().unwrap().unwrap(), "changed");
		}
		std::thread::sleep(Duration::from_micros(kill * 1_370));
		child.kill().unwrap();
		child.wait().unwrap();

		let seconds = Arc::new(AtomicI64::new(0));
		let mut session = NativeSession::open(&dir, clocked(&seconds)).unwrap();
		let opens: Vec<usize> = [PASSWORD, NEXT]
			.iter()
			.enumerate()
			.filter_map(|(at, password)| {
				let check = session.check_card_password().unwrap();
				let checked = check.check(&secret(password)).ok()?;
				session.unlock_cards(checked).unwrap();
				Some(at)
			})
			.collect();
		assert_eq!(opens.len(), 1, "kill {kill}");
		opened_by[opens[0]] += 1;
		let saved = session.card_details().unwrap().saved;
		assert_eq!(saved.len(), 82);
		for (card, field) in saved {
			let expected = match field {
				CardField::Number => NUMBER,
				CardField::Pin => PIN,
			};
			assert_eq!(
				session.card_detail(&card, field).unwrap().expose(),
				expected
			);
		}
		if opens[0] == 1 {
			let back = session
				.check_card_password()
				.unwrap()
				.change(&secret(NEXT), &secret(PASSWORD), QUICK)
				.unwrap();
			session.change_card_password(back).unwrap();
		}
	}
	assert!(opened_by.iter().all(|times| *times > 0), "{opened_by:?}");
}

#[test]
fn a_forgotten_password_loses_the_numbers_and_nothing_else() {
	let mut books = with_saved();
	books.save("g", "4400", "1");
	books.enter("g", "meal", "2027-03-05", -1_000, Some("dining"));
	books.session.undo().unwrap();
	books.session.lock_cards();
	let (data, page) = (books.data().clone(), books.page());

	books.session.erase_card_details().unwrap();
	assert!(*books.data() == data);
	assert_eq!(books.page(), page);
	let state = books.session.card_details().unwrap();
	assert!(!state.has_password && !state.unlocked() && state.saved.is_empty());
	assert!(matches!(
		books.session.check_card_password(),
		Err(CardDetailsError::NoPassword)
	));

	// Redo still has the meal. The saves had nothing else in them, so they
	// are no steps any more, and nothing brings back what no one can open.
	books.set_password("a new start");
	books.session.redo().unwrap();
	assert_eq!(books.recorded("meal"), Some(-1_000));
	books.session.undo().unwrap();
	assert!(!books.session.can_undo());
	assert_eq!(books.sealed(), []);
	books.save("g", NUMBER, PIN);
	assert_eq!(books.number("g").unwrap(), NUMBER);
}

#[test]
fn a_number_altered_or_moved_in_the_file_is_not_shown() {
	let mut books = with_saved();
	books.gift("h", 100, "2027-03-02");
	books.save("h", "1234", "5678");
	books.sql(
		"UPDATE card_secrets SET (nonce, ciphertext) = (SELECT nonce, ciphertext FROM card_secrets WHERE card_id = 'h' AND field = 'number') WHERE card_id = 'g' AND field = 'number';
		UPDATE card_secrets SET (nonce, ciphertext) = (SELECT nonce, ciphertext FROM card_secrets WHERE card_id = 'h' AND field = 'number') WHERE card_id = 'h' AND field = 'pin';",
	);
	assert!(matches!(books.number("g"), Err(CardDetailsError::Damaged)));
	assert!(matches!(
		books.read("h", CardField::Pin),
		Err(CardDetailsError::Damaged)
	));
	assert_eq!(books.number("h").unwrap(), "1234");
	assert_eq!(books.read("g", CardField::Pin).unwrap(), PIN);
	books.sql("UPDATE card_secrets SET ciphertext = x'00' WHERE card_id = 'g'");
	assert!(matches!(
		books.read("g", CardField::Pin),
		Err(CardDetailsError::Damaged)
	));
}

#[test]
fn a_read_only_budget_shows_a_number_and_saves_none() {
	let books = with_saved();
	let (dir, mut options) = (books.dir(), clocked(&books.seconds));
	let BooksOn { session, root } = books.books;
	drop(session);
	options.forced_read_only = Some(veritas_domain::ReadOnlyReason::OpenOnAnotherMac);
	let mut session = NativeSession::open(&dir, options).unwrap();
	let checked = session
		.check_card_password()
		.unwrap()
		.check(&secret(PASSWORD))
		.unwrap();
	session.unlock_cards(checked).unwrap();
	let shown = session.card_detail(&card("g"), CardField::Pin).unwrap();
	assert_eq!(shown.expose(), PIN);
	assert!(session.erase_card_details().is_err());
	assert!(
		session
			.set_card_password(new_card_password(&secret(NEXT), QUICK).unwrap())
			.is_err()
	);
	drop(session);
	drop(root);
}

/// Every file under `dir`, and the ones a zip would hide are read from the
/// `origin` table of the budget it was imported into.
pub(crate) fn files(dir: &Path) -> Vec<(PathBuf, Vec<u8>)> {
	let mut found = Vec::new();
	for entry in std::fs::read_dir(dir).unwrap() {
		let path = entry.unwrap().path();
		if path.is_dir() {
			found.extend(files(&path));
		} else {
			let bytes = std::fs::read(&path).unwrap();
			found.push((path, bytes));
		}
	}
	found
}

fn base64(bytes: &[u8]) -> String {
	const LETTERS: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	bytes
		.chunks(3)
		.map(|chunk| {
			let packed = chunk
				.iter()
				.chain(std::iter::repeat(&0))
				.take(3)
				.fold(0usize, |packed, byte| packed << 8 | usize::from(*byte));
			(0..4)
				.map(|place| {
					if place > chunk.len() {
						'='
					} else {
						char::from(LETTERS[packed >> (18 - 6 * place) & 63])
					}
				})
				.collect::<String>()
		})
		.collect()
}

/// The ways `text` could be written down, reversed and encoded included.
fn spellings(text: &str) -> Vec<Vec<u8>> {
	let hex: String = text.bytes().map(|byte| format!("{byte:02x}")).collect();
	let spaced: Vec<String> = text
		.as_bytes()
		.chunks(4)
		.map(|part| String::from_utf8(part.to_vec()).unwrap())
		.collect();
	let number: u64 = text.parse().unwrap();
	vec![
		text.as_bytes().to_vec(),
		text.bytes().rev().collect(),
		text.encode_utf16().flat_map(u16::to_le_bytes).collect(),
		text.encode_utf16().flat_map(u16::to_be_bytes).collect(),
		spaced.join(" ").into_bytes(),
		spaced.join("-").into_bytes(),
		hex.clone().into_bytes(),
		hex.to_uppercase().into_bytes(),
		base64(text.as_bytes()).into_bytes(),
		number.to_be_bytes()[if number > u64::from(u32::MAX) { 0 } else { 4 }..].to_vec(),
	]
}

fn holds(bytes: &[u8], wanted: &[u8]) -> bool {
	bytes.windows(wanted.len()).any(|window| window == wanted)
}

fn assert_no_plain_text(files: &[(PathBuf, Vec<u8>)], what: &str) {
	assert!(!files.is_empty());
	for text in [NUMBER, PIN, PASSWORD] {
		let wanted = if text == PASSWORD {
			vec![
				text.as_bytes().to_vec(),
				base64(text.as_bytes()).into_bytes(),
			]
		} else {
			spellings(text)
		};
		for (path, bytes) in files {
			for spelling in &wanted {
				assert!(!holds(bytes, spelling), "{what}: {}", path.display());
			}
		}
	}
}

fn assert_no_encrypted_text(
	files: &[(PathBuf, Vec<u8>)],
	sealed: &[(String, String, Vec<u8>, Vec<u8>)],
	what: &str,
) {
	assert!(!sealed.is_empty());
	for (_, field, nonce, ciphertext) in sealed {
		for (path, bytes) in files {
			for part in [nonce, ciphertext] {
				assert!(
					!holds(bytes, part) && !holds(bytes, base64(part).as_bytes()),
					"{what}, {field}: {}",
					path.display()
				);
			}
		}
	}
}

fn unzip(zip: &Path, to: &Path) {
	let done = std::process::Command::new("unzip")
		.args([
			"-q".as_ref(),
			zip.as_os_str(),
			"-d".as_ref(),
			to.as_os_str(),
		])
		.status()
		.unwrap();
	assert!(done.success(), "{}", zip.display());
}

/// Every file Veritas writes for someone or something else, for a budget with
/// a note line, a statement packet and pins beside its cards.
pub(crate) fn export_everything(books: &mut Household, to: &Path) {
	std::fs::create_dir_all(to).unwrap();
	books
		.session
		.perform(&|_: &veritas_domain::BudgetData| {
			Ok(vec![
				Row::CategoryMeta(CategoryMetaRow {
					category: cat(GIFT),
					meta: CategoryMeta {
						kind: None,
						tax_bucket: Some("medical".to_owned()),
						archived_on: None,
					},
				}),
				Row::StatementPacket(StatementPacketRow {
					year: 2026,
					content: Some("{\"pages\":[]}".to_owned()),
				}),
				Row::Pin(PinRow {
					pin: "account:g".to_owned(),
					position: Some(0),
				}),
			])
		})
		.unwrap();
	let plain = to.join("actual.zip");
	books.session.export_actual_zip(&plain).unwrap();
	let zip = to.join("actual-with-lines.zip");
	books
		.session
		.export_actual_zip_until(
			&zip,
			&ActualExportChoices {
				note_lines: true,
				..ActualExportChoices::default()
			},
			&CancelToken::default(),
		)
		.unwrap();
	unzip(&plain, &to.join("plain"));
	unzip(&zip, &to.join("with-lines"));
	let unpacked =
		NativeSession::import_actual_zip(&zip, &to.join("unpacked"), options(TODAY)).unwrap();
	let origin = unpacked.actual_origin().unwrap().unwrap();
	let kept = to.join("origin.zip");
	std::fs::write(&kept, &origin).unwrap();
	unzip(&kept, &to.join("origin"));
	assert!(
		files(&to.join("origin"))
			.iter()
			.any(|(_, bytes)| holds(bytes, b"Veritas: tax bucket")),
		"the envelope's note has a line"
	);
	let json = JsonExport
		.export(
			unpacked.data().unwrap(),
			&ExportScope::default(),
			&ExportOptions {
				actual_origin: Some(origin),
				..ExportOptions::default()
			},
		)
		.unwrap();
	std::fs::write(to.join("json-with-origin"), &json.bytes).unwrap();
	drop(unpacked);
	let providers: [(&str, Box<dyn ExportProvider>); 4] = [
		("json", Box::new(JsonExport)),
		("csv", Box::new(CsvExport)),
		("ynab", Box::new(YnabCsvExport { plan: None })),
		(
			"ofx",
			Box::new(OfxExport {
				now: UtcInstant::from_unix_seconds(1_806_494_400),
				today: day(TODAY),
			}),
		),
	];
	for (name, provider) in providers {
		let export = provider
			.export(
				books.data(),
				&ExportScope::default(),
				&ExportOptions::default(),
			)
			.unwrap();
		std::fs::write(to.join(name), &export.bytes).unwrap();
		std::fs::write(to.join(format!("{name}.losses")), format!("{export:?}")).unwrap();
	}
}

pub(crate) fn back_up(books: &mut Household, to: &Path) {
	std::fs::create_dir_all(to).unwrap();
	books.session.set_backup_folder(Some(to.to_path_buf()));
	let day = starting().date_naive();
	let result = run_backup(books.session.start_backup(day, "Test Mac").unwrap());
	assert_eq!(result.problem, None);
	assert!(result.document.is_some() && result.actual.is_some());
	books.session.record_backup(result);
}

/// Keeps everything the session said out loud.
#[derive(Default)]
struct Heard(Mutex<String>);

impl ChangeListener for Heard {
	fn changed(&self, changes: &ChangeSet) {
		self.0.lock().unwrap().push_str(&format!("{changes:?}"));
	}
}

/// WAL-11.7, before and after an erase.
#[test]
fn no_file_holds_a_number_or_pin_and_no_export_holds_even_the_encrypted_bytes() {
	let mut books = with_card();
	let heard = Arc::new(Heard::default());
	books.session.subscribe(heard.clone());
	books.set_password(PASSWORD);
	books.save("g", NUMBER, PIN);
	let _ = books.unlock("wrong");
	assert_eq!(books.number("g").unwrap(), NUMBER);
	let sealed = books.sealed();
	assert_eq!(sealed.len(), 2);

	let out = books.root.path().join("out");
	let (exports, backups) = (out.join("exports"), out.join("backups"));
	export_everything(&mut books, &exports);
	back_up(&mut books, &backups);
	books.session.snapshot(SnapshotReason::BulkEdit).unwrap();
	let document = out.join("Household.veritas");
	books.session.write_document(&document, "Test Mac").unwrap();

	let everything = files(books.root.path());
	assert!(everything.len() > 12, "{}", everything.len());
	assert_no_plain_text(&everything, "saved");
	assert_no_encrypted_text(&files(&exports), &sealed, "an export");
	assert_eq!(sealed_in(&document), sealed, "the document keeps them");

	// The steps undo and redo hold, everything the budget has loaded, and
	// what subscribers were told.
	let state = books.session.card_details().unwrap();
	let said = format!(
		"{:?} {:?} {:?} {:?} {}",
		books.data(),
		books.page(),
		books.session.undo_name(),
		state,
		heard.0.lock().unwrap(),
	);
	assert_no_plain_text(&[(PathBuf::from("memory"), said.into_bytes())], "said");

	books
		.try_save("g", FieldEdit::Erase, FieldEdit::Erase)
		.unwrap();
	assert_eq!(books.saved(), 0);
	let working: Vec<_> = files(&books.dir())
		.into_iter()
		.filter(|(path, _)| {
			path.file_name()
				.is_some_and(|name| name.to_string_lossy().starts_with("db.sqlite"))
		})
		.collect();
	assert_no_encrypted_text(&working, &sealed, "the working copy after an erase");
	let after = out.join("after");
	std::fs::create_dir(&after).unwrap();
	books
		.session
		.write_document(&after.join("Household.veritas"), "Test Mac")
		.unwrap();
	export_everything(&mut books, &after.join("exports"));
	assert_no_encrypted_text(&files(&after), &sealed, "written after an erase");
	assert_no_plain_text(&files(books.root.path()), "erased");
}

/// A long read keeps the log from being emptied. It is emptied once the read
/// is over.
#[test]
fn an_erase_while_something_reads_is_cleared_out_of_the_log_afterwards() {
	let mut books = with_saved();
	let sealed = books.sealed();
	let reader = rusqlite::Connection::open(books.dir().join("db.sqlite")).unwrap();
	reader
		.execute_batch("BEGIN; SELECT count(*) FROM card_secrets;")
		.unwrap();
	let started = std::time::Instant::now();
	books
		.try_save("g", FieldEdit::Erase, FieldEdit::Erase)
		.unwrap();
	books.session.poll();
	assert!(
		started.elapsed() < Duration::from_secs(4),
		"it doesn't wait for the reader"
	);
	assert_eq!(books.saved(), 0);
	reader.execute_batch("COMMIT").unwrap();
	drop(reader);
	books.session.poll();
	let working: Vec<_> = files(&books.dir())
		.into_iter()
		.filter(|(path, _)| !path.to_string_lossy().contains("snapshots"))
		.collect();
	assert_no_encrypted_text(&working, &sealed, "after the reader left");
}

/// A crash before the log could be emptied leaves the encrypted bytes in it.
/// They go the next time the budget is refreshed, and never from one that is
/// open read-only.
#[test]
fn encrypted_bytes_a_crash_left_in_the_log_go_after_the_next_open() {
	let mut books = with_saved();
	let sealed = books.sealed();
	let reader = rusqlite::Connection::open(books.dir().join("db.sqlite")).unwrap();
	reader
		.execute_batch("BEGIN; SELECT count(*) FROM card_secrets;")
		.unwrap();
	books
		.try_save("g", FieldEdit::Erase, FieldEdit::Erase)
		.unwrap();
	let working = |dir: &Path| -> Vec<_> {
		files(dir)
			.into_iter()
			.filter(|(path, _)| !path.to_string_lossy().contains("snapshots"))
			.collect()
	};
	let left_in = |dir: &Path| {
		working(dir)
			.iter()
			.any(|(_, bytes)| sealed.iter().any(|(_, _, _, text)| holds(bytes, text)))
	};
	let crashed = books.root.path().join("crashed");
	std::fs::create_dir(&crashed).unwrap();
	for file in ["db.sqlite", "db.sqlite-wal", "metadata.json"] {
		std::fs::copy(books.dir().join(file), crashed.join(file)).unwrap();
	}
	assert!(left_in(&crashed), "the log still has them");

	let seconds = Arc::new(AtomicI64::new(0));
	let looking = SessionOptions {
		forced_read_only: Some(ReadOnlyReason::OpenOnAnotherMac),
		..clocked(&seconds)
	};
	let mut session = NativeSession::open(&crashed, looking).unwrap();
	session.wait_for_open_check();
	session.poll();
	drop(session);
	assert!(left_in(&crashed), "opened read-only, nothing is written");

	let mut session = NativeSession::open(&crashed, clocked(&seconds)).unwrap();
	session.wait_for_open_check();
	session.poll();
	assert!(!left_in(&crashed));
}

/// An Actual file has nowhere to keep a number, so it refuses one.
#[test]
fn a_budget_kept_in_actuals_own_file_takes_no_password() {
	let root = crate::support::TempDir::new("wallet-actual");
	let books = household(TODAY);
	let zip = root.path().join("actual.zip");
	let mut native = books.session;
	native.export_actual_zip(&zip).unwrap();
	let mut session = Session::<veritas_actual::Store>::import_actual_zip(
		&zip,
		&root.path().join("budget"),
		options(TODAY),
	)
	.unwrap();
	let new = new_card_password(&secret(PASSWORD), QUICK).unwrap();
	assert!(session.set_card_password(new).is_err());
	assert!(!session.card_details().unwrap().has_password);
	session
		.perform(&|_: &veritas_domain::BudgetData| {
			Ok(vec![Row::CategoryGroup(CategoryGroup {
				id: veritas_domain::CategoryGroupId::new("still-works"),
				name: "Still works".to_owned(),
				is_income: false,
				hidden: false,
				sort_order: 9.0,
				tombstone: false,
			})])
		})
		.unwrap();
}

#[test]
fn the_store_refuses_a_password_or_number_worked_out_against_an_older_file() {
	let books = with_saved();
	let db = books.dir().join("db.sqlite");
	let BooksOn { session, root } = books.books;
	drop(session);
	let mut copy = WorkingCopy::open(&db).unwrap();
	let vault = copy.card_vault().unwrap().unwrap();
	let mut other = vault.clone();
	other.salt.reverse();
	assert!(copy.replace_card_vault(None, &other, &[]).is_err());
	assert!(copy.replace_card_vault(Some(&other), &other, &[]).is_err());
	assert_eq!(copy.card_vault().unwrap(), Some(vault));
	let stale = veritas_domain::SecretChange {
		card: card("g"),
		field: CardField::Pin,
		before: None,
		after: None,
	};
	let mut writing = veritas_domain::Store::begin(&mut copy).unwrap();
	assert!(veritas_domain::StoreTransaction::apply_secret(&mut writing, &stale).is_err());
	drop(writing);
	drop(copy);
	drop(root);
}
