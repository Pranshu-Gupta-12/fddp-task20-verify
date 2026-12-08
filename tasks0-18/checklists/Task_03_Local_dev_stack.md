# Task 3: Local development stack

Rebuilt from `tools/local-dev-stack/README.md`, `docker-compose.yml` and `Makefile`. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T03-01 | `make dev-up` starts Postgres 16, TimescaleDB, Kafka, Redis and MinIO, and all five report healthy | `job:dev-stack-healthy` | Docker | README, docker-compose.yml |
| T03-02 | `make dev-status` shows the five services (run inside the `dev-stack-healthy` step, while the stack is up) | `job:dev-stack-healthy` | Docker | Makefile |
| T03-03 | Every image is pinned to a version (no `:latest`) | `cmd:! (grep -E '^\s*image:' tools/local-dev-stack/docker-compose.yml \| grep -Ev ':[A-Za-z0-9._-]+$')`; `cmd:! grep -qE 'image:.*:latest' tools/local-dev-stack/docker-compose.yml` | — | docker-compose.yml |
| T03-04 | `make dev-down` stops the stack and keeps the five data volumes | `job:dev-stack-down-keeps-volumes` | Docker | Makefile |
| T03-05 | The README's "Verifying the services are healthy" steps work as written | `review` | — | README |
| T03-06 | A client on the host can use Kafka through the published port 9092. **Suspected defect:** port 9092 maps to the in-network listener, which advertises `kafka:9092` (resolvable only inside Docker), and the host listener (29092) is not published | `job:dev-stack-kafka-from-host` | Docker | docker-compose.yml |
| T03-07 | MinIO runs from the local source build of the pinned release (r5): the published `minio/minio` image is no longer distributed, so `minio/Dockerfile` builds `RELEASE.2024-07-16T23-46-41Z` from github.com/minio/minio at commit `3535197f`, and the running server reports that release | `job:dev-stack-minio-version` | Docker | tools/local-dev-stack/minio/Dockerfile |
