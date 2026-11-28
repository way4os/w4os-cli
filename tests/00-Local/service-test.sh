#!/usr/bin/env bash
# The start at boot of an install that is not the package's (opensim service --install, --remove, --print): the unit of systemd
# of a clone, the agent of launchd on macOS. In a temporary folder, with stand-ins for systemctl and launchctl.

OPENSIM="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/bin/opensim"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

function set_up() {
	WORK="$(mktemp -d)"
	export HOME="$WORK"
	unset OPENSIM_CONF OPENSIM_RC
	export OPENSIM_SYSTEM_USER=
	mkdir -p "$WORK/bin" "$WORK/etc/opensim" "$WORK/systemd" "$WORK/agents"
	printf '[Defaults]\nEtcRoot = %s\nSystemUser =\n' "$WORK/etc/opensim" >"$WORK/.w4os.conf"
	# Stand-ins: what they were asked, a line each; sudo runs as it is
	for tool in systemctl launchctl; do
		printf '#!/usr/bin/env bash\necho "%s $*" >>"%s/calls"\n' "$tool" "$WORK" >"$WORK/bin/$tool"
	done
	printf '#!/usr/bin/env bash\nwhile [[ "$1" == -* ]]; do shift; done\n"$@"\n' >"$WORK/bin/sudo"
	chmod +x "$WORK/bin/"*
	export OPENSIM_UNIT_DIR="$WORK/systemd" OPENSIM_LAUNCH_AGENTS="$WORK/agents"
}

function tear_down() {
	rm -rf "$WORK"
}

function test_the_unit_of_a_clone_is_the_one_of_the_package_with_its_command_and_its_account() {
	local unit
	unit=$(OPENSIM_SERVICE_KIND=systemd "$OPENSIM" service --print)
	assert_contains "ExecStart=$ROOT/bin/opensim service" "$unit"
	assert_contains "ExecStartPost=-$ROOT/bin/opensim start" "$unit"
	assert_contains "ExecStop=$ROOT/bin/opensim stop now" "$unit"
	assert_contains "User=$(id -un)"$'\n'"Group=$(id -gn)" "$unit"
	# Whoever asks is the account, even reached through sudo from another one; root through sudo asks for the person
	assert_contains "User=$(id -un)" "$(SUDO_USER=root OPENSIM_SERVICE_KIND=systemd "$OPENSIM" service --print)"
	# The package's own file is that same unit, for its command and its account
	assert_same "$(cat "$ROOT/packaging/opensim.service")" "$(sed -e "s#$ROOT/bin/opensim#/usr/bin/opensim#g" -e "s/^User=.*/User=opensim/" -e "s/^Group=.*/Group=opensim/" <<<"$unit")"
}

function test_install_writes_the_unit_and_enables_it_remove_takes_it_away() {
	local out
	out=$(PATH="$WORK/bin:$PATH" OPENSIM_SERVICE_KIND=systemd "$OPENSIM" service --install 2>&1)
	assert_file_exists "$WORK/systemd/opensim.service"
	assert_contains "ExecStart=$ROOT/bin/opensim service" "$(cat "$WORK/systemd/opensim.service")"
	assert_same "systemctl daemon-reload"$'\n'"systemctl enable opensim.service" "$(cat "$WORK/calls")"
	assert_contains "opensim.service installed: the grids start at boot" "$out"
	: >"$WORK/calls"
	out=$(PATH="$WORK/bin:$PATH" OPENSIM_SERVICE_KIND=systemd "$OPENSIM" service --remove 2>&1)
	assert_file_not_exists "$WORK/systemd/opensim.service"
	assert_same "systemctl disable --now opensim.service"$'\n'"systemctl daemon-reload" "$(cat "$WORK/calls")"
	assert_contains "opensim.service removed" "$out"
}

function test_on_macos_the_agent_of_the_person_starts_the_grids_at_login_never_loaded_out_of_its_own_folder() {
	local out agent="$WORK/agents/org.w4os.opensim.plist"
	out=$(PATH="$WORK/bin:$PATH" OPENSIM_SERVICE_KIND=launchd "$OPENSIM" service --install 2>&1)
	assert_file_exists "$agent"
	assert_contains "<string>$ROOT/bin/opensim</string>" "$(cat "$agent")"
	assert_contains "<string>start</string>" "$(cat "$agent")"
	assert_contains "<key>RunAtLoad</key>" "$(cat "$agent")"
	# With the PATH of whoever installs it: launchd would give it the one of the system alone
	assert_contains "<key>PATH</key>" "$(cat "$agent")"
	assert_contains "$WORK/bin:" "$(grep -A1 "<key>PATH</key>" "$agent")"
	# A folder that is not the person's own LaunchAgents: written, never loaded
	assert_file_not_exists "$WORK/calls"
	assert_contains "$agent written, not loaded" "$out"
	out=$(PATH="$WORK/bin:$PATH" OPENSIM_SERVICE_KIND=launchd "$OPENSIM" service --remove 2>&1)
	assert_file_not_exists "$agent"
}

function test_the_package_keeps_its_own_unit() {
	local out status=0
	out=$(PATH="$WORK/bin:$PATH" OPENSIM_SERVICE_KIND=systemd OPENSIM_SERVICE_PACKAGED=yes "$OPENSIM" service --install 2>&1) || status=$?
	assert_same 1 "$status"
	assert_contains "opensim.service is the package's here." "$out"
	assert_contains "sudo systemctl enable --now opensim" "$out"
	assert_file_not_exists "$WORK/systemd/opensim.service"
}
