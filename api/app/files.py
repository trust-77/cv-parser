"""The PDF files of the CV folders (ADR-038). n8n names a processed file processed/<document_id>_<file name>."""
from pathlib import Path


def remove_processed_file(data_dir: str, document_id: int, file_name: str) -> bool:
    """Deletes data/processed/<id>_<file_name>. False if absent or if the name is not a plain file name."""
    processed = Path(data_dir, "processed").resolve()
    # the name comes from the database (written by n8n), but a path must never escape processed/
    if not file_name or "/" in file_name or "\\" in file_name or file_name in {".", ".."}:
        return False
    path = (processed / f"{document_id}_{file_name}").resolve()
    if path.parent != processed:
        return False
    try:
        path.unlink()
        return True
    except FileNotFoundError:
        return False
