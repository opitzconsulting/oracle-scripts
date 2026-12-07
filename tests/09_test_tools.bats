#!/usr/bin/env bats
################################################################################
# Self tests of the tools for real servers:
#   - tests/smoke/ocenv_smoke.sh must pass on the synthetic scenarios
#   - tests/collect_fixture.sh must reproduce a scenario (round trip)
#   - tests/anonymize_fixture.sh must keep a collected scenario consistent
#   - BASE64 transfer: tests/encode_collect_tools.sh, collect_fixture.sh -b
#     and tests/decode_fixture.sh
################################################################################

load helpers/common

GC_SMOKE_SCRIPT="${BATS_TEST_DIRNAME}/smoke/ocenv_smoke.sh"
GC_COLLECT_SCRIPT="${BATS_TEST_DIRNAME}/collect_fixture.sh"
GC_ANONYMIZE_SCRIPT="${BATS_TEST_DIRNAME}/anonymize_fixture.sh"
GC_ENCODE_TOOLS_SCRIPT="${BATS_TEST_DIRNAME}/encode_collect_tools.sh"
GC_DECODE_SCRIPT="${BATS_TEST_DIRNAME}/decode_fixture.sh"

setup() {
	setup_ocenv_test
}

## Run a tool like a user on the server: clean environment, stubs in PATH
run_tool() {
	mkdir -p "${GV_TEST_WORK_DIR}/tmp"
	run --separate-stderr env -i \
		HOME="${GV_TEST_HOME}" USER=oracle LOGNAME=oracle LANG="${GV_TEST_LANG}" TERM=dumb \
		TMPDIR="${GV_TEST_WORK_DIR}/tmp" \
		PATH="${GV_TEST_BIN_DIR}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
		bash "$@"
}

@test "smoke: passes on scenario single_instance" {
	load_scenario single_instance
	run_tool "${GC_SMOKE_SCRIPT}" "${GV_TEST_OCENV}"
	assert_success
	refute_line --regexp '^FAIL'
	assert_line --regexp '^PASS +ORCL: exec_sql_data returns the query result$'
	assert_line --regexp '^PASS +CDB1: get_sid_info reads DB_NAME$'
	assert_line --regexp '^SKIP +TEST: instance not running'
	assert_line "Failed checks: 0"
}

@test "smoke: passes on scenario grid_rac" {
	load_scenario grid_rac
	run_tool "${GC_SMOKE_SCRIPT}" "${GV_TEST_OCENV}"
	assert_success
	refute_line --regexp '^FAIL'
	assert_line --regexp '^PASS +ORCL1: exec_sql_data returns the query result$'
	assert_line --regexp '^SKIP +\+ASM1: instance owned by grid'
	assert_line --regexp '^PASS +GI home exists'
}

@test "smoke: reports failures" {
	load_scenario single_instance
	## ORCL is running, but SQL*Plus cannot connect
	printf '#!/bin/sh\necho "ORA-01034: ORACLE not available"\nexit 1\n' \
		> "${GV_TEST_ROOT}/u01/app/oracle/product/19.0.0/dbhome_1/bin/sqlplus"
	run_tool "${GC_SMOKE_SCRIPT}" "${GV_TEST_OCENV}"
	assert_failure
	assert_line --regexp '^FAIL +ORCL: exec_sql_data returns the query result$'
}

## Extract the archive <base dir>/<name>.tar.gz of collect_fixture.sh to
## ${GV_TEST_WORK_DIR}/extracted/<name>
extract_collected() {
	mkdir -p "${GV_TEST_WORK_DIR}/extracted"
	tar -xzf "${1}/${2}.tar.gz" -C "${GV_TEST_WORK_DIR}/extracted"
}

## Collect a scenario in the container and compare it with the original
assert_collect_round_trip() {
	local LC_NAME="${1}"
	local LC_SCENARIO="${GC_TEST_SCENARIO_BASE_DIR}/${LC_NAME}"
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/collected"
	local LC_OUT="${GV_TEST_WORK_DIR}/extracted/${LC_NAME}"
	local LV_FILE

	load_scenario "${LC_NAME}"
	mkdir -p "${LC_OUT_BASE}"
	run_tool "${GC_COLLECT_SCRIPT}" -n "${LC_NAME}" -o "${LC_OUT_BASE}" -e "${GV_TEST_OCENV}" -s
	assert_success
	assert_line "Done: ${LC_OUT_BASE}/${LC_NAME}.tar.gz"
	assert [ -s "${LC_OUT_BASE}/${LC_NAME}.tar.gz" ]
	## Scenario directory and temporary HOME are removed
	assert [ ! -e "${LC_OUT_BASE}/${LC_NAME}" ]
	run ls -A "${GV_TEST_WORK_DIR}/tmp"
	assert_output ""
	extract_collected "${LC_OUT_BASE}" "${LC_NAME}"

	run diff -r "${LC_SCENARIO}/fs" "${LC_OUT}/fs"
	assert_success

	## Owners differ in the container (all files belong to root)
	run diff <(grep -v '^#' "${LC_SCENARIO}/homes.txt" | cut -d'|' -f1,2,4 | sort) \
		<(grep -v '^#' "${LC_OUT}/homes.txt" | cut -d'|' -f1,2,4 | sort)
	assert_success

	run diff <(awk 'NR == 1 || /_smon_|_pmon_|\/tnslsnr |crsd\.bin|ohasd\.bin/' "${LC_SCENARIO}/ps.txt") \
		"${LC_OUT}/ps.txt"
	assert_success

	if [[ -f "${LC_SCENARIO}/crsctl.txt" ]]
	then
		run diff "${LC_SCENARIO}/crsctl.txt" "${LC_OUT}/crsctl.txt"
		assert_success
	else
		assert [ ! -e "${LC_OUT}/crsctl.txt" ]
	fi

	run diff "${LC_SCENARIO}/expected/list_env.txt" "${LC_OUT}/expected/list_env.txt"
	assert_success
	assert [ ! -e "${LC_OUT}/expected/list_env.stderr" ]

	for LV_FILE in "${LC_SCENARIO}"/sql/*
	do
		run diff "${LV_FILE}" "${LC_OUT}/sql/${LV_FILE##*/}"
		assert_success
	done

	run cat "${LC_OUT}/meta.env"
	assert_line "GV_SCENARIO_LANG=\"${GV_TEST_LANG}\""
}

@test "collect_fixture: reproduces scenario single_instance" {
	assert_collect_round_trip single_instance
}

@test "collect_fixture: reproduces scenario grid_rac" {
	assert_collect_round_trip grid_rac
}

@test "collect_fixture: process IDs, identity files and generated ORACLE_HOME" {
	local LC_OUT="${GV_TEST_WORK_DIR}/extracted/single_instance"
	load_scenario single_instance
	echo "54321 54321 oracle" > "${GV_TEST_SCENARIO_DIR}/id.txt"
	echo "oracle:x:54321:54321:Oracle Owner:/home/oracle:/bin/bash" > "${GV_TEST_SCENARIO_DIR}/passwd.txt"
	cat > "${GV_TEST_SCENARIO_DIR}/group.txt" <<-EOF
		oinstall:x:54321:
		dba:x:54322:other,oracle
		asmadmin:x:54329:oracle
	EOF
	## ORCL is readable, CDB1 only with the group dba as effective GID
	cat > "${GV_TEST_SCENARIO_DIR}/ids.txt" <<-EOF
		ora_smon_ORCL 54321 54321 54321 54321 54321 54321
		ora_smon_CDB1 54321 54321 54321 54322 54322 54322
	EOF
	cat > "${GV_TEST_SCENARIO_DIR}/environ.txt" <<-EOF
		ora_smon_ORCL ORACLE_HOME=/opt/readable/home
		ora_smon_CDB1 ORACLE_HOME=/opt/hidden/home
	EOF
	mkdir -p "${GV_TEST_WORK_DIR}/collected"
	run_tool "${GC_COLLECT_SCRIPT}" -n single_instance -o "${GV_TEST_WORK_DIR}/collected"
	assert_success
	extract_collected "${GV_TEST_WORK_DIR}/collected" single_instance

	run cat "${LC_OUT}/environ.txt"
	assert_output - <<-EOF
		ora_smon_ORCL ORACLE_HOME=/opt/readable/home
		ora_smon_CDB1 ORACLE_HOME=/u01/app/oracle/product/19.0.0/dbhome_1
	EOF
	run diff "${GV_TEST_SCENARIO_DIR}/ids.txt" "${LC_OUT}/ids.txt"
	assert_success
	run cat "${LC_OUT}/id.txt"
	assert_output "54321 54321 oracle"
	## Without GECOS, home and shell
	run cat "${LC_OUT}/passwd.txt"
	assert_output "oracle:x:54321:54321:::"
	## Primary group and the GIDs of the processes, only the collecting user
	## as member
	run cat "${LC_OUT}/group.txt"
	assert_output - <<-EOF
		oinstall:x:54321:
		dba:x:54322:oracle
	EOF
}

@test "collect_fixture: generated ORACLE_HOME is taken from the reference list" {
	local LC_OUT="${GV_TEST_WORK_DIR}/extracted/single_instance"
	local LC_OTHER_HOME="${GV_TEST_WORK_DIR}/other_home"
	load_scenario single_instance
	write_dummy_binary "${LC_OTHER_HOME}/bin/oracle"
	printf '%s\n' "oracle   ora_smon_SGREAD" "oracle   ora_smon_NOGROUP" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	echo "54321 54321 oracle" > "${GV_TEST_SCENARIO_DIR}/id.txt"
	echo "oracle:x:54321:54321::/home/oracle:/bin/bash" > "${GV_TEST_SCENARIO_DIR}/passwd.txt"
	cat > "${GV_TEST_SCENARIO_DIR}/group.txt" <<-EOF
		oinstall:x:54321:
		dba:x:54322:oracle
		backupdba:x:54323:other
	EOF
	## SGREAD is readable for ocenv via sg (member of dba), NOGROUP not at all
	cat > "${GV_TEST_SCENARIO_DIR}/ids.txt" <<-EOF
		ora_smon_SGREAD 54321 54321 54321 54322 54322 54322
		ora_smon_NOGROUP 54321 54321 54321 54323 54323 54323
	EOF
	cat > "${GV_TEST_SCENARIO_DIR}/environ.txt" <<-EOF
		ora_smon_SGREAD ORACLE_HOME=${LC_OTHER_HOME}
		ora_smon_NOGROUP ORACLE_HOME=${LC_OTHER_HOME}
	EOF
	mkdir -p "${GV_TEST_WORK_DIR}/collected"
	run_tool "${GC_COLLECT_SCRIPT}" -n single_instance -o "${GV_TEST_WORK_DIR}/collected" -e "${GV_TEST_OCENV}"
	assert_success
	extract_collected "${GV_TEST_WORK_DIR}/collected" single_instance

	run grep -E '^db +oracle +(SGREAD|NOGROUP) ' "${LC_OUT}/expected/list_env.txt"
	assert_line --regexp "^db +oracle +SGREAD +\(up\) +${LC_OTHER_HOME}$"
	assert_line --regexp "^db +oracle +NOGROUP +\(up\)$"
	## Same home as in the reference list, no entry without home there.
	## ORCL and CDB1 have no environment in the scenario and no IDs (like
	## AIX), they get their home from oratab shown in the reference list.
	run cat "${LC_OUT}/environ.txt"
	assert_output - <<-EOF
		ora_smon_ORCL ORACLE_HOME=/u01/app/oracle/product/19.0.0/dbhome_1
		ora_smon_CDB1 ORACLE_HOME=/u01/app/oracle/product/19.0.0/dbhome_1
		ora_smon_SGREAD ORACLE_HOME=${LC_OTHER_HOME}
	EOF
}

@test "collect_fixture: warns about instances that cannot be queried" {
	load_scenario grid_rac
	printf '%s\n' "ERROR:" "ORA-01017: invalid username/password; logon denied" \
		> "${GV_TEST_SCENARIO_DIR}/sql/+ASM1.sidinfo"
	mkdir -p "${GV_TEST_WORK_DIR}/collected"
	run_tool "${GC_COLLECT_SCRIPT}" -n grid_rac -o "${GV_TEST_WORK_DIR}/collected" -e "${GV_TEST_OCENV}" -s
	assert_success
	assert_line "Done: ${GV_TEST_WORK_DIR}/collected/grid_rac.tar.gz"
	run grep -F -x "  +ASM1 (process owner: grid): ORA-01017: invalid username/password; logon denied" <<< "${stderr}"
	assert_success
	run grep -F "WARNING: The following instances could not be queried" <<< "${stderr}"
	assert_success
	## Only the answers of the instances that could be queried
	extract_collected "${GV_TEST_WORK_DIR}/collected" grid_rac
	assert [ ! -e "${GV_TEST_WORK_DIR}/extracted/grid_rac/sql/+ASM1.sidinfo" ]
	assert [ -s "${GV_TEST_WORK_DIR}/extracted/grid_rac/sql/ORCL1.sidinfo" ]
}

@test "collect_fixture: warns about instances without known ORACLE_HOME" {
	load_scenario grid_rac
	## Running, but neither in CRS nor in oratab nor with ORACLE_HOME in its
	## process environment
	echo "oracle   ora_smon_NOHOME" >> "${GV_TEST_SCENARIO_DIR}/ps.txt"
	mkdir -p "${GV_TEST_WORK_DIR}/collected"
	run_tool "${GC_COLLECT_SCRIPT}" -n grid_rac -o "${GV_TEST_WORK_DIR}/collected" -e "${GV_TEST_OCENV}" -s
	assert_success
	run grep -F -x "  NOHOME (process owner: oracle): environment could not be set (myoraenv), ORACLE_HOME unknown" <<< "${stderr}"
	assert_success
}

@test "collect_fixture: no warning if all instances can be queried" {
	load_scenario single_instance
	mkdir -p "${GV_TEST_WORK_DIR}/collected"
	run_tool "${GC_COLLECT_SCRIPT}" -n single -o "${GV_TEST_WORK_DIR}/collected" -e "${GV_TEST_OCENV}" -s
	assert_success
	assert_equal "${stderr}" ""
}

@test "collect_fixture: refuses to overwrite an existing directory" {
	mkdir -p "${GV_TEST_WORK_DIR}/collected/existing"
	run_tool "${GC_COLLECT_SCRIPT}" -n existing -o "${GV_TEST_WORK_DIR}/collected"
	assert_failure
	assert_equal "${stderr}" "Output directory already exists: ${GV_TEST_WORK_DIR}/collected/existing"
	## The existing directory is not removed
	assert [ -d "${GV_TEST_WORK_DIR}/collected/existing" ]
}

@test "collect_fixture: relative output directory, data kept if the archive fails" {
	load_scenario single_instance
	mkdir -p "${GV_TEST_WORK_DIR}/collected"
	## gzip fails: the scenario directory must be kept
	printf '#!/bin/sh\ncat >/dev/null\nexit 1\n' > "${GV_TEST_BIN_DIR}/gzip"
	chmod +x "${GV_TEST_BIN_DIR}/gzip"
	cd "${GV_TEST_WORK_DIR}"
	run_tool "${GC_COLLECT_SCRIPT}" -n single -o collected
	assert_failure
	assert_equal "${stderr}" "Creating the archive failed, the collected data is kept in ${GV_TEST_WORK_DIR}/collected/single"
	assert [ -s "${GV_TEST_WORK_DIR}/collected/single/homes.txt" ]
	run ls -A "${GV_TEST_WORK_DIR}/tmp"
	assert_output ""
}

## Scenario grid_rac as archive GV_ARCHIVE. Packed directly instead of
## collected: in the container all ORACLE_HOMEs belong to root, so the
## owners would no longer match expected/list_env.txt.
write_grid_rac_archive() {
	(cd "${GC_TEST_SCENARIO_BASE_DIR}" && tar -cf - grid_rac) | gzip > "${GV_TEST_WORK_DIR}/grid_rac.tar.gz"
	GV_ARCHIVE="${GV_TEST_WORK_DIR}/grid_rac.tar.gz"
}

## Archive GV_ARCHIVE with a public and a private IP address and a PDB
## service name whose GUID contains the public address (8.8.4.4 = 04040808)
write_ip_archive() {
	local LC_SOURCE_DIR="${GV_TEST_WORK_DIR}/source"
	mkdir -p "${LC_SOURCE_DIR}/ipscen/lsnrctl"
	printf '%s\n' '## by user oracle, host iphost' 'GV_SCENARIO_LANG="en_US.UTF-8"' \
		> "${LC_SOURCE_DIR}/ipscen/meta.env"
	printf '%s\n' \
		'  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=8.8.4.4)(PORT=1521)))' \
		'  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=10.0.0.5)(PORT=1521)))' \
		'Service "13757b22b08d424de06304040808abcd.db.customer.lan" has 1 instance(s).' \
		> "${LC_SOURCE_DIR}/ipscen/lsnrctl/LISTENER.txt"
	(cd "${LC_SOURCE_DIR}" && tar -cf - ipscen | gzip > ipscen.tar.gz)
	GV_ARCHIVE="${LC_SOURCE_DIR}/ipscen.tar.gz"
}

## The environment list of an anonymized scenario must match its
## (anonymized) expected/list_env.txt
assert_anonymized_listing() {
	local LC_BASE_DIR="${1}" LC_NAME="${2}"
	setup_ocenv_test "${BATS_TEST_TMPDIR}/anonymized"
	load_scenario "${LC_NAME}" "${LC_BASE_DIR}"
	ocenv_run tty
	assert_success
	assert_no_stderr
	assert_listing_matches "${LC_BASE_DIR}/${LC_NAME}/expected/list_env.txt"
}

@test "collect_fixture: -b writes the archive BASE64 encoded, decode_fixture restores it" {
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/collected"
	load_scenario single_instance
	mkdir -p "${LC_OUT_BASE}"
	run_tool "${GC_COLLECT_SCRIPT}" -n single_instance -o "${LC_OUT_BASE}" -b
	assert_success
	assert_line "Done: ${LC_OUT_BASE}/single_instance.base64"
	assert [ ! -e "${LC_OUT_BASE}/single_instance.tar.gz" ]
	assert [ ! -e "${LC_OUT_BASE}/single_instance" ]
	## Lines of at most 64 characters, so it can be copied in parts
	run awk 'length > 64' "${LC_OUT_BASE}/single_instance.base64"
	assert_output ""

	## Pasting on Windows adds carriage returns
	sed -i 's/$/\r/' "${LC_OUT_BASE}/single_instance.base64"
	run_tool "${GC_DECODE_SCRIPT}" "${LC_OUT_BASE}/single_instance.base64"
	assert_success
	assert_output "Done: ${LC_OUT_BASE}/single_instance.tar.gz"
	extract_collected "${LC_OUT_BASE}" single_instance
	run diff <(awk 'NR == 1 || /_smon_|_pmon_|\/tnslsnr |crsd\.bin|ohasd\.bin/' \
		"${GC_TEST_SCENARIO_BASE_DIR}/single_instance/ps.txt") \
		"${GV_TEST_WORK_DIR}/extracted/single_instance/ps.txt"
	assert_success

	## An existing archive is not overwritten
	run_tool "${GC_DECODE_SCRIPT}" "${LC_OUT_BASE}/single_instance.base64"
	assert_failure
	assert_equal "${stderr}" "Archive already exists, not overwritten: ${LC_OUT_BASE}/single_instance.tar.gz"
}

@test "decode_fixture: incomplete data creates no archive" {
	local LC_DIR="${GV_TEST_WORK_DIR}/decode"
	mkdir -p "${LC_DIR}"
	printf 'scenario data\n' | gzip | base64 -w 64 | head -c 20 > "${LC_DIR}/broken.base64"
	run_tool "${GC_DECODE_SCRIPT}" "${LC_DIR}/broken.base64"
	assert_failure
	assert_equal "${stderr}" "No valid BASE64 encoded gzip data (incomplete copy?): ${LC_DIR}/broken.base64"
	assert [ ! -e "${LC_DIR}/broken.tar.gz" ]

	run_tool "${GC_DECODE_SCRIPT}" "${LC_DIR}/broken.txt"
	assert_failure
	assert_equal "${stderr}" "Usage: decode_fixture.sh <file>.base64"
}

@test "encode_collect_tools: BASE64 encoded archive with ocenv and collect_fixture.sh" {
	local LC_DIR="${GV_TEST_WORK_DIR}/tools"
	local LV_ENCODED
	mkdir -p "${LC_DIR}"
	run_tool "${GC_ENCODE_TOOLS_SCRIPT}"
	assert_success
	assert_equal "${stderr}" ""
	LV_ENCODED="${output}"
	run awk 'length > 64' <<< "${LV_ENCODED}"
	assert_output ""
	base64 -d <<< "${LV_ENCODED}" | gzip -dc | tar -xf - -C "${LC_DIR}"
	run ls -A "${LC_DIR}"
	assert_output "$(printf '%s\n' collect_fixture.sh ocenv)"
	run cmp "${GC_TEST_OCENV_FILE}" "${LC_DIR}/ocenv"
	assert_success
	run cmp "${GC_COLLECT_SCRIPT}" "${LC_DIR}/collect_fixture.sh"
	assert_success
}

@test "anonymize_fixture: proposed mapping keeps the scenario consistent" {
	local LC_MAP="${GV_TEST_WORK_DIR}/grid_rac.map"
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/anonymized"
	write_grid_rac_archive

	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${GV_ARCHIVE}" -m "${LC_MAP}"
	assert_success
	assert_line "Mapping proposal written: ${LC_MAP}"
	run grep -v '^#' "${LC_MAP}"
	assert_line "ORCL=DB01"
	assert_line "TEST=DB02"
	## DB_UNIQUE_NAME based on DB_NAME, spelling as in CRS
	assert_line "Test_Fra=DB02_S01"
	## A proposal never contains its original (cluster01)
	assert_line --regexp '^cluster=ANON[0-9]+$'
	## Instance names that consist of database names are covered
	refute_line --regexp '^(ORCL1|TEST1)='
	## Standard users and groups are not anonymized
	refute_line --regexp '^(oracle|grid|root|oinstall|asmadmin)='

	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -n anon -o "${LC_OUT_BASE}"
	assert_success
	assert_equal "${stderr}" ""
	assert_line "Done: ${LC_OUT_BASE}/anon"
	assert [ -s "${LC_OUT_BASE}/anon/sql/DB011.sidinfo" ]
	run grep -r -i -l -E 'orcl|test_fra' "${LC_OUT_BASE}/anon"
	assert_failure
	assert_anonymized_listing "${LC_OUT_BASE}" anon
}

@test "anonymize_fixture: keeps the case of each occurrence and the column alignment" {
	local LC_MAP="${GV_TEST_WORK_DIR}/grid_rac.map"
	local LC_OUT="${GV_TEST_WORK_DIR}/anonymized/anon"
	write_grid_rac_archive
	## Longer names than the originals, the order of ORCL and TEST is kept
	printf '%s\n' '# test mapping' 'ORCL=PRODDB' 'TEST=PRODTS' 'Test_Fra=Prodts_Hamburg' > "${LC_MAP}"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -n anon -o "${LC_OUT%/*}"
	assert_success
	## The cluster name is not in this mapping
	run grep -F -x "  cluster cluster (fs/etc/oracle/ocr.loc)" <<< "${stderr}"
	assert_success

	run cat "${LC_OUT}/crsctl.txt"
	assert_line "NAME=ora.proddb.db"
	assert_line "DB_UNIQUE_NAME=PRODDB"
	assert_line "NAME=ora.prodts_hamburg.db"
	assert_line "DB_UNIQUE_NAME=Prodts_Hamburg"
	assert_line "GEN_USR_ORA_INST_NAME=PRODTS1"
	run grep '^PRODTS_HAMBURG:' "${LC_OUT}/fs/etc/oratab"
	assert_success
	run grep -E '^db +oracle +PRODDB1 +\(crs,up\) +/u01' "${LC_OUT}/expected/list_env.txt"
	assert_success
	assert_anonymized_listing "${LC_OUT%/*}" anon
}

@test "anonymize_fixture: replaces public IP addresses also in GUIDs" {
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/anonymized"
	write_ip_archive

	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${GV_ARCHIVE}" -o "${LC_OUT_BASE}"
	assert_success
	run grep -v '^#' "${GV_ARCHIVE%.tar.gz}.map"
	assert_line "8.8.4.4=203.0.113.1"
	assert_line "iphost=host01"
	assert_line "db.customer.lan=dom01.example.com"
	refute_line --partial "10.0.0.5"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -o "${LC_OUT_BASE}"
	assert_success
	assert_equal "${stderr}" ""
	assert_line "Done: ${LC_OUT_BASE}/ipscen"
	run cat "${LC_OUT_BASE}/ipscen/lsnrctl/LISTENER.txt"
	assert_line '  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=203.0.113.1)(PORT=1521)))'
	assert_line '  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=10.0.0.5)(PORT=1521)))'
	assert_line 'Service "13757b22b08d424de063017100cbabcd.dom01.example.com" has 1 instance(s).'
	run cat "${LC_OUT_BASE}/ipscen/meta.env"
	assert_line '## by user oracle, host host01'
}

@test "anonymize_fixture: proposes the next host name without existing scenario" {
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/anonymized"
	write_ip_archive
	mkdir -p "${LC_OUT_BASE}/host01" "${LC_OUT_BASE}/host02" "${LC_OUT_BASE}/host04"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${GV_ARCHIVE}" -o "${LC_OUT_BASE}"
	assert_success
	run grep -v '^#' "${GV_ARCHIVE%.tar.gz}.map"
	assert_line "iphost=host03"
}

@test "anonymize_fixture: -g extends an existing mapping with the values of another archive" {
	local LC_MAP="${GV_TEST_WORK_DIR}/rac.map"
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/anonymized"
	local LC_SOURCE_DIR="${GV_TEST_WORK_DIR}/source"
	local LV_FIRST_ARCHIVE LV_MAP_BEFORE
	write_ip_archive
	LV_FIRST_ARCHIVE="${GV_ARCHIVE}"
	## Second node: shares 8.8.4.4 and the domain, adds 8.8.8.8 and its host
	mkdir -p "${LC_SOURCE_DIR}/node2/lsnrctl"
	printf '%s\n' '## by user oracle, host dbnode' > "${LC_SOURCE_DIR}/node2/meta.env"
	printf '%s\n' \
		'  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=8.8.4.4)(PORT=1521)))' \
		'  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=8.8.8.8)(PORT=1521)))' \
		'Service "13757b22b08d424de06304040808abcd.db.customer.lan" has 1 instance(s).' \
		> "${LC_SOURCE_DIR}/node2/lsnrctl/LISTENER.txt"
	(cd "${LC_SOURCE_DIR}" && tar -cf - node2 | gzip > node2.tar.gz)

	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${LV_FIRST_ARCHIVE}" -m "${LC_MAP}" -o "${LC_OUT_BASE}"
	assert_success
	## Manual additions: their replacements must not be proposed again
	printf '%s\n' 'manualhost=host02' '1.1.1.1=203.0.113.2' >> "${LC_MAP}"
	LV_MAP_BEFORE="$(cat "${LC_MAP}")"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${LC_SOURCE_DIR}/node2.tar.gz" -m "${LC_MAP}" -o "${LC_OUT_BASE}"
	assert_success
	assert_line "Mapping file extended with the new values of node2.tar.gz: ${LC_MAP}"
	## Existing lines are kept unchanged
	assert_equal "$(head -n "$(wc -l <<< "${LV_MAP_BEFORE}")" "${LC_MAP}")" "${LV_MAP_BEFORE}"
	run grep -v '^#' "${LC_MAP}"
	assert_line "8.8.4.4=203.0.113.1"
	assert_line "8.8.8.8=203.0.113.3"
	assert_line "iphost=host01"
	assert_line "dbnode=host03"
	assert_equal "$(grep -c -i '^db.customer.lan=' "${LC_MAP}")" "1"
	run grep -c '^# Added for node2.tar.gz on ' "${LC_MAP}"
	assert_output "1"

	## Nothing new: the file stays unchanged
	LV_MAP_BEFORE="$(cat "${LC_MAP}")"
	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${LC_SOURCE_DIR}/node2.tar.gz" -m "${LC_MAP}" -o "${LC_OUT_BASE}"
	assert_success
	assert_output "No new values found, mapping file unchanged: ${LC_MAP}"
	assert_equal "$(cat "${LC_MAP}")" "${LV_MAP_BEFORE}"

	## One mapping for both archives
	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${LV_FIRST_ARCHIVE}" -m "${LC_MAP}" -o "${LC_OUT_BASE}"
	assert_success
	assert_equal "${stderr}" ""
	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${LC_SOURCE_DIR}/node2.tar.gz" -m "${LC_MAP}" -o "${LC_OUT_BASE}"
	assert_success
	assert_equal "${stderr}" ""
	assert_line "Done: ${LC_OUT_BASE}/node2"
	run cat "${LC_OUT_BASE}/node2/lsnrctl/LISTENER.txt"
	assert_line '  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=203.0.113.1)(PORT=1521)))'
	assert_line '  (DESCRIPTION=(ADDRESS=(PROTOCOL=tcp)(HOST=203.0.113.3)(PORT=1521)))'
}

@test "anonymize_fixture: warns about values that are not in the mapping" {
	local LC_MAP="${GV_TEST_WORK_DIR}/ipscen.map"
	write_ip_archive
	printf '%s\n' 'iphost=host01' > "${LC_MAP}"
	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_success
	run grep -F -x -e '  domain db.customer.lan (lsnrctl/LISTENER.txt)' -e '  ip 8.8.4.4 (lsnrctl/LISTENER.txt)' \
		-c <<< "${stderr}"
	assert_output "2"
}

@test "anonymize_fixture: fails if a replacement contains an original" {
	local LC_MAP="${GV_TEST_WORK_DIR}/ipscen.map"
	write_ip_archive
	printf '%s\n' 'iphost=iphost1' '8.8.4.4=203.0.113.1' 'db.customer.lan=example.com' > "${LC_MAP}"
	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_failure 2
	run grep -F -x '  meta.env:1: iphost' <<< "${stderr}"
	assert_success
}

@test "anonymize_fixture: -g skips host names used by other mappings in the directory" {
	write_ip_archive
	## Replacements of another scenario (e.g. VIP and SCAN of a RAC)
	printf '%s\n' '# other scenario' 'othernode=host01' 'othervip=HOST02' 'otherdb=DB01' \
		> "${GV_ARCHIVE%/*}/other.map"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -g -a "${GV_ARCHIVE}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_success
	run grep -v '^#' "${GV_ARCHIVE%.tar.gz}.map"
	assert_line "iphost=host03"
	## The other mapping is not changed
	run grep -c '=' "${GV_ARCHIVE%/*}/other.map"
	assert_output "3"
}

@test "anonymize_fixture: fails if originals of another mapping in the directory remain" {
	local LC_MAP="${GV_TEST_WORK_DIR}/ipscen.map"
	local LC_OUT_BASE="${GV_TEST_WORK_DIR}/anonymized"
	write_ip_archive
	printf '%s\n' 'iphost=host01' '8.8.4.4=203.0.113.1' 'db.customer.lan=dom01.example.com' > "${LC_MAP}"
	## Another node of the RAC, anonymized with its own mapping
	printf '%s\n' '10.0.0.5=192.0.2.5' 'node9=host09' > "${GV_TEST_WORK_DIR}/node9.map"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -o "${LC_OUT_BASE}"
	assert_failure 2
	run grep -F -x -e "${GV_TEST_WORK_DIR}/node9.map:" -e '  lsnrctl/LISTENER.txt:2: 10.0.0.5' \
		-c <<< "${stderr}"
	assert_output "2"
	## No finding for the own mapping
	run grep -F -x "${LC_MAP}:" <<< "${stderr}"
	assert_failure
}

@test "anonymize_fixture: a broken other mapping fails the check" {
	local LC_MAP="${GV_TEST_WORK_DIR}/ipscen.map"
	write_ip_archive
	printf '%s\n' 'iphost=host01' '8.8.4.4=203.0.113.1' 'db.customer.lan=dom01.example.com' > "${LC_MAP}"
	printf '%s\n' 'bad value=x' > "${GV_TEST_WORK_DIR}/broken.map"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_failure 2
	run grep -F -x -e "${GV_TEST_WORK_DIR}/broken.map:" -e '  (check failed)' -c <<< "${stderr}"
	assert_output "2"
}

@test "anonymize_fixture: rejects invalid mappings, missing mappings and existing directories" {
	local LC_MAP
	write_ip_archive
	## Default: next to the archive
	LC_MAP="${GV_ARCHIVE%.tar.gz}.map"

	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_failure 1
	assert_equal "${stderr}" "Mapping file not found: ${LC_MAP} (create a proposal with -g)"

	printf '%s\n' 'iphost=host01' 'IPHOST=other' 'bad value=x' > "${LC_MAP}"
	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_failure 1
	assert_equal "${stderr}" "${LC_MAP}:2: duplicate original IPHOST
${LC_MAP}:3: expected <original>=<replacement> (letters, digits, _ . @ -)"
	assert [ ! -e "${GV_TEST_WORK_DIR}/anonymized" ]

	printf '%s\n' 'iphost=host01' > "${LC_MAP}"
	mkdir -p "${GV_TEST_WORK_DIR}/anonymized/ipscen"
	run_tool "${GC_ANONYMIZE_SCRIPT}" -a "${GV_ARCHIVE}" -m "${LC_MAP}" -o "${GV_TEST_WORK_DIR}/anonymized"
	assert_failure 1
	assert_equal "${stderr}" "Output directory already exists: ${GV_TEST_WORK_DIR}/anonymized/ipscen"
}
