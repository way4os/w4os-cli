#!/usr/bin/env bash
# opensim setup, with a stand-in for the engine (tests/fixtures/w4os-api) that replays screens: the loop draws a screen, sends it back
# filled with the button pressed, and does the action it gets. What the screens say is the engine's business, tested there.
#
# Run with: composer test

OPENSIM="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/bin/opensim"
SETUP_CONFIG=
ENGINE_CAPABILITIES='{"data":{"attributes":{"capabilities":["prepare","apply_prepared","existing_region"]}}}'

# The screens of the engine, as it gives them
MENU='{"data":{"attributes":{"action":"screen","kind":"menu","name":"type","title":"OpenSim setup","text":"","notice":"","items":[{"key":"grid","label":"Grid","note":""},{"key":"standalone","label":"Standalone","note":""},{"key":"speculoos","label":"Speculoos","note":"not implemented"}],"value":"","buttons":{"next":"OK","back":"Quit"},"state":"s1"}}}'
FORM='{"data":{"attributes":{"action":"screen","kind":"form","title":"Grid","text":"","notice":"","fields":[{"name":"name","label":"Grid name","value":"Amy","secret":false},{"name":"password","label":"Password","value":"","secret":true}],"buttons":{"next":"OK","back":"Back"},"state":"s2"}}}'
CHECKS='{"data":{"attributes":{"action":"screen","kind":"checks","title":"Options","text":"","notice":"","items":[{"name":"ssl","label":"SSL","checked":false,"note":"not implemented"},{"name":"hypergrid","label":"Hypergrid","checked":true,"note":""}],"buttons":{"next":"OK","back":"Back"},"state":"s3"}}}'
REVIEW='{"data":{"attributes":{"action":"screen","kind":"review","title":"Review","text":"","notice":"","rows":[{"section":"grid","label":"Grid name","value":"Amy"},{"section":"grid","label":"Login URI","value":"http://amy.example.org:8002"},{"section":"options","label":"Hypergrid","value":"yes"}],"buttons":{"next":"Install","back":"Back"},"state":"s4"}}}'
QUIT='{"data":{"attributes":{"action":"quit","message":"Grid name:  Amy\nWritten in /etc/opensim/grids/amy."}}}'
ABORT='{"data":{"attributes":{"action":"abort","error":"Cancelled"}}}'
DATABASE_FORM='{"data":{"attributes":{"action":"screen","kind":"form","title":"Database","text":"","notice":"","fields":[{"name":"database_host","label":"Database host","value":"localhost","secret":false},{"name":"database_name","label":"Database name","value":"opensim","secret":false},{"name":"database_user","label":"Database user","value":"opensim","secret":false},{"name":"database_password","label":"Database password","value":"db-pass","secret":true},{"name":"admin_user","label":"Administrator","value":"","secret":false},{"name":"admin_password","label":"Administrator password","value":"","secret":true}],"buttons":{"next":"OK","back":"Back"},"state":"database-state"}}}'

function set_up() {
	WORK="$(mktemp -d)"
	export HOME="$WORK"
	export OPENSIM_SYSTEM_USER=
	unset OPENSIM_CONF OPENSIM_RC OPENSIM_DB_HOST OPENSIM_DB_USER OPENSIM_DB_PASS OPENSIM_DB_ADMIN_USER OPENSIM_DB_ADMIN_PASS
	mkdir -p "$WORK/etc"
	cat >"$WORK/.w4os.conf" <<-INI
		[Defaults]
		EtcRoot = $WORK/etc
		SystemUser =
	INI
	local fixtures
	fixtures="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/fixtures"
	mkdir -p "$WORK/engine/bin" "$WORK/engine/lib"
	ln -s "$fixtures/w4os-api" "$WORK/engine/bin/w4os-api"
	cp "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../vendor/way4os/w4os-engine/lib" && pwd)/rc-helpers" "$WORK/engine/lib/rc-helpers"
	export OPENSIM_API="$WORK/engine/bin/w4os-api"
	export ENGINE_REPLIES="$WORK/replies" ENGINE_LOG="$WORK/requests"
	mkdir -p "$ENGINE_REPLIES"
}
function tear_down() {
	rm -rf "$WORK"
}

# The engine gives these replies, one for each call
function engine_says() {
	local n=0 reply
	rm -f "$ENGINE_REPLIES"/* "$ENGINE_REPLIES"/.count "$ENGINE_LOG"
	for reply in "$@"; do
		printf '%s' "$reply" >"$ENGINE_REPLIES/$((++n)).json"
	done
}

function engine_prepares() {
	engine_says "$@"
	local file reply
	for file in "$ENGINE_REPLIES"/*.json; do
		reply=$(jq '.data.attributes.mode = "prepare"' "$file")
		printf '%s\n' "$reply" >"$file"
	done
}

# The requests the engine got: one thing of the n-th (jq filter)
function request() { # n filter
	sed -n "${1}p" "$ENGINE_LOG" | jq -r ".data.attributes$2"
}

# opensim setup with these lines as the answers, in plain text (a form is a list, a number changes one answer)
function setup_with() {
	printf '%s\n' "$@" >"$WORK/answers"
	(
		exec 7<"$WORK/answers"
		export FE_INPUT_FD=7 FE_TTY="$WORK/none" OPENSIM_SETUP_UI=plain
		if [[ -n "$SETUP_CONFIG" ]]; then
			"$OPENSIM" setup --config "$SETUP_CONFIG" 2>&1
		else
			"$OPENSIM" setup 2>&1
		fi
	)
}

# A dialog that answers what $DIALOG_ANSWERS lists, one line each: the exit code, a colon, what it prints (\n for a new line)
function make_fake_dialog() {
	mkdir -p "$WORK/bin"
	cat >"$WORK/bin/dialog" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$DIALOG_LOG"
echo "rc: $(tr '\n' ';' <"$DIALOGRC")" >>"$DIALOG_LOG"
answer=$(head -n 1 "$DIALOG_ANSWERS")
sed -i.bak 1d "$DIALOG_ANSWERS" && rm -f "$DIALOG_ANSWERS.bak"
code=${answer%%:*}
text=${answer#*:}
while [ $# -gt 0 ]; do [ "$1" = --output-fd ] && fd=$2; shift; done
[ -n "${fd:-}" ] && [ -n "$text" ] && printf '%b' "$text" >&"$fd"
exit "$code"
FAKE
	chmod +x "$WORK/bin/dialog"
	export DIALOG_LOG="$WORK/dialog.log" DIALOG_ANSWERS="$WORK/dialog.answers"
}

# opensim setup with dialog (the fake one) and no terminal
function setup_with_dialog() {
	(
		export PATH="$WORK/bin:$PATH" OPENSIM_SETUP_UI=dialog FE_TTY=/dev/null FE_SCREEN=/dev/null
		"$OPENSIM" setup 2>&1
	)
}

function test_setup_screens_drawn_and_sent_back_filled() {
	local out
	engine_says "$MENU" "$FORM" "$CHECKS" "$REVIEW" "$QUIT"
	out=$(setup_with 2 1 "My Island" 2 secret123 "" c "" no "" "")
	assert_contains "Grid name:  Amy" "$out"
	assert_contains "Written in /etc/opensim/grids/amy." "$out"
	# The first request asks for the first screen, the others carry the state of the screen before and its answers
	assert_equals "" "$(request 1 .state)"
	assert_equals "next" "$(request 1 .button)"
	assert_equals "s1" "$(request 2 .state)"
	assert_equals '{"type":"standalone"}' "$(request 2 '.answers | tojson')"
	assert_equals "s2" "$(request 3 .state)"
	assert_equals '{"name":"My Island","password":"secret123"}' "$(request 3 '.answers | tojson')"
	assert_equals '{"ssl":false,"hypergrid":false}' "$(request 4 '.answers | tojson')"
	assert_equals "s4" "$(request 5 .state)"
	assert_equals "next" "$(request 5 .button)"
	assert_equals 5 "$(grep -c '' "$ENGINE_LOG")"
}

function test_setup_prepare_saves_answers_without_system_setup() {
	local config=$WORK/prepared.json
	engine_prepares "$MENU" "$FORM" "$CHECKS" "$REVIEW" "$DATABASE_FORM" \
		'{"data":{"attributes":{"action":"prepared","configuration":{"answers":{"type":"grid","name":"Example","admin_password":"test-secret"},"setup":{"grid":{"nick":"example"}}},"message":"Setup configuration prepared."}}}'
	printf '%s\n' 1 '' '' '' '' >"$WORK/answers"
	assert_exec "FE_INPUT_FD=7 FE_TTY='$WORK/none' OPENSIM_SETUP_UI=plain OPENSIM_SYSTEM_USER=nobody OPENSIM_ETC_ROOT='$WORK/missing' '$OPENSIM' setup --prepare '$config' 7<'$WORK/answers'" \
		--stdout "Setup configuration saved in $config"
	assert_file_exists "$config"
	assert_equals 'Example' "$(jq -r .answers.name "$config")"
	assert_equals 'test-secret' "$(jq -r .answers.admin_password "$config")"
	assert_equals 0 "$(jq -s '[.[] | select(.data.attributes.mode != "prepare")] | length' "$ENGINE_LOG")"
	assert_directory_not_exists "$WORK/missing"
	if [[ $(uname) == Darwin ]]; then
		assert_equals 600 "$(stat -f '%Lp' "$config")"
	else
		assert_equals 600 "$(stat -c '%a' "$config")"
	fi
}

function test_setup_prepare_cancellation_preserves_existing_file() {
	local config=$WORK/prepared.json
	printf '%s\n' 'keep this configuration' >"$config"
	engine_prepares "$MENU" '{"data":{"attributes":{"action":"abort","error":"Cancelled"}}}'
	printf '%s\n' ':quit' >"$WORK/answers"
	assert_exec "FE_INPUT_FD=7 FE_TTY='$WORK/none' OPENSIM_SETUP_UI=plain '$OPENSIM' setup --prepare='$config' 7<'$WORK/answers' 2>&1" \
		--exit 1 --stdout-contains 'Cancelled'
	assert_equals 'keep this configuration' "$(cat "$config")"
}

function test_setup_prepare_rejects_an_older_engine_before_confirmation() {
	engine_says "$MENU"
	assert_exec "FE_TTY='$WORK/none' OPENSIM_SETUP_UI=plain '$OPENSIM' setup --prepare '$WORK/prepared.json' 2>&1" \
		--exit 1 --stdout-contains 'engine does not support setup preparation'
	assert_file_not_exists "$WORK/prepared.json"
	assert_equals 1 "$(cat "$ENGINE_REPLIES/.count")"
}

function test_setup_prepare_rejects_invalid_output_without_replacing_file() {
	local config=$WORK/prepared.json
	printf '%s\n' 'keep this configuration' >"$config"
	engine_prepares '{"data":{"attributes":{"action":"prepared","configuration":{"answers":"invalid"}}}}'
	assert_exec "'$OPENSIM' setup --prepare '$config' 2>&1" \
		--exit 1 --stdout-contains 'invalid setup configuration'
	assert_equals 'keep this configuration' "$(cat "$config")"
}

function test_setup_applies_prepared_config_without_questions() {
	local config=$WORK/prepared.json
	printf '%s\n' '{"version":1,"identity":"example","answers":{"type":"grid","password":"secret"},"setup":{}}' >"$config"
	chmod 600 "$config"
	engine_says "$QUIT"
	assert_exec "OPENSIM_SETUP_CONFIG_FILE='$WORK/ignored.json' OPENSIM_DB_ADMIN_USER=example_admin OPENSIM_DB_ADMIN_PASS=admin-fixture FE_TTY='$WORK/none' '$OPENSIM' setup --apply '$config' </dev/null" --stdout-contains 'Grid name:'
	assert_equals example "$(request 1 .configuration.identity)"
	assert_equals secret "$(request 1 .configuration.answers.password)"
	assert_equals example_admin "$(request 1 .configuration.answers.admin_user)"
	assert_equals admin-fixture "$(request 1 .configuration.answers.admin_password)"
	assert_equals 1 "$(cat "$ENGINE_REPLIES/.count")"
}

function test_setup_apply_rejects_a_questionnaire_response() {
	local config=$WORK/prepared.json
	printf '%s\n' '{"version":1,"identity":"example","answers":{},"setup":{}}' >"$config"
	engine_says "$MENU"
	assert_exec "FE_TTY='$WORK/none' '$OPENSIM' setup --apply='$config' </dev/null 2>&1" --exit 1 --stdout-contains 'could not apply the prepared configuration'
	assert_equals 1 "$(cat "$ENGINE_REPLIES/.count")"
}

function test_setup_apply_transfers_private_config_before_elevation() {
	local config=$WORK/prepared.json
	printf '%s\n' '{"version":1,"identity":"example","answers":{},"setup":{}}' >"$config"
	chmod 600 "$config"
	mkdir -p "$WORK/bin"
	cat >"$WORK/bin/sudo" <<-SUDO
	#!/usr/bin/env bash
	cat >"$WORK/received-config"
	SUDO
	chmod +x "$WORK/bin/sudo"
	assert_exec "PATH='$WORK/bin:$PATH' OPENSIM_SYSTEM_USER=nobody '$OPENSIM' setup --apply '$config'"
	assert_equals "$(cat "$config")" "$(cat "$WORK/received-config")"
}

function test_setup_adoption_requires_engine_support_before_apply() {
	local config=$WORK/prepared.json
	cat >"$config" <<'JSON'
{"version":1,"identity":"example.existing","answers":{"existing_region":"[Existing]\nRegionUUID=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee\nLocation=120,130\nInternalPort=9101\n"},"setup":{}}
JSON
	engine_says "$QUIT"
	assert_exec "'$OPENSIM' setup --apply '$config' </dev/null 2>&1" --exit 1 --stdout-contains 'engine does not support existing-region setup'
	assert_equals 1 "$(cat "$ENGINE_REPLIES/.count")"
}

function test_setup_prepares_an_existing_region_file() {
	local region=$WORK/existing.ini config=$WORK/prepared.json prepared
	cat >"$region" <<'INI'
[Existing Island]
RegionUUID = aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
Location = 120,130
InternalPort = 9101
INI
	prepared=$(jq -cn --rawfile region "$region" '{data:{attributes:{action:"prepared",configuration:{version:1,identity:"example.existing_island",answers:{type:"simulator",existing_region:$region},setup:{}}}}}')
	engine_prepares "$ENGINE_CAPABILITIES" "$MENU" "$FORM" "$REVIEW" "$DATABASE_FORM" "$prepared"
	printf '\n\n\n' >"$WORK/answers"
	assert_exec "FE_INPUT_FD=7 FE_TTY='$WORK/none' OPENSIM_SETUP_UI=plain '$OPENSIM' setup --region-config '$region' --prepare '$config' 7<'$WORK/answers'" --stdout-contains 'Setup configuration saved'
	assert_equals simulator "$(request 3 .answers.type)"
	assert_equals "$(cat "$region")" "$(request 3 .answers.existing_region)"
	assert_equals "$(cat "$region")" "$(jq -r .answers.existing_region "$config")"
}

function test_setup_rejects_an_unreadable_region_file() {
	engine_prepares "$MENU"
	assert_exec "'$OPENSIM' setup --region-config='$WORK/missing.ini' --prepare '$WORK/setup.json' 2>&1" --exit 1 --stdout-contains 'cannot read region configuration'
	assert_file_not_exists "$ENGINE_REPLIES/.count"
}

function make_setup_sudo_executor() {
	mkdir -p "$WORK/bin"
	cat >"$WORK/bin/sudo" <<'SUDO'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SUDO_LOG"
[[ "$1" != -u ]] || shift 2
preserved=
if [[ "$1" == --preserve-env=* ]]; then preserved=${1#*=}; shift; fi
[[ ",$preserved," == *,OPENSIM_API,* ]] || unset OPENSIM_API
exec "$@"
SUDO
	chmod +x "$WORK/bin/sudo"
}

function test_setup_stages_private_inputs_before_elevation() {
	local config=$WORK/answers.json region=$WORK/region.ini
	printf '%s\n' '{"type":"simulator","name":"Existing"}' >"$config"
	printf '%s\n' '[Existing]' 'RegionUUID = aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee' >"$region"
	chmod 600 "$config" "$region"
	make_setup_sudo_executor
	engine_says "$ENGINE_CAPABILITIES" "$QUIT"
	assert_exec "SUDO_LOG='$WORK/sudo.log' PATH='$WORK/bin:$PATH' OPENSIM_SYSTEM_USER=nobody '$OPENSIM' setup --config '$config' --region-config '$region' </dev/null" --stdout-contains 'Grid name:'
	local forwarded
	forwarded=$(cat "$WORK/sudo.log")
	assert_not_contains "$config" "$forwarded"
	assert_not_contains "$region" "$forwarded"
	local staged
	staged=$(sed -n 's#.*\(/tmp/opensim-setup\.[^ /]*\)/input-[0-9]*.*#\1#p' "$WORK/sudo.log" | head -n 1)
	assert_not_empty "$staged"
	assert_directory_not_exists "$staged"
}

function test_setup_keeps_engine_override_when_elevating() {
	make_setup_sudo_executor
	engine_says "$QUIT"
	assert_exec "SUDO_LOG='$WORK/sudo.log' PATH='$WORK/bin:$PATH' OPENSIM_SYSTEM_USER=nobody '$OPENSIM' setup </dev/null" --stdout-contains 'Grid name:'
	assert_equals 1 "$(cat "$ENGINE_REPLIES/.count")"
}

function test_setup_preflights_private_inputs_before_copying() {
	local config=$WORK/answers.json
	printf '%s\n' '{"type":"simulator"}' >"$config"
	make_setup_sudo_executor
	engine_says "$QUIT"
	assert_exec "SUDO_LOG='$WORK/sudo.log' PATH='$WORK/bin:$PATH' OPENSIM_SYSTEM_USER=nobody '$OPENSIM' setup --config '$config' --region-config '$WORK/missing.ini' </dev/null 2>&1" --exit 1 --stdout-contains 'cannot read setup input'
	assert_file_not_exists "$WORK/sudo.log"
	assert_file_not_exists "$ENGINE_REPLIES/.count"
}

function test_setup_apply_reads_unexported_admin_settings() {
	local config=$WORK/prepared.json
	printf '%s\n' '{"version":1,"identity":"example","answers":{},"setup":{}}' >"$config"
	cat >"$WORK/.opensimrc" <<'RC'
OPENSIM_DB_ADMIN_USER=example_admin
OPENSIM_DB_ADMIN_PASS=admin-fixture
RC
	engine_says "$QUIT"
	assert_exec "'$OPENSIM' setup --apply '$config' </dev/null" --stdout-contains 'Grid name:'
	assert_equals example_admin "$(request 1 .configuration.answers.admin_user)"
	assert_equals admin-fixture "$(request 1 .configuration.answers.admin_password)"
}

function test_setup_config_selects_type_and_prefills_answers() {
	local out
	SETUP_CONFIG=$WORK/setup.json
	cat >"$WORK/setup.json" <<'JSON'
{"type":"grid","name":"Config Grid","password":"secret-pass","hypergrid":false}
JSON
	engine_says "$MENU" "$FORM" "$CHECKS" "$REVIEW" "$QUIT"
	out=$(setup_with '' no no '')
	assert_contains 'Grid name:  Amy' "$out"
	assert_equals 'grid' "$(request 2 '.answers.type')"
	assert_equals 'Config Grid' "$(request 3 '.answers.name')"
	assert_equals 'secret-pass' "$(request 3 '.answers.password')"
	assert_equals false "$(request 4 '.answers.hypergrid')"
	SETUP_CONFIG=
}

function test_setup_config_gives_false_and_zero_as_they_are_and_a_boolean_as_yes_or_no() {
	local out form
	SETUP_CONFIG=$WORK/setup.json
	printf '{"type":"grid","site":false,"ports":0}\n' >"$WORK/setup.json"
	form=$(jq -c '.data.attributes.fields += [{"name":"site","label":"Website","value":"yes","secret":false,"options":{"yes":"Yes","no":"No"}},{"name":"ports","label":"Ports","value":"9000","secret":false}]' <<<"$FORM")
	engine_says "$MENU" "$form" "$QUIT"
	out=$(setup_with '' no no '')
	assert_equals 'no' "$(request 3 '.answers.site')"
	assert_equals '0' "$(request 3 '.answers.ports')"
	SETUP_CONFIG=
}

function test_setup_screens_mark_unimplemented_options_properly() {
	local out notice
	notice=$(jq -c '.data.attributes.notice = "Error: Avatar name invalid (First Last)"' <<<"$FORM")
	engine_says "$MENU" "$notice" "$ABORT"
	out=$(setup_with 1 "" :quit) || true
	assert_contains "Error: Avatar name invalid (First Last)" "$out"
	assert_contains "3) Speculoos (not implemented)" "$out"
}

function test_unimplemented_options_properly_marked_as_not_implemented() {
	local out
	engine_says "$CHECKS" "$ABORT"
	out=$(setup_with c "" "") || true
	assert_contains "SSL (not implemented) [no]" "$out"
	assert_contains "Hypergrid [yes]" "$out"
}

function test_the_options_are_shown_on_one_line_and_kept_with_enter() {
	local out
	engine_says "$CHECKS" "$ABORT"
	out=$(setup_with "") || true
	assert_contains "? Options (Enter keeps them, c to choose): [ ] SSL (not implemented) [x] Hypergrid" "$out"
	assert_not_contains "Hypergrid [yes]" "$out"
	assert_equals '{"ssl":false,"hypergrid":true}' "$(request 2 '.answers | tojson')"
}

function test_the_review_changes_a_line_through_the_engine_then_asks_start() {
	local out review
	review='{"data":{"attributes":{"action":"screen","kind":"review","title":"Review","text":"","notice":"","state":"s","buttons":{"next":"Start","back":"Back"},"rows":[{"section":"Grid","label":"Name","value":"Example Grid (example)","name":"name","current":"Example Grid"},{"section":"Grid","label":"Private port","value":"8003","name":"private_port","current":"8003"},{"section":"Simulator","label":"Region","value":"Welcome at 8002,8002"}]}}}'
	engine_says "$review" "$review" "$ABORT"
	# The second line changed, then Enter and the start
	out=$(setup_with 2 8113 "" y) || true
	assert_contains $'Review\n  Grid\n    1) Name                 Example Grid (example)\n    2) Private port         8003\n  Simulator\n    3) Region               Welcome at 8002,8002' "$out"
	assert_contains "? Start? [Y/n]" "$out"
	assert_equals '{"private_port":"8113"}' "$(request 2 '.answers | tojson')"
	assert_equals 'edit' "$(request 2 '.button')"
	assert_equals 'next' "$(request 3 '.button')"
}

function test_a_name_of_the_engine_is_not_mistaken_for_a_name_of_variable() {
	local out checks
	checks=$(jq -c '.data.attributes.items += [{"name":"economy-gloebit","label":"Economy: Gloebit","checked":false,"note":""}]' <<<"$CHECKS")
	engine_says "$checks" "$ABORT"
	out=$(setup_with c "" "" yes) || true
	assert_not_contains "variable" "$out"
	assert_equals '{"ssl":false,"hypergrid":true,"economy-gloebit":true}' "$(request 2 '.answers | tojson')"
}

function test_form_passwords_are_hidden() {
	local out
	engine_says "$MENU" "$FORM" "$ABORT"
	out=$(setup_with 1 2 secret123 "") || true
	assert_not_contains "secret123" "$out"
	assert_contains "********" "$out"
}

function test_saved_database_admin_credentials_are_sent_to_the_engine() {
	local out
	cat <<-OPENSIM_RC >"$HOME/.opensimrc"
		export OPENSIM_DB_HOST=localhost
		export OPENSIM_DB_USER=opensim
		export OPENSIM_DB_PASS=app-secret
		export OPENSIM_DB_ADMIN_USER=opensim_admin
		export OPENSIM_DB_ADMIN_PASS=saved-secret
	OPENSIM_RC
	engine_says "$DATABASE_FORM" "$QUIT"
	out=$(setup_with "")
	assert_equals "opensim_admin" "$(request 2 '.answers.admin_user')"
	assert_equals "saved-secret" "$(request 2 '.answers.admin_password')"
	assert_contains "opensim_admin" "$out"
	assert_contains "Administrator password" "$out"
	assert_contains "********" "$out"
	assert_not_contains "saved-secret" "$out"
}

function test_the_review_is_confirmed_with_the_kept_host_and_admin_never_a_database_user() {
	local out
	cat <<-OPENSIM_RC >"$HOME/.opensimrc"
		export OPENSIM_DB_HOST=localhost
		export OPENSIM_DB_USER=opensim
		export OPENSIM_DB_PASS=app-secret
		export OPENSIM_DB_ADMIN_USER=opensim_admin
		export OPENSIM_DB_ADMIN_PASS=saved-secret
	OPENSIM_RC
	engine_says "$MENU" "$FORM" "$CHECKS" "$REVIEW" "$QUIT"
	out=$(setup_with 1 "" no yes "" "")
	assert_equals "localhost" "$(request 5 '.answers.database_host')"
	# The database user is the one the scenario asked: the kept one is the engine's to propose, never sent over it
	assert_equals "null" "$(request 5 '.answers.database_user')"
	assert_equals "null" "$(request 5 '.answers.database_password')"
	assert_equals "opensim_admin" "$(request 5 '.answers.admin_user')"
	assert_equals "saved-secret" "$(request 5 '.answers.admin_password')"
	assert_not_contains "saved-secret" "$out"
}

function test_dialog_is_only_selected_when_the_terminal_is_wide_enough() {
	local ui="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/src/lib/ui"
	assert_exec "bash -c 'source \"\$1\"; fe_dialog_fits_terminal 78' _ '$ui'"
	assert_exec "bash -c 'source \"\$1\"; fe_dialog_fits_terminal 37' _ '$ui'" --exit 1
	assert_exec "bash -c 'source \"\$1\"; fe_dialog_fits_terminal unknown' _ '$ui'" --exit 1
}

function test_database_admin_credentials_can_be_entered_without_opensimrc() {
	local out
	engine_says "$DATABASE_FORM" "$QUIT"
	out=$(setup_with 5 opensim_admin 6 interactive-secret "")
	assert_equals "opensim_admin" "$(request 2 '.answers.admin_user')"
	assert_equals "interactive-secret" "$(request 2 '.answers.admin_password')"
	assert_not_contains "interactive-secret" "$out"
}

function test_a_password_is_sent_and_tried_as_it_was_typed_whatever_its_characters() {
	local out secret='p@$$ "w'"'"'or\d!#%&*<>;|é' bin=$WORK/sqlbin step
	# Typed in a form
	engine_says "$DATABASE_FORM" "$QUIT"
	out=$(setup_with 6 "$secret" "")
	assert_same "$secret" "$(request 2 '.answers.admin_password')"
	# Tried by the step of the DB admin user: the client is given it whole
	mkdir -p "$bin"
	printf '#!/usr/bin/env bash\n[[ "$1" == -u ]] && printf "%%s" "${MYSQL_PWD:-}" >"%s/tried"\nexit 0\n' "$WORK" >"$bin/mariadb"
	chmod +x "$bin/mariadb"
	step=$(jq -cn --arg password "$secret" '{data: {attributes: {action: "step", step: {name: "db-admin", root: true, label: "DB admin user", number: 1, count: 1, args: {user: "kept_admin", password: $password}}, labels: ["DB admin user"], state: "s9"}}}')
	engine_says "$step" "$QUIT"
	PATH="$bin:$PATH" OPENSIM_RC="$WORK/rc" setup_with >/dev/null 2>&1 || true
	assert_same "$secret" "$(cat "$WORK/tried")"
	assert_same "$secret" "$(bash -c 'source "$1"; printf %s "$OPENSIM_DB_ADMIN_PASS"' _ "$WORK/rc")"
}

function test_a_form_in_lines_says_how_to_leave_it_and_leaves_without_an_error() {
	local out status=0
	engine_says "$DATABASE_FORM" '{"data":{"attributes":{"action":"abort","code":4,"stopped":true,"error":"Stopped at your request."}}}'
	out=$(setup_with :q 2>&1) || status=$?
	assert_contains "Enter to continue, :q to quit]" "$out"
	assert_equals quit "$(request 2 .button)"
	assert_same 4 "$status"
	assert_contains "Stopped at your request." "$out"
	assert_not_contains "ERROR" "$out"
}

function test_button_processing_is_left_to_the_engine_for_processing() {
	engine_says "$MENU" "$FORM" "$CHECKS" "$FORM" "$ABORT"
	setup_with 1 "" :back "" >/dev/null || true
	assert_equals "back" "$(request 4 .button)"
	assert_equals "s3" "$(request 4 .state)"
}

function test_quit_button_is_present() {
	engine_says "$MENU" "$ABORT"
	setup_with :quit >/dev/null || true
	assert_equals "quit" "$(request 2 .button)"
}

function test_abort_ends_with_the_error_of_the_engine_and_a_failure() {
	local out status=0
	engine_says "$ABORT"
	out=$(setup_with) || status=$?
	assert_contains "Cancelled" "$out"
	assert_exit_code 1 '' "$status"
}

function test_quit_ends_with_its_message_and_a_success() {
	local out status=0
	engine_says "$QUIT"
	out=$(setup_with) || status=$?
	assert_contains "Written in /etc/opensim/grids/amy." "$out"
	assert_exit_code 0 '' "$status"
}

function test_invalid_reply_from_engine_ends_the_setup_with_error() {
	local out status=0
	engine_says "not json at all"
	out=$(setup_with) || status=$?
	assert_contains "does not answer as it should" "$out"
	assert_exit_code 1 '' "$status"
}

function test_unknown_screen_ends_the_setup_with_error() {
	local out status=0
	engine_says "$(jq -c '.data.attributes.kind = "carousel"' <<<"$MENU")"
	out=$(setup_with) || status=$?
	assert_contains "screen this command does not know: carousel" "$out"
	assert_exit_code 1 '' "$status"
}

# Does not belong in setup tests
# function test_missing_command_triggers_usage_message() {
# 	local out
# 	out=$("$OPENSIM" 2>&1)
# 	assert_contains "usage: opensim" "$out"
# 	assert_contains "setup" "$out"
# }

# Does not belong in setup tests
# function test_help_option_triggers_help_message() {
# 	# Currently setup --help shows the general usage, not the subcommand usage
# 	# This test confirms the current behavior
# 	assert_contains "usage: opensim" "$("$OPENSIM" setup --help 2>&1)"
# }

function test_screen_title_describes_the_current_step() {
	local out log
	make_fake_dialog
	engine_says "$MENU" "$FORM" "$CHECKS" "$REVIEW" "$QUIT"
	# The review started with its own button (the one named by the engine: Install)
	printf '%s\n' '0:standalone' '0:My Island\nsecret123\n' '0:c_hypergrid\n' '3:' >"$DIALOG_ANSWERS"
	out=$(setup_with_dialog)
	log=$(cat "$DIALOG_LOG")
	assert_contains "Written in /etc/opensim/grids/amy." "$out"
	assert_contains "--title OpenSim setup --cancel-label Quit --no-tags --menu   10 60 3 grid Grid standalone Standalone speculoos Speculoos (not implemented)" "$log"
	assert_contains "--title Grid --cancel-label Back --hline Enter: next field, Tab: buttons --insecure --mixedform   11 72 2 Grid name 1 1 Amy 1" "$log"
	assert_contains "Password 2 1  2" "$(grep mixedform "$DIALOG_LOG")"
	assert_contains "--title Options --cancel-label Back --no-tags --separate-output --checklist   10 50 2 c_ssl SSL (not implemented) off c_hypergrid Hypergrid on" "$log"
	assert_contains "--title Review --ok-label Change --cancel-label Back --extra-button --extra-label Install --scrollbar --no-tags --menu   12 78 5" "$log"
	assert_not_contains "--ok-label OK" "$log"
	assert_equals "menu mixedform checklist menu" "$(grep -oE -- '--(menu|mixedform|checklist)' "$DIALOG_LOG" | sed 's/--//' | tr '\n' ' ' | sed 's/ $//')"
	assert_equals '{"type":"standalone"}' "$(request 2 '.answers | tojson')"
	assert_equals '{"name":"My Island","password":"secret123"}' "$(request 3 '.answers | tojson')"
	assert_equals '{"ssl":false,"hypergrid":true}' "$(request 4 '.answers | tojson')"
	assert_contains "bindkey formfield ENTER form_NEXT" "$log"
}

function test_a_review_row_longer_than_its_panel_is_shortened_in_the_middle_and_shown_whole_by_change() {
	local long review
	make_fake_dialog
	long='${Const|EtcDirectory}/assets/AssetSets.xml → /usr/share/opensim/0.9.3.0/bin/assets/AssetSets.xml'
	review=$(jq -c --arg v "$long" '.data.attributes.rows += [{"section":"corrected","label":"AssetLoaderArgs","value":$v}]' <<<"$REVIEW")
	engine_says "$review" "$QUIT"
	# Change on the long row (r4: it names nothing, it is only shown, whole), then Install
	printf '%s\n' '0:r4' '0:' '3:' >"$DIALOG_ANSWERS"
	LC_ALL=C.UTF-8 setup_with_dialog >/dev/null || true

	assert_contains "AssetLoaderArgs: \${Const|EtcDire…/0.9.3.0/bin/assets/AssetSets.xml" "$(grep -- '--menu' "$DIALOG_LOG" | head -1)"
	assert_contains "--msgbox AssetLoaderArgs: $long" "$(cat "$DIALOG_LOG")"
}

function test_dialog_is_given_ascii_when_the_locale_is_not_utf8() {
	local review
	make_fake_dialog
	review=$(jq -c '.data.attributes.rows += [{"section":"corrected","label":"Old","value":"a → b"}]' <<<"$REVIEW")
	engine_says "$review" "$QUIT"
	printf '%s\n' '3:' >"$DIALOG_ANSWERS"
	LC_ALL=C LANG=C setup_with_dialog >/dev/null || true

	assert_contains "Old: a -> b" "$(cat "$DIALOG_LOG")"
	assert_not_contains "→" "$(cat "$DIALOG_LOG")"
}

function test_a_long_label_of_a_form_list_leaves_its_value_readable() {
	local form
	make_fake_dialog
	form='{"data":{"attributes":{"action":"screen","kind":"form","title":"Migration","text":"","notice":"","fields":[{"name":"vhosts","label":"Add one line to /etc/apache2/sites-available/w4os.org-le-ssl.conf and enable the modules proxy, proxy_fcgi of Apache","value":"yes","secret":false,"readonly":false,"options":{"yes":"Yes","no":"No"}},{"name":"website","label":"Website address","value":"https://w4os.org/opensim/","secret":false,"readonly":false}],"buttons":{"next":"OK","back":"Back"},"state":"s2"}}}'
	engine_says "$form" "$QUIT"
	printf '%s\n' '3:' >"$DIALOG_ANSWERS"
	LC_ALL=C.UTF-8 setup_with_dialog >/dev/null || true

	assert_contains "Website address                     https://w4os.org/opensim/" "$(grep -- '--menu' "$DIALOG_LOG" | head -1)"
	assert_not_contains "proxy_fcgi of Apache  Yes" "$(grep -- '--menu' "$DIALOG_LOG" | head -1 | sed 's/--item-help.*//')"
}

function test_a_secret_shows_one_mask_in_dialog_whatever_its_length_and_comes_back_unchanged_when_kept() {
	local form secret=0123456789abcdef0123456789abcdef
	make_fake_dialog
	form=$(jq -c --arg secret "$secret" '.data.attributes.fields[1].value = $secret' <<<"$FORM")
	engine_says "$form" "$QUIT"
	printf '%s\n' '0:Amy\n********' >"$DIALOG_ANSWERS"
	setup_with_dialog >/dev/null || true

	assert_contains "Password 2 1 ******** " "$(grep -- '--mixedform' "$DIALOG_LOG" | head -1)"
	assert_not_contains "$secret" "$(cat "$DIALOG_LOG")"
	assert_equals "$secret" "$(request 2 .answers.password)"
}

function test_a_menu_in_plain_text_has_its_title_above_its_entries_and_a_short_prompt() {
	local out
	engine_says "$MENU" "$QUIT"
	out=$(setup_with "" 2>&1) || true

	assert_contains "$(printf 'OpenSim setup\n  1) Grid\n  2) Standalone\n  3) Speculoos (not implemented)\nChoose [1-3]: ')" "$out"
}

function test_a_stop_asked_by_the_person_is_said_in_one_line_not_as_an_error() {
	local out status=0
	engine_says '{"data":{"attributes":{"action":"abort","code":4,"stopped":true,"error":"Stopped at your request. The DB admin user opensim_admin stays, kept for the next run."}}}'
	out=$(setup_with 2>&1) || status=$?

	assert_exit_code 4 '' "$status"
	assert_same "Stopped at your request. The DB admin user opensim_admin stays, kept for the next run." "$out"
}

function test_cancel_button_is_back_and_escape_is_quit() {
	make_fake_dialog
	engine_says "$MENU" "$FORM" "$CHECKS" "$ABORT"
	printf '%s\n' '0:grid' '0:Amy\n\n' '1:' '255:' >"$DIALOG_ANSWERS"
	setup_with_dialog >/dev/null || true
	assert_equals "back" "$(request 4 .button)"
	assert_equals "next" "$(request 3 .button)"
}

function test_screen_shows_the_notice_above_the_form() {
	local notice
	make_fake_dialog
	notice=$(jq -c '.data.attributes.notice = "Error: Passwords differ"' <<<"$FORM")
	engine_says "$MENU" "$notice" "$ABORT"
	printf '%s\n' '0:grid' '255:' >"$DIALOG_ANSWERS"
	setup_with_dialog >/dev/null || true
	assert_contains "Error: Passwords differ" "$(grep mixedform "$DIALOG_LOG")"
	assert_contains "--mixedform Error: Passwords differ 11 72 2" "$(grep mixedform "$DIALOG_LOG")"
}

function test_error_is_not_displayed_as_part_of_the_answer() {
	local out status=0
	engine_says "$QUIT"
	out=$(ENGINE_NOISE="Deprecated: a library is old" setup_with) || status=$?
	assert_exit_code 0 '' "$status"
	assert_contains "Written in /etc/opensim/grids/amy." "$out"
	assert_not_contains "Deprecated" "$out"
}

function test_the_step_of_the_run_and_its_item_are_said_without_their_marks() {
	local out
	engine_says "$QUIT"
	out=$(ENGINE_NOISE="opensim: ~[3/4] Start: ~AssetServiceConnector 1/27" setup_with 2>&1) || true
	assert_contains "opensim: [3/4] Start: AssetServiceConnector 1/27" "$out"
	assert_not_contains "~" "$out"
}

function test_a_step_of_root_is_run_by_its_name_only_any_other_refused() {
	local starter=$WORK/cron-opensim out
	: >"$starter"
	STEP='{"data":{"attributes":{"action":"step","step":{"name":"%s","root":true,"label":"Stop","number":1,"count":8,"args":{"files":["%s"]}},"labels":["Stop"],"state":"s9"}}}'
	engine_says "$(printf "$STEP" rm-rf "$starter")" "$(printf "$STEP" set-aside-starters /etc/passwd)" "$(printf "$STEP" set-aside-starters "$starter")" "$QUIT"
	out=$(OPENSIM_LEGACY_STARTERS="$starter" setup_with 2>&1) || true

	assert_equals failed "$(request 2 .button)"
	assert_contains "unknown step rm-rf: refused" "$(request 2 .answers.error_text)"
	assert_equals failed "$(request 3 .button)"
	assert_contains "not a starter of the pre-existing install: /etc/passwd" "$(request 3 .answers.error_text)"
	assert_not_contains "[ERROR]" "$(request 3 .answers.error_text)"
	assert_equals next "$(request 4 .button)"
	assert_file_exists "$starter.w4os-disabled"
}

function test_the_old_instances_of_a_location_given_are_stopped_its_configs_alone() {
	local bin=$WORK/home/ada/opensim/bin proc=$WORK/proc pid
	mkdir -p "$bin" "$WORK/nocore"
	: >"$bin/OpenSim.dll"
	: >"$bin/OpenSim.ini"
	: >"$WORK/nocore/OpenSim.ini"
	# A simulator of the location, started in its folder with no -inifile: a process of the test itself
	sleep 300 &
	pid=$!
	mkdir -p "$proc/$pid"
	printf 'dotnet\0OpenSim.dll\0' >"$proc/$pid/cmdline"
	ln -s "$bin" "$proc/$pid/cwd"
	STEP='{"data":{"attributes":{"action":"step","step":{"name":"stop-old-instances","root":true,"label":"Stop","number":1,"count":4,"args":{"configs":["%s"],"location":{"bin":"%s","robust":""}}},"labels":["Stop"],"state":"s9"}}}'
	engine_says "$(printf "$STEP" "$WORK/nocore/OpenSim.ini" "$WORK/nocore")" "$(printf "$STEP" "$WORK/nocore/OpenSim.ini" "$bin")" "$(printf "$STEP" "$bin/OpenSim.ini" "$bin")" "$QUIT"
	W4OS_LEGACY_PROC=$proc setup_with >/dev/null 2>&1 || true
	local alive=no
	kill -0 "$pid" 2>/dev/null && alive=yes
	kill "$pid" 2>/dev/null || true

	assert_equals failed "$(request 2 .button)"
	assert_contains "not an OpenSim bin folder: $WORK/nocore" "$(request 2 .answers.error_text)"
	assert_equals failed "$(request 3 .button)"
	assert_contains "not a config of the pre-existing install: $WORK/nocore/OpenSim.ini" "$(request 3 .answers.error_text)"
	assert_equals next "$(request 4 .button)"
	assert_same no "$alive"
}

function test_the_db_admin_user_is_made_when_no_account_has_its_name_kept_one_refused_without_its_password() {
	local out bin=$WORK/sqlbin
	mkdir -p "$bin"
	# A server where kept_admin exists (its password kept-secret) and new_admin does not
	cat >"$bin/mariadb" <<STUB
#!/usr/bin/env bash
if [[ "\$1" == -u ]]; then [[ "\$2" == kept_admin && "\${MYSQL_PWD:-}" == kept-secret ]]; exit; fi
if [[ "\$1" == -Nse ]]; then [[ "\$2" != *"User='kept_admin'"* ]] || echo localhost; exit 0; fi
cat >>"$WORK/made.sql"
STUB
	printf '#!/usr/bin/env bash\n"$@"\n' >"$bin/sudo"
	chmod +x "$bin/mariadb" "$bin/sudo"
	STEP='{"data":{"attributes":{"action":"step","step":{"name":"db-admin","root":true,"label":"DB admin user","number":1,"count":1,"args":{"user":"%s","password":"%s"}},"labels":["DB admin user"],"state":"s9"}}}'
	engine_says "$(printf "$STEP" new_admin "new'secret")" "$(printf "$STEP" kept_admin wrong)" "$(printf "$STEP" kept_admin kept-secret)" "$QUIT"
	out=$(PATH="$bin:$PATH" OPENSIM_RC="$WORK/rc" setup_with 2>&1) || true

	assert_equals next "$(request 2 .button)"
	assert_contains "CREATE USER 'new_admin'@'localhost' IDENTIFIED BY 'new''secret'; GRANT ALL PRIVILEGES ON *.* TO 'new_admin'@'localhost' WITH GRANT OPTION;" "$(cat "$WORK/made.sql")"
	assert_equals failed "$(request 3 .button)"
	assert_same "kept_admin: login refused by the database server." "$(request 3 .answers.error_text)"
	assert_equals next "$(request 4 .button)"
	assert_not_contains "kept_admin" "$(cat "$WORK/made.sql")"
	assert_contains "export OPENSIM_DB_ADMIN_USER=kept_admin" "$(cat "$WORK/rc")"
	assert_not_contains "new_admin" "$(cat "$WORK/rc")"
	assert_same 600 "$(stat -c %a "$WORK/rc" 2>/dev/null || stat -f %Lp "$WORK/rc")"
}

function test_the_folders_changed_in_a_review_are_given_to_the_layout_as_root_its_settings_alone() {
	local bin=$WORK/sbin
	mkdir -p "$bin"
	printf '#!/usr/bin/env bash\n"$@"\n' >"$bin/sudo"
	chmod +x "$bin/sudo"
	# The layout of the engine, standing in beside its API (a file of its own here, not the link to the fixture): what it was given
	local api
	api=$(realpath "$OPENSIM_API") && rm -f "$OPENSIM_API" && cp "$api" "$OPENSIM_API" && chmod +x "$OPENSIM_API"
	printf '<?php file_put_contents(getenv("LAYOUT_CALLS"), implode(" ", array_slice($argv, 1)) . "\\n", FILE_APPEND);\n' >"$WORK/engine/bin/opensim-layout.php"
	STEP='{"data":{"attributes":{"action":"step","step":{"name":"set-folders","root":true,"label":"Folders","done":"Folders","number":1,"count":1,"args":{"roots":%s}},"labels":["Folders"],"state":"s9"}}}'
	engine_says "$(printf "$STEP" '{"PATH":"/tmp/x"}')" "$(printf "$STEP" '{"DataRoot":"relative"}')" "$(printf "$STEP" '{"DataRoot":"/srv/opensim/data","EtcRoot":"/srv/opensim/etc"}')" "$QUIT"
	local out
	out=$(PATH="$bin:$PATH" LAYOUT_CALLS="$WORK/layout-calls" setup_with 2>&1) || true

	assert_equals failed "$(request 2 .button)"
	assert_contains "set-folders: not a folder of the install: PATH = /tmp/x" "$(request 2 .answers.error_text)"
	assert_equals failed "$(request 3 .button)"
	assert_equals next "$(request 4 .button)"
	assert_same "DataRoot=/srv/opensim/data EtcRoot=/srv/opensim/etc" "$(cat "$WORK/layout-calls")"
	assert_contains "✓ Folders" "$out"
}

function test_the_ownership_step_asks_the_layout_to_follow_what_was_moved_in() {
	local bin=$WORK/sbin api
	mkdir -p "$bin"
	printf '#!/usr/bin/env bash\n"$@"\n' >"$bin/sudo"
	chmod +x "$bin/sudo"
	api=$(realpath "$OPENSIM_API") && rm -f "$OPENSIM_API" && cp "$api" "$OPENSIM_API" && chmod +x "$OPENSIM_API"
	printf '<?php file_put_contents(getenv("LAYOUT_CALLS"), implode(" ", array_slice($argv, 1)) . "\\n", FILE_APPEND);\n' >"$WORK/engine/bin/opensim-layout.php"
	engine_says '{"data":{"attributes":{"action":"step","step":{"name":"give-ownership","root":true,"label":"Ownership","number":1,"count":1,"args":{}},"labels":["Ownership"],"state":"s9"}}}' "$QUIT"
	PATH="$bin:$PATH" LAYOUT_CALLS="$WORK/layout-calls" setup_with >/dev/null 2>&1 || true

	assert_equals next "$(request 2 .button)"
	assert_same "--follow" "$(cat "$WORK/layout-calls")"
}

function test_the_start_at_boot_is_installed_by_its_step_as_the_command_does_it() {
	local bin=$WORK/sbin
	mkdir -p "$bin" "$WORK/systemd"
	printf '#!/usr/bin/env bash\nwhile [[ "$1" == -* ]]; do shift; done\n"$@"\n' >"$bin/sudo"
	printf '#!/usr/bin/env bash\necho "systemctl $*" >>"%s/calls"\n' "$WORK" >"$bin/systemctl"
	chmod +x "$bin/sudo" "$bin/systemctl"
	engine_says '{"data":{"attributes":{"action":"step","step":{"name":"install-service","root":true,"label":"Start at boot","number":1,"count":4,"args":{}},"labels":["Start at boot"],"state":"s9"}}}' "$QUIT"
	PATH="$bin:$PATH" OPENSIM_SERVICE_KIND=systemd OPENSIM_UNIT_DIR="$WORK/systemd" setup_with >/dev/null 2>&1 || true

	assert_equals next "$(request 2 .button)"
	assert_file_exists "$WORK/systemd/opensim.service"
	assert_contains "systemctl enable opensim.service" "$(cat "$WORK/calls")"
}

function test_the_start_at_boot_installed_before_a_restart_leaves_the_start_to_it() {
	local bin=$WORK/sbin
	mkdir -p "$bin" "$WORK/systemd"
	printf '#!/usr/bin/env bash\nwhile [[ "$1" == -* ]]; do shift; done\n"$@"\n' >"$bin/sudo"
	printf '#!/usr/bin/env bash\necho "systemctl $*" >>"%s/calls"\n' "$WORK" >"$bin/systemctl"
	chmod +x "$bin/sudo" "$bin/systemctl"
	engine_says '{"data":{"attributes":{"action":"step","step":{"name":"install-service","root":true,"label":"Start at boot","number":1,"count":4,"args":{"start":false}},"labels":["Start at boot"],"state":"s9"}}}' "$QUIT"
	PATH="$bin:$PATH" OPENSIM_SERVICE_KIND=systemd OPENSIM_UNIT_DIR="$WORK/systemd" setup_with >/dev/null 2>&1 || true

	assert_equals next "$(request 2 .button)"
	assert_contains "systemctl enable opensim.service" "$(cat "$WORK/calls")"
	assert_not_contains "systemctl start opensim" "$(cat "$WORK/calls")"
}

function test_a_menu_of_dialog_is_wide_enough_for_its_longest_entry() {
	local menu
	make_fake_dialog
	menu=$(jq -c '.data.attributes.items[0].label = "Migrate folders to w4os standard structure (recommended)"' <<<"$MENU")
	engine_says "$menu" "$QUIT"
	printf '%s\n' '0:grid' >"$DIALOG_ANSWERS"
	setup_with_dialog >/dev/null || true

	assert_contains "--menu   10 66 3 grid Migrate folders to w4os standard structure (recommended)" "$(cat "$DIALOG_LOG")"
}

function test_a_step_or_a_screen_done_leaves_its_line() {
	local out
	STEP='{"data":{"attributes":{"action":"step","step":{"name":"install-packages","root":true,"label":"Folders","done":"Folders","number":1,"count":1,"args":{"packages":["not-ours"]}},"labels":["Folders"],"state":"s9"}}}'
	engine_says "$STEP" "$(jq -c '.data.attributes.done = "OpenSimulator 0.9.3.0"' <<<"$QUIT")"
	out=$(setup_with 2>&1) || true

	# A step that fails leaves none
	assert_equals failed "$(request 2 .button)"
	assert_not_contains "✓ Folders" "$out"
	assert_contains "✓ OpenSimulator 0.9.3.0" "$out"
}

function test_a_request_that_did_several_things_leaves_a_line_for_each() {
	local out
	engine_says "$(jq -c '.data.attributes.done = "OpenSimulator 0.9.3.0\nHelpers (/srv/w/opensim-helpers)"' <<<"$QUIT")"
	out=$(setup_with 2>&1) || true

	assert_contains "✓ OpenSimulator 0.9.3.0" "$out"
	assert_contains "✓ Helpers (/srv/w/opensim-helpers)" "$out"
}

function test_the_legacy_scenario_is_asked_on_the_first_request_only() {
	engine_says "$MENU" "$QUIT"
	setup_with "" >/dev/null 2>&1 || true
	local plain=$(request 1 .existing)
	engine_says "$MENU" "$QUIT"
	printf '\n\n' >"$WORK/answers"
	( export FE_INPUT_FD=; "$OPENSIM" setup --legacy <"$WORK/answers" >/dev/null 2>&1 ) || true

	assert_equals null "$plain"
	assert_equals true "$(request 1 .existing)"
	assert_equals null "$(request 2 .existing)"
}

function test_without_anybody_the_scenario_gets_every_answer_at_once_and_its_refusal_is_its_exit_code() {
	local out status=0
	printf '{"answers":{"website":"https://w4os.org/opensim/","maptiles":false}}\n' >"$WORK/legacy.json"
	engine_says '{"data":{"attributes":{"action":"abort","code":2,"error":"maptiles: maybe is not one of yes, no."}}}'
	out=$("$OPENSIM" setup --legacy --unattended --config "$WORK/legacy.json" </dev/null 2>&1) || status=$?

	assert_equals true "$(request 1 .unattended)"
	assert_equals true "$(request 1 .existing)"
	assert_equals '{"maptiles":false,"website":"https://w4os.org/opensim/"}' "$(request 1 '.answers | tojson' | jq -cS .)"
	assert_exit_code 2 '' "$status"
	assert_contains "maptiles: maybe is not one of yes, no." "$out"
}

function test_the_answers_of_the_scenario_are_listed_as_it_describes_them() {
	local out
	engine_says '{"data":{"attributes":{"action":"keys","keys":[{"name":"vhosts","values":["yes","no"],"default":"no","label":"Add the line"},{"name":"website","values":"address","default":"","label":"Website address"}]}}}'
	out=$("$OPENSIM" setup --legacy --config-keys 2>&1)

	assert_equals true "$(request 1 .keys)"
	assert_matches "vhosts +yes\|no +no +Add the line" "$out"
	assert_matches "website +address +- +Website address" "$out"
}

function test_error_is_displayed_for_invalid_answer() {
	local out status=0
	engine_says "not json at all"
	out=$(ENGINE_NOISE="Fatal: the engine is broken" setup_with) || status=$?
	assert_contains "Fatal: the engine is broken" "$out"
	assert_exit_code 1 '' "$status"
}

function test_readonly_field_is_shown_and_readonly() {
	local form
	make_fake_dialog
	form=$(jq -c '.data.attributes.fields = [{"name":"preset_grid","label":"Grid","value":"Speculoos","secret":false,"readonly":true},{"name":"name","label":"Region name","value":"Welcome","secret":false,"readonly":false}]' <<<"$FORM")
	engine_says "$MENU" "$form" "$ABORT"
	printf '%s\n' '0:grid' '0:Speculoos\nPlaza\n' >"$DIALOG_ANSWERS"
	setup_with_dialog >/dev/null || true
	assert_contains "Grid 1 1 Speculoos 1 13 40 200 2 Region name 2 1 Welcome 2 13 40 200 0" "$(grep mixedform "$DIALOG_LOG")"
	assert_equals '{"name":"Plaza"}' "$(request 3 '.answers | tojson')"
}

function test_readonly_field_is_not_asked_nor_sent_back() {
	local out form
	form=$(jq -c '.data.attributes.fields = [{"name":"preset_grid","label":"Grid","value":"Speculoos","secret":false,"readonly":true},{"name":"name","label":"Region name","value":"Welcome","secret":false,"readonly":false}]' <<<"$FORM")
	engine_says "$MENU" "$form" "$ABORT"
	out=$(setup_with 1 1 2 Plaza "") || true
	assert_contains "1) Grid                       Speculoos" "$out"
	assert_equals '{"name":"Plaza"}' "$(request 3 '.answers | tojson')"
}

function test_wait_warning_is_displayed() {
	local out review
	review=$(jq -c '.data.attributes.wait = "Installing, this can take a few minutes…"' <<<"$REVIEW")
	engine_says "$review" "$QUIT"
	out=$(setup_with "" "") || true
	assert_contains "Installing, this can take a few minutes…" "$out"

	## Error: this tests a hardcoded value, tested value must be random, generic or read from tests/.env
	# assert_contains "Written in /etc/opensim/grids/amy." "$out"
}

function test_setup_passes_destination_hostname_and_keeps_edited_login_uri() {
    SETUP_CONFIG=$WORK/prefill.json
    printf '{"hostname":"grid.example.test"}\n' >"$SETUP_CONFIG"
    local form
    form=$(jq '.data.attributes.fields = [{name:"login_uri",label:"Login URI",value:"grid.example.test:8002",secret:false}]' <<<"$FORM")
    engine_says "$MENU" "$form" "$QUIT"
    # One question alone is asked as one: its answer the next line
    setup_with 1 grid.example.test:18302 >/dev/null
    assert_equals grid.example.test "$(request 2 .answers.hostname)"
    assert_equals grid.example.test:18302 "$(request 3 .answers.login_uri)"
}
