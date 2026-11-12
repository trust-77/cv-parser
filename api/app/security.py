"""API key authentication (ADR-030): header X-API-Key, compared in constant time."""
import secrets

from fastapi import HTTPException, Security, status
from fastapi.security import APIKeyHeader

from .config import get_settings

# auto_error=False: we raise our own 401 (FastAPI's default is 403 for a missing key)
api_key_header = APIKeyHeader(name="X-API-Key", auto_error=False,
                              description="Clé d'API (variable CV_API_KEY du fichier .env)")


def require_api_key(key: str | None = Security(api_key_header)) -> None:
    expected = get_settings().key.get_secret_value()
    # compare_digest: the time taken does not reveal how many leading characters are right
    if key is None or not secrets.compare_digest(key.encode(), expected.encode()):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, detail="missing or invalid API key",
                            headers={"WWW-Authenticate": "APIKey"})
