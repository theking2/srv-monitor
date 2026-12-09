# systemd

Units and drop-ins that were written by hand. They live in `/etc/systemd/system/`.

| File | Target | Purpose |
|------|--------|---------|
| [`icingadb-redis.service`](icingadb-redis.service) | `/etc/systemd/system/icingadb-redis.service` | Second Redis instance for Icinga DB: `redis-server /etc/redis/redis-icingadb.conf`, user `redis`, port 6380, `Restart=always`. Configuration: [`../icinga/redis/redis-icingadb.conf`](../icinga/redis/redis-icingadb.conf) |
| [`icingadb-redis.service.d/data-dir-owner.conf`](icingadb-redis.service.d/data-dir-owner.conf) | `/etc/systemd/system/icingadb-redis.service.d/data-dir-owner.conf` | `ExecStartPre=+` chowns `/var/lib/icingadb-redis` to `redis:redis` at every start (the package creates it as `icingadb-redis`, which made RDB saves fail with `MISCONF`) |
| [`icingadb.service.d/restart.conf`](icingadb.service.d/restart.conf) | `/etc/systemd/system/icingadb.service.d/restart.conf` | `Restart=on-failure`, `RestartSec=10`, no start limit: the package unit never restarted `icingadb` after a Redis error |
| [`icinga2.service.d/limits.conf`](icinga2.service.d/limits.conf) | `/etc/systemd/system/icinga2.service.d/limits.conf` | `TasksMax=infinity` for Icinga 2 |
