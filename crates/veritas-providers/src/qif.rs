//! QIF (D86): `!Type:Bank`, `Cash`, `CCard`, `Oth A` and `Oth L` records, with
//! `[Account]` transfers and `S`/`E`/`$` splits recognized. Investment
//! sections are refused. A line is a one-letter code and a value, and `^` ends
//! a record.

use std::collections::HashMap;

use veritas_domain::{CivilDate, Money};

use crate::amount::{AmountError, parse_amount};
use crate::plan::{
	DateOrder, ImportPlan, Loss, LossKind, MAX_REJECTED_SAMPLE, OpenDecision, PlanContent,
	RejectedRow, StagedAccount, StagedAccountKind, StagedSplit, StagedTransaction,
	StagedTransactions, plural,
};
use crate::text::decode;
use crate::{ImportError, ImportInput, ImportOptions, ImportProvider, ProviderId, Sniff};

pub struct QifImport;

impl ImportProvider for QifImport {
	fn id(&self) -> ProviderId {
		ProviderId::QIF
	}

	fn sniff(&self, input: &ImportInput<'_>) -> Sniff {
		let head: String = input
			.bytes
			.iter()
			.take(512)
			.map(|b| char::from(b.to_ascii_lowercase()))
			.collect();
		let head = head.trim_start_matches('\u{feff}').trim_start();
		if head.starts_with("!type:")
			|| head.starts_with("!account")
			|| head.starts_with("!option:")
		{
			Sniff::Yes
		} else if input.file_name.to_ascii_lowercase().ends_with(".qif") {
			Sniff::Maybe("the file name ends in .qif".to_owned())
		} else {
			Sniff::No
		}
	}

	fn parse(
		&self,
		input: &ImportInput<'_>,
		options: &ImportOptions,
	) -> Result<ImportPlan, ImportError> {
		let decoded = decode(input.bytes)?;
		let scanned = scan(&decoded.text)?;
		resolve(scanned, options)
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum RawDate {
	Iso(CivilDate),
	/// Two day-or-month numbers and a year, in file order.
	Pair {
		first: u32,
		second: u32,
		year: i32,
	},
}

struct RawRecord {
	line: usize,
	account: usize,
	date: Option<RawDate>,
	amount: Option<String>,
	number: Option<String>,
	payee: Option<String>,
	memo: Option<String>,
	category: Option<String>,
	/// `(amount text, memo)` per `S` line.
	splits: Vec<(Option<String>, Option<String>)>,
}

struct Scanned {
	accounts: Vec<StagedAccount>,
	account_by_label: HashMap<String, usize>,
	records: Vec<RawRecord>,
	memorized: usize,
	unreadable: Vec<RejectedRow>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Section {
	None,
	Transactions(StagedAccountKind),
	Skipped,
	Memorized,
	AccountList,
}

fn type_label(code: &str) -> Option<(StagedAccountKind, &'static str)> {
	match code.to_ascii_lowercase().as_str() {
		"bank" => Some((StagedAccountKind::Bank, "Bank account")),
		"cash" => Some((StagedAccountKind::Bank, "Cash")),
		"ccard" => Some((StagedAccountKind::CreditCard, "Credit card")),
		"oth a" => Some((StagedAccountKind::Other, "Asset")),
		"oth l" => Some((StagedAccountKind::Other, "Liability")),
		_ => None,
	}
}

fn scan(text: &str) -> Result<Scanned, ImportError> {
	let mut scanned = Scanned {
		accounts: Vec::new(),
		account_by_label: HashMap::new(),
		records: Vec::new(),
		memorized: 0,
		unreadable: Vec::new(),
	};
	let mut section = Section::None;
	let mut account_name: Option<String> = None;
	let mut seen_header = false;
	let mut fields: Vec<(char, String)> = Vec::new();
	let mut record_line = 0;
	let normalized = text.replace("\r\n", "\n").replace('\r', "\n");
	for (index, raw) in normalized.split('\n').enumerate() {
		let line = raw.trim_end();
		let number = index + 1;
		if line.is_empty() {
			continue;
		}
		if let Some(header) = line.strip_prefix('!') {
			finish(
				&mut fields,
				section,
				record_line,
				&mut account_name,
				&mut scanned,
			)?;
			seen_header = true;
			let lower = header.to_ascii_lowercase();
			section = if let Some(code) = lower.strip_prefix("type:") {
				let code = code.trim();
				if code.starts_with("invst") {
					return Err(ImportError::Unsupported(
						"This file holds an investment account (!Type:Invst). Veritas imports bank, cash, credit-card, asset and liability accounts from QIF."
							.to_owned(),
					));
				}
				match type_label(code) {
					Some((kind, _)) => Section::Transactions(kind),
					None if code == "memorized" => Section::Memorized,
					None => Section::Skipped,
				}
			} else if lower.starts_with("account") {
				Section::AccountList
			} else {
				Section::None
			};
			continue;
		}
		if !seen_header {
			return Err(ImportError::Unrecognized {
				expected: "a QIF file",
			});
		}
		let mut chars = line.chars();
		let Some(code) = chars.next() else { continue };
		let value = chars.as_str().trim();
		if code == '^' {
			finish(
				&mut fields,
				section,
				record_line,
				&mut account_name,
				&mut scanned,
			)?;
			continue;
		}
		if fields.is_empty() {
			record_line = number;
		}
		fields.push((code.to_ascii_uppercase(), value.to_owned()));
	}
	finish(
		&mut fields,
		section,
		record_line,
		&mut account_name,
		&mut scanned,
	)?;
	Ok(scanned)
}

fn finish(
	fields: &mut Vec<(char, String)>,
	section: Section,
	line: usize,
	account_name: &mut Option<String>,
	scanned: &mut Scanned,
) -> Result<(), ImportError> {
	if fields.is_empty() {
		return Ok(());
	}
	let taken = std::mem::take(fields);
	let first = |code: char| {
		taken
			.iter()
			.find(|(c, _)| *c == code)
			.map(|(_, v)| v.as_str())
			.filter(|v| !v.is_empty())
	};
	match section {
		Section::AccountList => {
			*account_name = first('N').map(str::to_owned);
		}
		Section::Memorized => scanned.memorized += 1,
		Section::Skipped | Section::None => {}
		Section::Transactions(kind) => {
			let account = account_index(scanned, account_name.as_deref(), kind);
			let date = first('D').map(parse_date);
			let amount = first('T').or_else(|| first('U'));
			let record = RawRecord {
				line,
				account,
				date: match date {
					Some(Some(date)) => Some(date),
					_ => None,
				},
				amount: amount.map(str::to_owned),
				number: first('N').map(str::to_owned),
				payee: first('P').map(str::to_owned),
				memo: first('M').map(str::to_owned),
				category: first('L').map(str::to_owned),
				splits: split_lines(&taken),
			};
			let bad = match (date, amount) {
				(None, _) => Some("it has no date"),
				(Some(None), _) => Some("its date isn't a date"),
				(_, None) => Some("it has no amount"),
				_ => None,
			};
			match bad {
				Some(reason) => {
					if let Some(staged) = scanned.accounts.get_mut(account) {
						staged.unreadable += 1;
					}
					if scanned.unreadable.len() < MAX_REJECTED_SAMPLE {
						scanned.unreadable.push(RejectedRow {
							account,
							position: format!("line {line}"),
							reason: reason.to_owned(),
						});
					}
				}
				None => scanned.records.push(record),
			}
		}
	}
	Ok(())
}

fn split_lines(fields: &[(char, String)]) -> Vec<(Option<String>, Option<String>)> {
	let mut lines: Vec<(Option<String>, Option<String>)> = Vec::new();
	for (code, value) in fields {
		match code {
			'S' => lines.push((None, None)),
			'E' => {
				if let Some(last) = lines.last_mut() {
					last.1 = Some(value.clone()).filter(|v| !v.is_empty());
				}
			}
			'$' => {
				if let Some(last) = lines.last_mut() {
					last.0 = Some(value.clone());
				}
			}
			_ => {}
		}
	}
	lines
}

fn account_index(scanned: &mut Scanned, name: Option<&str>, kind: StagedAccountKind) -> usize {
	let label = match name {
		Some(name) => name.to_owned(),
		None => match kind {
			StagedAccountKind::Bank => "Bank account",
			StagedAccountKind::CreditCard => "Credit card",
			StagedAccountKind::Investment => "Investment",
			StagedAccountKind::Other => "Account",
		}
		.to_owned(),
	};
	if let Some(found) = scanned.account_by_label.get(&label) {
		return *found;
	}
	let index = scanned.accounts.len();
	scanned.account_by_label.insert(label.clone(), index);
	let mut account = StagedAccount::new(label, kind);
	account.declared_name = name.map(str::to_owned);
	scanned.accounts.push(account);
	index
}

/// QIF dates: `M/D/YY`, `M/D'YY` (the apostrophe means 20YY), `D/M/YYYY`,
/// `MM-DD-YYYY`, `DD.MM.YYYY` and `YYYY-MM-DD`, with the stray spaces
/// Quicken pads them with.
fn parse_date(text: &str) -> Option<RawDate> {
	let compact: String = text.chars().filter(|c| !c.is_whitespace()).collect();
	let apostrophe = compact.contains('\'');
	let parts: Vec<&str> = compact
		.split(['/', '-', '.', '\''])
		.filter(|part| !part.is_empty())
		.collect();
	if parts.len() != 3 || !parts.iter().all(|p| p.bytes().all(|b| b.is_ascii_digit())) {
		return None;
	}
	let numbers: Vec<u32> = parts
		.iter()
		.map(|p| p.parse().ok())
		.collect::<Option<_>>()?;
	let (a, b, c) = (*numbers.first()?, *numbers.get(1)?, *numbers.get(2)?);
	if parts.first()?.len() == 4 {
		return CivilDate::new(i32::try_from(a).ok()?, b, c)
			.ok()
			.map(RawDate::Iso);
	}
	let year = match parts.get(2)?.len() {
		2 => {
			let y = i32::try_from(c).ok()?;
			if apostrophe || y < 70 {
				2000 + y
			} else {
				1900 + y
			}
		}
		4 => i32::try_from(c).ok()?,
		_ => return None,
	};
	Some(RawDate::Pair {
		first: a,
		second: b,
		year,
	})
}

fn resolve(scanned: Scanned, options: &ImportOptions) -> Result<ImportPlan, ImportError> {
	let mut month_first_proof = false;
	let mut day_first_proof = false;
	let mut ambiguous = false;
	for record in &scanned.records {
		if let Some(RawDate::Pair { first, second, .. }) = record.date {
			if first > 12 {
				day_first_proof = true;
			}
			if second > 12 {
				month_first_proof = true;
			}
			if first <= 12 && second <= 12 && first != second {
				ambiguous = true;
			}
		}
	}
	if month_first_proof && day_first_proof {
		return Err(ImportError::Malformed(
			"The file's dates read as month first in some rows and day first in others.".to_owned(),
		));
	}
	let mut open = Vec::new();
	let order = if day_first_proof {
		DateOrder::DayFirst
	} else if month_first_proof {
		DateOrder::MonthFirst
	} else if let Some(chosen) = options.date_order {
		if ambiguous {
			open.push(OpenDecision::DateOrder { assumed: chosen });
		}
		chosen
	} else {
		if ambiguous {
			open.push(OpenDecision::DateOrder {
				assumed: DateOrder::MonthFirst,
			});
		}
		DateOrder::MonthFirst
	};

	let mut staged = StagedTransactions {
		accounts: scanned.accounts,
		transactions: Vec::new(),
	};
	let mut rejected = scanned.unreadable;
	let mut reject =
		|staged: &mut StagedTransactions, account: usize, line: usize, reason: &str| {
			if let Some(statement) = staged.accounts.get_mut(account) {
				statement.unreadable += 1;
			}
			if rejected.len() < MAX_REJECTED_SAMPLE {
				rejected.push(RejectedRow {
					account,
					position: format!("line {line}"),
					reason: reason.to_owned(),
				});
			}
		};
	for record in scanned.records {
		let date = match record.date {
			Some(RawDate::Iso(date)) => Some(date),
			Some(RawDate::Pair {
				first,
				second,
				year,
			}) => match order {
				DateOrder::MonthFirst => CivilDate::new(year, first, second).ok(),
				DateOrder::DayFirst => CivilDate::new(year, second, first).ok(),
			},
			None => None,
		};
		let Some(date) = date else {
			reject(
				&mut staged,
				record.account,
				record.line,
				"its date isn't a date",
			);
			continue;
		};
		let amount = match record.amount.as_deref().map(parse_amount) {
			Some(Ok(amount)) => amount,
			Some(Err(AmountError::NotANumber)) | None => {
				reject(
					&mut staged,
					record.account,
					record.line,
					"its amount isn't a number",
				);
				continue;
			}
			Some(Err(AmountError::FractionOfACent)) => {
				reject(
					&mut staged,
					record.account,
					record.line,
					"its amount has a fraction of a cent",
				);
				continue;
			}
			Some(Err(AmountError::Ambiguous)) => {
				reject(
					&mut staged,
					record.account,
					record.line,
					"its amount could be read two ways",
				);
				continue;
			}
			Some(Err(AmountError::TooLarge)) => {
				reject(
					&mut staged,
					record.account,
					record.line,
					"its amount is too large",
				);
				continue;
			}
		};
		let (category_hint, transfer_hint) = match record.category.as_deref() {
			Some(category) => match category.strip_prefix('[') {
				Some(rest) => {
					let name = rest.split(']').next().unwrap_or_default().trim();
					(None, (!name.is_empty()).then(|| name.to_owned()))
				}
				None => {
					let name = category.split('/').next().unwrap_or_default().trim();
					((!name.is_empty()).then(|| name.to_owned()), None)
				}
			},
			None => (None, None),
		};
		let (splits, split_mismatch) = split_of(&record.splits, amount);
		let (payee, memo) = match (record.payee, record.memo) {
			(Some(payee), memo) => (Some(payee), memo),
			(None, memo) => (memo, None),
		};
		staged.transactions.push(StagedTransaction {
			account: record.account,
			external_id: None,
			date,
			amount: Money::from_minor(amount),
			payee,
			memo,
			check_number: record.number,
			category_hint,
			transfer_hint,
			splits,
			split_mismatch,
			type_mismatch: false,
			other_type: false,
			interest: false,
			extra_fields: false,
			original_currency: false,
			correction: None,
			csv: None,
		});
	}
	let unreadable: usize = staged.accounts.iter().map(|a| a.unreadable).sum();
	if staged.transactions.is_empty() && unreadable == 0 {
		return Err(ImportError::Malformed(
			"The file has no transactions in it.".to_owned(),
		));
	}
	if staged.accounts.len() > 1 {
		open.push(OpenDecision::ChooseAccount);
	}
	let mut losses = Vec::new();
	if scanned.memorized > 0 {
		losses.push(Loss::new(
			LossKind::MemorizedTransactions,
			scanned.memorized,
			format!(
				"{} left out.",
				plural(
					scanned.memorized,
					"memorized transaction was",
					"memorized transactions were"
				)
			),
		));
	}
	Ok(ImportPlan {
		provider: ProviderId::QIF,
		content: PlanContent::Transactions(staged),
		losses,
		open,
		rejected,
	})
}

/// IMP-3.6: lines that add up exactly to the total make a split. Anything
/// else is one row, flagged, and never gets a balancing line.
fn split_of(lines: &[(Option<String>, Option<String>)], total: i64) -> (Vec<StagedSplit>, bool) {
	if lines.is_empty() {
		return (Vec::new(), false);
	}
	let mut parsed = Vec::with_capacity(lines.len());
	for (amount, memo) in lines {
		match amount.as_deref().map(parse_amount) {
			Some(Ok(amount)) => parsed.push(StagedSplit {
				amount: Money::from_minor(amount),
				memo: memo.clone(),
			}),
			_ => return (Vec::new(), true),
		}
	}
	let sum: Option<i64> = parsed
		.iter()
		.try_fold(0i64, |sum, line| sum.checked_add(line.amount.minor()));
	if sum == Some(total) {
		(parsed, false)
	} else {
		(Vec::new(), true)
	}
}
