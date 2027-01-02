//! D86 section 5: a Veritas JSON export, imported again, is the same budget.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use proptest::prelude::*;
use support::{load_fixture, with_veritas_rows};
use veritas_domain::{Account, AccountId, AccountRate, BudgetData, SettingKey, TransactionId};
use veritas_providers::{
	ExportOptions, ExportProvider, ExportScope, ImportError, ImportInput, ImportOptions,
	ImportProvider, JsonExport, JsonImport, LossKind, PlanContent,
};

fn export(data: &BudgetData, origin: Option<&[u8]>) -> Vec<u8> {
	JsonExport
		.export(
			data,
			&ExportScope::default(),
			&ExportOptions {
				include_actual_origin: true,
				actual_origin: origin.map(<[u8]>::to_vec),
				..ExportOptions::default()
			},
		)
		.unwrap()
		.bytes
}

fn import(bytes: &[u8]) -> Result<(BudgetData, Option<Vec<u8>>), ImportError> {
	let plan = JsonImport.parse(
		&ImportInput {
			bytes,
			file_name: "veritas-export.json",
		},
		&ImportOptions::default(),
	)?;
	match plan.content {
		PlanContent::Budget {
			data,
			actual_origin,
		} => Ok((*data, actual_origin)),
		PlanContent::Transactions(_) => panic!("a budget plan was expected"),
	}
}

fn assert_round_trips(data: &BudgetData) -> Vec<u8> {
	let bytes = export(data, None);
	let document: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
	assert!(
		serde_json::to_vec_pretty(&document).unwrap() == bytes,
		"a table at a time writes what serde_json writes at once"
	);
	let (back, origin) = import(&bytes).unwrap();
	assert!(origin.is_none());
	assert!(
		&back == data,
		"the imported budget differs from the exported one"
	);
	assert_eq!(
		export(&back, None),
		bytes,
		"a second export is byte for byte the first"
	);
	bytes
}

#[test]
fn small_round_trips() {
	assert_round_trips(&load_fixture("small"));
}

#[test]
fn a_stored_hide_fraction_false_comes_back_as_a_false_row() {
	let mut data = load_fixture("small");
	data.format.hide_fraction = false;
	data.format.hide_fraction_pref = Some("false".to_owned());
	let bytes = assert_round_trips(&data);
	assert!(
		String::from_utf8(bytes)
			.unwrap()
			.contains(r#""hide_fraction": "false""#)
	);
}

#[test]
fn a_stored_hide_fraction_true_comes_back_as_a_true_row_that_hides_the_fraction() {
	let mut data = load_fixture("small");
	data.format.hide_fraction = true;
	data.format.hide_fraction_pref = Some("true".to_owned());
	assert_round_trips(&data);
}

#[test]
fn no_hide_fraction_row_stays_no_row() {
	let mut data = load_fixture("small");
	data.format.hide_fraction = false;
	data.format.hide_fraction_pref = None;
	let bytes = assert_round_trips(&data);
	assert!(
		String::from_utf8(bytes)
			.unwrap()
			.contains(r#""hide_fraction": null"#)
	);
}

#[test]
fn all_features_round_trips_with_veritas_only_rows_added() {
	assert_round_trips(&with_veritas_rows(load_fixture("all-features")));
}

#[test]
fn a_file_from_before_suggestions_were_exported_still_reads() {
	let data = load_fixture("small");
	let mut value: serde_json::Value = serde_json::from_slice(&export(&data, None)).unwrap();
	for list in ["ai_proposals", "ai_decisions"] {
		assert!(
			value["budget"]
				.as_object_mut()
				.unwrap()
				.remove(list)
				.is_some()
		);
	}
	let (back, _) = import(&serde_json::to_vec(&value).unwrap()).unwrap();
	assert!(back == data);
}

/// Only while Veritas has no way to open one.
#[test]
fn a_file_from_before_rates_had_history_keeps_its_loan_rate() {
	let data = load_fixture("small");
	let loan = data.accounts.keys().next().unwrap().clone();
	let mut file: serde_json::Value = serde_json::from_slice(&export(&data, None)).unwrap();
	let budget = file["budget"].as_object_mut().unwrap();
	for key in [
		"account_interest",
		"account_rates",
		"interest_spans",
		"interest_periods",
		"account_unpaid_figures",
	] {
		budget.remove(key);
	}
	budget["account_meta"] = serde_json::json!([{
		"account": loan.as_str(), "kind": null, "loan_rate_bps": 625, "loan_payment": null,
		"loan_payment_day": null, "lender": null, "label": "mortgage",
	}]);
	let (back, _) = import(&serde_json::to_vec(&file).unwrap()).unwrap();
	let first = AccountRate::first(loan.clone(), 6_250_000);
	assert_eq!(back.account_rates.values().collect::<Vec<_>>(), [&first]);
	assert_eq!(
		back.account_meta[&loan].kind,
		Some(veritas_domain::AccountKind::Liability)
	);
}

#[test]
fn every_export_says_veritas_cannot_open_it_again() {
	for data in [
		load_fixture("small"),
		BudgetData::empty(veritas_domain::BudgetType::Envelope),
	] {
		let exported = JsonExport
			.export(&data, &ExportScope::default(), &ExportOptions::default())
			.unwrap();
		let kinds: Vec<LossKind> = exported.losses.iter().map(|loss| loss.kind).collect();
		assert_eq!(kinds, [LossKind::CannotComeBack]);
	}
}

/// The export with one more `settings` row, as an older or newer Veritas wrote it.
fn with_setting_row(data: &BudgetData, key: &str) -> Vec<u8> {
	fn push(value: &mut serde_json::Value, row: &serde_json::Value) -> bool {
		match value {
			serde_json::Value::Object(map) => {
				if let Some(serde_json::Value::Array(rows)) = map.get_mut("settings") {
					rows.push(row.clone());
					return true;
				}
				map.values_mut().any(|child| push(child, row))
			}
			_ => false,
		}
	}
	let mut value: serde_json::Value = serde_json::from_slice(&export(data, None)).unwrap();
	assert!(push(
		&mut value,
		&serde_json::json!({ "key": key, "value": "{}" })
	));
	serde_json::to_vec(&value).unwrap()
}

#[test]
fn an_export_with_the_retired_typical_deposit_opens_without_it() {
	let mut data = load_fixture("small");
	data.settings
		.insert(SettingKey::EntityName, "Household".to_owned());
	let (back, _) = import(&with_setting_row(&data, "paycheck.typical_deposit")).unwrap();
	assert_eq!(back.settings, data.settings);
}

#[test]
fn a_setting_key_this_version_does_not_know_is_still_refused() {
	let data = load_fixture("small");
	assert!(import(&with_setting_row(&data, "paycheck.gross_pay")).is_err());
}

#[test]
fn the_large_fixture_round_trips() {
	assert_round_trips(&load_fixture("perf-100k"));
}

#[test]
fn an_empty_budget_round_trips() {
	assert_round_trips(&BudgetData::empty(veritas_domain::BudgetType::Envelope));
	assert_round_trips(&BudgetData::empty(veritas_domain::BudgetType::Tracking));
}

#[test]
fn the_actual_origin_comes_back_byte_for_byte_or_not_at_all() {
	let data = load_fixture("small");
	let origin: Vec<u8> = (0..=255u8).cycle().take(1000).collect();
	let bytes = export(&data, Some(&origin));
	let (back, carried) = import(&bytes).unwrap();
	assert!(back == data);
	assert_eq!(carried.as_deref(), Some(&origin[..]));

	let without = JsonExport
		.export(
			&data,
			&ExportScope::default(),
			&ExportOptions {
				include_actual_origin: false,
				actual_origin: Some(origin),
				..ExportOptions::default()
			},
		)
		.unwrap();
	assert!(import(&without.bytes).unwrap().1.is_none());
	assert!(
		without
			.losses
			.iter()
			.any(|loss| loss.kind == LossKind::ActualOnlyData)
	);
}

#[test]
fn amounts_are_decimal_strings_and_ids_are_strings() {
	let data = load_fixture("small");
	let text = String::from_utf8(export(&data, None)).unwrap();
	let document: serde_json::Value = serde_json::from_str(&text).unwrap();
	assert_eq!(document["schema"], "veritas.export/1");
	let first = document["budget"]["transactions"]
		.as_array()
		.and_then(|rows| rows.first())
		.expect("the small fixture has transactions");
	assert!(first["amount"].is_string(), "{first}");
	assert!(first["id"].is_string());
	let id: &TransactionId = data.transactions.keys().next().unwrap();
	assert!(text.contains(id.as_str()));
}

#[test]
fn files_that_are_not_this_export_are_refused_plainly() {
	let data = load_fixture("small");
	let good = String::from_utf8(export(&data, None)).unwrap();

	let newer = good.replacen("veritas.export/1", "veritas.export/2", 1);
	match import(newer.as_bytes()) {
		Err(ImportError::Unsupported(message)) => assert!(message.contains("version 2")),
		other => panic!("{other:?}"),
	}
	let other_schema = good.replacen("veritas.export/1", "other.export/1", 1);
	assert!(matches!(
		import(other_schema.as_bytes()),
		Err(ImportError::Unrecognized { .. })
	));
	let extra = good.replacen("\"actual_origin\"", "\"surprise\": 1, \"actual_origin\"", 1);
	assert!(matches!(
		import(extra.as_bytes()),
		Err(ImportError::Malformed(_))
	));
	for hostile in [
		&b""[..],
		b"[]",
		b"null",
		b"{}",
		b"{\"schema\": 1}",
		b"{\"schema\": \"veritas.export/1\"}",
		b"{\"schema\": \"veritas.export/1\", \"budget\": []}",
		b"not json",
	] {
		assert!(
			import(hostile).is_err(),
			"{}",
			String::from_utf8_lossy(hostile)
		);
	}
}

#[test]
fn a_truncated_export_is_refused_at_every_cut() {
	let data = load_fixture("small");
	let bytes = export(&data, None);
	let step = (bytes.len() / 200).max(1);
	for cut in (0..bytes.len()).step_by(step) {
		assert!(import(&bytes[..cut]).is_err(), "cut at {cut}");
	}
}

#[test]
fn a_whole_budget_export_refuses_a_narrower_scope() {
	let data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
	let narrower = ExportScope {
		from: veritas_domain::CivilDate::new(2026, 1, 1).ok(),
		..ExportScope::default()
	};
	assert!(
		JsonExport
			.export(&data, &narrower, &ExportOptions::default())
			.is_err()
	);
}

fn budget_with_sort_orders(orders: &[f64]) -> BudgetData {
	let mut data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
	for (n, order) in orders.iter().enumerate() {
		let id = AccountId::new(format!("account-{n}"));
		data.accounts.insert(
			id.clone(),
			Account {
				id,
				name: format!("Account {n}"),
				off_budget: false,
				closed: false,
				group: None,
				sort_order: *order,
				tombstone: false,
				last_reconciled: None,
			},
		);
	}
	data
}

proptest! {
	#![proptest_config(ProptestConfig::with_cases(256))]

	#[test]
	fn any_finite_sort_order_comes_back_with_the_same_bits(
		orders in proptest::collection::vec(any::<f64>().prop_filter("finite", |n| n.is_finite()), 1..40)
	) {
		let data = budget_with_sort_orders(&orders);
		let (back, _) = import(&export(&data, None)).unwrap();
		for (n, order) in orders.iter().enumerate() {
			let id = AccountId::new(format!("account-{n}"));
			prop_assert_eq!(back.accounts[&id].sort_order.to_bits(), order.to_bits());
		}
	}

	#[test]
	fn a_timestamp_shaped_sort_order_comes_back_with_the_same_bits(
		steps in proptest::collection::vec(0u32..2_000_000, 1..60)
	) {
		let orders: Vec<f64> = steps
			.iter()
			.map(|k| 1.7e12 + f64::from(*k) * 0.000_123_456_7)
			.collect();
		let data = budget_with_sort_orders(&orders);
		let (back, _) = import(&export(&data, None)).unwrap();
		for (n, order) in orders.iter().enumerate() {
			let id = AccountId::new(format!("account-{n}"));
			prop_assert_eq!(back.accounts[&id].sort_order.to_bits(), order.to_bits());
		}
	}
}
