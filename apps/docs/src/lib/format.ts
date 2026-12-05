const formatters = new Map<number, Intl.NumberFormat>();

function formatter(digits: number) {
  let f = formatters.get(digits);
  if (!f) {
    f = new Intl.NumberFormat("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits });
    formatters.set(digits, f);
  }
  return f;
}

export const MINUS = "−";

export function money(n: number, digits = 2) {
  const text = formatter(digits).format(Math.abs(n));
  return n < 0 ? MINUS + text : text;
}

export function dollars(n: number, digits = 2) {
  return (n < 0 ? MINUS : "") + "$" + formatter(digits).format(Math.abs(n));
}

export function percent(part: number, whole: number, digits = 1) {
  return `${((part / whole) * 100).toFixed(digits)}%`;
}
