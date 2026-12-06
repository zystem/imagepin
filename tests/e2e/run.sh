#!/usr/bin/env bash
# Runs the real binary against fake_cluster.py: real HTTP, real /metrics.
# Needs build/imagepin (nimble buildPinner), python3 and curl.
# Ports are below 32768, the start of the kernel's own range.
set -euo pipefail
cd "$(dirname "$0")/../.."
FAKE_PORT=${FAKE_PORT:-18080}
METRICS_PORT=${METRICS_PORT:-18090}
for port in "$FAKE_PORT" "$METRICS_PORT"; do
  if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
    echo "port $port is in use: stop what holds it (a stray build/imagepin?) or set FAKE_PORT and METRICS_PORT" >&2
    exit 2
  fi
done
work=$(mktemp -d)
# SIGKILL: darkhttpd inside promlite takes SIGTERM on a thread that is not the one
# that waits in select(), so the process stops only when the next request arrives.
# The processes are disowned, so that bash does not print "Killed" (in the
# language of the machine) into the output that the README shows.
trap 'kill -9 "${fake_pid:-}" "${imagepin_pid:-}" 2>/dev/null || true; rm -rf "$work"' EXIT

python3 tests/e2e/fake_cluster.py "$FAKE_PORT" &
fake_pid=$!
disown
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$FAKE_PORT/_state" >/dev/null && break; sleep 0.1; done

CLUSTER_NAME=e2e \
KUBE_API_URL="http://127.0.0.1:$FAKE_PORT" \
HARBOR_API_URL="http://127.0.0.1:$FAKE_PORT/api/v2.0" \
HARBOR_REGISTRY_HOSTS="harbor.test" \
EXPORTER_PORT=$METRICS_PORT BIND_ADDRESS=127.0.0.1 \
PROM_LITE_DATA_DIR="$work" REFRESH_INTERVAL_SECONDS=1 \
UNPIN_AFTER_SECONDS=1 SWEEP_INTERVAL_SECONDS=1 \
build/imagepin > "$work/log" 2>&1 &
imagepin_pid=$!
disown

for _ in $(seq 100); do
  # not "$work/metrics": that file is the one that imagepin writes and serves
  curl -fs "http://127.0.0.1:$METRICS_PORT/metrics" > "$work/scraped.txt" 2>/dev/null \
    && grep -Eq '^imagepin_cycles_total ([3-9]|[1-9][0-9]+)' "$work/scraped.txt" && break
  sleep 0.2
done
kill -0 "$imagepin_pid" 2>/dev/null || { echo "imagepin exited:" >&2; cat "$work/log" >&2; exit 1; }
curl -fs "http://127.0.0.1:$FAKE_PORT/_state" > "$work/state.json"
cp "$work/scraped.txt" "${METRICS_OUT:-/dev/null}" 2>/dev/null || true
cp "$work/state.json" "${STATE_OUT:-/dev/null}" 2>/dev/null || true
cp "$work/log" "${LOG_OUT:-/dev/null}" 2>/dev/null || true
python3 - "$work/state.json" "$work/scraped.txt" <<'PY'
import json, re, sys
state = json.load(open(sys.argv[1]))
metrics = open(sys.argv[2]).read()
def tags(key, n): return [a["tags"] for a in state[key] if a["digest"].startswith("sha256:%04x" % n)][0]
pins = lambda key, n: [t for t in tags(key, n) if t.startswith("imagepin-e2e-")]
def metric(name, labels=""):
    m = re.search(r"^%s%s (\S+)$" % (name, re.escape(labels)), metrics, re.M)
    return float(m.group(1)) if m else None
checks = [
    ("Pod image is pinned", len(pins("team/web", 1)) == 1),
    ("CronJob image is pinned", len(pins("team/job", 2)) == 1),
    ("scaled-to-zero Deployment image is pinned", len(pins("team/idle", 3)) == 1),
    ("pin of an unused image is removed after the grace time", len(pins("team/old", 4)) == 0),
    ("the original tags are kept", "1.0" in tags("team/web", 1) and "1" in tags("team/old", 4)),
    ("a foreign image is counted, not pinned", metric("imagepin_images_foreign") == 1),
    ("three pins", metric("imagepin_images_pinned") == 3),
    ("pins created once, not every cycle", metric("imagepin_pins_created_total") == 3),
    ("one pin removed", metric("imagepin_pins_removed_total") == 1),
    ("nothing is missing", metric("imagepin_images_missing") == 0),
    ("all sources up", all(float(v) == 1 for v in re.findall(r"^imagepin_source_up\{[^}]*\} (\S+)$", metrics, re.M))),
    ("a success was recorded", (metric("imagepin_last_success_timestamp_seconds") or 0) > 0),
]
bad = [name for name, ok in checks if not ok]
for name, ok in checks: print(("ok   " if ok else "FAIL ") + name)
sys.exit(1 if bad else 0)
PY
