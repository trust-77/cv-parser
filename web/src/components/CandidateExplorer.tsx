"use client";
// Candidate filters v2. The form is a REAL GET form (pills = checkboxes/radios): without JavaScript it is
// submitted with its button. With JavaScript, every change updates the URL at once (300 ms after the last
// keystroke for text), the server renders the new list, and the current results stay visible, dimmed,
// until the new ones arrive (no blank flash). The URL remains the only state (ADR-031).
import { useRouter } from "next/navigation";
import { useRef, useState, useTransition } from "react";

import { type CandidateQuery, LEVELS, PAGE_SIZES, type SearchParams, candidatesHref, parseCandidateQuery } from "@/lib/query";

import { type SkillOption, SkillCombobox } from "./SkillCombobox";

export type FilterOptions = {
  profiles: { code: string; label: string; count: number }[];
  languages: { code: string; label: string; count: number }[];
  skills: SkillOption[];
};

const pill = "inline-flex cursor-pointer select-none items-center gap-1.5 rounded-full border border-line bg-white px-3 py-1 text-sm "
  + "text-ink-2 transition hover:border-brand/50 has-[:checked]:border-brand has-[:checked]:bg-brand has-[:checked]:text-white "
  + "has-[:focus-visible]:ring-2 has-[:focus-visible]:ring-brand/40 has-[:disabled]:cursor-not-allowed has-[:disabled]:opacity-40";
const label = "mb-1.5 block text-xs font-semibold uppercase tracking-[0.08em] text-ink-2";
const field = "w-full rounded-lg border border-line bg-white px-3 py-2 text-sm focus:border-brand focus:outline-none focus:ring-2 focus:ring-brand/20";

function readForm(form: HTMLFormElement): CandidateQuery {
  const fd = new FormData(form);
  const sp: SearchParams = {};
  for (const key of new Set(fd.keys())) sp[key] = fd.getAll(key).map(String);
  return parseCandidateQuery(sp);
}

export function CandidateExplorer({ query, options, children }: {
  query: CandidateQuery; options: FilterOptions; children: React.ReactNode;
}) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const formRef = useRef<HTMLFormElement>(null);
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);

  // When the URL changes from OUTSIDE the form (a chip removed, back button), the form is re-created with the
  // new values (key). When the change comes from the form itself, it is kept as is (no lost focus while typing).
  const href = candidatesHref(query);
  const [pushed, setPushed] = useState(href);
  const [seen, setSeen] = useState(href);
  const [version, setVersion] = useState(0);
  if (href !== seen) {           // adjusting state during render: React's recommended alternative to an effect
    setSeen(href);
    if (href !== pushed) setVersion((v) => v + 1);
  }

  const [skills, setSkills] = useState(query.skills);
  const [language, setLanguage] = useState(query.language ?? "");
  const [years, setYears] = useState(query.minYears ?? 0);
  const [formVersion, setFormVersion] = useState(version);
  if (formVersion !== version) {   // re-sync the controlled bits with the URL
    setFormVersion(version);
    setSkills(query.skills);
    setLanguage(query.language ?? "");
    setYears(query.minYears ?? 0);
  }

  const apply = (next: CandidateQuery) => {
    const target = candidatesHref({ ...next, page: 1 });
    if (target === href) return;
    setPushed(target);
    startTransition(() => router.replace(target, { scroll: false }));
  };
  const applyFromForm = (delayMs = 0, patch: Partial<CandidateQuery> = {}) => {
    clearTimeout(timer.current);
    const run = () => formRef.current && apply({ ...readForm(formRef.current), ...patch });
    if (delayMs) timer.current = setTimeout(run, delayMs);
    else run();
  };

  return (
    <div className="grid gap-6 lg:grid-cols-[280px_1fr]">
      <aside className="lg:sticky lg:top-20 lg:self-start">
        <form key={version} ref={formRef} method="get" action="/candidates" role="search" aria-label="Filtres"
              className="space-y-5 rounded-xl border border-line bg-white p-5 shadow-[0_1px_2px_rgba(15,27,45,0.04)]"
              onChange={(e) => {
                // the event bubbles up from the field that changed
                const name = e.target instanceof Element ? e.target.getAttribute("name") : null;
                if (name === "q") applyFromForm(300);            // text: wait for a pause in typing
                else if (name === "min_years") applyFromForm(250);
                else if (name) applyFromForm();                 // pills, selects: immediately
              }}
              onSubmit={(e) => { e.preventDefault(); applyFromForm(); }}>
          <input type="hidden" name="sort" value={query.sort} />
          <input type="hidden" name="skills" value={skills.join(",")} />

          <div>
            <label htmlFor="f-q" className={label}>Recherche</label>
            <div className="relative">
              <svg viewBox="0 0 20 20" className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" aria-hidden="true">
                <circle cx="8.5" cy="8.5" r="5.5" fill="none" stroke="currentColor" strokeWidth="2" /><path d="M13 13l4 4" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
              </svg>
              <input id="f-q" name="q" type="search" defaultValue={query.q} maxLength={100} placeholder="Nom, titre…"
                     className={`${field} pl-9`} />
            </div>
          </div>

          <div>
            <span className={label}>Compétences <span className="font-normal normal-case tracking-normal text-muted">(toutes requises)</span></span>
            <SkillCombobox options={options.skills} selected={skills}
                           onChange={(next) => { setSkills(next); applyFromForm(0, { skills: next }); }} />
          </div>

          <fieldset>
            <legend className={label}>Profil</legend>
            <div className="flex flex-wrap gap-1.5">
              {options.profiles.map((p) => (
                <label key={p.code} className={pill}>
                  <input type="checkbox" name="profile" value={p.code} defaultChecked={query.profiles.includes(p.code)} className="sr-only" />
                  {p.label}<span className="text-xs opacity-70">{p.count}</span>
                </label>
              ))}
            </div>
          </fieldset>

          <div>
            <label htmlFor="f-language" className={label}>Langue</label>
            <select id="f-language" name="language" value={language} onChange={(e) => setLanguage(e.target.value)} className={field}>
              <option value="">Toutes</option>
              {options.languages.map((l) => <option key={l.code} value={l.code}>{l.label} ({l.count})</option>)}
            </select>
            <fieldset className="mt-2" disabled={!language}>
              <legend className="mb-1 text-xs text-muted">{language ? "Niveau minimal" : "Niveau minimal (choisissez une langue)"}</legend>
              <div className="flex flex-wrap gap-1">
                {["", ...LEVELS].map((l) => (
                  <label key={l || "any"} className={`${pill} px-2.5 py-0.5 text-xs`}>
                    <input type="radio" name="min_level" value={l} defaultChecked={(query.minLevel ?? "") === l} className="sr-only" />
                    {l === "" ? "Tous" : l === "native" ? "Natif" : l}
                  </label>
                ))}
              </div>
            </fieldset>
          </div>

          <div>
            <label htmlFor="f-years" className={label}>
              Expérience minimale <span className="font-normal normal-case tracking-normal text-ink">· {years > 0 ? `${years} an${years > 1 ? "s" : ""}` : "indifférente"}</span>
            </label>
            <input id="f-years" name="min_years" type="range" min={0} max={20} step={1} value={years}
                   onChange={(e) => setYears(Number(e.target.value))} className="w-full accent-brand" />
            <div className="flex justify-between text-xs text-muted" aria-hidden="true"><span>0</span><span>10</span><span>20 ans</span></div>
          </div>

          <fieldset>
            <legend className={label}>Statut</legend>
            <div className="flex flex-wrap gap-1.5">
              {[["", "Tous"], ["done", "Traité"], ["needs_review", "À vérifier"]].map(([v, l]) => (
                <label key={v} className={pill}>
                  <input type="radio" name="status" value={v} defaultChecked={(query.status ?? "") === v} className="sr-only" />{l}
                </label>
              ))}
            </div>
          </fieldset>

          <div>
            <label htmlFor="f-size" className={label}>Résultats par page</label>
            <select id="f-size" name="page_size" defaultValue={query.pageSize} className={field}>
              {PAGE_SIZES.map((s) => <option key={s} value={s}>{s}</option>)}
            </select>
          </div>

          {/* without JavaScript the form needs a button; with it, changes apply instantly and this one is just a fallback */}
          <button type="submit" className="w-full rounded-lg bg-brand-dark px-4 py-2 text-sm font-semibold text-white hover:bg-ink">
            Appliquer les filtres
          </button>
        </form>
      </aside>

      <div aria-busy={pending} className={`min-w-0 transition-opacity duration-200 ${pending ? "opacity-50" : ""}`}>
        {children}
      </div>
    </div>
  );
}
