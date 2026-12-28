#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! R-ACC: what an account shows beside its name and what emoji a category
//! carries, through the exported API: the monogram default, each choice and
//! its priority, refusals, one undo step per edit, a reopen, and Actual's own
//! tables never holding any of it.

#[path = "support/children.rs"]
mod children;

use std::future::Future;
use std::path::Path;
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	AccountIdentityPick, AccountIdentityShown, AccountIdentityView, CancelToken, CategoryEmojiPick,
	CategoryEmojiSource, CategoryEmojiView, Command, EntityKind, FfiError, Month, Session,
};

const TODAY: &str = "2026-11-13";
const NOVEMBER: Month = Month {
	year: 2026,
	month: 11,
};
const CHECKING: &str = "0a1c000f-c328-42b8-8966-a4be59a2504b";
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(std::path::PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-identity-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn budget(&self) -> String {
		self.0.join("budget").display().to_string()
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn import(scratch: &Scratch) -> Arc<Session> {
	let fixture = Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic/all-features.zip")
		.display()
		.to_string();
	let session = block_on(Session::import_actual_zip(
		fixture,
		scratch.budget(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.budget_month(NOVEMBER, TODAY.to_owned()).unwrap();
	session
}

fn reopen(scratch: &Scratch, session: Arc<Session>) -> Arc<Session> {
	session.close().unwrap();
	children::while_no_child_starts(|| {
		block_on(Session::open(
			scratch.budget(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	})
}

fn png(width: u32, height: u32) -> Vec<u8> {
	let mut bytes = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
	bytes.extend_from_slice(b"IHDR");
	bytes.extend_from_slice(&width.to_be_bytes());
	bytes.extend_from_slice(&height.to_be_bytes());
	bytes.extend_from_slice(&[8, 6, 0, 0, 0]);
	bytes
}

fn identity(session: &Session, account: &str) -> AccountIdentityView {
	session
		.account_identities()
		.unwrap()
		.into_iter()
		.find(|view| view.account_id == account)
		.unwrap()
}

fn emoji(session: &Session, category: &str) -> CategoryEmojiView {
	session
		.category_emojis()
		.unwrap()
		.into_iter()
		.find(|view| view.category_id == category)
		.unwrap()
}

fn pick(account: &str, pick: AccountIdentityPick) -> Command {
	Command::SetAccountIdentity {
		account_id: account.to_owned(),
		pick,
	}
}

fn account_name(session: &Session, account: &str) -> String {
	session
		.overview(TODAY.to_owned())
		.unwrap()
		.groups
		.iter()
		.flat_map(|group| group.accounts.iter())
		.find(|summary| summary.id == account)
		.unwrap()
		.name
		.clone()
}

#[test]
fn an_account_shows_its_initials_until_one_choice_replaces_them_r_acc() {
	let scratch = Scratch::new("account");
	let session = import(&scratch);
	let name = account_name(&session, CHECKING);

	let start = identity(&session, CHECKING);
	assert!(!start.chosen);
	let AccountIdentityShown::Monogram { initials } = &start.shown else {
		panic!("{:?}", start.shown)
	};
	assert_eq!(
		initials,
		&veritas_ffi::account_monogram(name.clone()).unwrap()
	);

	let emoji_pick = AccountIdentityPick::Emoji {
		emoji: "🏦".to_owned(),
	};
	let change = session.perform(pick(CHECKING, emoji_pick.clone())).unwrap();
	assert!(change.entities.iter().any(|entity| {
		entity.kind == EntityKind::AccountIdentity && entity.id.as_deref() == Some(CHECKING)
	}));
	assert_eq!(
		identity(&session, CHECKING).shown,
		AccountIdentityShown::Emoji {
			emoji: "🏦".to_owned()
		}
	);
	assert!(
		session
			.perform(pick(CHECKING, emoji_pick))
			.unwrap()
			.entities
			.is_empty(),
		"the same pick writes nothing"
	);

	let logo = session
		.perform(pick(
			CHECKING,
			AccountIdentityPick::Logo {
				logo_id: "chase".to_owned(),
			},
		))
		.unwrap();
	assert!(!logo.entities.is_empty());
	assert_eq!(
		identity(&session, CHECKING).shown,
		AccountIdentityShown::Logo {
			logo_id: "chase".to_owned()
		},
		"a pick replaces the emoji"
	);

	let upload = png(128, 128);
	session
		.perform(pick(
			CHECKING,
			AccountIdentityPick::Image {
				png: upload.clone(),
			},
		))
		.unwrap();
	assert_eq!(
		identity(&session, CHECKING).shown,
		AccountIdentityShown::Image {
			png: upload.clone()
		}
	);

	let session = reopen(&scratch, session);
	assert_eq!(
		identity(&session, CHECKING).shown,
		AccountIdentityShown::Image { png: upload },
		"the image comes back from the file"
	);
	assert_eq!(
		account_name(&session, CHECKING),
		name,
		"the name is never changed"
	);

	let logo_pick = AccountIdentityPick::Logo {
		logo_id: "chase".to_owned(),
	};
	session.perform(pick(CHECKING, logo_pick)).unwrap();
	session
		.perform(pick(
			CHECKING,
			AccountIdentityPick::Emoji {
				emoji: "💳".to_owned(),
			},
		))
		.unwrap();
	session.undo().unwrap();
	assert!(
		matches!(
			identity(&session, CHECKING).shown,
			AccountIdentityShown::Logo { .. }
		),
		"one undo step"
	);
	session.undo().unwrap();
	assert!(matches!(
		identity(&session, CHECKING).shown,
		AccountIdentityShown::Image { .. }
	));
	session.redo().unwrap();
	assert!(matches!(
		identity(&session, CHECKING).shown,
		AccountIdentityShown::Logo { .. }
	));

	session
		.perform(pick(CHECKING, AccountIdentityPick::Monogram))
		.unwrap();
	assert!(
		!identity(&session, CHECKING).chosen,
		"Monogram removes the row"
	);
}

#[test]
fn a_pick_the_core_wouldnt_store_is_refused_and_writes_nothing_r_acc() {
	let scratch = Scratch::new("refused");
	let session = import(&scratch);
	for refused in [
		AccountIdentityPick::Emoji {
			emoji: "🏦🏦".to_owned(),
		},
		AccountIdentityPick::Emoji {
			emoji: "bank".to_owned(),
		},
		AccountIdentityPick::Emoji {
			emoji: String::new(),
		},
		AccountIdentityPick::Logo {
			logo_id: "not-a-bank".to_owned(),
		},
		AccountIdentityPick::Image { png: png(129, 10) },
		AccountIdentityPick::Image { png: png(0, 10) },
		AccountIdentityPick::Image {
			png: b"GIF89a not a png at all, but long enough".to_vec(),
		},
		AccountIdentityPick::Image {
			png: vec![0; 130 * 1024],
		},
	] {
		assert!(
			matches!(
				session.perform(pick(CHECKING, refused.clone())),
				Err(FfiError::Invalid { .. })
			),
			"{refused:?}"
		);
	}
	assert!(matches!(
		session.perform(pick(
			"no-such-account",
			AccountIdentityPick::Emoji {
				emoji: "🏦".to_owned()
			}
		)),
		Err(FfiError::NotFound { .. })
	));
	assert!(!identity(&session, CHECKING).chosen);
	assert!(!session.state().unwrap().can_undo);
}

#[test]
fn a_category_shows_its_suggestion_until_the_user_changes_or_clears_it_r_acc() {
	let scratch = Scratch::new("category");
	let session = import(&scratch);

	let start = emoji(&session, GROCERIES);
	assert_eq!(start.source, CategoryEmojiSource::Suggested);
	assert_eq!(start.emoji.as_deref(), Some("🛒"));

	let set = |session: &Session, pick: CategoryEmojiPick| {
		session
			.perform(Command::SetCategoryEmoji {
				category_id: GROCERIES.to_owned(),
				pick,
			})
			.unwrap()
	};
	let change = set(
		&session,
		CategoryEmojiPick::Emoji {
			emoji: "🥕".to_owned(),
		},
	);
	assert!(change.entities.iter().any(|entity| {
		entity.kind == EntityKind::CategoryEmoji && entity.id.as_deref() == Some(GROCERIES)
	}));
	let chosen = emoji(&session, GROCERIES);
	assert_eq!(
		(chosen.emoji.as_deref(), chosen.source),
		(Some("🥕"), CategoryEmojiSource::Chosen)
	);

	set(&session, CategoryEmojiPick::None);
	let cleared = emoji(&session, GROCERIES);
	assert_eq!(
		(cleared.emoji, cleared.source),
		(None, CategoryEmojiSource::Cleared)
	);

	let session = reopen(&scratch, session);
	assert_eq!(
		emoji(&session, GROCERIES).source,
		CategoryEmojiSource::Cleared
	);

	set(
		&session,
		CategoryEmojiPick::Emoji {
			emoji: "🍎".to_owned(),
		},
	);
	session.undo().unwrap();
	assert_eq!(
		emoji(&session, GROCERIES).source,
		CategoryEmojiSource::Cleared
	);
	session.redo().unwrap();
	assert_eq!(emoji(&session, GROCERIES).emoji.as_deref(), Some("🍎"));
	set(&session, CategoryEmojiPick::Suggested);
	assert_eq!(
		emoji(&session, GROCERIES).source,
		CategoryEmojiSource::Suggested
	);
	session.undo().unwrap();
	assert_eq!(emoji(&session, GROCERIES).emoji.as_deref(), Some("🍎"));
	set(&session, CategoryEmojiPick::Suggested);

	assert!(matches!(
		session.perform(Command::SetCategoryEmoji {
			category_id: GROCERIES.to_owned(),
			pick: CategoryEmojiPick::Emoji {
				emoji: "two 🥕".to_owned()
			},
		}),
		Err(FfiError::Invalid { .. })
	));
	assert!(matches!(
		session.perform(Command::SetCategoryEmoji {
			category_id: "no-such-category".to_owned(),
			pick: CategoryEmojiPick::None,
		}),
		Err(FfiError::NotFound { .. })
	));
}
