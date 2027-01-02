export interface SearchPage {
	url: string;
	excerpt: string;
	meta: { title?: string; section?: string };
}

interface SearchResponse {
	results: { data: () => Promise<SearchPage> }[];
}

interface Pagefind {
	options: (options: { baseUrl: string; excerptLength: number }) => Promise<void>;
	init: () => Promise<void>;
	debouncedSearch: (query: string) => Promise<SearchResponse | null>;
}

const shown = 8;
let loading: Promise<Pagefind> | undefined;

const load = async (base: string) => {
	const pagefind = await import(/* @vite-ignore */ `${base}pagefind/pagefind.js`) as Pagefind;
	await pagefind.options({ baseUrl: base, excerptLength: 24 });
	await pagefind.init();
	return pagefind;
};

export const prepareSearch = (base: string) => {
	loading ??= load(base).catch((error: unknown) => {
		loading = undefined;
		throw error;
	});
	return loading;
};

export const searchPages = async (base: string, query: string) => {
	const response = await (await prepareSearch(base)).debouncedSearch(query);
	if (!response) return undefined;
	return Promise.all(response.results.slice(0, shown).map((result) => result.data()));
};
