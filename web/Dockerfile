# CV Parser dashboard (step 8). Targets, ALWAYS named (without --target Docker builds the LAST stage):
#   test    : lint + typecheck + unit tests      (scripts/check_web.sh)
#   runtime : production server                  (docker-compose.yml)
ARG NODE_IMAGE=node:22.23.4-alpine3.24

# --- dependencies (npm 11: npm 10.9.9, shipped with Node 22, crashes on vitest's optional peers — ADR-031)
FROM ${NODE_IMAGE} AS deps
WORKDIR /app
RUN npm install -g npm@11.21.1 --no-audit --no-fund
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

FROM deps AS test
COPY . .
ENV NEXT_TELEMETRY_DISABLED=1
CMD ["sh", "-c", "npm run lint && npm run typecheck && npm test"]

FROM deps AS build
COPY . .
# the dev machine has little free memory: cap the Node heap of the build
ENV NEXT_TELEMETRY_DISABLED=1 NODE_OPTIONS=--max-old-space-size=1536
RUN npm run build

# --- runtime: only the standalone server (server.js + the node_modules it really uses) and static files
FROM ${NODE_IMAGE} AS runtime
WORKDIR /app
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 PORT=3000 HOSTNAME=0.0.0.0
COPY --from=build --chown=node:node /app/.next/standalone ./
COPY --from=build --chown=node:node /app/.next/static ./.next/static
USER node
EXPOSE 3000
CMD ["node", "server.js"]
