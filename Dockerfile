ARG BASE_IMAGE=debian:stable-slim

FROM ${BASE_IMAGE}

ARG GOST_VERSION=3.3.3
ARG X86_MARCH=x86-64
ARG ARM_MARCH=armv8.0
ARG TARGETARCH
ARG COMMIT_SHA

LABEL org.opencontainers.image.title="warp-docker" \
      org.opencontainers.image.source="https://github.com/cmj2002/warp-docker" \
      GOST_VERSION=${GOST_VERSION} \
      COMMIT_SHA=${COMMIT_SHA}

COPY entrypoint.sh /entrypoint.sh
COPY healthcheck /healthcheck

RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) \
        case "${X86_MARCH}" in \
          x86-64) gost_arch="amd64" ;; \
          x86-64-v3) gost_arch="amd64v3" ;; \
          *) echo "Unsupported X86_MARCH: ${X86_MARCH} (available: x86-64, x86-64-v3)" >&2; exit 1 ;; \
        esac ;; \
      arm64) \
        case "${ARM_MARCH}" in \
          armv8.0) gost_arch="arm64" ;; \
          *) echo "Unsupported ARM_MARCH: ${ARM_MARCH} (prebuilt GOST releases provide only baseline arm64, i.e. armv8.0)" >&2; exit 1 ;; \
        esac ;; \
      *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      ca-certificates curl gnupg sudo jq ipcalc dbus iproute2 nftables; \
    curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg \
      | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg; \
    . /etc/os-release; \
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ ${VERSION_CODENAME} main" \
      > /etc/apt/sources.list.d/cloudflare-client.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends cloudflare-mesh; \
    curl -fsSL -o /tmp/gost.tar.gz \
      "https://github.com/go-gost/gost/releases/download/v${GOST_VERSION}/gost_${GOST_VERSION}_linux_${gost_arch}.tar.gz"; \
    tar -xzf /tmp/gost.tar.gz -C /usr/bin gost; \
    rm /tmp/gost.tar.gz; \
    chmod +x /usr/bin/gost /entrypoint.sh /healthcheck/index.sh; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/*; \
    useradd -m -s /bin/bash warp; \
    echo "warp ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/warp

USER warp

RUN mkdir -p /home/warp/.local/share/warp && \
    printf 'yes' > /home/warp/.local/share/warp/accepted-tos.txt

ENV GOST_ARGS="-L :1080" \
    WARP_SLEEP=2 \
    REGISTER_WHEN_MDM_EXISTS= \
    WARP_LICENSE_KEY= \
    BETA_FIX_HOST_CONNECTIVITY= \
    WARP_ENABLE_NAT=

EXPOSE 1080

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD ["/healthcheck/index.sh"]

ENTRYPOINT ["/entrypoint.sh"]
