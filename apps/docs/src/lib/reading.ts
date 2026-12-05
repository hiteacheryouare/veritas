const WORDS_PER_MINUTE = 230;

export function readingMinutes(body: string) {
  const prose = body
    .replace(/^---[\s\S]*?---/, "")
    .replace(/^(import|export)\s.*$/gm, "")
    .replace(/<[^>]+>/g, " ")
    .replace(/[#*_`>[\]()]/g, " ");
  const words = prose.split(/\s+/).filter(Boolean).length;
  return Math.max(1, Math.round(words / WORDS_PER_MINUTE));
}
