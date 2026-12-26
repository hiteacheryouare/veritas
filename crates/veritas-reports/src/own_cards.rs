//! Where Veritas's own cards sit on a dashboard, and the rows that move,
//! change or remove them. The first dashboard has all five without a stored
//! row, so an untouched Actual budget writes back exactly as it came in. A
//! stored row replaces the card with its id.

use std::collections::BTreeMap;

use veritas_domain::{
	BudgetData, CoreError, DashboardPageId, ReportCard, ReportCardId, ReportCardKind,
	ReportCardRow, Row, Widget,
};

use crate::card_period::CardPeriod;
use crate::dashboard::{Dashboard, GRID_COLUMNS, WidgetContent, dashboards, live_pages};
use crate::widget_meta::live_page;

/// What a card's kind is called beside Actual's widget types. `WidgetType`
/// never reads one, so none can be written to Actual's `dashboard`.
const PREFIX: &str = "veritas/";

pub fn own_card_type(kind: ReportCardKind) -> String {
	format!("{PREFIX}{}", kind.stored())
}

pub fn parse_own_card_type(kind: &str) -> Option<ReportCardKind> {
	kind.strip_prefix(PREFIX)
		.and_then(ReportCardKind::from_stored)
}

/// The smallest width and height (design/layouts.md section 17).
pub fn own_card_minimum_size(kind: ReportCardKind) -> (i64, i64) {
	match kind {
		ReportCardKind::MoneyWent => (4, 3),
		ReportCardKind::NetProfit | ReportCardKind::DebtPaydown => (3, 3),
		ReportCardKind::Bills | ReportCardKind::Goals => (3, 2),
	}
}

/// Three across, then two, all above Actual's first row at `y` 0.
fn default_card(kind: ReportCardKind, page: &DashboardPageId) -> ReportCard {
	let (x, y, width, height) = match kind {
		ReportCardKind::MoneyWent => (0, -7, 4, 4),
		ReportCardKind::NetProfit => (4, -7, 4, 4),
		ReportCardKind::DebtPaydown => (8, -7, 4, 4),
		ReportCardKind::Bills => (0, -3, 6, 3),
		ReportCardKind::Goals => (6, -3, 6, 3),
	};
	ReportCard {
		id: ReportCardId::new(format!("veritas-{}", kind.stored())),
		page: page.clone(),
		kind,
		x,
		y,
		width,
		height,
		name: None,
		period: None,
		tombstone: false,
	}
}

/// Every live card, on a live page: one whose page is gone shows on the
/// first, as Actual's own do.
pub fn own_cards(budget: &BudgetData) -> Vec<ReportCard> {
	let pages = live_pages(budget);
	let Some(first) = pages.first().map(|page| &page.id) else {
		return Vec::new();
	};
	let mut cards: BTreeMap<ReportCardId, ReportCard> = ReportCardKind::ALL
		.into_iter()
		.map(|kind| default_card(kind, first))
		.map(|card| (card.id.clone(), card))
		.collect();
	cards.extend(budget.report_cards.clone());
	cards
		.into_values()
		.filter(|card| !card.tombstone)
		.map(|card| {
			if pages.iter().any(|page| page.id == card.page) {
				card
			} else {
				ReportCard {
					page: first.clone(),
					..card
				}
			}
		})
		.collect()
}

pub fn live_own_card(budget: &BudgetData, id: &str) -> Option<ReportCard> {
	own_cards(budget)
		.into_iter()
		.find(|card| card.id.as_str() == id)
}

fn row(card: ReportCard) -> Row {
	Row::ReportCard(ReportCardRow {
		id: card.id.clone(),
		value: Some(card),
	})
}

fn framed(
	card: ReportCard,
	(x, y, width, height): (i64, i64, i64, i64),
) -> Result<ReportCard, CoreError> {
	let (min_width, min_height) = own_card_minimum_size(card.kind);
	let width = width.clamp(min_width, GRID_COLUMNS);
	Ok(ReportCard {
		x: x.clamp(0, GRID_COLUMNS - width),
		y,
		width,
		height: height.max(min_height),
		..card
	})
}

fn trimmed(name: Option<&str>) -> Option<String> {
	name.map(str::trim)
		.filter(|name| !name.is_empty())
		.map(str::to_owned)
}

/// A card's period, and nothing for one that is about now.
fn period(kind: ReportCardKind, period: Option<CardPeriod>) -> Option<String> {
	period
		.filter(|period| kind.has_period() && *period != CardPeriod::ThisMonth)
		.map(CardPeriod::stored)
}

pub fn add_own_card(
	budget: &BudgetData,
	id: ReportCardId,
	page: &str,
	kind: ReportCardKind,
	frame: (i64, i64, i64, i64),
	name: Option<&str>,
	of: Option<CardPeriod>,
) -> Result<Row, CoreError> {
	let page = live_page(budget, page)?;
	let card = ReportCard {
		id,
		name: trimmed(name),
		period: period(kind, of),
		..default_card(kind, &page.id)
	};
	Ok(row(framed(card, frame)?))
}

/// The card with this name and period. A period another version wrote stays
/// as it is until a different one is chosen.
pub fn own_card_with(card: &ReportCard, name: Option<&str>, of: Option<CardPeriod>) -> ReportCard {
	let stored = card.period.as_deref().and_then(CardPeriod::from_stored);
	ReportCard {
		name: trimmed(name),
		period: if stored.unwrap_or_default() == of.unwrap_or_default() {
			card.period.clone()
		} else {
			period(card.kind, of)
		},
		..card.clone()
	}
}

pub fn set_own_card(card: &ReportCard, name: Option<&str>, of: Option<CardPeriod>) -> Vec<Row> {
	let changed = own_card_with(card, name, of);
	if &changed == card {
		return Vec::new();
	}
	vec![row(changed)]
}

pub fn place_own_card(
	card: ReportCard,
	frame: (i64, i64, i64, i64),
) -> Result<Vec<Row>, CoreError> {
	let placed = framed(card.clone(), frame)?;
	if placed == card {
		return Ok(Vec::new());
	}
	Ok(vec![row(placed)])
}

pub fn remove_own_card(card: ReportCard) -> Vec<Row> {
	vec![row(ReportCard {
		tombstone: true,
		..card
	})]
}

/// Actual's grid starts at row 0, so a card of Actual's put above that on
/// `page` moves the page's other cards down instead, and everything keeps its
/// place. The card goes in at row 0 with these rows. Past the top card there
/// is nothing left to go above, and with no card above row 0 nothing moves.
pub fn make_room_above(
	budget: &BudgetData,
	page: &DashboardPageId,
	moved: Option<&str>,
	y: i64,
	height: i64,
) -> Result<Vec<Row>, CoreError> {
	let pages = dashboards(budget)?;
	let others: Vec<_> = pages
		.iter()
		.filter(|candidate| &candidate.id == page)
		.flat_map(|page| &page.widgets)
		.filter(|widget| Some(widget.id.as_str()) != moved)
		.collect();
	let top = others.iter().map(|widget| widget.y).min().unwrap_or(0);
	if y >= 0 || top >= 0 {
		return Ok(Vec::new());
	}
	let room = y.max(top.saturating_sub(height.max(1))).saturating_neg();
	others
		.into_iter()
		.map(|widget| {
			let y = widget.y.checked_add(room).ok_or(CoreError::Overflow)?;
			Ok(match &widget.content {
				WidgetContent::OwnCard(card) => Some(row(ReportCard { y, ..card.clone() })),
				_ => budget.widgets.get(&widget.id).map(|stored| {
					Row::Widget(Widget {
						y: Some(y),
						..stored.clone()
					})
				}),
			})
		})
		.filter_map(Result::transpose)
		.collect()
}

/// The page the card is shown on.
pub fn page_of_card(budget: &BudgetData, id: &str) -> Result<DashboardPageId, CoreError> {
	Ok(page_of(&dashboards(budget)?, id)?.id.clone())
}

fn below(page: &Dashboard) -> i64 {
	page.widgets
		.iter()
		.map(|widget| widget.y.saturating_add(widget.height))
		.max()
		.unwrap_or(0)
		.max(0)
}

/// A second card with the same settings, under everything on its page.
/// Actual's settings are copied as they are, the ones Veritas doesn't show
/// included.
pub fn duplicate_card(budget: &BudgetData, id: &str, new_id: &str) -> Result<Vec<Row>, CoreError> {
	let pages = dashboards(budget)?;
	let page = page_of(&pages, id)?;
	let y = below(page);
	if let Some(card) = live_own_card(budget, id) {
		return Ok(vec![row(ReportCard {
			id: ReportCardId::new(new_id),
			y,
			..card
		})]);
	}
	Ok(vec![Row::Widget(Widget {
		id: veritas_domain::WidgetId::new(new_id),
		page: Some(page.id.clone()),
		y: Some(y),
		..crate::live_widget(budget, id)?.clone()
	})])
}

/// The card goes under everything on `page`.
pub fn move_card_to_page(budget: &BudgetData, id: &str, page: &str) -> Result<Vec<Row>, CoreError> {
	let to = &live_page(budget, page)?.id;
	let pages = dashboards(budget)?;
	if &page_of(&pages, id)?.id == to {
		return Ok(Vec::new());
	}
	let y = pages.iter().find(|page| &page.id == to).map_or(0, below);
	if let Some(card) = live_own_card(budget, id) {
		return Ok(vec![row(ReportCard {
			page: to.clone(),
			y,
			..card
		})]);
	}
	Ok(vec![Row::Widget(Widget {
		page: Some(to.clone()),
		y: Some(y),
		..crate::live_widget(budget, id)?.clone()
	})])
}

fn page_of<'a>(pages: &'a [Dashboard], id: &str) -> Result<&'a Dashboard, CoreError> {
	pages
		.iter()
		.find(|page| page.widgets.iter().any(|widget| widget.id.as_str() == id))
		.ok_or_else(|| CoreError::NotFound {
			entity: "widget",
			id: id.to_owned(),
		})
}

/// Rows that keep every card on the page it is on now, for a change that
/// puts another page first.
pub(crate) fn pinned(budget: &BudgetData) -> impl Iterator<Item = Row> {
	own_cards(budget)
		.into_iter()
		.filter(|card| budget.report_cards.get(&card.id) != Some(card))
		.map(row)
		.collect::<Vec<_>>()
		.into_iter()
}

pub(crate) fn removed_with(budget: &BudgetData, page: &DashboardPageId) -> Vec<Row> {
	own_cards(budget)
		.into_iter()
		.filter(|card| &card.page == page)
		.flat_map(remove_own_card)
		.collect()
}
