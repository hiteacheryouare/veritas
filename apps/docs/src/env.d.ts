declare namespace App {
  interface Locals {
    citations?: { sources: import("./content.config.ts").Source[]; seen: Map<string, number> };
  }
}
