import type { AtRule, Declaration, Plugin } from 'postcss';

interface BootstrapSources {
	css: string;
	scripts: string[];
}

const prefixed = /--bs-([a-z0-9-]+)/g;
const customProperty = /(?<![\w-])--([a-z0-9][a-z0-9-]*)/g;
const readByScript = /["'`]--(?!bs-)([a-z][a-z0-9-]+)["'`]/g;

const namesIn = (source: string, pattern: RegExp) => [...source.matchAll(pattern)].map(([, name]) => name);

// Quirk: Bootstrap 6 compiled from Sass emits its tokens bare (`--fg-body`) and adds `--bs-` in a PostCSS
// pass of its own, which its npm package leaves out. Its scripts still read `--drawer-inline` bare, so
// that name has to stay as it is or a responsive drawer never learns that it sits inline.
export const tokenPrefix = ({ css, scripts }: BootstrapSources): Plugin => {
	const bare = new Set(scripts.flatMap((script) => namesIn(script, readByScript)));
	const ours = new Set(namesIn(css, prefixed).filter((name) => !bare.has(name)));

	const rename = (text: string) => text.replace(customProperty, (match, name: string) => (ours.has(name) ? `--bs-${name}` : match));

	return {
		postcssPlugin: 'bootstrap-token-prefix',
		prepare: (result) => {
			if (!result.opts.from?.includes('.scss')) return {};
			return {
				Declaration: (declaration: Declaration) => {
					const prop = rename(declaration.prop);
					const value = rename(declaration.value);
					if (prop !== declaration.prop) declaration.prop = prop;
					if (value !== declaration.value) declaration.value = value;
				},
				AtRule: {
					property: (rule: AtRule) => {
						const params = rename(rule.params);
						if (params !== rule.params) rule.params = params;
					},
				},
			};
		},
	};
};
