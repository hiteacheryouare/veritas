# Card art

The Wallet's 51 card designs: 169 colors in all, each with a day form and a lamp form. The drawing code is the spec. It lives in `tools/brand/cards/`, and `render.sh` there draws every sheet (the commands are at the top of `Render.swift`). Names are placeholders until content-writer picks them. The rules for using a card on screen are in `components.md`, Card face.

## The idea

Every card looks engraved, like the bank note icons. By day it is ink on paper. In dark mode it is the same card under a UV lamp: the paper goes dark, some of the ink glows, and most cards show something the day form doesn't have.

## The rules

1. **Nothing passes for a real card.** No chip, contactless mark, magnetic stripe, network mark, card number or expiry in the art. The strip is ours and is always solid.
2. **No brand.** No logo, wordmark, mascot, portrait or signature artwork, and no real card's name in the art, the picker, a design's id or a comment. A card may borrow a mood: a color, a kind of scene, a finish. If the borrowed thing is what people would recognize the brand by, leave it out.
3. **No words or figures in the art.** It would have to be translated, and it would compete with the amount.
4. **The strip covers the bottom.** Keep the subject above y = 392. What is below still has to look finished, because the register and the picker show the whole card.
5. **Flat color and lines.** Shading is engraving (`engrave`, `engraveBall`, `lace`, `rosette`). No gradient, no blur, no texture image. The lamp form's glow is stacked strokes.
6. **It has to read at 22 × 14.** `focus` is the point and zoom the sidebar uses. Check the two tiny cards on every sheet.
7. **Two forms from one drawing.** The lamp form's colors come from the day colors (`CardTints`), so a colorway is only ever written once. `glowLine` and `glowFill` draw in the lamp form alone.

## The canvas

- 856 × 540 units, a tenth of a millimeter each, the size of a real card. Corner radius 31.8.
- A design is a list of marks (a filled path, a stroked path, a clip, a fade). It has no platform types beyond a path, so a port replays the list. `CardCanvas.draw` replays it into Core Graphics and `CardCanvas.svg` writes the same list as SVG.
- A colorway has a name and ten inks: `ground`, `shade`, `line`, `ink`, `light`, `main`, `second`, `third`, and `glow` and `spark` for the lamp.
- The strip and its two text colors are worked out from `ground`, not picked. Over all 338 strips the lowest contrast is 14.58:1 for text, 7.10:1 for secondary text and 5.75:1 for warning ink. `render.sh contrast` measures them again.

## The designs

Stored as `id` and the colorway's place in its list. Neither changes once shipped: a new colorway goes at the end, and a design that is dropped keeps its id and draws as Rosette in Ink.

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
| `games` | Games | Cherry, Sherbet, Ink | An arcade panel | Three pixel prizes appear |
| `books` | Books | Library, Morning, Seaside | A crowded shelf | A bookworm looks out |
| `pets` | Pets | Marmalade, Midnight, Snow | A cat being good, for now | Its eyes |
| `travel` | Travel | Chart, Desert, Night chart | A sea chart and a compass rose | The route and north |
| `cycling` | Outdoors | Clay, Alpine, Lavender | A bicycle over the hills | The headlight and the spokes |
| `space` | Toys and kids | Lagoon, Mint, Mustard | A ringed planet and a small rocket | A bear in the stars |

### Shopping
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `tailor` | Clothes | Navy tweed, Oatmeal, Heather | One good button, half sewn on | The thread |
| `scent` | Beauty | Blush, Vetiver, Iris | A round bottle with its flower inside | The flower |
| `armchair` | Home | Teal room, Plaster, Attic blue | The good chair, a lamp and a book | The lamp is on |
| `parcel` | Online shopping | Kraft, Night post, Butter | A parcel carried by two pigeons | A heart stamped on the box |

### Occasions
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `birthday` | Birthday | Confetti, Mint chip, Midnight | Three tiers of cake | The candles are lit |
| `holidays` | Holidays | Pine, First snow, Mulled | A street reflected in a glass ornament | The string lights |
| `thank-you` | Thank you | Rose, Sage, Ink | A letter sealed in wax | Writing on the envelope |
| `rings` | Wedding | Ivory, Dusty blue, Plum | Two rings in a wreath | The stone and the flowers |

### Everyday, for debit cards first
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `kingfisher` | Kingfisher | Blue, Reed, Sunrise | A kingfisher over still water | Two fish in the ripples |
| `open-road` | County road | Harvest, Blue hour, Clover | A pickup, wheat and a low sun | Headlights and fireflies |
| `furrows` | Furrows | Spring, Lavender, Rust | Plowed rows up to a barn | The seedlings come up glowing |
| `main-street` | Main street | Sky, Peach, Snow day | Five shops and the people over them | Lit windows, and the cat on the roof |
| `tortoise` | Tortoise | Amber, Moss, Tide | Tortoiseshell, with the tortoise still in it | Every plate of its shell |
| `windowsill` | Windowsill | Evergreen, Linen, Clay pink | Plants in a good window | The moon in the glass, and steam off the mug |
| `paper-plane` | Paper plane | Coral, Lime, Grape | One loud color and one paper plane | The path it flew |

### Credit
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `heron` | Heron | Silver, Gold, Rose gold | An engraved plate with a heron | The moon and its reflection |
| `facets` | Cut stone | Deep blue, Green, Red | A cut stone from straight above | The edges of the cut |
| `night-flight` | Night flight | Midnight blue, Graphite, Dusk | One small plane across the moon | The horizon and the cities |
| `mended` | Mended | Black, Celadon, Cobalt | A bowl put back together with gold | Two fish in the bowl |
| `feather` | Feather | White, Jay, Flamingo | One feather on a plain card | Every color at once |
| `aurora` | Northern lights | Violet, Emerald, Ember | Light over a frozen lake | A deer's antlers |
| `copper` | Copper pan | Burnt orange, Slate, Olive | An egg in a copper pan | The burner is lit |

### Transit
| id | Name | Colorways | The scene | Under the lamp |
|---|---|---|---|---|
| `harbor` | Harbor lines | Daylight, First light, Night game | Five lines weave in, two become a bridge, a streetcar crosses | Neon lines, and a cod under the arches |
| `lakefront` | Lakefront | Lake, Brick, Prairie | A lake, a city and a trestle cut from one triangle | Fish made of triangles |
| `tunnel` | Last stop | Midnight, Old token, Red line | A train coming out of the dark | The rings of the tunnel |
| `crossing` | Bay crossing | Deep blue, Bridge red, Fog | A big bridge, fog and a ferry | A whale |
| `wheel` | River wheel | Two blues, Ferry green, Rose | Day on one side of a great wheel, night on the other | One pod is a pearl |
| `morning` | Morning express | Silver, Blossom, Deep green | The first fast train past the mountain | The train's stripe |
| `hill` | Hill tram | Slate, Jade, Harbor dusk | A double-deck tram up a ribbon of color | A boat in the harbor |
| `vault` | Vault | Concrete, Gold leaf, Blueprint | A platform under a coffered ceiling | The coffers and platform lights |
| `night-bus` | Night bus | Wet street, Umbrella, Evergreen | The last bus, in the rain | Rain in every street light's color |

### Patterns
Eight designs with no subject, so they suit any card: `rosette` Rosette, `waves` Waves, `rays` Sunrise, `contours` Contours, `spiral` Spiral, `scales` Scallops, `weave` Basket, `tiles` Tiles. Each comes in Ink, Persimmon, Moss, Bone and Fig. Under the lamp some of the lines glow.

## Adding a design

Write it in the file for its category, add it to that file's `all`, then draw its sheet in both forms and look at the big card, the small ones and the two tiny ones. Run `render.sh contrast`. A design needs at least three colorways, a hidden detail and a place in the table above. A category needs four designs.

## In the app

The builder moves everything but `Render.swift` and `render.sh` into `VeritasDesign/CardArt/`, unchanged. It is about 220 KB of source and no image files. Keep `render.sh` working by pointing it at the new folder.

Drawing the whole sheet, about 271 cards, takes 2.4 seconds on an M-series Mac, so one card is about 9 ms. That is too slow to do in a scroll. `CardArtCache` draws a card once per design, colorway, form, pixel width and scale, off the main thread, and holds the picture while memory allows. Until it is ready the face shows the strip and a flat `ground`, never a spinner. Round the width up to the next 32 pixels so a window resize reuses pictures.
