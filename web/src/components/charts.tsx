"use client";
// Charts v2 (Recharts, ADR-034). Client components: hover and click need the browser. The data is fetched on
// the server and passed as props; the browser never calls the API.
// Rules applied (data-viz method): thin bars with rounded data ends, hairline/no gridlines, one color per
// nominal series, single-hue ramp for ordered categories, grey = unknown, a tooltip that leads with the value,
// click to filter the candidate list, and a table twin (whose labels are links: the keyboard path to filters).
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Bar, BarChart, Cell, LabelList, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";

import { GRID, INK, MUTED, SERIES, SERIES_ACTIVE } from "@/lib/palette";

export type BarDatum = {
  key: string;
  label: string;
  value: number;
  href?: string;          // click → filtered candidate list
  color?: string;         // ordinal ramp step; default: the series color
  hint?: string;          // extra line in the tooltip
};

const pct = (v: number, total: number) => (total > 0 ? `${Math.round((100 * v) / total)} %` : "");
const plural = (n: number) => `${n} candidat${n > 1 ? "s" : ""}`;

// ------------------------------------------------------------------------------------------------
// Tooltip: the value is the strong element, the category is secondary (the reader knows what they hover)
// ------------------------------------------------------------------------------------------------
function TooltipCard({ children }: { children: React.ReactNode }) {
  return <div className="rounded-lg border border-line bg-white px-3 py-2 text-sm shadow-lg">{children}</div>;
}

type TipProps = { active?: boolean; payload?: readonly { payload: BarDatum }[] };

function SingleTip({ active, payload, total }: TipProps & { total: number }) {
  const d = payload?.[0]?.payload;
  if (!active || !d) return null;
  return (
    <TooltipCard>
      <p className="font-semibold text-ink">{plural(d.value)} <span className="font-normal text-ink-2">· {pct(d.value, total)}</span></p>
      <p className="text-ink-2">{d.label}</p>
      {d.hint && <p className="text-xs text-muted">{d.hint}</p>}
      {d.href && <p className="mt-1 text-xs text-brand-dark">Cliquer pour voir ces candidats →</p>}
    </TooltipCard>
  );
}

// ------------------------------------------------------------------------------------------------
// Table twin: every value reachable without hovering, every filter reachable with the keyboard
// ------------------------------------------------------------------------------------------------
function DataTable({ caption, rows }: { caption: string; rows: { label: string; value: string | number; href?: string }[] }) {
  return (
    <details className="mt-3 text-sm text-ink-2">
      <summary className="cursor-pointer select-none text-xs font-medium uppercase tracking-wide text-muted hover:text-ink">
        Tableau des valeurs
      </summary>
      <table className="mt-2 w-full">
        <caption className="sr-only">{caption}</caption>
        <tbody>
          {rows.map((r) => (
            <tr key={r.label} className="border-t border-line">
              <th scope="row" className="py-1 text-left font-normal">
                {r.href ? <Link href={r.href} className="text-brand-dark underline-offset-2 hover:underline">{r.label}</Link> : r.label}
              </th>
              <td className="py-1 text-right tabular-nums">{r.value}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </details>
  );
}

function useNavigate() {
  const router = useRouter();
  return (d?: BarDatum) => { if (d?.href) router.push(d.href); };
}

// ------------------------------------------------------------------------------------------------
// Horizontal bars, sorted by the caller: long labels (skill names, profiles) stay readable
// ------------------------------------------------------------------------------------------------
export function HBarChart({ data, caption, total }: { data: BarDatum[]; caption: string; total: number }) {
  const go = useNavigate();
  const height = data.length * 34 + 8;
  return (
    <figure>
      <div style={{ height }} aria-label={caption} role="img">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={data} layout="vertical" margin={{ top: 0, right: 40, bottom: 0, left: 0 }} barCategoryGap={8}>
            <XAxis type="number" hide domain={[0, "dataMax"]} />
            <YAxis type="category" dataKey="label" width={128} axisLine={false} tickLine={false}
                   tick={{ fontSize: 13, fill: INK }} />
            <Tooltip content={<SingleTip total={total} />} cursor={{ fill: "rgba(15,27,45,0.04)" }} isAnimationActive={false} />
            <Bar dataKey="value" radius={[0, 4, 4, 0]} maxBarSize={20} animationDuration={500}
                 onClick={(item) => go(item.payload as BarDatum)} activeBar={{ fill: SERIES_ACTIVE }}>
              {data.map((d) => (
                <Cell key={d.key} fill={d.color ?? SERIES} style={{ cursor: d.href ? "pointer" : "default" }} />
              ))}
              <LabelList dataKey="value" position="right" offset={8} style={{ fill: MUTED, fontSize: 12, fontWeight: 600 }} />
            </Bar>
          </BarChart>
        </ResponsiveContainer>
      </div>
      <DataTable caption={caption} rows={data.map((d) => ({ label: d.label, value: d.value, href: d.href }))} />
    </figure>
  );
}

// ------------------------------------------------------------------------------------------------
// Columns for ORDERED categories (age, experience): ordinal ramp, "unknown" last in grey
// ------------------------------------------------------------------------------------------------
export function ColumnChart({ data, caption, total, height = 230 }: {
  data: BarDatum[]; caption: string; total: number; height?: number;
}) {
  const go = useNavigate();
  return (
    <figure>
      <div style={{ height }} aria-label={caption} role="img">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={data} margin={{ top: 22, right: 4, bottom: 0, left: 4 }} barCategoryGap="22%">
            <XAxis dataKey="label" axisLine={{ stroke: GRID }} tickLine={false} interval={0}
                   tick={{ fontSize: 12, fill: INK }} />
            <YAxis hide domain={[0, "dataMax"]} />
            <Tooltip content={<SingleTip total={total} />} cursor={{ fill: "rgba(15,27,45,0.04)" }} isAnimationActive={false} />
            <Bar dataKey="value" radius={[4, 4, 0, 0]} maxBarSize={56} animationDuration={500}
                 onClick={(item) => go(item.payload as BarDatum)} activeBar={{ opacity: 0.85 }}>
              {data.map((d) => (
                <Cell key={d.key} fill={d.color ?? SERIES} style={{ cursor: d.href ? "pointer" : "default" }} />
              ))}
              <LabelList dataKey="value" position="top" offset={6} style={{ fill: MUTED, fontSize: 12, fontWeight: 600 }} />
            </Bar>
          </BarChart>
        </ResponsiveContainer>
      </div>
      <DataTable caption={caption} rows={data.map((d) => ({ label: d.label, value: d.value, href: d.href }))} />
    </figure>
  );
}

// ------------------------------------------------------------------------------------------------
// Stacked rows (languages × CEFR group). The legend is made of toggle buttons: hide a group to compare the rest.
// ------------------------------------------------------------------------------------------------
export type StackGroup = { key: string; label: string; color: string };
export type StackRow = { key: string; label: string; href?: string; detail: string } & Record<string, number | string | undefined>;

function StackTip({ active, payload, groups }: { active?: boolean; groups: StackGroup[];
  payload?: readonly { dataKey?: unknown; value?: unknown; payload: StackRow }[] }) {
  const row = payload?.[0]?.payload;
  if (!active || !row) return null;
  return (
    <TooltipCard>
      <p className="font-semibold text-ink">{row.label}</p>
      <ul className="mt-1 space-y-0.5">
        {groups.map((g) => {
          const v = Number(row[g.key] ?? 0);
          return v > 0 ? (
            <li key={g.key} className="flex items-center gap-2">
              <span className="h-0.5 w-3 rounded" style={{ background: g.color }} aria-hidden="true" />
              <span className="font-semibold tabular-nums text-ink">{v}</span>
              <span className="text-ink-2">{g.label}</span>
            </li>
          ) : null;
        })}
      </ul>
      <p className="mt-1 text-xs text-muted">{row.detail}</p>
      {row.href && <p className="mt-1 text-xs text-brand-dark">Cliquer pour voir ces candidats →</p>}
    </TooltipCard>
  );
}

export function StackedRowsChart({ rows, groups, caption }: { rows: StackRow[]; groups: StackGroup[]; caption: string }) {
  const router = useRouter();
  const [hidden, setHidden] = useState<Set<string>>(new Set());
  const visible = groups.filter((g) => !hidden.has(g.key));
  const toggle = (key: string) => setHidden((h) => {
    const next = new Set(h);
    if (next.has(key)) next.delete(key);
    else if (next.size < groups.length - 1) next.add(key); // always keep at least one group
    return next;
  });
  return (
    <figure>
      <div className="mb-3 flex flex-wrap gap-1.5" role="group" aria-label="Afficher ou masquer un groupe de niveaux">
        {groups.map((g) => {
          const on = !hidden.has(g.key);
          return (
            <button key={g.key} type="button" aria-pressed={on} onClick={() => toggle(g.key)}
                    className={`inline-flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-xs transition ${
                      on ? "border-line bg-white text-ink" : "border-dashed border-line bg-transparent text-muted line-through"}`}>
              <span className="h-2.5 w-2.5 rounded-sm" style={{ background: on ? g.color : "transparent", outline: `1px solid ${g.color}` }} aria-hidden="true" />
              {g.label}
            </button>
          );
        })}
      </div>
      <div style={{ height: rows.length * 40 + 8 }} aria-label={caption} role="img">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={rows} layout="vertical" margin={{ top: 0, right: 16, bottom: 0, left: 0 }} barCategoryGap={10}>
            <XAxis type="number" hide />
            <YAxis type="category" dataKey="label" width={96} axisLine={false} tickLine={false} tick={{ fontSize: 13, fill: INK }} />
            <Tooltip content={<StackTip groups={visible} />} cursor={{ fill: "rgba(15,27,45,0.04)" }} isAnimationActive={false} />
            {visible.map((g, i) => (
              <Bar key={g.key} dataKey={g.key} stackId="levels" fill={g.color} maxBarSize={22} animationDuration={400}
                   stroke="#fff" strokeWidth={2} /* 2px surface gap between segments */
                   radius={i === visible.length - 1 ? [0, 4, 4, 0] : 0}
                   style={{ cursor: "pointer" }}
                   onClick={(item) => { const r = item.payload as StackRow; if (r.href) router.push(r.href); }} />
            ))}
          </BarChart>
        </ResponsiveContainer>
      </div>
      <DataTable caption={caption} rows={rows.map((r) => ({
        label: r.label, href: r.href, value: groups.map((g) => `${g.label.split(" ")[0]} ${r[g.key] ?? 0}`).join(" · "),
      }))} />
    </figure>
  );
}

