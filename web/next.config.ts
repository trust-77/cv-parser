import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // self-contained server (server.js + only the needed node_modules) for a small Docker image
  output: "standalone",
  poweredByHeader: false,
  reactStrictMode: true,
  async headers() {
    // the dashboard shows personal data: no framing, no referrer leak to other sites, no MIME sniffing.
    // "same-origin", not "no-referrer": under no-referrer, browsers send "Origin: null" on a form POST
    // (Fetch spec), which made the login's CSRF check refuse every real login (403).
    return [{
      source: "/:path*",
      headers: [
        { key: "X-Frame-Options", value: "DENY" },
        { key: "Referrer-Policy", value: "same-origin" },
        { key: "X-Content-Type-Options", value: "nosniff" },
      ],
    }];
  },
};

export default nextConfig;
