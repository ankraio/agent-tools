---
name: perf-suite
description: Run a repeatable in-cluster Kubernetes performance suite with kubectl (k6 HTTP load with SLO thresholds against a podinfo target, iperf3 cross-node network throughput, fio and sysbench node benchmark), then report the results against reference numbers. Use when asked to perf-test, benchmark, or load-test a Kubernetes cluster, or to compare clusters, node types or providers.
---

# perf-suite: benchmark a Kubernetes cluster

Everything this skill needs sits in the same directory as this file:

- `run.sh` sequences the whole suite with kubectl and exits non-zero on an SLO
  breach.
- `manifests/00-base.yaml` is the target (podinfo) and the iperf3 server.
- `manifests/10-k6-job.yaml`, `manifests/20-iperf3-client-job.yaml` and
  `manifests/30-node-bench-job.yaml` are the three phases.
- `README.md` holds the design rationale and the reference numbers. Read it
  before reporting.

Always call `run.sh` by its full path in this skill's directory (Claude Code
shows the skill's base directory when it loads the skill). It changes into its
own directory to find `manifests/`, so it works from any working directory.

Without kubectl access to the cluster, apply the same manifests in the same order
through whatever API your platform offers, and read the same log markers out of
the job pods. The rest of this file assumes kubectl.

## Before you run it

1. **Confirm the target.** Run `kubectl config current-context` and make sure it
   is the cluster the user means. If more than one context is plausible, ask.
   The suite puts real load on the nodes and saturates their disks for minutes,
   so do not point it at a cluster serving production traffic unless the user
   asked for exactly that.
2. **Count schedulable workers.** Node-bench runs one pod per node and needs
   `BENCH_NODES` to match that count (the default is 2). Nodes that are cordoned
   or carry a `NoSchedule` taint the pods do not tolerate (usually the control
   plane) do not count:

   ```sh
   kubectl get nodes -o custom-columns='NAME:.metadata.name,UNSCHEDULABLE:.spec.unschedulable,TAINTS:.spec.taints[*].effect'
   ```

   A count that is too high leaves the extra pods Pending until the phase times
   out. A count that is too low silently skips nodes.
3. **One node only?** iperf3 needs two nodes, because the client is required to
   land on a different node than the server. Use `SKIP_NET=1`.

## Run it

```sh
<skill-dir>/run.sh                          # current context, namespace default
NS=perf-test <skill-dir>/run.sh             # own namespace, created if missing
CONTEXT=my-ctx BENCH_NODES=3 <skill-dir>/run.sh
SKIP_K6=1 <skill-dir>/run.sh                # SKIP_K6, SKIP_NET, SKIP_NODE
```

A healthy run takes about 15 minutes plus image pulls (k6 about 10.5, iperf3
about 1.5, node-bench about 3). A failing phase waits out its timeout, so a run
where everything goes wrong takes about 45 minutes. That is longer than a
foreground command is usually allowed, so run it in the background and wait for
it to exit. Do not start a second run, or anything else heavy, on the same
cluster while it runs.

The phases are sequential on purpose. Never run two of them at once, by hand or
by script, because CPU and disk contention corrupts both sets of numbers.

## Read the results

`run.sh` already condenses the output:

- **k6**: total requests, error rate, p95, p99 and median per scenario (smoke,
  baseline, stress, spike) and the list of breached thresholds. The job has
  `backoffLimit: 0` and fails when a threshold is breached, so a "failed" k6 job
  usually means an SLO breach and not a crash. If the breached-thresholds line
  is missing and `run.sh` says there was no summary, the pod died before k6
  finished, which is a harness or resource problem.
- **iperf3**: the client pod's name and the sender and receiver totals in bits
  per second for the forward and reverse direction. The full JSON is in the job
  logs on lines starting `IPERF_FWD_JSON` and `IPERF_REV_JSON` if you need
  retransmits or the CPU use on each side.
- **node-bench**: per node (`BENCH_NODE` names it), `FIO_RESULT` lines with
  bandwidth, IOPS and p99 completion latency for sequential 1M read and write
  and random 4k read and write, `FSYNC_RESULT` lines for 4k writes with an
  fdatasync after each (the etcd-style profile), and sysbench CPU events per
  second and memory MiB/sec. Each fio value is a comma-separated list with one
  entry per section of fio's JSON (read, write, trim). The non-zero entry is the
  result.

The raw k6 summary is one very large JSON line (`K6_SUMMARY_JSON`) in the k6
pod's logs. If you need more than `run.sh` printed, have a subagent parse it
rather than reading it into your own context.

## Report

1. Latency percentiles per scenario and the threshold verdict.
2. Network throughput in both directions, and which side was CPU-bound if the
   JSON shows it.
3. A per-node table of disk, CPU and memory numbers.
4. An explicit anomalies section. Compare against the reference numbers in
   `README.md` and call out nodes that differ from their identical siblings.
5. Say plainly whether any failure is an SLO breach in the cluster or a bug in
   the harness. The two look alike in a red exit code and mean opposite things.

Then give the user the cleanup command `run.sh` printed. Jobs delete themselves
24 hours after finishing. The podinfo and iperf3 deployments stay until removed.

## Known traps

- **podinfo `/delay/{s}` takes integer seconds only.** `/delay/0.2` returns 404,
  which poisons the error-rate SLO while making latency look impossibly good. The
  first version of this suite sent a tenth of its traffic there and failed
  exactly this way.
- **Medians around 0.1 ms with around 10% "errors"** mean some slice of the
  traffic is fast-failing instead of exercising the target. The k6 summary does
  not split errors by endpoint, so call each endpoint the script uses (`GET /`,
  `POST /api/echo`, `GET /status/200`) once from inside the cluster and check
  each returns 2xx before believing the latency.
- **Re-applying over a Job that still exists does not re-run it.** If the
  manifest changed, the apply fails, because a Job's pod template is immutable.
  If it did not change, the apply does nothing, and waiting on the Job returns
  the old run's result at once. `run.sh` deletes the old Job first. If you apply
  by hand, delete it first too.
- **Memory bandwidth can differ by more than 2x between identical workers** on a
  shared cloud host. That is noisy neighbours, not a broken node, but it is worth
  reporting when one node looks slow.
- **Images.** `ghcr.io/stefanprodan/podinfo:6.7.1`, `grafana/k6:1.1.0` and
  `alpine:3.20` are pinned. `networkstatic/iperf3:latest` is not, so pin it by
  digest if you need runs months apart to be comparable. The node-bench pod
  installs fio and sysbench with `apk` at start, so nodes need outbound access to
  the Alpine package mirrors.
