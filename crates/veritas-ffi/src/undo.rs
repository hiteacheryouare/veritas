use veritas_session::UndoName;

use crate::accounts::TransactionDraft;
use crate::bills::BillFiling;
use crate::{Command, FfiError, guard};

/// v28. What the Edit menu calls `command`'s undo step, "Set Budget" for
/// "Undo Set Budget". `SessionState.undoName` names the step on the stack;
/// this names one before it runs, for a shell without the core's stack.
/// `transfer_payee_ids` are the budget's transfer payees, so a transfer
/// reads "Move Money" as it does on the stack.
#[uniffi::export(default(transfer_payee_ids = []))]
pub fn undo_name(command: Command, transfer_payee_ids: Vec<String>) -> Result<String, FfiError> {
	guard(|| {
		let name = command.undo_kind(|payee_id| transfer_payee_ids.iter().any(|id| id == payee_id));
		Ok(name.title().to_owned())
	})
}

impl Command {
	/// Anything the Move money sheet saves in one step is "Move Money": a
	/// transaction whose payee is a transfer payee, with or without "What is
	/// this?", and a loan payment.
	#[deny(clippy::wildcard_enum_match_arm)]
	pub(crate) fn undo_kind(&self, is_transfer_payee: impl Fn(&str) -> bool) -> UndoName {
		let moves_money =
			|draft: &TransactionDraft| draft.payee_id.as_deref().is_some_and(&is_transfer_payee);
		match self {
			Command::SetBudget { .. } => UndoName::SetBudget,
			Command::MoveBudget { .. } => UndoName::MoveBudget,
			Command::CoverOverspending { .. } | Command::CoverFromSeveral { .. } => {
				UndoName::CoverOverspending
			}
			Command::HoldForNextMonth { .. } => UndoName::HoldForNextMonth,
			Command::ResetHold { .. } => UndoName::ResetHold,
			Command::AssignToUnderfunded { .. } => UndoName::AssignToUnderfunded,
			Command::FundGoalsMonthly { .. } => UndoName::FundGoals,
			Command::AssignWithholding { .. } => UndoName::AssignWithholding,
			Command::SetCarryover { .. } => UndoName::RollOverOverspending,
			Command::SetCategoryNote { .. }
			| Command::SetCategoryGroupNote { .. }
			| Command::SetAccountNote { .. } => UndoName::EditNote,
			Command::ImportTransactions { .. } | Command::ImportCsv { .. } => {
				UndoName::ImportTransactions
			}

			Command::CreateCategory { .. } | Command::CreateKindCategory { .. } => {
				UndoName::AddEnvelope
			}
			Command::RenameCategory { .. } => UndoName::RenameEnvelope,
			Command::MoveCategory { .. } => UndoName::MoveEnvelope,
			Command::SetCategoryHidden { hidden: true, .. } => UndoName::HideEnvelope,
			Command::SetCategoryHidden { hidden: false, .. }
			| Command::ReviveKindCategory { .. } => UndoName::ShowEnvelope,
			Command::ArchiveCategory { .. } => UndoName::ArchiveEnvelope,
			Command::CloseEnvelope { .. } => UndoName::CloseEnvelope,
			Command::DeleteCategory { .. } => UndoName::DeleteEnvelope,
			Command::DeleteCategoryMovingHistory { .. } => UndoName::DeleteAndMoveHistory,
			Command::SetCategoryKind { .. } => UndoName::ChangeKind,
			Command::SetCategoryEmoji { .. } => UndoName::ChangeEmoji,
			Command::CreateCategoryGroup { .. } => UndoName::AddGroup,
			Command::RenameCategoryGroup { .. } => UndoName::RenameGroup,
			Command::MoveCategoryGroup { .. } => UndoName::MoveGroup,
			Command::SetCategoryGroupHidden { hidden: true, .. } => UndoName::HideGroup,
			Command::SetCategoryGroupHidden { hidden: false, .. } => UndoName::ShowGroup,

			Command::CreateGoal { .. } => UndoName::CreateGoal,
			Command::CloseGoal { .. } => UndoName::CloseGoal,
			Command::ReopenGoal { .. } => UndoName::ReopenGoal,
			Command::DismissGoalActivity { .. } => UndoName::DismissNotice,
			Command::RetargetGoal { .. } => UndoName::ChangeTarget,
			Command::SetGoalIcon { .. } => UndoName::ChangeIcon,

			Command::CreateAccount { .. } => UndoName::AddAccount,
			Command::RenameAccount { .. } => UndoName::RenameAccount,
			Command::MoveAccount { .. } => UndoName::MoveAccount,
			Command::SetAccountOffBudget {
				off_budget: true, ..
			} => UndoName::MoveOffBudget,
			Command::SetAccountOffBudget {
				off_budget: false, ..
			} => UndoName::MoveOnBudget,
			Command::SetAccountGroup { .. } => UndoName::ChangeAccountGroup,
			Command::CreateAccountGroup { .. } => UndoName::AddAccountGroup,
			Command::RenameAccountGroup { .. } => UndoName::RenameAccountGroup,
			Command::MoveAccountGroup { .. } => UndoName::MoveAccountGroup,
			Command::DeleteAccountGroup { .. } => UndoName::DeleteAccountGroup,
			Command::SetAccountIdentity { .. } => UndoName::ChangePicture,
			Command::CloseAccount { .. } => UndoName::CloseAccount,
			Command::ReopenAccount { .. } => UndoName::ReopenAccount,
			Command::SetLoanTerms { .. } => UndoName::EditLoanDetails,
			Command::SetAccountType { .. } => UndoName::SetAccountType,
			Command::SetAssetValue { .. } | Command::SetStatementValue { .. } => {
				UndoName::UpdateValue
			}
			Command::EditAssetValue { .. } => UndoName::EditValue,
			Command::DeleteAssetValue { .. } => UndoName::DeleteValue,
			Command::SetAssetValueCadence { .. } => UndoName::ChangeUpdateCadence,
			Command::UpdateAssetValues { .. } => UndoName::UpdateValues,
			Command::CloseValuedAccount { .. } => UndoName::CloseAccount,
			Command::RecordLoanPayment { .. } => UndoName::MoveMoney,

			Command::AddTransaction { transaction }
			| Command::EditTransaction { transaction, .. }
			| Command::SaveTransactionWithEnvelope { transaction, .. }
				if moves_money(transaction) =>
			{
				UndoName::MoveMoney
			}
			Command::AddTransaction { .. } => UndoName::AddTransaction,
			Command::EditTransaction { .. } => UndoName::EditTransaction,
			Command::SaveTransactionWithEnvelope {
				transaction_id: None,
				..
			} => UndoName::AddTransaction,
			Command::SaveTransactionWithEnvelope {
				transaction_id: Some(_),
				..
			} => UndoName::EditTransaction,
			Command::FileTransaction { .. } => UndoName::EditTransaction,
			Command::DeleteTransaction { .. } => UndoName::DeleteTransaction,
			Command::DeleteTransactions { .. } => UndoName::DeleteTransactions,
			Command::DuplicateTransaction { .. } => UndoName::DuplicateTransaction,
			Command::SetCleared { cleared: true, .. } => UndoName::MarkCleared,
			Command::SetCleared { cleared: false, .. } => UndoName::MarkUncleared,
			Command::MakeTransfer { .. } => UndoName::MakeTransfer,
			Command::MakeTransfers { .. } => UndoName::MakeTransfers,
			Command::UnlockReconciled { .. } => UndoName::UnlockTransaction,
			Command::AddReconcileAdjustment { .. } => UndoName::AddAdjustment,
			Command::FinishReconcile { .. } => UndoName::FinishReconciling,

			Command::RenamePayee { .. } => UndoName::RenamePayee,
			Command::MergePayees { .. } => UndoName::MergePayees,
			Command::SetPayeeFavorite { favorite: true, .. } => UndoName::FavoritePayee,
			Command::SetPayeeFavorite {
				favorite: false, ..
			} => UndoName::UnfavoritePayee,
			Command::SetPayeeLearnCategories { learn: true, .. } => UndoName::LearnEnvelope,
			Command::SetPayeeLearnCategories { learn: false, .. } => UndoName::StopLearningEnvelope,

			Command::CreateBill { bill, .. }
			| Command::SaveBillWithEnvelope {
				bill_id: None,
				bill,
				..
			} => match bill.filed_as {
				Some(BillFiling::Scheduled) => UndoName::AddScheduledTransaction,
				Some(BillFiling::Paycheck) => UndoName::AddPaycheck,
				Some(BillFiling::Bill) | None => UndoName::AddBill,
			},
			Command::CreatePaycheckBill { .. } => UndoName::AddPaycheck,
			Command::FileBill { filing, .. } => match filing {
				BillFiling::Bill => UndoName::FileAsBill,
				BillFiling::Paycheck => UndoName::FileAsPaycheck,
				BillFiling::Scheduled => UndoName::FileAsScheduledTransaction,
			},
			Command::SetBillIcon { .. } => UndoName::ChangeIcon,
			Command::EditBill { bill, .. } | Command::SaveBillWithEnvelope { bill, .. }
				if bill
					.parties
					.as_ref()
					.is_some_and(|parties| parties.splits_interest) =>
			{
				UndoName::SplitOffInterest
			}
			Command::EditBill { .. } | Command::SaveBillWithEnvelope { .. } => UndoName::EditBill,
			Command::PauseBill { .. } => UndoName::PauseBill,
			Command::EndBill { .. } => UndoName::EndBill,
			Command::DeleteBill { .. } => UndoName::DeleteBill,
			Command::ResumeBill { .. } => UndoName::ResumeBill,
			Command::PayBill { .. } => UndoName::MarkPaid,
			Command::SkipBill { .. } => UndoName::SkipBill,
			Command::SetBillDateAmount { .. } => UndoName::EditBill,
			Command::PostBillNow { .. } => UndoName::PostBill,

			Command::CreateRule { .. } => UndoName::AddRule,
			Command::EditRule { .. } => UndoName::EditRule,
			Command::DeleteRule { .. } => UndoName::DeleteRule,
			Command::ApplyRule { .. } => UndoName::ApplyRule,

			Command::CreateCustomReport { .. } => UndoName::CreateReport,
			Command::SaveCustomReport { .. } => UndoName::SaveReport,
			Command::AddWidget { .. } | Command::DuplicateWidget { .. } => UndoName::AddWidget,
			Command::PlaceWidget { .. } | Command::MoveWidgetToPage { .. } => UndoName::MoveWidget,
			Command::RemoveWidget { .. } => UndoName::RemoveWidget,
			Command::SetWidgetConfig { .. } => UndoName::ConfigureWidget,
			Command::CreateDashboard { .. } => UndoName::CreateDashboard,
			Command::RenameDashboard { .. } => UndoName::RenameDashboard,
			Command::MoveDashboard { .. } => UndoName::MoveDashboard,
			Command::DeleteDashboard { .. } => UndoName::DeleteDashboard,

			Command::SetEntityName { .. } => UndoName::ChangeStatementName,
			Command::SetStatementPacket { .. } => UndoName::EditStatementPacket,
			Command::SetPins { .. } => UndoName::PinToSidebar,
			Command::MoveIntoFile { packets, pins } => {
				match (packets.is_empty(), pins.is_empty()) {
					(false, true) => UndoName::MovePackets,
					(true, _) => UndoName::MovePins,
					(false, false) => UndoName::MovePacketsAndPins,
				}
			}
			Command::SetCurrency { .. } => UndoName::ChangeCurrency,
			Command::SetNumberFormat { .. } => UndoName::ChangeNumberFormat,
			Command::SetHideFraction { .. } => UndoName::ChangeDecimalPlaces,
			Command::SetSymbolPosition { .. } => UndoName::ChangeSymbolPosition,
			Command::SetSymbolSpace { .. } => UndoName::ChangeSymbolSpacing,
			Command::SetCategoryTaxBucket { .. } => UndoName::ChangeTaxBucket,
			Command::SetTaxBuckets { .. } => UndoName::ChangeTaxBuckets,
			Command::SetTaxTag { .. } => UndoName::ChangeTaxTag,

			Command::SetTagColor { .. } => UndoName::SetTagColor,
			Command::CreateTag { .. } | Command::AddTag { .. } => UndoName::CreateTag,
			Command::RenameTag { .. } => UndoName::RenameTag,
			Command::SetTagDescription { .. } => UndoName::EditTagDescription,
			Command::SetTagsHidden { tags, hidden } => match (hidden, tags.len()) {
				(true, 1) => UndoName::HideTag,
				(true, _) => UndoName::HideTags,
				(false, 1) => UndoName::ShowTag,
				(false, _) => UndoName::ShowTags,
			},
			Command::DeleteTags { tags } if tags.len() == 1 => UndoName::DeleteTag,
			Command::DeleteTags { .. } => UndoName::DeleteTags,
			Command::DiscoverTags => UndoName::DiscoverTags,

			Command::Wallet { command, .. } => command.usual_name(),
			Command::Interest { command, .. } => command.usual_name(),

			Command::CreateScenario { .. } => UndoName::AddWhatIf,
			Command::RenameScenario { .. } => UndoName::RenameWhatIf,
			Command::DeleteScenario { .. } => UndoName::DeleteWhatIf,
			Command::AddScenarioEvent { .. } => UndoName::AddEvent,
			Command::EditScenarioEvent { .. } => UndoName::EditEvent,
			Command::RemoveScenarioEvent { .. } => UndoName::RemoveEvent,
		}
	}
}

#[cfg(test)]
mod tests {
	use super::undo_name;
	use crate::test_support::imported;
	use crate::{Command, SessionState, TransactionDraft, WalletCommand};

	fn names(state: &SessionState) -> (Option<&str>, Option<&str>) {
		(state.undo_name.as_deref(), state.redo_name.as_deref())
	}

	fn live_ids(core: &crate::session::Core<crate::session::NativeStore>) -> (String, String) {
		core.call(|session| {
			let data = session.data()?;
			let account = data.accounts.values().find(|account| !account.tombstone);
			let category = data
				.categories
				.values()
				.find(|category| !category.tombstone && !category.is_income);
			Ok((
				account
					.map(|account| account.id.to_string())
					.unwrap_or_default(),
				category
					.map(|category| category.id.to_string())
					.unwrap_or_default(),
			))
		})
		.unwrap()
	}

	#[test]
	fn the_shell_reads_what_undo_and_redo_will_do() {
		let (_scratch, core) = imported("small");
		let (account, category) = live_ids(&core);
		assert_eq!(names(&core.state().unwrap()), (None, None));

		core.perform(Command::RenameAccount {
			account_id: account,
			name: "Everyday".to_owned(),
		})
		.unwrap();
		core.perform(Command::SetCategoryNote {
			category_id: category,
			text: "Weekly shop".to_owned(),
		})
		.unwrap();
		assert_eq!(names(&core.state().unwrap()), (Some("Edit Note"), None));

		core.undo().unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(Some("Rename Account"), Some("Edit Note"))
		);
		core.undo().unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(None, Some("Rename Account"))
		);
		core.redo().unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(Some("Rename Account"), Some("Edit Note"))
		);
	}

	#[test]
	fn a_wallet_command_is_named_before_it_runs() {
		let name = |command| {
			let today = "2027-03-31".to_owned();
			undo_name(Command::Wallet { command, today }, Vec::new()).unwrap()
		};
		let card_id = || "g".to_owned();
		assert_eq!(
			name(WalletCommand::PutAway { card_id: card_id() }),
			"Put Away Card"
		);
		assert_eq!(
			name(WalletCommand::RemoveCard { card_id: card_id() }),
			"Remove Card"
		);
	}

	#[test]
	fn moving_money_between_accounts_is_named_move_money() {
		let (_scratch, core) = imported("small");
		let (from, transfer_payee, _) = transfer_ids(&core);
		assert!(
			!transfer_payee.is_empty(),
			"small has a transfer payee for each account"
		);

		core.perform(Command::AddTransaction {
			transaction: draft(&from, Some(&transfer_payee), None),
		})
		.unwrap();
		assert_eq!(names(&core.state().unwrap()), (Some("Move Money"), None));
		core.undo().unwrap();
		assert_eq!(names(&core.state().unwrap()), (None, Some("Move Money")));
		core.redo().unwrap();
		assert_eq!(names(&core.state().unwrap()), (Some("Move Money"), None));

		let moved = core
			.call(|session| {
				Ok(session
					.data()?
					.transactions
					.values()
					.find(|row| {
						!row.tombstone
							&& row.account.as_str() == from
							&& row
								.payee
								.as_ref()
								.is_some_and(|payee| payee.as_str() == transfer_payee)
					})
					.map(|row| row.id.to_string()))
			})
			.unwrap()
			.unwrap();
		let mut edited = draft(&from, Some(&transfer_payee), None);
		edited.amount = -3_000;
		core.perform(Command::EditTransaction {
			transaction_id: moved,
			transaction: edited,
		})
		.unwrap();
		assert_eq!(names(&core.state().unwrap()), (Some("Move Money"), None));

		core.perform(Command::AddTransaction {
			transaction: draft(&from, None, Some("Corner Shop")),
		})
		.unwrap();
		assert_eq!(
			names(&core.state().unwrap()),
			(Some("Add Transaction"), None),
			"a plain purchase is still Add Transaction"
		);
	}

	#[test]
	fn the_free_function_names_a_transfer_from_the_payees_it_is_given() {
		let add = |payee: &str| Command::AddTransaction {
			transaction: draft("checking", Some(payee), None),
		};
		let transfers = vec!["to-savings".to_owned()];
		assert_eq!(
			undo_name(add("to-savings"), transfers.clone()).unwrap(),
			"Move Money"
		);
		assert_eq!(
			undo_name(add("grocer"), transfers.clone()).unwrap(),
			"Add Transaction"
		);
		assert_eq!(
			undo_name(add("to-savings"), Vec::new()).unwrap(),
			"Add Transaction"
		);
		let filed =
			|transaction_id: Option<&str>, payee: &str| Command::SaveTransactionWithEnvelope {
				envelope: crate::EnvelopeChange::SetKind {
					category_id: "c".to_owned(),
					kind: crate::money::CategoryKind::Savings,
				},
				transaction_id: transaction_id.map(ToOwned::to_owned),
				transaction: draft("checking", Some(payee), None),
			};
		assert_eq!(
			undo_name(filed(Some("t"), "to-savings"), transfers.clone()).unwrap(),
			"Move Money"
		);
		assert_eq!(
			undo_name(filed(Some("t"), "grocer"), transfers.clone()).unwrap(),
			"Edit Transaction"
		);
		assert_eq!(
			undo_name(filed(None, "grocer"), transfers).unwrap(),
			"Add Transaction"
		);
	}

	#[test]
	fn a_loan_payment_from_the_move_money_sheet_is_move_money() {
		let payment = crate::LoanPaymentDraft {
			id: None,
			from_account_id: "checking".to_owned(),
			loan_account_id: "car-loan".to_owned(),
			date: "2026-11-14".to_owned(),
			total: 40_000,
			interest: 8_000,
			escrow: 0,
			fees: 0,
			principal_category_id: "debt".to_owned(),
			interest_category_id: Some("interest".to_owned()),
			escrow_category_id: None,
			fees_category_id: None,
			notes: None,
			cleared: false,
			fund_principal: false,
			sides: Vec::new(),
		};
		assert_eq!(
			undo_name(Command::RecordLoanPayment { payment }, Vec::new()).unwrap(),
			"Move Money"
		);
	}

	#[test]
	fn a_refused_command_names_nothing() {
		let (_scratch, core) = imported("small");
		assert!(
			core.perform(Command::RenameAccount {
				account_id: "no-such-account".to_owned(),
				name: "Anything".to_owned(),
			})
			.is_err()
		);
		assert_eq!(names(&core.state().unwrap()), (None, None));
	}

	#[test]
	fn a_toggle_is_named_for_the_way_it_went() {
		let name = |command| undo_name(command, Vec::new()).unwrap();
		let hidden = |hidden| Command::SetCategoryHidden {
			category_id: "c".to_owned(),
			hidden,
		};
		assert_eq!(name(hidden(true)), "Hide Envelope");
		assert_eq!(name(hidden(false)), "Show Envelope");
		let cleared = |cleared| Command::SetCleared {
			transaction_ids: vec!["t".to_owned()],
			cleared,
		};
		assert_eq!(name(cleared(true)), "Mark Cleared");
		assert_eq!(name(cleared(false)), "Mark Uncleared");
		let off_budget = |off_budget| Command::SetAccountOffBudget {
			account_id: "a".to_owned(),
			off_budget,
			interest_category_id: None,
		};
		assert_eq!(name(off_budget(true)), "Move Off Budget");
		assert_eq!(name(off_budget(false)), "Move On Budget");
		let tags = |count| vec!["t".to_owned(); count];
		let tags_hidden = |count, hidden| Command::SetTagsHidden {
			tags: tags(count),
			hidden,
		};
		assert_eq!(name(tags_hidden(1, true)), "Hide Tag");
		assert_eq!(name(tags_hidden(1, false)), "Show Tag");
		assert_eq!(name(tags_hidden(2, true)), "Hide Tags");
		assert_eq!(name(tags_hidden(2, false)), "Show Tags");
		assert_eq!(name(Command::DeleteTags { tags: tags(1) }), "Delete Tag");
		assert_eq!(name(Command::DeleteTags { tags: tags(2) }), "Delete Tags");
		assert_eq!(
			name(Command::SetCategoryGroupNote {
				group_id: "g".to_owned(),
				text: String::new(),
			}),
			"Edit Note"
		);
	}

	#[test]
	fn moving_a_dashboard_page_is_named_for_the_move() {
		let command = Command::MoveDashboard {
			page_id: "page".to_owned(),
			before_page_id: None,
		};
		assert_eq!(undo_name(command, Vec::new()).unwrap(), "Move Dashboard");
	}

	#[test]
	fn the_budget_screens_actions_are_named_as_the_buttons_read() {
		let month = crate::Month {
			year: 2026,
			month: 11,
		};
		let cases = [
			(
				Command::SetBudget {
					month,
					category_id: "c".to_owned(),
					amount: 5_000,
				},
				"Set Budget",
			),
			(
				Command::MoveBudget {
					month,
					amount: 5_000,
					from_category_id: None,
					to_category_id: Some("c".to_owned()),
				},
				"Move Budget",
			),
			(
				Command::CoverOverspending {
					month,
					category_id: "c".to_owned(),
					from_category_id: None,
					amount: None,
				},
				"Cover Overspending",
			),
			(
				Command::CoverFromSeveral {
					month,
					category_id: "c".to_owned(),
					rows: Vec::new(),
				},
				"Cover Overspending",
			),
			(
				Command::CloseEnvelope {
					category_id: "c".to_owned(),
					balance: 0,
					rows: Vec::new(),
					move_later_to: None,
				},
				"Close Envelope",
			),
			(
				Command::HoldForNextMonth {
					month,
					amount: 5_000,
				},
				"Hold for Next Month",
			),
			(Command::ResetHold { month }, "Reset Hold"),
			(
				Command::AssignToUnderfunded { month },
				"Assign to Underfunded",
			),
			(Command::FundGoalsMonthly { month }, "Fund Goals"),
			(
				Command::AssignWithholding {
					transaction_id: "t".to_owned(),
				},
				"Assign Withholding",
			),
		];
		for (command, title) in cases {
			assert_eq!(undo_name(command, Vec::new()).unwrap(), title);
		}
	}

	/// A live account, the transfer payee of another live on-budget account,
	/// and that other account's id.
	fn transfer_ids(
		core: &crate::session::Core<crate::session::NativeStore>,
	) -> (String, String, String) {
		core.call(|session| {
			let data = session.data()?;
			let open: Vec<_> = data
				.accounts
				.values()
				.filter(|account| !account.tombstone && !account.closed && !account.off_budget)
				.collect();
			let (from, to) = (open[0], open[1]);
			let payee = data
				.payees
				.values()
				.find(|payee| !payee.tombstone && payee.transfer_account.as_ref() == Some(&to.id));
			Ok((
				from.id.to_string(),
				payee.map(|payee| payee.id.to_string()).unwrap_or_default(),
				to.id.to_string(),
			))
		})
		.unwrap()
	}

	fn draft(account: &str, payee: Option<&str>, payee_name: Option<&str>) -> TransactionDraft {
		TransactionDraft {
			id: None,
			account_id: account.to_owned(),
			date: "2026-11-14".to_owned(),
			amount: -2_500,
			payee_id: payee.map(ToOwned::to_owned),
			payee_name: payee_name.map(ToOwned::to_owned),
			category_id: None,
			notes: None,
			cleared: false,
			splits: Vec::new(),
		}
	}
}
