# syntax=docker/dockerfile:1
###############################################
# ModerServer Traefik
# Purpose: Gateway of the server (Gateway API), in front of every application
###############################################

ARG TRAEFIK_VERSION=v3.8.3

FROM traefik:${TRAEFIK_VERSION}

LABEL org.opencontainers.image.title="ModerServer Traefik" \
      org.opencontainers.image.description="Traefik gateway for the ModerServer platform" \
      org.opencontainers.image.vendor="ModerServer" \
      org.opencontainers.image.licenses="Apache-2.0"

# Alpine security fixes released after the base image was built
# hadolint ignore=DL3017,DL3018
RUN apk upgrade --no-cache

USER 65534:65534

ENTRYPOINT ["/usr/local/bin/traefik"]
