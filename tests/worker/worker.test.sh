#!/usr/bin/env bash
# Tests for `./build.sh worker-state` / `worker-wait` (#266) against a fake `rex` on PATH. No real Rex server involved.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
source "$ROOT/tests/lib/sandbox.sh"
sandbox_init
fail=0
check() { # check <name> <condition exit code>
	if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1 (out=[${out:-}])"; fail=1; fi
}

BIN="$SANDBOX/bin"
mkdir -p "$BIN"
# Fake rex. Env: FAKE_RECORDS (JSON array for program_status), FAKE_EVENTS (file with event lines for `events`),
# FAKE_NOSESSION=1 (every call fails like an unknown session), FAKE_STATE_AFTER (state swapped in once events ran).
cat >"$BIN/rex" <<'FAKE'
#!/usr/bin/env bash
if [ "${FAKE_NOSESSION:-}" = 1 ]; then echo "Error: session not found" >&2; exit 1; fi
case "$1 $2" in
"block call")
	if [ -n "${FAKE_STATE_AFTER:-}" ] && [ -e "$FAKE_FLAG" ]; then
		printf '{"records":[{"state":"%s","updated_at":"x"}]}\n' "$FAKE_STATE_AFTER"
	else
		printf '{"records":%s}\n' "${FAKE_RECORDS:-[]}"
	fi
	;;
*)
	if [ "$1" = events ]; then
		[ -z "${FAKE_FLAG:-}" ] || : >"$FAKE_FLAG"
		[ -z "${FAKE_EVENTS:-}" ] || cat "$FAKE_EVENTS"
		exec sleep "${FAKE_EVENTS_HOLD:-30}"
	fi
	;;
esac
FAKE
chmod +x "$BIN/rex"
export PATH="$BIN:$PATH"
B="$ROOT/build.sh"

rec() { printf '[{"state":"%s","updated_at":"x"}]' "$1"; }
ev() { # ev <id> <state>: one program_status_changed event line
	printf '{"type":"session_event","payload":{"session_id":"s","event":{"type":"block_event","payload":{"block_id":"b","name":"program_status_changed","payload":{"id":"%s","record":{"state":"%s","updated_at":"x"},"reason":"report"}}}}}\n' "$1" "$2"
}

# worker-state
for s in idle working done blocked error; do
	out=$(FAKE_RECORDS=$(rec $s) "$B" worker-state w-x 2>&1)
	[ "$out" = "$s" ]
	check "state: $s" $?
done
out=$(FAKE_RECORDS='[]' "$B" worker-state w-x 2>&1)
[ "$out" = unknown ]
check "state: no records -> unknown" $?
out=$(FAKE_RECORDS='[{"id":"build","state":"working","updated_at":"x"}]' "$B" worker-state w-x 2>&1)
[ "$out" = unknown ]
check "state: only child records -> unknown" $?
out=$(FAKE_RECORDS='[{"id":"build","state":"working","updated_at":"x"},{"state":"idle","updated_at":"x"}]' "$B" worker-state w-x 2>&1)
[ "$out" = idle ]
check "state: root record wins" $?
FAKE_NOSESSION=1 "$B" worker-state w-x >/dev/null 2>&1
[ $? -ne 0 ]
check "state: missing session fails" $?
"$B" worker-state main >/dev/null 2>&1
[ $? -ne 0 ]
check "state: name without w- rejected" $?
"$B" worker-state >/dev/null 2>&1
[ $? -ne 0 ]
check "state: no argument rejected" $?

# worker-wait
for s in idle done blocked error; do
	out=$(FAKE_RECORDS=$(rec $s) "$B" worker-wait w-x --for 5s 2>&1)
	[ "$out" = "$s" ]
	check "wait: already $s returns at once" $?
done
{ ev "" working; ev build done; ev "" done; } >"$SANDBOX/ev1"
out=$(FAKE_RECORDS=$(rec working) FAKE_EVENTS="$SANDBOX/ev1" "$B" worker-wait w-x --for 5s 2>&1)
[ "$out" = done ]
check "wait: working -> event -> done (child records ignored)" $?
{ ev "" working; ev "" blocked; } >"$SANDBOX/ev2"
out=$(FAKE_RECORDS=$(rec working) FAKE_EVENTS="$SANDBOX/ev2" "$B" worker-wait w-x --for 5s 2>&1)
[ "$out" = blocked ]
check "wait: blocked event ends the wait" $?
out=$(FAKE_RECORDS=$(rec working) "$B" worker-wait w-x --for 1s 2>&1)
rc=$?
[ "$out" = timeout ] && [ "$rc" -eq 0 ]
check "wait: deadline -> timeout, exit 0" $?
out=$(FAKE_RECORDS=$(rec working) FAKE_STATE_AFTER=done FAKE_FLAG="$SANDBOX/flag" "$B" worker-wait w-x --for 1s 2>&1)
[ "$out" = done ]
check "wait: change missed by the stream is caught by the final state check" $?
out=$(FAKE_RECORDS=$(rec working) FAKE_EVENTS_HOLD=0 "$B" worker-wait w-x --for 5s 2>&1)
rc=$?
[ "$rc" -ne 0 ]
check "wait: stream cut early -> error exit" $?
FAKE_NOSESSION=1 "$B" worker-wait w-x --for 1s >/dev/null 2>&1
[ $? -ne 0 ]
check "wait: missing session fails" $?
"$B" worker-wait main --for 1s >/dev/null 2>&1
[ $? -ne 0 ]
check "wait: name without w- rejected" $?
"$B" worker-wait w-x --for >/dev/null 2>&1
[ $? -ne 0 ]
check "wait: --for without value rejected" $?

# worker-kill
out=$("$B" worker-kill w-x 2>&1)
check "kill: w-x accepted" $?
"$B" worker-kill w-x calm-atoll >/dev/null 2>&1
[ $? -ne 0 ]
check "kill: two sessions rejected" $?
"$B" worker-kill calm-atoll >/dev/null 2>&1
[ $? -ne 0 ]
check "kill: name without w- rejected" $?

# event then immediate end of stream still prints the state
ev "" done >"$SANDBOX/ev3"
out=$(FAKE_RECORDS=$(rec working) FAKE_EVENTS="$SANDBOX/ev3" FAKE_EVENTS_HOLD=0 "$B" worker-wait w-x --for 5s 2>&1)
[ "$out" = done ]
check "wait: event then stream end -> done" $?

"$B" worker-wait w-x --for abc >/dev/null 2>&1
[ $? -ne 0 ]
check "wait: invalid duration rejected" $?

out=$(FAKE_RECORDS=$(rec working) "$B" worker-wait w-x --for 0 2>&1)
[ "$out" = timeout ]
check "wait: --for 0 -> timeout at once" $?
out=$(FAKE_RECORDS=$(rec working) FAKE_EVENTS="$SANDBOX/ev1" "$B" worker-wait w-x --for 08s 2>&1)
[ "$out" = done ]
check "wait: leading zero duration (08s) accepted" $?

# missing tools
mkdir -p "$SANDBOX/empty"
out=$(PATH="$SANDBOX/empty:/usr/bin:/bin" "$B" worker-state w-x 2>&1)
rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'rex'
check "state: rex missing -> clear error" $?
mkdir -p "$SANDBOX/nojq"
cp "$BIN/rex" "$SANDBOX/nojq/rex"
for t in bash env git dirname; do ln -sf "$(command -v $t)" "$SANDBOX/nojq/$t"; done
out=$(PATH="$SANDBOX/nojq" "$B" worker-state w-x 2>&1)
rc=$?
[ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'jq'
check "state: jq missing -> clear error" $?

# space-id is gone
out=$("$B" 2>&1)
printf '%s' "$out" | grep -q 'space-id'
[ $? -ne 0 ]
check "usage: space-id removed" $?
printf '%s' "$out" | grep -q 'worker-wait'
check "usage: worker-state/worker-wait listed" $?
exit $fail
