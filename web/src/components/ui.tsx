// Presentational building blocks (server components: no JavaScript sent to the browser).
import Link from "next/link";

import { STATUS_LABELS } from "@/lib/format";

export function PageHeader({ title, subtitle, children }: { title: string; subtitle?: React.ReactNode; children?: React.ReactNode }) {
  return (
    <div className="mb-8 flex flex-wrap items-end justify-between gap-4">
      <div>
        <h1 className="font-display text-5xl leading-none tracking-wide text-ink">{title}</h1>
        {subtitle && <p className="mt-2 text-ink-2">{subtitle}</p>}
      </div>
      {children}
    </div>
  );
}

export function Card({ title, subtitle, children, className = "" }: {
  title?: string; subtitle?: string; children: React.ReactNode; className?: string;
}) {
  return (
    <section className={`rounded-xl border border-line bg-white p-5 shadow-[0_1px_2px_rgba(15,27,45,0.04)] ${className}`}>
      {title && (
        <header className="mb-4">
          <h2 className="text-sm font-semibold uppercase tracking-[0.08em] text-ink-2">{title}</h2>
          {subtitle && <p className="mt-0.5 text-xs text-muted">{subtitle}</p>}
        </header>
      )}
      {children}
    </section>
  );
}

// Status colors are reserved for states and always come with an icon AND a label (never color alone).
const STATUS_STYLE: Record<string, { color: string; icon: string }> = {
  done: { color: "#0ca30c", icon: "M5 10.5l3 3 7-7" },                   // check
  needs_review: { color: "#c98500", icon: "M10 5v6M10 14.5v.5" },        // exclamation
  failed: { color: "#d03b3b", icon: "M6 6l8 8M14 6l-8 8" },              // cross
  processing: { color: "#2a78d6", icon: "M10 5v5l3 2" },                 // clock hand
  received: { color: "#6f6d68", icon: "M5 10h10" },
  purged: { color: "#6f6d68", icon: "M6 7h8M8 7v8h4V7" },
};

export function StatusIcon({ status, size = 18 }: { status: string; size?: number }) {
  const s = STATUS_STYLE[status] ?? STATUS_STYLE.received!;
  return (
    <svg width={size} height={size} viewBox="0 0 20 20" aria-hidden="true" className="shrink-0">
      <circle cx="10" cy="10" r="9" fill={s.color} opacity="0.14" />
      <path d={s.icon} fill="none" stroke={s.color} strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

export function StatusBadge({ status }: { status: string }) {
  return (
    <span className="inline-flex items-center gap-1.5 whitespace-nowrap text-sm text-ink">
      <StatusIcon status={status} size={16} />
      {STATUS_LABELS[status] ?? status}
    </span>
  );
}

export function StatCard({ label, value, hint, status, href }: {
  label: string; value: string | number; hint?: string; status?: string; href?: string;
}) {
  const body = (
    <>
      <p className="flex items-center gap-1.5 text-sm font-medium text-ink-2">{status && <StatusIcon status={status} size={16} />}{label}</p>
      {/* proportional figures for a standalone number (tabular-nums only for aligned columns) */}
      <p className="mt-2 text-4xl font-bold tracking-tight text-ink">{value}</p>
      {hint && <p className="mt-1 text-xs text-muted">{hint}</p>}
    </>
  );
  const cls = "block rounded-xl border border-line bg-white p-5 shadow-[0_1px_2px_rgba(15,27,45,0.04)]";
  return href ? <Link href={href} className={`${cls} transition hover:border-brand/40 hover:shadow-md`}>{body}</Link>
              : <div className={cls}>{body}</div>;
}
