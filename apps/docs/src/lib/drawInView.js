(() => {
	const hero = document.querySelector('.hero');
	const view = new IntersectionObserver((entries) => {
		for (const { isIntersecting, target } of entries) {
			if (target === hero) hero.classList.toggle('away', !isIntersecting);
			else if (isIntersecting) {
				view.unobserve(target);
				target.classList.add('seen');
			}
		}
	}, { rootMargin: '0px 0px -8%' });
	if (hero) view.observe(hero);
	for (const drawing of document.querySelectorAll('.drawing:not(.on-load, .still)')) view.observe(drawing);
})();
