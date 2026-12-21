# syntax=docker/dockerfile:1
###############################################
# ModerServer Authelia
# Purpose: Single sign-on (login page and OpenID Connect provider)
###############################################

ARG AUTHELIA_VERSION=4.39.28

FROM ghcr.io/authelia/authelia:${AUTHELIA_VERSION}

LABEL org.opencontainers.image.title="ModerServer Authelia" \
      org.opencontainers.image.description="Authelia single sign-on for the ModerServer platform" \
      org.opencontainers.image.vendor="ModerServer" \
      org.opencontainers.image.licenses="Apache-2.0"

# Authelia rewrites this file of the Docker health check at every start, which
# a read-only root filesystem forbids; without the file it skips that step.
# Kubernetes probes the HTTP endpoint instead.
RUN rm /app/.healthcheck.env

USER 65534:65534

ENTRYPOINT ["/app/authelia"]
