type Frame = () => void;

const frames: Frame[] = [];
let queued = false;

function run() {
  queued = false;
  for (const frame of frames) frame();
}

function schedule() {
  if (queued) return;
  queued = true;
  requestAnimationFrame(run);
}

addEventListener("scroll", schedule, { passive: true });
addEventListener("resize", schedule);
document.fonts?.ready.then(schedule);

export const motion = document.documentElement.classList.contains("motion");

export function onFrame(frame: Frame) {
  frames.push(frame);
  frame();
}

export const clamp = (v: number, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v));
export const ease = (t: number) => 1 - (1 - t) ** 3;
export const easeInOut = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - (-2 * t + 2) ** 3 / 2);

export function trackProgress(track: Element) {
  const rect = track.getBoundingClientRect();
  const span = rect.height - innerHeight;
  return span > 0 ? clamp(-rect.top / span) : 1;
}
