#!/usr/bin/env bash
# The completion of the opensim command: each position by what the usage of the command says it is (a grid, a simulator of that
# grid, a region, an instance, a file, a word of the usage), then its options. No list of its own: the usages are its source.
#
# Run with: composer test

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

function set_up() {
	WORK="$(mktemp -d)"
	local etc=$WORK/etc/opensim
	mkdir -p "$etc/grids/tender_tern/sims/tender_tern.welcome/regions" "$etc/grids/tender_tern/sims/tender_tern.sandbox_093/regions" "$etc/grids/other/sims" "$etc/opensim.d" "$etc/robust.d"
	touch "$etc/grids/tender_tern/sims/tender_tern.welcome.ini" "$etc/grids/tender_tern/sims/tender_tern.sandbox_093.ini" "$etc/grids/other/sims/other.plaza.ini"
	printf '[Welcome Area]\nRegionUUID = 1\n' >"$etc/grids/tender_tern/sims/tender_tern.welcome/regions/WelcomeArea.ini"
	printf '[Sandbox]\nRegionUUID = 2\n' >"$etc/grids/tender_tern/sims/tender_tern.sandbox_093/regions/Sandbox.ini"
	ln -s "$etc/grids/tender_tern/sims/tender_tern.welcome.ini" "$etc/opensim.d/tender_tern.welcome.ini"
	touch "$etc/robust.d/tender_tern.ini"
	export OPENSIM_ETC_DIRS=$etc OPENSIM_CLI_ROOT=$ROOT
	# shellcheck disable=SC1091
	source "$ROOT/share/bash-completion/opensim"
}

function tear_down() {
	rm -rf "$WORK"
}

# What the completion offers for the words given, the last one being typed: one a line, sorted
function offered() { # word...
	COMP_WORDS=(opensim "$@") COMP_CWORD=$#
	COMPREPLY=()
	_opensim
	printf '%s\n' ${COMPREPLY[@]+"${COMPREPLY[@]}"} | sort | tr '\n' ' ' | sed 's/ $//'
}

function test_the_first_word_is_a_command_of_the_suite() {
	assert_same "$(sed -n 's/^COMMANDOPTS=//p' "$ROOT/bin/opensim" | tr ',' '\n' | sort | tr '\n' ' ' | sed 's/ $//')" "$(offered '' | tr ' ' '\n' | grep -v '^--' | tr '\n' ' ' | sed 's/ $//')"
	assert_same "region rest restart restore" "$(offered re)"
}

function test_region_add_takes_a_grid_then_a_simulator_of_it_then_its_options() {
	assert_same "add remove set" "$(offered region '')"
	assert_same "other tender_tern" "$(offered region add '')"
	# The simulators of that grid, by their own names: never the grid again
	assert_same "sandbox_093 welcome" "$(offered region add tender_tern '')"
	assert_same "plaza" "$(offered region add other '')"
	assert_same "sandbox_093" "$(offered region add tender_tern sa)"
	# Its options, the ones of its usage
	assert_same "--apply --dump --existing --location --name --oar --port --roles --size" "$(offered region add tender_tern welcome '')"
	assert_same "--apply --dump --existing --location --oar --port --roles --size" "$(offered region add tender_tern welcome --name "New Place" --)"
	# Nothing to propose for a name to give; a file after an option that takes one
	assert_same "" "$(offered region add tender_tern welcome --name '')"
	touch "$WORK/garden.oar"
	assert_same "$WORK/garden.oar" "$(offered region add tender_tern welcome --oar "$WORK/gar")"
}

function test_region_set_and_remove_take_a_grid_then_a_region_of_it() {
	assert_same "other tender_tern" "$(offered region set '')"
	assert_same "Sandbox Welcome\ Area" "$(offered region set tender_tern '')"
	assert_same "Welcome\ Area" "$(offered region remove tender_tern Wel)"
	assert_same "--owner --roles" "$(offered region set tender_tern Sandbox '')"
	assert_same "--apply" "$(offered region remove tender_tern Sandbox '')"
}

function test_simulator_add_takes_a_grid_then_a_name_to_give_then_its_options() {
	assert_same "add console-handover" "$(offered simulator '')"
	assert_same "other tender_tern" "$(offered simulator add '')"
	assert_same "" "$(offered simulator add tender_tern '')"
	assert_contains "--region" "$(offered simulator add tender_tern North '')"
	assert_contains "--owner" "$(offered simulator add tender_tern North --region Garden --)"
	assert_not_contains "--region" "$(offered simulator add tender_tern North --region Garden --)"
	# The console given to the grid of another machine: the instances of this machine, then its option
	assert_contains "tender_tern.welcome" "$(offered simulator console-handover '')"
	assert_same "--grid-api" "$(offered simulator console-handover tender_tern.welcome --)"
}

function test_the_commands_of_the_instances_take_instances() {
	assert_same "tender_tern tender_tern.welcome" "$(offered start '')"
	assert_same "tender_tern tender_tern.welcome" "$(offered console '')"
	assert_same "now tender_tern tender_tern.welcome" "$(offered stop '')"
	assert_same "--full --robust --simulators" "$(offered restart --)"
	# Every instance to enable, the ones that are not too; a grid then one of its features
	assert_contains "tender_tern.sandbox_093" "$(offered enable '')"
	assert_contains "other" "$(offered enable '')"
	assert_contains "economy" "$(offered enable tender_tern '')"
	assert_contains "search" "$(offered enable tender_tern '')"
}

function test_the_commands_of_a_grid_take_a_grid_then_what_their_usage_says() {
	assert_same "other tender_tern" "$(offered settings '')"
	assert_same "other tender_tern" "$(offered address '')"
	assert_same "--apply --host --port --site --website" "$(offered address tender_tern '')"
	assert_same "--author --page --search" "$(offered posts tender_tern --)"
	assert_contains "tender_tern" "$(offered backup '')"
	assert_same "sandbox_093 welcome" "$(offered backup tender_tern '')"
	assert_same "iar oar" "$(offered save '')"
	assert_same "other tender_tern" "$(offered load oar '')"
}

function test_web_takes_a_grid_or_an_action_then_what_the_action_takes() {
	assert_same "api check other paths set show site snippet tender_tern" "$(offered web '')"
	assert_same "api check paths set show site snippet" "$(offered web tender_tern '')"
	assert_same "apache caddy nginx" "$(offered web tender_tern api '')"
	assert_same "apache caddy nginx" "$(offered web snippet '')"
	assert_same "--docroot --install --port --socket --web-group" "$(offered web tender_tern api caddy --)"
	assert_same "--address --edit-vhosts --install --vhosts" "$(offered web tender_tern site --)"
}

function test_import_and_restore_take_files_and_the_options_of_their_usage() {
	touch "$WORK/OpenSim.ini" "$WORK/backup.tar.gz"
	assert_same "$WORK/OpenSim.ini" "$(offered import --simulator "$WORK/Open")"
	assert_contains "--grid-settings" "$(offered import --)"
	assert_contains "--robust" "$(offered import --)"
	assert_contains "$WORK/backup.tar.gz" "$(offered restore "$WORK/back")"
	assert_same "--apply" "$(offered restore "$WORK/backup.tar.gz" --)"
}

function test_no_usage_has_two_bare_values_side_by_side_that_read_as_one() {
	local file line bad=
	for file in "$ROOT"/libexec/*; do
		while IFS= read -r line; do
			# A name of several words is quoted, a value of one word is one word: GRID NAME never stands for two values
			[[ ! "$line" =~ (^|[[:space:]\[])(GRID|SIMULATOR|REGION|AVATAR|OWNER)\ NAME([[:space:]\]]|$) ]] || bad+="${file##*/}: $line"$'\n'
		done < <(_opensim_usage "${file##*/}")
	done
	assert_same "" "$bad"
	assert_contains 'opensim simulator add GRID "SIMULATOR NAME" --region "REGION NAME"' "$(_opensim_usage simulator)"
	assert_contains 'opensim region add GRID SIMULATOR --name "REGION NAME"' "$(_opensim_usage region)"
	# What GRID takes is said under the usages of a command that takes one
	assert_contains "GRID: the nick of a grid or its name" "$("$ROOT/bin/opensim" region --help 2>&1)"
}
