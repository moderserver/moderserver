# syntax=docker/dockerfile:1
###############################################
# ModerServer Conformance Engine
# Validation suite for platform components and applications
###############################################

ARG ALPINE_VERSION=3.25.1
ARG TRIVY_VERSION=0.77.0
ARG HADOLINT_VERSION=v2.17.0
ARG KUBECONFORM_VERSION=v0.8.0
ARG KUBE_LINTER_VERSION=v0.8.3
ARG POLARIS_VERSION=v10.2.9
ARG POPEYE_VERSION=v0.22.1
ARG KUBESCAPE_VERSION=v4.0.23
# The Kubernetes version of the platform (hack/build-conformance.sh passes it)
ARG K8S_VERSION

FROM aquasec/trivy:${TRIVY_VERSION} AS trivy-bin
FROM hadolint/hadolint:${HADOLINT_VERSION} AS hadolint-bin
FROM ghcr.io/yannh/kubeconform:${KUBECONFORM_VERSION} AS kubeconform-bin
FROM stackrox/kube-linter:${KUBE_LINTER_VERSION} AS kube-linter-bin
FROM us-docker.pkg.dev/fairwinds-ops/oss/polaris:${POLARIS_VERSION} AS polaris-bin
FROM derailed/popeye:${POPEYE_VERSION} AS popeye-bin
FROM quay.io/kubescape/kubescape-cli:${KUBESCAPE_VERSION} AS kubescape-bin

# The schemas kubeconform validates against, fetched once here so that no check
# downloads them: those of Kubernetes, from the repository of kubeconform that
# it reads by default, and the public catalog of custom resource schemas
FROM alpine:${ALPINE_VERSION} AS schemas
ARG K8S_VERSION
RUN apk add --no-cache git \
 && git clone --quiet --depth 1 --filter=tree:0 --sparse https://github.com/yannh/kubernetes-json-schema /src \
 && git -C /src sparse-checkout set "v${K8S_VERSION}-standalone-strict" \
 && mv "/src/v${K8S_VERSION}-standalone-strict" /schemas \
 && git clone --quiet --depth 1 https://github.com/datreeio/CRDs-catalog /schemas/crds \
 && rm -rf /schemas/crds/.git

FROM alpine:${ALPINE_VERSION}

LABEL org.opencontainers.image.title="ModerServer Conformance Suite" \
      org.opencontainers.image.description="Validation suite for ModerServer applications and components" \
      org.opencontainers.image.vendor="ModerServer" \
      org.opencontainers.image.licenses="Apache-2.0"

# Install base tools
RUN apk add --no-cache \
      bash \
      ca-certificates \
      python3 \
      helm \
      docker-cli \
      docker-cli-buildx

# Copy official pre-compiled CLI binaries
COPY --from=trivy-bin /usr/local/bin/trivy /usr/local/bin/trivy
COPY --from=hadolint-bin /bin/hadolint /usr/local/bin/hadolint
COPY --from=kubeconform-bin /kubeconform /usr/local/bin/kubeconform
COPY --from=kube-linter-bin /kube-linter /usr/local/bin/kube-linter
COPY --from=polaris-bin /usr/local/bin/polaris /usr/local/bin/polaris
COPY --from=popeye-bin /bin/popeye /usr/local/bin/popeye
COPY --from=kubescape-bin /usr/bin/kubescape /usr/local/bin/kubescape
COPY --from=schemas /schemas /schemas

# Copy conformance scripts and shared hack libraries
COPY test/conformance /conformance
COPY hack /hack

WORKDIR /workspace

ENTRYPOINT ["/conformance/run.sh"]
