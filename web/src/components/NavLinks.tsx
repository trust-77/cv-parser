"use client"; // needs the current URL (usePathname) to highlight the active page

import Link from "next/link";
import { usePathname } from "next/navigation";

const LINKS = [
  { href: "/", label: "Vue d'ensemble", active: (p: string) => p === "/" },
  { href: "/candidates", label: "Candidats", active: (p: string) => p.startsWith("/candidates") },
];

export function NavLinks() {
  const pathname = usePathname();
  return (
    <ul className="flex items-center gap-1">
      {LINKS.map((l) => {
        const active = l.active(pathname);
        return (
          <li key={l.href}>
            <Link href={l.href} aria-current={active ? "page" : undefined}
                  className={`relative rounded-md px-3 py-2 text-sm font-medium transition-colors ${
                    active ? "text-ink" : "text-ink-2 hover:bg-black/5 hover:text-ink"}`}>
              {l.label}
              {active && <span className="absolute inset-x-3 -bottom-[13px] h-0.5 rounded-full bg-brand" aria-hidden="true" />}
            </Link>
          </li>
        );
      })}
    </ul>
  );
}
