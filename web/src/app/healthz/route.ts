// Healthcheck of the web container (excluded from the Basic auth proxy): the Next.js server answers.
export const dynamic = "force-dynamic";

export function GET() {
  return Response.json({ status: "ok" });
}
