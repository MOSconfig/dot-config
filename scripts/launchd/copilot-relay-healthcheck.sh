#!/usr/bin/env bash
set -euo pipefail

# Native launchd owns the relay. This watchdog checks every 15 seconds and
# keeps checking local health while the slower upstream diagnostic runs.

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
# ps lstart and date parsing below need one fixed format.
export LC_ALL=C

label="${COPILOT_RELAY_LABEL:-com.d0n9x1n.copilot-relay}"
url="${COPILOT_RELAY_HEALTH_URL:-http://127.0.0.1:4142/healthz}"
plist="${COPILOT_RELAY_PLIST:-${HOME}/Library/LaunchAgents/${label}.plist}"
log_file="${COPILOT_RELAY_HEALTH_LOG:-${HOME}/Library/Logs/copilot-relay-healthcheck.log}"
log_max_lines="${COPILOT_RELAY_HEALTH_LOG_MAX_LINES:-500}"
connect_timeout="${COPILOT_RELAY_HEALTH_CONNECT_TIMEOUT:-1}"
max_time="${COPILOT_RELAY_HEALTH_MAX_TIME:-5}"
health_failures="${COPILOT_RELAY_HEALTH_FAILURES:-3}"
deep_interval="${COPILOT_RELAY_DEEP_INTERVAL:-900}"
deep_max_time="${COPILOT_RELAY_DEEP_MAX_TIME:-45}"
deep_stamp="${COPILOT_RELAY_DEEP_STAMP:-${HOME}/Library/Caches/copilot-relay-healthcheck.deep}"
uid="$(id -u)"
state="${HOME}/Library/Caches/copilot-relay-healthcheck"
incident="${state}.failed"
ready="${state}.ready"
starting="${state}.starting"
maintenance="${state}.maintenance"
misses="${state}.misses"
blind="${state}.blind"
# Failed inspections in a row, with local health 200, before one notification.
# Runs start every 15s, so this is at least five minutes.
blind_limit=20
relay_config="${HOME}/.copilot-relay/config.yaml"
port="${url#http://127.0.0.1:}"
port="${port%/healthz}"
umask 077
run_start="$(date +%s)"
# A positive count of up to four digits; leading zeros are decimal. Anything
# else falls back to 3, so a bad value can never shorten the wait.
case "$health_failures" in ''|*[!0-9]*|?????*) health_failures=3 ;; esac
health_failures=$((10#$health_failures))
[ "$health_failures" -gt 0 ] || health_failures=3

mkdir -p "$(dirname "$log_file")"
mkdir -p "$(dirname "$deep_stamp")"
mkdir -p "$(dirname "$state")"

ts() { date '+%Y-%m-%d %H:%M:%S'; }

log() {
  printf '[%s] %s\n' "$(ts)" "$*" >>"$log_file"
}

cap_log() {
  [ -f "$log_file" ] || return 0
  tail -n "$log_max_lines" "$log_file" >"${log_file}.tmp" 2>/dev/null \
    && mv "${log_file}.tmp" "$log_file" \
    || rm -f "${log_file}.tmp" 2>/dev/null || true
}

# Darwin stat first, GNU stat as fallback (repo convention).
file_mtime() {
  stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null || printf '0'
}

run_with_timeout() {
  local secs="$1"
  local monitor="$2"
  shift 2
  local cmd_pid killer_pid rc
  case "$secs" in ''|*[!0-9]*) log "invalid command timeout"; return 2 ;; esac

  "$@" &
  cmd_pid=$!

  (
    local sleep_pid="" deadline next_check delay
    trap 'if [ -n "$sleep_pid" ]; then
      kill -TERM "$sleep_pid" 2>/dev/null || true
      wait "$sleep_pid" 2>/dev/null || true
    fi; exit 0' TERM INT
    deadline=$((SECONDS + 10#$secs))
    next_check=$((SECONDS + 10))
    while [ "$SECONDS" -lt "$deadline" ]; do
      delay=$((deadline - SECONDS))
      if [ "$monitor" = "1" ] && [ "$next_check" -lt "$deadline" ]; then
        delay=$((next_check - SECONDS))
      fi
      if [ "$delay" -gt 0 ]; then
        sleep "$delay" &
        sleep_pid=$!
        wait "$sleep_pid"
        sleep_pid=""
      fi
      [ "$SECONDS" -lt "$deadline" ] || break
      [ "$(health_code)" = "200" ] || break
      next_check=$((next_check + 10))
    done
    kill -TERM "$cmd_pid" 2>/dev/null || true
    sleep 2 &
    sleep_pid=$!
    wait "$sleep_pid"
    sleep_pid=""
    kill -KILL "$cmd_pid" 2>/dev/null || true
  ) >/dev/null 2>&1 &
  killer_pid=$!

  rc=0
  wait "$cmd_pid" 2>/dev/null || rc=$?

  kill -TERM "$killer_pid" 2>/dev/null || true
  wait "$killer_pid" 2>/dev/null || true

  if [ "$rc" -eq 143 ] || [ "$rc" -eq 137 ]; then
    return 124
  fi
  return "$rc"
}

# 200 counts only when the whole response arrived.
health_code() {
  local code
  code="$(curl -sS -o /dev/null \
    --connect-timeout "$connect_timeout" \
    --max-time "$max_time" \
    -w '%{http_code}' \
    "$url" 2>/dev/null)" || code=000
  printf '%s' "$code"
}

# uu writes this marker while it restarts the relay. It expires on its own, so
# an interrupted uu cannot pause the watchdog for good.
in_maintenance() {
  [ -f "$maintenance" ] || return 1
  [ $(($(date +%s) - $(file_mtime "$maintenance"))) -lt 120 ] || return 1
  log "copilot-relay restart by uu in progress; no action taken"
}

# Seconds since the inspected generation started, from its ps lstart.
generation_age() {
  local started epoch
  started="${generation#* }"
  epoch="$(date -j -f '%a %b %d %T %Y' "$started" +%s 2>/dev/null)" || return 1
  printf '%s\n' $(($(date +%s) - epoch))
}

# A relay that has not opened its port yet is still in upstream preflight.
# Give it the relay's own preflight budget plus 120s. 0 disables the deadline.
preflight_deadline() {
  local budget
  budget="$(awk -F': *' '$1 == "upstreamTimeoutSeconds" { print $2; exit }' "$relay_config" 2>/dev/null)" || budget=""
  case "$budget" in ''|*[!0-9]*) budget=900 ;; esac
  budget="${budget#"${budget%%[!0]*}"}"
  case "$budget" in '') budget=0 ;; ??????????*) budget=999999999 ;; esac
  budget=$((10#$budget))
  [ "$budget" -gt 0 ] || return 1
  printf '%s\n' $((budget + 120))
}

# Stop exactly the inspected generation. launchd KeepAlive starts the next one.
# Every step re-inspects, so a replacement process is never signalled.
# Returns 2 when uu took over before any signal was sent.
stop_generation() {
  local expected="$1" pid="${1%% *}" waited=0
  in_maintenance && return 2
  kill -TERM "$pid" 2>/dev/null || return 0
  while [ "$waited" -lt 5 ]; do
    sleep 1
    waited=$((waited + 1))
    inspect_relay || return 0
    [ "$generation" = "$expected" ] || return 0
  done
  in_maintenance && return 0
  kill -KILL "$pid" 2>/dev/null || true
}

notify_failure() {
  local message="$1"
  [ ! -d "$incident" ] || return 0
  if ! mkdir "$incident" 2>/dev/null; then
    [ -d "$incident" ] || { log "could not record notification incident"; return 1; }
    return 0
  fi
  if ! run_with_timeout 2 0 osascript -e \
    "display notification \"$message\" with title \"Copilot Relay\"" >/dev/null 2>&1; then
    log "copilot-relay notification failed; check macOS notification settings"
  fi
}

# Names the inspection command that failed, for the log. No exit code means that
# it ran, but its output could not be used.
inspect_failed() {
  case "${2:-}" in
    '') inspect_error="$1 unexpected output" ;;
    124) inspect_error="$1 timed out" ;;
    *) inspect_error="$1 exit $2" ;;
  esac
  return 1
}

inspect_relay() {
  local row raw rc=0 started
  inspect_error=""
  row="$(run_with_timeout 5 0 launchctl list 2>/dev/null | awk -v label="$label" '
    $3 == label { count++; row = $1 " " $2 }
    END { if (count > 1) exit 1; if (count) print row }
  ')" || { inspect_failed launchctl "$?"; return 1; }
  managed_pid="" last_exit=0 generation=""
  if [ -n "$row" ]; then
    read -r managed_pid last_exit <<<"$row"
    case "$managed_pid" in -) ;; ''|*[!0-9]*) inspect_failed launchctl; return 1 ;; esac
    case "${last_exit#-}" in ''|*[!0-9]*) inspect_failed launchctl; return 1 ;; esac
  fi
  raw="$(run_with_timeout 5 0 lsof -nP "-iTCP:$port" -sTCP:LISTEN -Fp 2>/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || [ "$rc" -eq 1 ] || { inspect_failed lsof "$rc"; return 1; }
  owners="$(printf '%s\n' "$raw" | sed -n 's/^p//p' | sort -u)"
  printf '%s\n' "$owners" | awk 'NF && $0 !~ /^[0-9]+$/ { exit 1 }' || { inspect_failed lsof; return 1; }
  if [ -n "$managed_pid" ] && [ "$managed_pid" != "-" ] \
    && { [ -z "$owners" ] || [ "$owners" = "$managed_pid" ]; }; then
    started="$(run_with_timeout 5 0 ps -p "$managed_pid" -o lstart= 2>/dev/null)" || { inspect_failed ps "$?"; return 1; }
    [ -n "$started" ] || { inspect_failed ps; return 1; }
    generation="$managed_pid $(printf '%s\n' "$started" | awk '{$1=$1; print}')"
  fi
}

record_healthy() {
  printf '%s\n' "$generation" >"${ready}.tmp" || { log "could not record managed health"; return 1; }
  mv "${ready}.tmp" "$ready" || { log "could not save managed health"; return 1; }
  rm -f "$misses" || { log "could not clear failed health checks"; return 1; }
  rm -f "$starting" || { log "could not clear startup state"; return 1; }
  if [ -d "$incident" ]; then
    rmdir "$incident" || { log "could not clear notification incident"; return 1; }
    log "copilot-relay recovered: managed local health 200"
  fi
  healthy=1
}

# Prints the streak of failed runs for the inspected generation, including this
# one. Below the threshold it saves the streak; at the threshold it does not, so
# a recovery run that ends without a decision leaves the count as it was.
# The file holds "<count> <epoch> <generation>". A run extends the streak only
# when the previous miss was recorded no more than 60s before this run started:
# runs start every 15s, so a longer gap means sleep or missed runs. Measuring
# from the run start keeps a slow probe from expiring its own streak.
note_miss() {
  local count=0 at=0 seen="" age
  if [ -f "$misses" ]; then
    read -r count at seen <"$misses" || true
  fi
  case "$count" in ''|*[!0-9]*|?????*) count=0 ;; esac
  case "$at" in ''|*[!0-9]*|?????????????*) count=0; at=0 ;; esac
  age=$((run_start - 10#$at))
  if [ "$seen" != "$generation" ] || [ "$age" -lt 0 ] || [ "$age" -gt 60 ]; then
    count=0
  fi
  count=$((10#$count + 1))
  if [ "$count" -lt "$health_failures" ]; then
    printf '%s %s %s\n' "$count" "$(date +%s)" "$generation" >"${misses}.tmp" || return 1
    mv "${misses}.tmp" "$misses" || return 1
  fi
  printf '%s\n' "$count"
}

# Prints how many runs in a row could not inspect a relay that answers 200. The
# file holds "<count> <epoch>"; as in note_miss, a gap over 60s starts again.
note_blind() {
  local count=0 at=0 age
  if [ -f "$blind" ]; then
    read -r count at <"$blind" || true
  fi
  case "$count" in ''|*[!0-9]*|?????*) count=0 ;; esac
  case "$at" in ''|*[!0-9]*|?????????????*) count=0; at=0 ;; esac
  age=$((run_start - 10#$at))
  if [ "$age" -lt 0 ] || [ "$age" -gt 60 ]; then
    count=0
  fi
  count=$((10#$count + 1))
  printf '%s %s\n' "$count" "$(date +%s)" >"${blind}.tmp" || return 1
  mv "${blind}.tmp" "$blind" || return 1
  printf '%s\n' "$count"
}

# Logs a failed inspection. A relay that answers 200 is working, so one slow
# inspection is not worth a banner; only a long streak is.
report_blind() {
  local what="$1" code="$2" streak
  log "copilot-relay ${what} failed (${inspect_error}); local health ${code:-no_response}; no recovery requested"
  if [ "$code" = "200" ]; then
    streak="$(note_blind)" || { log "could not record failed inspection"; return 0; }
    [ "$streak" -ge "$blind_limit" ] || return 0
  fi
  notify_failure "Relay status could not be checked. Check the health log."
}

check_local_health() {
  local code="$1" previous="" observed now original stuck deadline age streak
  healthy=0
  if ! inspect_relay; then
    report_blind "inspection" "$code"
    return 1
  fi
  rm -f "$blind" || log "could not clear failed inspections"
  if [ -n "$owners" ] && [ "$owners" != "$managed_pid" ]; then
    log "copilot-relay port belongs to another process; leaving it untouched"
    notify_failure "Another process is using the relay port. It was left running. Check the health log."
    return 0
  fi
  if [ "$code" = "200" ]; then
    if [ -n "$generation" ] && [ "$owners" = "$managed_pid" ]; then
      record_healthy || return 1
    else
      log "copilot-relay listener ownership could not be verified"
      notify_failure "Relay status could not be checked. Check the health log."
      return 1
    fi
    return 0
  fi
  if [ -z "$managed_pid" ]; then
    if [ ! -f "$plist" ] || ! command -v copilot-relay >/dev/null 2>&1 \
      || [ ! -f "${HOME}/.copilot-relay/github_token" ]; then
      log "cannot start copilot-relay: executable, authentication or plist missing"
      notify_failure "Relay could not start. Check the health log and authentication."
      return 1
    fi
    in_maintenance && return 0
    if run_with_timeout 2 0 launchctl bootstrap "gui/${uid}" "$plist" >/dev/null 2>&1; then
      log "copilot-relay registered; launchd will start it"
    else
      log "copilot-relay bootstrap failed"
      notify_failure "Relay could not start. Check the health log and authentication."
      return 1
    fi
    return 0
  fi
  if [ "$managed_pid" = "-" ]; then
    log "copilot-relay is not running; waiting for launchd KeepAlive"
    if [ "$last_exit" -ne 0 ]; then
      notify_failure "Relay is not running. Check the health log."
    fi
    return 0
  fi
  if [ -f "$ready" ]; then
    IFS= read -r previous <"$ready" || { log "could not read managed health state"; return 1; }
  fi
  stuck=""
  if [ -n "$generation" ] && [ "$generation" = "$previous" ]; then
    stuck="stopped responding"
  elif [ -n "$generation" ] && [ "$owners" = "$managed_pid" ]; then
    # /healthz is static: a bound relay that keeps failing it is hung.
    stuck="never became healthy"
  elif [ -n "$generation" ] && deadline="$(preflight_deadline)" \
    && age="$(generation_age)" && [ "$age" -ge "$deadline" ]; then
    stuck="never became healthy"
  fi
  if [ -n "$stuck" ]; then
    # A starved relay can miss one probe; only a streak of failed runs is a hang.
    # A run paused by uu is no evidence either way.
    in_maintenance && return 0
    streak="$(note_miss)" || { log "could not record failed health check"; return 1; }
    if [ "$streak" -lt "$health_failures" ]; then
      log "copilot-relay slow: local health ${code:-no_response} (${streak}/${health_failures}); waiting"
      return 0
    fi
    original="$generation"
    code="$(health_code)"
    if ! inspect_relay; then
      report_blind "recovery inspection" "$code"
      return 1
    fi
    if [ "$code" = "200" ] && [ "$generation" = "$original" ] \
      && [ "$owners" = "$managed_pid" ]; then
      record_healthy || return 1
      return 0
    fi
    if [ -n "$owners" ] && [ "$owners" != "$managed_pid" ]; then
      log "copilot-relay port ownership changed; leaving it untouched"
      notify_failure "Another process is using the relay port. It was left running. Check the health log."
      return 0
    fi
    if [ "$generation" != "$original" ]; then
      log "copilot-relay generation changed; leaving the new process untouched"
      return 0
    fi
    if [ "$code" = "200" ]; then
      log "copilot-relay listener ownership could not be verified"
      notify_failure "Relay status could not be checked. Check the health log."
      return 1
    fi
    stop_generation "$original" || return 0
    rm -f "$misses" || log "could not clear failed health checks"
    log "copilot-relay ${stuck}: local health ${code:-no_response}; recovery requested"
    notify_failure "Relay ${stuck}. Recovery was requested. Check the health log."
    return 0
  fi
  now="$(date +%s)"
  if [ ! -f "$starting" ]; then
    printf '%s\n' "$now" >"$starting" || { log "could not record startup state"; return 1; }
  fi
  IFS= read -r observed <"$starting" || { log "could not read startup state"; return 1; }
  case "$observed" in ''|*[!0-9]*) log "invalid copilot-relay startup state"; return 1 ;; esac
  log "copilot-relay is starting; leaving the live process untouched"
  if [ $((now - observed)) -ge 30 ]; then
    notify_failure "Relay is taking longer than expected to start. Check the health log."
  fi
}

deep_due() {
  local now last
  [ "$deep_interval" -gt 0 ] || return 1
  [ -f "$deep_stamp" ] || return 0
  now="$(date +%s)"
  last="$(file_mtime "$deep_stamp")"
  [ $((now - last)) -ge "$deep_interval" ]
}

deep_status() {
  local rc=0 output
  output="$(run_with_timeout "$deep_max_time" 1 copilot-relay status --deep --json 2>/dev/null)" || rc=$?
  deep_diagnostic=unavailable
  if [ "$rc" -ne 0 ]; then
    deep_diagnostic="$(printf '%s' "$output" | jq -ces '
      def boolean: if type == "boolean" then . else null end;
      def millis: if type == "number" and . >= 0 and . <= 3600000 then floor else null end;
      def http:
        if type == "string" then
          (try (capture("^http (?<code>[1-5][0-9]{2})(:|$)") | .code | tonumber) catch null) // null
        else null end;
      if length != 1 then error("invalid diagnostic") else .[0] end
      | if type != "object" or (.running | type) != "boolean" then error("invalid diagnostic") else . end
      | {running: (.running | boolean),
         health_ok: (.health.ok | boolean), health_ms: (.health.ms | millis),
         health_http: (.health.detail | http),
         deep_ok: (.deep.ok | boolean), deep_ms: (.deep.ms | millis),
         deep_http: (.deep.detail | http)}
    ' 2>/dev/null)" || deep_diagnostic=unavailable
  fi
  return "$rc"
}

case "$port" in ''|*[!0-9]*) log "unsupported local health URL"; exit 1 ;; esac
in_maintenance && { cap_log; exit 0; }
code="$(health_code)"
check_local_health "$code" || { cap_log; exit 1; }
[ "$healthy" = "1" ] || { cap_log; exit 0; }

deep_due || { cap_log; exit 0; }

# Stamp before running, not after: a deep check that fails or hangs must not
# retry every 15s and burn tokens.
: >"$deep_stamp"

deep_rc=0
deep_status || deep_rc=$?

code="$(health_code)"
if [ "$deep_rc" -ne 0 ]; then
  if [ "$code" = "200" ]; then
    log "copilot-relay deep check: exit ${deep_rc}; local health 200; diagnostic=${deep_diagnostic}; leaving ${label} running"
  else
    log "copilot-relay deep check: exit ${deep_rc}; local health ${code:-no_response}; diagnostic=${deep_diagnostic}"
  fi
fi
check_local_health "$code" || { cap_log; exit 1; }
if [ "$healthy" = "1" ]; then
  # No inspection work after the final check: missed launchd ticks must not
  # leave a deep-success blind window.
  code="$(health_code)"
  if [ "$code" != "200" ]; then
    check_local_health "$code" || { cap_log; exit 1; }
  fi
fi
cap_log
exit 0
