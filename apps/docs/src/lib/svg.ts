export function inlineSvg(markup: string, attrs: Record<string, string>, classById: Record<string, string> = {}) {
  const attributes = Object.entries(attrs).map(([k, v]) => `${k}="${v}"`).join(" ");
  return markup
    .replace(/<title>.*?<\/title>/s, "")
    .replace(/\sid="([^"]*)"/g, (_, id: string) => (classById[id] ? ` class="${classById[id]}"` : ""))
    .replace(/\s(role|aria-label)="[^"]*"/g, "")
    .replace("<svg", `<svg ${attributes}`)
    .trim();
}
