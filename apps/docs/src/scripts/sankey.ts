import { money, percent } from "../lib/format.ts";

export type SankeyData = {
  sources: Record<string, number>;
  groups: Record<string, Record<string, number>>;
  ends: Record<string, number>;
  unallocated: number;
  tones: Record<string, string>;
};

type Item = { node: Element; keys: string[] };

const NS = "http://www.w3.org/2000/svg";
const sum = (o: Record<string, number>) => Object.values(o).reduce((a, b) => a + b, 0);

function el<K extends keyof SVGElementTagNameMap>(name: K, attrs: Record<string, string | number>, parent: Element) {
  const node = document.createElementNS(NS, name);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, String(v));
  parent.append(node);
  return node;
}

function band(x0: number, a0: number, b0: number, x1: number, a1: number, b1: number) {
  const m = (x0 + x1) / 2;
  return `M${x0},${a0} C${m},${a0} ${m},${a1} ${x1},${a1} L${x1},${b1} C${m},${b1} ${m},${b0} ${x0},${b0} Z`;
}

export function drawSankey(svg: SVGSVGElement, readout: HTMLElement, data: SankeyData, narrow: boolean) {
  const L = narrow
    ? { w: 640, h: 820, top: 70, gap: 18, node: 14, cols: [150, 285, 420], font: 22, small: 19, leaves: false }
    : { w: 1440, h: 720, top: 48, gap: 16, node: 14, cols: [190, 470, 880, 1150], font: 17, small: 15, leaves: true };

  const income = sum(data.sources);
  const outs: Record<string, number> = {};
  for (const [name, leaves] of Object.entries(data.groups)) outs[name] = sum(leaves);
  Object.assign(outs, data.ends, { Unallocated: data.unallocated });

  const values: Record<string, number> = { Income: income, ...data.sources, ...outs };
  for (const leaves of Object.values(data.groups)) Object.assign(values, leaves);

  const pathOf = (name: string) => {
    if (name === "Income") return ["Income"];
    if (name in data.sources) return [name];
    for (const [g, leaves] of Object.entries(data.groups)) if (name in leaves) return ["Income", g, name];
    return ["Income", name];
  };

  svg.setAttribute("viewBox", `0 0 ${L.w} ${L.h}`);
  for (const child of [...svg.children]) if (child.tagName !== "desc") child.remove();

  const items: Item[] = [];
  const linkLayer = el("g", {}, svg);
  const nodeLayer = el("g", {}, svg);
  const labelLayer = el("g", {}, svg);
  const outKeys = Object.keys(outs);
  const k = (L.h - L.top - 12 - L.gap * (outKeys.length - 1)) / income;
  const [cSrc, cInc, cOut, cLeaf] = L.cols;
  const half = L.node / 2;

  const tone = (key: string) => `var(--flow-${data.tones[key] ?? "unallocated"})`;
  const nodes: SVGRectElement[] = [];

  function say(name: string, detail: string) {
    const strong = document.createElement("strong");
    strong.textContent = name;
    readout.replaceChildren(strong, detail);
  }

  function trace(name: string | null) {
    svg.classList.toggle("tracing", Boolean(name));
    const lineage = name ? pathOf(name) : [];
    const fromSource = name !== null && name in data.sources;
    for (const item of items) {
      const last = item.keys.at(-1)!;
      const on = name !== null && (item.keys.includes(name) || lineage.includes(last) || (!fromSource && item.keys.length === 1 && last in data.sources));
      item.node.classList.toggle("on", on);
    }
    if (!name) readout.textContent = "Point at any flow to follow it.";
    else if (name === "Unallocated") say(name, `: ${money(values[name])} of income not yet spent, saved or paid toward debt`);
    else if (name === "Income") say(name, `: ${money(income)}`);
    else say(name, `: ${money(values[name])}, ${percent(values[name], income)} of income`);
  }

  function describe(name: string) {
    if (name === "Income") return `Income, ${money(income)}`;
    return `${name}, ${money(values[name])}, ${percent(values[name], income)} of income`;
  }

  function label(name: string, x: number, y: number, h: number, side: "left" | "right" | "top") {
    const g = el("g", { class: "label" }, labelLayer);
    items.push({ node: g, keys: pathOf(name) });
    const anchor = side === "left" ? "end" : side === "top" ? "middle" : "start";
    const tx = side === "left" ? x - L.node : side === "top" ? x : x + L.node;
    const inline = side === "right" && h < L.font * 2.2;
    const ty = side === "top" ? y - L.font * 1.45 : y + h / 2 + (inline ? L.font * 0.35 : -L.font * 0.15);
    const text = el("text", { x: tx, y: ty, "text-anchor": anchor, "font-size": L.font }, g);
    text.textContent = name;
    if (inline) {
      el("tspan", { class: "value", dx: 8, "font-size": L.small }, text).textContent = money(values[name]);
    } else {
      el("text", { class: "value", x: tx, y: ty + L.font * 1.15, "text-anchor": anchor, "font-size": L.small }, g).textContent = money(values[name]);
    }
  }

  function node(name: string, x: number, y: number, h: number, colorKey: string, side: "left" | "right" | "top") {
    const rect = el("rect", { class: "node", x: x - half, y, width: L.node, height: Math.max(h, 2), rx: 3, tabindex: nodes.length ? -1 : 0, role: "img", "aria-label": describe(name) }, nodeLayer);
    rect.style.color = tone(colorKey);
    nodes.push(rect);
    items.push({ node: rect, keys: pathOf(name) });
    rect.addEventListener("pointerenter", () => trace(name));
    rect.addEventListener("focus", () => trace(name));
    rect.addEventListener("pointerleave", () => trace(null));
    rect.addEventListener("blur", () => trace(null));
    label(name, x, y, h, side);
  }

  function link(d: string, colorKey: string, keys: string[]) {
    const path = el("path", { class: "link", d }, linkLayer);
    path.style.color = tone(colorKey);
    items.push({ node: path, keys });
    const target = keys.at(-1)!;
    path.addEventListener("pointerenter", () => trace(target));
    path.addEventListener("pointerleave", () => trace(null));
  }

  const incomeH = income * k;
  const sourceGap = L.gap * 3;
  let sy = L.top + sourceGap / 2;
  let iy = L.top;
  for (const [name, v] of Object.entries(data.sources)) {
    const h = v * k;
    node(name, cSrc, sy, h, name, "left");
    link(band(cSrc + half, sy, sy + h, cInc - half, iy, iy + h), name, [name, "Income"]);
    sy += h + sourceGap;
    iy += h;
  }
  node("Income", cInc, L.top, incomeH, "Income", "top");

  const leafY: Record<string, number> = {};
  if (L.leaves) {
    let ly = L.top;
    for (const leaves of Object.values(data.groups)) {
      for (const [name, v] of Object.entries(leaves)) {
        leafY[name] = ly;
        ly += Math.max(v * k, L.font * 1.25) + 9;
      }
      ly += 13;
    }
  }

  let oy = L.top;
  iy = L.top;
  for (const name of outKeys) {
    const h = outs[name] * k;
    const hasLeaves = L.leaves && name in data.groups;
    link(band(cInc + half, iy, iy + h, cOut - half, oy, oy + h), name, ["Income", name]);
    node(name, cOut, oy, h, name, hasLeaves ? "left" : "right");
    if (hasLeaves) {
      let gy = oy;
      for (const [leaf, v] of Object.entries(data.groups[name])) {
        const lh = v * k;
        link(band(cOut + half, gy, gy + lh, cLeaf - half, leafY[leaf], leafY[leaf] + lh), name, ["Income", name, leaf]);
        node(leaf, cLeaf, leafY[leaf], lh, name, "right");
        gy += lh;
      }
    }
    iy += h;
    oy += h + L.gap;
  }

  svg.onkeydown = (event) => {
    const keys: Record<string, number> = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 };
    const index = nodes.indexOf(event.target as SVGRectElement);
    if (index < 0) return;
    let next = index;
    if (event.key in keys) next = (index + keys[event.key] + nodes.length) % nodes.length;
    else if (event.key === "Home") next = 0;
    else if (event.key === "End") next = nodes.length - 1;
    else return;
    event.preventDefault();
    nodes[index].setAttribute("tabindex", "-1");
    nodes[next].setAttribute("tabindex", "0");
    nodes[next].focus();
  };
}
