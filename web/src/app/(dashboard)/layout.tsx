// Layout of every page behind the login: sticky navigation bar + content.
import { Navbar } from "@/components/Navbar";
import { listDocuments } from "@/lib/api";

export default async function DashboardLayout({ children }: { children: React.ReactNode }) {
  // the counter of the "À traiter" link; a failing API must not break the layout (the page shows the error)
  const toReview = await listDocuments("needs_review", 1).then((p) => p.total).catch(() => 0);
  return (
    <>
      {/* single account (ADR-033): its name comes from the configuration */}
      <Navbar user={process.env.DASHBOARD_USER ?? ""} toReview={toReview} />
      <main className="mx-auto max-w-6xl px-4 py-8">{children}</main>
    </>
  );
}
