import Link from "next/link";

export default function NotFound() {
  return (
    <div className="py-16 text-center">
      <h1 className="text-xl font-semibold">Introuvable</h1>
      <p className="mt-2 text-ink-2">Ce candidat n&apos;existe pas, ou ses données ont été purgées.</p>
      <Link href="/candidates" className="mt-4 inline-block text-brand-dark underline">Retour à la liste</Link>
    </div>
  );
}
