import { fileURLToPath } from "node:url";
import mdx from "@astrojs/mdx";
import { defineConfig, fontProviders } from "astro/config";

const projectRoot = fileURLToPath(new URL(".", import.meta.url));
const brandSvg = fileURLToPath(new URL("../../design/brand/svg", import.meta.url));

export default defineConfig({
  site: "https://hiteacheryouare.github.io",
  base: "/veritas",
  integrations: [mdx()],
  trailingSlash: "always",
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
    server: { fs: { allow: [projectRoot, brandSvg] } },
  },
});
