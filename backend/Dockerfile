# syntax=docker/dockerfile:1.7

ARG NODE_VERSION=24-bookworm-slim

# -----------------------------------------------------------------------------
# Stage 1: Base runtime OS dependencies (OpenSSL required by Prisma Client)
# -----------------------------------------------------------------------------
FROM node:${NODE_VERSION} AS base
WORKDIR /app
RUN apt-get update \
  && apt-get install -y --no-install-recommends openssl ca-certificates \
  && rm -rf /var/lib/apt/lists/*

# -----------------------------------------------------------------------------
# Stage 2: Full dependencies + Prisma Client generation (schema uses runtime env)
# -----------------------------------------------------------------------------
FROM base AS deps
COPY package.json package-lock.json ./
COPY prisma/schema.prisma ./prisma/schema.prisma
RUN --mount=type=cache,target=/root/.npm \
    npm ci --no-audit --no-fund

# -----------------------------------------------------------------------------
# Stage 3: Compile NestJS TypeScript source
# -----------------------------------------------------------------------------
FROM deps AS builder
COPY tsconfig.json nest-cli.json ./
COPY src ./src/
COPY api ./api/
RUN npm run build \
  && test -f dist/src/main.js

# -----------------------------------------------------------------------------
# Stage 4: Production-only dependencies + generated Prisma Client
# -----------------------------------------------------------------------------
FROM base AS prod-deps
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm \
    npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY --from=deps /app/node_modules/.prisma ./node_modules/.prisma

# -----------------------------------------------------------------------------
# Stage 5: Portable non-root production runner (NO IPs/secrets baked into image)
# All DB URLs, JWT secrets, PORT, Firebase/Supabase config come at runtime.
# -----------------------------------------------------------------------------
FROM base AS runner
ENV NODE_ENV=production \
    PORT=8281 \
    API_PREFIX=v1

COPY --chown=node:node package.json ./
COPY --chown=node:node prisma/schema.prisma ./prisma/schema.prisma
COPY --chown=node:node --from=prod-deps /app/node_modules ./node_modules
COPY --chown=node:node --from=builder /app/dist/src ./dist/src
RUN mkdir -p /app/uploads && chown -R node:node /app/uploads

# Pre-create writable uploads directory owned by node (UID 1000) for local media/voice files
RUN mkdir -p /app/uploads \
  && chown -R node:node /app/uploads

USER node
EXPOSE 8281

HEALTHCHECK --interval=30s --timeout=5s --start-period=25s --retries=3 \
  CMD ["node", "-e", "const p=process.env.PORT||8281; const a=(process.env.API_PREFIX||'v1').replace(/^\\/+|\\/+$/g,''); fetch('http://127.0.0.1:'+p+'/'+a+'/health',{signal:AbortSignal.timeout(4000)}).then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

CMD ["node", "dist/src/main.js"]
