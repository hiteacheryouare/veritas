/// What VoiceOver says about each design and what the picker searches, copied
/// from `design/card-words.md`. `CardArtTests` holds the two together.
public struct CardDesignWords: Equatable, Sendable {
	/// What the lamp form shows, and what the day form shows.
	public let night: String
	public let day: String
	public let search: [String]
}

public extension CardDesign {
	var words: CardDesignWords { CardDesignWords.all[id]! }
}

extension CardDesignWords {
	static let all: [String: CardDesignWords] = [
		"coffee": CardDesignWords(
			night: "A fern glows in the milk.",
			day: "A cup of coffee from above, beans on a wooden table.",
			search: ["cafe", "coffee shop", "latte", "latte art", "cup", "beans", "barista", "fern"]),
		"treats": CardDesignWords(
			night: "The sprinkles glow in every color.",
			day: "One big doughnut with sprinkles, on lace.",
			search: ["doughnut", "donut", "sprinkles", "bakery", "pastry", "dessert", "sweets", "lace"]),
		"dining": CardDesignWords(
			night: "Every scale on the fish catches the light.",
			day: "A whole fish with lemon, on a checked tablecloth.",
			search: ["restaurant", "dinner", "fish", "seafood", "plate", "fork and knife", "gingham", "tablecloth"]),
		"market": CardDesignWords(
			night: "Every segment of the fruit glows.",
			day: "Halved citrus fruit and leaves, edge to edge.",
			search: ["citrus", "fruit", "supermarket", "grocery store", "farmers market", "halftone", "risograph"]),
		"movies": CardDesignWords(
			night: "The moon and the paper boat on the screen light up.",
			day: "An old picture house, its audience watching a boat at sea.",
			search: ["cinema", "film", "theater", "picture house", "curtains", "audience", "paper boat", "moon"]),
		"music": CardDesignWords(
			night: "Rings of light run through the grooves.",
			day: "A record on a turntable, over a sunburst.",
			search: ["record", "vinyl", "turntable", "record player", "record store", "lp", "sunburst"]),
		"games": CardDesignWords(
			night: "The gems glow, and a light comes on in the castle.",
			day: "A small pixel knight, some gems and a castle.",
			search: ["pixel art", "video games", "8-bit", "retro", "arcade", "knight", "castle", "gems", "console"]),
		"books": CardDesignWords(
			night: "A bookworm peeks out from the top of the shelf.",
			day: "A crowded bookshelf with a plant at one end.",
			search: ["bookshelf", "bookstore", "reading", "novels", "bookworm", "worm", "shelf"]),
		"pets": CardDesignWords(
			night: "The cat is wide awake.",
			day: "A cat asleep beside a ball of wool.",
			search: ["cat", "kitten", "yarn", "wool", "sleeping", "pet store", "vet"]),
		"travel": CardDesignWords(
			night: "The route to the X glows, and so does north.",
			day: "A sea chart of islands, a compass rose and a boat.",
			search: ["map", "compass", "nautical", "islands", "treasure map", "voyage", "trip", "vacation", "airline"]),
		"cycling": CardDesignWords(
			night: "The headlight is on and the spokes glow.",
			day: "A bicycle against rolling hills and a low sun.",
			search: ["bicycle", "bike", "cycling", "bike shop", "hills", "ride", "sunset", "sports"]),
		"space": CardDesignWords(
			night: "A bear made of stars shines above the planet.",
			day: "A ringed planet and a small rocket in space.",
			search: ["planet", "rocket", "space", "saturn", "stars", "constellation", "bear", "children", "toy store"]),
		"tailor": CardDesignWords(
			night: "The thread through the button glows.",
			day: "A big button, half sewn on, with a needle and thread.",
			search: ["button", "needle", "thread", "sewing", "tailor", "fashion", "clothing store"]),
		"scent": CardDesignWords(
			night: "The flower in the bottle glows.",
			day: "A round perfume bottle with a flower inside.",
			search: ["perfume", "fragrance", "bottle", "flower", "makeup", "cosmetics", "salon", "spa"]),
		"armchair": CardDesignWords(
			night: "The lamp beside the good chair is on.",
			day: "The good chair by a lamp, a book on the seat.",
			search: ["armchair", "chair", "furniture", "lamp", "living room", "reading", "decor", "cozy"]),
		"parcel": CardDesignWords(
			night: "A heart is stamped on the box.",
			day: "Two pigeons carry a parcel through the sky.",
			search: ["package", "parcel", "box", "delivery", "shipping", "mail", "pigeons", "birds", "heart"]),
		"birthday": CardDesignWords(
			night: "Every candle on the cake glows.",
			day: "A three-tier cake with candles, in a burst of confetti.",
			search: ["cake", "candles", "party", "celebration", "dessert", "bakery"]),
		"holidays": CardDesignWords(
			night: "The moon is up and every window glows.",
			day: "A cut-paper house among snowy pines.",
			search: ["christmas", "winter", "cottage", "house", "holly", "moon", "cut paper", "papercut"]),
		"thank-you": CardDesignWords(
			night: "Someone has written on the envelope.",
			day: "A letter sealed with a wax heart.",
			search: ["letter", "envelope", "wax seal", "heart", "note", "card", "gratitude"]),
		"rings": CardDesignWords(
			night: "The diamond and the flowers glow.",
			day: "Two linked rings inside a wreath of roses.",
			search: ["rings", "wreath", "roses", "diamond", "engagement", "marriage", "anniversary"]),
		"kingfisher": CardDesignWords(
			night: "Two fish swim in the ripples.",
			day: "A kingfisher on a branch over still water and reeds.",
			search: ["kingfisher", "bird", "pond", "river", "reeds", "cattails", "ripples", "fish"]),
		"open-road": CardDesignWords(
			night: "The headlights are on and fireflies rise from the wheat.",
			day: "A pickup with a dog aboard rolls past the wheat.",
			search: ["pickup", "truck", "farm", "wheat", "barn", "country", "dog", "fireflies", "sunset"]),
		"furrows": CardDesignWords(
			night: "Seedlings glow in every row.",
			day: "Plowed rows roll up to a barn, a tractor at work.",
			search: ["farm", "fields", "plowed", "rows", "tractor", "barn", "silo", "countryside", "seedlings"]),
		"main-street": CardDesignWords(
			night: "The windows are lit, and the cat on the roof glows.",
			day: "Shops with homes above them, and a cat on the roof.",
			search: ["shops", "small town", "storefronts", "town", "houses", "cat", "neighbors", "dog"]),
		"tortoise": CardDesignWords(
			night: "Every plate of the tortoise's shell glows.",
			day: "A tortoise walking across tortoiseshell.",
			search: ["tortoise", "turtle", "tortoiseshell", "shell", "reptile", "hexagons"]),
		"windowsill": CardDesignWords(
			night: "The moon fills the glass and steam rises from the mug.",
			day: "Houseplants and a mug on a sunny windowsill.",
			search: ["houseplants", "plants", "cactus", "window", "mug", "tea", "moon"]),
		"paper-plane": CardDesignWords(
			night: "The loop it flew glows behind it.",
			day: "A paper plane on one bright color, its path looping behind.",
			search: ["paper plane", "paper airplane", "plane", "flight", "loop", "bright", "minimal"]),
		"truth": CardDesignWords(
			night: "The goddess is down a well, a star in her mirror.",
			day: "An engraved plate of Veritas, goddess of truth, holding a mirror.",
			search: ["goddess", "veritas", "mirror", "roman", "engraved", "banknote", "well", "star"]),
		"facets": CardDesignWords(
			night: "The edges of the cut glow.",
			day: "A cut gemstone seen from straight above.",
			search: ["gem", "gemstone", "jewel", "birthstone", "facets", "crystal", "geometric"]),
		"night-flight": CardDesignWords(
			night: "The horizon glows and the cities light up below.",
			day: "A small plane crosses the moon above the curving earth.",
			search: ["airplane", "plane", "flight", "moon", "night", "travel", "earth", "cities"]),
		"mended": CardDesignWords(
			night: "Two fish swim in the bowl.",
			day: "A bowl mended with lines of gold.",
			search: ["kintsugi", "bowl", "pottery", "ceramic", "cracks", "mended", "gold", "fish"]),
		"feather": CardDesignWords(
			night: "The feather shimmers in every color at once.",
			day: "A single feather on a plain card.",
			search: ["feather", "quill", "plain", "simple", "minimal", "rainbow", "iridescent"]),
		"aurora": CardDesignWords(
			night: "The deer's antlers glow.",
			day: "Northern lights over mountains, a frozen lake and a deer.",
			search: ["aurora", "northern lights", "mountains", "deer", "antlers", "frozen lake", "winter", "night sky"]),
		"copper": CardDesignWords(
			night: "The burner is lit under the pan.",
			day: "An egg frying in a copper pan, with tomatoes.",
			search: ["egg", "frying pan", "copper pan", "cooking", "kitchen", "breakfast", "tomatoes", "stove"]),
		"lattice": CardDesignWords(
			night: "A star shines in the middle of the knot.",
			day: "Eight ribbons woven into a rosette, on a fine pattern.",
			search: ["rosette", "ribbons", "woven", "knot", "interlace", "guilloche", "star"]),
		"double": CardDesignWords(
			night: "Four small planets ride the rings.",
			day: "Broken rings around a horizon, sky above and land below.",
			search: ["rings", "circles", "horizon", "sun", "star trails", "planets"]),
		"sediment": CardDesignWords(
			night: "A fossil shell lies curled in the rock.",
			day: "Fine lines folded like layers of rock, with one gold seam.",
			search: ["rock", "strata", "layers", "geology", "fossil", "ammonite", "lines"]),
		"eureka": CardDesignWords(
			night: "The disc turns out to be a light bulb.",
			day: "A spun disc set in brushed metal.",
			search: ["brushed metal", "metal", "disc", "light bulb", "idea", "archimedes"]),
		"beads": CardDesignWords(
			night: "The beads are planets on their orbits.",
			day: "Beads of liquid metal, one big and many small.",
			search: ["mercury", "liquid metal", "beads", "droplets", "chrome", "planets", "orbits"]),
		"canyon": CardDesignWords(
			night: "A tent and a campfire glow by the river.",
			day: "A cut-paper canyon with a thin gold river.",
			search: ["canyon", "river", "gold", "cut paper", "papercut", "desert", "camping", "campfire"]),
		"leaded": CardDesignWords(
			night: "Light shines through the glass.",
			day: "Big slanting panes of stained glass.",
			search: ["stained", "window", "panes", "church", "cathedral", "geometric"]),
		"stardust": CardDesignWords(
			night: "A comet leads the wave.",
			day: "A wave made of tiny specks of light.",
			search: ["specks", "particles", "sparkles", "glitter", "wave", "galaxy", "comet"]),
		"exposure": CardDesignWords(
			night: "The car that made the trails is on the hill.",
			day: "Trails of light climbing a hill at night.",
			search: ["light trails", "car", "road", "hill", "night drive", "headlights", "stars", "photography"]),
		"blocks": CardDesignWords(
			night: "A few of the cubes have lit windows.",
			day: "Cubes that seem to flip as you look.",
			search: ["cubes", "quilt", "tumbling blocks", "isometric", "optical illusion", "geometric", "windows"]),
		"forest": CardDesignWords(
			night: "Eyes watch from between the trees.",
			day: "A gilded art deco forest with an arrow flying through.",
			search: ["art deco", "forest", "trees", "arrow", "archer", "archery", "gilded", "eyes"]),
		"floor-plan": CardDesignWords(
			night: "Two rooms are lit and the cat sleeps on the bed.",
			day: "A floor plan of a small apartment, drawn to scale.",
			search: ["rent", "apartment", "floor plan", "architecture", "renter", "home", "cat"]),
		"one-line": CardDesignWords(
			night: "A fish swims under the boat.",
			day: "Sea, boat, mountains and sun, drawn in one line.",
			search: ["line drawing", "sailboat", "boat", "mountain", "sun", "sea", "vacation", "hotel", "fish"]),
		"windfall": CardDesignWords(
			night: "A pear falls through the color.",
			day: "Soft pools of color running into each other.",
			search: ["gradient", "soft", "pastel", "blur", "rainbow", "pear", "fruit"]),
		"harbor": CardDesignWords(
			night: "The lines glow neon and a cod swims under the bridge.",
			day: "A streetcar carrying a cat crosses a bridge of colored lines.",
			search: ["boston", "mbta", "t", "charlie", "streetcar", "trolley", "bridge", "cod", "sailboats"]),
		"lakefront": CardDesignWords(
			night: "Diamond-shaped fish swim under the tracks.",
			day: "A train on a trestle by the lake, cut from triangles.",
			search: ["chicago", "cta", "ventra", "l", "el", "elevated train", "triangles", "fish"]),
		"crossing": CardDesignWords(
			night: "A whale swims under the bridge.",
			day: "A big suspension bridge, fog rolling in and a ferry.",
			search: ["san francisco", "sf", "bay area", "clipper", "muni", "bart", "golden gate", "ferry", "whale"]),
		"wheel": CardDesignWords(
			night: "One of the wheel's pods is a pearl.",
			day: "A great wheel, day on one side, night on the other.",
			search: ["london", "tfl", "oyster", "tube", "double-decker bus", "big ben", "observation wheel", "river"]),
		"morning": CardDesignWords(
			night: "The rising sun is half a watermelon.",
			day: "The first bullet train of the day passes the mountain.",
			search: ["tokyo", "japan", "jr", "suica", "pasmo", "shinkansen", "bullet train", "mount fuji"]),
		"hill": CardDesignWords(
			night: "A boat sails in the harbor.",
			day: "A double-deck tram climbs a ribbon of color above the city.",
			search: ["hong kong", "hk", "octopus", "tram", "double-decker", "skyline"]),
		"vault": CardDesignWords(
			night: "The coffers glow and the platform lights come up.",
			day: "A train pulls in under a coffered ceiling.",
			search: ["washington", "dc", "wmata", "metro", "smartrip", "coffered", "vaulted", "station", "subway"]),
		"airbrush": CardDesignWords(
			night: "Cherry blossoms are out, and the train and dome are lit.",
			day: "An airbrushed dome and monument, with a train arcing over hills.",
			search: ["washington", "dc", "wmata", "metro", "smartrip", "capitol", "monument", "cherry blossoms", "airbrushed", "train"]),
		"night-bus": CardDesignWords(
			night: "The rain glows in every street light's color.",
			day: "A late bus through the city in the rain.",
			search: ["seattle", "king county metro", "orca", "bus", "rain", "rainy", "night", "city lights"]),
		"skyline": CardDesignWords(
			night: "A rat carries a slice of pizza home.",
			day: "A stone bridge and tall towers over a river of stripes.",
			search: ["new york", "nyc", "mta", "omny", "brooklyn bridge", "pizza rat", "rat", "water tank"]),
		"elevated": CardDesignWords(
			night: "The sun is an old subway token.",
			day: "An elevated train passes water tanks and a fire escape.",
			search: ["new york", "nyc", "mta", "metrocard", "el", "elevated train", "fire escape", "halftone", "risograph"]),
		"slant": CardDesignWords(
			night: "A lit train full of riders runs through the stripe.",
			day: "City sights climb a slant: a bridge, a bagel, a pigeon.",
			search: ["new york", "nyc", "mta", "metrocard", "subway", "bagel", "pigeon", "hydrant", "brooklyn bridge", "water tank"]),
		"platform": CardDesignWords(
			night: "The headlights and the windows light up.",
			day: "A new train pulls into the station, set in tile.",
			search: ["new york", "nyc", "mta", "omny", "subway", "station", "mosaic", "tile", "train"]),
		"kite": CardDesignWords(
			night: "A kite with a key on its string meets the lightning.",
			day: "A trolley passes rowhouses and a clock tower with a statue.",
			search: ["philadelphia", "philly", "septa", "trolley", "city hall", "william penn", "ben franklin", "rowhouses", "lightning", "linocut"]),
		"pleats": CardDesignWords(
			night: "The folds make a bell with a crack in it.",
			day: "A key folded from zigzag paper.",
			search: ["philadelphia", "philly", "septa", "key", "liberty bell", "bell", "folded paper", "origami", "zigzag", "chevron"]),
		"rosette": CardDesignWords(
			night: "Rings of light circle the star.",
			day: "Fine engraved rings around a small star.",
			search: ["guilloche", "rings", "circles", "concentric", "engraved", "banknote", "star"]),
		"waves": CardDesignWords(
			night: "The crests of the waves glow.",
			day: "Rows of engraved waves under a low sun.",
			search: ["sea", "ocean", "water", "wavy", "lines", "sun"]),
		"rays": CardDesignWords(
			night: "The sun and its rays glow.",
			day: "A sun inside a fan of rays.",
			search: ["sun", "rays", "sunburst", "fan", "art deco", "engraved"]),
		"contours": CardDesignWords(
			night: "A few of the contour lines glow.",
			day: "Contour lines like a map of hills.",
			search: ["topographic", "topo", "map", "terrain", "hills", "elevation", "lines"]),
		"spiral": CardDesignWords(
			night: "The spirograph stars glow.",
			day: "Spirograph stars and a dark ring.",
			search: ["spirograph", "stars", "geometric", "circles", "lines", "ring"]),
		"scales": CardDesignWords(
			night: "A few of the scallops glow.",
			day: "Overlapping scallops, a few in a brighter color.",
			search: ["scales", "fish scales", "seigaiha", "shells", "waves", "japanese"]),
		"weave": CardDesignWords(
			night: "A few of the squares glow.",
			day: "A basket weave with a few squares picked out.",
			search: ["weave", "woven", "wicker", "rattan", "checks", "squares"]),
		"tiles": CardDesignWords(
			night: "The stars in the tiles glow.",
			day: "Star-shaped tiles repeating in a grid.",
			search: ["stars", "geometric", "mosaic", "grid", "floor", "ceramic"])
	]
}
