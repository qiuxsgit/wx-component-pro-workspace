#!/usr/bin/env bash
# Local call-order tests only. Neither SSH nor rsync contacts a machine.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
run_deploy() (
  export REPO_ROOT="$root/wx-component-pro-server" SCRIPT_DIR="$root/wx-component-pro-server/scripts"
  export wxc_deploy_path=/app ONLY_ADMIN="${2:-0}"
  local failure="${3:-}"
  ssh() {
    case "$*" in
      *stop*) echo stop; cat >/dev/null; [[ "$failure" != stop ]] ;;
      *' start'*) echo start; [[ "$failure" != start ]] ;;
      *'.deployed-rev'*) echo rev ;;
      *) return 0 ;;
    esac
  }
  rsync() {
    case "$*" in
      *admin-cli*) echo cli ;;
      *bin/oa-server*|*bin/server*) echo binary ;;
      *) echo files ;;
    esac
    [[ "$failure" != sync ]]
  }
  if [[ "$1" == server ]]; then
    source "$SCRIPT_DIR/deploy-lib.sh"
    TARGETS=(one two)
    deploy_all
  else
    cd "$root/wx-component-pro-oa-server"
    hosts=(one two)
    app=/app
    wxc_config_dir=/dev/null
    cat() { if [[ "${1:-}" != /dev/null/.lb.conf ]]; then command cat "$@"; fi; }
    rev=verified
    wxc_config_version=v1
    source scripts/deploy-hosts.sh
  fi
)
for service in server oa; do
  events=$(run_deploy "$service" </dev/null | grep -E '^(stop|binary|start)$' | paste -sd, -)
  [[ "$events" == stop,binary,start,stop,binary,start ]] || { echo "$service: $events" >&2; exit 1; }
  for failure in stop sync start; do
    set +e
    events=$(set -e; run_deploy "$service" 0 "$failure" </dev/null 2>&1)
    result=$?
    set -e
    [[ "$result" != 0 && $(grep -c '^stop$' <<<"$events") == 1 ]]
    if [[ "$failure" == stop ]]; then ! grep -q '^binary$' <<<"$events" || exit 1; fi
    if [[ "$failure" != start ]]; then ! grep -q '^start$' <<<"$events" || exit 1; fi
  done
done
cli=$(run_deploy server 1 </dev/null)
[[ $(grep -c '^cli$' <<<"$cli") == 2 ]]
! grep -Eq '^(stop|start|binary)$' <<<"$cli" || exit 1
echo 'rolling deployment order, fail-fast and CLI-only checks passed'

# Exercise the actual control functions with a fake PID, health check and firewall.
control_test() (
  local service="$1" step="$2" failure="$3"
  local pid=123 running_now=1
  if [[ "$service" == oa ]]; then
    eval "$(sed -n '/^running() {/,/^case /{ /^case /!p; }' "$root/wx-component-pro-oa-server/scripts/server.sh")"
    running() { return 0; }
    healthy() { echo health; [[ "$failure" != health ]]; }
    lb() { echo "$1"; [[ "$failure" != "$1" ]]; }
    action="$step"
  else
    eval "$(sed -n '/^cmd_start() {/,/^cmd_restart() {/{ /^cmd_restart() {/!p; }' "$root/wx-component-pro-server/scripts/server.sh")"
    running_pid() { echo 123; }
    load_env() { :; }
    probe_health() { echo health; [[ "$failure" != health ]]; }
    lb_offload() { echo nat; [[ "$failure" != nat ]]; }
    lb_restore() { echo unat; [[ "$failure" != unat ]]; }
    log() { :; }
    die() { exit 1; }
    report_init_hint() { :; }
    rm() { :; }
    STOP_TIMEOUT=1 PIDFILE=/dev/null
    action="cmd_$step"
  fi
  kill() {
    if [[ "$1" == -TERM ]]; then echo term; running_now=0; return 0; fi
    [[ "$running_now" == 1 ]]
  }
  "$action"
)
for service in server oa; do
  [[ $(set -e; control_test "$service" stop ok | grep -E "^(nat|term)$") == *$'nat\nterm' ]] || exit 1
  [[ $(set -e; control_test "$service" start ok) == $'health\nunat' ]] || exit 1
  for failure in nat health; do
    step=stop
    if [[ "$failure" == health ]]; then step=start; fi
    set +e
    events=$(set -e; control_test "$service" "$step" "$failure")
    result=$?
    set -e
    [[ $result != 0 && "$events" == "$failure" ]]
  done
done
echo 'LB drain before TERM and healthy-only restore passed'
