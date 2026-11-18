// Sticky navigation bar: stays at the top while scrolling, translucent with a blur of the content below.
import Link from "next/link";

import { EnvBadge } from "./EnvBadge";
import { Logo } from "./Logo";
import { NavLinks } from "./NavLinks";

export function Navbar({ user }: { user: string }) {
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-white/80 backdrop-blur-md supports-[backdrop-filter]:bg-white/70">
      <nav className="mx-auto flex h-14 max-w-6xl items-center gap-6 px-4" aria-label="Navigation principale">
        <Link href="/" className="shrink-0 rounded" aria-label="CV Parser, vue d'ensemble">
          <Logo size={30} />
        </Link>
        {process.env.CV_ENV === "test" && <EnvBadge />}
        <NavLinks />
        <div className="ml-auto flex items-center gap-3 text-sm">
          <span className="hidden text-ink-2 sm:inline" title="Utilisateur connecté">{user}</span>
          {/* a plain form POST: logout works without JavaScript, and is protected like the login (Origin check) */}
          <form method="post" action="/auth/logout">
            <button type="submit" className="rounded-md border border-line px-3 py-1.5 font-medium text-ink-2 hover:bg-black/5 hover:text-ink">
              Déconnexion
            </button>
          </form>
        </div>
      </nav>
    </header>
  );
}
