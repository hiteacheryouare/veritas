use crate::bank_logos::{BankLogo, BankLogoKind};

pub(crate) const CATALOG: &[BankLogo] = &[BankLogo {
	id: "chase",
	name: "Chase",
	kind: BankLogoKind::Bank,
	aliases: &["JPMorgan Chase", "JPM"],
}];
