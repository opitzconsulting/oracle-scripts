#!/usr/bin/env bats
################################################################################
# Grid Infrastructure / RAC: detection, crsctl output parsing, myoraenv with
# CRS resources (scenario grid_rac)
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver

load helpers/common

GC_GRID_HOME="/u01/app/19.0.0/grid"
GC_DB_HOME="/u01/app/oracle/product/19.0.0/dbhome_1"

setup() {
	setup_ocenv_test
	load_scenario grid_rac
}

@test "detect: GI home and ASM SID from the running ASM instance" {
	ocenv_run notty 'echo "GV_GRID_HOME=${GV_GRID_HOME} GV_ASM_SID=${GV_ASM_SID}"'
	assert_success
	assert_output "GV_GRID_HOME=${GC_GRID_HOME} GV_ASM_SID=+ASM1"
}

@test "detect: ASM SID from CRS if ASM is not running" {
	grep -v 'asm_' "${GV_TEST_SCENARIO_DIR}/ps.txt" > "${GV_TEST_SCENARIO_DIR}/ps.new"
	mv "${GV_TEST_SCENARIO_DIR}/ps.new" "${GV_TEST_SCENARIO_DIR}/ps.txt"
	ocenv_run notty 'echo "GV_ASM_SID=${GV_ASM_SID}"'
	assert_output "GV_ASM_SID=+ASM1"
}

@test "detect: is_rac evaluates local_only in ocr.loc case-insensitively" {
	ocenv_run notty 'is_rac && echo "RAC" || echo "NO_RAC"'
	assert_output "RAC"
	write_fixture_file /etc/oracle/ocr.loc <<< "local_only=TRUE"
	ocenv_run notty 'is_rac && echo "RAC" || echo "NO_RAC"'
	assert_output "NO_RAC"
}

@test "crsctl_stat_res: calls crsctl with -n <short hostname>, without -w and -attr" {
	ocenv_run notty 'crsctl_stat_res ora.database.type >/dev/null' 'echo "HOST=${HOSTNAME%%.*}"'
	local LC_HOST="${output#HOST=}"
	run tail -n 1 "${GV_TEST_LOG_DIR}/crsctl.log"
	assert_output "crsctl stat res -n ${LC_HOST} -p"
}

@test "crsctl_stat_res: prints only the default and the requested attributes" {
	ocenv_run notty 'crsctl_stat_res ora.database.type "USR_ORA_ENV" GEN_USR_ORA_INST_NAME TEST1'
	assert_success
	assert_output "$(printf '%s\n' \
		"NAME=ora.test_fra.db" \
		"TYPE=ora.database.type" \
		"DB_NAME=" \
		"DB_UNIQUE_NAME=Test_Fra" \
		"GEN_USR_ORA_INST_NAME=TEST1" \
		"ORACLE_HOME=${GC_DB_HOME}" \
		"TNS_ADMIN=" \
		"USR_ORA_ENV=")"
}

@test "myoraenv: RAC instance without CRS resource uses the oratab entry of its database" {
	echo "oracle   ora_smon_NOCRS1" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	echo "NOCRS:${GC_DB_HOME}:N" >> "${GV_TEST_ROOT}/etc/oratab"
	ocenv_run notty 'myoraenv NOCRS1' 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_success
	assert_output "ORACLE_SID=NOCRS1 ORACLE_HOME=${GC_DB_HOME}"
}

@test "crsctl_stat_res: filters by resource type" {
	ocenv_run notty 'crsctl_stat_res ora.database.type | grep "^NAME="'
	assert_output "$(printf '%s\n' "NAME=ora.orcl.db" "NAME=ora.test_fra.db")"
}

@test "crsctl_stat_res: filters by type and attribute value" {
	ocenv_run notty 'crsctl_stat_res ora.database.type "" GEN_USR_ORA_INST_NAME TEST1'
	assert_success
	assert_line "NAME=ora.test_fra.db"
	assert_line "DB_UNIQUE_NAME=Test_Fra"
	refute_line --partial "ora.orcl.db"
}

@test "crsctl_stat_res: unknown type or value returns nothing" {
	ocenv_run notty \
		'crsctl_stat_res ora.unknown.type | grep -c "^NAME="' \
		'crsctl_stat_res ora.database.type "" GEN_USR_ORA_INST_NAME NOPE1 | grep -c "^NAME="'
	assert_equal "${lines[*]}" "0 0"
}

@test "myoraenv: reads home, names and USR_ORA_ENV from CRS" {
	ocenv_run notty \
		'myoraenv ORCL1; echo "RC=$?"' \
		'echo "ORACLE_SID=${ORACLE_SID}"' \
		'echo "ORACLE_HOME=${ORACLE_HOME}"' \
		'echo "TNS_ADMIN=${TNS_ADMIN}"' \
		'echo "GV_DB_NAME=${GV_DB_NAME} GV_DB_UNIQUE_NAME=${GV_DB_UNIQUE_NAME} LC=${GV_DB_UNIQUE_NAME_LC}"' \
		'echo "ORACLE_UNQNAME=${ORACLE_UNQNAME}"' \
		'echo "OCENV_TEST_VAR=${OCENV_TEST_VAR}"' \
		'echo "SPECIFIC=${GV_ENV_SPECIFIC_VARS[*]}"' \
		'env | grep -q "^OCENV_TEST_VAR=hello world$" && echo "EXPORTED"'
	assert_success
	assert_line "RC=0"
	assert_line "ORACLE_SID=ORCL1"
	assert_line "ORACLE_HOME=${GC_DB_HOME}"
	assert_line "TNS_ADMIN=/u01/app/oracle/network/admin"
	assert_line "GV_DB_NAME=ORCL GV_DB_UNIQUE_NAME=ORCL LC=orcl"
	assert_line "ORACLE_UNQNAME=ORCL"
	assert_line "OCENV_TEST_VAR=hello world"
	assert_line "SPECIFIC=TNS_ADMIN OCENV_TEST_VAR"
	assert_line "EXPORTED"
}

@test "myoraenv: mixed case DB_UNIQUE_NAME and empty USR_ORA_ENV" {
	ocenv_run notty \
		'myoraenv TEST1' \
		'echo "GV_DB_UNIQUE_NAME=${GV_DB_UNIQUE_NAME} LC=${GV_DB_UNIQUE_NAME_LC} TNS_ADMIN=${TNS_ADMIN-<unset>}"' \
		'echo "SPECIFIC=${#GV_ENV_SPECIFIC_VARS[@]}"'
	assert_line "GV_DB_UNIQUE_NAME=Test_Fra LC=test_fra TNS_ADMIN=<unset>"
	assert_line "SPECIFIC=0"
}

@test "myoraenv: ASM uses the GI home" {
	ocenv_run notty 'myoraenv +ASM1' 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_output "ORACLE_SID=+ASM1 ORACLE_HOME=${GC_GRID_HOME}"
}

@test "myoraenv: instance unknown to CRS falls back to oratab" {
	ocenv_run notty 'myoraenv ORCL' 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME} GV_DB_NAME=${GV_DB_NAME-<unset>}"'
	assert_output "ORACLE_SID=ORCL ORACLE_HOME=${GC_DB_HOME} GV_DB_NAME=<unset>"
}

@test "myoraenv: instance unknown to CRS and oratab uses the process environment" {
	echo "oracle   ora_smon_NOTAB" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	echo "ora_smon_NOTAB ORACLE_HOME=${GC_DB_HOME}" > "${GV_TEST_SCENARIO_DIR}/environ.txt"
	ocenv_run tty 'NOTAB >/dev/null' 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_success
	assert_line --regexp "^db +oracle +NOTAB +.*up.* +${GC_DB_HOME}$"
	assert_line "ORACLE_SID=NOTAB ORACLE_HOME=${GC_DB_HOME}"
}

@test "clroraenv: removes variables exported from USR_ORA_ENV" {
	ocenv_run notty \
		'myoraenv ORCL1' \
		'clroraenv' \
		'echo "OCENV_TEST_VAR=${OCENV_TEST_VAR-<unset>} TNS_ADMIN=${TNS_ADMIN-<unset>} ORACLE_UNQNAME=${ORACLE_UNQNAME-<unset>}"' \
		'echo "SPECIFIC=${#GV_ENV_SPECIFIC_VARS[@]}"'
	assert_line "OCENV_TEST_VAR=<unset> TNS_ADMIN=<unset> ORACLE_UNQNAME=<unset>"
	assert_line "SPECIFIC=0"
}

@test "get_cs_db_unique_name_from_gi: resolves the case-sensitive name" {
	ocenv_run notty \
		'get_cs_db_unique_name_from_gi test_fra; echo "RC=$?"' \
		'get_cs_db_unique_name_from_gi orcl; echo "RC=$?"'
	assert_equal "${lines[*]}" "Test_Fra RC=0 ORCL RC=0"
	assert_no_stderr
}

@test "get_cs_db_unique_name_from_gi: unknown name returns the parameter with RC 1" {
	ocenv_run notty 'get_cs_db_unique_name_from_gi nope; echo "RC=$?"'
	assert_equal "${lines[*]}" "nope RC=1"
	run grep -c "is not registered" <<< "${stderr}"
	assert_output "1"
}

@test "list: ASM, CRS databases and listeners" {
	ocenv_run tty
	assert_success
	assert_no_stderr
	strip_ansi_from_output
	assert_line --regexp "^home +grid +OraHome_OraGI19Home1 +${GC_GRID_HOME}$"
	assert_line --regexp "^home +oracle +OraHome_OraDB19Home1 +${GC_DB_HOME}$"
	assert_line --regexp "^asm +grid +\+ASM1 +\(crs,up\) +${GC_GRID_HOME}$"
	assert_line --regexp "^db +oracle +ORCL1 +\(crs,up\) +${GC_DB_HOME}$"
	assert_line --regexp "^db +oracle +TEST1 +\(crs,down\) +${GC_DB_HOME}$"
	assert_line --regexp "^lsnr +grid +ASMNET1LSNR_ASM +\(up\) +${GC_GRID_HOME}$"
	assert_line --regexp "^lsnr +grid +LISTENER +\(up\) +${GC_GRID_HOME}$"
	assert_line --regexp "^lsnr +grid +LISTENER_SCAN1 +\(up\) +${GC_GRID_HOME}$"
}

@test "list: oratab entries of CRS databases and ASM are not listed twice" {
	ocenv_run tty
	assert_success
	strip_ansi_from_output
	refute_line --partial "(oratab"
	refute_line --partial "TEST_FRA"
	assert_equal "$(grep -c -E ' \+ASM1 ' <<< "${output}")" 1
}

@test "list: aliases for SIDs and DB_UNIQUE_NAMEs in both cases" {
	ocenv_run tty \
		'echo "SIDS ${GV_DB_SID_LIST[*]}"' \
		'for LV_ALIAS in +ASM1 +asm1 ORCL1 orcl1 ORCL orcl TEST1 test1 Test_Fra test_fra; do alias "${LV_ALIAS}" >/dev/null 2>&1 || echo "MISSING ${LV_ALIAS}"; done' \
		'alias ORCL1'
	assert_success
	assert_line "SIDS ORCL1 TEST1"
	refute_line --partial "MISSING"
	assert_line "alias ORCL1='clroraenv; myoraenv '\\''ORCL1'\\''; sta'"
}

@test "list_env: the GI home is activated if no instance was selected" {
	ocenv_run tty 'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_line "ORACLE_SID=OraHome_OraGI19Home1 ORACLE_HOME=${GC_GRID_HOME}"
}

@test "alias: DB_UNIQUE_NAME alias sets the instance environment" {
	ocenv_run tty 'test_fra >/dev/null' 'echo "ORACLE_SID=${ORACLE_SID} GV_DB_UNIQUE_NAME=${GV_DB_UNIQUE_NAME}"'
	assert_line "ORACLE_SID=TEST1 GV_DB_UNIQUE_NAME=Test_Fra"
}

@test "exec_asm_sql_data: runs the SQL in a subshell with the ASM environment" {
	ocenv_run notty 'exec_asm_sql_data "SELECT 1 FROM dual"; echo "RC=$?"' 'echo "ORACLE_SID=${ORACLE_SID-<unset>}"'
	assert_success
	assert_output "$(printf '%s\n' "STUB_RESULT ORACLE_SID=+ASM1" "RC=0" "ORACLE_SID=<unset>")"
}
