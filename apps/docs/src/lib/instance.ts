const counts = new WeakMap<object, Map<string, number>>();

export function instanceId(page: object, prefix: string): string {
  const perPage = counts.get(page) ?? new Map<string, number>();
  counts.set(page, perPage);
  const n = (perPage.get(prefix) ?? 0) + 1;
  perPage.set(prefix, n);
  return n === 1 ? prefix : `${prefix}-${n}`;
}
