// POST /actions/documents/<id>/delete — definitive deletion (data + PDF). A form POST (HTML forms have no
// DELETE); the API call is a real DELETE.
import { deleteDocument } from "@/lib/api";
import { runDocumentAction } from "@/lib/document-action";

export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  return runDocumentAction(request, (await params).id, "deleted", deleteDocument);
}
