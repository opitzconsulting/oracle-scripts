#!/usr/bin/env bash
################################################################################
# Run the ocenv test suite
#
# 1. shellcheck on the host (ocenv and test code)
# 2. bats test suite in Docker containers (Oracle Linux 8 = bash 4.4,
#    Oracle Linux 9 = bash 5.1, Oracle Linux 8 with ocenv sourced by bash 3.2)
#
# Usage: tests/run_tests.sh [-i <image>[+bash<x.y.z>]]... [-f <regex>] [-s | -b] [-v]
#   -i <image>  base image (repeatable), "+bash<x.y.z>": ocenv is sourced by
#               a Bash of that version built from source, default:
#               oraclelinux:8 oraclelinux:9 oraclelinux:8+bash3.2.51
#   -f <regex>  run only tests whose name matches the regex (bats --filter)
#   -s          skip shellcheck
#   -b          skip bats (shellcheck only)
#   -v          show the output of the image builds (docker build)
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
GV_VERBOSE="FALSE"
GV_FAILED_STEPS=()

function print_usage() {
	sed -n '9,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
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

################################################################################
# Build the test image and run bats in it.
# Parameter 1: "<base image>" or "<base image>+bash<x.y.z>"
################################################################################
function run_bats_in_image() {
	local LC_IMAGE_SPEC="${1}"
	local LC_BASE_IMAGE="${LC_IMAGE_SPEC%%+*}"
	local LC_TAG="${GC_IMAGE_PREFIX}:${LC_IMAGE_SPEC//[:\/+]/-}"
	local LV_TEST_BASH=""
	local LV_BATS_ARGS=()
	local LV_BUILD_ARGS=()
	local LV_BUILD_RC=0
	if [[ "${LC_IMAGE_SPEC}" == *+* ]]
	then
		LV_TEST_BASH="${LC_IMAGE_SPEC#*+}"
		if [[ ! "${LV_TEST_BASH}" =~ ^bash[0-9]+\.[0-9]+\.[0-9]+$ ]]
		then
			echo "Invalid image \"${LC_IMAGE_SPEC}\", expected <image>+bash<x.y.z>" 1>&2
			GV_FAILED_STEPS+=("image ${LC_IMAGE_SPEC}")
			return
		fi
		LV_TEST_BASH="${LV_TEST_BASH#bash}"
	fi
	echo "=== bats on ${LC_IMAGE_SPEC}"
	LV_BUILD_ARGS=(--build-arg "BASE_IMAGE=${LC_BASE_IMAGE}"
		--build-arg "OCENV_TEST_BASH=${LV_TEST_BASH}"
		-f tests/docker/Dockerfile -t "${LC_TAG}" .)
	if [[ "${GV_VERBOSE}" == "TRUE" ]]
	then
		docker build --progress=plain "${LV_BUILD_ARGS[@]}" || LV_BUILD_RC=$?
	else
		docker build --quiet "${LV_BUILD_ARGS[@]}" >/dev/null || LV_BUILD_RC=$?
	fi
	if [[ "${LV_BUILD_RC}" -ne 0 ]]
	then
		GV_FAILED_STEPS+=("docker build ${LC_IMAGE_SPEC}")
		return
	fi
	if [[ -n "${GV_FILTER}" ]]
	then
		LV_BATS_ARGS=(--filter "${GV_FILTER}")
	fi
	## MSYS_NO_PATHCONV: prevent Git Bash on Windows from converting /src/...
	if ! MSYS_NO_PATHCONV=1 docker run --rm "${LC_TAG}" "${LV_BATS_ARGS[@]}" /src/tests
	then
		GV_FAILED_STEPS+=("bats ${LC_IMAGE_SPEC}")
	fi
}

while getopts ":i:f:sbvh" GV_OPTION
do
	case "${GV_OPTION}" in
		i) GV_BASE_IMAGES+=("${OPTARG}") ;;
		f) GV_FILTER="${OPTARG}" ;;
		s) GV_SKIP_SHELLCHECK="TRUE" ;;
		b) GV_SKIP_BATS="TRUE" ;;
		v) GV_VERBOSE="TRUE" ;;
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
	GV_BASE_IMAGES=(oraclelinux:8 oraclelinux:9 oraclelinux:8+bash3.2.51)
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
