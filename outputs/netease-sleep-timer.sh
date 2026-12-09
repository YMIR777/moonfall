#!/bin/bash

set -euo pipefail

state_dir="${HOME}/Library/Application Support/NeteaseSleepTimer"
due_file="${state_dir}/due.txt"
log_file="${state_dir}/timer.log"
worker_script="${state_dir}/timer-worker.sh"
app_id="com.netease.163music"
job_label="com.codex.netease-sleep-timer"
script_path="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

show_usage() {
  cat <<'EOF'
Usage:
  netease-sleep-timer.sh start [minutes]   Quit NetEase Cloud Music after the delay (default: 20)
  netease-sleep-timer.sh status            Show the active timer, if any
  netease-sleep-timer.sh cancel            Cancel the active timer
EOF
}

is_running() {
  active_count="$(launchctl print "gui/$(id -u)/${job_label}" 2>/dev/null | sed -n 's/^[[:space:]]*active count = \([0-9][0-9]*\)$/\1/p' | head -n 1)"
  [[ "$active_count" == "1" ]]
}

case "${1:-start}" in
  start)
    minutes="${2:-20}"
    if [[ ! "$minutes" =~ ^[0-9]+$ ]] || (( minutes < 1 || minutes > 1440 )); then
      echo "Minutes must be an integer from 1 to 1440." >&2
      exit 2
    fi
    mkdir -p "$state_dir"
    if is_running; then
      echo "A timer is already active. Run 'status' or 'cancel' first." >&2
      exit 1
    fi
    launchctl remove "$job_label" >/dev/null 2>&1 || true
    seconds=$((minutes * 60))
    cp "$script_path" "$worker_script"
    chmod 700 "$worker_script"
    launchctl submit -l "$job_label" -o "$log_file" -e "$log_file" -- /bin/bash "$worker_script" --run "$seconds"
    for attempt in {1..20}; do
      is_running && break
      sleep 0.1
    done
    if ! is_running; then
      echo "launchd did not start the timer. Check ${log_file}." >&2
      exit 1
    fi
    date -v+"${minutes}"M '+%Y-%m-%d %H:%M:%S %Z' > "$due_file"
    echo "Timer started. NetEase Cloud Music will quit in ${minutes} minutes."
    echo "Due at $(cat "$due_file")."
    ;;
  status)
    if is_running; then
      echo "Active. NetEase Cloud Music will quit at $(cat "$due_file" 2>/dev/null || echo 'the scheduled time')."
    else
      rm -f "$due_file"
      echo "No active timer."
      if [[ -f "$log_file" ]]; then tail -n 3 "$log_file"; fi
    fi
    ;;
  cancel)
    if is_running; then
      launchctl kill TERM "gui/$(id -u)/${job_label}" >/dev/null 2>&1 || true
      launchctl remove "$job_label"
      rm -f "$due_file"
      echo "Timer cancelled."
    else
      launchctl remove "$job_label" >/dev/null 2>&1 || true
      rm -f "$due_file"
      echo "No active timer."
    fi
    ;;
  --run)
    seconds="${2:?Missing delay in seconds}"
    sleep "$seconds"
    if /usr/bin/osascript -e "tell application id \"${app_id}\" to quit"; then
      printf '%s NetEase Cloud Music quit successfully.\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" >> "$log_file"
    else
      printf '%s Failed to quit NetEase Cloud Music.\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" >> "$log_file"
    fi
    rm -f "$due_file"
    ;;
  *)
    show_usage >&2
    exit 2
    ;;
esac
