FROM gogost/gost:3.3.3 AS gost

FROM debian:stable-slim

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG WARP_PACKAGE=cloudflare-mesh

RUN printf 'path-exclude=/usr/share/doc/*\npath-exclude=/usr/share/man/*\npath-exclude=/usr/share/info/*\npath-exclude=/usr/share/locale/*\n' > /etc/dpkg/dpkg.cfg.d/99-minimal && \
    apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates curl gpg && \
    curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg && \
    . /etc/os-release && \
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg] https://pkg.cloudflareclient.com/ ${VERSION_CODENAME} main" > /etc/apt/sources.list.d/cloudflare-client.list && \
    apt-get update && \
    apt-get install -y --no-install-recommends "${WARP_PACKAGE}" dbus tini && \
    rm -f /etc/apt/sources.list.d/cloudflare-client.list /usr/share/keyrings/cloudflare-warp-archive-keyring.gpg && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /var/log/* && \
    install -d -m 0755 /var/lib/cloudflare-warp /var/log/cloudflare-warp && \
    (id -u messagebus >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin messagebus)

COPY --from=gost /bin/gost /usr/local/bin/gost
COPY --chmod=0755 entrypoint.sh /entrypoint.sh
COPY --chmod=0755 healthcheck/ /healthcheck/
RUN chmod 0755 /usr/local/bin/gost

ENV GOST_ARGS="-L :1080?udp=true&notls=true" \
    WARP_START_TIMEOUT="30" \
    WARP_CONNECT_TIMEOUT="60" \
    WARP_WATCHDOG_INTERVAL="15" \
    WARP_RECONNECT_AFTER="60" \
    WARP_LICENSE_KEY=""

EXPOSE 1080
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=10s --start-period=90s --retries=3 CMD ["/healthcheck/index.sh"]
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/entrypoint.sh"]
