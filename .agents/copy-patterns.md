# Copy Patterns

VOICE.md says how Veritas sounds. This file shows how to get there, line by line, with examples from products that write well and from our own strings. Every "Before" is a real Veritas string; `.agents/copy-audit.md` has the rest.

The products we learn from share one habit: each line tells you what's in front of you, why it matters, and what you can do, in sentences that join up the way speech does. Instructions sit inside that context.

## 1. Titles name the thing or ask the question

A title tells you where you are. When it gives an order instead, the body has to give a second order, and the screen reads as two commands in a row. Name the thing, ask the question the screen answers, or state what's true. Most titles should be names. Save a question for a screen that really asks the reader to decide one thing, and don't put questions on back-to-back screens. "Name your budget" is the one imperative title VOICE.md keeps, because the screen holds nothing but that field.

Seen in:
- Shopify's empty states: "No customers yet" ([shopify.dev](https://shopify.dev/docs/api/app-home/patterns/compositions/empty-state.md))
- Microsoft's headings: "Not seeing what you want?" and "What can we help you find?" ([learn.microsoft.com](https://learn.microsoft.com/en-us/style-guide/scannable-content/headings))

| Before | After |
|---|---|
| Here's a paycheck. Drag it into the envelopes. | Where would you put this paycheck? |
| Drop your Actual budget here. | Your Actual export |
| Now place your money in envelopes. | This month's envelopes |
| Match the columns | Which column is which? |

## 2. The choppy imperative: title plus instruction fragments

This is the failure Ryan keeps pointing at. The title gives an order, the line underneath gives two more, and each one stands alone. Fix the title first, because once it stops ordering, the single instruction left in the body usually reads fine as it is. Then make sure the body is one connected sentence that carries its own reason.

Seen in:
- "Save time by creating a document template that includes the styles, formats, and page layouts that you use most often. Then use the template whenever you create a new document." ([Microsoft](https://learn.microsoft.com/en-us/style-guide/top-10-tips-style-voice)) It leads with the benefit and puts the instruction inside it.
- "Your email address is connected to 8 accounts. Set up a single login to switch between stores faster and log in less often." ([Shopify](https://shopify.dev/docs/apps/design/content/voice-and-tone)) First the situation, then the action, then what it gets you.

| Before | After |
|---|---|
| **Here's a paycheck. Drag it into the envelopes.** / Drop it on an envelope or click one to fill it, and keep going until nothing is left. | **Where would you put this paycheck?** / Drop it on an envelope or click one to fill it, and keep going until nothing is left. |
| **Bring in your bank file.** / An OFX, QFX or QIF file from your bank. You check what's in it before we add anything. | **Your bank file** / Choose the OFX, QFX or QIF file you downloaded, and you'll go through its transactions before we add any of them. |

## 3. Join sentences the way speech does

A string of short sentences that each give one order or one fact reads as generated, even when every sentence is fine alone. When two facts belong together, join them with "and", "because", "when", "once", "unless" or "so". Keep the length varied. A short sentence after a long one lands, but four short ones in a row clatter.

Seen in:
- "Apple Watch can detect when you're washing your hands and start a 20-second timer." ([Apple HIG](https://developer.apple.com/design/human-interface-guidelines/writing.md)) One sentence covers what it notices and what it does.

| Before | After |
|---|---|
| Cleared means a transaction has posted at your bank. Uncleared ones haven't yet. | A cleared transaction has posted at your bank, and an uncleared one hasn't yet. |
| 12 rows in this file. / 10 rows will be added. / 1 row was imported before and is left out. / 1 row matches an entry you made and is left out. | This file has 12 rows, and we'll add 10 of them. We're leaving out 1 that was imported before and 1 that matches an entry you made. |

## 4. One instruction per line, carrying its reason

An instruction is fine when it's the thing the reader came to do. Trouble starts when orders stack up ("Choose this. Then open that. Then choose the other.") or when an order is clipped onto the end of a fact with nothing connecting them. Give one action, say why, and point to a menu item instead of reciting a route through the app.

Seen in:
- Shopify: "Teach merchants the "why" and "how" behind actions." ([Shopify](https://shopify.dev/docs/apps/design/content/voice-and-tone))

| Before | After |
|---|---|
| That's a CSV. Choose an OFX, QFX or QIF file here. After setup, open the account and choose File › Import › Bank File (OFX, QFX, QIF)…, which reads CSVs too. | Setup reads OFX, QFX and QIF files. A CSV can come in once you're set up, from File › Import › Bank File (OFX, QFX, QIF)… with its account open. |
| Paste the snapshot into the chat, then paste its reply back here. | Any AI chat can work from a snapshot of this budget, and when you paste its reply back here, what it wants to change waits in Suggestions. |

## 5. "Here's…" only when you're handing something over

"Here's" is honest when the reader is about to get something they can use, like a tool, a list or a file. As a way to open a screen it's a stage whisper, and "That's…" is the same move. Name what's on the screen, or ask the question it answers.

Seen in:
- Things: "If you want to jump right in, here's a little link builder tool to get you started" ([Cultured Code](https://culturedcode.com/things/support/articles/2803573/)). The "here's" hands over an actual tool.

| Before | After |
|---|---|
| Here's what we found. / Check the counts against your old app before you go on. | Does this match your old budget? / These counts come from the file you chose, so it's worth comparing them with your old app before you go on. |
| That's a CSV. Choose an OFX, QFX or QIF file here. | Setup reads OFX, QFX and QIF files. |

## 6. Fragments are names, not explanations

Labels, buttons, column heads and titles are supposed to be short, so a fragment is fine there. A line that explains something needs a verb and a subject. An explanation written as a fragment makes the reader fill in the missing words.

Seen in:
- Microsoft: "Short sentences and fragments are easier to scan and read." ([Microsoft](https://learn.microsoft.com/en-us/style-guide/brand-voice-above-all-simple-human)) That holds for labels, buttons and headings, which people scan. An explanation gets read, so it needs a whole sentence.

| Before | After |
|---|---|
| Enter its value on the closing date (0 if gone). | Enter what it was worth on the closing date, or 0 if it's gone. |
| Will be created | Groups and envelopes we'll create |
| Couldn't preview: \(problem) | We couldn't preview this report. \(problem) |

## 7. Cut reassurance; state a fact where there's real doubt

Lines like "nothing is lost", "saving keeps them" and "stays on this Mac" answer a worry the reader didn't have, and they make the reader wonder whether they should worry. When a real risk exists, say exactly what happens. When the reader might be confused, say what's going on and nothing more.

Seen in:
- Shopify's don't is "Today's sales data might not be accurate, but don't worry…", which asks for trust without giving a fact. Its do opens with the fact: "Some of today's sales data hasn't been updated yet." ([Shopify](https://shopify.dev/docs/apps/design/content/voice-and-tone))

| Before | After |
|---|---|
| Some of this bill's settings can't be edited here, and saving keeps them. | Some of this bill's settings can't be edited here. |
| Shows the seasonal touches as they look on that day. Budget dates stay on today. | Shows the seasonal touches as they'd look on that day. |
| No extra help on screen. Tooltips still explain each control. | No extra help on screen, just the tooltip on each control. |
| Net income leaves out 18.32 of estimated interest earned in accounts off budget. | Cut the line. It explains what the total leaves out, and the statement's asterisk note is the only foot note it needs. |
| The amount changed, so check its escrow (on a mortgage bill that didn't post itself) | Last paid 2,040.00. The amount may not have changed at all, since extra paid last time looks the same, so give the one fact that's always true and let the figure beside it show the difference. |

## 8. Don't narrate the machinery

Readers need to know what a control does for them, not how Veritas stores, scales, computes or names things inside. Internal nouns (snapshot schema, table, entity, ID, model, legs, baseline) never reach the screen. A setting says what it does when it's on, and the reader can work out the rest.

Seen in:
- Apple: "Describe what it does when turned on, and people can infer the opposite." ([Apple HIG](https://developer.apple.com/design/human-interface-guidelines/writing.md))

| Before | After |
|---|---|
| The image is scaled down to fit 128 by 128 pixels and saved in the budget file. | Cut the line. |
| \(entity) "\(id)" doesn't exist. | That item no longer exists, so we couldn't change it. |
| Unpaired transfer legs | Transfers missing their other side (needs Fred) |

## 9. Say it once and stop

One or two sentences is enough for nearly everything. The body shouldn't repeat the title, and it shouldn't describe the button right under it. If a popover runs to eight sentences, most of them belong in the guide.

Seen in:
- Atlassian: "Keep messages one to two sentences long." and "Avoid repeating content from the title." ([Atlassian](https://atlassian.design/foundations/content/designing-messages/empty-state))

| Before | After |
|---|---|
| We worked out 36.64 (under the amount in the panel for editing January's interest) | Cut the line. The row that opened the panel already showed our figure, and the field shows the one being edited. |
| Every other date stays 120.00. (in the popover for changing one date's amount) | Cut the line. The menu item said "Change Amount for Feb 20…" and the popover's title says "Water on Feb 20". |
| A projection, not a promise. It runs \(runs) simulated lifetimes… (eight sentences) | This projects \(runs) simulated lifetimes from a fixed starting point, so the same settings always give the same answer. (The rest moves behind "How does this simulation work?", needs Fred.) |

## 10. Empty states say what lives here and how it gets filled

An empty screen is the first thing many people see in a part of the app. A short title names what's missing, and one sentence says what shows up here and where it comes from. The title can carry a little personality, as long as the sentence carries the fact.

Seen in:
- Shopify: "No customers yet" / "Import a customer list, or wait for customers to place their first order." ([shopify.dev](https://shopify.dev/docs/api/app-home/patterns/compositions/empty-state.md))
- Veritas already does this well: "Rent day isn't on here yet." / "Bills you add show here with their next due date."

| Before | After |
|---|---|
| No events yet. Add one to change the forecast. | Add an event, like a purchase or a raise, to see how it changes the forecast. |
| A goal is an envelope with a target amount and a date. | A goal is an envelope with a target amount, and a date to reach it by if you want one. |

## 11. Errors: what happened, then what to do

At the formal end of the ladder, the first sentence says what happened and the second says what the reader can do about it. Two plain sentences are right here, and this is the one place where "X. Do Y." is the correct shape. Use "we" for what Veritas couldn't do, and never blame the reader.

Seen in:
- Apple prefers "Choose a password with at least 8 characters." to "That password is too short" ([Apple HIG](https://developer.apple.com/design/human-interface-guidelines/writing.md)).
- "Product weight needs to be positive. Change the product weight to be greater than or equal to 0 and try again." ([Shopify](https://shopify.dev/docs/apps/design/content/voice-and-tone))

| Before | After |
|---|---|
| The last backup failed. \(problem) | We couldn't back up this budget. \(problem) |

## 12. A pinch of personality, never in place of the fact

Personality belongs at the loose end: loading lines, empty-state titles, Wrapped. It comes from the household's material (rent day, the shoebox, the fridge), not from adjectives or from telling the reader how to feel. When the moment is serious, keep a straight face.

Seen in:
- Monzo: "Add a pinch of humour, not a dollop" ([Monzo](https://monzo.com/tone-of-voice/))
- Atlassian: "Delight means little flourishes, not humor or being cheeky." ([Atlassian](https://atlassian.design/foundations/content/voice-tone))
- Mailchimp: "If you're unsure, keep a straight face." ([Mailchimp](https://styleguide.mailchimp.com/voice-and-tone/))

| Before | After |
|---|---|
| Nothing's due. Enjoy that. 🧾 | Cut it. It tells the reader how to feel, and "No bills on the calendar." already covers the quiet day. |

## 13. One name for each thing, and it's the glossary's

A reader who sees "Decline" in one place and "Dismiss" in another assumes they're different actions. The glossary in `docs/glossary.md` is binding: envelope, bill, paycheck, automation, move money, move budget, Magic Money, Suggestions (approved or dismissed). Plain words win over finance and developer jargon (ETA, legs, baseline, true/false).

| Before | After |
|---|---|
| Decline / Declined | Dismiss / Dismissed |
| No ETA yet | Too soon to say when |
| (deleted category) | (deleted envelope) |
| true / false | Yes / No |

## 14. "We" only when Veritas is clearly the one acting

Apple's HIG says to avoid "we" "because it may be unclear who the "we" in question refers to" ([Apple HIG](https://developer.apple.com/design/human-interface-guidelines/writing.md)). VOICE.md keeps "we", and the HIG's reason is the test: use "we" when Veritas did something or couldn't, and leave the pronoun out of labels and titles. "The model" and "Veritas" in the third person are both wrong in the app.

| Before | After |
|---|---|
| The file is damaged, so Veritas didn't import it. | We didn't import this file because it's damaged. |

## 15. Don't trade one tic for another

Rewrites made in bulk tend to grow a new habit. Watch for ", so" joining every pair of sentences ("X. Do Y." turned into "X, so do Y." is the same order with a comma), a question in every title, "Unlike X, this…" opening every caption, and sentences that chain three clauses to avoid a full stop. Joining sentences is meant to make them read like speech, not to get rid of periods. Read the screen out loud as a whole, not one line at a time.

| Before (an over-joined draft) | After |
|---|---|
| The forecast counts a deposit you type in yourself twice, because it isn't linked to this bill, so mark the bill Received when the money arrives instead. | Mark the bill Received when the money arrives. A deposit you type in yourself isn't linked to the bill, so the forecast would count it twice. (needs Fred) |
