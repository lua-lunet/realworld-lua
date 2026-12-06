# syntax=docker/dockerfile:1
#
# Pure binary-dependency build: no xmake, no cargo, no toolchain.
#
# Stage 1 runs the official fetcher (Lua 5.1 script), which downloads,
# digest-verifies and installs the tagged lunet release into .lunet/v0.21.6/.
# Stage 2 carries only the installed runtime and the app.
#
# Upstream publishes linux-amd64 and linux-arm64 archives (since v0.6.1); the
# image stays pinned to linux/amd64 for parity with CI (on Apple Silicon,
# Docker builds it under emulation).
FROM --platform=linux/amd64 debian:trixie-slim AS deps

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        lua5.1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY scripts/lunet_fetch_release_v0.21.6.lua scripts/
# Avoid the unauthenticated GitHub API in parallel CI builds. The release
# asset URL and digest are pinned together so this remains reproducible.
RUN mkdir -p /app/.lunet/v0.21.6 \
    && curl --fail --silent --show-error --location --connect-timeout 10 --max-time 600 \
        -o /tmp/lunet-linux-amd64.tar.gz \
        https://github.com/lua-lunet/lunet/releases/download/v0.21.6/lunet-linux-amd64.tar.gz \
    && echo '371a21c881f1c671e40dc3fe8af55af4b273bbb1a986acebf193afe910fbdfcd  /tmp/lunet-linux-amd64.tar.gz' | sha256sum --check \
    && tar -xzf /tmp/lunet-linux-amd64.tar.gz --strip-components=1 -C /app/.lunet/v0.21.6 \
    && rm /tmp/lunet-linux-amd64.tar.gz

# Runtime: only the shared libraries the vendored .so files link against
FROM --platform=linux/amd64 debian:trixie-slim

ENV DEBIAN_FRONTEND=noninteractive

# The app hashes passwords through lunet.security, whose crypto cdylib
# dynamically loads the distro's libsodium runtime.
RUN apt-get update && apt-get install -y --no-install-recommends \
        libpq5 \
        libsodium23 \
        libuv1 \
        libsqlite3-0 \
        libluajit-5.1-2 \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY . .
# After the app copy so the linux runtime fetched in stage 1 wins over any
# host-local .lunet install (e.g. a macOS archive from `make deps`).
COPY --from=deps /app/.lunet ./.lunet

RUN mkdir -p target
RUN chmod +x ./start.sh
# Database config is supplied at run time: docker run --env-file .env
# 0.0.0.0 so the container's port mapping can reach the server (server.lua
# defaults to 127.0.0.1, correct for bare-metal local dev but not for a
# container's isolated network namespace). lunet-run refuses to bind
# non-loopback addresses unless told the container boundary is the intended
# security perimeter.
ENV LUNET_HOST=0.0.0.0
EXPOSE 8081

CMD ["./start.sh", "--dangerously-skip-loopback-restriction"]
