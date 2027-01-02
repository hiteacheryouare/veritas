//! The name the Edit menu gives each undo step: "Undo Set Budget",
//! "Redo Move Budget". Every title lives in the one table below, so the
//! shell never names a step itself.

macro_rules! undo_names {
	($($name:ident => $title:literal,)+) => {
		/// What kind of change an undo step made. Titles are title case and
		/// verb first, as macOS names undo actions, and never carry an amount
		/// or a row's name.
		#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
		pub enum UndoName {
			$($name,)+
		}

		impl UndoName {
			pub const ALL: &[UndoName] = &[$(UndoName::$name,)+];

			pub fn title(self) -> &'static str {
				match self {
					$(UndoName::$name => $title,)+
				}
			}
		}
	};
}

undo_names! {
	SetBudget => "Set Budget",
	MoveBudget => "Move Budget",
	CoverOverspending => "Cover Overspending",
	HoldForNextMonth => "Hold for Next Month",
	ResetHold => "Reset Hold",
	AssignToUnderfunded => "Assign to Underfunded",
	FundGoals => "Fund Goals",
	AssignWithholding => "Assign Withholding",
	RollOverOverspending => "Roll Over Overspending",
	EditNote => "Edit Note",

	AddEnvelope => "Add Envelope",
	RenameEnvelope => "Rename Envelope",
	MoveEnvelope => "Move Envelope",
	HideEnvelope => "Hide Envelope",
	ShowEnvelope => "Show Envelope",
	ArchiveEnvelope => "Archive Envelope",
	CloseEnvelope => "Close Envelope",
	DeleteEnvelope => "Delete Envelope",
	DeleteAndMoveHistory => "Delete and Move History",
	ChangeKind => "Change Kind",
	ChangeEmoji => "Change Emoji",
	AddGroup => "Add Group",
	RenameGroup => "Rename Group",
	MoveGroup => "Move Group",
	HideGroup => "Hide Group",
	ShowGroup => "Show Group",

	CreateGoal => "Create Goal",
	TurnIntoGoal => "Turn into Goal",
	TurnIntoEnvelope => "Turn into Envelope",
	CloseGoal => "Close Goal",
	ReopenGoal => "Reopen Goal",
	DismissNotice => "Dismiss Notice",
	ChangeTarget => "Change Target",
	ChangeIcon => "Change Icon",

	AddAccount => "Add Account",
	RenameAccount => "Rename Account",
	MoveAccount => "Move Account",
	MoveOffBudget => "Move Off Budget",
	MoveOnBudget => "Move On Budget",
	ChangeAccountGroup => "Change Account Group",
	AddAccountGroup => "Add Account Group",
	RenameAccountGroup => "Rename Account Group",
	MoveAccountGroup => "Move Account Group",
	DeleteAccountGroup => "Delete Account Group",
	ChangePicture => "Change Picture",
	CloseAccount => "Close Account",
	ReopenAccount => "Reopen Account",
	EditLoanDetails => "Edit Loan Details",
	AddInterest => "Add Interest",
	SkipInterest => "Skip Interest",
	KeepInterest => "Keep Interest",
	UpdateInterest => "Update Interest",
	MarkAsInterest => "Mark as Interest",
	TurnOnInterest => "Turn On Interest",
	TurnOffInterest => "Turn Off Interest",
	EditInterest => "Edit Interest",
	SetInterestRate => "Set Interest Rate",
	EditInterestRate => "Edit Interest Rate",
	DeleteInterestRate => "Delete Interest Rate",
	CheckRates => "Check Rates",
	SetAccountType => "Set Account Type",
	UpdateValue => "Update Value",
	UpdateValues => "Update Values",
	EditValue => "Edit Value",
	DeleteValue => "Delete Value",
	ChangeUpdateCadence => "Change Update Cadence",
	MoveMoney => "Move Money",
	ImportTransactions => "Import Transactions",
	ImportFromYnab => "Import from YNAB",
	MakeTransfer => "Make Transfer",
	MakeTransfers => "Make Transfers",

	AddCard => "Add Card",
	EditCard => "Edit Card",
	ChangeCardDesign => "Change Card Design",
	MoveCard => "Move Card",
	AddMoney => "Add Money",
	RecordPurchase => "Record Purchase",
	RecordRide => "Record Ride",
	ReloadCard => "Reload Card",
	UpdateBalance => "Update Balance",
	PutAwayCard => "Put Away Card",
	BringBackCard => "Bring Back Card",
	RemoveCard => "Remove Card",
	DeleteCard => "Delete Card",
	ChangeCardCounting => "Change How a Card Counts",

	AddTransaction => "Add Transaction",
	EditTransaction => "Edit Transaction",
	DeleteTransaction => "Delete Transaction",
	DeleteTransactions => "Delete Transactions",
	DuplicateTransaction => "Duplicate Transaction",
	MarkCleared => "Mark Cleared",
	MarkUncleared => "Mark Uncleared",
	UnlockTransaction => "Unlock Transaction",
	AddAdjustment => "Add Adjustment",
	FinishReconciling => "Finish Reconciling",

	RenamePayee => "Rename Payee",
	MergePayees => "Merge Payees",
	FavoritePayee => "Favorite Payee",
	UnfavoritePayee => "Unfavorite Payee",
	LearnEnvelope => "Learn Envelope",
	StopLearningEnvelope => "Stop Learning Envelope",

	AddBill => "Add Bill",
	AddPaycheck => "Add Paycheck",
	AddScheduledTransaction => "Add Scheduled Transaction",
	FileAsBill => "File as Bill",
	FileAsPaycheck => "File as Paycheck",
	FileAsScheduledTransaction => "File as Scheduled Transaction",
	EditBill => "Edit",
	SplitOffInterest => "Split Off the Interest",
	PauseBill => "Pause",
	EndBill => "End",
	DeleteBill => "Delete",
	ResumeBill => "Resume",
	MarkPaid => "Mark Paid",
	MarkReceived => "Mark Received",
	SkipBill => "Skip Once",
	SkipTheRest => "Skip the Rest",
	PostBill => "Post Transaction",

	AddRule => "Add Rule",
	EditRule => "Edit Rule",
	DeleteRule => "Delete Rule",
	ApplyRule => "Apply Rule",

	CreateReport => "Create Report",
	SaveReport => "Save Report",
	AddWidget => "Add Widget",
	MoveWidget => "Move Widget",
	RemoveWidget => "Remove Widget",
	ConfigureWidget => "Configure Widget",
	CreateDashboard => "Create Dashboard",
	RenameDashboard => "Rename Dashboard",
	MoveDashboard => "Move Dashboard",
	DeleteDashboard => "Delete Dashboard",

	PinToSidebar => "Pin to Sidebar",
	Unpin => "Unpin",
	MovePin => "Move Pin",
	EditStatementPacket => "Edit Statement Packet",
	MovePacketsAndPins => "Move Statement Packets and Pins into the File",
	MovePackets => "Move Statement Packets into the File",
	MovePins => "Move Pins into the File",

	ChangeStatementName => "Change Statement Name",
	ChangeCurrency => "Change Currency",
	ChangeNumberFormat => "Change Number Format",
	ChangeDecimalPlaces => "Change Decimal Places",
	ChangeSymbolPosition => "Change Symbol Position",
	ChangeSymbolSpacing => "Change Symbol Spacing",
	ChangeTaxBucket => "Change Tax Bucket",
	ChangeTaxBuckets => "Change Tax Buckets",
	ChangeTaxTag => "Change Tax Tag",

	SetTagColor => "Set Tag Color",
	CreateTag => "Add Tag",
	RenameTag => "Rename Tag",
	EditTagDescription => "Edit Tag Description",
	HideTag => "Hide Tag",
	HideTags => "Hide Tags",
	ShowTag => "Show Tag",
	ShowTags => "Show Tags",
	DeleteTag => "Delete Tag",
	DeleteTags => "Delete Tags",
	DiscoverTags => "Find Tags in Notes",

	AddWhatIf => "Add What-If",
	RenameWhatIf => "Rename What-If",
	DeleteWhatIf => "Delete What-If",
	AddEvent => "Add Event",
	EditEvent => "Edit Event",
	RemoveEvent => "Remove Event",

	ImportProposal => "Add Suggestion",
	ApproveChange => "Approve Suggestion",
	ApproveChanges => "Approve Suggestions",
	RejectChange => "Dismiss Suggestion",
	RejectChanges => "Dismiss Suggestions",
	RemoveProposal => "Remove Suggestion",

	UpgradeToVeritasFeatures => "Upgrade to Veritas Features",
	RevertUpgrade => "Revert Upgrade",
}

#[cfg(test)]
mod tests {
	use std::collections::HashSet;

	use super::UndoName;

	const LOWERCASE_WORDS: &[&str] = &["a", "and", "as", "for", "from", "in", "into", "the", "to"];

	#[test]
	fn every_title_is_unique() {
		let titles: HashSet<_> = UndoName::ALL.iter().map(|name| name.title()).collect();
		assert_eq!(titles.len(), UndoName::ALL.len());
	}

	#[test]
	fn every_title_is_title_case_with_no_amount() {
		for name in UndoName::ALL {
			let title = name.title();
			assert!(
				title
					.chars()
					.all(|c| c.is_ascii_alphabetic() || c == ' ' || c == '-'),
				"{title} holds only letters, spaces and hyphens, so no amount or currency"
			);
			for (index, word) in title.split(' ').enumerate() {
				let lowercase_allowed = index > 0 && LOWERCASE_WORDS.contains(&word);
				let capitalized = word
					.split('-')
					.all(|part| part.starts_with(|c: char| c.is_ascii_uppercase()));
				assert!(
					capitalized || lowercase_allowed,
					"{title}: \"{word}\" is capitalized"
				);
			}
		}
	}

	#[test]
	fn every_title_starts_with_a_verb() {
		const VERBS: &[&str] = &[
			"Add",
			"Apply",
			"Approve",
			"Archive",
			"Assign",
			"Bring",
			"Change",
			"Check",
			"Close",
			"Configure",
			"Cover",
			"Create",
			"Delete",
			"Dismiss",
			"Duplicate",
			"Edit",
			"End",
			"Favorite",
			"File",
			"Find",
			"Finish",
			"Fund",
			"Hide",
			"Hold",
			"Import",
			"Keep",
			"Learn",
			"Make",
			"Mark",
			"Merge",
			"Move",
			"Pause",
			"Pin",
			"Post",
			"Put",
			"Record",
			"Reload",
			"Remove",
			"Rename",
			"Reopen",
			"Reset",
			"Resume",
			"Revert",
			"Roll",
			"Save",
			"Set",
			"Show",
			"Skip",
			"Split",
			"Stop",
			"Turn",
			"Unfavorite",
			"Unlock",
			"Unpin",
			"Update",
			"Upgrade",
		];
		for name in UndoName::ALL {
			let verb = name.title().split(' ').next().unwrap_or_default();
			assert!(VERBS.contains(&verb), "{} starts with a verb", name.title());
		}
	}
}
