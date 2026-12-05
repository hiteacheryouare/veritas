export type RolloverConfig = {
  paycheckCents: number;
  envelopes: { id: string; label: string; budget: number }[];
  months: string[];
  spending: Record<string, number | null>[];
};

export type Row = { id: string; label: string; budgeted: number; carriedIn: number; spent: number; available: number };

export type Month = {
  name: string;
  before: Row[];
  after: Row[];
  moved: number;
  from: string | null;
  shortfall: number;
  nextPaycheck: number;
};

export function simulate(config: RolloverConfig, diningCents: number, coverFrom: string) {
  const carry: Record<string, number> = Object.fromEntries(config.envelopes.map((e) => [e.id, 0]));
  const months: Month[] = [];
  let assigned = 0;
  let spent = 0;
  let taken = 0;

  config.months.forEach((name, m) => {
    const before: Row[] = config.envelopes.map((e) => {
      const s = config.spending[m][e.id] ?? diningCents;
      assigned += e.budget;
      spent += s;
      return { id: e.id, label: e.label, budgeted: e.budget, carriedIn: carry[e.id], spent: s, available: carry[e.id] + e.budget - s };
    });
    const after = before.map((r) => ({ ...r }));

    let moved = 0;
    let from: string | null = null;
    const short = after.find((r) => r.available < 0);
    const source = after.find((r) => r.id === coverFrom && r !== short);
    if (short && source) {
      moved = Math.min(-short.available, Math.max(0, source.available));
      if (moved > 0) {
        from = source.id;
        source.budgeted -= moved;
        source.available -= moved;
        short.budgeted += moved;
        short.available += moved;
      }
    }

    const shortfall = after.reduce((a, r) => a + Math.max(0, -r.available), 0);
    taken += shortfall;
    for (const r of after) carry[r.id] = Math.max(0, r.available);
    months.push({ name, before, after, moved, from, shortfall, nextPaycheck: config.paycheckCents - shortfall });
  });

  const left = Object.values(carry).reduce((a, b) => a + b, 0);
  return { months, assigned, spent, taken, left };
}

export const sumRows = (rows: Row[], key: "budgeted" | "spent" | "available") => rows.reduce((a, r) => a + r[key], 0);

export function ledgerThrough(run: { months: Month[] }, monthIndex: number) {
  const upto = run.months.slice(0, monthIndex + 1);
  const assigned = upto.reduce((a, m) => a + sumRows(m.before, "budgeted"), 0);
  const spent = upto.reduce((a, m) => a + sumRows(m.before, "spent"), 0);
  const taken = upto.slice(0, -1).reduce((a, m) => a + m.shortfall, 0);
  return { assigned, spent, taken, left: assigned - spent + taken };
}
