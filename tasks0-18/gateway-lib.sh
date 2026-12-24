# gateway-lib.sh: shared by gateway-e2e.sh and e2e-chain.sh (Task 23, API Gateway). Source it.
# Runs the real gateway: the auth service (apps/api-gateway), the pinned Envoy image with
# apps/api-gateway/envoy/envoy.yaml (only the listener address and the cluster endpoints are
# rewritten for the harness's loopback ports; gw_render_envoy proves nothing else changed),
# a throw-away OIDC issuer (tools/oidcstub, harness only) and a static file server for the
# dashboard route (tools/staticsrv, harness only; Task 24). Passwords are the repository's
# *_local_only placeholders for throw-away containers.
ENVOY_IMAGE="envoyproxy/envoy:v1.39.6@sha256:1fde8efee875e4e4f6a39a90fe49d9338e1caacce5762034ef9fb4bbb9ad6aed"
GW_HARNESS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

gw_build() {  # gw_build <repo> <bin-dir>
  mkdir -p "$2" &&
  (cd "$1/apps/api-gateway" && go build -o "$2/api-gateway" .) &&
  (cd "$GW_HARNESS/tools/oidcstub" && go build -o "$2/oidcstub" main.go) &&
  (cd "$GW_HARNESS/tools/staticsrv" && go build -o "$2/staticsrv" main.go)
}

gw_render_envoy() {  # gw_render_envoy <repo> <python> <out.json> <listen-port> <auth-port> [cluster=port ...]
  local repo="$1" py="$2"; shift 2
  "$py" -I - "$repo/apps/api-gateway/envoy/envoy.yaml" "$@" <<'PYEOF'
import copy, json, sys, yaml
src, out, listen, auth = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
ports = dict(a.split('=', 1) for a in sys.argv[5:])
orig = yaml.safe_load(open(src, encoding='utf-8'))
cfg = copy.deepcopy(orig)
sr = cfg['static_resources']
sr['listeners'][0]['address']['socket_address'] = {'address': '127.0.0.1', 'port_value': listen}
for c in sr['clusters']:
    sa = c['load_assignment']['endpoints'][0]['lb_endpoints'][0]['endpoint']['address']['socket_address']
    port = auth if c['name'] == 'auth_service' else int(ports.pop(c['name'], 1))  # 1: not started here
    sa.update(address='127.0.0.1', port_value=port)
assert not ports, f'unknown clusters: {sorted(ports)}'
def without_addresses(d):
    d = copy.deepcopy(d)
    d['static_resources']['listeners'][0]['address'] = None
    for c in d['static_resources']['clusters']:
        c['load_assignment']['endpoints'][0]['lb_endpoints'][0]['endpoint']['address'] = None
    return d
assert without_addresses(orig) == without_addresses(cfg), 'only addresses may change'
json.dump(cfg, open(out, 'w', encoding='utf-8'), indent=1)
print(f'envoy config rendered from envoy.yaml: listener 127.0.0.1:{listen}, auth 127.0.0.1:{auth}; nothing else changed')
PYEOF
}

gw_start_envoy() {  # gw_start_envoy <container-name> <config.json> [docker run arguments...]
  local name="$1" cfg="$2"; shift 2
  docker rm -f "$name" >/dev/null 2>&1 || true
  chmod 644 "$cfg"
  docker run --rm --network host "$@" -v "$cfg:/etc/envoy/gw.json:ro" "$ENVOY_IMAGE" envoy --mode validate -c /etc/envoy/gw.json || return 1
  docker run -d --name "$name" --network host "$@" -v "$cfg:/etc/envoy/gw.json:ro" "$ENVOY_IMAGE" \
    envoy -c /etc/envoy/gw.json --log-level warn >/dev/null
}

gw_auth_env() {  # common environment of the auth service: gw_auth_env <port> <issuer-url> <client-id>
  echo "PORT=$1" "POSTGRES_USER=fddp_gateway" "POSTGRES_PASSWORD=fddp_gateway_local_only" "POSTGRES_HOST=localhost" \
       "POSTGRES_PORT=5432" "POSTGRES_DB=fddp" "REDIS_ADDR=localhost:6379" "REDIS_PASSWORD=fddp_dev_local_only" \
       "OIDC_ISSUER_URL=$2" "OIDC_CLIENT_ID=$3"
  # Task 25: the run's assertion key (run-acceptance.sh), so the gateway signs tenant assertions.
  [ -n "${TEST_ASSERTION_KEY:-}" ] && echo "ASSERTION_KEYS=$TEST_ASSERTION_KEY"
  return 0
}

gw_status() {  # gw_status <url> [curl args...]: the HTTP status only
  local u="$1"; shift
  curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@" "$u"
}
