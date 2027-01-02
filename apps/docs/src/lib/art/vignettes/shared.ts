import { box, poly, stroke } from '../geometry.ts';
import { marks } from '../marks.ts';
import { placed, type Plate } from '../plate.ts';
import { floor } from '../scenery.ts';

export const standing = (p: Plate, name: string, x: number, by: number, base = floor, foot = 44, plain = false) =>
	marks[name](placed(p, x - 24 * by, base - foot * by, by, plain));

export const openEnvelope = (p: Plate, x: number, y: number, width: number, height: number) => {
	p.body(poly([x, y], [x + width / 2, y - height * 0.56], [x + width, y]));
	return () => {
		const front = box(x, y, width, height, height * 0.06);
		p.body(front);
		p.tone(front);
		p.cover(poly([x, y + height], [x + width / 2, y + height * 0.42], [x + width, y + height]), 0);
		p.rim(stroke([x + 2, y + height - 2], [x + width / 2, y + height * 0.42], [x + width - 2, y + height - 2]));
		p.rim(front);
	};
};
