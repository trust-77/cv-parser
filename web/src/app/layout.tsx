import type { Metadata } from "next";
import Link from "next/link";

import "./globals.css";

export const metadata: Metadata = {
  title: { default: "CV Parser", template: "%s · CV Parser" },
  description: "Tableau de bord des CV structurés par IA",
  robots: { index: false, follow: false }, // personal data: never indexed
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="fr">
      <body>
        <header className="border-b border-slate-200 bg-white">
          <nav className="mx-auto flex max-w-6xl items-center gap-6 px-4 py-3" aria-label="Navigation principale">
            <Link href="/" className="font-semibold text-indigo-700">CV Parser</Link>
            <Link href="/" className="text-sm text-slate-600 hover:text-slate-900">Vue d&apos;ensemble</Link>
            <Link href="/candidates" className="text-sm text-slate-600 hover:text-slate-900">Candidats</Link>
          </nav>
        </header>
        <main className="mx-auto max-w-6xl px-4 py-6">{children}</main>
      </body>
    </html>
  );
}
