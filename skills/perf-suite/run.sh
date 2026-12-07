#!/usr/bin/env bash
# perf-suite runner. Deploys the target workloads and runs the three
# benchmark phases SEQUENTIALLY (so they don't contaminate each other),
# then prints a combined summary extracted from the job logs.
#
# Usage:
#   ./run.sh                          # current kubectl context, ns=default
#   NS=perf-test ./run.sh             # other namespace (created if missing)
#   CONTEXT=my-ctx ./run.sh           # explicit kubectl context
#   BENCH_NODES=3 ./run.sh            # node-bench width, see below
#   SKIP_K6=1 ./run.sh                # skip individual phases
#   SKIP_NET=1 SKIP_NODE=1 ./run.sh
#
# Notes:
# - k6 exits non-zero when an SLO threshold is breached, and the run.sh
#   exit code mirrors that so CI can gate on it.
# - node-bench runs one pod per worker, so BENCH_NODES must equal the
#   schedulable worker count (default 2). Set it too high and the extra
#   pods sit Pending until the phase times out.
# - iperf3 needs at least two schedulable nodes, because the client is
#   required to land on a different node than the server. On a single
#   node cluster use SKIP_NET=1.
# - Needs kubectl and python3 on the machine running it.

set -euo pipefail
cd "$(dirname "$0")"

NS="${NS:-default}"
BENCH_NODES="${BENCH_NODES:-2}"
case "$NS" in
  ''|*[!a-z0-9-]*) echo "NS must be a valid namespace name, got '$NS'" >&2; exit 2 ;;
esac
case "$BENCH_NODES" in
  ''|*[!0-9]*|0) echo "BENCH_NODES must be a positive integer, got '$BENCH_NODES'" >&2; exit 2 ;;
esac

KUBECTL=(kubectl)
[ -n "${CONTEXT:-}" ] && KUBECTL+=(--context "$CONTEXT")
KUBECTL+=(-n "$NS")

render() { # retarget a manifest at $NS and size node-bench to $BENCH_NODES
  sed -e "s/namespace: default/namespace: $NS/g" \
      -e "s/\.default\.svc/.$NS.svc/g" \
      -e "s/^  completions: [0-9][0-9]*\$/  completions: $BENCH_NODES/" \
      -e "s/^  parallelism: [0-9][0-9]*\$/  parallelism: $BENCH_NODES/" \
      "$1"
}

log() { printf '\n\033[1m== %s ==\033[0m\n' "$*"; }

wait_job() { # wait_job <job> <timeout-seconds>; returns job's success
  "${KUBECTL[@]}" wait --for=condition=complete "job/$1" --timeout="$2s" 2>/dev/null && return 0
  # complete didn't land: report failure state but don't hang
  "${KUBECTL[@]}" get job "$1" -o wide || true
  return 1
}

if [ "$NS" != "default" ]; then
  "${KUBECTL[@]}" get ns "$NS" >/dev/null 2>&1 || kubectl ${CONTEXT:+--context "$CONTEXT"} create ns "$NS"
fi

log "Deploy target workloads (podinfo + iperf3-server)"
render manifests/00-base.yaml | "${KUBECTL[@]}" apply -f -
"${KUBECTL[@]}" rollout status deploy/podinfo --timeout=180s
"${KUBECTL[@]}" rollout status deploy/iperf3-server --timeout=180s

overall_rc=0

if [ -z "${SKIP_K6:-}" ]; then
  log "Phase 1/3: k6 load test (~10.5 min: smoke, baseline, stress, spike)"
  "${KUBECTL[@]}" delete job k6-loadtest --ignore-not-found
  render manifests/10-k6-job.yaml | "${KUBECTL[@]}" apply -f -
  if wait_job k6-loadtest 900; then
    echo "k6: all SLO thresholds PASSED"
  else
    echo "k6: FAILED (SLO threshold breach or runtime error, see summary below)"
    overall_rc=1
  fi
  log "k6 summary (thresholds + latency percentiles)"
  # || at the end: a k6 pod that died before handleSummary has no summary
  # line; without the guard, grep's rc=1 + pipefail would abort the whole
  # run here and silently skip phases 2 and 3.
  "${KUBECTL[@]}" logs job/k6-loadtest --tail=-1 \
    | grep -m1 '^K6_SUMMARY_JSON ' | sed 's/^K6_SUMMARY_JSON //' \
    | python3 -c '
import json,sys
d=json.load(sys.stdin); m=d["metrics"]
def t(name):
    v=m.get(name,{}).get("values",{})
    return f'"'"'p95={v.get("p(95)",0):8.2f}ms p99={v.get("p(99)",0):8.2f}ms med={v.get("med",0):7.2f}ms'"'"'
print(f"requests: {m['"'"'http_reqs'"'"']['"'"'values'"'"']['"'"'count'"'"']:,} total, {m['"'"'http_reqs'"'"']['"'"'values'"'"']['"'"'rate'"'"']:.0f}/s avg")
print(f"error rate: {m['"'"'http_req_failed'"'"']['"'"'values'"'"']['"'"'rate'"'"']*100:.3f}%")
for s in ("smoke","baseline","stress","spike"):
    print(f"  {s:9s} {t(f'"'"'http_req_duration{{scenario:{s}}}'"'"')}")
fails=[k for k,v in m.items() for tn,tv in (v.get("thresholds") or {}).items() if not tv.get("ok")]
print("breached thresholds:", ", ".join(fails) if fails else "none")
' || echo "k6: no K6_SUMMARY_JSON line in logs (pod crashed before handleSummary?)"
fi

if [ -z "${SKIP_NET:-}" ]; then
  log "Phase 2/3: iperf3 cross-node network throughput (~1.5 min)"
  "${KUBECTL[@]}" delete job iperf3-client --ignore-not-found
  render manifests/20-iperf3-client-job.yaml | "${KUBECTL[@]}" apply -f -
  wait_job iperf3-client 300 || overall_rc=1
  "${KUBECTL[@]}" logs job/iperf3-client --tail=-1 | grep -Ev '^IPERF_(FWD|REV)_JSON' || true
fi

if [ -z "${SKIP_NODE:-}" ]; then
  log "Phase 3/3: node benchmark, fio disk + sysbench CPU/mem on $BENCH_NODES node(s) (~3 min)"
  "${KUBECTL[@]}" delete job node-bench --ignore-not-found
  render manifests/30-node-bench-job.yaml | "${KUBECTL[@]}" apply -f -
  wait_job node-bench 900 || overall_rc=1
  for pod in $("${KUBECTL[@]}" get pods -l app.kubernetes.io/name=node-bench -o name); do
    echo "--- $pod"
    "${KUBECTL[@]}" logs "$pod" --tail=-1 | grep -E 'BENCH_NODE|FIO_RESULT|FSYNC_RESULT|events per second|MiB/sec|MiB transferred' || true
  done
fi

log "Done (exit $overall_rc)"
echo "Jobs delete themselves 24h after finishing. To remove everything now:"
echo "  ${KUBECTL[*]} delete deploy,svc,pdb,job,configmap -l app.kubernetes.io/part-of=perf-suite"
exit "$overall_rc"
