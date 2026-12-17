//! OFX and QFX (D86): SGML 1.x and XML 2.x bank and credit-card statements.
//! A QFX file is an OFX file with Intuit's extra tags, which are ignored.

mod investment;
mod tree;

pub use investment::{StatementValue, investment_value};

use veritas_domain::{CivilDate, Money};

use crate::amount::{AmountError, parse_amount_strict};
use crate::plan::{
	Correction, CorrectionAction, ImportPlan, LedgerBalance, Loss, LossKind, MAX_REJECTED_SAMPLE,
	PlanContent, RejectedRow, StagedAccount, StagedAccountKind, StagedTransaction,
	StagedTransactions, plural,
};
use crate::text::decode;
use crate::{ImportError, ImportInput, ImportOptions, ImportProvider, ProviderId, Sniff};
use tree::Node;

pub struct OfxImport;

fn has_marker(bytes: &[u8]) -> bool {
	let head: String = bytes
		.iter()
		.take(4096)
		.map(|b| char::from(b.to_ascii_lowercase()))
		.collect();
	head.contains("ofxheader:")
		|| head.contains("<ofx>")
		|| head.contains("<ofx ")
		|| head.contains("<?ofx")
}

fn extension_is_ofx(file_name: &str) -> bool {
	let lower = file_name.to_ascii_lowercase();
	[".ofx", ".qfx", ".ofc"].iter().any(|e| lower.ends_with(e))
}

impl ImportProvider for OfxImport {
	fn id(&self) -> ProviderId {
		ProviderId::OFX
	}

	fn sniff(&self, input: &ImportInput<'_>) -> Sniff {
		if has_marker(input.bytes) {
			Sniff::Yes
		} else if extension_is_ofx(input.file_name) {
			Sniff::Maybe("the file name ends in .ofx or .qfx".to_owned())
		} else {
			Sniff::No
		}
	}

	fn parse(
		&self,
		input: &ImportInput<'_>,
		_options: &ImportOptions,
	) -> Result<ImportPlan, ImportError> {
		let decoded = decode(input.bytes)?;
		let root = tree::parse(&decoded.text)?;
		let ofx = root.child("OFX").ok_or(ImportError::Unrecognized {
			expected: "an OFX or QFX file",
		})?;
		let mut refused = Refused::default();
		let mut staged = StagedTransactions::default();
		let mut rejected = Vec::new();
		let mut stack = vec![ofx];
		while let Some(node) = stack.pop() {
			match node.name.as_str() {
				"STMTRS" | "CCSTMTRS" => statement(node, &mut staged, &mut rejected),
				"INVSTMTRS" => refused.investment += 1,
				"LOANSTMTRS" => refused.loan += 1,
				_ => stack.extend(node.children.iter().rev()),
			}
		}
		if staged.accounts.is_empty() {
			return Err(if refused.investment > 0 {
				ImportError::Unsupported(
					"This file holds an investment statement (INVSTMTRS). Veritas imports bank and credit-card statements only.".to_owned(),
				)
			} else if refused.loan > 0 {
				ImportError::Unsupported(
					"This file holds a loan statement (LOANSTMTRS). Veritas imports bank and credit-card statements only.".to_owned(),
				)
			} else {
				ImportError::Malformed(
					"The file has no bank or credit-card statement in it.".to_owned(),
				)
			});
		}
		let open = if staged.accounts.len() > 1 {
			vec![crate::OpenDecision::ChooseAccount]
		} else {
			Vec::new()
		};
		Ok(ImportPlan {
			provider: ProviderId::OFX,
			content: PlanContent::Transactions(staged),
			losses: refused.losses(),
			open,
			rejected,
		})
	}
}

#[derive(Default)]
struct Refused {
	investment: usize,
	loan: usize,
}

impl Refused {
	fn losses(&self) -> Vec<Loss> {
		let mut losses = Vec::new();
		for (count, one, many) in [
			(
				self.investment,
				"investment statement was",
				"investment statements were",
			),
			(self.loan, "loan statement was", "loan statements were"),
		] {
			if count > 0 {
				losses.push(Loss::new(
					LossKind::RefusedStatements,
					count,
					format!(
						"{} left out. Veritas imports bank and credit-card statements only.",
						plural(count, one, many)
					),
				));
			}
		}
		losses
	}
}

/// OFX dates are `YYYYMMDD` plus an optional time and zone. The calendar day
/// is read as written, so a row never moves a day (IMP-2.4).
fn civil_date(text: &str) -> Option<CivilDate> {
	let digits = text.get(..8)?;
	if !digits.bytes().all(|b| b.is_ascii_digit()) {
		return None;
	}
	let year = digits.get(..4)?.parse().ok()?;
	let month = digits.get(4..6)?.parse().ok()?;
	let day = digits.get(6..8)?.parse().ok()?;
	CivilDate::new(year, month, day).ok()
}

fn account_kind_label(statement: &Node) -> (StagedAccountKind, String) {
	let credit = statement.name == "CCSTMTRS";
	let from = statement
		.child("BANKACCTFROM")
		.or_else(|| statement.child("CCACCTFROM"));
	let kind = if credit {
		"Credit card"
	} else {
		match from
			.and_then(|from| from.value("ACCTTYPE"))
			.map(str::to_ascii_uppercase)
			.as_deref()
		{
			Some("CHECKING") => "Checking",
			Some("SAVINGS") => "Savings",
			Some("MONEYMRKT") => "Money market",
			Some("CREDITLINE") => "Line of credit",
			Some("CD") => "CD",
			_ => "Account",
		}
	};
	let tail = from
		.and_then(|from| from.value("ACCTID"))
		.map(|id| {
			let chars: Vec<char> = id.chars().collect();
			let skip = chars.len().saturating_sub(4);
			chars.iter().skip(skip).collect::<String>()
		})
		.filter(|tail| !tail.is_empty());
	let label = match tail {
		Some(tail) => format!("{kind} …{tail}"),
		None => kind.to_owned(),
	};
	let account_kind = if credit {
		StagedAccountKind::CreditCard
	} else {
		StagedAccountKind::Bank
	};
	(account_kind, label)
}

/// Pending items: every `STMTTRNP` under the statement, and a `HOLD` in the
/// posted list (IMP-5.3).
fn pending_count(statement: &Node) -> usize {
	let mut count = 0;
	let mut stack = vec![statement];
	while let Some(node) = stack.pop() {
		let held = node.name == "STMTTRN"
			&& node
				.value("TRNTYPE")
				.is_some_and(|t| t.eq_ignore_ascii_case("HOLD"));
		if node.name == "STMTTRNP" || held {
			count += 1;
		} else {
			stack.extend(node.children.iter());
		}
	}
	count
}

fn statement(node: &Node, staged: &mut StagedTransactions, rejected: &mut Vec<RejectedRow>) {
	let (kind, label) = account_kind_label(node);
	let ledger_balance = node.child("LEDGERBAL").and_then(|balance| {
		let amount = parse_amount_strict(balance.value("BALAMT")?).ok()?;
		Some(LedgerBalance {
			amount: Money::from_minor(amount),
			as_of: balance.value("DTASOF").and_then(civil_date),
		})
	});
	let index = staged.accounts.len();
	let mut account = StagedAccount::new(label, kind);
	account.currency = node.value("CURDEF").map(str::to_ascii_uppercase);
	account.ledger_balance = ledger_balance;
	account.pending = pending_count(node);
	let Some(list) = node.child("BANKTRANLIST") else {
		staged.accounts.push(account);
		return;
	};
	for (number, row) in list
		.children
		.iter()
		.filter(|child| child.name == "STMTTRN")
		.filter(|row| {
			!row.value("TRNTYPE")
				.is_some_and(|t| t.eq_ignore_ascii_case("HOLD"))
		})
		.enumerate()
	{
		match transaction(row, index) {
			Ok(transaction) => staged.transactions.push(transaction),
			Err(reason) => {
				account.unreadable += 1;
				if rejected.len() < MAX_REJECTED_SAMPLE {
					rejected.push(RejectedRow {
						account: index,
						position: format!("transaction {}", number + 1),
						reason: reason.to_owned(),
					});
				}
			}
		}
	}
	staged.accounts.push(account);
}

fn transaction(row: &Node, account: usize) -> Result<StagedTransaction, &'static str> {
	let date = row
		.value("DTPOSTED")
		.or_else(|| row.value("DTUSER"))
		.ok_or("it has no posted date")?;
	let date = civil_date(date).ok_or("its date isn't a date")?;
	let amount = row.value("TRNAMT").ok_or("it has no amount")?;
	let amount = parse_amount_strict(amount).map_err(|error| match error {
		AmountError::NotANumber => "its amount isn't a number",
		AmountError::FractionOfACent => "its amount has a fraction of a cent",
		AmountError::TooLarge => "its amount is too large",
		AmountError::Ambiguous => "its amount could be read two ways",
	})?;
	let type_mismatch = match row.value("TRNTYPE").map(str::to_ascii_uppercase).as_deref() {
		Some("DEBIT" | "CHECK") => amount > 0,
		Some("CREDIT" | "DEP") => amount < 0,
		_ => false,
	};
	let other_type = row
		.value("TRNTYPE")
		.is_some_and(|t| !(t.eq_ignore_ascii_case("DEBIT") || t.eq_ignore_ascii_case("CREDIT")));
	let payee_aggregate = row.child("PAYEE");
	let name = row
		.value("NAME")
		.or_else(|| payee_aggregate.and_then(|payee| payee.value("NAME")));
	let (payee, memo) = match (name, row.value("MEMO")) {
		(Some(name), memo) => (Some(name), memo),
		(None, memo) => (memo, None),
	};
	let correction = row.value("CORRECTFITID").map(|target| Correction {
		target_id: target.to_owned(),
		action: if row
			.value("CORRECTACTION")
			.is_some_and(|a| a.eq_ignore_ascii_case("DELETE"))
		{
			CorrectionAction::Delete
		} else {
			CorrectionAction::Replace
		},
	});
	Ok(StagedTransaction {
		account,
		external_id: row.value("FITID").map(str::to_owned),
		date,
		amount: Money::from_minor(amount),
		payee: payee.map(str::to_owned),
		memo: memo.map(str::to_owned),
		check_number: row.value("CHECKNUM").map(str::to_owned),
		category_hint: None,
		transfer_hint: None,
		splits: Vec::new(),
		split_mismatch: false,
		type_mismatch,
		other_type,
		extra_fields: row.value("SIC").is_some() || payee_aggregate.is_some(),
		original_currency: row.child("CURRENCY").is_some() || row.child("ORIGCURRENCY").is_some(),
		correction,
		csv: None,
	})
}
