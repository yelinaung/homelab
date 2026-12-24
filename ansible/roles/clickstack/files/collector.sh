#!/bin/bash

collector_ready() {
  curl -fsS --max-time 3 http://127.0.0.1:13133/ >/dev/null
}

receiver_ready() {
  # An anonymous GET is rejected by auth (401) or the POST-only handler (405).
  case $(curl -sS --max-time 3 -o /dev/null -w '%{http_code}' http://127.0.0.1:4318/v1/traces) in
    401|405) return 0 ;;
    *) return 1 ;;
  esac
}

if [[ $1 == check ]]; then
  collector_ready && receiver_ready
  exit $?
fi

# A fresh install has no OTLP listener until the first team gets a key.
# Report it unready, but don't restart a working collector during setup.
receiver_seen=false
while true; do
  # Give the supervisor and its collector their own process group so a
  # stalled or orphaned child cannot keep the ports bound across retries.
  setsid /otel-entrypoint.sh "$@" &
  pid=$!
  failures=0
  while sleep 15 && kill -0 "$pid" 2>/dev/null; do
    if collector_ready; then
      if receiver_ready; then
        receiver_seen=true
        failures=0
        continue
      elif ! $receiver_seen; then
        failures=0
        continue
      fi
    fi
    (( ++failures >= 4 )) && break
  done

  echo "Collector exited or failed health checks; restarting in 15 seconds" >&2
  kill -TERM -- "-$pid" 2>/dev/null
  sleep 15
  kill -KILL -- "-$pid" 2>/dev/null
  wait "$pid"
done
