# Stage 1: Build with NEXT_PUBLIC_API_URL baked in
FROM python:3.12-slim-bookworm AS builder

COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /bin/
COPY patches/ /patches/

RUN apt-get update && apt-get install -y --no-install-recommends \
    curl build-essential git \
    && curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1
ENV UV_COMPILE_BYTECODE=1
ENV UV_LINK_MODE=copy
ENV TIKTOKEN_CACHE_DIR=/app/tiktoken-cache

WORKDIR /app

RUN git clone --depth 1 https://github.com/lfnovo/open-notebook.git /tmp/src \
    && cp -a /tmp/src/. /app/ \
    && rm -rf /tmp/src \
    && cp /patches/ui/dialog.tsx /app/frontend/src/components/ui/dialog.tsx \
    && cp /patches/ui/alert-dialog.tsx /app/frontend/src/components/ui/alert-dialog.tsx

RUN uv sync --frozen --no-dev
RUN mkdir -p /app/tiktoken-cache && \
    .venv/bin/python -c "import tiktoken; tiktoken.get_encoding('o200k_base')"

ENV NEXT_PUBLIC_API_URL=https://note.learnfor.me
WORKDIR /app/frontend
RUN npm ci
RUN npm run build
WORKDIR /app

# Stage 2: Runtime
FROM python:3.12-slim-bookworm AS runtime

RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends \
    ffmpeg supervisor curl git \
    && curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /bin/

ENV UV_NO_SYNC=1
ENV VIRTUAL_ENV=/app/.venv
ENV TIKTOKEN_CACHE_DIR=/app/tiktoken-cache
ENV HOSTNAME=0.0.0.0

WORKDIR /app

COPY --from=builder /app/.venv /app/.venv
COPY --from=builder /app /app

COPY --from=builder /app/frontend/.next/standalone /app/frontend/
COPY --from=builder /app/frontend/.next/static /app/frontend/.next/static
COPY --from=builder /app/frontend/public /app/frontend/public
COPY --from=builder /app/frontend/start-server.js /app/frontend/start-server.js

# CRITICAL FIX: Copy supervisord config to the correct location
COPY --from=builder /app/supervisord.conf /etc/supervisor/conf.d/supervisord.conf

# Ensure wait-for-api.sh is executable
RUN chmod +x /app/scripts/wait-for-api.sh 2>/dev/null || true
RUN chmod +x /app/scripts/wait-for-api.sh
RUN mkdir -p /app/data /var/log/supervisor

EXPOSE 8502 5055

CMD ["/usr/bin/supervisord", "-c", "/etc/supervisor/conf.d/supervisord.conf"]
