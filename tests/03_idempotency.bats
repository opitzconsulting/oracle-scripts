#!/usr/bin/env bats
################################################################################
# Repeated sourcing and repeated "u" (list_env) in the same shell
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver

load helpers/common

setup() {
	setup_ocenv_test
}

## Shell code that prints the environment state relevant for idempotency
GC_PRINT_STATE='echo "STATE PATH=${PATH} LD=${LD_LIBRARY_PATH} SQLPATH=${SQLPATH} ORACLE_PATH=${ORACLE_PATH} ORIG=${GC_ORIGINAL_PATH_PRE_ENVLOAD} ALIASES=${#GV_ALIAS_LIST[@]}"'

@test "tty: repeated sourcing and u keep PATH, library path and aliases stable" {
	load_scenario single_instance
	mkdir -p "${GV_TEST_SCRIPT_DIR}/bin"
	ocenv_run tty \
		'ORCL >/dev/null' \
		"${GC_PRINT_STATE}" \
		'. "${GC_DRIVER_OCENV}" >/dev/null' \
		'. "${GC_DRIVER_OCENV}" >/dev/null' \
		'u >/dev/null' \
		'u >/dev/null' \
		'ORCL >/dev/null' \
		"${GC_PRINT_STATE}"
	assert_success
	run grep '^STATE ' <<< "${output}"
	assert_equal "${#lines[@]}" 2
	assert_equal "${lines[1]}" "${lines[0]}"
}

@test "notty: repeated sourcing does not grow PATH" {
	mkdir -p "${GV_TEST_SCRIPT_DIR}/bin"
	ocenv_run notty \
		"${GC_PRINT_STATE}" \
		'. "${GC_DRIVER_OCENV}"' \
		'. "${GC_DRIVER_OCENV}"' \
		"${GC_PRINT_STATE}"
	assert_success
	run grep '^STATE ' <<< "${output}"
	assert_equal "${lines[1]}" "${lines[0]}"
}

@test "tty: GV_ALIAS_LIST contains no duplicates after repeated u" {
	load_scenario grid_rac
	ocenv_run tty \
		'u >/dev/null' \
		'u >/dev/null' \
		'printf "ALIAS %s\n" "${GV_ALIAS_LIST[@]}" | sort | uniq -d'
	assert_success
	refute_line --partial "ALIAS "
}

@test "tty: every dynamically created alias is registered in GV_ALIAS_LIST" {
	load_scenario grid_rac
	ocenv_run tty \
		'printf "LISTED %s\n" "${GV_ALIAS_LIST[@]}"' \
		'alias | sed -n "s/^alias \([^=]*\)=.*/DEFINED \1/p"'
	assert_success
	local LV_LINE LV_NAME
	local -a LV_LISTED=()
	for LV_LINE in "${lines[@]}"
	do
		if [[ "${LV_LINE}" == "LISTED "* ]]
		then
			LV_LISTED+=("${LV_LINE#LISTED }")
		fi
	done
	for LV_LINE in "${lines[@]}"
	do
		[[ "${LV_LINE}" == "DEFINED "* ]] || continue
		LV_NAME="${LV_LINE#DEFINED }"
		if [[ " ${GC_TEST_STATIC_ALIASES} " == *" ${LV_NAME} "* ]]
		then
			continue
		fi
		if [[ " ${LV_LISTED[*]} " != *" ${LV_NAME} "* ]]
		then
			fail "Alias \"${LV_NAME}\" is not registered in GV_ALIAS_LIST"
		fi
	done
}

@test "clear_aliases: removes all dynamic aliases and keeps the static ones" {
	load_scenario single_instance
	ocenv_run tty \
		'LV_SAVED_ALIASES=("${GV_ALIAS_LIST[@]}")' \
		'echo "BEFORE=${#LV_SAVED_ALIASES[@]}"' \
		'clear_aliases' \
		'for LV_ALIAS in "${LV_SAVED_ALIASES[@]}"; do alias "${LV_ALIAS}" >/dev/null 2>&1 && echo "LEFT ${LV_ALIAS}"; done' \
		'echo "AFTER=${#GV_ALIAS_LIST[@]}"' \
		'alias u'
	assert_success
	refute_line "BEFORE=0"
	refute_line --partial "LEFT "
	assert_line "AFTER=0"
	assert_line "alias u='list_env'"
}

@test "clroraenv: restores PATH and library path and unsets environment variables" {
	load_scenario single_instance
	ocenv_run tty \
		'ORCL >/dev/null' \
		'echo "SET ORACLE_HOME=${ORACLE_HOME} GV_DB_NAME=${GV_DB_NAME}"' \
		'clroraenv' \
		'echo "PATH_RESTORED=$([[ "${PATH}" == "${GC_ORIGINAL_PATH_PRE_ENVLOAD}" ]] && echo yes || echo no)"' \
		'echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH-<unset>}"' \
		'echo "CLEARED ${ORACLE_HOME-}${ORACLE_SID-}${ORACLE_BASE-}${TNS_ADMIN-}${GV_DB_NAME-}${GV_INSTANCE_STATUS-}${GV_IS_CDB-}"'
	assert_success
	assert_line "SET ORACLE_HOME=/u01/app/oracle/product/19.0.0/dbhome_1 GV_DB_NAME=ORCL"
	assert_line "PATH_RESTORED=yes"
	assert_line "LD_LIBRARY_PATH=<unset>"
	assert_line "CLEARED "
}
