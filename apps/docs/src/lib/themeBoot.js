(() => {
	try {
		const choice = localStorage.getItem('veritas.theme');
		if (choice === 'light' || choice === 'dark') document.documentElement.dataset.bsTheme = choice;
	} catch {}
})();
