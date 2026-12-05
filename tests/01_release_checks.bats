#!/usr/bin/env bats
################################################################################
# Static checks of ocenv and its changelog
################################################################################

# shellcheck disable=SC2016 # "$" in single quotes is part of grep patterns

load helpers/common

## Search the non-comment lines of ocenv, parameters are passed to grep.
## Output: "<line number>:<line>" of all matches
grep_code_lines() {
	grep -n -v -E '^[[:space:]]*#' "${GC_TEST_OCENV_FILE}" | grep "$@"
}

@test "release: shebang in line 1 is unchanged (used by update_ocenv)" {
	run head -n 1 "${GC_TEST_OCENV_FILE}"
	assert_output "#!/usr/bin/env bash"
}

## Parsed by the Bash that sources ocenv in the tests (e.g. Bash 3.2), so
## functions that no test executes are checked as well
@test "release: ocenv has valid bash syntax" {
	run "${GC_OCENV_TEST_BASH:-bash}" -n "${GC_TEST_OCENV_FILE}"
	assert_success
	assert_output ""
}

@test "bash 3.2: no Bash 4 features (case modification, associative arrays, ...)" {
	run grep_code_lines -E \
		-e '\$\{!?[[:alnum:]_@*]+(\[[^]]*\])?(\^|,)' \
		-e '(declare|typeset|local)[[:space:]]+-[[:alpha:]]*[Alungc]' \
		-e '(^|[^[:alnum:]_])(mapfile|readarray|coproc)([^[:alnum:]_]|$)' \
		-e '&>>|\|&|;;&|;&' \
		-e '\[\[[[:space:]]+-v[[:space:]]' \
		-e 'wait[[:space:]]+(-[[:alpha:]]+[[:space:]]+)*-[[:alpha:]]*n' \
		-e 'read[[:space:]]+(-[[:alpha:]]+[[:space:]]+)*-[[:alpha:]]*[Ni]([[:space:]]|$)'
	assert_output ""
}

@test "release: ocenv has Unix line endings" {
	run grep -c $'\r' "${GC_TEST_OCENV_FILE}"
	assert_output "0"
}

@test "release: GV_OCENV_VERSION has the format YYYY-MM-DD" {
	run get_ocenv_assignment GV_OCENV_VERSION
	assert_output --regexp '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
}

@test "release: GV_OCENV_BUILD is \"release\" or \"interim YYYY-MM-DD\"" {
	run get_ocenv_assignment GV_OCENV_BUILD
	assert_output --regexp '^(release|interim [0-9]{4}-[0-9]{2}-[0-9]{2})$'
}

@test "release: interim build date is not older than GV_OCENV_VERSION" {
	local LC_VERSION LC_BUILD
	LC_VERSION="$(get_ocenv_assignment GV_OCENV_VERSION)"
	LC_BUILD="$(get_ocenv_assignment GV_OCENV_BUILD)"
	if [[ "${LC_BUILD}" == "release" ]]
	then
		skip "release build"
	fi
	if [[ "${LC_BUILD#interim }" < "${LC_VERSION}" ]]
	then
		fail "Build date \"${LC_BUILD#interim }\" is older than version \"${LC_VERSION}\""
	fi
}

@test "release: first changelog section matches the build state" {
	local LC_VERSION LC_BUILD
	LC_VERSION="$(get_ocenv_assignment GV_OCENV_VERSION)"
	LC_BUILD="$(get_ocenv_assignment GV_OCENV_BUILD)"
	run grep -m 1 '^## ' "${GC_TEST_CHANGELOG_FILE}"
	if [[ "${LC_BUILD}" == "release" ]]
	then
		assert_output "## ${LC_VERSION}"
	else
		assert_output "## Unreleased"
	fi
}

@test "release: changelog of a release has no Unreleased section" {
	if [[ "$(get_ocenv_assignment GV_OCENV_BUILD)" != "release" ]]
	then
		skip "interim build"
	fi
	run grep -n '^## Unreleased' "${GC_TEST_CHANGELOG_FILE}"
	assert_failure
}

@test "release: shellcheck reports no findings" {
	if ! command -v shellcheck >/dev/null 2>&1
	then
		skip "shellcheck not installed (checked by tests/run_tests.sh on the host)"
	fi
	run shellcheck "${GC_TEST_OCENV_FILE}"
	assert_success
}

@test "aix: no \"sed -i\"" {
	run grep_code_lines -E 'sed[[:space:]]+(-[[:alnum:]]+[[:space:]]+)*-i'
	assert_output ""
}

@test "aix: no pgrep" {
	run grep_code_lines -w pgrep
	assert_output ""
}

@test "aix: \"readlink -f\" only in GC_CMD_READLINK" {
	run grep_code_lines 'readlink -f'
	assert_equal "${#lines[@]}" 1
	assert_output --partial 'GC_CMD_READLINK="readlink -f"'
}

@test "aix: \"stat\" is only called in mystat" {
	run grep_code_lines -E '(^|[^[:alnum:]_])i?stat[[:space:]]+[-"$]'
	assert_equal "${#lines[@]}" 2
	assert_line --partial 'istat "${LV_TARGET}"'
	assert_line --partial 'stat -c "%U" "${LV_TARGET}"'
}

@test "gi: crsctl stat res is not called with -w (ignored together with -n)" {
	run grep_code_lines -E 'crsctl[[:space:]]+stat(us)?[[:space:]]+res.*[[:space:]]-w([[:space:]]|$)'
	assert_output ""
}
