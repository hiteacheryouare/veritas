interface Package {
	name: string;
	version?: string;
	license: string;
	href: string;
	use: string;
}

interface SitePackage extends Omit<Package, 'version'> {
	package: string;
	served: boolean;
}

export const appPackages: Package[] = [
	{ name: 'Actual Budget', version: '26.12.0', license: 'MIT', href: 'https://github.com/actualbudget/actual', use: 'Parts of the budget math, rules, and report and dashboard calculations are ported from its source.' },
	{ name: 'recharts', license: 'MIT', href: 'https://github.com/recharts/recharts', use: 'The value printed under each node of the Money flow report follows its calculation.' },
	{ name: 'fdlibm, as adapted in V8', license: 'The fdlibm notice and the V8 BSD license', href: 'https://github.com/v8/v8', use: 'The math the Monte Carlo report uses for its random draws.' },
	{ name: 'Bootstrap Icons', license: 'MIT', href: 'https://github.com/twbs/icons', use: 'The Veritas coin is drawn after its coin icon.' },
	{ name: 'rusqlite', version: '0.41.1', license: 'MIT', href: 'https://github.com/rusqlite/rusqlite', use: "Reads and writes the budget's SQLite database. It builds SQLite itself into the core, and SQLite is in the public domain." },
	{ name: 'zip', version: '9.5.0', license: 'MIT', href: 'https://github.com/zip-rs/zip2', use: "Reads and writes Actual's export files and Veritas's backups." },
	{ name: 'chrono', version: '0.4.45', license: 'MIT', href: 'https://github.com/chronotope/chrono', use: 'Works with dates.' },
	{ name: 'serde', version: '1.0.229', license: 'MIT', href: 'https://github.com/serde-rs/serde', use: "Converts the core's data to and from the formats it reads and writes." },
	{ name: 'argon2', version: '0.6.0', license: 'MIT', href: 'https://github.com/RustCrypto/password-hashes', use: "Turns the password you set into the key that protects a gift or transit card's number and PIN." },
	{ name: 'chacha20poly1305', version: '0.11.0', license: 'MIT', href: 'https://github.com/RustCrypto/AEADs', use: "Encrypts a gift or transit card's number and PIN." },
	{ name: 'zeroize', version: '1.9.1', license: 'MIT', href: 'https://github.com/RustCrypto/utils', use: "Wipes a gift or transit card's number and PIN from memory." },
	{ name: 'UniFFI', version: '0.32.2', license: 'MPL-2.0', href: 'https://github.com/mozilla/uniffi-rs', use: 'Connects the Rust core to the Swift app.' },
	{ name: 'rmcp, the Rust MCP SDK', version: '3.12.1', license: 'MIT and Apache-2.0', href: 'https://github.com/modelcontextprotocol/rust-sdk', use: 'Implements the Model Context Protocol, which the Magic Money helper uses to talk to an AI app.' },
	{ name: 'Other Rust crates', license: 'MIT, MIT-0, Zlib or Apache-2.0, with Unicode data under two Unicode licenses', href: 'https://github.com/hiteacheryouare/veritas/blob/mega/THIRD_PARTY_NOTICES.md#other-rust-crates', use: "Reads and writes CSV and JSON, matches the patterns in rules, creates IDs and handles the Magic Money helper's input and output. The rest are crates that these and the packages above depend on." },
];

export const sitePackages: SitePackage[] = [
	{ name: 'Bootstrap', package: 'bootstrap', served: true, license: 'MIT', href: 'https://github.com/twbs/bootstrap/blob/main/LICENSE', use: 'The layout, components and styles of this website' },
	{ name: 'Bootstrap Icons', package: 'bootstrap-icons', served: true, license: 'MIT', href: 'https://github.com/twbs/icons/blob/main/LICENSE', use: 'The icons on this website' },
	{ name: 'Pagefind', package: 'pagefind', served: true, license: 'MIT', href: 'https://github.com/Pagefind/pagefind/blob/main/LICENSE', use: 'The search on this website' },
	{ name: 'Astro', package: 'astro', served: false, license: 'MIT', href: 'https://github.com/withastro/astro/blob/main/LICENSE', use: 'Builds this website into static pages' },
	{ name: 'Astro MDX', package: '@astrojs/mdx', served: false, license: 'MIT', href: 'https://github.com/withastro/astro/blob/main/LICENSE', use: 'Builds this website into static pages' },
	{ name: 'Sass', package: 'sass', served: false, license: 'MIT', href: 'https://github.com/sass/dart-sass/blob/main/LICENSE', use: 'Compiles the styles' },
];
