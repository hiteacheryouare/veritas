export type ThemeChoice = 'system' | 'light' | 'dark';

export const themeKey = 'veritas.theme';

export const themeLabels: Record<ThemeChoice, string> = {
	system: 'Theme: System',
	light: 'Theme: Light',
	dark: 'Theme: Dark',
};

export const parseTheme = (stored: string | null | undefined): ThemeChoice => (stored === 'light' || stored === 'dark' ? stored : 'system');

export const nextTheme = (choice: ThemeChoice, systemIsDark: boolean): ThemeChoice => {
	const matching = systemIsDark ? 'dark' : 'light';
	const opposite = systemIsDark ? 'light' : 'dark';
	if (choice === 'system') return opposite;
	return choice === opposite ? matching : 'system';
};
