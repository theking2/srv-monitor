# Containers

Docker 29.9.3 with the compose plugin. Portainer CE manages the stacks. Portainer keeps the stack files in its data volume: `/var/lib/docker/volumes/portainer_data/_data/compose/<id>/` on the host, `/data/compose/<id>/` inside Portainer.

## Stacks

| Stack | Id | Container | Image | State | Notes |
|-------|----|-----------|-------|-------|-------|
| `ipa-ocr` | 3 | `ipa-ocr` | `ipa-ocr:3` (local build) | up, healthy | no network, 2 GB memory limit, OCR loop |
| | | `ipa-log` | `ipa-ocr:3` | up | no network, tails `/logs/ocr.log` read-only |
| | | `ipa-sync` | `rclone/rclone:latest` | up | every 600 s: PDFs from a Dropbox folder to `/data`, `*-OCR.pdf` results back |
| `performance` | 2 | `openpacketloss` | `openpacketloss/openpacketloss-server:latest` | `Created`, never started | port 9000 is taken by `step-ca`, see [open issues](https://github.com/theking2/srv-monitor/issues) |
| `lj-worker` | 1 | `lj-worker` | `lj-worker:latest` (built by Portainer from a Git repository) | up, healthy | verification worker, no published ports, runs read-only with all capabilities dropped |
| `mesh-central` | 6 | `mesh-central-meshcentral-1` | `ghcr.io/ylianst/meshcentral:latest` (1.3.2) | up | MeshCentral at `https://mesh.kingma.ch` through NPM, data in MongoDB; see [MeshCentral and MongoDB](#meshcentral-and-mongodb) |
| `mongodb` | 7 | `mongodb-mongo-1` | `mongo:9` (9.0.8) | up, healthy | database for MeshCentral, port 27017 not published |
| | | `mongodb-mongo-express-1` | `mongo-express:1` (1.0.2) | up | web UI at `https://mongo.kingma` (LAN) through NPM, port 8082, basic auth |

Compose files: [`ipa-ocr/docker-compose.yml`](ipa-ocr/docker-compose.yml), [`performance/docker-compose.yml`](performance/docker-compose.yml), [`mesh-central/docker-compose.yml`](mesh-central/docker-compose.yml), [`mongodb/docker-compose.yml`](mongodb/docker-compose.yml). The last two have an `.env.example` next to them with the Portainer stack variables, without values. The `lj-worker` stack is deployed from Git through Portainer and is not mirrored here. The Dockerfile of the image `ipa-ocr:3` is not on this host.

`ipa-ocr` uses these directories on the host (all three are bind mounts):

| Host path | In container | Used by |
|-----------|--------------|---------|
| `/srv/ipa-ocr/data` | `/data` | `ipa-ocr`, `ipa-sync` |
| `/srv/ipa-ocr/logs` | `/logs` | `ipa-ocr`, `ipa-sync`, `ipa-log` (read-only) |
| `/srv/ipa-ocr/rclone` | `/config` | `ipa-sync` (rclone configuration, not documented here) |

Memory limits are enforced since 2026-11-28 (`cgroup_enable=memory` in `/boot/firmware/cmdline.txt`). A container created before that keeps a limit of 0 until it is recreated: done for `graphite` and `ipa-ocr`. `lj-worker` got its limit with `docker update --memory 512m --memory-swap 1g lj-worker`, because "Update the stack" in Portainer leaves a container with an unchanged compose file as it is.

## MeshCentral and MongoDB

Two Portainer stacks: `mongodb` (stack 7) runs the database, `mesh-central` (stack 6) uses it. Set up on 2026-12-03.

### Stack variables live in Portainer

Portainer keeps a stack's environment variables in its database (`portainer.db`). On every deploy it writes them to `stack.env` next to `docker-compose.yml` and runs `docker compose` with them. `stack.env` is output: an edit there is overwritten by the next "Update the stack". Change variables in Portainer (Stacks > stack > Editor > Environment variables, "Advanced mode" takes `.env` text). Both directories are `root`-only (`drwx------`): use `sudo` to read them, at `/var/lib/docker/volumes/portainer_data/_data/compose/<id>/` on the host (the compose labels give `/data/compose/<id>`, the path inside Portainer).

### `mongodb` (stack 7)

- `mongo` is not published. Other stacks reach it as `mongo:27017` on the network `mongodb_default`.
- Data in the named volumes `mongodb_mongo-data` and `mongodb_mongo-config`. `MONGO_INITDB_ROOT_*` only applies on the first start, with an empty `mongo-data`; changing them later has no effect.
- A healthcheck (`mongosh` ping) gates mongo-express (`depends_on: condition: service_healthy`).
- mongo-express connects with `ME_CONFIG_MONGODB_URL=mongodb://root:<pw>@mongo:27017/?authSource=admin`. The host must be the service name `mongo`: `localhost` is the mongo-express container itself, it gives up after 10 tries, `restart: always` loops it, and NPM shows 502. User and password must be URL-encoded, mongo-express does not encode them.
- Basic auth is switched on with `ME_CONFIG_BASICAUTH`. `ME_CONFIG_BASICAUTH_ENABLED` (found in some examples) is not read by mongo-express 1.0.2.
- Variables: [`mongodb/.env.example`](mongodb/.env.example). All seven are used by the compose file.
- NPM proxy host `mongo.kingma` → `http://192.168.111.22:8082`, LAN only.

Database user for MeshCentral, created with the root account:

```
db.getSiblingDB("meshcentral").createUser({user: "meshcentral", pwd: "<pw>", roles: [{role: "readWrite", db: "meshcentral"}]})
```

### `mesh-central` (stack 6)

- Joins `mongodb_default` as an external network and connects with `MONGO_URL=mongodb://meshcentral:<pw>@mongo:27017/meshcentral`. `MONGO_URL` is the only Portainer variable ([`mesh-central/.env.example`](mesh-central/.env.example)); all other settings are in the compose file. Variables in Portainer other than `MONGO_URL` have no effect.
- If the `mongodb` stack is removed (`docker compose down`), `mongodb_default` goes with it and `mesh-central` must be redeployed after it.
- `DYNAMIC_CONFIG=true`: the image's entrypoint rewrites `config.json` (volume `mesh-central_meshcentral-data`) from the environment on every start. With `false`, as on the first deploy, `config.json` stays the template (`myserver.mydomain.com`, `_mongoDb` commented out, `NewAccounts: true`) and all `USE_*`/`MONGO_*` variables are ignored.
- TLS ends at NPM. `TLS_OFFLOAD=192.168.111.11,192.168.0.11` (NPM on srv-nas-pi, LAN and DMZ) makes MeshCentral serve plain HTTP on 443 in the container, published as `8083`, and trust `X-Forwarded-*` from those addresses. `TRUSTED_PROXY` stays empty: the entrypoint passes it to `jq --argjson`, a bare IP breaks it.
- `REVERSE_PROXY=https://mesh.kingma.ch` with `REVERSE_PROXY_TLS_PORT=443` becomes `certUrl`. At startup MeshCentral fetches the certificate NPM serves there and agents pin it. `extra_hosts` points `mesh.kingma.ch` at `192.168.111.11` in the container, so this does not depend on public DNS. After NPM renews or replaces the certificate, restart the container; the log must show `Loaded web certificate from "https://mesh.kingma.ch:443"`.
- `HOSTNAME=mesh.kingma.ch` is the name in the agent installers. MeshCentral regenerates its own certificates when the name changes.
- `ALLOW_NEW_ACCOUNTS=false`. While no user exists, the first account can still be created and becomes site admin.
- NPM proxy host `mesh.kingma.ch` → `http://192.168.111.22:8083`, Websockets on, Let's Encrypt certificate, no access list (agents connect from outside). Advanced: `proxy_read_timeout 330s; proxy_send_timeout 330s;` (agents idle up to `AgentPong` 300 s).

### DNS

`mesh.kingma.ch` is an A record for the office line (`178.39.69.163`) at Metanet. `kingma.ch` has a wildcard (`*.kingma.ch` → `80.74.152.70`, Metanet webhosting, certificate `*.metanet.ch`): every name resolves, also ones that do not exist yet. A lookup before the record exists caches the wildcard answer, on net-ns (dnsmasq, `max-cache-ttl=3600`) for its TTL of 1440 s; clients see TTL 300 (`max-ttl`). Check a new record at the source (`dig +short <name> @ns1.cicero.metanet.ch`). The public name is deliberately not in `/etc/hosts.base` on net-ns.

## Compose stack outside Portainer

| Stack | Directory | Container | Image | Ports | Notes |
|-------|-----------|-----------|-------|-------|-------|
| `graphite` | `/srv/graphite` | `graphite` | `graphiteapp/graphite-statsd:latest` | `127.0.0.1:2003` (carbon), `127.0.0.1:8080` (graphite-web) | Icinga performance data, see [`graphite/`](graphite); started with `docker compose up -d`, shown in Portainer as a limited stack |

`/srv/graphite` holds `conf` (written by the image on first start; [`storage-schemas.conf`](graphite/storage-schemas.conf) and [`storage-aggregation.conf`](graphite/storage-aggregation.conf) replaced), `storage` (whisper files) and `statsd` (unused). The image also runs statsd; its ports are not published.

## Standalone containers

Both were started without a compose file, the original command is not recorded. The values below are read from `docker inspect`.

| | `portainer` | `step-ca` |
|---|-------------|-----------|
| Image | `portainer/portainer-ce:latest` | `smallstep/step-ca:latest` |
| Restart policy | `always` | `unless-stopped` (changed 2026-11-10, was `no`) |
| State on 2026-11-10 | up | up (Smallstep CA 0.30.2), started again after it had exited on the reboot |
| Ports | 8000/tcp, 9443/tcp | 9000/tcp |
| Volumes | `portainer_data` on `/data`, `/var/run/docker.sock` | `step-ca` on `/home/step` |
| Environment | | `DOCKER_STEPCA_INIT_NAME=kingma`, `DOCKER_STEPCA_INIT_DNS_NAMES=ca.kingma`, `DOCKER_STEPCA_INIT_REMOTE_MANAGEMENT=true` |

## Networks

| Name | Subnet | Bridge | State |
|------|--------|--------|-------|
| `bridge` | 172.17.0.0/16 | `docker0` | up (`portainer`, `step-ca`) |
| `lj-worker_net` | 172.18.0.0/16 | `br-1135c8f679b1` | up |
| `performance_default` | 172.19.0.0/16 | `br-f3385ecff2b3` | no carrier |
| `ipa-ocr_default` | 172.20.0.0/16 | `br-c6c9cc83d61b` | up |
| `mesh-central_default` | 172.22.0.0/16 | `br-c4491d187456` | up |
| `mongodb_default` | 172.23.0.0/16 | `br-04a65b98a5ff` | up (`mongo`, `mongo-express`, `meshcentral`) |

## Volumes

`lj-worker_data`, `portainer_data`, `step-ca`, `mongodb_mongo-data`, `mongodb_mongo-config`, `mesh-central_meshcentral-data`, `mesh-central_meshcentral-files`, `mesh-central_meshcentral-web`, `mesh-central_meshcentral-backups`.
