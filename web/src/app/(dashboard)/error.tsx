"use client"; // an error boundary must be a client component (it can retry without a full reload)

export default function Error({ reset }: { error: Error & { digest?: string }; reset: () => void }) {
  // the error itself is logged on the server; the browser only gets a neutral message
  return (
    <div className="py-16 text-center">
      <h1 className="text-xl font-semibold">Les données sont indisponibles</h1>
      <p className="mt-2 text-slate-600">L&apos;API ne répond pas pour le moment. Vérifiez que la stack est démarrée.</p>
      <button type="button" onClick={reset} className="mt-4 rounded bg-indigo-600 px-4 py-2 text-white hover:bg-indigo-700">
        Réessayer
      </button>
    </div>
  );
}
