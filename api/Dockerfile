# CV Parser API (step 7). Two targets, ALWAYS named (without --target, Docker builds the last stage):
#   runtime : docker compose build api   (target set in docker-compose.yml)
#   test    : scripts/check_api.sh       (adds pytest and the tests)
FROM python:3.12-slim AS runtime
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /srv
COPY requirements.txt .
RUN pip install -r requirements.txt
# never run as root: the API only needs to read its own code
RUN useradd --system --uid 10001 --no-create-home api
COPY app ./app
USER api
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-server-header"]

FROM runtime AS test
USER root
COPY requirements-dev.txt .
RUN pip install -r requirements-dev.txt
COPY tests ./tests
USER api
CMD ["pytest", "-q", "-p", "no:cacheprovider", "tests"]
