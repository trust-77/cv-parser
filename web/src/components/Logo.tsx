// CV Parser logo — "la feuille analytique": the text lines of a CV turn into a bar chart, which is the
// whole pipeline (PDF → structured data → dashboard) in one picture. Same drawing as app/icon.svg.
export function LogoMark({ size = 32, className = "" }: { size?: number; className?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 64 64" className={className} aria-hidden="true" focusable="false">
      <path d="M14 7h25l12 12v38H14z" fill="#fff" stroke="#0f1b2d" strokeWidth="4" strokeLinejoin="round" />
      <path d="M39 7v12h12" fill="#eda100" stroke="#0f1b2d" strokeWidth="4" strokeLinejoin="round" />
      <path d="M21 22h12M21 29h8" stroke="#898781" strokeWidth="3.5" strokeLinecap="round" />
      <rect x="20" y="40" width="6" height="10" rx="2" fill="#86b6ef" />
      <rect x="29" y="34" width="6" height="16" rx="2" fill="#3987e5" />
      <rect x="38" y="27" width="6" height="23" rx="2" fill="#1c5cab" />
    </svg>
  );
}

/** Mark + wordmark "CV PARSER" in League Gothic. `tone="light"` for dark backgrounds. */
export function Logo({ size = 32, tone = "dark" }: { size?: number; tone?: "dark" | "light" }) {
  return (
    <span className="inline-flex items-center gap-2.5">
      <LogoMark size={size} />
      <span className={`font-display leading-none tracking-[0.06em] ${tone === "light" ? "text-white" : "text-ink"}`}
            style={{ fontSize: size * 0.82 }}>
        CV <span className={tone === "light" ? "text-brand-light" : "text-brand"}>PARSER</span>
      </span>
    </span>
  );
}
