export function inlineSvg(markup: string, attrs: Record<string, string>, pathClasses: string[] = []) {
  let i = 0;
  const attributes = Object.entries(attrs).map(([k, v]) => `${k}="${v}"`).join(" ");
  return markup
    .replace(/<title>.*?<\/title>/s, "")
    .replace(/\s(id|role|aria-label)="[^"]*"/g, "")
    .replace(/<path/g, (tag) => (pathClasses[i] ? `<path class="${pathClasses[i++]}"` : tag))
    .replace("<svg", `<svg ${attributes}`)
    .trim();
}
