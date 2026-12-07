# shellcheck shell=bash
################################################################################
# Common helpers for the ocenv test suite (bats-core).
#
# Every test sources ocenv in a separate "bash" process (see ocenv_run), so the
# script runs in the global scope like in a real shell. Oracle files with fixed
# paths (/etc/oratab, ORACLE_HOMEs, ...) come from scenario directories below
# tests/fixtures/scenarios and are symlinked into the container file system.
################################################################################

# shellcheck disable=SC2034 # GC_TEST_* and bats variables (lines) are used by the test files

bats_require_minimum_version 1.5.0
bats_load_library bats-support
bats_load_library bats-assert

# shellcheck disable=SC2164 # failure is detected by the existence check below
GC_TEST_SRC_DIR="$(cd "${BATS_TEST_DIRNAME}/.."; pwd -P)"
GC_TEST_OCENV_FILE="${GC_TEST_SRC_DIR}/ocenv"
GC_TEST_CHANGELOG_FILE="${GC_TEST_SRC_DIR}/ocenv_changelog.md"
GC_TEST_STUB_DIR="${BATS_TEST_DIRNAME}/stubs"
GC_TEST_SCENARIO_BASE_DIR="${BATS_TEST_DIRNAME}/fixtures/scenarios"
GC_TEST_LINK_TARGET="/ocenv-test/current"
GC_TEST_DEFAULT_LANG="en_US.UTF-8"
## Aliases that ocenv defines statically (not part of GV_ALIAS_LIST)
GC_TEST_STATIC_ALIASES="amon cda cdd cdh cdob oratop pmon psg taa tad u vi via vio"

################################################################################
# Prepare an empty test environment. Must be called in setup().
# Parameter 1: base directory, OPTIONAL (default: BATS_TEST_TMPDIR)
################################################################################
setup_ocenv_test() {
	local LC_BASE_DIR="${1:-${BATS_TEST_TMPDIR}}"
	if [[ "${GC_OCENV_TEST_CONTAINER}" != "TRUE" ]]
	then
		fail "The ocenv tests modify the file system and must only run in the test container (tests/run_tests.sh)"
	fi
	GV_TEST_ROOT="${LC_BASE_DIR}/root"
	GV_TEST_WORK_DIR="${LC_BASE_DIR}/work"
	GV_TEST_HOME="${GV_TEST_WORK_DIR}/home"
	GV_TEST_SCRIPT_DIR="${GV_TEST_WORK_DIR}/ocenv"
	GV_TEST_OCENV="${GV_TEST_SCRIPT_DIR}/ocenv"
	GV_TEST_SCENARIO_DIR="${GV_TEST_WORK_DIR}/scenario"
	GV_TEST_LOG_DIR="${GV_TEST_WORK_DIR}/log"
	GV_TEST_BIN_DIR="${GV_TEST_WORK_DIR}/stub-bin"
	GV_TEST_LANG="${GC_TEST_DEFAULT_LANG}"
	## Shell code executed in the driver before ocenv is sourced
	GV_DRIVER_PRELUDE=""
	## Additional "NAME=VALUE" environment entries for the driver
	GV_DRIVER_ENV=()

	mkdir -p "${GV_TEST_ROOT}" "${GV_TEST_HOME}" "${GV_TEST_SCRIPT_DIR}" \
		"${GV_TEST_SCENARIO_DIR}" "${GV_TEST_LOG_DIR}" "${GV_TEST_BIN_DIR}"
	cp "${GC_TEST_OCENV_FILE}" "${GV_TEST_OCENV}"
	install_stub "${GC_TEST_STUB_DIR}/bin/ps" "${GV_TEST_BIN_DIR}/ps"
	install_stub "${GC_TEST_STUB_DIR}/bin/stat" "${GV_TEST_BIN_DIR}/stat"
	install_stub "${GC_TEST_STUB_DIR}/bin/sg" "${GV_TEST_BIN_DIR}/sg"
	install_stub "${GC_TEST_STUB_DIR}/bin/getent" "${GV_TEST_BIN_DIR}/getent"
	install_stub "${GC_TEST_STUB_DIR}/bin/id" "${GV_TEST_BIN_DIR}/id"
	ln -sfn "${GV_TEST_ROOT}" "${GC_TEST_LINK_TARGET}"
	## Fallback for the stubs if they run without GC_OCENV_TEST_* variables
	## (e.g. called by scripts that use "env -i")
	ln -sfn "${GV_TEST_SCENARIO_DIR}" /ocenv-test/scenario
	ln -sfn "${GV_TEST_LOG_DIR}" /ocenv-test/log
}

################################################################################
# Copy a stub and make it executable (file modes from a Windows checkout are
# not reliable).
################################################################################
install_stub() {
	mkdir -p "$(dirname "${2}")"
	cp "${1}" "${2}"
	chmod 755 "${2}"
}

################################################################################
# Write an executable dummy binary that does nothing.
################################################################################
write_dummy_binary() {
	mkdir -p "$(dirname "${1}")"
	printf '#!/bin/sh\nexit 0\n' > "${1}"
	chmod 755 "${1}"
}

################################################################################
# Load a scenario from tests/fixtures/scenarios/<name>:
#   fs/        files at their absolute path (etc/oratab, inventory, ...)
#   homes.txt  ORACLE_HOMEs: "<path>|<db|grid|agent|oms|client>|<owner>|<base>"
#   ps.txt     output of "ps -eo user,args"
#   environ.txt optional environment of processes for "ps ewww" (see ps stub)
#   ids.txt    optional UIDs/GIDs of processes for "ps -o" (see ps stub)
#   group.txt, passwd.txt optional answers of "getent" (see getent stub)
#   id.txt     optional "<uid> <gid> <name>" of the collecting user (id stub)
#   crsctl.txt output of "crsctl stat res -n <node> -p"
#   sql/       answers of the SQL*Plus stub
#   meta.env   optional settings (GV_SCENARIO_LANG)
# Parameter 2: base directory, OPTIONAL (default: tests/fixtures/scenarios)
################################################################################
load_scenario() {
	local LC_BASE_DIR="${2:-${GC_TEST_SCENARIO_BASE_DIR}}"
	local LC_SOURCE_DIR="${LC_BASE_DIR}/${1}"
	if [[ ! -d "${LC_SOURCE_DIR}" ]]
	then
		fail "Scenario \"${1}\" not found in ${LC_BASE_DIR}"
	fi
	cp -R "${LC_SOURCE_DIR}/." "${GV_TEST_SCENARIO_DIR}/"
	if [[ -d "${GV_TEST_SCENARIO_DIR}/fs" ]]
	then
		cp -R "${GV_TEST_SCENARIO_DIR}/fs/." "${GV_TEST_ROOT}/"
	fi
	if [[ -f "${GV_TEST_SCENARIO_DIR}/meta.env" ]]
	then
		local GV_SCENARIO_LANG=""
		# shellcheck disable=SC1091 # scenario specific file
		. "${GV_TEST_SCENARIO_DIR}/meta.env"
		if [[ -n "${GV_SCENARIO_LANG}" ]]
		then
			## A missing locale silently falls back to C and changes the sort order
			if [[ "${GC_OCENV_TEST_CONTAINER}" == "TRUE" \
				&& -n "$(LC_ALL="${GV_SCENARIO_LANG}" locale 2>&1 >/dev/null)" ]]
			then
				fail "Locale ${GV_SCENARIO_LANG} of scenario \"${1}\" is not installed in the test container (tests/docker/Dockerfile)"
			fi
			GV_TEST_LANG="${GV_SCENARIO_LANG}"
		fi
	fi
	create_oracle_homes
	link_fixture_paths
}

################################################################################
# Create the ORACLE_HOMEs listed in homes.txt with the required stubs.
################################################################################
create_oracle_homes() {
	local LV_HOME LV_TYPE LV_BASE
	[[ -f "${GV_TEST_SCENARIO_DIR}/homes.txt" ]] || return 0
	while IFS='|' read -r LV_HOME LV_TYPE _ LV_BASE
	do
		if [[ -z "${LV_HOME}" || "${LV_HOME}" == "#"* ]]
		then
			continue
		fi
		create_oracle_home "${LV_HOME}" "${LV_TYPE}" "${LV_BASE}"
	done < "${GV_TEST_SCENARIO_DIR}/homes.txt"
}

create_oracle_home() {
	local LC_DIR="${GV_TEST_ROOT}${1}" LC_TYPE="${2}" LC_BASE="${3}"
	mkdir -p "${LC_DIR}/bin" "${LC_DIR}/lib" "${LC_DIR}/OPatch" "${LC_DIR}/network/admin"
	install_stub "${GC_TEST_STUB_DIR}/home/sqlplus" "${LC_DIR}/bin/sqlplus"
	if [[ -n "${LC_BASE}" ]]
	then
		printf '#!/bin/sh\necho "%s"\n' "${LC_BASE}" > "${LC_DIR}/bin/orabase"
		chmod 755 "${LC_DIR}/bin/orabase"
	fi
	case "${LC_TYPE}" in
		db)
			write_dummy_binary "${LC_DIR}/bin/oracle"
		;;
		grid)
			write_dummy_binary "${LC_DIR}/bin/oracle"
			install_stub "${GC_TEST_STUB_DIR}/home/crsctl" "${LC_DIR}/bin/crsctl"
		;;
		agent)
			write_dummy_binary "${LC_DIR}/bin/emagent"
		;;
		oms)
			write_dummy_binary "${LC_DIR}/bin/omsca"
		;;
		client)
		;;
		*)
			fail "Unknown ORACLE_HOME type \"${LC_TYPE}\" for ${1}"
		;;
	esac
}

################################################################################
# Make every path below the fixture root visible at its absolute path. The
# shallowest path that does not exist in the container is symlinked into
# GC_TEST_LINK_TARGET (which points to the fixture root of the current test).
################################################################################
link_fixture_paths() {
	local LV_ENTRY
	for LV_ENTRY in "${GV_TEST_ROOT}"/*
	do
		[[ -e "${LV_ENTRY}" ]] || continue
		link_fixture_path "/${LV_ENTRY##*/}"
	done
}

link_fixture_path() {
	local LC_PATH="${1}"
	local LV_CHILD
	if [[ -L "${LC_PATH}" ]]
	then
		if [[ "$(readlink "${LC_PATH}")" != "${GC_TEST_LINK_TARGET}${LC_PATH}" ]]
		then
			fail "Fixture path ${LC_PATH} is a symlink of the container and cannot be mocked"
		fi
	elif [[ ! -e "${LC_PATH}" ]]
	then
		ln -s "${GC_TEST_LINK_TARGET}${LC_PATH}" "${LC_PATH}"
	elif [[ -d "${LC_PATH}" && -d "${GV_TEST_ROOT}${LC_PATH}" ]]
	then
		for LV_CHILD in "${GV_TEST_ROOT}${LC_PATH}"/* "${GV_TEST_ROOT}${LC_PATH}"/.[!.]*
		do
			[[ -e "${LV_CHILD}" ]] || continue
			link_fixture_path "${LC_PATH}/${LV_CHILD##*/}"
		done
	else
		fail "Fixture path ${LC_PATH} exists in the container and cannot be mocked"
	fi
}

################################################################################
# Write a file below the fixture root from stdin and make it visible.
# Parameter 1: absolute path as seen by ocenv
################################################################################
write_fixture_file() {
	mkdir -p "$(dirname "${GV_TEST_ROOT}${1}")"
	cat > "${GV_TEST_ROOT}${1}"
	link_fixture_paths
}

################################################################################
# Replace the process list of the current scenario with stdin.
################################################################################
set_processes() {
	cat > "${GV_TEST_SCENARIO_DIR}/ps.txt"
}

################################################################################
# Install the bkup_api stub at /var/opt/oracle/bkup_api/bkup_api.
################################################################################
install_bkup_api_stub() {
	install_stub "${GC_TEST_STUB_DIR}/bkup_api/bkup_api" \
		"${GV_TEST_ROOT}/var/opt/oracle/bkup_api/bkup_api"
	link_fixture_paths
}

################################################################################
# Source ocenv in a new bash process and execute commands afterwards.
#
# Parameter 1: "tty" (simulate an interactive terminal) or "notty"
# Parameter 2..n: shell code lines executed after sourcing
#
# Results are available via the bats variables status, output, lines and
# stderr. Inside the driver GC_DRIVER_OCENV contains the path of ocenv.
# The driver runs in GC_OCENV_TEST_BASH (e.g. Bash 3.2, set by the test
# image), otherwise in "bash" from PATH. Code lines must not use Bash 4
# features.
################################################################################
ocenv_run() {
	local LC_MODE="${1}"
	local LC_DRIVER="${GV_TEST_WORK_DIR}/driver.sh"
	local LV_TTY_RC
	shift
	case "${LC_MODE}" in
		tty)
			LV_TTY_RC=0
		;;
		notty)
			LV_TTY_RC=1
		;;
		*)
			fail "ocenv_run: unknown mode \"${LC_MODE}\""
		;;
	esac
	{
		echo "## Generated by ocenv_run (tests/helpers/common.bash)"
		printf 'tty() { return %d; }\n' "${LV_TTY_RC}"
		echo "shopt -s expand_aliases"
		printf 'GC_DRIVER_OCENV=%q\n' "${GV_TEST_OCENV}"
		printf '%s\n' "${GV_DRIVER_PRELUDE}"
		# shellcheck disable=SC2016 # expanded by the driver
		echo '. "${GC_DRIVER_OCENV}"'
		printf '%s\n' "$@"
	} > "${LC_DRIVER}"

	run --separate-stderr env -i \
		HOME="${GV_TEST_HOME}" \
		USER=oracle \
		LOGNAME=oracle \
		LANG="${GV_TEST_LANG}" \
		TERM=dumb \
		PATH="${GV_TEST_BIN_DIR}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
		GC_OCENV_TEST_SCENARIO_DIR="${GV_TEST_SCENARIO_DIR}" \
		GC_OCENV_TEST_LOG_DIR="${GV_TEST_LOG_DIR}" \
		"${GV_DRIVER_ENV[@]}" \
		"${GC_OCENV_TEST_BASH:-bash}" --noprofile --norc "${LC_DRIVER}"
}

################################################################################
# Remove terminal escape sequences (colors, window title) from stdin.
################################################################################
strip_ansi() {
	sed -e 's/\x1b\][^\x07]*\x07//g' -e 's/\x1b\[[0-9;]*[A-Za-z]//g'
}

################################################################################
# Remove terminal escape sequences from output and lines of the last run.
################################################################################
strip_ansi_from_output() {
	output="$(strip_ansi <<< "${output}")"
	mapfile -t lines <<< "${output}"
}

################################################################################
# Normalize the output of sourcing ocenv with TTY to the environment list:
# no escape sequences, no banner, no empty lines, no trailing blanks.
# Must produce the same result as normalize_listing in collect_fixture.sh.
################################################################################
normalize_listing() {
	strip_ansi | sed 's/[[:space:]]*$//' | grep -v -E '^#|^$|^Alias "ocenv" in'
}

################################################################################
# Assert that the environment list of the last "ocenv_run tty" matches a
# reference file (expected/list_env.txt of a scenario).
################################################################################
assert_listing_matches() {
	run diff "${1}" <(normalize_listing <<< "${output}")
	assert_success
}

################################################################################
# Assert that stderr of the last ocenv_run is empty.
################################################################################
assert_no_stderr() {
	if [[ -n "${stderr}" ]]
	then
		fail "Expected no output on stderr, got: ${stderr}"
	fi
}

################################################################################
# Print the value of a variable assignment GV_X="..." from ocenv.
################################################################################
get_ocenv_assignment() {
	sed -n "s/^${1}=\"\\(.*\\)\"\$/\\1/p" "${GC_TEST_OCENV_FILE}" | head -n 1
}
