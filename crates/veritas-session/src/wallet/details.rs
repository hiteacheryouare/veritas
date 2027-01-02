//! Card numbers and PINs (docs/finance/wallet.md WAL-6). Working out a
//! password's key takes long enough to notice, so it happens on a
//! [`PasswordCheck`] or [`new_card_password`] that holds no part of the
//! budget, and the session then takes the result if nothing changed meanwhile.

use std::collections::{BTreeSet, HashMap};

use chrono::{DateTime, TimeDelta, Utc};
use unicode_normalization::UnicodeNormalization;
use veritas_domain::{
	BudgetData, CardField, CardId, CardVault, CoreError, SealedField, SecretChange,
	count_characters,
};
use veritas_vault::{Cost, DataKey, Header, Sealed, Secret, VaultError};

use super::cards::{NewCard, NewCardBody, find};
use super::command::WalletCommand;
use super::words;
use crate::bus::{ChangeSet, Undo};
use crate::session::{Backend, Session};

/// WAL-6: how long after a number or PIN was last used they lock again.
pub const LOCKS_AFTER: TimeDelta = TimeDelta::minutes(5);

/// WAL-6.5b, counted by [`count_characters`]. Only a password being set or
/// changed is held to it, so one that is already there always unlocks.
pub const SHORTEST_PASSWORD: usize = 8;

#[derive(Debug)]
pub enum CardDetailsError {
	/// Ask for the password.
	Locked,
	/// The budget has no password yet. Ask for a new one.
	NoPassword,
	WrongPassword,
	/// The password was set, changed or erased while this one was checked.
	PasswordChanged,
	/// Nothing is saved there.
	NothingSaved,
	/// A saved number or PIN was altered or came from another card.
	Damaged,
	/// What the password is checked against was altered, so no password can
	/// work. Only erasing the numbers gets past it.
	PasswordDamaged,
	EmptyPassword,
	/// A new password under [`SHORTEST_PASSWORD`] characters.
	PasswordTooShort,
	TooLong,
	/// Encrypted by a newer Veritas.
	Unsupported,
	/// The system had no memory or random numbers to give.
	System,
	Budget(CoreError),
}

impl From<CoreError> for CardDetailsError {
	fn from(error: CoreError) -> Self {
		CardDetailsError::Budget(error)
	}
}

impl From<VaultError> for CardDetailsError {
	fn from(error: VaultError) -> Self {
		match error {
			VaultError::WrongPassword => CardDetailsError::WrongPassword,
			VaultError::Damaged => CardDetailsError::Damaged,
			VaultError::Unsupported => CardDetailsError::Unsupported,
			VaultError::EmptyPassword => CardDetailsError::EmptyPassword,
			VaultError::TooLong => CardDetailsError::TooLong,
			VaultError::OutOfMemory | VaultError::NoRandomness => CardDetailsError::System,
		}
	}
}

/// The budget's key while its numbers are unlocked.
pub struct OpenKey {
	key: DataKey,
	last_used: DateTime<Utc>,
}

impl OpenKey {
	fn locks_at(&self) -> DateTime<Utc> {
		self.last_used + LOCKS_AFTER
	}
}

/// A new password and the vault it makes, for [`Session::set_card_password`].
pub struct NewCardPassword {
	vault: CardVault,
	key: DataKey,
}

pub fn new_card_password(
	password: &Secret,
	cost: Cost,
) -> Result<NewCardPassword, CardDetailsError> {
	let password = composed(password);
	check_length(&password)?;
	let (header, key) = veritas_vault::create(&password, cost)?;
	Ok(NewCardPassword {
		vault: stored(header),
		key,
	})
}

/// What a password is checked against, taken from a budget so that checking
/// needs nothing else from it.
pub struct PasswordCheck {
	vault: CardVault,
	locks: u64,
}

pub struct CheckedPassword {
	against: CardVault,
	key: DataKey,
	locks: u64,
}

pub struct ChangedPassword {
	from: CardVault,
	from_key: DataKey,
	to: NewCardPassword,
}

impl PasswordCheck {
	pub fn check(self, password: &Secret) -> Result<CheckedPassword, CardDetailsError> {
		let key = open_vault(&self.vault, password)?;
		Ok(CheckedPassword {
			against: self.vault,
			key,
			locks: self.locks,
		})
	}

	/// A new password and key, for [`Session::change_card_password`] to move
	/// the numbers to.
	pub fn change(
		self,
		old: &Secret,
		new: &Secret,
		cost: Cost,
	) -> Result<ChangedPassword, CardDetailsError> {
		check_length(&composed(new))?;
		Ok(ChangedPassword {
			from_key: open_vault(&self.vault, old)?,
			from: self.vault,
			to: new_card_password(new, cost)?,
		})
	}
}

/// "é" can be typed as one character or two. Either has to open what the
/// other locked, so every password is used in normalization form C.
fn composed(password: &Secret) -> Secret {
	let typed = password.expose();
	// Quirk: a string that outgrows its space leaves a copy nothing wipes, and
	// this form is never more than three times as long.
	let mut text = String::with_capacity(typed.len() * 3);
	text.extend(typed.nfc());
	Secret::new(text)
}

fn check_length(password: &Secret) -> Result<(), CardDetailsError> {
	if count_characters(password.expose()) < SHORTEST_PASSWORD {
		return Err(CardDetailsError::PasswordTooShort);
	}
	Ok(())
}

fn open_vault(vault: &CardVault, password: &Secret) -> Result<DataKey, CardDetailsError> {
	header(vault)
		.open(&composed(password))
		.map_err(|error| match error {
			VaultError::Damaged => CardDetailsError::PasswordDamaged,
			other => other.into(),
		})
}

/// What each encrypted number and PIN became under a new key. An undo step
/// has to hold the very bytes the budget does, so each is encrypted once.
#[derive(Default)]
struct Resealed(HashMap<(CardId, CardField, SealedField), SealedField>);

impl Resealed {
	/// One the old key doesn't open was damaged before the change, and stays
	/// as it is.
	fn add(
		&mut self,
		changed: &ChangedPassword,
		at: &SecretChange,
		sealed: &SealedField,
	) -> Result<(), CardDetailsError> {
		let place = (at.card.clone(), at.field, sealed.clone());
		if self.0.contains_key(&place) {
			return Ok(());
		}
		let text = match open(&changed.from_key, &at.card, at.field, sealed) {
			Ok(text) => text,
			Err(VaultError::Damaged) => return Ok(()),
			Err(other) => return Err(other.into()),
		};
		let again = seal(&changed.to.key, &at.card, at.field, &text)?;
		self.0.insert(place, again);
		Ok(())
	}

	fn of(&self, at: &SecretChange, sealed: Option<&SealedField>) -> Option<SealedField> {
		let sealed = sealed?;
		let place = (at.card.clone(), at.field, sealed.clone());
		Some(self.0.get(&place).unwrap_or(sealed).clone())
	}
}

fn seal(
	key: &DataKey,
	card: &CardId,
	field: CardField,
	text: &Secret,
) -> Result<SealedField, VaultError> {
	let sealed = key.seal(card.as_str(), field.stored(), text)?;
	Ok(SealedField {
		nonce: sealed.nonce,
		ciphertext: sealed.ciphertext,
	})
}

fn open(
	key: &DataKey,
	card: &CardId,
	field: CardField,
	sealed: &SealedField,
) -> Result<Secret, VaultError> {
	key.open(
		card.as_str(),
		field.stored(),
		&Sealed {
			nonce: sealed.nonce.clone(),
			ciphertext: sealed.ciphertext.clone(),
		},
	)
}

/// What to do with one of a card's fields while the card is saved.
#[derive(Default)]
pub enum FieldEdit {
	#[default]
	Keep,
	Save(Secret),
	Erase,
}

/// A gift or transit card's number and PIN, as its form leaves them.
#[derive(Default)]
pub struct DetailEdits {
	pub number: FieldEdit,
	pub pin: FieldEdit,
}

impl DetailEdits {
	pub fn erase() -> Self {
		DetailEdits {
			number: FieldEdit::Erase,
			pin: FieldEdit::Erase,
		}
	}

	fn by_field(self) -> impl Iterator<Item = (CardField, FieldEdit)> {
		CardField::ALL.into_iter().zip([self.number, self.pin])
	}
}

/// What the Wallet shows about numbers and PINs without opening one.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CardDetailsState {
	pub has_password: bool,
	/// When the numbers lock if none is used before then. `None` while they
	/// are locked.
	pub locks_at: Option<DateTime<Utc>>,
	pub saved: BTreeSet<(CardId, CardField)>,
}

impl CardDetailsState {
	pub fn unlocked(&self) -> bool {
		self.locks_at.is_some()
	}
}

impl<B: Backend> Session<B> {
	pub fn card_details(&mut self) -> Result<CardDetailsState, CoreError> {
		self.lock_cards_if_idle();
		let store = self.backend()?;
		Ok(CardDetailsState {
			has_password: store.card_vault()?.is_some(),
			locks_at: self.card_key.as_ref().map(OpenKey::locks_at),
			saved: store.saved_card_fields()?,
		})
	}

	/// The first password a budget's numbers are encrypted under. It leaves
	/// them unlocked, and isn't an undo step: undoing it would leave numbers
	/// nothing can open.
	pub fn set_card_password(
		&mut self,
		new: NewCardPassword,
	) -> Result<ChangeSet, CardDetailsError> {
		self.ensure_writer()?;
		if self.backend()?.card_vault()?.is_some() {
			return Err(CardDetailsError::PasswordChanged);
		}
		self.backend_mut()?
			.replace_card_vault(None, &new.vault, &[])?;
		self.keep_key(new.key);
		Ok(self.announce_write())
	}

	pub fn check_card_password(&self) -> Result<PasswordCheck, CardDetailsError> {
		let vault = self
			.backend()?
			.card_vault()?
			.ok_or(CardDetailsError::NoPassword)?;
		Ok(PasswordCheck {
			vault,
			locks: self.card_locks,
		})
	}

	/// Refused when the numbers were locked while the password was checked, so
	/// a computer that went to sleep meanwhile doesn't wake up with them open.
	pub fn unlock_cards(&mut self, checked: CheckedPassword) -> Result<(), CardDetailsError> {
		if self.backend()?.card_vault()?.as_ref() != Some(&checked.against) {
			return Err(CardDetailsError::PasswordChanged);
		}
		if self.card_locks != checked.locks {
			return Err(CardDetailsError::Locked);
		}
		self.keep_key(checked.key);
		Ok(())
	}

	/// Encrypts every number and PIN again under a new key, the ones undo can
	/// bring back included, and replaces the password in the same transaction.
	/// The old password still opens older copies of the budget and nothing
	/// saved after this. Outside undo, for the reason in
	/// [`Session::set_card_password`].
	pub fn change_card_password(
		&mut self,
		changed: ChangedPassword,
	) -> Result<ChangeSet, CardDetailsError> {
		self.ensure_writer()?;
		if self.backend()?.card_vault()?.as_ref() != Some(&changed.from) {
			return Err(CardDetailsError::PasswordChanged);
		}
		let mut stored = Vec::new();
		for (card, field) in self.backend()?.saved_card_fields()? {
			let before = self.backend()?.card_secret(&card, field)?;
			stored.push(SecretChange {
				card,
				field,
				after: before.clone(),
				before,
			});
		}
		let mut resealed = Resealed::default();
		for change in stored.iter().chain(self.bus_mut()?.secrets()) {
			for sealed in change.before.iter().chain(&change.after) {
				resealed.add(&changed, change, sealed)?;
			}
		}
		for change in &mut stored {
			change.after = resealed.of(change, change.after.as_ref());
		}
		self.backend_mut()?
			.replace_card_vault(Some(&changed.from), &changed.to.vault, &stored)?;
		for change in self.bus_mut()?.secrets_mut() {
			change.before = resealed.of(change, change.before.as_ref());
			change.after = resealed.of(change, change.after.as_ref());
		}
		if let Some(open) = &mut self.card_key {
			open.key = changed.to.key;
		}
		self.erased_card_vault();
		Ok(self.announce_write())
	}

	/// For a forgotten password: every number and PIN goes, and the password
	/// with them. No figure changes (WAL-6.5), and undo can't bring them back,
	/// because nothing could open them.
	pub fn erase_card_details(&mut self) -> Result<ChangeSet, CoreError> {
		self.ensure_writer()?;
		self.lock_cards();
		self.backend_mut()?.erase_card_vault()?;
		self.bus_mut()?.forget_secrets();
		self.erased_card_vault();
		Ok(self.announce_write())
	}

	/// Locks the numbers now: the person asked, the computer is going to
	/// sleep, or its screen locked or went to another user. Closing or reloading the budget does it too.
	pub fn lock_cards(&mut self) {
		self.card_key = None;
		self.card_locks += 1;
	}

	/// The shell calls this on a timer as well, so the key doesn't stay in
	/// memory because nobody asked for anything. A clock set back locks too.
	pub fn lock_cards_if_idle(&mut self) {
		let now = self.now();
		if self
			.card_key
			.as_ref()
			.is_some_and(|open| now < open.last_used || now >= open.locks_at())
		{
			self.lock_cards();
		}
	}

	/// One number or PIN, for showing or copying.
	pub fn card_detail(
		&mut self,
		card: &CardId,
		field: CardField,
	) -> Result<Secret, CardDetailsError> {
		let sealed = self
			.backend()?
			.card_secret(card, field)?
			.ok_or(CardDetailsError::NothingSaved)?;
		let key = self.use_card_key()?;
		Ok(open(key, card, field, &sealed)?)
	}

	/// Runs `command` and saves or erases the card's number and PIN with it,
	/// as one undo step. Only saving needs them unlocked.
	pub fn perform_with_details(
		&mut self,
		command: &WalletCommand,
		edits: DetailEdits,
	) -> Result<ChangeSet, CardDetailsError> {
		self.poll();
		self.bus_mut()?.ensure_writable()?;
		let mut secrets = Vec::new();
		for (field, edit) in edits.by_field() {
			let text = match edit {
				FieldEdit::Keep => continue,
				FieldEdit::Save(text) => Some(text),
				FieldEdit::Erase => None,
			};
			let card = holder(command, self.data()?, text.is_some())?;
			let before = self.backend()?.card_secret(card, field)?;
			let after = match text {
				Some(text) if text.is_empty() => {
					return Err(super::cards::invalid(words::DETAIL_EMPTY).into());
				}
				Some(text) => Some(seal(self.use_card_key()?, card, field, &text)?),
				None => None,
			};
			if before.is_some() || after.is_some() {
				secrets.push(SecretChange {
					card: card.clone(),
					field,
					before,
					after,
				});
			}
		}
		Ok(self.perform_as(command, Undo::Step(None), secrets)?)
	}

	fn keep_key(&mut self, key: DataKey) {
		self.card_key = Some(OpenKey {
			key,
			last_used: self.now(),
		});
	}

	fn use_card_key(&mut self) -> Result<&DataKey, CardDetailsError> {
		self.lock_cards_if_idle();
		if self.card_key.is_none() && self.backend()?.card_vault()?.is_none() {
			return Err(CardDetailsError::NoPassword);
		}
		let now = self.now();
		let open = self.card_key.as_mut().ok_or(CardDetailsError::Locked)?;
		open.last_used = now;
		Ok(&open.key)
	}
}

/// The gift or transit card `command` saves or puts away. WAL-6.1: a credit
/// or debit card has nowhere to keep a number.
fn holder<'a>(
	command: &'a WalletCommand,
	data: &BudgetData,
	saving: bool,
) -> Result<&'a CardId, CoreError> {
	let refused = || super::cards::invalid(words::NOT_FOR_THIS_KIND);
	let card = match command {
		WalletCommand::AddCard(NewCard { id, body, .. }) => {
			return match body {
				NewCardBody::Face { .. } => Err(refused()),
				_ => Ok(id),
			};
		}
		WalletCommand::EditCard { card, .. } => card,
		WalletCommand::PutAway { card } if !saving => card,
		_ => return Err(refused()),
	};
	if find(data, card)?.kind.is_face() {
		return Err(refused());
	}
	Ok(card)
}

fn header(vault: &CardVault) -> Header {
	Header {
		version: vault.version,
		salt: vault.salt.clone(),
		cost: Cost {
			memory_kib: vault.memory_kib,
			passes: vault.passes,
			lanes: vault.lanes,
		},
		nonce: vault.nonce.clone(),
		wrapped_key: vault.wrapped_key.clone(),
	}
}

fn stored(header: Header) -> CardVault {
	CardVault {
		version: header.version,
		salt: header.salt,
		memory_kib: header.cost.memory_kib,
		passes: header.cost.passes,
		lanes: header.cost.lanes,
		nonce: header.nonce,
		wrapped_key: header.wrapped_key,
	}
}
