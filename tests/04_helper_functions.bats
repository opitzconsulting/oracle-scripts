#!/usr/bin/env bats
################################################################################
# Helper functions without dependency on a specific Oracle installation
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver

load helpers/common

setup() {
	setup_ocenv_test
}

@test "in_list_index: returns the index of the first match" {
	ocenv_run notty \
		'in_list_index b a b c b; echo "RC=$?"' \
		'in_list_index x a b c; echo "RC=$?"' \
		'in_list_index x; echo "RC=$?"'
	assert_success
	assert_equal "${lines[*]}" "1 RC=0 -1 RC=1 -1 RC=1"
}

@test "in_list: compares complete elements, no output" {
	ocenv_run notty \
		'in_list "a b" "a" "a b"; echo "RC=$?"' \
		'in_list "a" "a b" "ab"; echo "RC=$?"' \
		'in_list "" "a" ""; echo "RC=$?"'
	assert_success
	assert_equal "${lines[*]}" "RC=0 RC=1 RC=0"
}

@test "to_lower: converts stdin to lower case" {
	ocenv_run notty 'echo "ORCL_Fra1 +ASM1" | to_lower'
	assert_output "orcl_fra1 +asm1"
}

@test "PwdResolvePath: resolves symlinks like readlink -f" {
	local LC_DIR="${GV_TEST_WORK_DIR}/resolve"
	mkdir -p "${LC_DIR}/real/dir"
	touch "${LC_DIR}/real/dir/file"
	ln -s "${LC_DIR}/real" "${LC_DIR}/link_to_dir"
	ln -s "${LC_DIR}/real/dir/file" "${LC_DIR}/link1"
	ln -s "${LC_DIR}/link1" "${LC_DIR}/link2"
	ocenv_run notty \
		"PwdResolvePath '${LC_DIR}/link2'" \
		"PwdResolvePath -f '${LC_DIR}/link_to_dir/dir'" \
		"PwdResolvePath '${LC_DIR}/link_to_dir/dir/file'"
	assert_success
	assert_equal "${lines[0]}" "${LC_DIR}/real/dir/file"
	assert_equal "${lines[1]}" "${LC_DIR}/real/dir"
	assert_equal "${lines[2]}" "${LC_DIR}/real/dir/file"
}

@test "check_compatible_param_value: evaluation of version and compatible" {
	ocenv_run notty "$(cat <<-'EOT'
	check_case() {
	  local LV_COLOR
	  GV_DB_VERSION="${1}"
	  GV_DB_VERSION_FULL="${2}"
	  GV_DB_COMPATIBLE="${3}"
	  check_compatible_param_value
	  case "${GV_COMPAT_COLOR}" in
	    "${GV_B_GREEN}") LV_COLOR=green ;;
	    "${GV_B_YELLOW}") LV_COLOR=yellow ;;
	    "${GV_B_RED}") LV_COLOR=red ;;
	    *) LV_COLOR=unknown ;;
	  esac
	  echo "${1} ${2} ${3} => ${LV_COLOR}|${GV_COMPAT_MSG}"
	}
	check_case 19.0.0.0.0 19.24.0.0.0 19.0.0
	check_case 19.0.0.0.0 19.24.0.0.0 19.3.0
	check_case 19.0.0.0.0 19.24.0.0.0 12.2.0
	check_case 21.0.0.0.0 21.3.0.0.0 21.0.0
	check_case 23.0.0.0.0 23.4.0.24.05 23.4.0
	check_case 23.0.0.0.0 23.5.0.24.07 23.5.0
	check_case 23.0.0.0.0 23.9.0.25.07 23.6.0
	check_case 23.0.0.0.0 23.9.0.25.07 23.4.0
	check_case 23.0.0.0.0 23.9.0.25.07 19.0.0
	check_case 23.0.0.0.0 23.2.0.0.0 23.4.0
	check_case 12.2.0.1.0 12.2.0.1.0 12.2.0
	check_case 12.2.0.1.0 12.2.0.1.0 12.2.0.0.0
	check_case 12.2.0.1.0 12.2.0.1.0 12.2.0.1.0
	check_case 12.2.0.1.0 12.2.0.1.0 12.2.0.1
	check_case 12.1.0.2.0 12.1.0.2.0 11.2.0.4.0
	check_case 9.2.0.8.0 9.2.0.8.0 9.2.0
	EOT
	)"
	assert_success
	assert_line "19.0.0.0.0 19.24.0.0.0 19.0.0 => green|Compatible parameter is set as recommended."
	assert_line --regexp '^19\.0\.0\.0\.0 19\.24\.0\.0\.0 19\.3\.0 => yellow\|Compatible has correct base version'
	assert_line --regexp '^19\.0\.0\.0\.0 19\.24\.0\.0\.0 12\.2\.0 => red\|Compatible parameter is to a version older'
	assert_line "21.0.0.0.0 21.3.0.0.0 21.0.0 => green|Compatible parameter is set as recommended."
	assert_line "23.0.0.0.0 23.4.0.24.05 23.4.0 => green|Compatible parameter is set as recommended."
	assert_line "23.0.0.0.0 23.5.0.24.07 23.5.0 => green|Compatible parameter is set as recommended."
	assert_line "23.0.0.0.0 23.9.0.25.07 23.6.0 => green|Compatible parameter is set as recommended."
	assert_line --regexp '^23\.0\.0\.0\.0 23\.9\.0\.25\.07 23\.4\.0 => yellow\|'
	assert_line --regexp '^23\.0\.0\.0\.0 23\.9\.0\.25\.07 19\.0\.0 => red\|Compatible parameter is to a version older'
	assert_line --regexp '^23\.0\.0\.0\.0 23\.2\.0\.0\.0 23\.4\.0 => green\|.*Undefined minor version "2"'
	assert_line "12.2.0.1.0 12.2.0.1.0 12.2.0 => green|Compatible parameter is set using 3 digits, which is sufficient."
	assert_line "12.2.0.1.0 12.2.0.1.0 12.2.0.0.0 => green|Compatible parameter is set as recommended."
	assert_line "12.2.0.1.0 12.2.0.1.0 12.2.0.1.0 => green|Compatible is set to exact version."
	assert_line --regexp '^12\.2\.0\.1\.0 12\.2\.0\.1\.0 12\.2\.0\.1 => yellow\|'
	assert_line --regexp '^12\.1\.0\.2\.0 12\.1\.0\.2\.0 11\.2\.0\.4\.0 => red\|'
	assert_line --regexp '^9\.2\.0\.8\.0 9\.2\.0\.8\.0 9\.2\.0 => red\|Compatible parameter could not be evaluated'
}

@test "set_ora_home_env: fails without parameter" {
	ocenv_run notty 'set_ora_home_env; echo "RC=$?"'
	assert_line "RC=1"
	assert_equal "${stderr}" "No ORACLE_HOME given as parameter."
}

@test "set_ora_home_env: sets ORACLE_HOME, ORACLE_BASE, PATH and LD_LIBRARY_PATH" {
	load_scenario single_instance
	ocenv_run notty \
		'set_ora_home_env /u01/app/oracle/product/19.0.0/dbhome_1' \
		'echo "ORACLE_HOME=${ORACLE_HOME}"' \
		'echo "ORACLE_BASE=${ORACLE_BASE}"' \
		'echo "PATH_OK=$([[ "${PATH}" == "${ORACLE_HOME}/bin:${ORACLE_HOME}/OPatch:${GC_ORIGINAL_PATH_PRE_ENVLOAD}" ]] && echo yes)"' \
		'echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH}"'
	assert_success
	assert_line "ORACLE_HOME=/u01/app/oracle/product/19.0.0/dbhome_1"
	assert_line "ORACLE_BASE=/u01/app/oracle"
	assert_line "PATH_OK=yes"
	assert_line "LD_LIBRARY_PATH=/u01/app/oracle/product/19.0.0/dbhome_1/lib:"
}

@test "myoraenv_simple: usage without ORACLE_HOME" {
	ocenv_run notty 'myoraenv_simple ORCL; echo "RC=$?"'
	assert_line --partial "usage: myoraenv_simple"
	assert_line "RC=1"
}

@test "myoraenv_simple: sets TNS_ADMIN only if given" {
	load_scenario single_instance
	ocenv_run notty \
		'myoraenv_simple ORCL /u01/app/oracle/product/19.0.0/dbhome_1 /tmp/tns' \
		'echo "A ORACLE_SID=${ORACLE_SID} TNS_ADMIN=${TNS_ADMIN-<unset>}"' \
		'myoraenv_simple ORCL /u01/app/oracle/product/19.0.0/dbhome_1' \
		'echo "B ORACLE_SID=${ORACLE_SID} TNS_ADMIN=${TNS_ADMIN-<unset>}"'
	assert_line "A ORACLE_SID=ORCL TNS_ADMIN=/tmp/tns"
	assert_line "B ORACLE_SID=ORCL TNS_ADMIN=<unset>"
}

@test "myoraenv: without GI the ORACLE_HOME is read from oratab" {
	load_scenario single_instance
	ocenv_run notty \
		'myoraenv TEST; echo "RC=$?"' \
		'echo "ORACLE_SID=${ORACLE_SID} ORACLE_HOME=${ORACLE_HOME}"'
	assert_line "RC=0"
	assert_line "ORACLE_SID=TEST ORACLE_HOME=/u01/app/oracle/product/19.0.0/dbhome_1"
}

@test "myoraenv: unknown instance fails" {
	load_scenario single_instance
	ocenv_run notty 'myoraenv NOPE; echo "RC=$?"' 'myoraenv; echo "RC=$?"'
	assert_line "RC=1"
	assert_line "usage: myoraenv <ORACLE_SID>"
	assert_equal "${stderr}" 'Cannot determine ORACLE_HOME for instance "NOPE"'
}

@test "generate_alias_*: parameters are required" {
	ocenv_run notty \
		'generate_alias_for_home OraHome_X; echo "RC=$?"' \
		'generate_alias_for_sid ORCL; echo "RC=$?"' \
		'generate_alias_for_dbuniquename ORCL; echo "RC=$?"' \
		'generate_alias_for_listener LISTENER; echo "RC=$?"' \
		'echo "ALIASES=${#GV_ALIAS_LIST[@]}"'
	assert_equal "${lines[*]}" "RC=1 RC=1 RC=1 RC=1 ALIASES=0"
	assert_equal "$(grep -c 'required' <<< "${stderr}")" 4
}

@test "bkup_api_list_jobs: fails without DB environment or bkup_api" {
	ocenv_run notty \
		'bkup_api_list_jobs; echo "RC=$?"' \
		'GV_DB_UNIQUE_NAME=ORCL bkup_api_list_jobs; echo "RC=$?"'
	assert_equal "${lines[*]}" "RC=1 RC=1"
	run grep -c "Abort" <<< "${stderr}"
	assert_output "2"
}

@test "bkup_api_list_jobs: count and type in any order, last jobs are shown" {
	install_bkup_api_stub
	cat > "${GV_TEST_SCENARIO_DIR}/bkup_api_jobs.txt" <<-'EOT'
	DBaaS Backup API V1.5 @2023 Multi-Oracle home
	-> Action : list
	UUID                             | Tag                  | Status
	uuid-01 | create-backup-full-1 | success
	uuid-02 | archivelog-backup-1 | success
	uuid-03 | create-backup-incremental-1 | success
	uuid-04 | archivelog-backup-2 | success
	uuid-05 | archivelog-backup-3 | success
	uuid-06 | create-backup-keep-forever-1 | success
	EOT
	ocenv_run notty \
		'GV_DB_UNIQUE_NAME=ORCL_fra1' \
		'echo "--- 2 ARCH"; bkup_api_list_jobs 2 ARCH' \
		'echo "--- ARCH 2"; bkup_api_list_jobs ARCH 2' \
		'echo "--- DB 2"; bkup_api_list_jobs DB 2' \
		'echo "--- 1"; bkup_api_list_jobs 1'
	assert_success
	local LC_HEADER="UUID                             | Tag                  | Status"
	assert_output "$(printf '%s\n' \
		"--- 2 ARCH" "${LC_HEADER}" "uuid-04 | archivelog-backup-2 | success" "uuid-05 | archivelog-backup-3 | success" \
		"--- ARCH 2" "${LC_HEADER}" "uuid-04 | archivelog-backup-2 | success" "uuid-05 | archivelog-backup-3 | success" \
		"--- DB 2" "${LC_HEADER}" "uuid-03 | create-backup-incremental-1 | success" "uuid-06 | create-backup-keep-forever-1 | success" \
		"--- 1" "${LC_HEADER}" "uuid-06 | create-backup-keep-forever-1 | success")"
	run grep -c -- "--dbname=ORCL_fra1 list jobs" "${GV_TEST_LOG_DIR}/bkup_api.log"
	assert_output "4"
}

@test "bkup_api_list_jobs: default of 1000 jobs is announced on stderr" {
	install_bkup_api_stub
	printf 'UUID | Tag\nuuid-01 | archivelog-backup-1\n' > "${GV_TEST_SCENARIO_DIR}/bkup_api_jobs.txt"
	ocenv_run notty 'GV_DB_UNIQUE_NAME=ORCL bkup_api_list_jobs ARCH'
	assert_success
	assert_equal "${stderr}" "listing last 1000 jobs"
	assert_line "uuid-01 | archivelog-backup-1"
}

@test "bkup_api_last_job: rejects unknown backup types" {
	install_bkup_api_stub
	ocenv_run notty 'GV_DB_UNIQUE_NAME=ORCL bkup_api_last_job WEEKLY; echo "RC=$?"'
	assert_line "RC=1"
	assert_equal "$(strip_ansi <<< "${stderr}")" \
		'Backup type "WEEKLY" not supported, must be one of [DB|FULL|INCREMENTAL|KEEP|ARCH].'
}

@test "bkup_api_last_job: queries the status of the last job of the type" {
	install_bkup_api_stub
	printf 'UUID | Tag\nuuid-01 | archivelog-backup-1\nuuid-02 | create-backup-full-1\nuuid-03 | archivelog-backup-2\n' \
		> "${GV_TEST_SCENARIO_DIR}/bkup_api_jobs.txt"
	ocenv_run notty 'GV_DB_UNIQUE_NAME=ORCL bkup_api_last_job ARCH'
	assert_success
	assert_output "STUB_JOB_STATUS --dbname=ORCL --uuid=uuid-03"
}
