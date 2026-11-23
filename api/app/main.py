"""CV Parser API — read-only access to the structured CVs (step 7).

Every /api/v1 endpoint requires the X-API-Key header (ADR-030). /health, /docs and /openapi.json
are public: they expose no personal data.
"""
import math
from contextlib import asynccontextmanager
from typing import Annotated, Literal

import logging

import psycopg
from fastapi import APIRouter, Depends, FastAPI, HTTPException, Path, Query, status
from fastapi.responses import JSONResponse
from psycopg import Connection

from . import db, files, queries
from .config import get_settings
from .schemas import (CandidateDetail, CandidateSummary, DocumentActionResult, DocumentItem, Health, Page, SkillCount,
                      StatsOverview, Taxonomies)

log = logging.getLogger("cv-api")
from .security import require_api_key


@asynccontextmanager
async def lifespan(app: FastAPI):
    get_settings()          # invalid configuration (weak key, missing password) → refuse to start
    db.open_pool()
    yield
    db.close_pool()


app = FastAPI(
    title="CV Parser API",
    version="1.0.0",
    description="Accès en **lecture seule** aux CV structurés par le pipeline n8n + LLM.\n\n"
                "Authentification : en-tête `X-API-Key` (bouton *Authorize*).",
    lifespan=lifespan,
)

Conn = Annotated[Connection, Depends(db.get_conn)]
v1 = APIRouter(prefix="/api/v1", dependencies=[Depends(require_api_key)],
               responses={401: {"description": "clé d'API absente ou invalide"}})

Code = Annotated[str, Query(pattern=r"^[a-z_]{1,40}$")]
SkillName = Annotated[str, Query(min_length=1, max_length=100)]


@app.get("/health", response_model=Health, tags=["monitoring"],
         responses={503: {"model": Health, "description": "base de données injoignable"}})
def health():
    try:
        db.ping()
        return Health(status="ok", database="ok")
    except Exception:
        return JSONResponse(status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                            content=Health(status="degraded", database="unavailable").model_dump())


@v1.get("/candidates", response_model=Page[CandidateSummary], tags=["candidates"],
        summary="Liste paginée et filtrée des candidats")
def list_candidates(
    conn: Conn,
    page: Annotated[int, Query(ge=1, le=10_000)] = 1,
    page_size: Annotated[int, Query(ge=1, le=100)] = 20,
    q: Annotated[str | None, Query(min_length=1, max_length=100,
                                   description="recherche dans nom, prénom et titre")] = None,
    profile_category: Annotated[list[Code], Query(description="une ou plusieurs catégories (OU)")] = [],
    skill: Annotated[list[SkillName], Query(max_length=10,
                     description="compétences exigées (ET) ; alias acceptés : js = javascript")] = [],
    language: Annotated[str | None, Query(pattern=r"^[a-z]{2}$", description="code ISO 639-1")] = None,
    min_level: Annotated[Literal["A1", "A2", "B1", "B2", "C1", "C2", "native"] | None,
                         Query(description="niveau minimal dans `language` (exige `language`)")] = None,
    min_years: Annotated[float | None, Query(ge=0, le=80, description="années d'expérience hors stages")] = None,
    status_: Annotated[list[Literal["done", "needs_review"]], Query(alias="status")] = [],
    sort: Literal["received_desc", "received_asc", "name", "experience_desc"] = "received_desc",
):
    if min_level and not language:
        raise HTTPException(422, detail="min_level requires language")
    filters = queries.CandidateFilters(q=q, profile_categories=profile_category, skills=skill,
                                       language=language, min_level=min_level, min_years=min_years,
                                       statuses=status_)
    total, rows = queries.list_candidates(conn, filters, sort, page, page_size)
    return {"items": rows, "total": total, "page": page, "page_size": page_size,
            "pages": math.ceil(total / page_size)}


@v1.get("/candidates/{candidate_id}", response_model=CandidateDetail, tags=["candidates"],
        summary="Fiche complète d'un candidat", responses={404: {"description": "candidat inconnu"}})
def get_candidate(conn: Conn, candidate_id: Annotated[int, Path(ge=1)]):
    candidate = queries.get_candidate(conn, candidate_id)
    if candidate is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, detail="candidate not found")
    return candidate


@v1.get("/stats/overview", response_model=StatsOverview, tags=["stats"],
        summary="Indicateurs agrégés pour le tableau de bord")
def stats_overview(conn: Conn, top_skills: Annotated[int, Query(ge=1, le=50)] = 10):
    return queries.stats_overview(conn, top_skills)


# --- documents to handle (ADR-038) ------------------------------------------------------------------
def _action_error(e: psycopg.Error) -> HTTPException:
    """CV404 / CV409 raised by the SQL functions → HTTP 404 / 409."""
    code = {"CV404": 404, "CV409": 409}.get(e.sqlstate or "")
    if code is None:
        raise e
    return HTTPException(code, detail=e.diag.message_primary or str(e))


@v1.get("/documents", response_model=Page[DocumentItem], tags=["documents"],
        summary="Documents à traiter : à vérifier et en échec")
def list_documents(conn: Conn,
                   status_: Annotated[list[Literal["needs_review", "failed"]], Query(alias="status")] = [],
                   page: Annotated[int, Query(ge=1, le=10_000)] = 1,
                   page_size: Annotated[int, Query(ge=1, le=100)] = 50):
    total, items = queries.list_documents(conn, status_ or ["needs_review", "failed"], page, page_size)
    return {"items": items, "total": total, "page": page, "page_size": page_size, "pages": math.ceil(total / page_size)}


@v1.post("/documents/{document_id}/approve", response_model=DocumentActionResult, tags=["documents"],
         summary="Valider un CV « à vérifier » (il passe à « traité »)",
         responses={404: {"description": "document inconnu"}, 409: {"description": "le document n'est pas à vérifier"}})
def approve_document(conn: Conn, document_id: Annotated[int, Path(ge=1)]):
    try:
        row = queries.approve_document(conn, document_id)
    except psycopg.Error as e:
        raise _action_error(e) from None
    return {"document_id": row["document_id"], "status": "done"}


@v1.delete("/documents/{document_id}", response_model=DocumentActionResult, tags=["documents"],
           summary="Supprimer définitivement un CV traité (base et fichier PDF)",
           responses={404: {"description": "document inconnu"},
                      409: {"description": "document en échec ou en cours : non supprimable"}})
def delete_document(conn: Conn, document_id: Annotated[int, Path(ge=1)]):
    try:
        row = queries.delete_document(conn, document_id)
    except psycopg.Error as e:
        raise _action_error(e) from None
    conn.commit()   # the data is gone for good BEFORE touching the file (a file without row is harmless)
    try:
        removed = files.remove_processed_file(get_settings().data_dir, row["document_id"], row["file_name"])
    except OSError:
        log.exception("document %s deleted, but its file could not be removed", row["document_id"])
        removed = False
    return {"document_id": row["document_id"], "status": "deleted", "file_removed": removed}


@v1.get("/skills", response_model=list[SkillCount], tags=["reference"],
        summary="Compétences présentes dans au moins un CV, avec leur nombre de candidats")
def list_skills(conn: Conn,
                q: Annotated[str | None, Query(min_length=1, max_length=100,
                                               description="recherche dans les noms normalisés et les alias")] = None,
                limit: Annotated[int, Query(ge=1, le=1000)] = 500):
    return queries.list_skills(conn, q, limit)


@v1.get("/taxonomies", response_model=Taxonomies, tags=["reference"],
        summary="Valeurs des taxonomies fermées, avec leurs libellés")
def taxonomies(conn: Conn):
    return queries.taxonomies(conn)


app.include_router(v1)
