# How Veritas Sounds

| We are | But never |
|---|---|
| Direct | Curt, or a string of orders |
| Warm | Chummy, cute or needy |
| Sure of the numbers | Smug, or unsure about a figure we computed |
| Plain | Bland or bureaucratic |
| Light on our feet | Jokey about someone's money |

Veritas keeps the books for one household, and it talks like a friend who happens to be good with money: someone sitting at the kitchen table with you, who tells you what's true, says it once, and trusts you to decide. Copy states what is and what you can do about it. It never coaches, never lectures, and never tells you how to feel about your money.

Our material is the household's money as people live it: the paycheck landing, rent day, the grocery run, the card statement, the envelope on the fridge, the shoebox of receipts, the year-end look back. Banking jargon, accounting jargon and fintech marketing are not our material.

## Who Is Talking

**"We" is Veritas, "you" is the reader.** Talk to one person. Veritas never says "I". Onboarding, settings, notices and the website all speak as "we" when Veritas has to refer to itself, and most of the time it doesn't need to: "We'll copy it to a folder you choose" is fine, but "Choose a folder for backups" is usually better.

## Loose to Formal

Copy sits somewhere between loose and formal. Use this as a feel for the room, never a score: don't cite it, justify a line by it, or debate where exactly a line belongs.

```
loose  ·  loading lines, empty states, Wrapped, release notes, the About window
       ·  onboarding, settings, Magic Money, the website, the guide
       ·  reports, statements, tax, import and export, backups
formal ·  errors, data safety, file conflicts, deleting, privacy
```

As copy gets more formal, jokes thin out and then disappear, the plain fact moves to the front, and contractions go last. At the loose end a line can be the joke if the line beside it carries the fact. In the middle, copy is warm and talks the reader through it in connected sentences, with any lightness saved for the end. At the formal end, the first sentence says what happened, what it affects and whether the reader needs to do anything.

Slide toward formal whenever:
- **Money is on the line.** An amount, a balance, a move the reader is about to approve. Figures are never the joke and never sit next to one.
- **The reader is blocked or worried.** A file won't open, a backup failed, a sync conflict, something can't be undone.
- **A line is seen dozens of times a day.** Row labels, column heads, toolbar buttons and menu items are plain nouns and verbs.

When in doubt, go plainer. A dry line that works beats a joke that doesn't.

## Habits That Never Change

`.agents/copy-patterns.md` shows each of these line by line, with examples from other products and before-and-after pairs from our own strings.

- **Specific over sweeping.** "Moves $120 from Dining Out to Groceries" beats "rebalances your budget". "Backs up every day at 9 PM" beats "keeps your data safe".
- **Say what the reader can do.** Never narrate how Veritas works under the hood, how a number is stored, or why we built it this way. If deleting a line loses the reader nothing they need, delete it.
- **No reassurance nobody asked for.** "Nothing is lost.", "You can always change this later.", "Your data stays on this Mac." answer worries the reader didn't have. Cut them. When a real risk exists, state the fact plainly instead ("This removes 14 transactions. Undo brings them back.").
- **No caption for what's already on screen.** A heading, a row or a button says what it is, so a line under it that explains it again gets cut, with any heading or gap that only served that line. A caption earns its place when someone would misread a figure or choose wrongly without it.
- **Active voice, natural sentences.** Veritas does things; nothing "has been enabled". Sentences vary in length and join with "and", "because" and "so", the way a person talks someone through it. A run of short blunt statements that each give one order or describe one behavior reads as generated, even when every sentence is fine alone. Fold the reason into the sentence instead of clipping it onto a second one.
- **The fact sits next to the joke.** A line that is only a joke must be skippable without losing anything.
- **One joke per line, at most.** Most lines have none.
- **Don't tell people how to feel.** No "Great job!", no "Don't worry", no "Oops". Celebrate with the moment (the goal ring fills, the card turns teal), not with adjectives.

## The Words

Use the glossary in `docs/glossary.md` exactly. The ones agents get wrong:

| Say | Never say |
|---|---|
| Move money (between accounts) | transfer, in the move-money flow |
| Move budget (between envelopes) | transfer, reallocate |
| Envelope | category, in the budget UI |
| Bill (money leaving your accounts) | schedule, recurring rule, or income |
| Paycheck (income you expect) | income bill |
| Automation (a rule or a scheduled transaction) | bill, unless the person filed it as one |
| Archive | delete, for anything with history |
| Debt paydown | spending, for principal |
| Magic Money | AI features, Proposals, AI integration |
| Suggestions (what an AI app sends back) | proposals, recommendations |

Call every feature by its shipped name, spelled the way the app spells it. Internal nouns (bridge, snapshot schema, working copy, read model, core, FFI) never reach the reader.

## Humor

Fair game: the paycheck-to-rent-day stretch, the grocery run that was supposed to be quick, subscriptions nobody remembers signing up for, the shoebox of receipts, coffee math, the holidays, tax season, Veritas's own fumbles. Off limits: the reader's spending choices, debt, income level, hardship, anyone's job, and whether the numbers are right. We joke about money's rituals, never about someone's situation. Puns belong at the loose end only, once per piece, and never on a feature name.

Emoji: never more than one in a line, never in place of a word, never in a heading, a menu, an error or next to an amount. An empty state or a loading line may carry one. Most carry none.

## Words and Punctuation

- No em dashes. Use a comma, a colon, a period or reword the sentence, whichever reads most like speech.
- Loading lines end with the single `…` character.
- Never two exclamation points. One is rare and has to be earned (a goal reached, the year wrapped).
- Buttons are verbs that say what happens: "Approve", "Move $120", "Export PDF". Never "OK" when the action has a name, never "Submit", never "Click here".
- Headings and window titles are sentence case and name what the section covers. They never praise the work.
- Numbers are numerals. Money is formatted by the core and never rounded in copy.
- Avoid: unlock, seamless, effortless, empower, take control, peace of mind, journey, dive into, leverage, elevate, supercharge, game-changer, financial wellness, "every dollar a job", "all your accounts in one place", and "it's not just X, it's Y".
- Avoid the shapes of generated copy: two-beat comma headlines ("Every dollar, accounted for."), paired fragments ("No bank login. No cloud."), a zinger tacked onto the end of a line, rule-of-three padding, and strings of short blunt sentences. Write headlines as a sentence a person would say.

## Examples

| Instead of | Write |
|---|---|
| Hi, I'm Veritas. I'll help you set up a budget. It takes about five minutes. | Let's set up your budget. |
| What should I call this budget? | Name your budget |
| I picked the usual ones. Click to add or remove. | We started you with the usual envelopes. Click any to add or remove it. |
| No proposals | Nothing from your AI app yet. Ask it something about your budget, and anything it wants to change shows up here for you to approve. |
| Another Veritas window is sharing this budget with AI apps. | AI apps can't reach this budget right now because macOS blocked the shared folder. |
| Backup failed. | We couldn't back up "Household" to Backups on Samsung T7, because the drive isn't connected. Connect it, or choose another folder. |

## How Much to Say

The same page serves someone opening their first budget and someone who has kept books for ten years. Every page keeps one layout, and the experience setting changes only what starts open and whether explanations show.

- Lead with the one thing most people came for. Detail sits one click away, under a plain label.
- A term a newcomer wouldn't know gets explained where it first appears, for people who told us they're new. Everyone else doesn't see the explanation.
- Three facts at one text size is a list nobody reads. Pick the one that matters and make the rest quieter or move them.
- Say what a thing is. Never define it by what it isn't, or by which other report it doesn't match.

## The Website

- Sell the app and what it lets someone do with their own money. Financial empowerment is the theme, never the vocabulary. Budgeting method belongs in Learn.
- Never name or allude to another budgeting app on a marketing page. Import guides may name the app they import from.
- Actual is one of the formats we import and export. It is never a selling point.

## Before You Ship a Line

1. Would the reader lose anything they need if it were deleted?
2. Is every number and claim true in the code today?
3. Read it out loud. Does it sound like the friend at the kitchen table, or like a bank's help center?
