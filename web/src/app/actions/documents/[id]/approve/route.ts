// POST /actions/documents/<id>/approve — a "to review" CV becomes "done". Behind the login (proxy) and the
// Origin check; the browser posts here, this server calls the API with its key.
import { approveDocument } from "@/lib/api";
import { runDocumentAction } from "@/lib/document-action";

export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  return runDocumentAction(request, (await params).id, "approved", approveDocument);
}
