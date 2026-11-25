# syntax=docker/dockerfile:1

ARG SWIFT_VERSION=6.3.3
ARG KASTAN_VERSION=development
ARG KASTAN_REVISION=unknown

FROM swift:${SWIFT_VERSION}-noble AS builder

WORKDIR /workspace

# Resolve dependencies in a separate layer so source changes can reuse the downloads.
COPY Package.swift Package.resolved ./
RUN git config --global http.version HTTP/1.1 \
    && swift package resolve --force-resolved-versions

COPY Sources ./Sources
COPY Tests ./Tests

RUN swift build \
        \
        --configuration release \
        --force-resolved-versions \
        --product kastan-mcp \
        --static-swift-stdlib \
    && bin_path="$(swift build --configuration release --show-bin-path)" \
    && mkdir -p /artifacts \
    && cp "${bin_path}/kastan-mcp" /artifacts/

FROM ubuntu:24.04 AS runtime

LABEL org.opencontainers.image.source="https://github.com/Glutexo/kastan-mcp" \
      org.opencontainers.image.licenses="CC0-1.0"

RUN export DEBIAN_FRONTEND=noninteractive \
    && apt-get update \
    && apt-get install --yes --no-install-recommends \
        ca-certificates \
        libcurl4 \
        libxml2 \
        tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /home/kastan/.config \
    && chown -R 65532:65532 /home/kastan

ENV HOME=/home/kastan \
    XDG_CONFIG_HOME=/home/kastan/.config \
    LANG=C.UTF-8

COPY LICENSE /usr/share/doc/kastan/LICENSE

ARG KASTAN_VERSION
ARG KASTAN_REVISION

LABEL org.opencontainers.image.version="${KASTAN_VERSION}" \
      org.opencontainers.image.revision="${KASTAN_REVISION}"

USER 65532:65532

FROM runtime AS mcp

LABEL org.opencontainers.image.title="Kaštan MCP server" \
      org.opencontainers.image.description="Read-only IDOS search tools over MCP stdio or Streamable HTTP"

COPY --from=builder /artifacts/kastan-mcp /usr/local/bin/kastan-mcp

EXPOSE 8080

ENTRYPOINT ["/usr/local/bin/kastan-mcp"]
