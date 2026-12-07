# perf-suite

A repeatable, in-cluster performance suite for any Kubernetes cluster, packaged
as a Claude Code skill. It also works without Claude: `run.sh` is a plain bash
script that needs only kubectl and python3.

Three phases run one after the other, entirely inside the cluster, and the
results come out of the job logs. Nothing is installed on the cluster beyond the
workloads in `manifests/`, and nothing needs artifact storage.

| Phase | What | Tool | Duration |
| --- | --- | --- | --- |
| 1 | HTTP load against a podinfo target. Smoke, then a baseline of 50 rps (open model), a stress ramp to 300 rps and a spike to 400 rps, with SLO thresholds on p95 and p99 latency and under 1% errors. | Grafana k6 (Job) | about 10.5 min |
| 2 | Cross-node pod-to-pod TCP throughput, forward and reverse, 4 streams, with the client forced onto a different node than the server. | iperf3 (Job) | about 1.5 min |
| 3 | Per-node disk (fio sequential 1M and random 4k with direct IO, plus a 4k fdatasync profile like etcd's) and CPU and memory (sysbench), one pod per node. | fio and sysbench (Indexed Job) | about 3 min |

The exit code is non-zero if any k6 SLO threshold is breached, so you can gate
CI on it.

## Requirements

- kubectl with a context for the cluster, allowed to create Deployments,
  Services, a PodDisruptionBudget, a ConfigMap and Jobs in one namespace (and to
  create that namespace if you pick one that does not exist).
- python3 on the machine running `run.sh`, to condense the k6 summary.
- Nodes that can pull from Docker Hub and ghcr.io, and reach the Alpine package
  mirrors (the node-bench pod installs fio and sysbench at start).
- At least two schedulable nodes for phase 2. On a single node, skip it.

## Install

```bash
./install.sh              # ~/.claude/skills/perf-suite (all repos)
./install.sh --project    # <cwd>/.claude/skills/perf-suite (committable)
```

The installer copies `SKILL.md`, this README, `run.sh` and `manifests/` into the
skill directory. The skill finds `run.sh` next to its own `SKILL.md`, so the
copy is self-contained and does not depend on this checkout staying put. Then
ask Claude Code to benchmark or load-test a cluster, or invoke `/perf-suite`.

There are no placeholders to fill in. The suite carries no assumptions about
your organisation, only about the cluster, and those are the knobs below.

## Run it directly

```sh
./run.sh                          # current kubectl context, namespace default
NS=perf-test ./run.sh             # own namespace, created if missing
CONTEXT=my-ctx ./run.sh           # explicit kubectl context
BENCH_NODES=3 ./run.sh            # node-bench width, see below
SKIP_K6=1 ./run.sh                # phases are individually skippable
SKIP_NET=1 SKIP_NODE=1 ./run.sh
```

`BENCH_NODES` must equal the number of schedulable worker nodes (default 2).
Node-bench places exactly one pod per node, so with too high a number the extra
pods sit Pending until the phase times out, and with too low a number some
nodes go unmeasured.

When it finishes, `run.sh` prints the command that removes everything it
deployed. The Jobs also delete themselves 24 hours after finishing.

## Design choices

- **Open-model arrival-rate executors** for baseline, stress and spike. The
  request rate stays constant whatever the response latency, so a slow target
  cannot hide its own degradation. Closed-loop tests with a fixed number of
  virtual users under-report exactly when it matters.
- **Per-scenario SLO thresholds.** A breach fails the k6 process, which fails the
  Job, which fails the runner. The verdict is mechanical, not eyeballed.
- **Sequential phases.** k6 latency numbers are meaningless while fio is
  saturating the disks of a 2 vCPU node. Never run the phases concurrently.
- **Anti-affinity everywhere it matters.** The iperf3 client is required to land
  on a different node than the server, otherwise you measure loopback. The
  node-bench pods are required to spread one per node. The k6 pod prefers a node
  without podinfo on it.
- **Results as greppable log lines** (`K6_SUMMARY_JSON`, `IPERF_FWD_JSON`,
  `IPERF_REV_JSON`, `FIO_RESULT`, `FSYNC_RESULT`). This works over any log
  pipeline and needs no artifact storage.

## Sharp edges

These were learned the expensive way.

- podinfo's `/delay/{s}` takes **integer** seconds. `/delay/0.2` returns 404,
  which poisons the error-rate SLO while making latency look impossibly good. The
  first version of this suite failed exactly this way, so the traffic mix now
  uses `/status/200` for its third slice.
- Re-applying a manifest over a Job that still exists does not start a new run.
  It either fails, because a Job's pod template is immutable, or does nothing and
  leaves the old result in place. `run.sh` deletes each Job before applying it.
- `networkstatic/iperf3:latest` is the one unpinned image. Pin it by digest if
  you need runs months apart to be comparable.

## Reference numbers

One calibration point, so you can tell a small cluster from a sick one. Two
UpCloud 2xCPU-4GB workers running k3s with flannel (VXLAN):

- **HTTP**: p95 under 1 ms in every scenario from 50 to 400 rps, with no errors.
- **Network**: about 5.4 Gbit/s cross-node in each direction. The receiving side
  was CPU-bound, not the wire, which is typical of VXLAN on 2 vCPU.
- **Disk**: about 410 to 420 MB/s sequential read and write (the provider's
  storage QoS cap), about 100k IOPS 4k random read and about 47k IOPS 4k random
  write.
- **CPU**: sysbench about 9.6k events per second with 2 threads.
- **Memory**: bandwidth differed by more than 2x between two identical workers.
  That is noisy neighbours on shared hosts, and it is worth remembering when one
  node looks slow.

## How you know it is working

There are no tests, because the suite only means something against a real
cluster. A healthy run on a small, idle cluster looks like this. `run.sh` exits
0, k6 reports an error rate at or near 0% with no breached thresholds, both iperf3
directions print a sender and a receiver total, and every node prints four
`FIO_RESULT` groups, the `FSYNC_RESULT` lines and the two sysbench results.

A k6 median around 0.1 ms combined with errors near 10% is the signature of the
harness hitting an endpoint that does not exist, not of a fast cluster. Check
that before believing any latency number.
