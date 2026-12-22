# syntax=docker/dockerfile:1
###############################################
# ModerServer DNS
# Purpose: Answers for the names of the applications on the home network
###############################################

# renovate: datasource=github-releases depName=coredns/coredns
ARG COREDNS_VERSION=v1.15.0
ARG GOLANG_VERSION=1.27.5-alpine
ARG ALPINE_VERSION=3.25.1

FROM golang:${GOLANG_VERSION} AS build-base
ARG COREDNS_VERSION
# Patched dependencies carried on top of the upstream release
# renovate: datasource=go depName=github.com/klauspost/compress
ARG KLAUSPOST_COMPRESS_VERSION=v1.21.0
# renovate: datasource=go depName=golang.org/x/net
ARG GOLANG_X_NET_VERSION=v0.65.0
# hadolint ignore=DL3018
RUN apk add --no-cache git
WORKDIR /src
RUN git clone --depth 1 --branch ${COREDNS_VERSION} https://github.com/coredns/coredns /src && \
    go get "github.com/klauspost/compress@${KLAUSPOST_COMPRESS_VERSION}" "golang.org/x/net@${GOLANG_X_NET_VERSION}" && \
    CGO_ENABLED=0 go build -tags=grpcnotrace -ldflags="-s -w" -o /dist/coredns .

FROM alpine:${ALPINE_VERSION}

LABEL org.opencontainers.image.title="ModerServer DNS" \
      org.opencontainers.image.description="CoreDNS for the ModerServer platform" \
      org.opencontainers.image.vendor="ModerServer" \
      org.opencontainers.image.licenses="Apache-2.0"

# Alpine security fixes released after the base image was built
# hadolint ignore=DL3017,DL3018
RUN apk upgrade --no-cache && apk add --no-cache ca-certificates

COPY --from=build-base /dist/coredns /usr/local/bin/coredns

USER 65534:65534

ENTRYPOINT ["/usr/local/bin/coredns"]
