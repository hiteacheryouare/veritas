export type CompareConfig = {
  paycheckCents: number;
  fixedNeeds: number;
  irregular: number;
  fun: number;
  plannedDining: number;
  plannedSavings: number;
  trip: number;
  targets: { needs: number; wants: number; savings: number };
};

import { percentTenths as tenths } from "./cents.ts";

export function compareMethods(c: CompareConfig, dining: number) {
  const over = Math.max(0, dining - c.plannedDining);
  const needs = c.fixedNeeds + c.irregular;
  const wants = c.fun + dining;
  const savings = c.paycheckCents - needs - wants;
  const target = (pct: number) => (c.paycheckCents * pct) / 100;
  return {
    zeroSum: { over, trip: Math.max(0, c.trip - over), saved: c.plannedSavings - over, needs, wants },
    rule: {
      needs,
      wants,
      savings,
      needsTenths: tenths(needs, c.paycheckCents),
      wantsTenths: tenths(wants, c.paycheckCents),
      savingsTenths: tenths(savings, c.paycheckCents),
      needsGap: needs - target(c.targets.needs),
      wantsGap: wants - target(c.targets.wants),
      savingsGap: savings - target(c.targets.savings),
      targets: { needs: target(c.targets.needs), wants: target(c.targets.wants), savings: target(c.targets.savings) },
    },
    leftover: { paid: c.fixedNeeds, spent: c.fun + dining, left: c.paycheckCents - c.fixedNeeds - c.fun - dining, owed: c.irregular },
  };
}
