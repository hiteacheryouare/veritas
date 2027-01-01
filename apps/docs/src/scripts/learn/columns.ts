export interface Column { label: string; parts: number[] }

const labelEvery = (count: number) => (count <= 12 ? 1 : count <= 24 ? 2 : 5);

export const columnsHtml = (columns: Column[]) => {
	const top = Math.max(1, ...columns.map((c) => c.parts.reduce((a, b) => a + b, 0)));
	const every = labelEvery(columns.length);
	const bars = columns.map((c, i) => {
		const segments = c.parts.map((p, k) => `<span class="segment segment-${k}" style="height: ${(p / top) * 100}%"></span>`).join('');
		return `<div class="column" data-index="${i}">${segments}</div>`;
	}).join('');
	const labels = columns.map((c, i) => `<span>${(i + 1) % every === 0 || i === 0 ? c.label : ''}</span>`).join('');
	return `<div class="bars" style="--count: ${columns.length}">${bars}</div><div class="ticks" style="--count: ${columns.length}" aria-hidden="true">${labels}</div>`;
};

export const wireColumns = (chart: HTMLElement, readout: HTMLElement, describe: (index: number) => string) => {
	let current = 0;
	const show = (index: number) => {
		const columns = chart.querySelectorAll<HTMLElement>('.column');
		if (columns.length === 0) return;
		current = Math.min(Math.max(index, 0), columns.length - 1);
		columns.forEach((c, i) => c.classList.toggle('active', i === current));
		readout.textContent = describe(current);
	};
	chart.addEventListener('pointermove', (event) => {
		const column = (event.target as Element).closest<HTMLElement>('.column');
		if (column) show(Number(column.dataset.index));
	});
	chart.addEventListener('keydown', (event) => {
		const count = chart.querySelectorAll('.column').length;
		const step = { ArrowRight: 1, ArrowLeft: -1, Home: -count, End: count }[event.key];
		if (step === undefined) return;
		event.preventDefault();
		show(current + step);
	});
	return { show, reset: () => show(Math.min(current, chart.querySelectorAll('.column').length - 1)) };
};
