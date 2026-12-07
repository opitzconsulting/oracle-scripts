#!/usr/bin/env bats
################################################################################
# Sourcing ocenv: output with/without TTY, abort conditions, files written
# during sourcing (.ocenvrc, login.sql, .bashrc) and basic variables
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver
# shellcheck disable=SC2034 # GV_DRIVER_* are read by ocenv_run (helpers/common.bash)

load helpers/common

setup() {
	setup_ocenv_test
}

@test "notty: sourcing without Oracle software produces no output" {
	load_scenario empty
	ocenv_run notty
	assert_success
	assert_output ""
	assert_no_stderr
}

@test "notty: sourcing on a single instance server produces no output" {
	load_scenario single_instance
	ocenv_run notty
	assert_success
	assert_output ""
	assert_no_stderr
}

@test "notty: sourcing on a GI/RAC server produces no output" {
	load_scenario grid_rac
	ocenv_run notty
	assert_success
	assert_output ""
	assert_no_stderr
}

@test "notty: environment list is skipped, GI home is still detected" {
	load_scenario grid_rac
	ocenv_run notty \
		'echo "GV_GRID_HOME=${GV_GRID_HOME}"' \
		'echo "ALIAS_COUNT=${#GV_ALIAS_LIST[@]}"'
	assert_success
	assert_line "GV_GRID_HOME=/u01/app/19.0.0/grid"
	assert_line "ALIAS_COUNT=0"
}

@test "tty: sourcing shows the version banner and the environment list" {
	load_scenario single_instance
	ocenv_run tty
	assert_success
	assert_no_stderr
	assert_line "## Version: $(get_ocenv_assignment GV_OCENV_VERSION) ($(get_ocenv_assignment GV_OCENV_BUILD))"
	assert_line --regexp '^home +oracle +OraHome_OraDB19Home1 +/u01/app/oracle/product/19.0.0/dbhome_1$'
}

@test "tty: sourcing without Oracle software shows only the banner" {
	load_scenario empty
	ocenv_run tty
	assert_success
	assert_no_stderr
	run grep -v -E '^#|^$' <<< "$(strip_ansi <<< "${output}")"
	assert_output ""
}

@test "bash: ocenv is sourced by the configured test Bash" {
	if [[ -z "${GC_OCENV_TEST_BASH_VERSION}" ]]
	then
		skip "no test Bash configured (OCENV_TEST_BASH), Bash of the image is used"
	fi
	ocenv_run notty \
		'echo "BASH ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}.${BASH_VERSINFO[2]}"'
	assert_success
	assert_no_stderr
	assert_output "BASH ${GC_OCENV_TEST_BASH_VERSION}"
}

@test "unsupported OS: sourcing returns 1 and does not exit the shell" {
	GV_DRIVER_PRELUDE='uname() { echo "Darwin"; }'
	ocenv_run notty 'echo "RC=$?"' 'echo "SHELL_STILL_ALIVE"'
	assert_success
	assert_line "RC=1"
	assert_line "SHELL_STILL_ALIVE"
	assert_equal "$(strip_ansi <<< "${stderr}")" 'OS type "Darwin" not supported. Abort.'
}

@test "linux: GV_OS_TYPE and GC_CMD_READLINK are set" {
	ocenv_run notty \
		'echo "GV_OS_TYPE=${GV_OS_TYPE}"' \
		'echo "GC_CMD_READLINK=${GC_CMD_READLINK}"'
	assert_line "GV_OS_TYPE=Linux"
	assert_line "GC_CMD_READLINK=readlink -f"
}

@test ".ocenvrc: is created with the directory of the script" {
	ocenv_run notty 'echo "GV_SQL_DIR=${GV_SQL_DIR}"' 'echo "GV_BIN_DIR=${GV_BIN_DIR}"'
	assert_success
	run cat "${GV_TEST_HOME}/.ocenvrc"
	assert_output "export GV_SCRIPT_DIR=\"${GV_TEST_SCRIPT_DIR}\""
}

@test ".ocenvrc: an existing file is used and not modified" {
	local LC_CUSTOM_DIR="${GV_TEST_WORK_DIR}/custom"
	mkdir -p "${LC_CUSTOM_DIR}"
	printf 'export GV_SCRIPT_DIR="%s"\n' "${LC_CUSTOM_DIR}" > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty 'echo "GV_SQL_DIR=${GV_SQL_DIR}"' 'echo "GV_BIN_DIR=${GV_BIN_DIR}"'
	assert_success
	assert_line "GV_SQL_DIR=${LC_CUSTOM_DIR}/sql/"
	assert_line "GV_BIN_DIR=${LC_CUSTOM_DIR}/bin/"
	run cat "${GV_TEST_HOME}/.ocenvrc"
	assert_output "export GV_SCRIPT_DIR=\"${LC_CUSTOM_DIR}\""
}

@test "login.sql: is written to GV_SQL_DIR" {
	ocenv_run notty
	assert_success
	assert [ -f "${GV_TEST_SCRIPT_DIR}/sql/login.sql" ]
	run grep -c 'SET SQLPROMPT' "${GV_TEST_SCRIPT_DIR}/sql/login.sql"
	assert_output "1"
}

@test "login.sql: GV_CUSTOM_LOGIN_SQL is appended once" {
	local LC_CUSTOM_SQL="${GV_TEST_WORK_DIR}/custom_login.sql"
	echo "PROMPT custom" > "${LC_CUSTOM_SQL}"
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		printf 'export GV_CUSTOM_LOGIN_SQL="%s"\n' "${LC_CUSTOM_SQL}"
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty '. "${GC_DRIVER_OCENV}"'
	assert_success
	run tail -n 1 "${GV_TEST_SCRIPT_DIR}/sql/login.sql"
	assert_output "@${LC_CUSTOM_SQL}"
	run grep -c -x "@${LC_CUSTOM_SQL}" "${GV_TEST_SCRIPT_DIR}/sql/login.sql"
	assert_output "1"
}

@test "login.sql: a relative GV_CUSTOM_LOGIN_SQL is relative to GV_SQL_DIR" {
	mkdir -p "${GV_TEST_SCRIPT_DIR}/sql"
	echo "PROMPT custom" > "${GV_TEST_SCRIPT_DIR}/sql/custom_login.sql"
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		printf 'export GV_CUSTOM_LOGIN_SQL="%s"\n' "custom_login.sql"
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty
	assert_success
	run tail -n 1 "${GV_TEST_SCRIPT_DIR}/sql/login.sql"
	assert_output "@${GV_TEST_SCRIPT_DIR}/sql/custom_login.sql"
}

@test "login.sql: a missing GV_CUSTOM_LOGIN_SQL file is not referenced" {
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		printf 'export GV_CUSTOM_LOGIN_SQL="%s"\n' "${GV_TEST_WORK_DIR}/missing.sql"
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty
	assert_success
	run grep -c "missing.sql" "${GV_TEST_SCRIPT_DIR}/sql/login.sql"
	assert_output "0"
}

@test "login.sql: cols.sql is called once, before GV_CUSTOM_LOGIN_SQL" {
	local LC_SQL_DIR="${GV_TEST_SCRIPT_DIR}/sql/"
	local LC_CUSTOM_SQL="${GV_TEST_WORK_DIR}/custom_login.sql"
	echo "PROMPT custom" > "${LC_CUSTOM_SQL}"
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		printf 'export GV_CUSTOM_LOGIN_SQL="%s"\n' "${LC_CUSTOM_SQL}"
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty '. "${GC_DRIVER_OCENV}"'
	assert_success
	run grep -c -x "@${LC_SQL_DIR}cols.sql" "${LC_SQL_DIR}login.sql"
	assert_output "1"
	run tail -n 4 "${LC_SQL_DIR}login.sql"
	assert_line --index 0 "SET TERMOUT OFF"
	assert_line --index 1 "@${LC_SQL_DIR}cols.sql"
	assert_line --index 2 "SET TERMOUT ON"
	assert_line --index 3 "@${LC_CUSTOM_SQL}"
}

@test "login.sql: GV_SKIP_DETECT_LINESIZE=TRUE skips cols.sql, files exist" {
	local LC_SQL_DIR="${GV_TEST_SCRIPT_DIR}/sql/"
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		printf 'export GV_SKIP_DETECT_LINESIZE="true"\n'
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty
	assert_success
	run grep -c "cols.sql" "${LC_SQL_DIR}login.sql"
	assert_output "0"
	run grep -c -x "SET LINESIZE   200" "${LC_SQL_DIR}login.sql"
	assert_output "1"
	assert [ -f "${LC_SQL_DIR}cols.sql" ]
	assert [ -f "${LC_SQL_DIR}cols_tmp.sql" ]
	assert [ -f "${LC_SQL_DIR}set_linesize.sh" ]
}

@test "cols.sql: helper files are written to GV_SQL_DIR" {
	local LC_SQL_DIR="${GV_TEST_SCRIPT_DIR}/sql/"
	ocenv_run notty
	assert_success
	assert [ -f "${LC_SQL_DIR}set_linesize.sh" ]
	run cat "${LC_SQL_DIR}cols.sql"
	assert_line --index 0 "HOST /bin/sh \"${LC_SQL_DIR}set_linesize.sh\" \"${LC_SQL_DIR}cols_tmp.sql\""
	assert_line --index 1 "@${LC_SQL_DIR}cols_tmp.sql"
	run cat "${LC_SQL_DIR}cols_tmp.sql"
	assert_output "SET LINESIZE 200"
}

@test "cols.sql: set_linesize.sh writes 200 without terminal" {
	local LC_SQL_DIR="${GV_TEST_SCRIPT_DIR}/sql/"
	local LC_TARGET="${GV_TEST_WORK_DIR}/linesize.sql"
	ocenv_run notty
	assert_success
	run /bin/sh "${LC_SQL_DIR}set_linesize.sh" "${LC_TARGET}" </dev/null
	assert_success
	run cat "${LC_TARGET}"
	assert_output "SET LINESIZE 200"
}

################################################################################
# Run set_linesize.sh on a pseudo terminal (script, util-linux) with a stub of
# "stty" that prints the given output of "stty -a". The test is skipped if
# "script" is not available.
# Parameter 1: output of the "stty" stub
# Result: content of the written SQL file in "output"
################################################################################
run_set_linesize_with_stty() {
	local LC_STTY_OUTPUT="${1}"
	local LC_SQL_DIR="${GV_TEST_SCRIPT_DIR}/sql/"
	local LC_TARGET="${GV_TEST_WORK_DIR}/linesize.sql"
	local LC_STTY_DIR="${GV_TEST_WORK_DIR}/stty-bin"
	command -v script >/dev/null 2>&1 || skip "script (util-linux) not available"
	ocenv_run notty
	assert_success
	mkdir -p "${LC_STTY_DIR}"
	printf '#!/bin/sh\ncat <<"EOT"\n%s\nEOT\n' "${LC_STTY_OUTPUT}" > "${LC_STTY_DIR}/stty"
	chmod +x "${LC_STTY_DIR}/stty"
	PATH="${LC_STTY_DIR}:${PATH}" run script -q -e -c \
		"/bin/sh '${LC_SQL_DIR}set_linesize.sh' '${LC_TARGET}'" /dev/null </dev/null
	assert_success
	run cat "${LC_TARGET}"
}

@test "cols.sql: set_linesize.sh writes the terminal width (Linux format)" {
	run_set_linesize_with_stty "speed 38400 baud; rows 40; columns 123; line = 0;
intr = ^C; quit = ^\\; erase = ^?; kill = ^U; eof = ^D; eol = <undef>;"
	assert_output "SET LINESIZE 123"
}

@test "cols.sql: set_linesize.sh writes the terminal width (AIX format)" {
	## Line with "columns" ends without ";" (source: community.unix.com)
	run_set_linesize_with_stty "speed 38400 baud; 24 rows; 81 columns
eucw 1:1:0:0, scrw 1:1:0:0:
intr = ^C; quit = ^\\; erase = ^H; kill = ^U; eof = ^D; eol = ^@"
	assert_output "SET LINESIZE 81"
}

@test "nls: default values" {
	ocenv_run notty 'echo "NLS_LANG=${NLS_LANG}"' 'echo "NLS_DATE_FORMAT=${NLS_DATE_FORMAT}"'
	assert_line "NLS_LANG=AMERICAN_AMERICA.AL32UTF8"
	assert_line "NLS_DATE_FORMAT=YYYY-MM-DD HH24:MI:SS"
}

@test "nls: values from .ocenvrc" {
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		echo 'export GV_NLS_LANG=GERMAN_GERMANY.WE8MSWIN1252'
		echo 'export GV_NLS_DATE_FORMAT="DD.MM.YYYY"'
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run notty 'echo "NLS_LANG=${NLS_LANG}"' 'echo "NLS_DATE_FORMAT=${NLS_DATE_FORMAT}"'
	assert_line "NLS_LANG=GERMAN_GERMANY.WE8MSWIN1252"
	assert_line "NLS_DATE_FORMAT=DD.MM.YYYY"
}

@test "sqlpath: sql dir, zauberkasten and tpt are put before the original value" {
	local LC_SQL_DIR="${GV_TEST_SCRIPT_DIR}/sql/"
	mkdir -p "${LC_SQL_DIR}tpt" "${LC_SQL_DIR}zauberkasten/sql"
	GV_DRIVER_ENV=(SQLPATH=/orig/sqlpath ORACLE_PATH=/orig/oracle_path)
	ocenv_run notty 'echo "SQLPATH=${SQLPATH}"' 'echo "ORACLE_PATH=${ORACLE_PATH}"'
	assert_line "SQLPATH=${LC_SQL_DIR}:${LC_SQL_DIR}zauberkasten/sql/:${LC_SQL_DIR}tpt/:/orig/sqlpath"
	assert_line "ORACLE_PATH=${LC_SQL_DIR}:${LC_SQL_DIR}zauberkasten/sql/:${LC_SQL_DIR}tpt/:/orig/oracle_path"
}

@test "path: bin directory of the script directory is added" {
	mkdir -p "${GV_TEST_SCRIPT_DIR}/bin"
	ocenv_run notty 'echo "PATH=${PATH}"'
	assert_line --regexp "^PATH=${GV_TEST_SCRIPT_DIR}/bin/:"
}

@test "path: /usr/local/bin is appended once" {
	GV_DRIVER_ENV=(PATH="${GV_TEST_BIN_DIR}:/usr/bin:/bin")
	ocenv_run notty '. "${GC_DRIVER_OCENV}"' 'echo "PATH=${PATH}"'
	assert_line "PATH=${GV_TEST_BIN_DIR}:/usr/bin:/bin:/usr/local/bin"
}

@test "legacy: ORIGINAL_* variables of older versions are migrated" {
	GV_DRIVER_ENV=(ORIGINAL_PATH_PRE_ENVLOAD=/legacy/bin ORIGINAL_SQLPATH_PRE_ENVLOAD=/legacy/sql)
	ocenv_run notty \
		'echo "GC_ORIGINAL_PATH_PRE_ENVLOAD=${GC_ORIGINAL_PATH_PRE_ENVLOAD}"' \
		'echo "GC_ORIGINAL_SQLPATH_PRE_ENVLOAD=${GC_ORIGINAL_SQLPATH_PRE_ENVLOAD}"'
	assert_line "GC_ORIGINAL_PATH_PRE_ENVLOAD=/legacy/bin"
	assert_line "GC_ORIGINAL_SQLPATH_PRE_ENVLOAD=/legacy/sql"
}

@test ".bashrc: alias ocenv is appended with TTY" {
	load_scenario empty
	ocenv_run tty
	assert_success
	run grep -c -x -F "alias ocenv='. \"${GV_TEST_OCENV}\"'" "${GV_TEST_HOME}/.bashrc"
	assert_output "1"
}

@test ".bashrc: an outdated alias is replaced, other lines are kept" {
	load_scenario empty
	cat > "${GV_TEST_HOME}/.bashrc" <<-EOT
	export FOO=1
	alias ocenv='. "/old/location/ocenv"'
	alias ll='ls -l'
	EOT
	ocenv_run tty
	assert_success
	assert_line "Alias \"ocenv\" in ~/.bashrc updated to \"${GV_TEST_OCENV}\""
	run cat "${GV_TEST_HOME}/.bashrc"
	assert_output "$(printf '%s\n' "export FOO=1" "alias ocenv='. \"${GV_TEST_OCENV}\"'" "alias ll='ls -l'")"
}

@test ".bashrc: repeated sourcing does not add the alias twice" {
	load_scenario empty
	ocenv_run tty '. "${GC_DRIVER_OCENV}"' '. "${GC_DRIVER_OCENV}"'
	assert_success
	refute_line --partial 'updated to'
	run grep -c "^alias ocenv=" "${GV_TEST_HOME}/.bashrc"
	assert_output "1"
}

@test ".bashrc: GV_UPDATE_OCENV_ALIAS=FALSE in the environment keeps .bashrc unchanged" {
	load_scenario empty
	printf '%s\n' "alias ocenv='. \"/old/location/ocenv\"'" > "${GV_TEST_HOME}/.bashrc"
	GV_DRIVER_ENV=(GV_UPDATE_OCENV_ALIAS=false)
	ocenv_run tty
	assert_success
	refute_line --partial 'updated to'
	run cat "${GV_TEST_HOME}/.bashrc"
	assert_output "alias ocenv='. \"/old/location/ocenv\"'"
}

@test ".bashrc: GV_UPDATE_OCENV_ALIAS=FALSE in .ocenvrc prevents appending the alias" {
	load_scenario empty
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		echo 'export GV_UPDATE_OCENV_ALIAS="FALSE"'
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run tty envstatus
	assert_success
	assert_line "# Update alias ocenv    : FALSE"
	assert [ ! -e "${GV_TEST_HOME}/.bashrc" ]
}

@test ".bashrc: is not touched without TTY" {
	ocenv_run notty
	assert_success
	assert [ ! -e "${GV_TEST_HOME}/.bashrc" ]
}

@test "help: envhelp and varhelp lines do not exceed 80 characters" {
	ocenv_run notty envhelp varhelp
	assert_success
	## Paths of the test environment are replaced by typical (short) paths.
	## The example overview in envhelp is copied from a real system and exempt.
	run gawk -v "gv_home=${GV_TEST_HOME}" -v "gv_script_dir=${GV_TEST_SCRIPT_DIR}" '
		{
			gsub(gv_script_dir, "/home/oracle/ocenv");
			gsub(gv_home, "/home/oracle");
		}
		/^Example overview:/ { v_skip = 1 }
		v_skip && /^$/       { v_skip = 0 }
		!v_skip && length($0) > 80 { printf("%d chars: %s\n", length($0), $0) }
	' <<< "${output}"
	assert_output ""
}

@test "help: envstatus shows version, build and installation directory" {
	ocenv_run notty envstatus
	assert_success
	assert_line "# OCENV Version $(get_ocenv_assignment GV_OCENV_VERSION) ($(get_ocenv_assignment GV_OCENV_BUILD))"
	assert_line "# Installationsort: ${GV_TEST_SCRIPT_DIR}"
}
