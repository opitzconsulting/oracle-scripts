#!/usr/bin/env bash
################################################################################
# Smoke test of ocenv on a real DB server (Linux or AIX)
#
# Run as the Oracle software owner before a release. ocenv is sourced in clean
# bash processes with a temporary HOME, so ~/.bashrc, ~/.ocenvrc and ~/.vimrc
# of the user are not changed. As in normal use, login.sql in the sql
# directory next to ocenv is rewritten. Database access is read-only
# (SELECT ... FROM dual and the queries of get_sid_info as SYSDBA).
#
# Usage: ocenv_smoke.sh [<path to ocenv>]
#        default: ocenv in the repository containing this script
#
# Exit code: number of failed checks (0 = success)
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by the ocenv driver

# shellcheck disable=SC2164
GC_SCRIPTBASE_DIR="$(cd "$(dirname "$0")"; pwd -P)"
GC_OCENV_FILE="${1:-${GC_SCRIPTBASE_DIR}/../../ocenv}"
## Aliases that ocenv defines statically (not part of GV_ALIAS_LIST)
GC_STATIC_ALIASES=" amon cda cdd cdh cdob oratop pmon psg taa tad u vi via vio "

GV_FAILED_COUNT=0
GV_RUN_OUTPUT=""
GV_RUN_STDERR=""
GV_RUN_STATUS=0

function report() {
	local LC_RESULT="${1}" LC_TEXT="${2}"
	printf "%-4s %s\n" "${LC_RESULT}" "${LC_TEXT}"
	if [[ "${LC_RESULT}" == "FAIL" ]]
	then
		(( GV_FAILED_COUNT = GV_FAILED_COUNT + 1 ))
	fi
}

function check() {
	local LC_TEXT="${1}"
	shift
	if "$@"
	then
		report "PASS" "${LC_TEXT}"
	else
		report "FAIL" "${LC_TEXT}"
	fi
}

################################################################################
# Source ocenv in a clean bash and run commands afterwards.
# Parameter 1: "tty" or "notty", 2..n: shell code lines
# Result: GV_RUN_STATUS, GV_RUN_OUTPUT, GV_RUN_STDERR
################################################################################
function run_in_ocenv() {
	local LC_TTY_RC=1
	local LC_DRIVER="${GV_WORK_DIR}/driver.sh"
	if [[ "${1}" == "tty" ]]
	then
		LC_TTY_RC=0
	fi
	shift
	{
		printf 'tty() { return %d; }\n' "${LC_TTY_RC}"
		echo "shopt -s expand_aliases"
		printf 'GC_DRIVER_OCENV=%q\n' "${GC_OCENV_FILE}"
		echo '. "${GC_DRIVER_OCENV}"'
		printf '%s\n' "$@"
	} > "${LC_DRIVER}"
	GV_RUN_OUTPUT="$(env -i HOME="${GV_WORK_DIR}/home" USER="${USER}" LOGNAME="${LOGNAME}" \
		LANG="${LANG}" PATH="${PATH}" TERM=dumb \
		bash --noprofile --norc "${LC_DRIVER}" 2> "${GV_WORK_DIR}/stderr")"
	GV_RUN_STATUS=$?
	GV_RUN_STDERR="$(cat "${GV_WORK_DIR}/stderr")"
}

function output_has_line() {
	grep -q -x -F "${1}" <<< "${GV_RUN_OUTPUT}"
}

if [[ ! -f "${GC_OCENV_FILE}" ]]
then
	echo "ocenv not found: ${GC_OCENV_FILE}" 1>&2
	exit 1
fi
GV_WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ocenv-smoke.XXXXXX")" || exit 1
mkdir -p "${GV_WORK_DIR}/home"

echo "ocenv smoke test: ${GC_OCENV_FILE}"
echo "host $(uname -n), user ${USER}, bash ${BASH_VERSION}"
echo

## 1. Sourcing without TTY
run_in_ocenv notty
check "sourcing without TTY returns 0" test "${GV_RUN_STATUS}" -eq 0
check "sourcing without TTY prints nothing" test -z "${GV_RUN_OUTPUT}${GV_RUN_STDERR}"

## 2. Sourcing with TTY
run_in_ocenv tty
check "sourcing with TTY returns 0" test "${GV_RUN_STATUS}" -eq 0
check "sourcing with TTY prints nothing on stderr" test -z "${GV_RUN_STDERR}"
check "version banner is shown" grep -q '^## Version: ' <<< "${GV_RUN_OUTPUT}"
if [[ -n "${GV_RUN_STDERR}" ]]
then
	printf '     stderr: %s\n' "${GV_RUN_STDERR}"
fi

## 3. Idempotency of sourcing and "u"
GC_PRINT_STATE='echo "STATE ${PATH}|${LD_LIBRARY_PATH}|${LIBPATH}|${SQLPATH}|${ORACLE_HOME}|${#GV_ALIAS_LIST[@]}"'
run_in_ocenv tty "${GC_PRINT_STATE}" \
	'. "${GC_DRIVER_OCENV}" >/dev/null 2>&1' 'u >/dev/null 2>&1' 'u >/dev/null 2>&1' \
	"${GC_PRINT_STATE}"
GV_STATES="$(grep '^STATE ' <<< "${GV_RUN_OUTPUT}" | sort -u | wc -l)"
check "PATH, library path and aliases are stable after re-sourcing and u" test "${GV_STATES}" -eq 1

## 4. Alias registry
run_in_ocenv tty \
	'printf "DUP %s\n" "${GV_ALIAS_LIST[@]}" | sort | uniq -d' \
	'[[ -n "${GV_ASM_SID}" ]] && echo "SID ${GV_ASM_SID}"' \
	'for LV_SID in "${GV_DB_SID_LIST[@]}"; do echo "SID ${LV_SID}"; done' \
	'alias | sed -n "s/^alias \([^=]*\)=.*/DEFINED \1/p"' \
	'printf "LISTED %s\n" "${GV_ALIAS_LIST[@]}"'
check "GV_ALIAS_LIST contains no duplicates" bash -c '! grep -q "^DUP " <<< "${1}"' _ "${GV_RUN_OUTPUT}"
GV_UNREGISTERED=""
while read -r GV_ALIAS
do
	if [[ "${GC_STATIC_ALIASES}" == *" ${GV_ALIAS} "* ]]
	then
		continue
	fi
	if ! output_has_line "LISTED ${GV_ALIAS}"
	then
		GV_UNREGISTERED="${GV_UNREGISTERED} ${GV_ALIAS}"
	fi
done <<< "$(sed -n 's/^DEFINED //p' <<< "${GV_RUN_OUTPUT}")"
check "all dynamic aliases are registered in GV_ALIAS_LIST${GV_UNREGISTERED:+ (missing:${GV_UNREGISTERED})}" \
	test -z "${GV_UNREGISTERED}"
GV_SID_LIST="$(sed -n 's/^SID //p' <<< "${GV_RUN_OUTPUT}")"

## 5. Every known instance
GV_CURRENT_USER="${USER:-$(id -un)}"
while read -r GV_SID
do
	[[ -n "${GV_SID}" ]] || continue
	run_in_ocenv tty \
		"${GV_SID} >/dev/null 2>&1" \
		'echo "HOME ${ORACLE_HOME}"' \
		'echo "SID ${ORACLE_SID}"' \
		'if is_db_running "${ORACLE_SID}" || { [[ "${ORACLE_SID}" == "${GV_ASM_SID}" ]] && is_asm_running; }; then echo "RUNNING yes"; fi' \
		'echo "OWNER $(ps -eo user,args | awk -v "v_sid=${ORACLE_SID}" '"'"'index($2, "_smon_") && substr($2, index($2, "_smon_") + 6) == v_sid {print $1; exit}'"'"')"' \
		'echo "STATUS ${GV_INSTANCE_STATUS}"' \
		'echo "DBNAME ${GV_DB_NAME}"' \
		'echo "DUAL $(exec_sql_data "SELECT '"'"'OCENV_SMOKE_OK'"'"' FROM dual" 2>/dev/null)"'
	GV_HOME="$(sed -n 's/^HOME //p' <<< "${GV_RUN_OUTPUT}")"
	check "${GV_SID}: alias sets ORACLE_SID" output_has_line "SID ${GV_SID}"
	check "${GV_SID}: ORACLE_HOME exists (${GV_HOME})" test -d "${GV_HOME}"
	if ! output_has_line "RUNNING yes"
	then
		report "SKIP" "${GV_SID}: instance not running, no database checks"
		continue
	fi
	GV_OWNER="$(sed -n 's/^OWNER //p' <<< "${GV_RUN_OUTPUT}")"
	if [[ "${GV_OWNER}" != "${GV_CURRENT_USER}" ]]
	then
		report "SKIP" "${GV_SID}: instance owned by ${GV_OWNER}, no database checks"
		continue
	fi
	check "${GV_SID}: get_sid_info reads the instance status (not IDLE)" \
		bash -c '! grep -q -x -e "STATUS IDLE" -e "STATUS " <<< "${1}"' _ "${GV_RUN_OUTPUT}"
	if [[ "${GV_SID:0:1}" != "+" ]]
	then
		check "${GV_SID}: get_sid_info reads DB_NAME" bash -c '! grep -q -x "DBNAME " <<< "${1}"' _ "${GV_RUN_OUTPUT}"
	fi
	check "${GV_SID}: exec_sql_data returns the query result" output_has_line "DUAL OCENV_SMOKE_OK"
done <<< "${GV_SID_LIST}"

## 6. Grid Infrastructure
run_in_ocenv notty 'echo "GRID ${GV_GRID_HOME}"' \
	'[[ -n "${GV_GRID_HOME}" ]] && echo "DBRES $(crsctl_stat_res ora.database.type | grep -c "^NAME=")"'
GV_GRID_HOME="$(sed -n 's/^GRID //p' <<< "${GV_RUN_OUTPUT}")"
if [[ -n "${GV_GRID_HOME}" ]]
then
	check "GI home exists (${GV_GRID_HOME})" test -d "${GV_GRID_HOME}"
	report "INFO" "database resources in CRS: $(sed -n 's/^DBRES //p' <<< "${GV_RUN_OUTPUT}")"
else
	report "SKIP" "no Grid Infrastructure"
fi

## 7. clroraenv and help commands
run_in_ocenv tty 'clroraenv' \
	'[[ "${PATH}" == "${GC_ORIGINAL_PATH_PRE_ENVLOAD}" && -z "${ORACLE_HOME}${ORACLE_SID}" ]] && echo "CLEARED"' \
	'envhelp >/dev/null && varhelp >/dev/null && envstatus >/dev/null && echo "HELP_OK"'
check "clroraenv restores PATH and unsets ORACLE_HOME/ORACLE_SID" output_has_line "CLEARED"
check "envhelp, varhelp and envstatus run without error" output_has_line "HELP_OK"

echo
echo "Failed checks: ${GV_FAILED_COUNT}"
echo "Temporary directory (can be removed): ${GV_WORK_DIR}"
exit "${GV_FAILED_COUNT}"
