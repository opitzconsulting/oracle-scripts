#!/usr/bin/env bash
################################################################################
# Collect a test scenario for the ocenv test suite from a real DB server.
#
# Run as the Oracle software owner (oracle or grid) on Linux or AIX. Only
# reading commands are executed; all results are written to a new directory
# which is packed as <directory>.tar.gz. Afterwards the directory and the
# temporary HOME used for sourcing ocenv are removed (the directory is kept if
# the archive could not be created).
#
# Usage: collect_fixture.sh [-n <name>] [-o <base dir>] [-e <ocenv>] [-s] [-b]
#   -n <name>      scenario name (default: short host name)
#   -o <base dir>  directory for the result (default: current directory)
#   -e <ocenv>     ocenv to create the reference list expected/list_env.txt
#   -s             also query all running instances (including ASM) as SYSDBA
#                  with read-only SELECTs (get_sid_info, PDB list and the
#                  queries of all checks of "sta" in the given ocenv);
#                  requires -e
#   -b             write the archive BASE64 encoded as <directory>.base64
#                  instead of <directory>.tar.gz (lines of 64 characters, for
#                  servers that only allow copying text via the clipboard;
#                  decode it with tests/decode_fixture.sh)
#
# Instances that cannot be queried (e.g. logon denied because they belong to
# another OS user) are listed in a warning at the end, with their process
# owner. Run the script again as that user with a different name (-n).
#
# The result contains host names, paths, instance and user names. Review and
# anonymize it consistently before adding it to the repository.
################################################################################

# shellcheck disable=SC2016 # code in single quotes is executed by "bash -c"

GC_HOST_SHORT="$(uname -n | cut -d. -f1)"
GC_ESC="$(printf '\033')"
GC_BEL="$(printf '\007')"

GV_SCENARIO_NAME="${GC_HOST_SHORT}"
GV_BASE_DIR="$(pwd)"
GV_OCENV_FILE=""
GV_QUERY_INSTANCES="FALSE"
GV_ENCODE_BASE64="FALSE"

function print_usage() {
	## Complete header comment between the first two "####" lines
	awk '/^#####/ { v_count++; if (v_count == 2) { exit }; next }
		v_count == 1 { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
}

## Copy a file to fs/<absolute path> of the scenario, if it is readable
function copy_to_fixture() {
	local LC_FILE="${1}"
	if [[ -f "${LC_FILE}" && -r "${LC_FILE}" ]]
	then
		mkdir -p "${GV_OUT_DIR}/fs$(dirname "${LC_FILE}")"
		cp -p "${LC_FILE}" "${GV_OUT_DIR}/fs${LC_FILE}"
	fi
}

## Owner of a file or directory (portable for Linux and AIX)
function get_owner() {
	# shellcheck disable=SC2012 # ls -ld is used on purpose, stat differs on AIX
	ls -ld "${1}" 2>/dev/null | awk '{print $3}'
}

## Same normalization as normalize_listing in tests/helpers/common.bash
function normalize_listing() {
	sed -e "s/${GC_ESC}][^${GC_BEL}]*${GC_BEL}//g" -e "s/${GC_ESC}\[[0-9;]*[A-Za-z]//g" \
		| sed 's/[[:space:]]*$//' \
		| grep -v -E '^#|^$|^Alias "ocenv" in'
}

## All ORACLE_HOME candidates: inventories, oratab, olr.loc, running listeners
function list_home_candidates() {
	local LV_INVENTORY
	for LV_INVENTORY in "${GV_INVENTORIES[@]}"
	do
		awk '/<HOME / && !/REMOVED="T"/ {
					 if (match($0, /LOC="[^"]*"/)) { print substr($0, RSTART + 5, RLENGTH - 6) }
				 }' "${LV_INVENTORY}/ContentsXML/inventory.xml" 2>/dev/null
	done
	awk -F: '/^[^#*[:space:]][^:]*:[^:]+/ { print $2 }' /etc/oratab 2>/dev/null
	awk -F= '/^crs_home=/ { print $2 }' /etc/oracle/olr.loc 2>/dev/null
	ps -eo args | awk '$1 ~ /\/bin\/tnslsnr$/ { sub(/\/bin\/tnslsnr$/, "", $1); print $1 }'
}

function write_homes_file() {
	local LV_HOME LV_TYPE LV_OWNER LV_BASE
	echo "# path|type|owner|oracle_base" > "${GV_OUT_DIR}/homes.txt"
	while read -r LV_HOME
	do
		[[ -n "${LV_HOME}" && -d "${LV_HOME}" ]] || continue
		if [[ "${LV_HOME}" == "${GV_CRS_HOME}" ]]
		then
			LV_TYPE="grid"
		elif [[ -x "${LV_HOME}/bin/oracle" ]]
		then
			LV_TYPE="db"
		elif [[ -x "${LV_HOME}/bin/emagent" ]]
		then
			LV_TYPE="agent"
		elif [[ -x "${LV_HOME}/bin/omsca" ]]
		then
			LV_TYPE="oms"
		else
			LV_TYPE="client"
		fi
		if [[ -f "${LV_HOME}/bin/oracle" ]]
		then
			LV_OWNER="$(get_owner "${LV_HOME}/bin/oracle")"
		elif [[ -f "${LV_HOME}/bin/emctl" ]]
		then
			LV_OWNER="$(get_owner "${LV_HOME}/bin/emctl")"
		else
			LV_OWNER="$(get_owner "${LV_HOME}")"
		fi
		LV_BASE=""
		if [[ -x "${LV_HOME}/bin/orabase" ]]
		then
			LV_BASE="$(ORACLE_HOME="${LV_HOME}" "${LV_HOME}/bin/orabase" 2>/dev/null)"
		fi
		echo "${LV_HOME}|${LV_TYPE}|${LV_OWNER}|${LV_BASE}" >> "${GV_OUT_DIR}/homes.txt"
	done <<< "$(list_home_candidates | sort -u)"
}

function write_listener_status() {
	local LV_HOME LV_NAME
	while read -r LV_HOME LV_NAME
	do
		[[ -n "${LV_NAME}" && -x "${LV_HOME}/bin/lsnrctl" ]] || continue
		mkdir -p "${GV_OUT_DIR}/lsnrctl"
		ORACLE_HOME="${LV_HOME}" "${LV_HOME}/bin/lsnrctl" status "${LV_NAME}" \
			> "${GV_OUT_DIR}/lsnrctl/${LV_NAME}.txt" 2>&1
	done <<< "$(ps -eo args | awk '$1 ~ /\/bin\/tnslsnr$/ { sub(/\/bin\/tnslsnr$/, "", $1); print $1, $2 }' | sort -u)"
}

## Source ocenv with simulated TTY in a clean shell with a temporary HOME
function write_expected_listing() {
	mkdir -p "${GV_OUT_DIR}/expected"
	env -i HOME="${GV_WORK_HOME}" USER="${USER}" LOGNAME="${LOGNAME}" LANG="${LANG}" \
		PATH="${PATH}" TERM=dumb \
		bash --noprofile --norc -c 'tty() { return 0; }; . "${1}"' _ "${GV_OCENV_FILE}" \
		2> "${GV_WORK_HOME}/list_env.stderr" \
		| normalize_listing > "${GV_OUT_DIR}/expected/list_env.txt"
	## The reference test expects no output on stderr; keep it for analysis
	if [[ -s "${GV_WORK_HOME}/list_env.stderr" ]]
	then
		cp "${GV_WORK_HOME}/list_env.stderr" "${GV_OUT_DIR}/expected/list_env.stderr"
		echo "WARNING: sourcing ocenv wrote to stderr, see expected/list_env.stderr" 1>&2
	fi
}

## Owner of the smon process of an instance
function get_instance_owner() {
	ps -eo user,args | awk -v "v_sid=${1}" '
		index($2, "_smon_") && substr($2, index($2, "_smon_") + 6) == v_sid { print $1; exit }'
}

## ORACLE_HOME from the environment of the smon processes ("ps ewww", on AIX
## "eww" is limited to LINE_MAX characters), one
## line "<args> ORACLE_HOME=<path>" per process. Only this variable is
## stored. The environment is only readable for processes of the current user
## (Linux: with matching GIDs, "sg" is not used here).
## Linux only: UIDs and GIDs of the smon processes in ids.txt (see ps stub,
## AIX ps has no saved IDs and ocenv uses "sg" only on Linux).
## Processes without readable environment are listed in GV_UNREADABLE_FILE,
## add_generated_environment completes environ.txt for them.
function write_process_environment() {
	local LV_PID LV_ARGS LV_ORACLE_HOME LV_IDS
	local LV_ENVIRON_LINES="" LV_IDS_LINES=""
	while read -r LV_PID LV_ARGS
	do
		[[ -n "${LV_PID}" ]] || continue
		LV_IDS=""
		if [[ "$(uname -s)" == "Linux" ]]
		then
			LV_IDS="$(ps -o ruid=,euid=,suid=,rgid=,egid=,sgid= -p "${LV_PID}" 2>/dev/null \
				| awk 'NF == 6 { print $1, $2, $3, $4, $5, $6 }')"
		fi
		if [[ -n "${LV_IDS}" ]]
		then
			LV_IDS_LINES+="${LV_ARGS} ${LV_IDS}"$'\n'
		fi
		LV_ORACLE_HOME="$(ps ewww "${LV_PID}" 2>/dev/null | awk '
			{ for (v_field = 1; v_field <= NF; v_field++)
				if (sub(/^ORACLE_HOME=/, "", $v_field)) { print $v_field; exit } }')"
		if [[ -n "${LV_ORACLE_HOME}" ]]
		then
			LV_ENVIRON_LINES+="${LV_ARGS} ORACLE_HOME=${LV_ORACLE_HOME}"$'\n'
		else
			echo "${LV_ARGS}" >> "${GV_UNREADABLE_FILE}"
		fi
	done <<< "$(ps -eo pid,args | awk '$2 ~ /_smon_/ { print $1, $2 }')"
	if [[ -n "${LV_ENVIRON_LINES}" ]]
	then
		printf "%s" "${LV_ENVIRON_LINES}" > "${GV_OUT_DIR}/environ.txt"
	fi
	if [[ -n "${LV_IDS_LINES}" ]]
	then
		printf "%s" "${LV_IDS_LINES}" > "${GV_OUT_DIR}/ids.txt"
	fi
}

## Add an ORACLE_HOME to environ.txt for the smon processes whose environment
## was not readable (GV_UNREADABLE_FILE). ocenv may read it on the server via
## "sg" (Linux), the ps stub then shows the generated entry; without ids.txt
## (AIX) the stub always shows it. To keep the reference list consistent, the
## home is taken from expected/list_env.txt. Instances without home there get
## no entry. Without reference list (no -e) the first
## database home of homes.txt is used, whether it is the right one or not.
function add_generated_environment() {
	local LV_ARGS LV_SID LV_ORACLE_HOME LV_FIRST_DB_HOME
	local LC_LISTING="${GV_OUT_DIR}/expected/list_env.txt"
	[[ -s "${GV_UNREADABLE_FILE}" ]] || return 0
	LV_FIRST_DB_HOME="$(awk -F'|' '$0 !~ /^#/ && $2 == "db" { print $1; exit }' "${GV_OUT_DIR}/homes.txt")"
	while read -r LV_ARGS
	do
		[[ -n "${LV_ARGS}" ]] || continue
		LV_SID="${LV_ARGS#*_smon_}"
		if [[ -f "${LC_LISTING}" ]]
		then
			## "<type> <owner> <SID> (<state>) <home>", without home: 4 fields
			LV_ORACLE_HOME="$(awk -v v_sid="${LV_SID}" '
				($1 == "db" || $1 == "asm") && $3 == v_sid && NF >= 5 { print $NF; exit }' "${LC_LISTING}")"
		else
			LV_ORACLE_HOME="${LV_FIRST_DB_HOME}"
		fi
		if [[ -n "${LV_ORACLE_HOME}" ]]
		then
			echo "${LV_ARGS} ORACLE_HOME=${LV_ORACLE_HOME}" >> "${GV_OUT_DIR}/environ.txt"
		fi
	done < "${GV_UNREADABLE_FILE}"
}

## Linux only: identity of the collecting user (id.txt: "<uid> <gid> <name>")
## and the entries of getent for the id stub and the getent stub. passwd.txt
## contains only the user without GECOS, home and shell. group.txt contains the
## groups of the GIDs in ids.txt and the primary group, with the collecting
## user as the only member (if it is one), because ocenv only checks the
## membership of the current user.
function write_identity_files() {
	local LV_USER LV_GID
	[[ "$(uname -s)" == "Linux" ]] || return 0
	LV_USER="$(id -un)"
	echo "$(id -u) $(id -g) ${LV_USER}" > "${GV_OUT_DIR}/id.txt"
	getent passwd "${LV_USER}" | awk -F: '{ printf("%s:x:%s:%s:::\n", $1, $3, $4) }' \
		> "${GV_OUT_DIR}/passwd.txt"
	while read -r LV_GID
	do
		[[ -n "${LV_GID}" ]] || continue
		getent group "${LV_GID}" | awk -F: -v v_user="${LV_USER}" '
			{
				v_members = "";
				v_count = split($4, a_members, ",");
				for (v_idx = 1; v_idx <= v_count; v_idx++) {
					if (a_members[v_idx] == v_user) {
						v_members = v_user;
					}
				}
				printf("%s:x:%s:%s\n", $1, $3, v_members);
			}'
	done <<< "$( {
		id -g
		awk -F: 'NR == 1 { print $4 }' "${GV_OUT_DIR}/passwd.txt"
		awk '{ print $(NF - 2); print $(NF - 1); print $NF }' "${GV_OUT_DIR}/ids.txt" 2>/dev/null
	} | sort -un)" > "${GV_OUT_DIR}/group.txt"
}

## Capture the SQL*Plus output of get_sid_info, the PDB list and the sta
## check queries (not for ASM, sta has no checks for ASM) of all running
## instances. The answers are captured in the temporary directory and copied
## to sql/ only if the connection succeeded (get_sid_info returned data).
## Instances that could not be queried are listed in GV_FAILED_FILE
## ("<SID>|<first error>").
function write_sql_answers() {
	mkdir -p "${GV_OUT_DIR}/sql" "${GV_WORK_HOME}/capture"
	env -i HOME="${GV_WORK_HOME}" USER="${USER}" LOGNAME="${LOGNAME}" LANG="${LANG}" \
		PATH="${PATH}" TERM=dumb GV_SQL_OUT_DIR="${GV_OUT_DIR}/sql" \
		GV_CAPTURE_DIR="${GV_WORK_HOME}/capture" GV_FAILED_FILE="${GV_FAILED_FILE}" \
		bash --noprofile --norc -c '
			tty() { return 1; }
			. "${1}"
			eval "ocenv_original_$(declare -f exec_sql_data)"
			exec_sql_data() {
				ocenv_original_exec_sql_data "$@" | tee "${GV_CAPTURE_DIR}/${ORACLE_SID}.${GV_CAPTURE_SUFFIX}"
			}
			## get_running_sids does not include ASM ("+" after "_smon_")
			LV_SIDS="$(get_running_sids)"
			if is_asm_running
			then
				LV_SIDS="${GV_ASM_SID}
${LV_SIDS}"
			fi
			for LV_SID in ${LV_SIDS}
			do
				if ! myoraenv "${LV_SID}" >/dev/null 2>&1
				then
					echo "${LV_SID}|environment could not be set (myoraenv), ORACLE_HOME unknown" >> "${GV_FAILED_FILE}"
					continue
				fi
				LV_CAPTURE="${GV_CAPTURE_DIR}/${LV_SID}"
				GV_CAPTURE_SUFFIX=sidinfo
				get_sid_info >/dev/null 2>&1
				if ! grep -q "^REALOUTPUT::" "${LV_CAPTURE}.sidinfo" 2>/dev/null
				then
					LV_ERROR="$(grep -m1 -E "^(ORA|SP2)-[0-9]+" "${LV_CAPTURE}.sidinfo" 2>/dev/null)"
					echo "${LV_SID}|${LV_ERROR:-no answer from SQL*Plus}" >> "${GV_FAILED_FILE}"
					continue
				fi
				cp "${LV_CAPTURE}.sidinfo" "${GV_SQL_OUT_DIR}/"
				if [[ "${GV_IS_CDB}" == "YES" ]]
				then
					GV_CAPTURE_SUFFIX=pdbs
					fill_pdb_details_list >/dev/null 2>&1
					cp "${LV_CAPTURE}.pdbs" "${GV_SQL_OUT_DIR}/"
				fi
				## Queries of the sta checks (ocenv versions with gather_sta_check_data)
				if declare -F gather_sta_check_data >/dev/null && [[ "${LV_SID:0:1}" != "+" ]]
				then
					GV_CAPTURE_SUFFIX=stadata
					gather_sta_check_data >/dev/null 2>&1
					if [[ -f "${LV_CAPTURE}.stadata" ]]
					then
						cp "${LV_CAPTURE}.stadata" "${GV_SQL_OUT_DIR}/"
					fi
				fi
			done
		' _ "${GV_OCENV_FILE}"
}

## Exit trap, the only place where this script removes anything: the
## temporary HOME (GV_WORK_HOME, created by mktemp) and the scenario directory
## (GV_OUT_DIR, created by mkdir after checking that it did not exist), the
## latter only after the archive was created. Both variables are set only when
## the directories are created. Only absolute paths except "/" are removed.
function remove_created_dirs() {
	if [[ "${GV_ARCHIVE_CREATED}" == "TRUE" && -n "${GV_OUT_DIR}" \
		&& "${GV_OUT_DIR}" == /* && "${GV_OUT_DIR}" != "/" && -d "${GV_OUT_DIR}" ]]
	then
		rm -rf -- "${GV_OUT_DIR:?}"
	fi
	if [[ -n "${GV_WORK_HOME}" && "${GV_WORK_HOME}" == /* \
		&& "${GV_WORK_HOME}" != "/" && -d "${GV_WORK_HOME}" ]]
	then
		rm -rf -- "${GV_WORK_HOME:?}"
	fi
}

## BASE64 encode stdin with lines of 64 characters: GNU base64 (Linux) or
## openssl (AIX has no base64 command)
function encode_base64() {
	if printf '' | base64 -w 64 >/dev/null 2>&1
	then
		base64 -w 64
	else
		openssl base64
	fi
}

## Warning for instances whose SQL*Plus answers are missing
function print_failed_instances() {
	local LV_SID LV_ERROR LV_OWNER
	if [[ ! -s "${GV_FAILED_FILE}" ]]
	then
		return 0
	fi
	{
		echo
		echo "################################################################################"
		echo "WARNING: The following instances could not be queried, their SQL*Plus"
		echo "         answers are missing in ${GV_OUT_DIR}/sql/"
		echo
		while IFS='|' read -r LV_SID LV_ERROR
		do
			LV_OWNER="$(get_instance_owner "${LV_SID}")"
			echo "  ${LV_SID} (process owner: ${LV_OWNER:-unknown}): ${LV_ERROR}"
		done < "${GV_FAILED_FILE}"
		echo
		echo "Run this script again as the process owner with a different scenario"
		echo "name, e.g.:"
		echo "  bash collect_fixture.sh -e <ocenv> -s -n ${GV_SCENARIO_NAME}_<process owner>"
		echo "################################################################################"
	} 1>&2
}

while getopts ":n:o:e:sbh" GV_OPTION
do
	case "${GV_OPTION}" in
		n) GV_SCENARIO_NAME="${OPTARG}" ;;
		o) GV_BASE_DIR="${OPTARG}" ;;
		e) GV_OCENV_FILE="${OPTARG}" ;;
		s) GV_QUERY_INSTANCES="TRUE" ;;
		b) GV_ENCODE_BASE64="TRUE" ;;
		h) print_usage; exit 0 ;;
		*) print_usage 1>&2; exit 1 ;;
	esac
done

if [[ -n "${GV_OCENV_FILE}" && ! -f "${GV_OCENV_FILE}" ]]
then
	echo "ocenv not found: ${GV_OCENV_FILE}" 1>&2
	exit 1
fi
if [[ "${GV_QUERY_INSTANCES}" == "TRUE" && -z "${GV_OCENV_FILE}" ]]
then
	echo "Option -s requires -e <ocenv>" 1>&2
	exit 1
fi
if [[ "${GV_ENCODE_BASE64}" == "TRUE" ]]
then
	if ! printf '' | encode_base64 >/dev/null 2>&1
	then
		echo "Option -b requires base64 (GNU) or openssl" 1>&2
		exit 1
	fi
	GV_ARCHIVE_SUFFIX="base64"
	GV_ARCHIVE_FILTER="encode_base64"
else
	GV_ARCHIVE_SUFFIX="tar.gz"
	GV_ARCHIVE_FILTER="cat"
fi

## Absolute path, required for removing the directory at the end
if [[ "${GV_BASE_DIR}" != /* ]]
then
	GV_BASE_DIR="$(pwd)/${GV_BASE_DIR}"
fi
if [[ -e "${GV_BASE_DIR}/${GV_SCENARIO_NAME}" ]]
then
	echo "Output directory already exists: ${GV_BASE_DIR}/${GV_SCENARIO_NAME}" 1>&2
	exit 1
fi
mkdir -p "${GV_BASE_DIR}/${GV_SCENARIO_NAME}" || exit 1
GV_OUT_DIR="${GV_BASE_DIR}/${GV_SCENARIO_NAME}"
GV_ARCHIVE_CREATED="FALSE"
trap remove_created_dirs EXIT
GV_WORK_HOME="$(mktemp -d "${TMPDIR:-/tmp}/ocenv-collect.XXXXXX")" || exit 1
GV_FAILED_FILE="${GV_WORK_HOME}/failed_instances.txt"
GV_UNREADABLE_FILE="${GV_WORK_HOME}/unreadable_environment.txt"

echo "Collecting scenario \"${GV_SCENARIO_NAME}\" in ${GV_OUT_DIR}"

## Configuration files with fixed paths
copy_to_fixture /etc/oratab
copy_to_fixture /etc/oraInst.loc
copy_to_fixture /etc/oragchomelist
copy_to_fixture /etc/oracle/olr.loc
copy_to_fixture /etc/oracle/ocr.loc
GV_CRS_HOME="$(awk -F= '/^crs_home=/ { print $2 }' /etc/oracle/olr.loc 2>/dev/null)"

## oraInst.loc of all homes and all inventories referenced by them
GV_INVENTORIES=()
while read -r GV_INSTLOC
do
	[[ -f "${GV_INSTLOC}" ]] || continue
	copy_to_fixture "${GV_INSTLOC}"
	GV_INVENTORY="$(awk -F= '/^inventory_loc=/ { print $2 }' "${GV_INSTLOC}")"
	if [[ -n "${GV_INVENTORY}" && " ${GV_INVENTORIES[*]} " != *" ${GV_INVENTORY} "* ]]
	then
		GV_INVENTORIES+=("${GV_INVENTORY}")
		copy_to_fixture "${GV_INVENTORY}/ContentsXML/inventory.xml"
	fi
done <<< "$( (
	echo /etc/oraInst.loc
	awk -F: '/^[^#*[:space:]][^:]*:[^:]+/ { printf("%s/oraInst.loc\n", $2) }' /etc/oratab 2>/dev/null
	awk -F: '/[^[:space:]]/ { printf("%s/oraInst.loc\n", $1) }' /etc/oragchomelist 2>/dev/null
	[[ -n "${GV_CRS_HOME}" ]] && echo "${GV_CRS_HOME}/oraInst.loc"
) | sort -u)"

write_homes_file

## Relevant processes only (instances, listeners, clusterware)
ps -eo user,args | awk 'NR == 1 || /_smon_|_pmon_|\/tnslsnr |crsd\.bin|ohasd\.bin/' \
	| grep -v -e awk -e grep > "${GV_OUT_DIR}/ps.txt"
write_process_environment
write_identity_files

if [[ -n "${GV_CRS_HOME}" && -x "${GV_CRS_HOME}/bin/crsctl" ]]
then
	"${GV_CRS_HOME}/bin/crsctl" stat res -n "${GC_HOST_SHORT}" -p > "${GV_OUT_DIR}/crsctl.txt" 2>&1
fi

write_listener_status

{
	echo "## Collected $(date '+%Y-%m-%d %H:%M:%S') on $(uname -s) $(uname -r), bash ${BASH_VERSION}"
	echo "## by user ${USER}, host ${GC_HOST_SHORT}"
	echo "GV_SCENARIO_LANG=\"${LANG}\""
} > "${GV_OUT_DIR}/meta.env"

if [[ -n "${GV_OCENV_FILE}" ]]
then
	write_expected_listing
	if [[ "${GV_QUERY_INSTANCES}" == "TRUE" ]]
	then
		write_sql_answers
	fi
fi
add_generated_environment

if ! ( set -o pipefail; cd "${GV_BASE_DIR}" \
	&& tar -cf - "${GV_SCENARIO_NAME}" | gzip | "${GV_ARCHIVE_FILTER}" \
		> "${GV_SCENARIO_NAME}.${GV_ARCHIVE_SUFFIX}" )
then
	echo "Creating the archive failed, the collected data is kept in ${GV_OUT_DIR}" 1>&2
	print_failed_instances
	exit 1
fi
GV_ARCHIVE_CREATED="TRUE"

echo "Done: ${GV_OUT_DIR}.${GV_ARCHIVE_SUFFIX}"
if [[ "${GV_ENCODE_BASE64}" == "TRUE" ]]
then
	echo "Copy its content into tests/fixtures/scenarios/${GV_SCENARIO_NAME}.base64 and"
	echo "convert it with tests/decode_fixture.sh into ${GV_SCENARIO_NAME}.tar.gz."
fi
echo "Review and anonymize the data before adding it to tests/fixtures/scenarios/."
print_failed_instances
