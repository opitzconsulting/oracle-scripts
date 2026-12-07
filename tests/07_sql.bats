#!/usr/bin/env bats
################################################################################
# SQL execution (exec_sql_data) and instance information (get_sid_info, sta)
# with the SQL*Plus stub (scenario single_instance)
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver
# shellcheck disable=SC2034 # GV_DRIVER_* are read by ocenv_run (helpers/common.bash)

load helpers/common

## Hint of sta on the CHECKS line if there are findings
GC_STA_INFO_HINT='         (exec "sta_checks_info" for details)'
## Separator between the sections of the sta output
GC_STA_SEPARATOR="$(printf '=%.0s' {1..60})"

setup() {
	setup_ocenv_test
	load_scenario single_instance
	write_test_file_check
}

## Check for the tests of the check framework (sta), defined only in the
## tests. Checks the file ${HOME}/test_file_<DB_UNIQUE_NAME>.txt:
## not empty: OK, empty: WARN, missing: CRIT.
## GV_STA_TEST_SETUP: driver code line that loads it as the only check.
write_test_file_check() {
	cat > "${GV_TEST_WORK_DIR}/test_file_check.sh" <<-'EOF'
		sta_check_test_file() {
		  local LC_FILE="${HOME}/test_file_${GV_DB_UNIQUE_NAME}.txt"
		  if [[ ! -f "${LC_FILE}" ]]
		  then
		    sta_check_add_finding "TEST_FILE" "CRIT" "File \"${LC_FILE}\" does not exist"
		  elif [[ ! -s "${LC_FILE}" ]]
		  then
		    sta_check_add_finding "TEST_FILE" "WARN" "File \"${LC_FILE}\" is empty"
		  fi
		}
		GC_STA_CHECKS=(sta_check_test_file)
	EOF
	GV_STA_TEST_SETUP=". '${GV_TEST_WORK_DIR}/test_file_check.sh'"
}

@test "exec_sql_data: fails without SQL" {
	ocenv_run notty 'exec_sql_data ""; echo "RC=$?"'
	assert_output "RC=1"
	assert_equal "${stderr}" 'Method "exec_sql_data" needs one (non-empty) parameter. Abort'
}

@test "exec_sql_data: fails if the instance is not running" {
	ocenv_run notty 'myoraenv TEST' 'exec_sql_data "SELECT 1 FROM dual"; echo "RC=$?"'
	assert_output "RC=1"
	assert_equal "${stderr}" 'Database-instance "TEST" is not running. Cannot execute query. Abort'
	assert [ ! -e "${GV_TEST_LOG_DIR}/sqlplus.log" ]
}

@test "exec_sql_data: appends \";\", runs as sysdba without TWO_TASK and SQLPATH" {
	GV_DRIVER_ENV=(TWO_TASK=remote_db)
	ocenv_run notty 'myoraenv ORCL' 'exec_sql_data "SELECT 1 FROM dual"; echo "RC=$?"'
	assert_success
	assert_output "$(printf '%s\n' "STUB_RESULT ORACLE_SID=ORCL" "RC=0")"
	run cat "${GV_TEST_LOG_DIR}/sqlplus.log"
	assert_line --index 0 --regexp '^=== sqlplus -L -S / as sysdba ORACLE_SID=ORCL .* TWO_TASK=<unset> SQLPATH=<unset>$'
	assert_line "SELECT 1 FROM dual;"
	assert_line "WHENEVER SQLERROR EXIT FAILURE;"
	assert_line "EXIT;"
}

@test "exec_sql_data: returns the exit code of SQL*Plus" {
	GV_DRIVER_ENV=(GV_OCENV_TEST_SQLPLUS_RC=3)
	ocenv_run notty 'myoraenv ORCL' 'exec_sql_data "SELECT 1 FROM dual" >/dev/null; echo "RC=$?"'
	assert_output "RC=3"
}

@test "exec_on_all_sids: executes the SQL on every running instance" {
	ocenv_run tty 'exec_on_all_sids "SELECT 1 FROM dual"'
	assert_success
	assert_line "STUB_RESULT ORACLE_SID=CDB1"
	assert_line "STUB_RESULT ORACLE_SID=ORCL"
	refute_line --partial "ORACLE_SID=TEST"
}

@test "get_sid_info: exports instance and database information" {
	ocenv_run notty \
		'myoraenv ORCL' \
		'get_sid_info' \
		'for LV_VAR in GV_INSTANCE_STATUS GV_INSTANCE_STARTUP GV_DB_VERSION GV_DB_VERSION_FULL GV_IS_CDB GV_DB_NAME GV_DB_ID GV_DB_LOG_MODE GV_DB_ROLE GV_DB_FORCE_LOGGING GV_DB_FLASHBACK_ON GV_DB_UNIQUE_NAME_LC GV_ORACLE_SID_LC GV_INSTANCE_ALERT_LOG GV_INSTANCE_DRC_LOG GV_INSTANCE_DIAGNOSTIC_DEST; do echo "${LV_VAR}=${!LV_VAR}"; done' \
		'echo "COMPAT_GREEN=$([[ "${GV_COMPAT_COLOR}" == "${GV_B_GREEN}" ]] && echo yes)"'
	assert_success
	assert_line 'GV_INSTANCE_STATUS=OPEN (READ WRITE)'
	assert_line 'GV_INSTANCE_STARTUP=2026-11-20 10:00:00'
	assert_line 'GV_DB_VERSION=19.0.0.0.0'
	assert_line 'GV_DB_VERSION_FULL=19.24.0.0.0'
	assert_line 'GV_IS_CDB=NO'
	assert_line 'GV_DB_NAME=ORCL'
	assert_line 'GV_DB_ID=1234567890'
	assert_line 'GV_DB_LOG_MODE=ARCHIVELOG'
	assert_line 'GV_DB_ROLE=PRIMARY'
	assert_line 'GV_DB_FORCE_LOGGING=YES'
	assert_line 'GV_DB_FLASHBACK_ON=NO'
	assert_line 'GV_DB_UNIQUE_NAME_LC=orcl'
	assert_line 'GV_ORACLE_SID_LC=orcl'
	assert_line 'GV_INSTANCE_ALERT_LOG=/u01/app/oracle/diag/rdbms/orcl/ORCL/trace/alert_ORCL.log'
	assert_line 'GV_INSTANCE_DRC_LOG=/u01/app/oracle/diag/rdbms/orcl/ORCL/trace/drcORCL.log'
	assert_line 'GV_INSTANCE_DIAGNOSTIC_DEST=/u01/app/oracle/diag/rdbms/orcl/ORCL'
	assert_line 'COMPAT_GREEN=yes'
}

@test "get_sid_info: a newer alert log in background_dump_dest is preferred" {
	local LC_BDUMP="/u01/app/oracle/admin/ORCL/bdump"
	sed -i "s|^\(REALOUTPUT::export GV_INSTANCE_BDUMP_DEST=\).*|\1\"${LC_BDUMP}\"|" \
		"${GV_TEST_SCENARIO_DIR}/sql/ORCL.sidinfo"
	write_fixture_file "${LC_BDUMP}/alert_ORCL.log" <<< "alert log"
	ocenv_run notty 'myoraenv ORCL' 'get_sid_info' \
		'echo "ALERT=${GV_INSTANCE_ALERT_LOG}"' 'echo "DRC=${GV_INSTANCE_DRC_LOG}"' \
		'echo "DIAG=${GV_INSTANCE_DIAGNOSTIC_DEST}"'
	assert_line "ALERT=${LC_BDUMP}/alert_ORCL.log"
	assert_line "DRC=${LC_BDUMP}/drcORCL.log"
	assert_line "DIAG=/u01/app/oracle"
}

@test "get_sid_info: SQL*Plus failure sets status IDLE" {
	GV_DRIVER_ENV=(GV_OCENV_TEST_SQLPLUS_RC=1)
	ocenv_run notty 'myoraenv ORCL' 'get_sid_info' 'echo "STATUS=${GV_INSTANCE_STATUS}"'
	assert_output "STATUS=IDLE"
}

@test "sta: shows the summary of a non-CDB" {
	ocenv_run notty 'myoraenv ORCL' 'sta'
	assert_success
	strip_ansi_from_output
	assert_line "INSTANCE NAME       : ORCL"
	assert_line "INSTANCE STATUS     : OPEN (READ WRITE)"
	assert_line "ORACLE_HOME VERSION : 19.0.0.0.0"
	assert_line "COMPATIBLE PARAMETER: 19.0.0"
	assert_line "DB UNIQUE NAME      : ORCL"
	assert_line "DB is CDB           : NO"
	refute_line "PDBs"
	## Separators: top, before the checks, bottom
	assert_line --index 0 "${GC_STA_SEPARATOR}"
	assert_output --partial "${GC_STA_SEPARATOR}"$'\n'"CHECKS              : "
	assert_equal "${lines[-1]}" "${GC_STA_SEPARATOR}"
}

@test "sta: lists the PDBs of a CDB and fills GV_PDB_LIST" {
	ocenv_run notty 'myoraenv CDB1' 'sta' 'echo "GV_PDB_LIST=${GV_PDB_LIST[*]}"'
	assert_success
	strip_ansi_from_output
	assert_line --regexp '^COMPATIBLE PARAMETER: 19\.3\.0 +\(exec "compatible_info" for details\)$'
	refute_line --partial "DB is CDB"
	assert_output --partial "${GC_STA_SEPARATOR}"$'\n'"PDBs"$'\n'
	assert_line --regexp '^ +PDB1 +READ WRITE +NO +2026-11-21 08:31:00 +YES *$'
	assert_line --regexp '^ +PDB2 +MOUNTED +NO +YES *$'
	assert_line "GV_PDB_LIST=PDB1 PDB2"
}

@test "sta: shows a CDB without PDBs in the line DB is CDB" {
	: > "${GV_TEST_SCENARIO_DIR}/sql/CDB1.pdbs"
	ocenv_run notty 'myoraenv CDB1' 'sta' 'echo "PDB_COUNT=${#GV_PDB_LIST[@]}"'
	assert_success
	strip_ansi_from_output
	assert_line "DB is CDB           : YES (no PDBs created)"
	refute_line "PDBs"
	assert_line "PDB_COUNT=0"
}

## Write ~/.ocenvrc with the script directory and the given lines
write_ocenvrc() {
	{
		echo "export GV_SCRIPT_DIR=\"${GV_TEST_SCRIPT_DIR}\""
		printf '%s\n' "$@"
	} > "${GV_TEST_HOME}/.ocenvrc"
}

## Run sta for an instance with the test check, then the given driver code
## lines; output without colors
run_sta_checks_for() {
	ocenv_run notty "myoraenv ${1}" "${GV_STA_TEST_SETUP}" 'sta' "${@:2}"
	assert_success
	assert_no_stderr
	strip_ansi_from_output
}

@test "sta checks: CRIT if the test file is missing" {
	run_sta_checks_for ORCL 'printf "FINDING %s\n" "${GV_STA_FINDINGS[@]}"'
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT TEST_FILE: File \"${GV_TEST_HOME}/test_file_ORCL.txt\" does not exist"
	assert_line "FINDING CRIT|TEST_FILE|File \"${GV_TEST_HOME}/test_file_ORCL.txt\" does not exist"
}

@test "sta checks: WARN if the test file is empty" {
	touch "${GV_TEST_HOME}/test_file_ORCL.txt"
	run_sta_checks_for ORCL
	assert_line "CHECKS              : 0 CRIT, 1 WARN${GC_STA_INFO_HINT}"
	assert_line "   WARN TEST_FILE: File \"${GV_TEST_HOME}/test_file_ORCL.txt\" is empty"
}

@test "sta checks: OK if the test file is not empty" {
	echo "content" > "${GV_TEST_HOME}/test_file_CDB1_SITE1.txt"
	run_sta_checks_for CDB1 'echo "FINDINGS=${#GV_STA_FINDINGS[@]}"'
	assert_line "CHECKS              : OK"
	refute_line --regexp '^   (OK|WARN|CRIT) '
	assert_line "FINDINGS=0"
}

@test "sta checks: colors of summary and findings" {
	ocenv_run notty 'myoraenv ORCL' "${GV_STA_TEST_SETUP}" 'sta' \
		'touch "${HOME}/test_file_ORCL.txt"' 'sta' \
		'GV_STA_CHECKS_ACCEPTED_ORCL="TEST_FILE"' 'sta'
	assert_success
	local LC_RED=$'\e[01;31m' LC_GREEN=$'\e[01;32m' LC_YELLOW=$'\e[01;33m' LC_CLR=$'\e[0m'
	assert_line "CHECKS              : ${LC_YELLOW}0 CRIT, 1 WARN${LC_CLR}${GC_STA_INFO_HINT}"
	assert_line --partial "  ${LC_YELLOW}WARN${LC_CLR} TEST_FILE: "
	assert_line "CHECKS              : ${LC_GREEN}OK (1 manually accepted)${LC_CLR}${GC_STA_INFO_HINT}"
	assert_line --partial "  ${LC_GREEN}OK  ${LC_CLR} TEST_FILE: "
	assert_line "CHECKS              : ${LC_RED}1 CRIT, 0 WARN${LC_CLR}${GC_STA_INFO_HINT}"
	assert_line --partial "  ${LC_RED}CRIT${LC_CLR} TEST_FILE: "
}

@test "sta checks: disabled globally in .ocenvrc" {
	write_ocenvrc 'export GV_STA_CHECKS_ENABLED="false"'
	run_sta_checks_for ORCL
	assert_line "CHECKS              : disabled (GV_STA_CHECKS_ENABLED in ~/.ocenvrc)"
	refute_line --partial "TEST_FILE"
}

@test "sta checks: disabled per DB_UNIQUE_NAME (case insensitive)" {
	write_ocenvrc 'export GV_STA_CHECKS_DISABLED_DBS="OTHER cdb1_site1"'
	run_sta_checks_for CDB1
	assert_line "CHECKS              : disabled (GV_STA_CHECKS_DISABLED_DBS in ~/.ocenvrc)"
	run_sta_checks_for ORCL
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
}

@test "sta checks: findings accepted per DB_UNIQUE_NAME in .ocenvrc" {
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_CDB1_SITE1="OTHER_CHECK test_file"'
	run_sta_checks_for CDB1 'printf "FINDING %s\n" "${GV_STA_FINDINGS[@]}"'
	assert_line "CHECKS              : OK (1 manually accepted)${GC_STA_INFO_HINT}"
	assert_line "   OK   TEST_FILE: File \"${GV_TEST_HOME}/test_file_CDB1_SITE1.txt\" does not exist (manually accepted, CRIT)"
	assert_line --regexp '^FINDING ACCEPTED_CRIT\|TEST_FILE\|'
	## Acceptance applies to CDB1_SITE1 only
	run_sta_checks_for ORCL
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
}

@test "sta checks: accepted and open findings are counted separately" {
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="TEST_FILE"'
	run_sta_checks_for ORCL \
		'sta_check_two() { sta_check_add_finding TWO WARN "second"; sta_check_add_finding THREE CRIT "third"; }' \
		'GC_STA_CHECKS+=(sta_check_two)' 'sta'
	assert_line "CHECKS              : 1 CRIT, 1 WARN (1 manually accepted)${GC_STA_INFO_HINT}"
	assert_line "   WARN TWO: second"
	assert_line "   CRIT THREE: third"
}

@test "sta checks: missing and failing check functions are reported" {
	run_sta_checks_for ORCL \
		'sta_check_fails() { return 3; }' \
		'GC_STA_CHECKS=(sta_check_missing sta_check_fails)' 'sta'
	assert_line "CHECKS              : 0 CRIT, 2 WARN${GC_STA_INFO_HINT}"
	assert_line '   WARN STA_CHECKS: Check function "sta_check_missing" does not exist'
	assert_line '   WARN STA_CHECKS: Check function "sta_check_fails" failed (RC=3)'
}

@test "sta checks: not executed for instances that are not running" {
	run_sta_checks_for TEST 'echo "FINDINGS=${#GV_STA_FINDINGS[@]}"'
	refute_line --partial "CHECKS"
	assert_line "FINDINGS=0"
}

@test "print_sta_finding: wraps at the width, following lines indented" {
	ocenv_run notty \
		'print_sta_finding 40 "CRIT" "ID: one two three four five six seven eight nine ten eleven"' \
		'print_sta_finding 40 "WARN" "short"' \
		'print_sta_finding 40 "WARN" "long /a/very/long/path/that/does/not/fit/into/one/line end"' \
		'print_sta_finding "" "OK  " "ID: one two three four five six seven eight nine ten eleven"'
	assert_success
	assert_output "$(printf '%s\n' \
		"   CRIT ID: one two three four five six" \
		"        seven eight nine ten eleven" \
		"   WARN short" \
		"   WARN long" \
		"        /a/very/long/path/that/does/not/fit/into/one/line" \
		"        end" \
		"   OK   ID: one two three four five six seven eight nine ten eleven")"
}

@test "get_terminal_width: COLUMNS, tput or 80, at least 40" {
	ocenv_run notty 'COLUMNS=132 get_terminal_width' 'COLUMNS=20 get_terminal_width' \
		'tput() { echo 100; }' 'COLUMNS="" get_terminal_width' \
		'tput() { return 1; }' 'COLUMNS="" get_terminal_width'
	assert_output "$(printf '%s\n' "132" "80" "100" "80")"
}

@test "sta_checks_info: hint if there are no findings" {
	ocenv_run notty 'sta_checks_info'
	assert_success
	strip_ansi_from_output
	assert_output 'No findings of the checks for the current environment (execute "sta" first).'
	echo "content" > "${GV_TEST_HOME}/test_file_CDB1_SITE1.txt"
	run_sta_checks_for CDB1 'sta_checks_info'
	assert_line 'No findings of the checks for the current environment (execute "sta" first).'
}

@test "sta_checks_info: findings per check and lines for .ocenvrc" {
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="OTHER_CHECK test_file"' \
		'export GV_STA_CHECKS_DISABLED_DBS="DB1"'
	run_sta_checks_for ORCL \
		'sta_check_two() { sta_check_add_finding TWO WARN "second"; sta_check_add_finding THREE CRIT "third"; sta_check_add_finding TWO CRIT "fourth"; }' \
		'sta_check_two_info() { echo "Background of TWO"; }' \
		'GC_STA_CHECKS+=(sta_check_two)' 'sta >/dev/null' 'sta_checks_info'
	assert_line "Findings of the checks for DB_UNIQUE_NAME ORCL (instance ORCL)"
	assert_line "   OK   File \"${GV_TEST_HOME}/test_file_ORCL.txt\" does not exist (manually accepted, CRIT)"
	assert_line "   WARN second"
	assert_line "   CRIT fourth"
	assert_line "   CRIT third"
	assert_line "  Background of TWO"
	assert_line '  export GV_STA_CHECKS_ACCEPTED_ORCL="OTHER_CHECK test_file TWO THREE"'
	assert_line '  export GV_STA_CHECKS_DISABLED_DBS="DB1 ORCL"'
	## Order: checks in order of their first finding, findings grouped per check
	run grep -E '^(TEST_FILE|TWO|THREE)$|^   (OK|WARN|CRIT) ' \
		<<< "$(sed -n '/^Findings of the checks/,$p' <<< "${output}")"
	assert_output "$(printf '%s\n' "TEST_FILE" \
		"   OK   File \"${GV_TEST_HOME}/test_file_ORCL.txt\" does not exist (manually accepted, CRIT)" \
		"TWO" "   WARN second" "   CRIT fourth" "THREE" "   CRIT third")"
}

@test "sta_checks_info: no accept line if all findings are accepted" {
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="TEST_FILE"'
	run_sta_checks_for ORCL 'sta_checks_info'
	refute_line --partial "export GV_STA_CHECKS_ACCEPTED_ORCL"
	assert_line '  export GV_STA_CHECKS_DISABLED_DBS="ORCL"'
}

@test "sta_checks_info: info texts of the checks fit into 80 columns (indented)" {
	local LV_FUNCTION
	for LV_FUNCTION in sta_check_lic_mgmt_pack_access_info sta_check_lic_inmemory_info \
		sta_check_lic_sql_tuning_sets_info sta_check_lic_sql_tuning_advisor_info \
		sta_check_lic_active_data_guard_info sta_check_sta_checks_info
	do
		ocenv_run notty "${LV_FUNCTION}"
		assert_success
		refute_output ""
		## sta_checks_info indents the text by 2 characters, URLs are excepted
		run awk 'length($0) > 78 && $0 !~ /https:\/\//' <<< "${output}"
		assert_output ""
	done
	run_sts_check "${GC_BANNER_SE2_19}" 1 1
	ocenv_run notty 'myoraenv ORCL' 'GC_STA_CHECKS=(sta_check_lic_sql_tuning_sets)' 'sta >/dev/null' 'sta_checks_info'
	assert_success
	strip_ansi_from_output
	assert_line "    EXEC DBMS_AUTO_TASK_ADMIN.DISABLE('Auto STS Capture Task', NULL, NULL);"
}

@test "sta_check_add_finding: rejects invalid parameters" {
	ocenv_run notty 'sta_check_add_finding ID INFO "text"; echo "RC=$?"' \
		'sta_check_add_finding "" WARN "text"; echo "RC=$?"' \
		'echo "FINDINGS=${#GV_STA_FINDINGS[@]}"'
	assert_output "$(printf '%s\n' "RC=1" "RC=1" "FINDINGS=0")"
	assert_equal "${stderr}" "$(printf '%s\n' \
		"sta_check_add_finding: Parameters: <CHECK_ID> <WARN|CRIT> <message>" \
		"sta_check_add_finding: Parameters: <CHECK_ID> <WARN|CRIT> <message>")"
}

@test "get_sta_check_db_key: upper case, invalid characters replaced" {
	ocenv_run notty 'get_sta_check_db_key "Test_Fra"' 'get_sta_check_db_key "db#1\$x"'
	assert_output "$(printf '%s\n' "TEST_FRA" "DB_1_X")"
}

@test "clroraenv: unsets GV_STA_FINDINGS" {
	ocenv_run notty 'myoraenv ORCL' "${GV_STA_TEST_SETUP}" 'sta >/dev/null' \
		'echo "BEFORE=${#GV_STA_FINDINGS[@]}"' 'clroraenv' \
		'echo "AFTER=${GV_STA_FINDINGS+yes}"'
	assert_output "$(printf '%s\n' "BEFORE=1" "AFTER=")"
}

## Checks with SQL for the tests of gather_sta_check_data. Writes the file and
## the SQL*Plus answer for ORCL, sets GV_STA_TEST_CHECKS (driver code line).
setup_sql_checks() {
	cat > "${GV_TEST_WORK_DIR}/sql_checks.sh" <<-'EOF'
		sta_check_param_a() {
		  local LV_VALUE
		  if ! LV_VALUE="$(get_sta_check_data PARAM_A)"
		  then
		    sta_check_add_finding PARAM_A WARN "no data"
		  elif [[ "${LV_VALUE}" != "TRUE" ]]
		  then
		    sta_check_add_finding PARAM_A CRIT "param_a is ${LV_VALUE}"
		  fi
		}
		sta_check_param_a_sql() {
		  echo "SELECT 'STA'||'DATA::PARAM_A::'||value FROM v\$parameter WHERE name = 'param_a';"
		}
		sta_check_pdb_values() {
		  local LV_VALUES
		  if LV_VALUES="$(get_sta_check_data PDB_VALUE)"
		  then
		    sta_check_add_finding PDB_VALUES WARN "$(paste -s -d, - <<< "${LV_VALUES}")"
		  fi
		}
		sta_check_pdb_values_sql() {
		  echo "SELECT 'STA'||'DATA::PDB_VALUE::'||name||'='||value FROM v\$pdbs;"
		}
		GC_STA_CHECKS=(sta_check_param_a sta_check_pdb_values)
	EOF
	printf '%s\n' "STADATA::PARAM_A::FALSE" "STADATA::PARAM_A2::other" \
		"STADATA::PDB_VALUE::PDB1=a::b" "STADATA::PDB_VALUE::PDB2=c" \
		> "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	GV_STA_TEST_CHECKS=". '${GV_TEST_WORK_DIR}/sql_checks.sh'"
}

@test "sta checks: SQL of all checks is executed with one SQL*Plus call" {
	setup_sql_checks
	run_sta_checks_for ORCL "${GV_STA_TEST_CHECKS}" \
		'echo "=== sta" >> "${GC_OCENV_TEST_LOG_DIR}/sqlplus.log"' 'sta'
	assert_line "CHECKS              : 1 CRIT, 1 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT PARAM_A: param_a is FALSE"
	assert_line "   WARN PDB_VALUES: PDB1=a::b,PDB2=c"
	run sed -n '/^=== sta$/,$p' "${GV_TEST_LOG_DIR}/sqlplus.log"
	## get_sid_info and gather_sta_check_data
	assert_equal "$(grep -c '^=== sqlplus ' <<< "${output}")" "2"
	assert_line "WHENEVER SQLERROR CONTINUE;"
	assert_line "SELECT 'STA'||'DATA::DB_BANNER::'||banner FROM v\$version WHERE banner LIKE '%Oracle%Database%';"
	assert_line "SELECT 'STA'||'DATA::PARAM_A::'||value FROM v\$parameter WHERE name = 'param_a';"
	assert_line "SELECT 'STA'||'DATA::PDB_VALUE::'||name||'='||value FROM v\$pdbs;"
	assert_line "SELECT 'x' FROM dual;"
}

@test "sta checks: no SQL*Plus call if no check has SQL" {
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_test_file)' \
		'echo "=== sta" >> "${GC_OCENV_TEST_LOG_DIR}/sqlplus.log"' 'sta'
	run sed -n '/^=== sta$/,$p' "${GV_TEST_LOG_DIR}/sqlplus.log"
	## get_sid_info only
	assert_equal "$(grep -c '^=== sqlplus ' <<< "${output}")" "1"
}

@test "sta checks: SQL errors are reported as WARN" {
	setup_sql_checks
	echo "ORA-00942: table or view does not exist" >> "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL "${GV_STA_TEST_CHECKS}" 'sta'
	assert_line "CHECKS              : 1 CRIT, 2 WARN${GC_STA_INFO_HINT}"
	assert_line "   WARN STA_CHECKS: SQL error in check queries: ORA-00942: table or view does not exist"
}

@test "sta checks: failing SQL*Plus call is reported, checks run without data" {
	setup_sql_checks
	run_sta_checks_for ORCL "${GV_STA_TEST_CHECKS}" \
		'eval "orig_$(declare -f exec_sql_data)"' \
		'exec_sql_data() { if [[ "${1}" == *DATA::* ]]; then echo "ORA-03113: end-of-file on communication channel"; return 1; fi; orig_exec_sql_data "$@"; }' \
		'sta' 'echo "DATA=${GV_STA_CHECK_DATA}"'
	assert_line "   WARN STA_CHECKS: SQL queries for checks failed (RC=1): ORA-03113: end-of-file on communication channel"
	assert_line "   WARN PARAM_A: no data"
	assert_line "DATA="
}

@test "get_sta_check_data: values of a key, return codes" {
	ocenv_run notty \
		'GV_STA_CHECK_DATA=$'"'"'KEY::v1\nKEY2::other\nKEY::v2::with colons\nKEY_EMPTY::'"'" \
		'get_sta_check_data KEY; echo "RC=$?"' \
		'echo "EMPTY=[$(get_sta_check_data KEY_EMPTY)] RC=$?"' \
		'get_sta_check_data MISSING; echo "RC=$?"' \
		'get_sta_check_data; echo "RC=$?"'
	assert_output "$(printf '%s\n' "v1" "v2::with colons" "RC=0" "EMPTY=[] RC=0" "RC=1" "RC=2")"
	assert_equal "${stderr}" "get_sta_check_data: Parameter 1 (key) is required."
}

## Banners of v$version per edition
GC_BANNER_EE_19="Oracle Database 19c Enterprise Edition Release 19.0.0.0.0 - Production"
GC_BANNER_EE_EXTREME="Oracle Database 19c EE Extreme Perf Release 19.0.0.0.0 - Production"
GC_BANNER_SE2_19="Oracle Database 19c Standard Edition 2 Release 19.0.0.0.0 - Production"
GC_BANNER_SE_11="Oracle Database 11g Release 11.2.0.4.0 - 64bit Production"
GC_BANNER_XE_21="Oracle Database 21c Express Edition Release 21.0.0.0.0 - Production"
GC_BANNER_FREE_23="Oracle Database 23ai Free Release 23.0.0.0.0 - Develop, Learn, and Run for Free"

@test "get_sta_check_db_edition: edition from the banner" {
	local LV_CASE LV_BANNER LV_EXPECTED
	for LV_CASE in "EE|${GC_BANNER_EE_19}" "EE|${GC_BANNER_EE_EXTREME}" \
		"SE|${GC_BANNER_SE2_19}" "SE|${GC_BANNER_SE_11}" \
		"XE|${GC_BANNER_XE_21}" "XE|${GC_BANNER_FREE_23}"
	do
		LV_EXPECTED="${LV_CASE%%|*}"
		LV_BANNER="${LV_CASE#*|}"
		ocenv_run notty "GV_STA_CHECK_DATA='DB_BANNER::${LV_BANNER}'" \
			'get_sta_check_db_edition; echo "RC=$?"'
		assert_output "$(printf '%s\n' "${LV_EXPECTED}" "RC=0")"
	done
	ocenv_run notty 'GV_STA_CHECK_DATA=""' 'get_sta_check_db_edition; echo "RC=$?"'
	assert_output "RC=1"
}

## Run sta for ORCL with the license check only and the given SQL answers
run_mgmt_pack_check() {
	printf '%s\n' "STADATA::DB_BANNER::${1}" "STADATA::MGMT_PACK_ACCESS::${2}" "x" \
		> "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_mgmt_pack_access)' 'sta'
}

@test "sta check LIC_MGMT_PACK_ACCESS: NONE is OK on every edition" {
	local LV_BANNER
	for LV_BANNER in "${GC_BANNER_EE_19}" "${GC_BANNER_SE2_19}" "${GC_BANNER_SE_11}" "${GC_BANNER_XE_21}"
	do
		run_mgmt_pack_check "${LV_BANNER}" "NONE"
		refute_line --partial "LIC_MGMT_PACK_ACCESS"
		assert_equal "$(grep -c '^CHECKS              : OK$' <<< "${output}")" "1"
	done
}

@test "sta check LIC_MGMT_PACK_ACCESS: CRIT on Standard Edition and XE" {
	run_mgmt_pack_check "${GC_BANNER_SE2_19}" "DIAGNOSTIC+TUNING"
	assert_line "   CRIT LIC_MGMT_PACK_ACCESS: control_management_pack_access is \"DIAGNOSTIC+TUNING\", must be \"NONE\" on SE (packs cannot be licensed)"
	run_mgmt_pack_check "${GC_BANNER_SE_11}" "diagnostic"
	assert_line "   CRIT LIC_MGMT_PACK_ACCESS: control_management_pack_access is \"DIAGNOSTIC\", must be \"NONE\" on SE (packs cannot be licensed)"
	run_mgmt_pack_check "${GC_BANNER_FREE_23}" "DIAGNOSTIC"
	assert_line "   CRIT LIC_MGMT_PACK_ACCESS: control_management_pack_access is \"DIAGNOSTIC\", must be \"NONE\" on XE (packs cannot be licensed)"
}

@test "sta check LIC_MGMT_PACK_ACCESS: WARN on Enterprise Edition" {
	run_mgmt_pack_check "${GC_BANNER_EE_19}" "DIAGNOSTIC"
	assert_line "CHECKS              : 0 CRIT, 1 WARN${GC_STA_INFO_HINT}"
	assert_line "   WARN LIC_MGMT_PACK_ACCESS: control_management_pack_access is \"DIAGNOSTIC\", usage requires a license for Diagnostics Pack"
	run_mgmt_pack_check "${GC_BANNER_EE_EXTREME}" "DIAGNOSTIC+TUNING"
	assert_line "   WARN LIC_MGMT_PACK_ACCESS: control_management_pack_access is \"DIAGNOSTIC+TUNING\", usage requires a license for Diagnostics Pack and Tuning Pack"
}

@test "sta check LIC_MGMT_PACK_ACCESS: WARN without data, acceptable in .ocenvrc" {
	printf '%s\n' "x" > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_mgmt_pack_access)' 'sta'
	assert_line "   WARN LIC_MGMT_PACK_ACCESS: control_management_pack_access or edition could not be determined"
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="LIC_MGMT_PACK_ACCESS"'
	run_mgmt_pack_check "${GC_BANNER_EE_19}" "DIAGNOSTIC+TUNING"
	assert_line "CHECKS              : OK (1 manually accepted)${GC_STA_INFO_HINT}"
}

## Run sta for ORCL with the In-Memory check only
## Parameters: inmemory_force, inmemory_size, number of Exadata cells
run_inmemory_check() {
	printf '%s\n' "STADATA::DB_BANNER::${GC_BANNER_EE_19}" "STADATA::INMEMORY_FORCE::${1}" \
		"STADATA::INMEMORY_SIZE::${2}" "STADATA::EXADATA_CELLS::${3}" "x" \
		> "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_inmemory)' 'sta'
}

GC_GIB=1073741824

@test "sta check LIC_INMEMORY: OK cases" {
	local LV_CASE
	for LV_CASE in "OFF ${GC_GIB} 3" "BASE_LEVEL ${GC_GIB} 3" "base_level ${GC_GIB} 0" \
		"NOT_AVAILABLE 0 0" "DEFAULT 0 0" "DEFAULT 0 3" "CELLMEMORY_LEVEL 0 0"
	do
		# shellcheck disable=SC2086 # split the case into the three parameters
		run_inmemory_check ${LV_CASE}
		refute_line --partial "LIC_INMEMORY"
		assert_equal "$(grep -c '^CHECKS              : OK$' <<< "${output}")" "1"
	done
}

@test "sta check LIC_INMEMORY: CRIT for CELLMEMORY_LEVEL on Exadata" {
	run_inmemory_check CELLMEMORY_LEVEL 0 3
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line '   CRIT LIC_INMEMORY: inmemory_force is "CELLMEMORY_LEVEL" on Exadata, In-Memory is used in the storage cells (independent of inmemory_size)'
}

@test "sta check LIC_INMEMORY: CRIT for DEFAULT or CELLMEMORY_LEVEL with inmemory_size" {
	run_inmemory_check DEFAULT "${GC_GIB}" 0
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT LIC_INMEMORY: inmemory_force is \"DEFAULT\" and inmemory_size is ${GC_GIB} bytes, In-Memory is used in the database"
	run_inmemory_check cellmemory_level "${GC_GIB}" 0
	assert_line "   CRIT LIC_INMEMORY: inmemory_force is \"CELLMEMORY_LEVEL\" and inmemory_size is ${GC_GIB} bytes, In-Memory is used in the database"
}

@test "sta check LIC_INMEMORY: two CRIT for CELLMEMORY_LEVEL on Exadata with inmemory_size" {
	run_inmemory_check CELLMEMORY_LEVEL "${GC_GIB}" 3
	assert_line "CHECKS              : 2 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line --partial "   CRIT LIC_INMEMORY: inmemory_force is \"CELLMEMORY_LEVEL\" on Exadata"
	assert_line --partial "   CRIT LIC_INMEMORY: inmemory_force is \"CELLMEMORY_LEVEL\" and inmemory_size"
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="LIC_INMEMORY"'
	run_inmemory_check CELLMEMORY_LEVEL "${GC_GIB}" 3
	assert_line "CHECKS              : OK (2 manually accepted)${GC_STA_INFO_HINT}"
}

@test "sta check LIC_INMEMORY: WARN for unknown values and missing data" {
	run_inmemory_check SOMETHING 0 0
	assert_line '   WARN LIC_INMEMORY: inmemory_force has the unknown value "SOMETHING"'
	run_inmemory_check DEFAULT "1G" 0
	assert_line "   WARN LIC_INMEMORY: inmemory_force, inmemory_size or Exadata cells could not be determined"
	printf '%s\n' "STADATA::INMEMORY_FORCE::DEFAULT" "x" > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_inmemory)' 'sta'
	assert_line "   WARN LIC_INMEMORY: inmemory_force, inmemory_size or Exadata cells could not be determined"
}

@test "sta check LIC_INMEMORY: queries parameters and storage cells" {
	run_inmemory_check OFF 0 0
	run cat "${GV_TEST_LOG_DIR}/sqlplus.log"
	assert_line "SELECT 'STA'||'DATA::INMEMORY_FORCE::'||NVL(MAX(value), 'NOT_AVAILABLE') FROM v\$parameter WHERE name = 'inmemory_force';"
	assert_line "SELECT 'STA'||'DATA::INMEMORY_SIZE::'||NVL(MAX(value), '0') FROM v\$parameter WHERE name = 'inmemory_size';"
	assert_line "SELECT 'STA'||'DATA::EXADATA_CELLS::'||COUNT(*) FROM v\$cell;"
}

## Run sta for ORCL with the SQL Tuning Set check only
## Parameters: banner, number of SQL Tuning Sets, number of containers with
## enabled Auto STS Capture Task
run_sts_check() {
	printf '%s\n' "STADATA::DB_BANNER::${1}" "STADATA::STS_COUNT::${2}" \
		"STADATA::STS_AUTO_TASK_ENABLED::${3}" "x" \
		> "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_sql_tuning_sets)' 'sta'
}

GC_STS_TASK_DISABLE="DBMS_AUTO_TASK_ADMIN.DISABLE('Auto STS Capture Task', NULL, NULL)"

@test "sta check LIC_SQL_TUNING_SETS: OK cases" {
	local LV_CASE
	## Other editions are not checked, not available values are no finding
	for LV_CASE in "${GC_BANNER_SE2_19}|0|0" "${GC_BANNER_SE_11}|0|NOT_AVAILABLE" \
		"${GC_BANNER_SE2_19}|NOT_AVAILABLE|NOT_AVAILABLE" \
		"${GC_BANNER_EE_19}|5|1" "${GC_BANNER_FREE_23}|5|1"
	do
		IFS='|' read -r -a LV_FIELDS <<< "${LV_CASE}"
		run_sts_check "${LV_FIELDS[@]}"
		refute_line --partial "LIC_SQL_TUNING_SETS"
		assert_equal "$(grep -c '^CHECKS              : OK$' <<< "${output}")" "1"
	done
}

@test "sta check LIC_SQL_TUNING_SETS: CRIT on Standard Edition" {
	run_sts_check "${GC_BANNER_SE2_19}" 2 0
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT LIC_SQL_TUNING_SETS: 2 SQL Tuning Set(s) exist (DBA_SQLSET), SQL Tuning Sets cannot be licensed on SE"
	run_sts_check "${GC_BANNER_SE2_19}" 0 1
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT LIC_SQL_TUNING_SETS: Auto STS Capture Task is enabled, disable it with ${GC_STS_TASK_DISABLE}"
	run_sts_check "${GC_BANNER_SE_11}" 1 NOT_AVAILABLE
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	run_sts_check "${GC_BANNER_SE2_19}" 1 1
	assert_line "CHECKS              : 2 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="LIC_SQL_TUNING_SETS"'
	run_sts_check "${GC_BANNER_SE2_19}" 1 1
	assert_line "CHECKS              : OK (2 manually accepted)${GC_STA_INFO_HINT}"
}

@test "sta check LIC_SQL_TUNING_SETS: WARN for missing data on Standard Edition" {
	run_sts_check "${GC_BANNER_SE2_19}" "" 0
	assert_line "   WARN LIC_SQL_TUNING_SETS: SQL Tuning Sets or Auto STS Capture Task could not be determined"
	printf '%s\n' "STADATA::DB_BANNER::${GC_BANNER_SE2_19}" "x" > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_sql_tuning_sets)' 'sta'
	assert_line "   WARN LIC_SQL_TUNING_SETS: SQL Tuning Sets or Auto STS Capture Task could not be determined"
	printf '%s\n' "x" > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_sql_tuning_sets)' 'sta'
	assert_line "   WARN LIC_SQL_TUNING_SETS: Edition could not be determined"
}

@test "sta check LIC_SQL_TUNING_SETS: queries CDB_ and DBA_ views in PL/SQL" {
	run_sts_check "${GC_BANNER_SE2_19}" 0 0
	run cat "${GV_TEST_LOG_DIR}/sqlplus.log"
	assert_line "  put_count('STS_COUNT', 'SELECT COUNT(*) FROM cdb_sqlset', 'SELECT COUNT(*) FROM dba_sqlset');"
	assert_line --partial "'SELECT COUNT(*) FROM cdb_autotask_schedule_control WHERE task_name = ''Auto STS Capture Task'' AND enabled = ''TRUE'''"
	assert_line --partial "'SELECT COUNT(*) FROM dba_autotask_schedule_control WHERE task_name = ''Auto STS Capture Task'' AND enabled = ''TRUE'''"
	## The PL/SQL block is terminated before the next statement
	assert_line "/"
}

## Run sta for ORCL with the SQL Tuning Advisor check only
## Parameters: banner, number of containers with enabled task (empty: key
## missing)
run_sql_tuning_advisor_check() {
	{
		echo "STADATA::DB_BANNER::${1}"
		[[ -n "${2}" ]] && echo "STADATA::SQL_TUNING_ADVISOR_ENABLED::${2}"
		echo "x"
	} > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_sql_tuning_advisor)' 'sta'
}

GC_STA_TASK_DISABLE="DBMS_AUTO_TASK_ADMIN.DISABLE('sql tuning advisor', NULL, NULL)"

@test "sta check LIC_SQL_TUNING_ADVISOR: OK cases" {
	local LV_CASE
	## Other editions are not checked, not available values are no finding
	for LV_CASE in "${GC_BANNER_SE2_19}|0" "${GC_BANNER_SE_11}|NOT_AVAILABLE" \
		"${GC_BANNER_EE_19}|1" "${GC_BANNER_EE_19}|" "${GC_BANNER_FREE_23}|1"
	do
		run_sql_tuning_advisor_check "${LV_CASE%%|*}" "${LV_CASE#*|}"
		refute_line --partial "LIC_SQL_TUNING_ADVISOR"
		assert_equal "$(grep -c '^CHECKS              : OK$' <<< "${output}")" "1"
	done
}

@test "sta check LIC_SQL_TUNING_ADVISOR: CRIT on Standard Edition" {
	run_sql_tuning_advisor_check "${GC_BANNER_SE2_19}" 3
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT LIC_SQL_TUNING_ADVISOR: Automatic SQL Tuning Advisor is enabled (3 container(s)), Tuning Pack cannot be licensed on SE, disable it with ${GC_STA_TASK_DISABLE}"
	run_sql_tuning_advisor_check "${GC_BANNER_SE_11}" 1
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="LIC_SQL_TUNING_ADVISOR"'
	run_sql_tuning_advisor_check "${GC_BANNER_SE2_19}" 1
	assert_line "CHECKS              : OK (1 manually accepted)${GC_STA_INFO_HINT}"
}

@test "sta check LIC_SQL_TUNING_ADVISOR: WARN for missing data on Standard Edition" {
	run_sql_tuning_advisor_check "${GC_BANNER_SE2_19}" ""
	assert_line "   WARN LIC_SQL_TUNING_ADVISOR: Automatic SQL Tuning Advisor task could not be determined"
	run_sql_tuning_advisor_check "${GC_BANNER_SE2_19}" "ENABLED"
	assert_line "   WARN LIC_SQL_TUNING_ADVISOR: Automatic SQL Tuning Advisor task could not be determined"
	printf '%s\n' "x" > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_sql_tuning_advisor)' 'sta'
	assert_line "   WARN LIC_SQL_TUNING_ADVISOR: Edition could not be determined"
}

@test "sta check LIC_SQL_TUNING_ADVISOR: queries CDB_ and DBA_ views in PL/SQL" {
	run_sql_tuning_advisor_check "${GC_BANNER_SE2_19}" 0
	run cat "${GV_TEST_LOG_DIR}/sqlplus.log"
	assert_line --partial "'SELECT COUNT(DISTINCT con_id) FROM cdb_autotask_window_clients WHERE sql_tune_advisor = ''ENABLED'''"
	assert_line --partial "'SELECT LEAST(COUNT(*), 1) FROM dba_autotask_window_clients WHERE sql_tune_advisor = ''ENABLED'''"
	## DBA_AUTOTASK_CLIENT can take minutes (scheduler log evaluation)
	refute_line --partial "autotask_client "
	assert_line --partial "DBMS_OUTPUT.PUT_LINE('STA'||'DATA::SQL_TUNING_ADVISOR_ENABLED::'"
	## The PL/SQL block is terminated before the next statement
	assert_line "/"
}

## Run sta for ORCL with the Active Data Guard check only
## Parameters: dg_broker_start, _query_on_physical (empty: key missing)
run_adg_check() {
	{
		echo "STADATA::DB_BANNER::${GC_BANNER_EE_19}"
		echo "STADATA::DG_BROKER_START::${1}"
		[[ -n "${2}" ]] && echo "STADATA::QUERY_ON_PHYSICAL::${2}"
		echo "x"
	} > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_active_data_guard)' 'sta'
}

GC_ADG_FINDING="   WARN LIC_ACTIVE_DATA_GUARD: dg_broker_start is TRUE and _query_on_physical is not FALSE, opening a physical standby READ ONLY starts Real-Time Query (Active Data Guard license required)"

## Real data: 12.1.0.1 Standard Edition with the automatic task enabled
@test "sta check LIC_SQL_TUNING_ADVISOR: CRIT on scenario host20 (12.1 SE)" {
	setup_ocenv_test "${BATS_TEST_TMPDIR}/host20"
	load_scenario host20
	ocenv_run notty 'myoraenv db01' 'sta'
	assert_success
	strip_ansi_from_output
	assert_line "CHECKS              : 1 CRIT, 0 WARN${GC_STA_INFO_HINT}"
	assert_line "   CRIT LIC_SQL_TUNING_ADVISOR: Automatic SQL Tuning Advisor is enabled (1 container(s)), Tuning Pack cannot be licensed on SE, disable it with ${GC_STA_TASK_DISABLE}"
}

@test "sta check LIC_ACTIVE_DATA_GUARD: OK cases" {
	local LV_CASE
	for LV_CASE in "TRUE FALSE" "FALSE TRUE" "FALSE NOT_AVAILABLE" "FALSE"
	do
		# shellcheck disable=SC2086 # split the case into the parameters
		run_adg_check ${LV_CASE}
		refute_line --partial "LIC_ACTIVE_DATA_GUARD"
		assert_equal "$(grep -c '^CHECKS              : OK$' <<< "${output}")" "1"
	done
}

@test "sta check LIC_ACTIVE_DATA_GUARD: WARN if the broker is started without _query_on_physical=FALSE" {
	run_adg_check TRUE TRUE
	assert_line "CHECKS              : 0 CRIT, 1 WARN${GC_STA_INFO_HINT}"
	assert_line "${GC_ADG_FINDING}"
	write_ocenvrc 'export GV_STA_CHECKS_ACCEPTED_ORCL="LIC_ACTIVE_DATA_GUARD"'
	run_adg_check TRUE TRUE
	assert_line "CHECKS              : OK (1 manually accepted)${GC_STA_INFO_HINT}"
}

@test "sta check LIC_ACTIVE_DATA_GUARD: WARN for missing data" {
	run_adg_check TRUE NOT_AVAILABLE
	assert_line "   WARN LIC_ACTIVE_DATA_GUARD: _query_on_physical could not be determined (dg_broker_start is TRUE)"
	run_adg_check TRUE
	assert_line "   WARN LIC_ACTIVE_DATA_GUARD: _query_on_physical could not be determined (dg_broker_start is TRUE)"
	run_adg_check NOT_AVAILABLE FALSE
	assert_line "   WARN LIC_ACTIVE_DATA_GUARD: dg_broker_start could not be determined"
	printf '%s\n' "x" > "${GV_TEST_SCENARIO_DIR}/sql/ORCL.stadata"
	run_sta_checks_for ORCL 'GC_STA_CHECKS=(sta_check_lic_active_data_guard)' 'sta'
	assert_line "   WARN LIC_ACTIVE_DATA_GUARD: dg_broker_start could not be determined"
}

@test "sta check LIC_ACTIVE_DATA_GUARD: queries v\$parameter and the X\$ tables" {
	run_adg_check FALSE FALSE
	run cat "${GV_TEST_LOG_DIR}/sqlplus.log"
	assert_line "SELECT 'STA'||'DATA::DG_BROKER_START::'||NVL(MAX(UPPER(value)), 'NOT_AVAILABLE') FROM v\$parameter WHERE name = 'dg_broker_start';"
	assert_line "SELECT 'STA'||'DATA::QUERY_ON_PHYSICAL::'||NVL(MAX(UPPER(y.ksppstvl)), 'NOT_AVAILABLE') FROM x\$ksppi x, x\$ksppcv y WHERE x.indx = y.indx AND x.ksppinm = '_query_on_physical';"
}

@test "clroraenv: unsets GV_STA_CHECK_DATA" {
	ocenv_run notty 'GV_STA_CHECK_DATA="KEY::value"' 'clroraenv' \
		'echo "SET=${GV_STA_CHECK_DATA+yes}"'
	assert_output "SET="
}

@test "list_pdbs: only for CDBs" {
	ocenv_run notty \
		'myoraenv CDB1' 'get_sid_info' 'list_pdbs' \
		'myoraenv ORCL' 'get_sid_info' 'echo "---"' 'list_pdbs'
	assert_output "$(printf '%s\n' "PDB1|READ WRITE|NO|2026-11-21 08:31:00|YES" "PDB2|MOUNTED|NO||YES" "---")"
}
