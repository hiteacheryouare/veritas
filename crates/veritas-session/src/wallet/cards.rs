//! What a person does to a card: add, edit, order, put away, bring back,
//! remove, and switch how a transit card counts.

use std::collections::BTreeSet;

use veritas_domain::{
	Account, AccountId, AccountKind, AccountLabel, AccountMetaRow, BudgetData, Card, CardExpiry,
	CardId, CardKind, CardPictureProblem, CardRow, CategoryId, CategoryKind, CivilDate, CoreError,
	DEFAULT_CARD_DESIGN, Money, NewAccount, NewAccountKind, Row, SplitRole, TransactionId,
	clean_card_picture, is_last_four, looks_like_a_card_number, name_key,
};
use veritas_engine::{BudgetEditor, Envelope, EnvelopeSheet};

use super::faces;
use super::money::{self, Load};
use super::page::BudgetMoved;
use super::set_asides::{is_usable, live, usable_envelope};
use super::words;
use crate::accounts::{self, live_account};
use crate::categories::{self, shove};
use crate::transactions::alive;
use crate::writes::{applied, rows as writes_rows};

/// How a card looks. A picture replaces the design and is cleaned before it is
/// stored. `Debug` never prints a picture's bytes.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct CardLook {
	pub design: String,
	pub colorway: u32,
	pub picture: Option<Vec<u8>>,
}

impl std::fmt::Debug for CardLook {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		f.debug_struct("CardLook")
			.field("design", &self.design)
			.field("colorway", &self.colorway)
			.field("has_picture", &self.picture.is_some())
			.finish()
	}
}

/// What a credit or debit card keeps of the real one. `Debug` never prints it.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct Printed {
	pub last_four: Option<String>,
	pub name_on_card: Option<String>,
}

impl std::fmt::Debug for Printed {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		f.debug_struct("Printed")
			.field("has_last_four", &self.last_four.is_some())
			.field("has_name_on_card", &self.name_on_card.is_some())
			.finish()
	}
}

/// Where a gift or transit card's budget waits (GC-2.1).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CardEnvelope {
	/// "Leave it in To Budget."
	None,
	Existing(CategoryId),
	/// The shared "Gift cards" envelope, made when there is none.
	GiftCards,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NewCard {
	/// Chosen by the form, so a second press of its button is refused.
	pub id: CardId,
	pub name: String,
	pub look: CardLook,
	pub expiry: Option<CardExpiry>,
	pub body: NewCardBody,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NewCardBody {
	/// A gift card, or a transit card whose balance is tracked: a new account.
	StoredValue {
		kind: CardKind,
		/// Nothing on it yet when `None`.
		load: Option<Load>,
		envelope: CardEnvelope,
		follows_purchases: bool,
	},
	/// WAL-5.3: an account that is already there becomes the card. Its name
	/// stays.
	ExistingAccount {
		kind: CardKind,
		account: AccountId,
		envelope: CardEnvelope,
		follows_purchases: bool,
	},
	/// TR-2: a transit card counted when it's loaded, with its usual envelope.
	Counted { envelope: CardEnvelope },
	Face {
		kind: CardKind,
		account: AccountId,
		printed: Printed,
	},
}

/// Everything the edit form holds. What a card's kind doesn't have is left
/// empty, and is refused otherwise.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardEdit {
	pub name: String,
	pub look: CardLook,
	pub expiry: Option<CardExpiry>,
	pub printed: Printed,
	pub envelope: CardEnvelope,
	pub follows_purchases: bool,
}

/// The one live card `id` names, a credit account's own face included.
pub(crate) fn find(data: &BudgetData, id: &CardId) -> Result<Card, CoreError> {
	data.cards
		.get(id)
		.filter(|card| data.card_applies(card))
		.cloned()
		.or_else(|| faces::derived(data).into_iter().find(|card| card.id == *id))
		.ok_or_else(|| CoreError::Invalid(words::NO_CARD.to_owned()))
}

/// The card and its account, for something only a gift or tracked transit
/// card does.
pub(crate) fn stored_value<'a>(
	data: &'a BudgetData,
	id: &CardId,
) -> Result<(Card, &'a Account), CoreError> {
	let card = find(data, id)?;
	match &card.account {
		Some(account) if !card.kind.is_face() => {
			let account = live_account(data, account)?;
			Ok((card, account))
		}
		_ => Err(invalid(words::NOT_FOR_THIS_KIND)),
	}
}

pub(crate) fn invalid(text: &str) -> CoreError {
	CoreError::Invalid(text.to_owned())
}

pub(crate) fn add(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	new: &NewCard,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	if data.cards.contains_key(&new.id) {
		return Err(invalid(words::ALREADY_SAVED));
	}
	let kind = match &new.body {
		NewCardBody::StoredValue { kind, .. } | NewCardBody::ExistingAccount { kind, .. }
			if !kind.is_face() =>
		{
			*kind
		}
		NewCardBody::Counted { .. } => CardKind::Transit,
		NewCardBody::Face { kind, .. } if kind.is_face() => *kind,
		_ => return Err(invalid(words::NOT_FOR_THIS_KIND)),
	};
	let mut card = Card {
		id: new.id.clone(),
		kind,
		account: None,
		name: None,
		design: design(&new.look),
		colorway: new.look.colorway,
		picture: picture(&new.look)?,
		expiry: new.expiry,
		sort_order: 0.0,
		envelope: None,
		follows_purchases: true,
		last_four: None,
		name_on_card: None,
		put_away_on: None,
	};
	let mut rows = Vec::new();
	match &new.body {
		NewCardBody::StoredValue {
			load,
			envelope,
			follows_purchases,
			..
		} => {
			let name = card_name(&new.name)?;
			let (envelope_rows, envelope) = chosen_envelope(data, envelope)?;
			rows.extend(envelope_rows);
			card.envelope = envelope;
			card.follows_purchases = *follows_purchases;
			let with_envelope = applied(data, &rows);
			let opening = load.as_ref().filter(|load| load.is_opening());
			let (account_rows, account) =
				new_account(&with_envelope, &name, opening, sheet.today(), now_ms)?;
			rows.extend(account_rows);
			card.account = Some(account);
			if let Some(load) = load.as_ref().filter(|load| !load.is_opening()) {
				let with_account = applied(data, &rows);
				rows.extend(money::load_rows(
					&with_account,
					sheet,
					&card,
					load,
					None,
					now_ms,
				)?);
			}
		}
		NewCardBody::ExistingAccount {
			account,
			envelope,
			follows_purchases,
			..
		} => {
			let account = live_account(data, account)?;
			check_can_hold_value(data, account)?;
			card_name(&account.name)?;
			let (envelope_rows, envelope) = chosen_envelope(data, envelope)?;
			rows.extend(envelope_rows);
			card.envelope = envelope;
			card.follows_purchases = *follows_purchases;
			card.account = Some(account.id.clone());
			rows.extend(pin(data, &account.id, AccountKind::Asset));
		}
		NewCardBody::Counted { envelope } => {
			card.name = Some(card_name(&new.name)?);
			let (envelope_rows, envelope) = chosen_envelope(data, envelope)?;
			rows.extend(envelope_rows);
			card.envelope = envelope;
		}
		NewCardBody::Face {
			account, printed, ..
		} => {
			card.name = Some(card_name(&new.name)?);
			let account = live_account(data, account)?;
			check_can_have_face(data, account, kind)?;
			card.account = Some(account.id.clone());
			card.last_four = four_digits(printed.last_four.as_deref())?;
			card.name_on_card = text(printed.name_on_card.as_deref())?;
			let side = match kind {
				CardKind::Credit => AccountKind::Liability,
				_ => AccountKind::Asset,
			};
			// The account's own face was only drawn until now, and a second
			// card doesn't take its place.
			rows.extend(
				faces::derived(data)
					.into_iter()
					.filter(|face| face.account == card.account)
					.map(card_row),
			);
			rows.extend(pin(data, &account.id, side));
		}
	}
	let with_rows = applied(data, &rows);
	card.sort_order = faces::ordered(&with_rows, kind)
		.last()
		.map_or(0.0, |last| last.sort_order)
		+ faces::BETWEEN;
	rows.push(card_row(card));
	Ok(rows)
}

pub(crate) fn edit(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	id: &CardId,
	edit: &CardEdit,
) -> Result<Vec<Row>, CoreError> {
	let card = find(data, id)?;
	let face = card.kind.is_face();
	if face && (edit.envelope != CardEnvelope::None) || !face && edit.printed != Printed::default()
	{
		return Err(invalid(words::NOT_FOR_THIS_KIND));
	}
	let name = card_name(&edit.name)?;
	let mut rows = Vec::new();
	let mut after = Card {
		design: design(&edit.look),
		colorway: edit.look.colorway,
		picture: picture(&edit.look)?,
		expiry: edit.expiry,
		last_four: four_digits(edit.printed.last_four.as_deref())?,
		name_on_card: text(edit.printed.name_on_card.as_deref())?,
		..card.clone()
	};
	match &card.account {
		Some(account) if !face => {
			if live_account(data, account)?.name != name {
				rows.extend(accounts::rename_account(data, account, &name)?);
			}
		}
		_ => after.name = Some(name),
	}
	if !face {
		let (envelope_rows, envelope) = match &edit.envelope {
			// An envelope since hidden or archived is kept when the form
			// leaves it alone.
			CardEnvelope::Existing(id) if is_its_envelope(data, &card, Some(id)) => {
				(Vec::new(), card.envelope.clone())
			}
			chosen => chosen_envelope(data, chosen)?,
		};
		rows.extend(envelope_rows);
		after.envelope = envelope;
		after.follows_purchases = edit.follows_purchases;
		if after.envelope != card.envelope {
			let with_envelope = applied(data, &rows);
			rows.extend(move_with_envelope(
				&with_envelope,
				sheet,
				&card,
				after.envelope.as_ref(),
			)?);
		}
	}
	if after != card || !data.cards.contains_key(id) {
		rows.push(card_row(after));
	}
	Ok(rows)
}

pub(crate) fn restyle(
	data: &BudgetData,
	id: &CardId,
	look: &CardLook,
) -> Result<Vec<Row>, CoreError> {
	let card = find(data, id)?;
	Ok(vec![card_row(Card {
		design: design(look),
		colorway: look.colorway,
		picture: picture(look)?,
		..card
	})])
}

/// Puts a card before `before`, or last, among the cards of its kind.
pub(crate) fn reorder(
	data: &BudgetData,
	id: &CardId,
	before: Option<&CardId>,
) -> Result<Vec<Row>, CoreError> {
	let card = find(data, id)?;
	let mut peers: Vec<Card> = faces::ordered(data, card.kind);
	peers.retain(|peer| peer.id != *id);
	if before.is_some_and(|before| !peers.iter().any(|peer| peer.id == *before)) {
		return Err(invalid(words::NO_CARD));
	}
	let orders: Vec<(CardId, f64)> = peers
		.iter()
		.map(|peer| (peer.id.clone(), peer.sort_order))
		.collect();
	let (shoved, order) = shove(&orders, before);
	for (id, order) in shoved {
		if let Some(peer) = peers.iter_mut().find(|peer| peer.id == *id) {
			peer.sort_order = order;
		}
	}
	peers.push(Card {
		sort_order: order,
		..card
	});
	// A face that was only drawn gets its row here, so its place is kept.
	Ok(peers
		.into_iter()
		.filter(|peer| data.cards.get(&peer.id) != Some(peer))
		.map(card_row)
		.collect())
}

/// GC-7.2: Actual's close, at 0 both across all rows and as of today. A card
/// with no rows is deleted instead, as Actual does (GC-7.6).
pub(crate) fn put_away(
	data: &BudgetData,
	id: &CardId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (card, account) = stored_value(data, id)?;
	if account.closed {
		return Err(invalid(words::ALREADY_PUT_AWAY));
	}
	if !has_rows(data, &account.id) {
		return Ok(deleted(&card, account));
	}
	if !at_zero(data, &account.id, today)? {
		return Err(invalid(words::PUT_AWAY_NOT_ZERO));
	}
	Ok(vec![
		Row::Account(Account {
			closed: true,
			..account.clone()
		}),
		card_row(Card {
			put_away_on: Some(today),
			..card
		}),
	])
}

pub(crate) fn bring_back(data: &BudgetData, id: &CardId) -> Result<Vec<Row>, CoreError> {
	let (card, account) = stored_value(data, id)?;
	if !account.closed {
		return Err(invalid(words::NOT_PUT_AWAY));
	}
	let mut rows = vec![Row::Account(Account {
		closed: false,
		..account.clone()
	})];
	if card.put_away_on.is_some() {
		rows.push(card_row(Card {
			put_away_on: None,
			..card
		}));
	}
	Ok(rows)
}

/// Takes a card out of the Wallet: a face, a counted transit card, or a gift
/// or transit card with no rows, whose account goes with it.
pub(crate) fn remove(data: &BudgetData, id: &CardId) -> Result<Vec<Row>, CoreError> {
	let card = find(data, id)?;
	let Some(account) = &card.account else {
		return Ok(vec![gone(&card)]);
	};
	if card.kind.is_face() {
		if faces::is_last_on_credit_account(data, &card) {
			return Err(invalid(words::LAST_CREDIT_FACE));
		}
		return Ok(vec![gone(&card)]);
	}
	let account = live_account(data, account)?;
	if has_rows(data, &account.id) {
		return Err(invalid(words::HAS_HISTORY));
	}
	Ok(deleted(&card, account))
}

/// The credit and debit cards on an account that is deleted go with it.
pub(crate) fn without_faces(data: &BudgetData, account: &AccountId) -> Vec<Row> {
	data.cards
		.values()
		.filter(|card| card.kind.is_face() && card.account.as_ref() == Some(account))
		.map(gone)
		.collect()
}

/// TR-3.5, to tracking: an account opens at 0, and what the card says is taken
/// back out of spending, because it was counted when it was loaded.
#[expect(clippy::too_many_arguments, reason = "one form's fields and the clock")]
pub(crate) fn start_tracking(
	data: &BudgetData,
	id: &CardId,
	says: Money,
	envelope: &CardEnvelope,
	follows_purchases: bool,
	category: Option<&CategoryId>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let card = find(data, id)?;
	if card.kind != CardKind::Transit || card.account.is_some() {
		return Err(invalid(words::NOT_FOR_THIS_KIND));
	}
	let (mut rows, envelope) = chosen_envelope(data, envelope)?;
	let with_envelope = applied(data, &rows);
	let name = card_name(card.name.as_deref().unwrap_or_default())?;
	let (account_rows, account) = new_account(&with_envelope, &name, None, today, now_ms)?;
	rows.extend(account_rows);
	rows.push(card_row(Card {
		account: Some(account),
		name: None,
		envelope,
		follows_purchases,
		..card
	}));
	let tracked = applied(data, &rows);
	rows.extend(money::update_balance(
		&tracked,
		id,
		None,
		says,
		Money::ZERO,
		category,
		today,
		now_ms,
	)?);
	Ok(rows)
}

/// TR-3.5, to counting when loaded: what was left is spent, and the account
/// closes. The card stays without one.
pub(crate) fn stop_tracking(
	data: &BudgetData,
	id: &CardId,
	row: &TransactionId,
	seen: Money,
	category: Option<&CategoryId>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let (card, account) = stored_value(data, id)?;
	if card.kind != CardKind::Transit || account.closed {
		return Err(invalid(words::NOT_FOR_THIS_KIND));
	}
	let mut rows = money::update_balance(
		data,
		id,
		Some(row),
		Money::ZERO,
		seen,
		category,
		today,
		now_ms,
	)?;
	let after = applied(data, &rows);
	let open = live_account(&after, &account.id)?;
	if !has_rows(&after, &account.id) {
		rows.push(Row::Account(Account {
			tombstone: true,
			..open.clone()
		}));
	} else if at_zero(&after, &account.id, today)? {
		rows.push(Row::Account(Account {
			closed: true,
			..open.clone()
		}));
	} else {
		return Err(invalid(words::FUTURE_ROWS));
	}
	rows.push(card_row(Card {
		name: Some(account.name.clone()),
		account: None,
		..card
	}));
	Ok(rows)
}

/// GC-2.8: what `card` holds that its old envelope, or To Budget, can give.
/// `None` when nothing would move.
pub fn envelope_change(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	id: &CardId,
	envelope: Option<&CategoryId>,
) -> Result<Option<BudgetMoved>, CoreError> {
	envelope_move(data, sheet, &find(data, id)?, envelope)
}

/// Whether this is the card's own envelope, by the id it was saved with or the
/// one that took its history (GC-2.6, Deleted envelopes).
fn is_its_envelope(data: &BudgetData, card: &Card, envelope: Option<&CategoryId>) -> bool {
	let saved = card.envelope.as_ref();
	envelope == saved
		|| envelope.is_some() && envelope == saved.and_then(|id| live(data, id)).as_ref()
}

fn envelope_move(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	card: &Card,
	envelope: Option<&CategoryId>,
) -> Result<Option<BudgetMoved>, CoreError> {
	let Some(account) = card
		.account
		.as_ref()
		.filter(|_| !is_its_envelope(data, card, envelope))
	else {
		return Ok(None);
	};
	let month = sheet.today().year_month();
	let available = |category: &CategoryId| {
		sheet
			.category(month, category)
			.map_or(Money::ZERO, |cell| cell.balance)
	};
	let place =
		|envelope: Option<CategoryId>| envelope.map_or(Envelope::ToBudget, Envelope::Category);
	let after = Card {
		envelope: envelope.cloned(),
		..card.clone()
	};
	// A hidden or archived envelope still gives up what it holds.
	let from = place(
		card.envelope
			.as_ref()
			.and_then(|envelope| live(data, envelope))
			.filter(|envelope| is_usable(data, envelope) || available(envelope) > Money::ZERO),
	);
	let to = place(usable_envelope(data, &after));
	if from == to {
		return Ok(None);
	}
	let held = match &from {
		Envelope::Category(category) => available(category),
		Envelope::ToBudget => Money::from_minor(BudgetEditor::new(data, sheet).to_budget(month)),
	};
	let amount = money::balance_on(data, account, sheet.today())?
		.min(accounts::balances(data, account)?.total)
		.min(held)
		.max(Money::ZERO);
	Ok((amount != Money::ZERO).then_some(BudgetMoved {
		month,
		from,
		to,
		amount,
	}))
}

fn move_with_envelope(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	card: &Card,
	envelope: Option<&CategoryId>,
) -> Result<Vec<Row>, CoreError> {
	let Some(BudgetMoved {
		month,
		from,
		to,
		amount,
	}) = envelope_move(data, sheet, card, envelope)?
	else {
		return Ok(Vec::new());
	};
	let editor = BudgetEditor::new(data, sheet);
	let writes = match (&from, &to) {
		(Envelope::Category(from), to) => editor.move_budget(month, amount, from, to)?,
		(Envelope::ToBudget, Envelope::Category(to)) => {
			editor.fund_from_to_budget(month, amount, to)?
		}
		(Envelope::ToBudget, Envelope::ToBudget) => return Ok(Vec::new()),
	};
	Ok(writes_rows(data, &writes))
}

/// Which envelope "Gift cards" means now (GC-2.1).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GiftCardsEnvelope {
	Found(CategoryId),
	Missing,
	Several(Vec<CategoryId>),
}

pub fn gift_cards_envelope(data: &BudgetData) -> GiftCardsEnvelope {
	let wanted = name_key(words::GIFT_CARDS);
	let found: Vec<CategoryId> = data
		.categories
		.values()
		.filter(|category| name_key(&category.name) == wanted)
		.filter(|category| is_pickable(data, &category.id))
		.map(|category| category.id.clone())
		.collect();
	match found.as_slice() {
		[] => GiftCardsEnvelope::Missing,
		[one] => GiftCardsEnvelope::Found(one.clone()),
		_ => GiftCardsEnvelope::Several(found),
	}
}

/// GC-2.1: any live, visible envelope that isn't income.
pub fn is_pickable(data: &BudgetData, id: &CategoryId) -> bool {
	data.categories
		.get(id)
		.is_some_and(|category| !category.tombstone && !category.is_income)
		&& data.category_kind(id) != CategoryKind::Income
		&& is_usable(data, id)
}

/// WAL-9's open question: the group a new "Gift cards" envelope goes in. One
/// with a hidden or archived envelope of that name can't take another.
fn gift_cards_group(data: &BudgetData) -> Option<&veritas_domain::CategoryGroupId> {
	data.category_groups
		.values()
		.filter(|group| !group.tombstone && !group.is_income && !group.hidden)
		.filter(|group| {
			!group
				.name
				.trim()
				.eq_ignore_ascii_case(crate::goals::GOALS_GROUP)
		})
		.filter(|group| {
			categories::ensure_free_name(data, &group.id, words::GIFT_CARDS, None).is_ok()
		})
		.min_by(|a, b| {
			a.sort_order
				.total_cmp(&b.sort_order)
				.then_with(|| a.id.cmp(&b.id))
		})
		.map(|group| &group.id)
}

fn chosen_envelope(
	data: &BudgetData,
	envelope: &CardEnvelope,
) -> Result<(Vec<Row>, Option<CategoryId>), CoreError> {
	match envelope {
		CardEnvelope::None => Ok((Vec::new(), None)),
		CardEnvelope::Existing(id) if is_pickable(data, id) => Ok((Vec::new(), Some(id.clone()))),
		CardEnvelope::Existing(_) => Err(invalid(words::PICK_ENVELOPE)),
		CardEnvelope::GiftCards => match gift_cards_envelope(data) {
			GiftCardsEnvelope::Found(id) => Ok((Vec::new(), Some(id))),
			GiftCardsEnvelope::Several(_) => Err(invalid(words::PICK_GIFT_CARDS)),
			GiftCardsEnvelope::Missing => {
				let group = gift_cards_group(data).ok_or_else(|| invalid(words::NO_GROUP))?;
				let (rows, id) = categories::create_category(data, group, words::GIFT_CARDS)?;
				Ok((rows, Some(id)))
			}
		},
	}
}

fn new_account(
	data: &BudgetData,
	name: &str,
	opening: Option<&Load>,
	today: CivilDate,
	now_ms: f64,
) -> Result<(Vec<Row>, AccountId), CoreError> {
	let amount = opening.map_or(Money::ZERO, |load| load.amount);
	if amount < Money::ZERO {
		return Err(invalid(words::BELOW_ZERO));
	}
	let new = NewAccount {
		name: name.to_owned(),
		kind: NewAccountKind::Cash,
		starting_balance: crate::transactions::storable(amount)?,
		loan: None,
	};
	let on = opening.map_or(today, |load| load.date);
	let (mut rows, id) = accounts::create_account(data, &new, on, now_ms)?;
	for row in &mut rows {
		// WAL-5.2: its card is what it is, not an account label.
		if let Row::AccountMeta(row) = row {
			row.meta.label = None;
		}
	}
	Ok((rows, id))
}

/// WAL-5.3.
fn check_can_hold_value(data: &BudgetData, account: &Account) -> Result<(), CoreError> {
	let fits = !account.off_budget
		&& !account.closed
		&& data.stored_value_card(&account.id).is_none()
		&& !faces::has_loan_details(data, &account.id)
		&& !crate::valuations::has_valuations(data, &account.id)
		&& faces::on(data, &account.id).is_empty()
		&& accounts::balances(data, &account.id)?.total >= Money::ZERO;
	fits.then_some(())
		.ok_or_else(|| invalid(words::CANT_BE_STORED_VALUE))
}

/// Whether [`NewCardBody::ExistingAccount`] would take this account, for the
/// menu that offers it.
pub fn can_hold_value(data: &BudgetData, account: &AccountId) -> bool {
	live_account(data, account)
		.and_then(|account| check_can_hold_value(data, account))
		.is_ok()
}

/// WAL-1.3a: an account's side is what its label or its pinned kind says.
fn sides(data: &BudgetData, account: &AccountId) -> Vec<AccountKind> {
	let Some(meta) = data.account_meta.get(account) else {
		return Vec::new();
	};
	let label = meta.label.as_deref().and_then(AccountLabel::from_code);
	meta.kind
		.into_iter()
		.chain(label.map(AccountLabel::kind))
		.collect()
}

/// Whether an account can go on having a face of this kind (WAL-1.3).
fn suits_face(data: &BudgetData, account: &Account, kind: CardKind) -> bool {
	let sides = sides(data, &account.id);
	let on_its_side = match kind {
		CardKind::Credit => !account.off_budget && !sides.contains(&AccountKind::Asset),
		_ => !sides.contains(&AccountKind::Liability),
	};
	on_its_side && !faces::has_loan_details(data, &account.id)
}

/// A credit or debit card taken off an account that changed into one it can't
/// be on.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RemovedFace {
	pub card: CardId,
	pub kind: CardKind,
	pub name: Option<String>,
	pub account: AccountId,
}

/// WAL-1.3b: the account wins, so `rows` take with them each face its account
/// could have before and can't after. One a file brought in that way stays,
/// because Veritas shows what the file says.
pub(crate) fn faces_left_behind(data: &BudgetData, rows: &[Row]) -> (Vec<Row>, Vec<RemovedFace>) {
	let changed: BTreeSet<&AccountId> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Account(account) => Some(&account.id),
			Row::AccountMeta(row) => Some(&row.account),
			_ => None,
		})
		.collect();
	let at_risk: Vec<(&Card, &AccountId)> = data
		.cards
		.values()
		.filter(|card| card.kind.is_face())
		.filter_map(|card| Some((card, card.account.as_ref()?)))
		.filter(|(_, account)| changed.contains(account))
		.collect();
	if at_risk.is_empty() {
		return Default::default();
	}
	let after = applied(data, rows);
	let suits = |data: &BudgetData, account: &AccountId, kind: CardKind| {
		data.accounts
			.get(account)
			.is_some_and(|account| suits_face(data, account, kind))
	};
	at_risk
		.into_iter()
		.filter(|(card, account)| {
			after.cards.contains_key(&card.id)
				&& suits(data, account, card.kind)
				&& !suits(&after, account, card.kind)
		})
		.map(|(card, account)| {
			let removed = RemovedFace {
				card: card.id.clone(),
				kind: card.kind,
				name: card.name.clone(),
				account: account.clone(),
			};
			(gone(card), removed)
		})
		.unzip()
}

fn check_can_have_face(
	data: &BudgetData,
	account: &Account,
	kind: CardKind,
) -> Result<(), CoreError> {
	let others = faces::on(data, &account.id);
	let fits = !account.closed
		&& data.stored_value_card(&account.id).is_none()
		&& suits_face(data, account, kind)
		&& !crate::valuations::has_valuations(data, &account.id)
		&& others.iter().all(|face| face.kind == kind);
	let no_side = sides(data, &account.id).is_empty();
	let balance = accounts::balances(data, &account.id)?.total;
	match kind {
		CardKind::Credit => (fits && (!no_side || balance <= Money::ZERO))
			.then_some(())
			.ok_or_else(|| invalid(words::CANT_BE_CREDIT)),
		_ => (fits && (!no_side || !account.off_budget || balance >= Money::ZERO))
			.then_some(())
			.ok_or_else(|| invalid(words::CANT_BE_DEBIT)),
	}
}

/// Whether a credit or debit card can be added to this account, for the
/// form's account list.
pub fn can_have_face(data: &BudgetData, account: &AccountId, kind: CardKind) -> bool {
	kind.is_face()
		&& live_account(data, account)
			.and_then(|account| check_can_have_face(data, account, kind))
			.is_ok()
}

fn pin(data: &BudgetData, account: &AccountId, kind: AccountKind) -> Option<Row> {
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	(meta.kind != Some(kind)).then(|| {
		Row::AccountMeta(AccountMetaRow {
			account: account.clone(),
			meta: veritas_domain::AccountMeta {
				kind: Some(kind),
				..meta
			},
		})
	})
}

fn design(look: &CardLook) -> String {
	match look.design.trim() {
		"" => DEFAULT_CARD_DESIGN.to_owned(),
		design => design.to_owned(),
	}
}

fn picture(look: &CardLook) -> Result<Option<Vec<u8>>, CoreError> {
	look.picture
		.as_deref()
		.map(clean_card_picture)
		.transpose()
		.map_err(|problem| {
			invalid(match problem {
				CardPictureProblem::NotAJpeg => words::PICTURE_NOT_READ,
				CardPictureProblem::TooManyBytes | CardPictureProblem::TooManyPixels => {
					words::PICTURE_TOO_BIG
				}
			})
		})
}

/// WAL-6.6. The error never repeats what was typed.
pub(crate) fn card_name(text: &str) -> Result<String, CoreError> {
	let name = text.trim();
	if name.is_empty() {
		return Err(invalid(words::NAME_NEEDED));
	}
	if looks_like_a_card_number(name) {
		return Err(invalid(words::NAME_HAS_NUMBER));
	}
	Ok(name.to_owned())
}

fn text(value: Option<&str>) -> Result<Option<String>, CoreError> {
	let Some(value) = value.map(str::trim).filter(|value| !value.is_empty()) else {
		return Ok(None);
	};
	if looks_like_a_card_number(value) {
		return Err(invalid(words::NAME_HAS_NUMBER));
	}
	Ok(Some(value.to_owned()))
}

fn four_digits(value: Option<&str>) -> Result<Option<String>, CoreError> {
	match value.map(str::trim).filter(|value| !value.is_empty()) {
		None => Ok(None),
		Some(value) if is_last_four(value) => Ok(Some(value.to_owned())),
		Some(_) => Err(invalid(words::FOUR_DIGITS)),
	}
}

pub(crate) fn has_rows(data: &BudgetData, account: &AccountId) -> bool {
	data.transactions
		.values()
		.any(|row| row.account == *account && alive(data, row))
}

/// GC-7.6: a gift or transit card with no rows is deleted, its account too.
pub(crate) fn goes_with_its_account(data: &BudgetData, id: &CardId) -> bool {
	stored_value(data, id).is_ok_and(|(_, account)| !has_rows(data, &account.id))
}

/// GC-7.1: 0 across every row, and 0 as of today.
pub(crate) fn at_zero(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let all = Money::checked_sum(
		data.transactions
			.values()
			.filter(|row| {
				row.account == *account && row.split != SplitRole::Parent && alive(data, row)
			})
			.map(|row| row.amount),
	)?;
	Ok(all == Money::ZERO && money::balance_on(data, account, today)? == Money::ZERO)
}

fn deleted(card: &Card, account: &Account) -> Vec<Row> {
	vec![
		Row::Account(Account {
			tombstone: true,
			..account.clone()
		}),
		gone(card),
	]
}

fn gone(card: &Card) -> Row {
	Row::Card(CardRow {
		id: card.id.clone(),
		value: None,
	})
}

fn card_row(card: Card) -> Row {
	Row::Card(CardRow {
		id: card.id.clone(),
		value: Some(card),
	})
}
