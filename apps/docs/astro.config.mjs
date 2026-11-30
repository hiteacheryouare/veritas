import { fileURLToPath } from "node:url";
import { defineConfig, fontProviders } from "astro/config";

const repoRoot = fileURLToPath(new URL("../..", import.meta.url));

export default defineConfig({
  fonts: [
    {
      provider: fontProviders.local(),
      name: "Hanken Grotesk",
      cssVariable: "--font-hanken",
      fallbacks: ["system-ui", "sans-serif"],
      options: {
        variants: [
          { src: ["./src/assets/fonts/hanken-grotesk-latin-variable.woff2"], weight: "400 800", style: "normal" },
        ],
      },
    },
  ],
  vite: {
    server: { fs: { allow: [repoRoot] } },
  },
});
