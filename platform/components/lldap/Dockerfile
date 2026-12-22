# syntax=docker/dockerfile:1
###############################################
# ModerServer LLDAP
# Purpose: Users and groups of the server, with a page to manage them
###############################################

# renovate: datasource=github-releases depName=lldap/lldap
ARG LLDAP_VERSION=v0.6.4

FROM ghcr.io/lldap/lldap:${LLDAP_VERSION}-alpine-rootless

LABEL org.opencontainers.image.title="ModerServer LLDAP" \
      org.opencontainers.image.description="LLDAP user directory for the ModerServer platform" \
      org.opencontainers.image.vendor="ModerServer" \
      org.opencontainers.image.licenses="Apache-2.0"

# Alpine security fixes released after the base image was built
USER root
# hadolint ignore=DL3017
RUN apk upgrade --no-cache

USER 1000:1000
