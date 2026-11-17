// Layout of every page behind the login: sticky navigation bar + content.
import { Navbar } from "@/components/Navbar";

export default function DashboardLayout({ children }: { children: React.ReactNode }) {
  return (
    <>
      {/* single account (ADR-033): its name comes from the configuration */}
      <Navbar user={process.env.DASHBOARD_USER ?? ""} />
      <main className="mx-auto max-w-6xl px-4 py-8">{children}</main>
    </>
  );
}
