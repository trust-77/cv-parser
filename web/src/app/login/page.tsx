// Login page (ADR-033): a real form instead of the browser's Basic-auth box.
import type { Metadata } from "next";

import { EnvBadge } from "@/components/EnvBadge";
import { Logo } from "@/components/Logo";
import { PasswordInput } from "@/components/PasswordInput";
import { safeNext } from "@/lib/credentials";

export const metadata: Metadata = { title: "Connexion" };

type Props = { searchParams: Promise<Record<string, string | string[] | undefined>> };

const MESSAGES: Record<string, { tone: "error" | "info"; text: string }> = {
  invalid: { tone: "error", text: "Identifiant ou mot de passe incorrect." },
  locked: { tone: "error", text: "Trop de tentatives. Patientez quelques minutes avant de réessayer." },
  logged_out: { tone: "info", text: "Vous êtes déconnecté." },
};

const input = "mt-1.5 block w-full rounded-lg border border-line bg-white px-3 py-2.5 text-base text-ink "
  + "placeholder:text-muted focus:border-brand focus:outline-none focus:ring-2 focus:ring-brand/25";

/** Decorative: the logo's bars, grown into a skyline of data (hidden from screen readers). */
function Skyline() {
  const bars = [18, 30, 24, 42, 36, 58, 48, 72, 64, 88];
  const ramp = ["#86b6ef", "#3987e5", "#2a78d6", "#1c5cab"];
  return (
    <svg viewBox="0 0 320 100" className="w-full max-w-md" aria-hidden="true">
      {bars.map((h, i) => (
        <rect key={i} x={i * 32 + 4} y={100 - h} width="24" height={h} rx="4"
              fill={ramp[Math.min(3, Math.floor(i / 2.5))]} opacity={0.35 + i * 0.065} />
      ))}
    </svg>
  );
}

export default async function LoginPage({ searchParams }: Props) {
  const sp = await searchParams;
  const one = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v);
  const next = safeNext(one(sp.next));
  const message = MESSAGES[one(sp.error) ?? (one(sp.logged_out) ? "logged_out" : "")];

  return (
    <div className="grid min-h-screen lg:grid-cols-[1.1fr_1fr]">
      <aside className="relative hidden flex-col justify-between overflow-hidden bg-ink p-12 text-white lg:flex">
        <Logo size={40} tone="light" />
        <div>
          <p className="font-display text-6xl leading-[0.95] tracking-wide">
            Des CV en PDF<br />aux données,<br /><span className="text-amber">sans les retaper.</span>
          </p>
          <p className="mt-6 max-w-md text-white/70">
            Déposez un CV : l&apos;IA le structure, la base le normalise, le tableau de bord vous le montre.
          </p>
        </div>
        <Skyline />
      </aside>

      <main className="flex items-center justify-center px-6 py-12">
        <div className="w-full max-w-sm">
          <div className="mb-8 lg:hidden"><Logo size={36} /></div>
          <h1 className="flex items-center gap-3 font-display text-5xl tracking-wide">
            Connexion {process.env.CV_ENV === "test" && <EnvBadge />}
          </h1>
          <p className="mt-2 text-ink-2">Accès réservé : ce tableau de bord contient des données personnelles.</p>

          {message && (
            <p role={message.tone === "error" ? "alert" : "status"}
               className={`mt-6 rounded-lg border px-4 py-3 text-sm ${message.tone === "error"
                 ? "border-red-200 bg-red-50 text-red-800" : "border-sky-200 bg-sky-50 text-sky-900"}`}>
              {message.text}
            </p>
          )}

          <form method="post" action="/auth/login" className="mt-6 space-y-5">
            <input type="hidden" name="next" value={next} />
            <label className="block text-sm font-medium" htmlFor="username">Identifiant
              <input id="username" name="username" type="text" required autoComplete="username" autoFocus
                     autoCapitalize="none" spellCheck={false} className={input} />
            </label>
            <div>
              <label className="block text-sm font-medium" htmlFor="password">Mot de passe</label>
              <PasswordInput id="password" className={input} />
            </div>
            <button type="submit"
                    className="w-full rounded-lg bg-brand-dark px-4 py-2.5 font-semibold text-white shadow-sm transition hover:bg-ink">
              Se connecter
            </button>
          </form>
          <p className="mt-8 text-xs text-muted">Session de 8 heures · cookie sécurisé · déconnexion depuis la barre de navigation.</p>
        </div>
      </main>
    </div>
  );
}
