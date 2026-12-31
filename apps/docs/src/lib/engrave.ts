type Point = [number, number];

const round = (n: number) => Math.round(n * 10) / 10;
const path = (points: Point[], close = false) =>
  "M" + points.map(([x, y]) => `${round(x)} ${round(y)}`).join("L") + (close ? "Z" : "");
const steps = (count: number) => Array.from({ length: count }, (_, i) => i);

export function guillocheRing(cx: number, cy: number, radius: number, swing: number, petals: number, strands: number) {
  const samples = petals * 24;
  return steps(strands).map((strand) =>
    path(
      steps(samples).map((step) => {
        const angle = (step / samples) * 2 * Math.PI;
        const reach = radius + swing * Math.sin(petals * angle + (strand / strands) * 2 * Math.PI);
        return [cx + reach * Math.cos(angle), cy + reach * Math.sin(angle)];
      }),
      true,
    ),
  );
}

export function rosette(cx: number, cy: number, radius: number, petals: number, strands: number) {
  const samples = petals * 32;
  return steps(strands).map((strand) => {
    const turn = (strand / strands) * 2 * Math.PI;
    return path(
      steps(samples).map((step) => {
        const angle = (step / samples) * 2 * Math.PI;
        const reach = radius * (0.55 + 0.45 * Math.cos(petals * angle + turn));
        return [cx + reach * Math.cos(angle + turn / petals), cy + reach * Math.sin(angle + turn / petals)];
      }),
      true,
    );
  });
}

export function lace(length: number, centre: number, swing: number, period: number, strands: number) {
  const samples = Math.ceil(length / 4);
  return steps(strands).map((strand) =>
    path(
      steps(samples + 1).map((step) => {
        const x = (step / samples) * length;
        return [x, centre + swing * Math.sin((x / period + strand / strands) * 2 * Math.PI)];
      }),
    ),
  );
}

export function ticks(cx: number, cy: number, inner: number, outer: number, count: number) {
  return steps(count)
    .map((i) => {
      const a = (i / count) * 2 * Math.PI;
      return `M${round(cx + inner * Math.cos(a))} ${round(cy + inner * Math.sin(a))}L${round(cx + outer * Math.cos(a))} ${round(cy + outer * Math.sin(a))}`;
    })
    .join("");
}
