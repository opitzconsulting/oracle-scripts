#!/usr/bin/env bats
################################################################################
# Reference test: for every scenario with "expected/list_env.txt" the
# environment list printed while sourcing ocenv (with TTY) must match, and
# GV_ALIAS_LIST must not contain duplicates (e.g. lower case SIDs).
#
# The reference files of real servers are created by tests/collect_fixture.sh.
################################################################################

load helpers/common

## Driver line: duplicate aliases as "#DUPLICATE_ALIAS <name>". Lines starting
## with "#" are removed by normalize_listing, so the listing is not affected.
# shellcheck disable=SC2016 # expanded by the ocenv driver
GC_PRINT_DUPLICATE_ALIASES='printf "#DUPLICATE_ALIAS %s\n" "${GV_ALIAS_LIST[@]}" | sort | uniq -d'

@test "scenarios: environment list matches expected/list_env.txt, no duplicate aliases" {
	local LV_SCENARIO_DIR LV_NAME LV_DIFF LV_DUPLICATES
	local -a LV_CHECKED=() LV_FAILED=()
	for LV_SCENARIO_DIR in "${GC_TEST_SCENARIO_BASE_DIR}"/*/
	do
		LV_SCENARIO_DIR="${LV_SCENARIO_DIR%/}"
		[[ -f "${LV_SCENARIO_DIR}/expected/list_env.txt" ]] || continue
		LV_NAME="${LV_SCENARIO_DIR##*/}"
		LV_CHECKED+=("${LV_NAME}")

		setup_ocenv_test "${BATS_TEST_TMPDIR}/${LV_NAME}"
		load_scenario "${LV_NAME}"
		ocenv_run tty "${GC_PRINT_DUPLICATE_ALIASES}"
		if [[ "${status}" -ne 0 || -n "${stderr}" ]]
		then
			LV_FAILED+=("${LV_NAME}")
			echo "### ${LV_NAME}: status ${status}, stderr: ${stderr}"
			continue
		fi
		LV_DUPLICATES="$(sed -n 's/^#DUPLICATE_ALIAS //p' <<< "${output}")"
		if [[ -n "${LV_DUPLICATES}" ]]
		then
			LV_FAILED+=("${LV_NAME}")
			printf '### %s: duplicate aliases in GV_ALIAS_LIST: %s\n' "${LV_NAME}" "${LV_DUPLICATES//$'\n'/ }"
			continue
		fi
		if ! LV_DIFF="$(diff -u --label "expected/list_env.txt" --label "actual" \
			"${LV_SCENARIO_DIR}/expected/list_env.txt" <(normalize_listing <<< "${output}"))"
		then
			LV_FAILED+=("${LV_NAME}")
			printf '### %s\n%s\n' "${LV_NAME}" "${LV_DIFF}"
		fi
	done

	if [[ "${#LV_CHECKED[@]}" -eq 0 ]]
	then
		skip "no scenario with expected/list_env.txt"
	fi
	if [[ "${#LV_FAILED[@]}" -gt 0 ]]
	then
		fail "Environment list differs for: ${LV_FAILED[*]} (checked: ${LV_CHECKED[*]})"
	fi
}
