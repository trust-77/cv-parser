// Shown on every page of a non-production environment (ADR-035): nobody mistakes test data for real data.
export function EnvBadge() {
  return (
    <span className="rounded-md bg-amber px-2 py-0.5 text-xs font-bold uppercase tracking-[0.12em] text-ink"
          title="Environnement de test : données fictives, à ne pas confondre avec la production">
      Test
    </span>
  );
}
