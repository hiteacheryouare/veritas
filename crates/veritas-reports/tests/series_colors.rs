#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! design/tokens.md: six coloured series, then graphite. Actual wraps its
//! nine colours, so the tenth series would take the first one's colour.

mod support;

use chrono::NaiveDate;
use serde_json::json;
use support::Book;
use veritas_domain::LiveRows;
use veritas_reports::monte_carlo::{SeriesColor, cashflow_chart, monte_carlo_config_from_meta};
use veritas_reports::{Json, net_worth_card};

#[test]
fn twelve_stacked_accounts_each_keep_their_own_place() {
	let mut book = Book::new();
	for place in 0..12 {
		let account = format!("A{place:02}");
		book.account(&account, false);
		book.row(
			&format!("open{place}"),
			&account,
			"2026-03-02",
			1_000 * (place + 1),
		);
	}
	let card = net_worth_card(
		&LiveRows::new(&book.budget),
		None,
		NaiveDate::from_ymd_opt(2026, 3, 20).unwrap(),
		0,
	)
	.unwrap();
	let colors: Vec<u8> = card.stacked.iter().map(|stack| stack.color).collect();
	assert_eq!(colors, (0..12).collect::<Vec<u8>>());
}

#[test]
fn ten_flows_each_way_never_repeat_a_colour_in_one_direction() {
	let pots: Vec<_> = (0..10)
		.map(|place| json!({"id": format!("pot{place}"), "name": format!("Pot {place}")}))
		.collect();
	let phases: Vec<_> = (0..10)
		.map(|place| json!({"id": format!("phase{place}"), "name": format!("Phase {place}"), "fromAge": 60 + place, "annualWithdrawal": 1_000}))
		.collect();
	let meta = Json::parse(&json!({"pots": pots, "spendingPhases": phases}).to_string()).unwrap();
	let config = monte_carlo_config_from_meta(Some(&meta)).unwrap();
	let chart = cashflow_chart(&config, &[]);
	let places = |series: &[veritas_reports::monte_carlo::CashflowSeries]| -> Vec<usize> {
		series
			.iter()
			.map(|series| match series.color {
				SeriesColor::Palette(place) => place,
				SeriesColor::Negative => panic!("no tax in this run"),
			})
			.collect()
	};
	assert_eq!(places(&chart.inflow), (0..10).collect::<Vec<_>>());
	assert_eq!(
		places(&chart.outflow),
		vec![5, 4, 3, 2, 1, 0, 6, 7, 8, 9],
		"money out takes the six slots from the last, then graphite"
	);
}
