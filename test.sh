#!/bin/sh
# Runs the package's tests against real NATS servers in Docker, with
# coverage: ./test.sh [binx test arguments]
#
# NATS 2.12 by default; 2.10 or 2.11 with NATS_VERSION=2.11 ./test.sh, and
# all three, one after the other, with ./test.sh --all.
#
# The servers (tests/data/*.conf), all on 127.0.0.1:
#   24222  the main server, with JetStream: users binx (binx-secret, also anyone who
#          doesn't log in) and ana (limited to allowed.>), and sys, the
#          system account; monitoring on 24282; WebSocket (ws://) on 24280
#   24225  takes the token montreal-token
#   24226  TLS, either first or after INFO (tests/data's certificates);
#          WebSocket over TLS (wss://) on 24243
#   24227  TLS with client certificates (tests/data/client.pem)
#   24228  the user of tests/data/user.nk logs in by NKey
#   24229  operator mode (JWT): tests/data/user.creds logs in
#   24231, 24232  a two-server cluster
set -eu
cd "$(dirname "$0")"

if [ "${1:-}" = "--all" ]; then
  shift
  for v in 2.10 2.11 2.12; do
    echo "== nats $v"
    NATS_VERSION=$v ./test.sh "$@" || exit 1
  done
  exit 0
fi

case "${NATS_VERSION:-2.12}" in
  2.10 | 2.11 | 2.12) image=nats:${NATS_VERSION:-2.12}-alpine ;;
  *) echo "test.sh: NATS 2.10, 2.11 or 2.12" >&2; exit 2 ;;
esac

net=binx-nats-test
servers="binx-nats-main binx-nats-token binx-nats-tls binx-nats-mtls binx-nats-nkey binx-nats-jwt binx-nats-c1 binx-nats-c2"
stop() {
  for s in $servers; do docker rm -fv "$s" >/dev/null 2>&1 || true; done
  docker network rm "$net" >/dev/null 2>&1 || true
}
stop
docker network create "$net" >/dev/null

start() {
  name=$1 conf=$2
  shift 2
  docker run -d --name "$name" --network "$net" "$@" \
    -v "$PWD/tests/data:/testdata:ro" "$image" -c "/testdata/$conf" >/dev/null
}
start binx-nats-main main.conf -p 127.0.0.1:24222:4222 -p 127.0.0.1:24282:8222 -p 127.0.0.1:24280:8080
start binx-nats-token token.conf -p 127.0.0.1:24225:4222
start binx-nats-tls tls.conf -p 127.0.0.1:24226:4222 -p 127.0.0.1:24243:8443
start binx-nats-mtls mtls.conf -p 127.0.0.1:24227:4222
start binx-nats-nkey nkey.conf -p 127.0.0.1:24228:4222
start binx-nats-jwt jwt.conf -p 127.0.0.1:24229:4222
start binx-nats-c1 cluster1.conf -p 127.0.0.1:24231:4222
start binx-nats-c2 cluster2.conf -p 127.0.0.1:24232:4222

# KEEP=1 leaves the servers running afterwards, to run single test files.
if [ -z "${KEEP:-}" ]; then
  trap stop EXIT
fi

# Ready when every server answers, and the cluster's two servers see each other.
tries=0
until curl -fs http://127.0.0.1:24282/healthz >/dev/null 2>&1 &&
  for p in 24225 24226 24227 24228 24229 24231 24232 24280 24243; do nc -z 127.0.0.1 $p 2>/dev/null || exit 1; done &&
  docker logs binx-nats-c1 2>&1 | grep -q "Route connection created"; do
  tries=$((tries + 1))
  if [ "$tries" -gt 60 ]; then
    echo "test.sh: the NATS servers didn't start" >&2
    for s in $servers; do docker logs "$s" 2>&1 | tail -5 >&2; done
    exit 1
  fi
  sleep 1
done

binx test --coverage --min 100 "$@"
cd examples && binx run orders.bx
