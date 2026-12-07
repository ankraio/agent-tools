#!/bin/bash
# Report (or wait out) memory pressure on this machine.
#   mem-pressure-status.sh          - what the machine looks like right now
#   mem-pressure-status.sh --wait   - block until the guard's own check passes
#
# Matches ~/.claude/hooks/lint-slot-status.sh in spirit. Never hand-roll a
# pgrep/vm_stat wait-loop in a prompt, point at this script instead.
#
# "Clear" is mem_pressure_verdict from mem-pressure-verdict.sh, the same check
# mem-pressure-guard.sh refuses on, so a --wait that returns is followed by a
# retry the hook lets through.
set -u
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/mem-pressure-verdict.sh" || { echo "mem-pressure-verdict.sh is missing beside this script; re-run resource-guards/install.sh" >&2; exit 2; }
TIMEOUT_S="${MEMGUARD_WAIT_TIMEOUT:-1800}"

snapshot() {
  local level free_pct swap top
  level=$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || echo "?")
  swap=$(sysctl -n vm.swapusage 2>/dev/null || echo "?")
  case "$level" in
    1) desc="normal" ;; 2) desc="WARN" ;; 4) desc="CRITICAL" ;; *) desc="unknown" ;;
  esac
  echo "memory pressure: level $level ($desc)"
  echo "swap:            $swap"
  vm_stat 2>/dev/null | awk '
    /Pages free/                      {gsub(/[^0-9]/,"",$NF); printf "free:            %.0f MB\n", $NF*16384/1048576}
    /Pages occupied by compressor/    {gsub(/[^0-9]/,"",$NF); printf "compressor:      %.0f MB\n", $NF*16384/1048576}'
  local ncpu load1 idle
  ncpu=$(sysctl -n hw.ncpu 2>/dev/null)
  load1=$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}')
  echo "load:            $(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}')  (${ncpu} cores)"
  idle=$(top -l 2 -n 0 -s 1 2>/dev/null | awk '/^CPU usage/{v=$0} END{print v}')
  echo "cpu:             ${idle#CPU usage: }"
  top=$(ps -axo rss=,comm= 2>/dev/null | sort -rn | head -3 | awk '{printf "%.0fMB %s; ", $1/1024, $2}')
  echo "top rss:         $top"
}

if [ "${1:-}" = "--wait" ]; then
  started=$(date +%s)
  waiting_on=""
  while ! mem_pressure_verdict; do
    if [ "${MP_REASON%% *}" != "$waiting_on" ]; then
      waiting_on="${MP_REASON%% *}"
      echo "waiting: $MP_REASON"
    fi
    now=$(date +%s)
    if [ $((now - started)) -ge "$TIMEOUT_S" ]; then
      echo "STILL UNDER PRESSURE after ${TIMEOUT_S}s - not waiting further."
      snapshot; exit 1
    fi
    sleep 10
  done
  echo "memory pressure cleared after $(( $(date +%s) - started ))s"
  snapshot
  exit 0
fi

snapshot
if mem_pressure_verdict; then
  echo "verdict:         OK to start heavy work"
else
  echo "verdict:         SATURATED - $MP_REASON"
fi
