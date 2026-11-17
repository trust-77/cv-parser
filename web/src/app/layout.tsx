import type { Metadata } from "next";

// self-hosted fonts (bundled into /_next/static/media): no request to any font service
import "@fontsource/league-gothic/400.css";
import "@fontsource-variable/libre-franklin/wght.css";
import "./globals.css";

export const metadata: Metadata = {
  title: { default: "CV Parser", template: "%s · CV Parser" },
  description: "Tableau de bord des CV structurés par IA",
  robots: { index: false, follow: false }, // personal data: never indexed
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="fr">
      <body>{children}</body>
    </html>
  );
}
