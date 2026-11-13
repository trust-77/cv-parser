import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // self-contained server (server.js + only the needed node_modules) for a small Docker image
  output: "standalone",
  poweredByHeader: false,
  reactStrictMode: true,
  async headers() {
    // the dashboard shows personal data: no framing, no referrer leak, no MIME sniffing
    return [{
      source: "/:path*",
      headers: [
        { key: "X-Frame-Options", value: "DENY" },
        { key: "Referrer-Policy", value: "no-referrer" },
        { key: "X-Content-Type-Options", value: "nosniff" },
      ],
    }];
  },
};

export default nextConfig;
