"""Connection pool. Each request borrows a connection for one read-only transaction."""
from collections.abc import Iterator

from psycopg import Connection
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from .config import get_settings

_pool: ConnectionPool | None = None


def open_pool() -> None:
    global _pool
    s = get_settings()
    # open without waiting: the API starts even if the database is not ready yet; /health tells
    _pool = ConnectionPool(s.conninfo(), min_size=1, max_size=s.db_pool_max_size,
                           kwargs={"row_factory": dict_row}, open=False, name="cv-api")
    _pool.open(wait=False)


def close_pool() -> None:
    if _pool is not None:
        _pool.close()


def ping() -> None:
    """Raises if the database cannot answer within 2 s (short timeout: used by the healthcheck)."""
    assert _pool is not None, "pool not opened (lifespan)"
    with _pool.connection(timeout=2) as conn:
        conn.execute("SELECT 1")


def get_conn() -> Iterator[Connection]:
    """FastAPI dependency: one connection, one transaction (committed — read-only — at the end)."""
    assert _pool is not None, "pool not opened (lifespan)"
    with _pool.connection(timeout=10) as conn:
        yield conn
