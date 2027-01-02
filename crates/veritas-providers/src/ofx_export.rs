//! OFX 2.2 XML export (D86 phase 5, OEX-1 to OEX-3): one statement per
//! account, in the bank or the credit card message set.

use std::io::Write;

use veritas_domain::{BudgetData, CancelToken, CivilDate, CoreError, sha256_hex};
use zip::write::SimpleFileOptions;

use crate::contents::{interest_left_out, left_out_of_ofx};
use crate::export_common::{
	AccountRows, Collected, UtcInstant, collect, file_stems, shared_losses, signed_text,
};
use crate::plan::{Loss, LossKind};
use crate::{ExportArtifact, ExportOptions, ExportProvider, ExportScope, ProviderId};

const NAME_LIMIT: usize = 32;
const EXTDNAME_LIMIT: usize = 100;
const MEMO_LIMIT: usize = 255;
const FITID_LIMIT: usize = 255;

/// `now` is the clock input of XPR-1.1 and writes `DTSERVER`. `today`, the
/// local date, bounds the statement when the scope has no end date.
#[derive(Clone, Copy, Debug)]
pub struct OfxExport {
	pub now: UtcInstant,
	pub today: CivilDate,
}

#[derive(Default)]
struct Tally {
	shortened: usize,
	replaced: usize,
}

fn xml_character_is_valid(c: char) -> bool {
	matches!(c, '\t' | '\n' | '\r') || (c >= ' ' && c != '\u{FFFE}' && c != '\u{FFFF}')
}

/// OEX-3.2: characters XML 1.0 can't hold become a space, and are counted.
fn clean(text: &str, tally: &mut Tally) -> String {
	text.chars()
		.map(|c| {
			if xml_character_is_valid(c) {
				c
			} else {
				tally.replaced += 1;
				' '
			}
		})
		.collect()
}

fn cut(text: &str, scalars: usize) -> String {
	text.chars().take(scalars).collect()
}

fn escape(text: &str) -> String {
	let mut out = String::with_capacity(text.len());
	for c in text.chars() {
		match c {
			'&' => out.push_str("&amp;"),
			'<' => out.push_str("&lt;"),
			'>' => out.push_str("&gt;"),
			c => out.push(c),
		}
	}
	out
}

/// OEX-2.3: noon GMT, so the same civil day reads in every zone from UTC-12
/// to UTC+11:59.
fn date_text(date: CivilDate) -> Result<String, CoreError> {
	if !(1..=9999).contains(&date.year()) {
		return Err(CoreError::Invalid(format!(
			"{date} is outside the years OFX can write."
		)));
	}
	Ok(format!(
		"{:04}{:02}{:02}120000[0:GMT]",
		date.year(),
		date.month(),
		date.day()
	))
}

/// OEX-2.1: the Veritas id, unless it can't be an `A-255` XML text, when a
/// stable hash of it stands in.
fn fitid(id: &str) -> String {
	if id.is_empty() || id.chars().count() > FITID_LIMIT || !id.chars().all(xml_character_is_valid)
	{
		format!("V{}", sha256_hex(id.as_bytes()))
	} else {
		escape(id)
	}
}

/// OEX-1.4: `VA` and the first 20 hex characters of the SHA-256 of the id.
fn account_number(id: &str) -> String {
	format!("VA{}", cut(&sha256_hex(id.as_bytes()), 20))
}

fn account_type(label: Option<&str>) -> &'static str {
	match label {
		Some("savings") => "SAVINGS",
		Some("line_of_credit") => "CREDITLINE",
		_ => "CHECKING",
	}
}

fn statement(
	account: &AccountRows,
	currency: &str,
	scope: &ExportScope,
	OfxExport { now, today }: OfxExport,
	tally: &mut Tally,
	cancel: &CancelToken,
) -> Result<String, CoreError> {
	let end = match scope.to {
		Some(to) => to,
		None => account
			.latest_row()
			.map_or(today, |latest| latest.max(today)),
	};
	let ledger = signed_text(account.balance_upto(Some(end))?);
	let end_text = date_text(end)?;
	let server = format!("{}[0:GMT]", now.compact()?);
	let card = account.label.as_deref() == Some("credit_card");

	let mut out = String::new();
	out.push_str("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>\n");
	out.push_str("<?OFX OFXHEADER=\"200\" VERSION=\"220\" SECURITY=\"NONE\" OLDFILEUID=\"NONE\" NEWFILEUID=\"NONE\"?>\n");
	out.push_str(&format!(
		"<OFX><SIGNONMSGSRSV1><SONRS><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS><DTSERVER>{server}</DTSERVER><LANGUAGE>ENG</LANGUAGE></SONRS></SIGNONMSGSRSV1>\n"
	));
	let (wrapper, response, account_from) = if card {
		(
			"CREDITCARDMSGSRSV1",
			("CCSTMTTRNRS", "CCSTMTRS"),
			format!(
				"<CCACCTFROM><ACCTID>{}</ACCTID></CCACCTFROM>",
				account_number(account.id.as_str())
			),
		)
	} else {
		(
			"BANKMSGSRSV1",
			("STMTTRNRS", "STMTRS"),
			format!(
				"<BANKACCTFROM><BANKID>VERITAS</BANKID><ACCTID>{}</ACCTID><ACCTTYPE>{}</ACCTTYPE></BANKACCTFROM>",
				account_number(account.id.as_str()),
				account_type(account.label.as_deref())
			),
		)
	};
	let (outer, inner) = response;
	out.push_str(&format!(
		"<{wrapper}><{outer}><TRNUID>0</TRNUID><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS>\n<{inner}><CURDEF>{currency}</CURDEF>\n{account_from}\n"
	));
	if let Some(first) = account.rows.first() {
		let start = scope.from.unwrap_or(first.date);
		out.push_str(&format!(
			"<BANKTRANLIST><DTSTART>{}</DTSTART><DTEND>{end_text}</DTEND>\n",
			date_text(start)?
		));
		for row in &account.rows {
			cancel.advance(1)?;
			let kind = match row.amount.minor() {
				_ if row.interest => "INT",
				..0 => "DEBIT",
				0 => "OTHER",
				_ => "CREDIT",
			};
			out.push_str(&format!(
				"<STMTTRN><TRNTYPE>{kind}</TRNTYPE><DTPOSTED>{}</DTPOSTED><TRNAMT>{}</TRNAMT><FITID>{}</FITID>",
				date_text(row.date)?,
				signed_text(row.amount),
				fitid(&row.id)
			));
			let payee = clean(&row.payee, tally);
			if !payee.is_empty() {
				let length = payee.chars().count();
				out.push_str(&format!(
					"<NAME>{}</NAME>",
					escape(&cut(&payee, NAME_LIMIT))
				));
				if length > NAME_LIMIT {
					out.push_str(&format!(
						"<EXTDNAME>{}</EXTDNAME>",
						escape(&cut(&payee, EXTDNAME_LIMIT))
					));
					tally.shortened += usize::from(length > EXTDNAME_LIMIT);
				}
			}
			let memo = clean(&row.notes, tally);
			if !memo.is_empty() {
				tally.shortened += usize::from(memo.chars().count() > MEMO_LIMIT);
				out.push_str(&format!("<MEMO>{}</MEMO>", escape(&cut(&memo, MEMO_LIMIT))));
			}
			out.push_str("</STMTTRN>\n");
		}
		out.push_str("</BANKTRANLIST>\n");
	}
	out.push_str(&format!(
		"<LEDGERBAL><BALAMT>{ledger}</BALAMT><DTASOF>{end_text}</DTASOF></LEDGERBAL>\n</{inner}></{outer}></{wrapper}></OFX>\n"
	));
	Ok(out)
}

fn zip_error(error: impl std::fmt::Display) -> CoreError {
	CoreError::Internal(format!("OFX export failed: {error}"))
}

fn valid_currency(code: Option<&str>) -> Option<String> {
	let code = code?.trim();
	(code.len() == 3 && code.chars().all(|c| c.is_ascii_alphabetic()))
		.then(|| code.to_ascii_uppercase())
}

fn plural_loss(kind: LossKind, count: usize, one: &str, many: &str) -> Option<Loss> {
	(count > 0).then(|| {
		Loss::new(
			kind,
			count,
			if count == 1 {
				format!("1 {one}")
			} else {
				format!("{count} {many}")
			},
		)
	})
}

impl ExportProvider for OfxExport {
	fn id(&self) -> ProviderId {
		ProviderId::OFX
	}

	fn export_until(
		&self,
		data: &BudgetData,
		scope: &ExportScope,
		options: &ExportOptions,
		cancel: &CancelToken,
	) -> Result<ExportArtifact, CoreError> {
		let currency = valid_currency(data.format.currency_code.as_deref()).ok_or_else(|| {
			CoreError::Invalid(
				"Choose the budget's currency in Settings before exporting to OFX.".to_owned(),
			)
		})?;
		let Collected { accounts, counts } = collect(data, scope)?;
		if accounts.is_empty() {
			return Err(CoreError::Invalid(
				"There are no accounts to export.".to_owned(),
			));
		}
		let names: Vec<&str> = accounts.iter().map(|a| a.name.as_str()).collect();
		let stems = file_stems(&names);
		let mut tally = Tally::default();
		let mut files = Vec::new();
		let packed = accounts.len() > 1;
		let rows: usize = accounts.iter().map(|account| account.rows.len()).sum();
		cancel.expect(rows as u64 * if packed { 2 } else { 1 });
		for (account, stem) in accounts.iter().zip(&stems) {
			files.push((
				format!("{stem}.ofx"),
				statement(account, &currency, scope, *self, &mut tally, cancel)?.into_bytes(),
			));
		}

		let [xl2, xl3, xl4, xl10, xl11] = shared_losses(counts);
		let mut losses: Vec<Loss> = Vec::new();
		losses.extend(xl2);
		losses.extend(xl3);
		losses.extend(xl4);
		losses.extend(plural_loss(
			LossKind::TextShortened,
			tally.shortened,
			"payee name or note was longer than OFX allows. It was shortened.",
			"payee names or notes were longer than OFX allows. They were shortened.",
		));
		losses.extend(plural_loss(
			LossKind::CharactersReplaced,
			tally.replaced,
			"character that XML can't hold was replaced with a space.",
			"characters that XML can't hold were replaced with a space.",
		));
		losses.push(Loss::new(
			LossKind::ExportCannotCarry,
			1,
			"Envelopes, splits, budgets, cleared and reconciled marks and transfer links can't go into an OFX file.",
		));
		losses.extend(left_out_of_ofx(data, &options.filings));
		losses.extend(interest_left_out(data, options.waiting_interest));
		losses.extend(xl10);
		losses.extend(xl11);

		if !packed {
			let (file_name, bytes) = files.remove(0);
			return Ok(ExportArtifact {
				file_name,
				media_type: "application/x-ofx",
				bytes,
				losses,
			});
		}
		let mut archive = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
		let options = SimpleFileOptions::default()
			.compression_method(zip::CompressionMethod::Deflated)
			.last_modified_time(zip::DateTime::default());
		for ((name, bytes), account) in files.iter().zip(&accounts) {
			archive.start_file(name, options).map_err(zip_error)?;
			archive.write_all(bytes).map_err(zip_error)?;
			cancel.advance(account.rows.len() as u64)?;
		}
		Ok(ExportArtifact {
			file_name: "veritas-ofx.zip".to_owned(),
			media_type: "application/zip",
			bytes: archive.finish().map_err(zip_error)?.into_inner(),
			losses,
		})
	}
}
