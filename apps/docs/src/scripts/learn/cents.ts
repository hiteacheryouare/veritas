import { dollars } from "../../lib/format.ts";

export function parseCents(text: string): number | null {
  const cleaned = text.replace(/[$,\s−-]/g, "");
  if (cleaned === "") return 0;
  const match = /^(\d*)(?:\.(\d*))?$/.exec(cleaned);
  if (!match || cleaned === ".") return null;
  const digits = (match[2] ?? "").padEnd(3, "0");
  const roundUp = Number(digits[2]) >= 5 ? 1 : 0;
  return Number(match[1] || "0") * 100 + Number(digits.slice(0, 2)) + roundUp;
}

export const clamp = (n: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, n));

export const percentTenths = (cents: number, whole: number) =>
  whole === 0 ? 0 : Math.floor((cents * 2000 + whole) / (2 * whole));

export const showPercent = (tenths: number) => `${(tenths / 10).toFixed(1)}%`;

export const showCents = (cents: number, digits = 2) => dollars(cents / 100, digits);
export const plainCents = (cents: number) => (cents / 100).toFixed(2);

export function readConfig<T>(widget: HTMLElement): T {
  return JSON.parse(widget.dataset.config ?? "{}") as T;
}

export function enhance(widget: HTMLElement) {
  widget.querySelector<HTMLElement>(":scope > .live")?.removeAttribute("hidden");
  widget.querySelector<HTMLElement>(":scope > .fallback")?.setAttribute("hidden", "");
  widget.dataset.enhanced = "";
}
