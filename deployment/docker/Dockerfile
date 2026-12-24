# syntax=docker/dockerfile:1
# Samurai Sword Online — Dedicated Server (Linux x86_64, headless).
#
# Build context: repository root (see .dockerignore — only the two server
# export artifacts are sent to the daemon).
#   docker build -f deployment/docker/Dockerfile -t samurai-sword-server .
# or
#   docker compose -f deployment/docker/docker-compose.yml up -d --build
#
# The export is built beforehand with the "Linux Dedicated Server" preset
# (deployment/scripts/build_server.ps1 or build_server.sh). Godot is NOT needed
# inside the image: it runs the exported binary with only glibc/libm, both
# provided by debian:bookworm-slim.

FROM debian:bookworm-slim

# Unprivileged runtime user (no login shell, no home directory on disk).
RUN set -eux; \
    groupadd --system samurai; \
    useradd --system --gid samurai --home-dir /tmp --no-create-home --shell /usr/sbin/nologin samurai; \
    mkdir -p /app; \
    chmod 0755 /app

WORKDIR /app

COPY export/server/SamuraiSwordServer.x86_64 export/server/SamuraiSwordServer.pck ./
RUN chmod 0755 /app/SamuraiSwordServer.x86_64 && chmod 0644 /app/SamuraiSwordServer.pck

USER samurai

# HOME is writable only with --tmpfs /tmp (compose does this); the server keeps
# all state in memory and needs no persistent volumes.
ENV HOME=/tmp \
    SS_PORT=24500

EXPOSE 24500/udp
STOPSIGNAL SIGTERM

# stdbuf forces line buffering: without it glibc buffers stdout when it is a
# pipe (Docker json-file log), and `docker logs` stays empty until exit.
ENTRYPOINT ["/usr/bin/stdbuf", "-oL", "-eL", "/app/SamuraiSwordServer.x86_64", "--headless"]
