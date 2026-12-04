#!/usr/bin/env bats
################################################################################
# Reference test: for every scenario with "expected/list_env.txt" the
# environment list printed while sourcing ocenv (with TTY) must match.
#
# The reference files of real servers are created by tests/collect_fixture.sh.
################################################################################

load helpers/common

@test "scenarios: environment list matches expected/list_env.txt" {
	local LV_SCENARIO_DIR LV_NAME LV_DIFF
	local -a LV_CHECKED=() LV_FAILED=()
	for LV_SCENARIO_DIR in "${GC_TEST_SCENARIO_BASE_DIR}"/*/
	do
		LV_SCENARIO_DIR="${LV_SCENARIO_DIR%/}"
		[[ -f "${LV_SCENARIO_DIR}/expected/list_env.txt" ]] || continue
		LV_NAME="${LV_SCENARIO_DIR##*/}"
		LV_CHECKED+=("${LV_NAME}")

		setup_ocenv_test "${BATS_TEST_TMPDIR}/${LV_NAME}"
		load_scenario "${LV_NAME}"
		ocenv_run tty
		if [[ "${status}" -ne 0 || -n "${stderr}" ]]
		then
			LV_FAILED+=("${LV_NAME}")
			echo "### ${LV_NAME}: status ${status}, stderr: ${stderr}"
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
