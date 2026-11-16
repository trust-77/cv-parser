import { fileURLToPath } from "node:url";
import { defineConfig } from "vitest/config";

// unit tests of the pure functions of src/lib (no browser, no API)
export default defineConfig({
  resolve: { alias: { "@": fileURLToPath(new URL("./src", import.meta.url)) } },
  test: { include: ["src/**/*.test.ts"], environment: "node" },
});
