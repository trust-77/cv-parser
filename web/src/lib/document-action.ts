// Shared by the two action routes (ADR-038): CSRF check, id and "back" parsing, API call, redirect + flash.
import { safeNext } from "./credentials";
import { withFlash } from "./flash";
import { FORBIDDEN_ORIGIN, isSameOrigin, seeOther } from "./http";

export async function runDocumentAction(request: Request, rawId: string, success: string,
                                        action: (id: number) => Promise<number>): Promise<Response> {
  if (!isSameOrigin(request.headers)) return FORBIDDEN_ORIGIN();   // a form of THIS site only
  if (!/^[1-9]\d{0,17}$/.test(rawId)) return new Response(null, { status: 404 });
  const form = await request.formData();
  const back = safeNext(String(form.get("back") ?? "/review"));
  const status = await action(Number(rawId));
  return seeOther(withFlash(back, status === 200 ? success : status === 404 ? "not_found" : "conflict"));
}
