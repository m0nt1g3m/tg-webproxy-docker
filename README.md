# Telegram WEB Proxy Behind EdgeProxy

This Docker project builds the official [`telegramdesktop/tproxy-server`](https://github.com/telegramdesktop/tproxy-server) and official Telegram MTProxy from pinned upstream revisions. It is not a ready-made public website or a standalone HTTPS proxy: you need your own website, domain, proxy secret, and an existing EdgeProxy instance.

## Architecture

```text
Internet :80/:443
      |
   EdgeProxy (TLS, public domain)
      | HTTP -> 127.0.0.1:18080 on the Docker host
   socat bridge :18080 -> 127.0.0.1:8080
      | relay and MTProxy share a network namespace
   tproxy-server :8080 -> 127.0.0.1:2398 -> official MTProxy
```

The upstream relay only accepts numeric loopback addresses for its listeners and MTProxy backend. The `relay` and `mtproxy` containers therefore share a network namespace, and the relay connects to the backend at exactly `127.0.0.1:2398`. The separate `edgeproxy-bridge` forwards traffic to the loopback relay port. Compose publishes that bridge on the Docker host as `127.0.0.1:18080` only. This project does not bind host ports 80 or 443, and MTProxy port 2398 is not published externally.

Both upstream source archives are pinned to specific revisions and verified by SHA-256. The image targets `linux/amd64`, matching the official MTProxy build requirements.

## Prerequisites and setup

1. Point a DNS `A` record, such as `proxy.example.com`, to the server's public IPv4 address. Do not add an `AAAA` record unless public IPv6 connectivity to the server is working.
2. Prepare your own site with an `index.html` at `site/index.html`. Avoid using the same stock page across public proxies.
3. Create the data directories and copy the example configuration files:

   ```sh
   mkdir -p secrets site state
   cp .env.example .env
   cp config.example.json config.json
   cp profiles.example.json secrets/profiles.json
   ```

4. Generate a client proxy secret:

   ```sh
   openssl rand -hex 16
   ```

   Put the same value in `MTPROXY_SECRET` in `.env` and in the `secret` field of `secrets/profiles.json`. Set `MTPROXY_PUBLIC_IP` to the actual public IPv4 address that the Docker host uses for outbound internet traffic. You can check it on the host with `curl -4 https://api.ipify.org`. The example leaves this value empty on purpose; the container will not start until it is configured. Set `public_hostname` in `config.json` to your lowercase ASCII/IDNA domain. Do not publish `.env`, `secrets/`, or the contents of `state/`.
5. Download the official MTProxy secret and routing configuration:

   ```sh
   curl --fail --location https://core.telegram.org/getProxySecret \
     --output secrets/proxy-secret
   curl --fail --location https://core.telegram.org/getProxyConfig \
     --output secrets/proxy-multi.conf
   ```

6. Set ownership and file permissions. These commands are for a typical Linux Docker host; UID `10001` is the relay user and UID `10002` is the MTProxy user:

   ```sh
   sudo chown 10001:10001 secrets/profiles.json
   sudo chmod 0400 secrets/profiles.json
   sudo chown 10002:10002 secrets/proxy-secret secrets/proxy-multi.conf
   sudo chmod 0400 secrets/proxy-secret secrets/proxy-multi.conf
   sudo chown 10001:10001 state
   umask 077
   openssl rand -out state/token.key 32
   sudo chown 10001:10001 state/token.key
   chmod 0400 state/token.key
   ```

   Create the token key once and keep it in `state/` with your backups. Do not remove the directory or regenerate the key during routine updates; changing it invalidates active relay tokens.

7. Add your real website files to `site/`. The relay requires `site/index.html` and mounts this directory read-only.

## Build and start

```sh
docker compose config -q
docker compose build
docker compose up -d
docker compose ps
```

The build downloads the pinned upstream revisions. An ARM machine needs `linux/amd64` emulation support; the production host should meet the upstream x86_64 requirement.

Check the site from the Docker host:

```sh
curl --fail --show-error http://127.0.0.1:18080/
```

Relay admin/health port 8081 and MTProxy ports 2398/8888 are not published on the host. Only ports 80/443 should be reachable externally through EdgeProxy.

## Configure EdgeProxy

- Point the domain's DNS to the EdgeProxy server. EdgeProxy remains the only service listening on public ports 80/443 and terminates TLS for `proxy.example.com`.
- Add `proxy.example.com` to EdgeProxy and route **all paths and methods** for this hostname to the HTTP upstream `127.0.0.1:18080` on the Docker host. This is the host address, not a Docker service DNS name. If EdgeProxy runs in a container, use its configured host-loopback relay to reach the host's `127.0.0.1:18080`.
- Forward the original `Host` header and exactly one valid IP address in `X-Forwarded-For`. Do not send a comma-separated list. The relay must be the only backend for this hostname; do not route static paths around it.
- Do not log raw URIs, query strings, authorization headers, or request bodies on the relay route. Do not point EdgeProxy at MTProxy port 2398 or relay admin port 8081.
- Keep the domain's normal HTTPS handling in EdgeProxy. This project does not run Caddy or modify EdgeProxy configuration.

## Verification and operational notes

MTProxy in Docker is usually behind NAT. `run-mtproxy` discovers the container's IPv4 address and passes `--nat-info <container-ip>:<MTPROXY_PUBLIC_IP>`. In the pinned MTProxy source, `--nat-info` maps the local IPv4 address to the address visible to Telegram middle-ends; it does not discover the public address automatically. The `client_ip` passed to the RPC crypto setup must be nonzero. If `MTPROXY_PUBLIC_IP=0.0.0.0`, the mapping translates `172.18.0.2` to zero and MTProxy aborts with an `assert(client_ip)` failure. The entrypoint now rejects non-public IPv4 values before starting MTProxy and prints the non-secret mapping as `MTProxy NAT mapping: <container-ip> -> <public-ip>`.

For an existing deployment, check only `MTPROXY_PUBLIC_IP` in `.env` and set it to the actual public IPv4 used by the host for outbound traffic; you do not need to change any secrets. Rebuild the image with the updated entrypoint and recreate the services:

```sh
docker compose build
docker compose up -d --force-recreate
```

Do not set `MTPROXY_PUBLIC_IP` to the container address `172.18.0.2`, `0.0.0.0`, the sample/documentation address, or a hostname.

After startup, verify the site, TLS certificate, and WEB proxy from an external network using a compatible Telegram client. External connections to ports 2398, 8080, and 8081 should be blocked. In the client, use the 32-character lowercase hexadecimal secret and the hostname `proxy.example.com` without `https://` or a port.

This project does not run the upstream `deploy/install.sh`: that installer configures systemd/Caddy and replaces the active Caddyfile, which is not compatible with an existing EdgeProxy setup.
