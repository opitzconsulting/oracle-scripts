#!/usr/bin/env bats
################################################################################
# Detection of homes, instances and listeners and switching the environment
# on a server without Grid Infrastructure (scenario single_instance)
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver

load helpers/common

GC_DB_HOME="/u01/app/oracle/product/19.0.0/dbhome_1"
GC_AGENT_HOME="/u01/app/oracle/product/agent13c/agent_13.5.0.0.0"

setup() {
	setup_ocenv_test
	load_scenario single_instance
}

## Run ocenv with TTY and keep only the environment list (without colors)
run_listing() {
	ocenv_run tty "$@"
	assert_success
	assert_no_stderr
	output="$(strip_ansi <<< "${output}" | grep -v -E '^#|^$')"
	mapfile -t lines <<< "${output}"
}

@test "list: ORACLE_HOMEs from the inventory, removed homes are skipped" {
	run_listing
	assert_line --regexp "^home +oracle +OraHome_OraDB19Home1 +${GC_DB_HOME}$"
	assert_line --regexp "^home +oracle +OraHome_agent13c1 +${GC_AGENT_HOME}$"
	refute_line --partial "OraDB12Home1"
}

@test "list_homes: GV_ORA_HOME_LIST contains the listed homes, reset on every call" {
	run_listing \
		'echo "HOMES ${GV_ORA_HOME_LIST[*]}"' \
		'list_homes >/dev/null; list_homes >/dev/null' \
		'echo "COUNT ${#GV_ORA_HOME_LIST[@]}"'
	assert_line "HOMES ${GC_AGENT_HOME} ${GC_DB_HOME}"
	assert_line "COUNT 2"
}

@test "list: running instances are shown as up" {
	run_listing
	assert_line --regexp "^db +oracle +ORCL +\(up\) +${GC_DB_HOME}$"
	assert_line --regexp "^db +oracle +CDB1 +\(up\) +${GC_DB_HOME}$"
}

@test "list: oratab entries that are not running are shown as down" {
	run_listing
	assert_line --regexp "^db +oracle +TEST +\(oratab,down\) +${GC_DB_HOME}$"
	assert_line --regexp "^agent +oracle +AGENT13C +\(oratab\) +${GC_AGENT_HOME}$"
}

@test "list: comments, * entry, -MGMTDB and duplicates are skipped" {
	run_listing
	refute_line --partial "MGMTDB"
	refute_line --regexp '^[a-z]+ +[a-z]* +\*'
	refute_line --partial "OLD:"
	assert_equal "$(grep -c -E ' ORCL ' <<< "${output}")" 1
}

@test "list: running and oratab listeners" {
	run_listing
	assert_line --regexp "^lsnr +oracle +LISTENER +\(up\) +${GC_DB_HOME}$"
	assert_line --regexp "^lsnr +oracle +LISTENER_OLD +\(oratab,down\) +${GC_DB_HOME}$"
}

@test "list: running instance without oratab entry is listed without home and alias" {
	echo "oracle   ora_smon_NOTAB" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	run_listing 'echo "SIDS ${GV_DB_SID_LIST[*]}"' \
		'if alias NOTAB >/dev/null 2>&1; then echo "UNEXPECTED alias NOTAB"; fi'
	assert_line --regexp "^db +oracle +NOTAB +\(up\) *$"
	assert_line "SIDS CDB1 ORCL TEST AGENT13C"
	refute_line --partial "UNEXPECTED"
}

@test "list: running instance without oratab entry gets its home from the process environment" {
	echo "oracle   ora_smon_NOTAB" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	echo "ora_smon_NOTAB ORACLE_SID=NOTAB ORACLE_HOME=${GC_DB_HOME} PATH=/usr/bin" \
		> "${GV_TEST_SCENARIO_DIR}/environ.txt"
	run_listing 'echo "SIDS ${GV_DB_SID_LIST[*]}"' \
		'NOTAB >/dev/null' \
		'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_line --regexp "^db +oracle +NOTAB +\(up\) +${GC_DB_HOME}$"
	assert_line "SIDS CDB1 NOTAB ORCL TEST AGENT13C"
	assert_line "ORACLE_SID=NOTAB ORACLE_HOME=${GC_DB_HOME}"
}

@test "list: home from the process environment without oracle binary is ignored" {
	echo "oracle   ora_smon_NOTAB" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	echo "ora_smon_NOTAB ORACLE_HOME=/u01/app/oracle/product/removed" \
		> "${GV_TEST_SCENARIO_DIR}/environ.txt"
	run_listing 'if alias NOTAB >/dev/null 2>&1; then echo "UNEXPECTED alias NOTAB"; fi'
	assert_line --regexp "^db +oracle +NOTAB +\(up\) *$"
	refute_line --partial "UNEXPECTED"
}

@test "get_oracle_home_from_process: home of the smon process, RC 1 if unknown" {
	set_processes <<-EOF
		oracle   ora_pmon_NOTAB
		oracle   ora_smon_NOTAB
		oracle   ora_smon_NOENV
		oracle   ora_smon_NOBIN
	EOF
	cat > "${GV_TEST_SCENARIO_DIR}/environ.txt" <<-EOF
		ora_pmon_NOTAB ORACLE_HOME=/wrong/pmon
		ora_smon_NOTAB A=1 ORACLE_HOME=${GC_DB_HOME} B=2
		ora_smon_NOBIN ORACLE_HOME=${GC_AGENT_HOME}
	EOF
	ocenv_run notty \
		'echo "HOME=$(get_oracle_home_from_process NOTAB)"' \
		'get_oracle_home_from_process NOENV; echo "NOENV RC=$?"' \
		'get_oracle_home_from_process NOBIN; echo "NOBIN RC=$?"' \
		'get_oracle_home_from_process NOTRUNNING; echo "NOTRUNNING RC=$?"' \
		'get_oracle_home_from_process NOTA; echo "PREFIX RC=$?"'
	assert_success
	assert_no_stderr
	assert_output - <<-EOF
		HOME=${GC_DB_HOME}
		NOENV RC=1
		NOBIN RC=1
		NOTRUNNING RC=1
		PREFIX RC=1
	EOF
}

@test "get_oracle_home_from_process: sg with the GID of the process only if no password is needed" {
	local LC_UID LC_EGID
	LC_UID="$(id -u)"
	LC_EGID="$(id -g)"
	set_processes <<-EOF
		oracle   ora_smon_OWNGID
		oracle   ora_smon_MEMBER
		oracle   ora_smon_NOMEMBER
		oracle   ora_smon_PRIMARY
		oracle   ora_smon_SETGID
		oracle   ora_smon_OTHERUID
	EOF
	cat > "${GV_TEST_SCENARIO_DIR}/environ.txt" <<-EOF
		ora_smon_OWNGID ORACLE_HOME=${GC_DB_HOME}
		ora_smon_MEMBER ORACLE_HOME=${GC_DB_HOME}
		ora_smon_NOMEMBER ORACLE_HOME=${GC_DB_HOME}
		ora_smon_PRIMARY ORACLE_HOME=${GC_DB_HOME}
		ora_smon_SETGID ORACLE_HOME=${GC_DB_HOME}
		ora_smon_OTHERUID ORACLE_HOME=${GC_DB_HOME}
	EOF
	cat > "${GV_TEST_SCENARIO_DIR}/ids.txt" <<-EOF
		ora_smon_OWNGID ${LC_UID} ${LC_UID} ${LC_UID} ${LC_EGID} ${LC_EGID} ${LC_EGID}
		ora_smon_MEMBER ${LC_UID} ${LC_UID} ${LC_UID} 54322 54322 54322
		ora_smon_NOMEMBER ${LC_UID} ${LC_UID} ${LC_UID} 54323 54323 54323
		ora_smon_PRIMARY ${LC_UID} ${LC_UID} ${LC_UID} 54324 54324 54324
		ora_smon_SETGID ${LC_UID} ${LC_UID} ${LC_UID} 54321 54322 54322
		ora_smon_OTHERUID 54321 54321 54321 54322 54322 54322
	EOF
	cat > "${GV_TEST_SCENARIO_DIR}/group.txt" <<-EOF
		dba:x:54322:other,$(id -un)
		backupdba:x:54323:other
		oper:x:54324:
	EOF
	echo "$(id -un):x:${LC_UID}:54324::/root:/bin/bash" > "${GV_TEST_SCENARIO_DIR}/passwd.txt"
	ocenv_run notty \
		'for LV_SID in OWNGID MEMBER NOMEMBER PRIMARY SETGID OTHERUID; do LV_HOME="$(get_oracle_home_from_process "${LV_SID}")"; echo "${LV_SID} RC=$? HOME=${LV_HOME}"; done'
	assert_success
	assert_no_stderr
	assert_output - <<-EOF
		OWNGID RC=0 HOME=${GC_DB_HOME}
		MEMBER RC=0 HOME=${GC_DB_HOME}
		NOMEMBER RC=1 HOME=
		PRIMARY RC=0 HOME=${GC_DB_HOME}
		SETGID RC=1 HOME=
		OTHERUID RC=1 HOME=
	EOF
	## sg is only called if the environment is not readable directly and the
	## user is a member of the group
	assert_equal "$(cat "${GV_TEST_LOG_DIR}/sg.log")" "$(printf 'sg dba -c ps ewww 1002\nsg oper -c ps ewww 1004')"
}

@test "list: GV_DB_SID_LIST and aliases for SIDs in both cases" {
	run_listing \
		'echo "SIDS ${GV_DB_SID_LIST[*]}"' \
		'for LV_ALIAS in ORCL orcl CDB1 cdb1 TEST test AGENT13C agent13c LISTENER LISTENER_OLD OraHome_OraDB19Home1; do alias "${LV_ALIAS}" >/dev/null || echo "MISSING ${LV_ALIAS}"; done' \
		'if alias -- -MGMTDB >/dev/null 2>&1; then echo "UNEXPECTED -MGMTDB"; fi'
	assert_line "SIDS CDB1 ORCL TEST AGENT13C"
	refute_line --partial "MISSING"
	refute_line --partial "UNEXPECTED"
}

@test "list: a lower case SID gets one alias, no duplicate in GV_ALIAS_LIST" {
	echo "lower1:${GC_DB_HOME}:N" >> "${GV_TEST_ROOT}/etc/oratab"
	run_listing \
		'printf "ALIAS %s\n" "${GV_ALIAS_LIST[@]}" | sort | uniq -d | sed "s/^/DUP /"' \
		'alias lower1 >/dev/null && echo "ALIAS_OK lower1"'
	assert_line "ALIAS_OK lower1"
	refute_line --partial "DUP "
}

@test "alias: SID alias sets the instance environment" {
	ocenv_run tty \
		'ORCL >/dev/null' \
		'echo "ORACLE_SID=${ORACLE_SID}"' \
		'echo "ORACLE_HOME=${ORACLE_HOME}"' \
		'echo "ORACLE_BASE=${ORACLE_BASE}"' \
		'echo "PATH_OK=$([[ "${PATH}" == "${ORACLE_HOME}/bin:${ORACLE_HOME}/OPatch:${GC_ORIGINAL_PATH_PRE_ENVLOAD}" ]] && echo yes)"' \
		'echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH}"'
	assert_success
	assert_line "ORACLE_SID=ORCL"
	assert_line "ORACLE_HOME=${GC_DB_HOME}"
	assert_line "ORACLE_BASE=/u01/app/oracle"
	assert_line "PATH_OK=yes"
	assert_line "LD_LIBRARY_PATH=${GC_DB_HOME}/lib:"
}

@test "alias: lower case SID alias sets the same environment" {
	ocenv_run tty 'orcl >/dev/null' 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_line "ORACLE_SID=ORCL ORACLE_HOME=${GC_DB_HOME}"
}

@test "alias: home alias sets ORACLE_HOME" {
	ocenv_run tty \
		'ORCL >/dev/null' \
		'OraHome_OraDB19Home1' \
		'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME} GV_DB_NAME=${GV_DB_NAME-<unset>}"'
	assert_line "ORACLE_SID=OraHome_OraDB19Home1 ORACLE_HOME=${GC_DB_HOME} GV_DB_NAME=<unset>"
}

@test "alias: instance that is not running is shown as IDLE" {
	ocenv_run tty 'TEST'
	assert_success
	assert_line "INSTANCE NAME       : TEST"
	assert_line "INSTANCE STATUS     : IDLE"
}

@test "u: the previously selected instance stays active" {
	ocenv_run tty 'CDB1 >/dev/null' 'u >/dev/null' 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_success
	assert_line "ORACLE_SID=CDB1 ORACLE_HOME=${GC_DB_HOME}"
}

@test "u: without previous instance no environment is active (no GI)" {
	ocenv_run tty 'echo "ORACLE_SID=${ORACLE_SID-<unset>} ORACLE_HOME=${ORACLE_HOME-<unset>}"'
	assert_line "ORACLE_SID=<unset> ORACLE_HOME=<unset>"
}

@test "GV_DEFAULT_ENV_NAME: selects the environment after sourcing" {
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		echo 'export GV_DEFAULT_ENV_NAME="TEST"'
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run tty 'echo "ORACLE_SID=${ORACLE_SID}"'
	assert_success
	assert_line "ORACLE_SID=TEST"
}

@test "GV_DEFAULT_ENV_NAME: an invalid value is reported" {
	{
		printf 'export GV_SCRIPT_DIR="%s"\n' "${GV_TEST_SCRIPT_DIR}"
		echo 'export GV_DEFAULT_ENV_NAME="NOPE"'
	} > "${GV_TEST_HOME}/.ocenvrc"
	ocenv_run tty
	assert_success
	run grep -F 'Failed to source environment specified in variable "GV_DEFAULT_ENV_NAME"' <<< "${stderr}"
	assert_success
}

@test "is_db_running: detects ora_, xe_ and db_ smon processes" {
	set_processes <<-'EOT'
	oracle   ora_smon_ORCL
	oracle   xe_smon_XE
	oracle   db_smon_FREE
	oracle   ora_smon_ORCL2
	EOT
	ocenv_run notty \
		'for LV_SID in ORCL XE FREE ORCL2 ORC NOPE; do is_db_running "${LV_SID}" && echo "UP ${LV_SID}" || echo "DOWN ${LV_SID}"; done' \
		'echo "RUNNING $(get_running_sids | tr "\n" " ")"'
	assert_equal "${lines[*]}" "UP ORCL UP XE UP FREE UP ORCL2 DOWN ORC DOWN NOPE RUNNING FREE ORCL ORCL2 XE "
}
