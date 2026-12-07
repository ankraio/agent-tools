#!/bin/bash
# Sourced by mem-pressure-guard.sh and mem-pressure-status.sh. It is the one
# definition of "this machine is too saturated to start heavy work".
#
# The hook refuses on this verdict and `mem-pressure-status.sh --wait` waits on
# it, so a wait that returns is followed by a retry the hook lets through. They
# used to disagree. --wait read only the kernel level and a raw idle sample,
# while the hook also refused on the swap-in rate since its own previous
# sample. After a refusal that window spanned the whole wait, so the first retry
# after "memory pressure cleared" was refused again for paging that had already
# stopped, and agents reached for an override instead.
#
# Every reader is a function (mp_*) so test.sh can replace it. Every signal fails
# open, so one that cannot be read never refuses work.

MEMGUARD_STATE="${MEMGUARD_STATE:-$HOME/.claude/locks/mem-pressure.sample}"
PRESSURE_LEVEL_DENY="${MEMGUARD_LEVEL:-2}"       # macOS: 1 normal, 2 warn, 4 critical
SWAPIN_RATE_DENY="${MEMGUARD_SWAPIN_RATE:-300}"  # pages/sec
SWAP_WINDOW_MAX="${MEMGUARD_SWAP_WINDOW:-60}"    # seconds a stored swap sample stays current
LOAD_FACTOR="${MEMGUARD_LOAD_FACTOR:-15}"        # tenths: 15 = 1.5x cores before we measure idle
IDLE_PCT_DENY="${MEMGUARD_IDLE_PCT:-8}"          # deny below this true idle %

mp_pressure_level() { sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null; }
mp_swapins() { vm_stat 2>/dev/null | awk '/Swapins/ {gsub(/[^0-9]/,"",$NF); print $NF}'; }
mp_now() { date +%s; }
mp_pause() { sleep "$1"; }
mp_ncpu() { sysctl -n hw.ncpu 2>/dev/null; }
mp_load1() { sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | awk '{print $1}'; }
mp_idle_pct() { top -l 2 -n 0 -s 1 2>/dev/null | awk '/^CPU usage/{v=$(NF-1)} END{gsub(/%/,"",v); print v}'; }

# mp_swapin_rate prints the swap-in rate, in pages per second, over at most the
# last SWAP_WINDOW_MAX seconds, and stores the sample it ends on. A stored
# sample older than that, missing, or from before a reboot says nothing about
# now, so a fresh one-second sample is taken instead. Prints 0 when the counter
# cannot be read.
mp_swapin_rate() {
  local now swapins prev_t="" prev_s="" rate=0
  swapins=$(mp_swapins)
  case "$swapins" in ''|*[!0-9]*) echo 0; return ;; esac
  now=$(mp_now)
  [ -r "$MEMGUARD_STATE" ] && read -r prev_t prev_s <"$MEMGUARD_STATE" 2>/dev/null
  case "${prev_t:-x}${prev_s:-x}" in *[!0-9]*) prev_t=""; prev_s="" ;; esac
  if [ -z "$prev_t" ] || [ $((now - prev_t)) -gt "$SWAP_WINDOW_MAX" ] || [ "$swapins" -lt "$prev_s" ]; then
    prev_t=$now; prev_s=$swapins
    mp_pause 1
    now=$(mp_now); swapins=$(mp_swapins)
    case "$swapins" in ''|*[!0-9]*) echo 0; return ;; esac
  fi
  if [ $((now - prev_t)) -ge 1 ] && [ "$swapins" -ge "$prev_s" ]; then
    rate=$(( (swapins - prev_s) / (now - prev_t) ))
  fi
  mkdir -p "$(dirname "$MEMGUARD_STATE")" 2>/dev/null
  printf '%s %s\n' "$now" "$swapins" >"$MEMGUARD_STATE" 2>/dev/null
  echo "$rate"
}

# mem_pressure_verdict returns 0 when heavy work may start now and 1 when the
# machine is saturated, with the reason in MP_REASON. MP_LEVEL and
# MP_SWAPIN_RATE carry what it read.
#
# It refuses in two measured states: memory thrash (the kernel's pressure level,
# or sustained paging) and CPU saturation. Saturation is checked in two stages
# so a quiet machine costs nothing. load1 is instant, and only when it is over
# LOAD_FACTOR tenths of the core count is ~1s spent on a real idle sample. Load
# alone lags badly (22 while the machine was already 60% idle after a burst).
mem_pressure_verdict() {
  local ncpu load1 idle
  MP_REASON=""
  MP_LEVEL=$(mp_pressure_level)
  case "$MP_LEVEL" in ''|*[!0-9]*) MP_LEVEL=1 ;; esac
  MP_SWAPIN_RATE=$(mp_swapin_rate)
  if [ "$MP_LEVEL" -ge "$PRESSURE_LEVEL_DENY" ]; then
    MP_REASON="kernel memory-pressure level $MP_LEVEL (1=normal, 2=warn, 4=critical)"
    return 1
  fi
  if [ "$MP_SWAPIN_RATE" -gt "$SWAPIN_RATE_DENY" ]; then
    MP_REASON="swapping in ${MP_SWAPIN_RATE} pages/sec (sustained paging = the CPU is doing memory management, not your build)"
    return 1
  fi
  ncpu=$(mp_ncpu)
  load1=$(mp_load1)
  case "$ncpu" in ''|*[!0-9]*|0) return 0 ;; esac
  [ -n "$load1" ] || return 0
  awk -v l="$load1" -v n="$ncpu" -v f="$LOAD_FACTOR" 'BEGIN{exit !(l*10 > n*f)}' 2>/dev/null || return 0
  idle=$(mp_idle_pct)
  [ -n "$idle" ] || return 0
  if awk -v i="$idle" -v t="$IDLE_PCT_DENY" 'BEGIN{exit !(i+0 < t+0)}' 2>/dev/null; then
    MP_REASON="CPU saturated: ${idle}% idle with load ${load1} on ${ncpu} cores (several jobs are already running builds/tests)"
    return 1
  fi
  return 0
}
