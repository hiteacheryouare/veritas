# Card art

The Wallet's 71 card designs: 229 colors in all, each with a day form and a lamp form. The drawing code is the spec. It lives in `VeritasDesign/CardArt/`, and `tools/brand/cards/render.sh` draws every sheet (the commands are at the top of `Render.swift`). content-writer picked the names, and wrote what VoiceOver says and what the picker searches for each one in `card-words.md`. The rules for using a card on screen are in `components.md`, Card face. Ask Ryan before changing how a design looks.

## The idea

Every card looks made by hand. Most are engraved, like the bank note icons, and the rest are printed, cut, set, etched or drawn in whatever way suits the subject. By day a card is ink, paper, glass or metal. In dark mode it is the same card under a UV lamp: it goes dark, some of it glows, and most cards show something the day form doesn't have.

## The rules

1. **Nothing passes for a real card.** No chip, contactless mark, magnetic stripe, network mark, card number or expiry in the art. The strip is ours and is always solid. One exception: `slant` has a magnetic stripe and swipe arrows, because its subject is the old yellow New York pass, which Ryan asked for (2026-12-26). In the lamp form a train runs through the stripe.
2. **No brand.** No logo, wordmark, mascot, portrait or signature artwork, and no real card's name in the art, the picker, a design's id or a comment. A card may borrow a mood: a color, a kind of scene, a finish. If the borrowed thing is what people would recognize the brand by, leave it out. `slant` goes furthest: it takes the old pass's colors and slant, and sights of the city stand where the name was. `lattice` is drawn from our own rosette.
3. **No words or figures in the art.** It would have to be translated, and it would compete with the amount.
4. **The strip covers the bottom.** It is always 52 tall, so on the narrowest card, 240 wide, it starts at y = 354. Keep the subject, its feet and its wheels above that. `render.sh faces` shows every card at that size. What is below still has to look finished, because the register and the picker show the whole card.
5. **Drawn, whatever it is made of.** Flat color and lines come first. The one blend is `haze`, a color fading out from a point, for things that really are soft: metal, light, glass, pools of color. Never a haze to dress up a flat design. `sprayed` turns from light to dark in up to 60 flat steps, so it needs nothing new from a port. No blur, no texture image. The lamp form's glow is stacked strokes.
6. **It has to read at 22 × 14.** `focus` is the point and zoom the sidebar uses. Check the two tiny cards on every sheet. A line thinner than about 3 units divided by the zoom isn't drawn there, so a design made of fine lines needs a close focus. `CardArtTests` fails a thumbnail whose tones spread by less than 12 of 255.
7. **Two forms from one drawing.** The lamp form's colors come from the day colors (`CardTints`), so a colorway is only ever written once. `glowLine` and `glowFill` draw in the lamp form alone.

## The canvas

- 856 × 540 units, a tenth of a millimeter each, the size of a real card. Corner radius 31.8.
- A design is a list of marks (a filled path, a stroked path, a haze, a clip, a fade). It has no platform types beyond a path, so a port replays the list. `CardCanvas.draw` replays it into Core Graphics and `CardCanvas.svg` writes the same list as SVG.
- A colorway has a name and ten inks: `ground`, `shade`, `line`, `ink`, `light`, `main`, `second`, `third`, and `glow` and `spark` for the lamp.
- The strip and its two text colors are worked out from `ground`, not picked. Over all 458 strips the lowest contrast is 14.58:1 for text, 7.10:1 for secondary text and 5.75:1 for warning ink. `render.sh contrast` measures them again.

## Ways of making a card

The way suits the subject: a station wall is tile, a rent card is a blueprint. The helpers are in `Designs/PrintStyles.swift` unless noted. Times are one card at 480 points on a 2x display, on a busy machine where the engraved `coffee` took 11 ms.

| Way | How | Where it is used | Time |
|---|---|---|---|
| Engraving | `engrave`, `engraveBall`, `lace`, `rosette` in `CardPen`. `strands` lays cuts between two curves, so shading follows a cheek or a neck | Most of the set. `strands` in `truth` | 7 to 50 ms |
| Risograph | `halftone`, with one ink printed a few units off | `market`, `elevated` | 34 to 51 ms |
| Linocut | `gouges` | `kite` | 13 ms |
| Tile mosaic | `mosaic` | `platform` | 23 ms |
| Inline line work | `inline` | `skyline` | 15 ms |
| Pixels | `grid`, `pixels` | `games` | 6 ms |
| Folded paper | Slanted tiles in two tones, a line along each fold, a shadow where the subject stands up | `pleats` | 7 ms |
| Airbrush | `sprayed`, one soft turn from light to dark in each shape and no outlines | `airbrush` | 18 ms |
| Cut-outs in perspective | `CGPath.bent` moves every point, once for the shape and once for its shadow | `slant` | 18 ms |
| Cut paper | `paperCut`, a sheet over four soft-edged offsets | `canyon`, `holidays` | 23 to 35 ms |
| Stained glass | Panes cut by lines, a haze in each, leads on top | `leaded` | 18 ms |
| Foil and woven ribbon | Short pieces, each a step along the sheen | `lattice` | 47 ms |
| Brushed and liquid metal | Fine hairs over hazes; bent horizon bands | `eureka`, `beads` | 15 ms |
| Fine line fields | Many thin parallel curves | `sediment` | 53 ms |
| Specks | Three sizes of dot, gathered by size | `stardust` | 45 ms |
| Soft color and light | `haze`, `stipple` | `windfall`, `exposure` | 18 to 20 ms |
| Art deco | Fans, rays and doubled gold lines | `forest` | 15 ms |
| Blueprint, single line, flat shapes | `line` and `fill` | `floor-plan`, `one-line`, `blocks`, `double` | 6 to 19 ms |

Many small marks belong in a few paths. One path per dot is slow, and one path holding thousands of dots is far slower: batches of 160 made `elevated` five times faster.

## The designs

Stored as `id` and the colorway's place in its list. Neither changes once shipped: a new colorway goes at the end, and a design that is dropped keeps its id and draws as Rosette in Ink. An id this version doesn't know draws the same way and keeps what is stored, and a colorway number past the end draws the last one.

### Food and drink
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `coffee` | Coffee | Espresso, Blue plate, Matcha | A cup from above on slatted wood | The fern in the milk lights up |
| `treats` | Treats | Strawberry, Chocolate, Lemon | One big doughnut on lace | The sprinkles are fluorescent |
| `dining` | Dining out | Trattoria, Olive, Harbor | A whole fish on a checked cloth | The scales catch the lamp |
| `market` | Groceries | Orange, Grapefruit, Lime | Halved citrus, edge to edge | The segments glow |

### Fun and hobbies
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `movies` | Movies | Red velvet, Emerald, Midnight | The back row of an old picture house | The film's moon and paper boat light up |
| `music` | Music | Tangerine, Teal, Rosewood | A record on a sunburst | Rings in the grooves |
| `games` | Games | Blue sky, Sherbet, Ink | A small knight, some gems and a castle, in pixels | The gems, and a light in the castle |
| `books` | Books | Library, Morning, Seaside | A crowded shelf | A bookworm looks out |
| `pets` | Pets | Marmalade, Midnight, Snow | A cat asleep beside a ball of wool | The cat is wide awake |
| `travel` | Travel | Chart, Desert, Night chart | A sea chart and a compass rose | The route and north |
| `cycling` | Outdoors | Clay, Alpine, Lavender | A bicycle over the hills | The headlight and the spokes |
| `space` | Toys and kids | Lagoon, Mint, Mustard | A ringed planet and a small rocket | A bear in the stars |

### Shopping
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `tailor` | Clothes | Navy tweed, Oatmeal, Heather | One good button, half sewn on | The thread glows |
| `scent` | Beauty | Blush, Vetiver, Iris | A round bottle with its flower inside | The flower |
| `armchair` | Home | Teal room, Plaster, Attic blue | The good chair, a lamp and a book | The lamp is on |
| `parcel` | Online shopping | Kraft paper, Night post, Butter | A parcel carried by two pigeons | A heart stamped on the box |

### Occasions
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `birthday` | Birthday | Confetti, Mint chip, Midnight | Three tiers of cake with lit candles | The flames glow |
| `holidays` | Holidays | Pine, First snow, Mulled | A house in the snow, in cut paper | The moon and every window light up |
| `thank-you` | Thank you | Rose, Sage, Ink | A letter sealed in wax | Writing on the envelope |
| `rings` | Wedding | Ivory, Dusty blue, Plum | Two rings in a wreath | The stone and the flowers |

### Everyday, for debit cards first
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `kingfisher` | Halcyon days | Blue, Reed, Sunrise | A kingfisher over still water | Two fish in the ripples |
| `open-road` | Old stage road | Harvest, Blue hour, Clover | A pickup, wheat and a low sun | Headlights and fireflies |
| `furrows` | Furrows | Spring, Lavender, Rust | Plowed rows up to a barn | The seedlings come up glowing |
| `main-street` | Main street | Sky, Peach, Snow day | Shops, the people over them and a cat on the roof | Lit windows, and the cat |
| `tortoise` | Slow and steady | Amber, Moss, Tide | Tortoiseshell, with the tortoise still in it | Every plate of its shell |
| `windowsill` | Windowsill | Evergreen, Linen, Clay pink | Plants in a good window | The moon in the glass, and steam off the mug |
| `paper-plane` | Airmail | Clear sky, Lime, Grape | One loud color, one paper plane and its path | The path glows |

### Credit
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `truth` | Truth | Silver, Gold, Rose gold | An engraved plate of Veritas, the Roman goddess of truth, in profile, looking into her mirror | She is at the bottom of a well, with the sky behind her head and a star in the mirror |
| `facets` | September stone | Deep blue, Green, Pink | A cut stone from straight above | The edges of the cut |
| `night-flight` | Red-eye | Midnight blue, Graphite, Dusk | One small plane across the moon, over cities | The horizon, the cities and the plane's windows light up |
| `mended` | Golden repair | Black, Celadon, Cobalt | A bowl put back together with gold | Two fish in the bowl |
| `feather` | Featherweight | White, Jay, Flamingo | One feather on a plain card | Every color at once |
| `aurora` | Wide open | Violet, Emerald, Ember | Light over a frozen lake, and a deer | The deer's antlers glow |
| `copper` | Season to taste | Burnt orange, Slate, Olive | An egg in a copper pan | The burner is lit |
| `lattice` | Lattice | Foil, Paper, Brass | Eight ribbons woven into our own rosette, on its house pattern | A star in the middle |
| `double` | Twice over | Sky and field, Dusk, Slate | Broken rings around a horizon | Four small planets on the rings |
| `sediment` | Deep time | Basalt, Sandstone, Blue schist | Fine lines folded over each other like rock | A fossil |
| `eureka` | Eureka | Teal, Rosewood, Steel | Brushed metal and a spun disc, gold on the teal | A light bulb |
| `beads` | Living silver | Bluing, Molten, Mint | Beads of liquid metal | They are planets, on their orbits |
| `canyon` | Pay dirt | Red rock, Blue hour, Moss | A canyon with a thin gold river | A tent and a campfire |
| `leaded` | Leaded glass | Ruby, Lapis, Bottle | Big slanting panes | Light behind the glass |
| `stardust` | Stardust | Deep blue, Plum, Chalk | A wave made of specks | A comet |
| `exposure` | Long exposure | Midnight, Amber, Northern | Lights over a hill with the shutter open | The car that made them |
| `blocks` | Mix and match | Primary, Terrazzo, Graphite | Cubes that flip as you look | Somebody is home in a few |
| `forest` | Merry men | Gilt, Solid gold, Black tie | A gilded forest and an arrow | Eyes between the trees |
| `floor-plan` | First of the month | Blueprint, Black line, Sepia | A small apartment, drawn to scale | Who is up, and where the cat sleeps |
| `one-line` | Late checkout | Navy, Linen, Fig | Sea, boat, mountain and sun in one line | A fish under the boat |
| `windfall` | Windfall | Orchard, Berry, Rain | Soft pools of color | A pear on its way down. No leaf |

### Transit
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `harbor` | One more nickel | Daylight, First light, Night game | Five lines weave in, two become a bridge, a streetcar crosses. A cable-stayed bridge stands behind | Neon lines, and a cod under the arches |
| `lakefront` | Wind off the lake | Lake, Brick, Prairie | A lake, a city and a trestle cut from one triangle | Three fish, as sharp-cornered as the city |
| `crossing` | Above the fog | Deep blue, International orange, Fog | A big bridge, fog and a ferry | A whale |
| `wheel` | String of pearls | Two blues, Ferry green, Rose | Day on one side of a great wheel, night on the other | One pod is a pearl |
| `morning` | Watermelon | Silver, Blossom, Deep green | The first fast train past the mountain | The rising sun is half a watermelon |
| `hill` | Up the hill | Slate, Jade, Harbor dusk | A double-deck tram up a ribbon of color | A boat in the harbor |
| `vault` | Waffle ceiling | Concrete, Gold leaf, Blueprint | A train under a coffered ceiling | The coffers and platform lights |
| `night-bus` | Liquid sunshine | Wet street, Umbrella, Evergreen | The last bus, in the rain | Rain in every street light's color |
| `skyline` | Omnibus | Tap, Express, Stoop | A stone bridge and tall towers over a river of stripes | A rat carrying a slice home |
| `elevated` | Swipe again | Token, Bubblegum, Overnight | A train over the avenue, water tanks and a fire escape | The sun is a brass token with a five-sided hole |
| `platform` | Stand clear | Express, Local, Crosstown | A new train pulling in, set in tile | The headlights and the windows |
| `kite` | Kite and key | Fare teal, Brick, Schuylkill | A green trolley, rowhouses and the tower with the founder on top | A kite, a key and the lightning |
| `slant` | Rush hour | Gold, Blue, Last train | The old yellow pass: a bridge, a bagel, a coffee, a hydrant, a water tank, a pigeon and a tower climb in a slant over a black stripe. One corner is clipped and there is a hole, and another card's white back shows through both | A lit train full of riders runs through the stripe |
| `airbrush` | Stand on the right | Blue and green, Late October, Marble | A ribbed dome, a needle and a train arching over green hills, all airbrushed | Cherry blossom, lit windows and the dome's lantern |
| `pleats` | Jawn | Teal, Rowhouse, Slate | A white key with bright teeth, folded out of zigzag paper | The folds make a cracked bell instead |

### Patterns
Eight designs with no subject, so they suit any card: `rosette` Rosette, `waves` Waves, `rays` Sunrise, `contours` Contours, `spiral` Spiral, `scales` Scallops, `weave` Basket, `tiles` Tiles. Each comes in Ink, Persimmon, Moss, Bone and Fig. Under the lamp some of the lines glow.

## Adding a design

Pick the way of making it that suits the subject, before the scene. Write it in the file for its category and add it to that file's `all`. Then draw its sheet in both forms and look at the big card, the small ones and the two tiny ones, and draw its `faces` sheet to see what the strip covers. Run `render.sh contrast` and `render.sh speed`. A face or an animal has to be plainly kind at every size. Draw a person in profile, the way a coin does, with the shading cut along the face. Anything with wheels has to stand on something. Nothing may look like a character, a level or a prop from a known game or film. A design needs at least three colorways, a hidden detail, a place in the table above and its row in `card-words.md`. A category needs four designs.

## In the app

The drawing code is `VeritasDesign/CardArt/`, about 330 KB of source and no image files. `tools/brand/cards/render.sh` builds from the same folder. The night sentence, day sentence and search words are in `CardDesignWords.swift`, copied from `card-words.md`, and `CardArtTests` holds the two together. The picker's order is `CardDesigns.all`.

One card at 480 points on a 2x display averages about 18 ms on an M-series Mac doing other work, from 5 for `skyline` to about 50 for `sediment` and `market`. With the machine very busy the average was 25 and the slowest 80. That is too slow to do in a scroll. `CardArtCache` draws a card once per design, colorway, form, pixel width and scale, off the main thread, and holds the picture while memory allows. Until it is ready the face shows the strip and a flat `ground`, never a spinner. A first screenful of twelve takes 50 to 90 ms, long enough to see, so the cards at the top of the Wallet are drawn once at 576 pixels when a budget opens. A card shows that picture until the one its size asks for is ready, and a change between light and dark keeps the old form up until the new one is. Round the width up to the next 32 pixels so a window resize reuses pictures.

Measured in a release build on a 2x display, on a page with thirty different designs: moving the page takes 0.4 to 0.5 ms of a 120 Hz frame's 8.3, and 2 to 4 in the frames where a row arrives. The thirty pictures are 23 MB, and the page holds about 70 MB more than the same page with one design. The art adds about 1.5 MB to the app.
