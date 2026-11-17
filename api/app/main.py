"""CV Parser API — read-only access to the structured CVs (step 7).

Every /api/v1 endpoint requires the X-API-Key header (ADR-030). /health, /docs and /openapi.json
are public: they expose no personal data.
"""
import math
from contextlib import asynccontextmanager
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, FastAPI, HTTPException, Path, Query, status
from fastapi.responses import JSONResponse
from psycopg import Connection

from . import db, queries
from .config import get_settings
from .schemas import CandidateDetail, CandidateSummary, Health, Page, SkillCount, StatsOverview, Taxonomies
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
