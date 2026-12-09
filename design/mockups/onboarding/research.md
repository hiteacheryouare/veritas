# Research notes for the Veritas redesign

## Onboarding examples

**Duolingo.** You finish a real lesson before it asks for an account, and the account step is framed as saving your progress. Its former VP of Growth, Gina Gotthilf, said moving signup later raised daily active users (Taplytics puts it near 20%). A short set of questions comes first, and the screen says how many there are.
Borrow: the first thing a new user does is the product's core action, a real assignment of money, before any form. Say up front how long setup takes.

**Headspace.** Asks about meditation experience early and changes the path based on the answer. Puts a guided breathing exercise, an expanding and contracting circle, before the home screen. The team also cut steps that slowed people down (raw.studio case study).
Borrow: the experience question ("Have you budgeted this way before?") forks the flow. One live, animated object (the paycheck draining into envelopes) teaches the idea better than any paragraph.

**Arc.** Its "unboxing" teaches the browser's controls with game-design pacing (Input interview with Kristina Varshavskaya). Sensible defaults are set throughout, and you pick a color and style early, which makes the browser feel like yours. Users toggle the ad blocker on and off during setup, so they see the value instead of reading about it. Critics called its required sign-in pushy.
Borrow: pre-fill every answer with a good default so Continue always works. Let people change something visual early (accent color). No account wall: Veritas has no account at all.

**Linear.** Onboarding takes about a minute. It has no product tour. You get tasks to do in the product (create an issue, open the command menu), and activation counts when the first issue is *resolved*, not created.
Borrow: setup ends with a finished first month, not an empty budget. Activation for Veritas is To Budget reaching $0 once.

**Superhuman.** Started with one-on-one human onboarding and later moved the same coaching into the product so it could be self-serve (First Round Review).
Borrow: write the app's lines the way a person sitting next to you would say them, and teach shortcuts in context instead of in a manual.

**YNAB.** Mobile now has a step-by-step checklist people can finish at their own pace, and a guided plan setup that can be restarted. A teardown (screensdesign) notes it asks people to estimate spending right away, which is hard for beginners.
Borrow: let people skip the first assignment ("I'll do this later") and pick it up from the Budget screen. Never ask a new user to estimate spending from memory. Offer starter envelopes with no amounts.

**Monarch and Copilot.** Monarch runs about six stages with progress bars and a checklist. Copilot detects likely recurring charges from imported data and asks you to confirm them.
Borrow: after an import, show what Veritas found (accounts, envelopes, bills) and ask the user to confirm it, instead of asking them to rebuild it.

**Apple HIG, Onboarding.** Teach through interactivity: let people try an action in a safe setting. Keep onboarding fast, fun and optional. Defer nonessential setup and provide defaults so people can start right away.
Borrow: the mini-lesson uses a fake paycheck that can't touch real data. Settings like number format and first day of week stay out of onboarding.

**Samuel Hulick (UserOnboard).** Measures onboarding by whether people find value and come back, not by completing screens.
Borrow: cut any onboarding screen that doesn't move the user toward their first assigned month.

## Techniques applied in the mockup

1. **The app talks, one question per screen.** First-person lines from Veritas in large type, one decision per screen, Return to continue.
2. **Fork early on experience.** "Have you budgeted this way before?" sends people who know zero-sum budgeting straight to setup.
3. **Teach by doing.** A 60-second lesson: drag a sample $2,400 paycheck into envelopes until To Budget reaches $0. It ends in the same celebration the real app uses.
4. **Import inside onboarding, then confirm.** "Coming from another app?" comes second. After an import, Veritas shows what it found and asks you to confirm it.
5. **Defaults everywhere.** Every screen has its answer pre-filled, so Continue always works. Starter envelopes come preselected.
6. **End on a finished month.** Setup ends with the first real assignment and lands on the Budget screen with To Budget at $0. Skipping is allowed.
7. **Visible pace.** A thin progress line and "about five minutes" on the first screen.
8. **Guided walkthrough after landing.** Three coach marks on the real Budget screen (To Budget, the month slider, More), not a slideshow before it.
9. **Advanced controls one click away.** Rows show what the median user touches daily. The rest lives in More menus, explained with tooltips.

## Fred's ruling (budget controls)

- Daily, on the row: assigned amount, available, spent (click it for transactions). Cover overspending shows on the row only when an envelope is overspent. Per month: To Budget.
- Occasional, in More: move budget, set goal, notes, hide, edit tags, copy last month's amount. Per month: set aside for next month, reset assigned amounts, fill from last month, show hidden envelopes.
- Advanced, in More under a divider: carry overspending into next month, budget the average of past months, archive. Per month: goal templates, overspending display, income group visibility.
- Wording he flagged: "Hold for next month" becomes "Set aside for next month". "Reset month" must say it only clears assigned amounts. "Rollover" becomes "Carry overspending into next month". "Budgeted" becomes "Assigned".
- The student loan is an envelope. Interest is a cost and principal is debt paydown, never spending. The split is entered once.

## Bootstrap backdrop

Bootstrap 6 is at v6.0.0-alpha.2. It drops the modal component for a `<dialog>`-based **Dialog**, and its backdrop is the first Bootstrap backdrop with a blur. Values matched in the mockup:

| Property | Value | Source |
|---|---|---|
| Color, light | `rgb(0 0 0 / 50%)` | `--dialog-backdrop-bg: light-dark(rgb(0 0 0 / 50%), rgb(0 0 0 / 65%))` in `scss/_dialog.scss` (v6-dev) |
| Color, dark | `rgb(0 0 0 / 65%)` | same |
| Blur | `8px` | `--dialog-backdrop-blur: 8px` in `scss/_dialog.scss` |
| Duration | `.3s` | `--dialog-transition-duration: .3s` |
| Easing | `cubic-bezier(.22, 1, .36, 1)` | `--transition-timing-overlay` in `scss/_root.scss` ("Shared easing curve for overlay components") |
| What animates | `background-color` and `backdrop-filter`, from transparent and `blur(0)` | `backdrop-transitions` mixin in `scss/mixins/_dialog-shared.scss`; start state `background-color: transparent; backdrop-filter: blur(0)` in `_dialog.scss` |
| Reduced motion | transition wrapped in `prefers-reduced-motion: no-preference` | `transition` mixin, `$enable-reduced-motion: true` |

For comparison, Bootstrap 5.3's modal backdrop is `$modal-backdrop-bg: $black` at `$modal-backdrop-opacity: .5`, fading with `opacity .15s linear`, and has no blur. Bootstrap 6's Drawer (the old offcanvas) also blurs 8px but tints with the body background at 25%, not black.

Sources: [v6 Dialog docs](https://getbootstrap.com/docs/6.0/components/dialog/), [v6 Drawer docs](https://getbootstrap.com/docs/6.0/components/drawer/), [_dialog.scss](https://raw.githubusercontent.com/twbs/bootstrap/v6-dev/scss/_dialog.scss), [_root.scss](https://raw.githubusercontent.com/twbs/bootstrap/v6-dev/scss/_root.scss), [_dialog-shared.scss](https://raw.githubusercontent.com/twbs/bootstrap/v6-dev/scss/mixins/_dialog-shared.scss), [v5.3 Modal docs](https://getbootstrap.com/docs/5.3/components/modal/).

## Dashboard chart palette

Six categorical slots in a fixed order. They are not brand colors. They avoid the hues of the money states (red, yellow, mint) and avoid violet. Validated with the dataviz skill's `validate_palette.js`, adjacent pairs, against the raised card surface in each mode.

| Slot | Name | Light | Dark |
|---|---|---|---|
| 1 | Raspberry | `#b83f6a` | `#c24973` |
| 2 | Sky | `#15bdfc` | `#12ace6` |
| 3 | Copper | `#ab5803` | `#b75f0b` |
| 4 | Aqua | `#1cc6c2` | `#02b5b2` |
| 5 | Cobalt | `#3a6cce` | `#4376d8` |
| 6 | Lime | `#9dbd37` | `#8ead20` |

- Light, on `#fbfbfc`: lightness band, chroma and normal-vision floor pass. Worst adjacent colorblind ΔE 23.2 (target 8), worst normal-vision ΔE 26.0 (floor 15). Sky, Aqua and Lime are under 3:1, so every chart has a legend, direct labels and a table view.
- Dark, on `#2e2e34`: all pass. Worst colorblind ΔE 17.1, normal-vision 20.1. Raspberry (2.89:1) and Copper (2.99:1) sit just under 3:1, with the same relief.
- The order came from enumerating orderings of seven candidate hues in OKLCH and keeping the ones that pass in both modes. Lightness alternates dark, light, dark, which is what keeps neighbors apart for colorblind readers. Reordering breaks that.

The calendar heatmap is not categorical. It uses money in (`#007ea7`, Ryan's secondary) and money out (graphite, `color-chart-expense`), each as a light tint for "had transactions" and a solid fill whose height is that day's share of the month.

## Sources

- [Taplytics: Duolingo delayed signup](https://taplytics.com/blog/duolingo-ab-test-onboarding)
- [Appcues GoodUX: Duolingo onboarding](https://goodux.appcues.com/blog/duolingo-user-onboarding)
- [Appcues GoodUX: Headspace onboarding](https://goodux.appcues.com/blog/headspaces-mindful-onboarding-sequence)
- [raw.studio: How Headspace designs for mindfulness](https://raw.studio/blog/how-headspace-designs-for-mindfulness/)
- [Input: The Browser Company on Arc's design](https://www.inverse.com/input/design/the-browser-company-arc-design-interview)
- [UX Collective: Arc browser](https://uxdesign.cc/why-the-arc-browser-is-the-chrome-replacement-ive-been-waiting-for-1e0a05da9fc9)
- [Candu: Linear onboarding teardown](https://www.candu.ai/blog/linear-onboarding-teardown)
- [First Round Review: Superhuman onboarding playbook](https://review.firstround.com/superhuman-onboarding-playbook/)
- [YNAB: Set up YNAB at your own pace](https://www.ynab.com/whats-new/set-up-ynab-at-your-own-pace)
- [screensdesign: YNAB](https://screensdesign.com/showcase/ynab), [Monarch](https://screensdesign.com/showcase/monarch-budget-track-money)
- [Copilot Money quick start](https://help.copilot.money/en/articles/11157550-quick-start-guide)
- [Apple HIG: Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding)
- [Zapier: User onboarding myths (Samuel Hulick)](https://zapier.com/blog/user-onboarding-myths/)
