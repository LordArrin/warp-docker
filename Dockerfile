FROM debian:stable-slim

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG TARGETARCH
ARG WARP_PACKAGE=cloudflare-mesh

LABEL org.opencontainers.image.title="warp-docker" \
    org.opencontainers.image.description="Headless Cloudflare WARP client with GOST proxy on Debian stable-slim" \
    org.opencontainers.image.source="https://github.com/LordArrin/warp-docker" \
    org.opencontainers.image.licenses="GPL-3.0-only"

RUN printf 'path-exclude=/usr/share/doc/*\npath-exclude=/usr/share/man/*\npath-exclude=/usr/share/info/*\npath-exclude=/usr/share/locale/*\n' > /etc/dpkg/dpkg.cfg.d/99-minimal && \
    apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates curl gpg && \
    curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg && \
    . /etc/os-release && \
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ ${VERSION_CODENAME} main" > /etc/apt/sources.list.d/cloudflare-client.list && \
    apt-get update && \
    apt-get install -y --no-install-recommends "${WARP_PACKAGE}" dbus tini && \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}" && \
    gost_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/ginuerzh/gost/releases/latest)" && \
    gost_version="${gost_url##*/v}" && \
    curl -fsSL -o /tmp/gost.tar.gz "https://github.com/ginuerzh/gost/releases/download/v${gost_version}/gost_${gost_version}_linux_${arch}.tar.gz" && \
    tar -xzf /tmp/gost.tar.gz -C /usr/local/bin gost && \
    chmod 0755 /usr/local/bin/gost && \
    rm -f /tmp/gost.tar.gz && \
    rm -f /etc/apt/sources.list.d/cloudflare-client.list /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /var/log/* && \
    install -d -m 0755 /var/lib/cloudflare-warp /var/log/cloudflare-warp && \
    (id -u messagebus >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin messagebus)

COPY --chmod=0755 entrypoint.sh /entrypoint.sh
COPY --chmod=0755 healthcheck/ /healthcheck/
COPY LICENSE /licenses/LICENSE

ENV GOST_ARGS="-L :1080" \
    WARP_START_TIMEOUT="30" \
    WARP_CONNECT_TIMEOUT="60" \
    WARP_MODE="" \
    WARP_TUNNEL_PROTOCOL="" \
    WARP_CUSTOM_ENDPOINT="" \
    REGISTER_WHEN_MDM_EXISTS="" \
    WARP_LICENSE_KEY="" \
    BETA_FIX_HOST_CONNECTIVITY="" \
    WARP_ENABLE_NAT="" \
    DEBUG_ENABLE_QLOG="" \
    GOST_AS_ROOT=""

EXPOSE 1080
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 CMD ["/healthcheck/index.sh"]
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/entrypoint.sh"]
