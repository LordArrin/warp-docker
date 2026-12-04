# warp-docker

Headless Cloudflare WARP client plus a GOST HTTP/SOCKS5 proxy in a single
Debian `stable-slim` container - smaller image, a hardened runtime and transport controls for filtered networks.

## What differs from upstream

- Base image `debian:stable-slim` instead of `ubuntu:22.04`.
- Installs `cloudflare-mesh` (headless daemon and CLI, no GUI stack) instead of
  `cloudflare-warp`, which pulls in WebKitGTK and friends.
- No `sudo`, no passwordless root account. `tini` runs as PID 1, `warp-svc` runs
  as root, GOST drops to `nobody` via `setpriv`.
- Readiness polling instead of a fixed `WARP_SLEEP`; the container exits when
  either child process dies, so the restart policy takes over.
- The Cloudflare APT repository and its signing key are removed from the final
  image; documentation, man pages and locales are excluded.
- Healthcheck scripts no longer require `jq`, `ipcalc` or `sudo`.
- New environment variables: `WARP_MODE`, `WARP_TUNNEL_PROTOCOL`,
  `WARP_CUSTOM_ENDPOINT`, `WARP_START_TIMEOUT`, `WARP_CONNECT_TIMEOUT`,
  `GOST_AS_ROOT`. `WARP_SLEEP` is no longer used.

## Quick start

```bash
docker compose up -d
curl --socks5-hostname 127.0.0.1:1080 https://cloudflare.com/cdn-cgi/trace
```

`warp=on` or `warp=plus` in the output means the tunnel works.

Other containers **in the same Compose project** reach the proxy as
`socks5h://warp:1080`. Containers from a different project are on a different
network and cannot resolve the name `warp`.

## Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `GOST_ARGS` | `-L :1080` | GOST listeners. HTTP and SOCKS5 share the port. Credentials: `-L user:pass@:1080` |
| `GOST_AS_ROOT` | empty | Run GOST as root (required for ports below 1024) |
| `WARP_START_TIMEOUT` | `30` | Seconds to wait for `warp-svc` readiness |
| `WARP_CONNECT_TIMEOUT` | `60` | Seconds to wait for the tunnel; expiry is a warning, not a crash |
| `WARP_MODE` | empty | `warp`, `warp+doh`, `doh`, `proxy` |
| `WARP_TUNNEL_PROTOCOL` | empty | `MASQUE` (client default) or `WireGuard` |
| `WARP_CUSTOM_ENDPOINT` | empty | Pin an edge endpoint, `IP:PORT` |
| `WARP_LICENSE_KEY` | empty | WARP+ license key |
| `REGISTER_WHEN_MDM_EXISTS` | empty | Register a consumer account even when `mdm.xml` exists |
| `BETA_FIX_HOST_CONNECTIVITY` | empty | Add host-connectivity fixes to the healthcheck |
| `WARP_ENABLE_NAT` | empty | Act as a NAT gateway, see `docs/nat-gateway.md` |
| `DEBUG_ENABLE_QLOG` | empty | Keep QUIC qlog enabled |

Registration state lives in `./data` (`/var/lib/cloudflare-warp`). Keep it to
avoid re-registering on every recreation.

## Filtered networks

Symptoms: the tunnel reports `Connected`, but throughput is near zero or the
daemon logs `NetworkDegraded` with high upstream loss while downstream loss
stays at zero. That is upstream UDP shaping, not a container problem.

Compare with a working client on the same link:

```bash
warp-cli --accept-tos tunnel stats
```

On Windows, `netstat -an | findstr "162.159"` shows which endpoint and port the
working client actually uses. Reproduce it here:

```yaml
environment:
  WARP_TUNNEL_PROTOCOL: "MASQUE"
  WARP_CUSTOM_ENDPOINT: "162.159.198.2:1701"
```

Consumer MASQUE endpoints accept UDP 443, 500, 1701, 4500, 4443, 8443 and 8095.
The setting persists in `./data`; reset it with:

```bash
docker exec warp warp-cli --accept-tos tunnel endpoint reset
```

Use `socks5h://` (remote DNS) in clients, otherwise CDNs pick nodes for your
local IP and media loads poorly.

## Build

```bash
docker buildx build --platform linux/amd64 -t lordarrin/warp-docker:latest . --load
```

`WARP_PACKAGE=cloudflare-warp` builds the full client with GUI dependencies.

## Security notes

- Publish the proxy on `127.0.0.1` or a LAN IP, never on all interfaces without
  credentials in `GOST_ARGS`.
- `no-new-privileges:true` is enabled by default. The resulting D-Bus warning
  about the setuid helper is harmless: there is no `systemd-resolved` in the
  container and WARP falls back to writing `resolv.conf`.
- `read_only` and `cap_drop: ALL` are available in the reference compose file
  but commented out; validate them against your workload before enabling.

## Documentation

Advanced topics from upstream remain in `docs/`: proxy mode, NAT gateway,
Zero Trust, WARP Connector, Podman, healthchecks and host connectivity.
```

## Описание PR

**Title:** `Rebase image on debian:stable-slim with headless WARP, hardened runtime and transport controls`

**Body:**

```markdown
## Summary

Rebuilds the image on `debian:stable-slim` with the headless `cloudflare-mesh`
package, removes the passwordless-sudo model, adds a proper init and readiness
handling, and exposes transport controls needed on filtered networks.

## Changes

- **Base and package**: `debian:stable-slim` + `cloudflare-mesh` instead of
  `ubuntu:22.04` + `cloudflare-warp`. Drops the WebKitGTK/appindicator GUI stack.
- **Runtime**: `tini` as PID 1, `warp-svc` as root, GOST as `nobody` via
  `setpriv`. No `sudo`, no `warp` user with `NOPASSWD:ALL`.
- **Startup**: readiness polling replaces `WARP_SLEEP`; `wait -n` plus a
  `SIGTERM` trap gives fail-fast behaviour and clean shutdown.
- **Image hygiene**: Cloudflare APT repo and key removed from the final layer,
  doc/man/locale paths excluded, `jq`/`ipcalc`/`lsb-release` no longer installed.
- **Healthcheck**: rewritten without `jq`, `ipcalc` and `sudo`; also fixes
  duplicate nft rules caused by `/32` suffix matching.
- **New env**: `WARP_MODE`, `WARP_TUNNEL_PROTOCOL`, `WARP_CUSTOM_ENDPOINT`,
  `WARP_START_TIMEOUT`, `WARP_CONNECT_TIMEOUT`, `GOST_AS_ROOT`.
- **Compose**: reference stack with commented optional blocks (endpoints,
  credentials, NAT, read-only rootfs, capability dropping) and a loopback-only
  default port binding.

## Breaking changes

- `WARP_SLEEP` is ignored; use `WARP_START_TIMEOUT` / `WARP_CONNECT_TIMEOUT`.
- The `warp` user and `sudo` are gone; use `docker exec -it warp bash`.
- Package flavor switch: Cloudflare does not guarantee registration state
  survives `cloudflare-warp` -> `cloudflare-mesh`. Back up `./data` first.

## Testing

- `docker buildx build --platform linux/amd64 -t lordarrin/warp-docker:latest . --load`
- MASQUE handshake ~67 ms, TLS `P256Kyber768Draft00` / `TLS_AES_256_GCM_SHA384`.
- `warp-cli tunnel stats`: latency 26-27 ms, loss < 1%.
- Throughput inside the container: ~41 MB/s direct, ~40 MB/s through GOST.
- Container health: `healthy`; consumer container in the same project reaches
  `socks5h://warp:1080` successfully.
- `read_only` and `cap_drop: ALL` are shipped commented out and are NOT
  validated yet.