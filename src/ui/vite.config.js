import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Dev: /api/* is proxied to the FastAPI server, so the UI works with no CORS
// setup. The UI's OIDC/API config comes from /config.json at runtime
// (public/config.json in dev — edit it with your tenant values);
// nothing is baked in at build time.
export default defineConfig({
  plugins: [react()],
  server: {
    port: 5173,
    proxy: {
      "/api": "http://localhost:8000",
    },
  },
  test: {
    environment: "jsdom",
  },
});
