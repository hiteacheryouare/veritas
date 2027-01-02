import { arc, box, close, oval, poly, sample, shift, spin, spline, stroke, turned, within, type Line } from '../geometry.ts';
import { turn, type Point } from '../path.ts';
import { lathework, rings, rose, ruled, spokes, strip, twist, weave } from '../patterns.ts';
import type { Plate } from '../plate.ts';
import { band, bow, card, cog, coin, coinStack, envelope, flag } from '../props.ts';

export const money = {
	envelope: (p: Plate) => envelope(p, 4, 10, 40, 28),

	moveBudget: (p: Plate) => {
		envelope(p, 3, 4, 27, 19, { seal: false });
		envelope(p, 18, 25, 27, 19, { seal: false });
		p.mark(spline([[34.5, 8], [41, 10.5], [41.5, 20]]));
		p.markSolid(poly([37.5, 17.5], [45.5, 17.5], [41.5, 22.8]));
	},

	moveMoney: (p: Plate) => {
		for (const [from, to] of [[200, 340], [20, 160]]) {
			const way = arc(24, 24, 16, from, to, 15);
			if (p.cut.large) p.fine(weave(way, 2.6, 5, 3));
			else p.line(way);
		}
		coin(p, 10, 24, 8.5);
		coin(p, 38, 24, 8.5);
		const passing = oval(24, 9, p.cut.large ? 4.6 : 4.2);
		p.cover(passing);
		p.markSolid(passing);
	},

	budgetMonth: (p: Plate) => {
		const page = box(5, 8, 38, 35, 4);
		p.body(page, within(page, ruled(box(5, 8, 38, 10), p.cut.large ? 2.5 : 5, { from: 0.9 })));
		p.rim(stroke([5, 18.5], [43, 18.5]));
		for (const x of [14.5, 33.5]) band(p, [[x, 4], [x, 12]], p.cut.rim * 0.1);
		const [across, down] = p.cut.large ? [5, 3] : [3, 2];
		const days = Array.from({ length: across * down }, (_, i): Point => [5 + (38 * ((i % across) + 0.75)) / (across + 0.5), 18.5 + (24.5 * (Math.floor(i / across) + 0.72)) / (down + 0.44)]);
		const today = p.cut.large ? 8 : 4;
		p.fine(days.filter((_, i) => i !== today).map(([x, y]) => oval(x, y, p.cut.fine)));
		p.markSolid(oval(...days[today], p.cut.large ? 2.6 : 3.4));
	},

	setAside: (p: Plate) => {
		const dome = close(arc(24, 35, 17, 180, 360, 23));
		p.body(dome);
		p.fine(arc(24, 35, 12.5, 200, 262, 18));
		p.body(oval(24, 9.2, 2.6));
		p.body(box(4, 35, 40, 5, 2.5));
		const kept = oval(25.5, 27, 5.2);
		p.markSolid(kept);
	},

	tags: (p: Plate) => {
		const lean = (line: Line) => spin(line, -38, 24, 24);
		const tag = lean(poly([4, 25], [13.5, 12.5], [41.5, 12.5], [41.5, 37.5], [13.5, 37.5]));
		p.body(tag);
		p.fence(tag);
		p.body(lean(oval(13, 25, 2.5)));
		p.line(spline([[12, 31], [6.4, 33.5], [5, 40.5], [10.5, 43.5]]));
		p.mark(lean(rose(27.5, 25, p.cut.large ? 7.6 : 7, p.cut.large ? 8 : 5, 0.18)));
	},

	coin: (p: Plate) => {
		p.body(oval(24, 24, 20.5));
		if (p.cut.large) p.line(spokes(24, 24, 17.8, 18.8, 48));
		p.fine(oval(24, 24, 16.4));
		if (p.cut.large) p.fine(lathework(24, 24, { inner: 6.5, outer: 15, lobes: 12, waves: 1, step: 6, swell: 3 }));
		p.markSolid(rose(24, 24, p.cut.large ? 4.4 : 9, 6, 0.4));
	},

	coins: (p: Plate) => {
		coinStack(p, 33, 42, 10.5, p.cut.large ? 3 : 2, p.cut.large ? 5 : 6.5);
		coinStack(p, 17, 44, 12.5, p.cut.large ? 6 : 4, p.cut.large ? 5 : 6.5, true);
	},

	bill: (p: Plate) => {
		const teeth = 4;
		const edge = Array.from({ length: teeth * 2 + 1 }, (_, i): Point => [38 - (i * 28) / (teeth * 2), i % 2 === 0 ? 40 : 44]);
		p.body(poly([10, 4], [38, 4], ...edge));
		if (p.cut.large) p.fine(stroke([12.1, 38.6], [12.1, 6.1], [35.9, 6.1], [35.9, 38.6]));
		const rows = p.cut.large ? [11, 15, 19, 23] : [12, 19.5];
		p.fine(rows.map((y) => stroke([15, y], [26, y])), rows.map((y) => stroke([30, y], [33, y])));
		p.mark(stroke([15, 31], [33, 31]));
	},

	paycheck: (p: Plate) => {
		const slip = box(2.5, 11, 43, 27, 3);
		p.body(slip);
		p.fence(slip);
		if (p.cut.large) p.fine(weave([[7.5, 19], [40.5, 19]], 2.9, 5, 4));
		else p.fine(stroke([9, 20], [39, 20]));
		p.line(stroke([8.5, 30.5], [20, 30.5]));
		p.mark(spline([[26, 31], [28.5, 26.5], [30, 31.5], [32.5, 27.5], [34, 31], [39.5, 29]]));
	},

	automation: (p: Plate) => {
		cog(p, 18, 19, 14.5, 10, 0);
		cog(p, 35.2, 34.6, 10, 7, 14, true);
	},

	goal: (p: Plate) => {
		p.body(oval(24, 24, 20.5));
		if (p.cut.large) {
			p.fine(oval(24, 24, 18.6), twist(24, 24, 14.8, 3, 14, 3));
			p.line(oval(24, 24, 11));
			p.fine(oval(24, 24, 9.2));
		} else p.line(oval(24, 24, 12.5));
		p.markSolid(oval(24, 24, p.cut.large ? 6 : 6.5));
	},

	goalReached: (p: Plate) => {
		const back = poly([22, 42], [34.5, 24], [45, 42]);
		p.body(back);
		p.fine(within(back, ruled(poly([34.5, 24], [45, 42], [37, 42], [35.5, 33]), p.cut.gap, { lean: 58 })));
		const front = poly([3, 42], [20, 16], [37, 42]);
		p.body(front);
		p.fine(within(front, ruled(poly([20, 16], [37, 42], [23, 42], [25, 34], [21.5, 27]), p.cut.gap, { lean: 58 })));
		flag(p, 20, 3.5, 13, 15);
	},

	debtPaydown: (p: Plate) => {
		p.rim(stroke([2, 39.5], [46, 39.5]));
		for (const [x, r] of [[14, 11.5], [32, 6.5]]) {
			p.rim(oval(x, 39.5 - r, r));
			p.fine(oval(x, 39.5 - r, r - p.cut.gap));
			if (p.cut.large) p.fine(rose(x, 39.5 - r, r - p.cut.gap * 1.6, r > 8 ? 12 : 8, 0.16));
		}
		p.markSolid(oval(43, 36.4, 2.8));
	},

	loanPaidOff: (p: Plate) => {
		const deed = box(6, 4, 31, 38, 2.5);
		p.body(deed);
		p.fence(deed);
		const rows = p.cut.large ? [12, 16, 20, 24] : [13, 21];
		p.fine(rows.map((y, i) => stroke([12, y], [i === rows.length - 1 ? 23 : 31, y])));
		for (const side of [-1, 1]) {
			const tail = poly([33 + side * 1, 33], [33 + side * 6, 32], [33 + side * 8, 46], [33 + side * 4.6, 43], [33 + side * 2, 46]);
			p.markBody(tail);
		}
		const frill = sample((t) => [33 + (8.6 + 0.7 * Math.cos(12 * t)) * Math.cos(t), 30 + (8.6 + 0.7 * Math.cos(12 * t)) * Math.sin(t)], 0, turn, 140);
		p.markBody(frill);
		if (p.cut.large) p.markFine(rose(33, 30, 5.8, 8, 0.2));
		else p.markSolid(oval(33, 30, 3));
	},

	savings: (p: Plate) => {
		const jar = turned(24, [[9, 15], [9, 18], [14.5, 23], [14.5, 40], [12, 43.5], [0, 43.5]]);
		p.body(jar);
		const pile = p.cut.large
			? [[14.6, 38.6, 4], [23.6, 39.2, 4], [32.8, 38.8, 4], [19, 32, 4], [28.3, 32.2, 4]]
			: [[17, 37, 4.5], [29, 37.5, 4.5]];
		for (const [x, y, r] of pile) {
			p.line(within(jar, [oval(x, y, r)]));
			if (p.cut.large) p.fine(oval(x, y, 1.9));
		}
		p.fine(arc(24, 30, 11.6, 196, 222, 12));
		p.body(box(12.5, 12, 23, 5, 2));
		p.markSolid(oval(24, 5.6, 4));
	},

	wallet: (p: Plate) => {
		card(p, 9, 5, 28, 16);
		if (p.cut.large) p.fine(stroke([12.5, 8.6], [33.5, 8.6]));
		const fold = box(3.5, 11, 38, 32, 5);
		p.body(fold);
		const inner = p.fence(fold);
		if (p.cut.large) p.shade(inner, 6);
		const clasp = box(27, 20.5, 18, 13, 5.5);
		p.body(clasp);
		p.fence(clasp, 1.8);
		p.markSolid(oval(34.5, 27, 2.7));
	},

	card: (p: Plate) => {
		const face = card(p, 2.5, 9, 43, 30);
		if (p.cut.large) p.fine(within(p.fence(face), lathework(36, 33, { inner: 7, outer: 21, lobes: 12, waves: 1, step: 6, swell: 5 })));
		else p.fine(within(face, rings(40, 36, 6, 16, 5)));
		const chip = box(9, 17, 9, 7.5, 1.8);
		p.cover(chip);
		p.markSolid(chip);
	},

	giftCard: (p: Plate) => {
		const face = card(p, 2.5, 12, 43, 30);
		if (p.cut.large) p.tone(p.fence(face), 45);
		const [x, y, half] = [31, 25, 2.1];
		for (const spine of [stroke([x, 12], [x, 42]), stroke([2.5, y], [45.5, y])]) p.cover(strip(spine, half), 0);
		p.line(stroke([x - half, 12], [x - half, y - half], [2.5, y - half]), stroke([x + half, 12], [x + half, y - half], [45.5, y - half]), stroke([x - half, 42], [x - half, y + half], [2.5, y + half]), stroke([x + half, 42], [x + half, y + half], [45.5, y + half]));
		p.rim(face);
		bow(p, x, y - 2, 11);
	},

	transitCard: (p: Plate) => {
		const face = card(p, 2.5, 9, 43, 30);
		const route = spline([[2.5, 31], [12, 31], [20, 29], [25, 20], [34, 17], [45.5, 17]]);
		if (p.cut.large) p.fine(...[-7.5, -5, -2.5, 2.5, 5, 7.5].map((by) => within(face, [shift(route, 0, by)])).flat());
		p.rim(route);
		for (const [x, y] of [[11, 31], [36, 17]]) p.body(oval(x, y, 2.7));
		const here = oval(23.6, 23.2, 4);
		p.cover(here);
		p.markSolid(here);
	},

	putAway: (p: Plate) => {
		const face = card(p, 9, 4, 30, 24);
		if (p.cut.large) p.tone(p.fence(face));
		else p.fine(stroke([10, 12], [38, 12]));
		const drawer = box(3.5, 21, 41, 22.5, 3);
		p.body(drawer);
		const inner = p.fence(drawer);
		if (p.cut.large) p.shade(inner, 6);
		const pull = box(17, 29.5, 14, 5, 2.5);
		p.cover(pull);
		p.markSolid(pull);
	},
};
