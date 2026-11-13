"use client";
// Charts (Recharts, ADR-031). Recharts measures the DOM and handles hover: it needs the browser, hence a
// CLIENT component. The data is fetched on the server and passed as props: the browser never calls the API.
// Each chart has a table alternative (<details>) for screen readers and exact values.
import {
  Bar, BarChart, CartesianGrid, Cell, Legend, ResponsiveContainer, Tooltip, XAxis, YAxis,
} from "recharts";

export type Datum = { label: string; value: number; muted?: boolean };

const COLOR = "#4f46e5";   // indigo-600
const MUTED = "#cbd5e1";   // slate-300: "unknown" values stay visible but do not look like data

function DataTable({ caption, rows }: { caption: string; rows: [string, number][] }) {
  return (
    <details className="mt-2 text-sm text-slate-600">
      <summary className="cursor-pointer select-none">Voir les valeurs</summary>
      <table className="mt-2 w-full">
        <caption className="sr-only">{caption}</caption>
        <tbody>
          {rows.map(([label, value]) => (
            <tr key={label} className="border-t border-slate-100">
              <th scope="row" className="py-1 text-left font-normal">{label}</th>
              <td className="py-1 text-right tabular-nums">{value}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </details>
  );
}

/** Bars, vertical (categories on X) or horizontal (long labels such as skill names, on Y). */
export function BarChartView({ data, caption, horizontal = false, height = 240 }: {
  data: Datum[]; caption: string; horizontal?: boolean; height?: number;
}) {
  return (
    <figure>
      <div style={{ height }} role="img" aria-label={caption}>
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={data} layout={horizontal ? "vertical" : "horizontal"} margin={{ left: 8, right: 16 }}>
            <CartesianGrid strokeDasharray="3 3" horizontal={!horizontal} vertical={horizontal} />
            {horizontal ? (
              <>
                <XAxis type="number" allowDecimals={false} />
                <YAxis type="category" dataKey="label" width={130} tick={{ fontSize: 12 }} />
              </>
            ) : (
              <>
                <XAxis dataKey="label" tick={{ fontSize: 12 }} interval={0} />
                <YAxis allowDecimals={false} width={32} />
              </>
            )}
            <Tooltip formatter={(v) => [v, "candidats"]} />
            <Bar dataKey="value" radius={horizontal ? [0, 4, 4, 0] : [4, 4, 0, 0]} isAnimationActive={false}>
              {data.map((d) => <Cell key={d.label} fill={d.muted ? MUTED : COLOR} />)}
            </Bar>
          </BarChart>
        </ResponsiveContainer>
      </div>
      <DataTable caption={caption} rows={data.map((d) => [d.label, d.value])} />
    </figure>
  );
}

// CEFR levels from light to dark: the darker, the better the level
const LEVEL_COLORS = ["#c7d2fe", "#a5b4fc", "#818cf8", "#6366f1", "#4f46e5", "#4338ca", "#312e81"];

/** One bar per language, stacked by level. */
export function StackedLevelsChart({ rows, levels, caption, height = 240 }: {
  rows: Record<string, string | number>[]; levels: { key: string; label: string }[]; caption: string; height?: number;
}) {
  return (
    <figure>
      <div style={{ height }} role="img" aria-label={caption}>
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={rows} margin={{ left: 8, right: 16 }}>
            <CartesianGrid strokeDasharray="3 3" vertical={false} />
            <XAxis dataKey="label" tick={{ fontSize: 12 }} interval={0} />
            <YAxis allowDecimals={false} width={32} />
            <Tooltip />
            {/* legend text in a neutral color: the light level colors would be unreadable as text */}
            <Legend wrapperStyle={{ fontSize: 12 }} formatter={(value) => <span className="text-slate-700">{value}</span>} />
            {levels.map((l, i) => (
              <Bar key={l.key} dataKey={l.key} name={l.label} stackId="levels" isAnimationActive={false}
                   fill={l.key === "unknown" ? MUTED : LEVEL_COLORS[i % LEVEL_COLORS.length]} />
            ))}
          </BarChart>
        </ResponsiveContainer>
      </div>
      <DataTable caption={caption}
                 rows={rows.map((r) => [String(r.label), levels.reduce((n, l) => n + Number(r[l.key] ?? 0), 0)])} />
    </figure>
  );
}
