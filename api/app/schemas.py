"""Response models: they ARE the API contract (OpenAPI is generated from them).

Partial dates use the format of the AI contract: "2019", "2020-03" or "2020-03-15", depending on the
precision written in the CV (ADR-008) — never a fake day or month.
"""
import datetime as dt
from typing import Generic, Literal, TypeVar

from pydantic import BaseModel, Field

T = TypeVar("T")

PartialDate = str  # documented below with Field(description=...)
_PD = "date partielle : YYYY, YYYY-MM ou YYYY-MM-DD selon la précision écrite dans le CV"


class Page(BaseModel, Generic[T]):
    items: list[T]
    total: int = Field(description="nombre total d'éléments correspondant aux filtres")
    page: int
    page_size: int
    pages: int = Field(description="nombre de pages (0 si aucun résultat)")


# --- list ----------------------------------------------------------------------------------------
class CandidateSummary(BaseModel):
    id: int
    first_name: str | None
    last_name: str | None
    headline: str | None
    city: str | None
    country_code: str | None
    profile_category: str | None
    years_of_experience: float | None = Field(description="hors stages ; null si aucune expérience datée")
    years_of_experience_incl_internships: float | None
    age: int | None = Field(description="calculé ; null si la date de naissance est absente")
    status: Literal["done", "needs_review", "processing"]
    received_at: dt.datetime


# --- detail --------------------------------------------------------------------------------------
class Location(BaseModel):
    city: str | None
    country: str | None
    country_code: str | None


class Contact(BaseModel):
    email: str | None
    phone: str | None
    linkedin_url: str | None
    github_url: str | None
    website_url: str | None


class Education(BaseModel):
    degree: str | None
    field_of_study: str | None
    institution: str | None
    location: Location
    period_raw: str | None
    start_date: PartialDate | None = Field(description=_PD)
    end_date: PartialDate | None = Field(description=_PD)
    is_current: bool


class Experience(BaseModel):
    job_title: str | None
    company: str | None
    employment_type: str | None
    employment_type_raw: str | None
    location: Location
    period_raw: str | None
    start_date: PartialDate | None = Field(description=_PD)
    end_date: PartialDate | None = Field(description=_PD)
    is_current: bool
    description: str | None
    technologies: list[str]


class CandidateSkill(BaseModel):
    name: str = Field(description="nom normalisé (catalogue, alias résolus)")
    raw_name: str = Field(description="tel qu'écrit dans le CV (première occurrence)")
    category: str
    is_curated: bool = Field(description="false = compétence créée automatiquement, pas encore revue")


class CandidateLanguage(BaseModel):
    name: str
    language_code: str | None
    level_raw: str | None
    level: str | None = Field(description="CECRL A1…C2 ou native ; null si non normalisable")


class Certification(BaseModel):
    name: str
    issuer: str | None
    issued_date: PartialDate | None = Field(description=_PD)


class Project(BaseModel):
    name: str | None
    description: str | None
    technologies: list[str]
    url: str | None


class DocumentInfo(BaseModel):
    id: int
    file_name: str
    status: str
    review_reasons: list[str] = Field(description="raisons du statut needs_review, ou de la vérification faite si validé")
    received_at: dt.datetime
    reviewed_at: dt.datetime | None = Field(description="validation manuelle d'un CV « à vérifier »")


class ExtractionInfo(BaseModel):
    run_id: int
    llm_model: str
    prompt_version: str
    schema_version: str
    finished_at: dt.datetime | None
    is_replay: bool = Field(description="true = données réingérées sans appel LLM (replay_extraction)")


class CandidateDetail(BaseModel):
    id: int
    first_name: str | None
    last_name: str | None
    headline: str | None
    birth_date: PartialDate | None = Field(description=_PD)
    age: int | None
    location: Location
    contact: Contact
    summary: str | None
    profile_category: str | None
    years_of_experience: float | None
    years_of_experience_incl_internships: float | None
    interests: list[str]
    educations: list[Education]
    experiences: list[Experience]
    skills: list[CandidateSkill]
    languages: list[CandidateLanguage]
    certifications: list[Certification]
    projects: list[Project]
    document: DocumentInfo
    extraction: ExtractionInfo


# --- stats ---------------------------------------------------------------------------------------
class CountByKey(BaseModel):
    key: str | None = Field(description="null = valeur inconnue / non renseignée")
    label: str | None = None
    count: int


class SkillCount(BaseModel):
    name: str
    category: str
    count: int = Field(description="nombre de candidats")


class LanguageStats(BaseModel):
    language_code: str
    candidates: int
    levels: list[CountByKey] = Field(description="par niveau CECRL ; key null = niveau inconnu")


class StatsOverview(BaseModel):
    documents_by_status: list[CountByKey]
    candidates_total: int
    profiles: list[CountByKey]
    top_skills: list[SkillCount]
    languages: list[LanguageStats]
    age_brackets: list[CountByKey] = Field(description="key null = âge inconnu")
    unknown_age_share: float = Field(description="part des candidats sans âge (0 à 1)")
    experience_brackets: list[CountByKey] = Field(description="années hors stages ; key null = inconnu")


# --- taxonomies ----------------------------------------------------------------------------------
class TaxonomyItem(BaseModel):
    code: str
    label: str


class LanguageLevelItem(TaxonomyItem):
    rank: int


class Taxonomies(BaseModel):
    profile_categories: list[TaxonomyItem]
    skill_categories: list[TaxonomyItem]
    employment_types: list[TaxonomyItem]
    language_levels: list[LanguageLevelItem]


# --- documents to handle (ADR-038) -----------------------------------------------------------------
class DocumentItem(BaseModel):
    id: int
    file_name: str
    status: Literal["needs_review", "failed"]
    reasons: list[str] = Field(description="codes techniques (anglais) ; le dashboard les traduit")
    received_at: dt.datetime
    candidate_id: int | None = Field(description="null pour un document en échec (aucune donnée extraite)")
    candidate_name: str | None


class DocumentActionResult(BaseModel):
    document_id: int
    status: Literal["done", "deleted"]
    file_removed: bool | None = Field(default=None, description="suppression : le PDF a-t-il été effacé du disque")


class Health(BaseModel):
    status: Literal["ok", "degraded"]
    database: Literal["ok", "unavailable"]
