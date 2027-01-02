# Line art

The website's drawings: rings of lathe work, woven ribbons, rosettes, seals, a line of tiny print and the logo coin, drawn in brand indigo with one green mark. It started on the first website and is now the site's house style, on the home page, About, Download, 404, every Learn cover and the footer. New art for the site builds on it rather than looking for another direction.

This file says what the style is, the rules that hold it together and how to make a new piece. The code is the spec: it lives in `apps/docs/src/lib/art/` and `apps/docs/src/components/art/`. Build the site and look at the pages to see it.

## What it is

Engraving of the kind on a banknote, made large. Every drawing is a set of fine lines worked out from a formula: rings that swing between two radii, strands that weave along a strip, petals around a center. Each piece is inline SVG, computed by TypeScript when the site builds, so the browser gets finished shapes and runs no drawing script. There are no image files, canvases or packages behind it.

| Element | What it looks like | Function |
|---|---|---|
| Lathe work | A ring of overlapping loops with a scalloped edge, like the border of a note | `lathe()` |
| Guilloche | A plain woven ring with no scallops. The quiet band between louder ones | `guilloche()` |
| Ribbon | Lathe work laid out straight: strands weaving along a strip that pinches and swells | `ribbon()`, `ribbonPattern()` |
| Rosette | One line forming a flower with a set number of petals | `rosette()` |
| Microprint | OWN YOUR FINANCES in small capitals, repeated around a circle | `microprint()` |
| Ticks | Evenly spaced marks around a circle, like a milled edge or a dial | `ticks()` |
| Corner seal | A guilloche ring, a small lathe flower and a green center | `seal()` in `pieces.ts` |
| Wax seal | Two scalloped outlines, a lathe ring and the logo coin in green | `waxSeal()` in `pieces.ts` |
| The coin | The logo coin, read from `design/brand/svg/coin.svg`, set in indigo on a green disc inside lathe rings | `medallion()` in `pieces.ts` |
| Braid | Strands woven tight on one side that open into separate lines on the other | `braid()` in `pieces.ts` |

Lines take `currentColor` from the element around them, so one drawing serves light and dark. Fills are kept to three jobs: the ground behind a shape (so lines behind it stop at its edge), the green mark, and the coin.

## Why it's ours

Money has been drawn this way for a long time. Engravers cut fine, overlapping lines into notes because the pattern is hard to copy and rewards a close look. Veritas is an app about getting every figure right, so the same kind of line work says what the app is about without a word.

We take the banknote's line work and size it up. The home page puts its headline inside a coin whose rings run off every edge of the screen. The envelope flap spans the whole page. The closing medallion is 50rem across and rises out of the footer. A note packs its pattern into a few centimeters; we give it room and let it be the scenery.

What it isn't, in Ryan's words: "we don't really need to go for the old-timey, Roman-esque type thing. I just wanted that art style we kind of pioneered on the first original website with all the lines and stuff. We're kind of inspired by banknotes, but kind of sized up and on a more grand scale."

So the large art is never antique or classical. Mint marks and vignettes draw objects and scenes, so they have [their own rules](#mint-marks-and-vignettes); these are for everything else:

- No portraits, people, busts, laurels, columns, eagles, scrolls, crests or scenes.
- No parchment, aged paper, serif engraving type or Roman numerals.
- No objects. A Learn cover shows an idea as a pattern (something fills, splits, shrinks, repeats or overlaps), never a piggy bank or a car.
- Nothing that passes for real money: no denominations, serial numbers, currency symbols other than the logo coin's, or clusters of small rings of the kind copiers look for (`bank-notes.md` has the background).

## Color

The art uses the site's tokens from `apps/docs/src/styles/_palette.scss`. A drawing never names a hex; the component around it does.

| Use | Light | Dark | Token |
|---|---|---|---|
| Band behind the art | `#23169c` | `#1b107e` | `--vt-band` |
| Deep band (Magic Money, footer) | `#170d6e` | `#0c0739` | `--vt-band-deep` |
| Ground inside coins, the dial and the flap | `#1c118a` | `#150b66` | `--vt-band-sunken` |
| Lines on a band | `#b9b2f2` | same | `--vt-band-line` |
| Lines on the page or on paper | `#23169c` | `#98acff` | `--vt-engrave` |
| Paper | `#eeedf8` | `#1a1928` | `--vt-sheet` |
| Green mark on indigo | `#56e39f` | same | `--vt-mint` |
| Green mark on paper | `#1fae6f` | `#56e39f` | `--vt-paper-mark` |
| The coin on its green disc | `#23169c` | same | `--vt-coin` |
| Footer edge | `#8f84e6` | same | `--vt-footer-line` |

Drawings read two local names, set by the component that places them: `--ground` for the color behind a shape and `--mark` for the green on a cover.

**Light and dark.** Art on a band is pale lines on indigo in both modes; dark mode only deepens the indigo. Art on the page or on paper flips: indigo lines on pale lavender in light, periwinkle `#98acff` on near-black indigo in dark. The green stays mint, except on pale paper in light, where it darkens to `#1fae6f` so it holds its contrast.

**Indigo and one green.** Indigo is the whole palette. Green is an accent and the only other color, and it appears once per piece at most. The rainbow bar at the very bottom of every page is the site's signature, not line art: its colors never come into a drawing, and no line art goes on it.

### Cover tones

Each Learn cover takes one of four tones, set in `components/art/cover.astro`. The three dark tones look the same in light and dark mode; paper follows the mode.

| Tone | Ground | Lines | Mark |
|---|---|---|---|
| `indigo` | `#23169c` | `#cfcbf2` (`--vt-on-band-soft`) | `--vt-mint` |
| `deep` | `#120a52` | `#b9b2f2` (`--vt-band-line`) | `--vt-mint` |
| `blue` | `#004a65` | `#ade4ff` | `--vt-mint` |
| `paper` | `#e1def4`, `#242238` in dark | `--vt-engrave` | `--vt-paper-mark` |

Paper covers also get `--overlap`, a deep indigo for lines that sit on top of the green mark.

## Line weight and density

Widths are in drawing units and scale with the drawing, unless a piece sets `vector-effect="non-scaling-stroke"` (the braid and the flap's creases), where they are screen pixels.

| Line | Width | Examples |
|---|---|---|
| Engraving: lathe, guilloche, rosettes, ribbons | 1 to 2 | Hero rings 1.1 to 2, covers 1.3 by default |
| Thin rule beside a band | 1.2 to 1.5 | The rules either side of the microprint |
| Heavy rule, rim or outline | 3 to 9 | The hero's inner rim 9, the medallion's edge 5, a seal's rim 3 |
| Green mark on a cover | 2.2 to 8, or a solid fill | At least as heavy as the heaviest line near it |
| Faded or background lines | Opacity .22 to .5 | The ruled ground behind `twoRoutes`, the spent rows of `spentDown` |

Some components set the width for a whole repeating pattern in CSS: the frame's edges 1.05 (1.6 below 600px), the ribbon break 1.15, the home braid 1.25px (0.8 below 600px), the About braid 2.4px, and the footer edge 0.8 at 70% opacity.

The rules that keep density even:

- **Every band has a fence.** A patterned ring sits between rules, usually a heavy one on one side and a thin one 8 to 16 units from it. `insideTheCoin()` is the reference.
- **Loud, then quiet.** Scalloped lathe rings alternate with quieter bands: guilloche, microprint or ticks. Two lathe rings side by side need a rule between them.
- **Looser as it grows.** Outer rings get more lobes, bigger loops and slightly heavier lines, so the pattern opens up as it goes. The hero goes from 24 lobes at 1.7 to 40 lobes at 2, and its three outermost rings swing once per lobe.
- **Narrow bands get fine patterns.** A 60-unit frame edge carries a tight weave; a 600-unit ring carries big loops.
- **Nothing thinner than 1 unit on a cover.** A cover shows at about 350px wide on the Learn page, where a 1-unit line is already under a pixel.

## The rules

1. **Lines first.** A piece is line work. Fills are for the ground, the green mark and the coin.
2. **One green mark per piece, at most.** On a Learn cover, exactly one: `covers.test.ts` fails if any cover has no `var(--mark)`. Large pieces may have none (the hero, the braids, the 404). The frame repeats its one seal at four corners, and that counts as one mark.
3. **Words never sit on lines.** Text goes in a clear center (the hero), on solid ground inside a frame (the certificate), or beside the art. Set `--ground` on any shape that text or another shape sits over.
4. **Go big or stand clear.** A pattern either runs off the edges of its space or has clear room all around it. No near misses, and no small ornaments floating in corners other than the frame's seals.
5. **Not every section gets art.** On the home page, "Know what's left to spend" and "See where your money goes" have none, and the guide pages have none. Art never sits behind screenshots, figures or body text.
6. **The only words are the motto.** Microprint always says OWN YOUR FINANCES. No other text, numbers or labels go in a drawing. The 404's digits are the one exception, and they are drawn, not set.
7. **It says nothing a reader needs.** `Drawing` marks every piece `aria-hidden`, unfocusable and hidden from site search. Nothing on the page depends on seeing it.
8. **Same input, same drawing.** No `Math.random()`. A piece that wants irregularity uses a seeded generator, as `treeRings()` does, and a test checks that every cover comes out identical twice.
9. **The coin is the logo.** It always comes from `design/brand/svg/coin.svg`, never redrawn, and it never turns.

## How a piece is made

- **`path.ts`** turns a formula into a smooth path. `trace(curve, from, to, segments, close)` samples a curve and writes cubic Béziers with handles from the curve's own slope. Coordinates round to a tenth and angles to a thousandth, which keeps files small.
- **`shapes.ts`** holds the shapes and small helpers: `lines` (a group stroked in `currentColor` with no fill), `at` (move), `clip` (keep a pattern inside a shape), `circle`, `path`, `group`, `times` (repeat), `sector` (a slice of a ring).
- **Repeats are copies.** Lathe work stores one closed line and turns `<use>` copies of it onto each lobe. A ribbon stores one strand and slides copies along. How many copies a lathe ring needs is `lobes` divided by the largest number that divides both `lobes` and `step`: 20 lobes with step 5 is 4 lines, while a `step` with no divisor in common with `lobes` draws one line per lobe and gets dense fast.
- **`engrave(name, draw)`** names every id inside a drawing after the piece, so two drawings can share a page without their clip paths and copies getting mixed up. Wrap every new piece in it with a name no other piece uses.
- **`components/art/drawing.astro`** puts a drawing on the page. `fit` is `meet` (the default, whole drawing visible), `slice` (fill and crop, used by covers and the frame) or `stretch` (used by the braid and the flap's creases). Overflow is visible, which is how the hero's rings reach past its `viewBox`.
- **Repeating strips** (`ribbonPattern()`, `flapWaves()`) are SVG patterns, so the frame, the ribbon break, the flap and the footer edge fill any width without being redrawn.

## Motion

- On the home page, three groups of rings in the hero turn 30 degrees into place, alternating direction, once over 2.6s on `cubic-bezier(.15, .7, .2, 1)`, then stay still. A group opts in with the `turns` class (`turns back` for the other direction); the keyframes live in `pages/index.astro`.
- Nothing else in the art moves. The coin in the art never turns. The logo coin in the header rolls in once, which belongs to the logo, not the art.
- All of it sits inside `@include motion`, which only applies when the reader hasn't asked for reduced motion, and `_base.scss` stops every animation under reduced motion as a backstop. With reduced motion on, the art is simply there.
- New motion follows the same limits: once per page load, short, ending still, and off under reduced motion. No loops, no parallax and no motion tied to scrolling.

## Where each piece lives

| Page | Art | Code |
|---|---|---|
| Home, top | The headline in the clear center of a giant coin | `insideTheCoin()` |
| Home, "Down to the cent" | The frame: ribbon edges and a seal at each corner | `sections/certificate.astro`, `art/frame.astro` |
| Home, before bills | A full-width ribbon between two rules | `art/ribbonBreak.astro`, `wovenBreak()` |
| Home, before the forecast | A braid opening out | `braid()` |
| Home, Magic Money | Two linked rings, hidden at 760px and below | `linkedRings()` |
| Home, "Your budget is yours" | The envelope flap and the wax seal | `sections/sealed.astro`, `flapWaves()`, `waxSeal()` |
| Home, end | The medallion rising out of the footer | `sections/closing.astro`, `medallion()` |
| About | A dial with one green mark, a braid coming together, then the frame, the envelope and the ribbon | `dial()`, `braid()` |
| Download | The medallion | `medallion()` |
| 404 | The frame around a 404 whose 0 is a coin's rim with the coin missing | `fourOhFour()` |
| Learn | One cover per article, on the Learn page and at the top of the article | `covers.ts`, `art/cover.astro` |
| Every page | A 16px ribbon along the top of the footer | `footerEdge()` |

An article with a `hero` image in its front matter shows that image in place of its cover.

## Making a new piece

1. **Start from a piece that exists.** Most new art is an existing shape at a new size or in a new place: a frame around a new statement, the ribbon break between new sections, the medallion on a new page. Reach for a new function only when none of them fits.
2. **Write it in `pieces.ts`** as a function that returns markup, wrapped in `engrave()` with a new name and `lines()`. Build it from `lathe`, `guilloche`, `ribbon`, `rosette`, `ticks`, `microprint`, `circle` and the local `rule(radius, width)`. Center round pieces on 0,0 and give the `Drawing` a `viewBox` around them.
3. **Fence the bands and step the weights** as in Line weight and density. Set `fill="var(--ground)"` on anything that other lines or text sit on.
4. **Give it a home** with `Drawing` and set its color and `--ground` in the page's CSS from the tokens above.

### A new Learn cover

1. **Say the article's idea as one relationship**: something fills, splits, shrinks, repeats, overlaps or hides inside something else. If the idea can only be shown as an object, pick another idea.
2. **Choose a tone** that differs from the covers beside it on the Learn page.
3. **Write a function in `covers.ts`** that returns the drawing on a 640 by 400 canvas with 0,0 at the top left. It can use the file's helpers: `middle`, `across` (a curve from edge to edge), `rows` (ruled lines, optionally bent), `groundFill`, and `at` and `clip` from `shapes.ts`. Covers are stroked at 1.3 unless a shape says otherwise.
4. **Let the pattern run off the edges, or give it clear space all around.**
5. **Give one thing the green mark** with `mark` (a line) or `markFill` (a solid). Lines that sit on a solid mark in a paper cover use `var(--overlap)` so they stay visible in dark.
6. **Add the article's slug, tone and function to `covers`.** The slug is the article's file name in `src/content/docs/learn/`.

Today's covers show what good ideas look like: zero-sum budgeting is a circle with every slice filled, credit card interest a spiral that widens every turn, subscriptions the same scallop over and over, payment scams two sets of rays with one posing as the other.

### Checking it

- **Tests.** Run `npm test` in `apps/docs`. `covers.test.ts` fails if an article has no cover or a cover has no article, if two covers share a drawing, if ids clash or point nowhere, if a cover draws differently twice or contains `NaN`, or if a cover has no green mark. `shapes.test.ts` checks that closed shapes close and lathe work stays between its radii. The build also stops if an article has no cover.
- **Light and dark.** Switch with the theme button in the header. Paper covers and art on the page change between the two; make sure the mark and any lines over it hold up in both.
- **Phone width.** Look at 390px as well as 1440px. The layout changes at 600px, where the home coin's clear center becomes 62% of the screen's width and several strips squeeze or thin their lines. A piece that only works wide gets hidden below a breakpoint, as the linked rings are at 760px.
- **Cover sizes.** Look at a cover at card size on the Learn page (about 350px wide) and at article size. Fine lines and small gaps disappear at card size first.
- **Weight.** Covers run from about 0.6 to 14 KB gzipped. Check the page's HTML size before and after; a piece far heavier than its neighbors needs fewer copies or a `ribbonPattern`.

## Mint marks and vignettes

Two families of small drawings in the same line work, ready to drop into a spot. Ryan asked for them: "a bunch of iconography AND little symbolic pictures (not calling these icons on purpose)". A mint mark is the small sign struck into a coin. A vignette is the little picture engraved on a banknote.

| | Mint marks | Vignettes |
|---|---|---|
| What it is | One object, a few strokes and a touch of guilloche | A small scene that stands for an idea |
| Shown at | 24 to 64px | 96 to 320px |
| Square | 48 units | 240 units |
| How many | 79 | 56 |
| Code | `marks.ts`, `marks/` | `vignettes.ts`, `vignettes/` |
| On the website | `<Mark name="envelope" size={48} />` | `<Vignette name="homeFree" size={240} />` |
| Anywhere else | `design/art/marks/` | `design/art/vignettes/` |

Every piece with its name is on the site's `/art/` page, which search engines and the site's own search skip.

### When to use one

- **A mint mark** goes beside a section heading, at the top of a guide page, in an empty state or in a celebration.
- **A vignette** goes where there is room for a picture: an empty page, an article, an onboarding step, a share card.
- **Never in place of a native icon.** SF Symbols in the Mac app, Bootstrap Icons on the website and Fluent icons on Windows keep every job they have. A button, menu item, toolbar, sidebar row, tab, table row, field, notice or state never uses one of these.
- **Never the only way something is said.** They are hidden from screen readers, like the rest of the art.
- **Never beside an amount**, behind text or in a repeated row.
- **One per view**, or one per heading on a page where every heading has one. Don't mix the two families in one spot.
- **No amounts, letters, numbers or currency symbols** inside one. A coin is a flower in a ring, and never the logo coin.
- **In an app, ask Ryan first.** It is still a new kind of visual element there (`system.md`, Ask Ryan first).

### What holds them together

- **Seen straight on, lit from the top left.** Shade falls on the right and along the bottom. Only round things, such as coins, cups and hat brims, show their top.
- **Three weights**, `rim`, `line` and `fine`, set once per family and size in `cuts`. A rim is a bit over twice a fine line. A drawing names a weight and never a number.
- **A fence.** A large flat shape gets a fine line just inside its rim, the heavy and thin pair the big rings use.
- **One pitch.** Shading lines sit one `gap` apart, or a stated multiple of it.
- **Lines behind stop short.** Whatever is in front clears a `halo` around itself, so shapes stay apart without a fill behind them. There is no `--ground` to set, and a piece works on any plain color.
- **One green mark**, the thing the picture is about: the seal, the door that opens, the slice that goes.
- **Most vignettes stand in a disc** 188 units across, made of ruled sky, night, rays, rings, a woven ring or lathe work, and on a ground line with rules under it that shorten as they go down. A few are their own frame, such as the curtain, the shelves, the vault and the window. `scenery.ts` has the parts.

### Two sizes of each

Each piece is cut twice from the same function. `small` has heavier lines, a wider pitch and fewer details; `large` has the fine work.

| | `small` | `large` |
|---|---|---|
| Mint mark | Under 40px | 40px and up |
| Vignette | Under 150px | 150px and up |

The components choose by `size`. A mint mark under 24px or a vignette under 96px is too small to use.

### Color

Lines are `--vt-engrave` and the mark is `--vt-paper-mark`, in light and dark. On an indigo band, `onBand` switches to `--vt-band-line` and `--vt-mint`. In plain SVG the lines take `currentColor` and the mark takes `--mark`, or the line color if `--mark` isn't set, so a one-color version needs nothing extra.

### Drawing themselves in

Every path has a `pathLength`, the class `ink` and an `--at` from 0 to 1 for its turn. They are the same hooks the site's other drawings use, so a mark or vignette inside `Drawing` draws itself in when they do. Solids fade in.

### The files for other apps

`npm run art` in `apps/docs` writes every piece to `design/art/{marks,vignettes}/{light,dark}/`, with `-small` on the end of the small cut. The colors come from `_palette.scss`. The files hold paths and nothing else (no clip paths, patterns, `<use>`, text or CSS colors), so any SVG reader can show them. Don't edit them by hand: a test fails when they don't match the code.

### Adding one

1. **Write a function** in the group it belongs to. It gets a `Plate` and draws back to front.
2. **Use the plate's tools.** `body` is a shape in front of what's there, with an optional fill of lines. `fence`, `tone` (even lines) and `shade` (lines on the shadow side) finish it. `mark`, `markBody` and `markSolid` are the green ones. `cover` clears a shape without drawing it.
3. **Look in `props.ts` and `scenery.ts` first.** Coins, envelopes, leaves, bows, flags, gears, trees, clouds, hills and sea are there. `placed()` sets a whole mint mark into a vignette and re-cuts it at the vignette's line weights.
4. **Use `p.cut.large`** to leave out what won't survive at small size, and `p.cut.gap` for spacing.
5. **Run `npm run art`, then `npm test`.** `engravings.test.ts` fails if a piece has no green mark, leaves its square, comes out differently twice, matches another piece or can't draw itself in.
6. **Look at it on `/art/`** at every size, in light and dark.

## Where it doesn't go

The line art belongs to the website and other big moments. The app's interface follows `system.md`, whose principles put craft into well-timed details and keep anything read dozens of times a session plain. None of the site's drawing code runs in the app. Mint marks and vignettes come as plain SVG files so an app can use them, once Ryan has said where. No other lathe work, guilloche or seal appears in the app's screens or celebrations. Bringing any of it into the app (Wrapped, onboarding, a launch screen) is a new kind of visual element for the app, so ask Ryan first.

The app already shares a few things with the style:

| What | Where in the app | Rules |
|---|---|---|
| The logo coin | Everywhere the logo appears, drawn by `CoinMark` in `VeritasDesign/BrandMark.swift` from design/brand's geometry | `design/brand/` |
| The Lattice & Company rosette | The About window (`LatticeLockup`) and the website's footer. It is the company's mark, not a piece of art | `layouts.md`, the About window |
| The `lattice` card | A Wallet card design: eight ribbons woven into that rosette | `card-art.md` |
| Engraving in card art and app icons | Many Wallet cards and the bank note icons use engraved lines and rosettes (`CardPen`, `tools/brand/build-brand.swift`) | `card-art.md`, `components.md` (Bank note icons), `bank-notes.md` |

Those have their own rules, written for small sizes and for sitting beside amounts, and those docs win inside the app. The giant rings, the seals and the medallion stay on the website.

## Files

| File | What it holds |
|---|---|
| `apps/docs/src/lib/art/path.ts` | `trace`, `polar`, `segment` and rounding |
| `apps/docs/src/lib/art/shapes.ts` | The shapes and helpers, and `engrave` |
| `apps/docs/src/lib/art/pieces.ts` | The large pieces, the seals, the frame's edges and the footer edge |
| `apps/docs/src/lib/art/covers.ts` | The Learn covers and `coverFor` |
| `apps/docs/src/lib/art/marks.ts`, `marks/` | The mint marks, by group, and their line weights |
| `apps/docs/src/lib/art/vignettes.ts`, `vignettes/` | The vignettes, by group, and their line weights |
| `apps/docs/src/lib/art/plate.ts` | The engraver both families draw on: weights, what hides what, and the finished SVG |
| `apps/docs/src/lib/art/geometry.ts`, `patterns.ts` | Shapes and clipping, and the line patterns that fill them |
| `apps/docs/src/lib/art/props.ts`, `scenery.ts` | Objects and settings that more than one piece uses |
| `apps/docs/src/lib/art/exports.ts`, `apps/docs/scripts/exportArt.ts` | `npm run art`, which writes `design/art/` |
| `apps/docs/src/components/art/mark.astro`, `vignette.astro` | Put one on a page |
| `apps/docs/src/pages/art/` | Every mint mark and vignette with its name |
| `apps/docs/src/lib/art/*.test.ts` | The tests described under Checking it |
| `apps/docs/src/components/art/drawing.astro` | Puts a drawing on the page, hidden from screen readers and search |
| `apps/docs/src/components/art/cover.astro` | A Learn cover and its tones |
| `apps/docs/src/components/art/frame.astro` | The bordered note |
| `apps/docs/src/components/art/ribbonBreak.astro` | The full-width ribbon between sections |
| `apps/docs/src/components/sections/sealed.astro` | The envelope flap and wax seal |
| `apps/docs/src/components/sections/closing.astro` | The medallion rising out of the footer |
| `apps/docs/src/styles/_palette.scss` | The `--vt-*` colors |
