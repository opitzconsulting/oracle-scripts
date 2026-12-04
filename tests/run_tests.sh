#!/usr/bin/env bash
################################################################################
# Run the ocenv test suite
#
# 1. shellcheck on the host (ocenv and test code)
# 2. bats test suite in Docker containers (Oracle Linux 8 = bash 4.4 and
#    Oracle Linux 9 = bash 5.1)
#
# Usage: tests/run_tests.sh [-i <image>]... [-f <regex>] [-s | -b]
#   -i <image>  base image (repeatable), default: oraclelinux:8 oraclelinux:9
#   -f <regex>  run only tests whose name matches the regex (bats --filter)
#   -s          skip shellcheck
#   -b          skip bats (shellcheck only)
#
# Exit code: 0 if all checks passed, 1 otherwise
################################################################################

# shellcheck disable=SC2164
GC_SCRIPTBASE_DIR="$(cd "$(dirname "$0")"; pwd -P)"
GC_REPO_DIR="$(dirname "${GC_SCRIPTBASE_DIR}")"
GC_IMAGE_PREFIX="ocenv-test"

GV_BASE_IMAGES=()
GV_FILTER=""
GV_SKIP_SHELLCHECK="FALSE"
GV_SKIP_BATS="FALSE"
GV_FAILED_STEPS=()

function print_usage() {
	sed -n '9,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

function run_shellcheck() {
	local LV_FILES=()
	if ! command -v shellcheck >/dev/null 2>&1
	then
		echo "shellcheck not found, skipping" 1>&2
		GV_FAILED_STEPS+=("shellcheck (not installed)")
		return
	fi
	echo "=== shellcheck"
	LV_FILES=(
		ocenv
		tests/run_tests.sh
		tests/collect_fixture.sh
		tests/anonymize_fixture.sh
		tests/encode_collect_tools.sh
		tests/decode_fixture.sh
		tests/smoke/ocenv_smoke.sh
		tests/helpers/common.bash
		tests/stubs/bin/ps
		tests/stubs/bin/stat
		tests/stubs/bin/sg
		tests/stubs/bin/getent
		tests/stubs/bin/id
		tests/stubs/home/sqlplus
		tests/stubs/home/crsctl
		tests/stubs/bkup_api/bkup_api
	)
	LV_FILES+=(tests/*.bats)
	if shellcheck -x "${LV_FILES[@]}"
	then
		echo "shellcheck: OK"
	else
		GV_FAILED_STEPS+=("shellcheck")
	fi
}

function run_bats_in_image() {
	local LC_BASE_IMAGE="${1}"
	local LC_TAG="${GC_IMAGE_PREFIX}:${LC_BASE_IMAGE//[:\/]/-}"
	local LV_BATS_ARGS=()
	echo "=== bats on ${LC_BASE_IMAGE}"
	if ! docker build --quiet --build-arg "BASE_IMAGE=${LC_BASE_IMAGE}" \
			 -f tests/docker/Dockerfile -t "${LC_TAG}" . >/dev/null
	then
		GV_FAILED_STEPS+=("docker build ${LC_BASE_IMAGE}")
		return
	fi
	if [[ -n "${GV_FILTER}" ]]
	then
		LV_BATS_ARGS=(--filter "${GV_FILTER}")
	fi
	## MSYS_NO_PATHCONV: prevent Git Bash on Windows from converting /src/...
	if ! MSYS_NO_PATHCONV=1 docker run --rm "${LC_TAG}" "${LV_BATS_ARGS[@]}" /src/tests
	then
		GV_FAILED_STEPS+=("bats ${LC_BASE_IMAGE}")
	fi
}

while getopts ":i:f:sbh" GV_OPTION
do
	case "${GV_OPTION}" in
		i) GV_BASE_IMAGES+=("${OPTARG}") ;;
		f) GV_FILTER="${OPTARG}" ;;
		s) GV_SKIP_SHELLCHECK="TRUE" ;;
		b) GV_SKIP_BATS="TRUE" ;;
		h) print_usage; exit 0 ;;
		*) print_usage 1>&2; exit 1 ;;
	esac
done
if [[ "${GV_SKIP_SHELLCHECK}" == "TRUE" && "${GV_SKIP_BATS}" == "TRUE" ]]
then
	echo "Options -s and -b exclude each other, nothing to run" 1>&2
	exit 1
fi
if [[ "${#GV_BASE_IMAGES[@]}" -eq 0 ]]
then
	GV_BASE_IMAGES=(oraclelinux:8 oraclelinux:9)
fi

cd "${GC_REPO_DIR}" || exit 1

if [[ "${GV_SKIP_SHELLCHECK}" != "TRUE" ]]
then
	run_shellcheck
fi
if [[ "${GV_SKIP_BATS}" != "TRUE" ]]
then
	for GV_BASE_IMAGE in "${GV_BASE_IMAGES[@]}"
	do
		run_bats_in_image "${GV_BASE_IMAGE}"
	done
fi

echo
if [[ "${#GV_FAILED_STEPS[@]}" -gt 0 ]]
then
	printf "FAILED: %s\n" "${GV_FAILED_STEPS[@]}"
	exit 1
fi
echo "All checks passed."
