#!/usr/bin/env bash
# The console of a simulator given to the engine of its grid, on another machine: by the import once written (opensim import
# --simulator ... --grid-api URL --apply) and by opensim simulator console-handover, with a stand-in for the engine
# (tests/fixtures/w4os-api). What the engines do with it is theirs, tested there.
#
# Run with: composer test

OPENSIM="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/bin/opensim"

APPLIED='{"data":{"type":"imports","id":"demo.redoutable","attributes":{"kind":"simulator","mode":"apply","applied":true,"source":"/opt/opensim/etc/opensim.d/redoutable.ini","grid":"demo","simulator":"redoutable","slug":"demo.redoutable","core":"/core","config":"/etc/opensim/grids/demo/sims/demo.redoutable.ini","database":{"host":"localhost","name":"osredoutable","user":"opensim","kept":true},"ports":{"http":9250,"console":9254},"regions":[],"settings":[],"dropped":[],"report":"/etc/opensim/grids/demo/sims/demo.redoutable.import-report.txt","writes":["/etc/opensim/grids/demo/sims/demo.redoutable.ini"],"reminders":[]}}}'
REMOTE='{"data":{"type":"grids","id":"demo","attributes":{"nick":"demo","remote":true}}}'
LOCAL='{"data":{"type":"grids","id":"demo","attributes":{"nick":"demo","remote":false}}}'
GIVEN='{"data":{"type":"console-handovers","id":"demo.redoutable","attributes":{"simulator":"demo.redoutable","uri":"sim.example.org:9250","grid":"demo","api":"http://grid.example.org:8005/api","host":"sim.example.org","port":9254,"user":"console-sim","reachable":true}}}'
REFUSED='{"type":"urn:opensim:problem:grid-api-refused","title":"The engine of the grid refused","status":502,"code":"grid-api-refused","detail":"The engine of the grid answered 401: The operation needs an API key"}'
KEY=osk_test-key-never-shown

function set_up() {
	WORK="$(mktemp -d)"
	export HOME="$WORK" OPENSIM_SYSTEM_USER=
	unset OPENSIM_CONF OPENSIM_RC OPENSIM_GRID_API OPENSIM_GRID_API_KEY W4OS_RC_GIVEN
	mkdir -p "$WORK/etc"
	cat >"$WORK/.w4os.conf" <<-INI
		[Defaults]
		EtcRoot = $WORK/etc
		SystemUser =
	INI
	local fixtures
	fixtures="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/fixtures"
	mkdir -p "$WORK/engine/bin" "$WORK/engine/lib" "$WORK/replies"
	ln -s "$fixtures/w4os-api" "$WORK/engine/bin/w4os-api"
	cp "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../vendor/way4os/w4os-engine/lib" && pwd)/rc-helpers" "$WORK/engine/lib/rc-helpers"
	export OPENSIM_API="$WORK/engine/bin/w4os-api" ENGINE_REPLIES="$WORK/replies" ENGINE_LOG="$WORK/requests" ENGINE_CALLS="$WORK/calls"
	printf '[Network]\nhttp_listener_port = 9250\n' >"$WORK/redoutable.ini"
}

function tear_down() {
	rm -rf "$WORK"
}

# The replies of the engine, in the order it is asked
function engine_says() {
	local n=0 reply
	for reply in "$@"; do
		n=$((n + 1))
		printf '%s' "$reply" >"$ENGINE_REPLIES/$n.json"
	done
	rm -f "$ENGINE_REPLIES/.count" "$ENGINE_LOG" "$ENGINE_CALLS"
}

function test_the_import_into_a_grid_of_another_machine_gives_it_the_console_never_showing_the_key() {
	engine_says "$APPLIED" "$REMOTE" "$GIVEN"

	local out status=0
	out=$(OPENSIM_GRID_API_KEY=$KEY "$OPENSIM" import --simulator "$WORK/redoutable.ini" demo --grid-api http://grid.example.org:8005/api --apply </dev/null 2>&1) || status=$?

	assert_same "0" "$status"
	assert_same "POST /simulators/demo.redoutable/console-handover --data=-" "$(sed -n 3p "$ENGINE_CALLS")"
	assert_same '{"type":"console-handovers","attributes":{"api":"http://grid.example.org:8005/api","key":"'"$KEY"'"}}' "$(tail -n 1 "$ENGINE_LOG" | jq -c .data)"
	assert_contains "Console of demo.redoutable given to the engine of the grid demo: sim.example.org:9254, user console-sim, reached" "$out"
	assert_not_contains "$KEY" "$out"
}

function test_the_import_without_the_api_of_the_grid_says_how_to_give_the_console_later() {
	engine_says "$APPLIED" "$REMOTE"

	local out status=0
	out=$("$OPENSIM" import --simulator "$WORK/redoutable.ini" demo --apply </dev/null 2>&1) || status=$?

	assert_same "0" "$status"
	assert_same "2" "$(wc -l <"$ENGINE_CALLS" | tr -d ' ')"
	assert_contains "The engine of the grid cannot reach the console of demo.redoutable yet" "$out"
	assert_contains "opensim api-key create demo.redoutable" "$out"
	assert_contains "opensim simulator console-handover demo.redoutable --grid-api http://GRID_HOST:PORT/api" "$out"
}

function test_the_import_without_a_key_asks_nothing_of_the_grid_and_says_so() {
	engine_says "$APPLIED" "$REMOTE"

	local out
	out=$("$OPENSIM" import --simulator "$WORK/redoutable.ini" demo --grid-api http://grid.example.org:8005/api --apply </dev/null 2>&1)

	assert_same "2" "$(wc -l <"$ENGINE_CALLS" | tr -d ' ')"
	assert_contains "no key of its API was given" "$out"
	assert_contains "opensim simulator console-handover demo.redoutable --grid-api http://grid.example.org:8005/api" "$out"
}

function test_the_import_into_a_grid_of_this_machine_gives_nothing() {
	engine_says "$APPLIED" "$LOCAL"

	local out
	out=$(OPENSIM_GRID_API_KEY=$KEY "$OPENSIM" import --simulator "$WORK/redoutable.ini" demo --apply </dev/null 2>&1)

	assert_same "2" "$(wc -l <"$ENGINE_CALLS" | tr -d ' ')"
	assert_not_contains "Console of" "$out"
	assert_not_contains "console-handover" "$out"
}

function test_a_handover_refused_by_the_grid_is_an_error_that_says_how_to_do_it_again() {
	engine_says "$REFUSED"

	local out status=0
	out=$(OPENSIM_GRID_API_KEY=$KEY "$OPENSIM" simulator console-handover demo.redoutable --grid-api http://grid.example.org:8005/api </dev/null 2>&1) || status=$?

	assert_same "1" "$status"
	assert_contains "the console of demo.redoutable was not given to the grid: The engine of the grid answered 401" "$out"
	assert_contains "Again: opensim simulator console-handover demo.redoutable --grid-api http://grid.example.org:8005/api" "$out"
	assert_not_contains "$KEY" "$out"
}
