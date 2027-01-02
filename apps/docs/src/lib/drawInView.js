(() => {
	const seen = new IntersectionObserver((entries) => {
		for (const { isIntersecting, target } of entries) {
			if (!isIntersecting) continue;
			seen.unobserve(target);
			target.classList.add('seen');
		}
	}, { rootMargin: '0px 0px -8%' });
	for (const drawing of document.querySelectorAll('.drawing:not(.on-load)')) seen.observe(drawing);
})();
