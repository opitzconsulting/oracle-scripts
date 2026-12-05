#!/usr/bin/env bash
################################################################################
# Convert a BASE64 encoded scenario archive (<name>.base64, written by
# "collect_fixture.sh -b") back into <name>.tar.gz in the same directory.
#
# Usage: decode_fixture.sh <file>.base64
#
# Carriage returns, blanks and tabs (e.g. from pasting on Windows) are
# ignored. An existing <name>.tar.gz is not overwritten. The decoded data is
# checked with gzip before the archive is written, so no damaged archive is
# created. Afterwards anonymize the archive with anonymize_fixture.sh.
################################################################################

set -o pipefail

## BASE64 content of the input file without whitespace except newlines
function print_cleaned_input() {
	tr -d ' \t\r' < "${GC_INPUT_FILE}"
}

if [[ "${#}" -ne 1 || "${1}" != *.base64 ]]
then
	echo "Usage: ${0##*/} <file>.base64" 1>&2
	exit 1
fi
GC_INPUT_FILE="${1}"
GC_OUTPUT_FILE="${GC_INPUT_FILE%.base64}.tar.gz"

for GV_COMMAND in base64 gzip tr
do
	if ! command -v "${GV_COMMAND}" >/dev/null 2>&1
	then
		echo "Command not found: ${GV_COMMAND}" 1>&2
		exit 1
	fi
done
if [[ ! -f "${GC_INPUT_FILE}" ]]
then
	echo "File not found: ${GC_INPUT_FILE}" 1>&2
	exit 1
fi
if [[ -e "${GC_OUTPUT_FILE}" ]]
then
	echo "Archive already exists, not overwritten: ${GC_OUTPUT_FILE}" 1>&2
	exit 1
fi
if ! print_cleaned_input | base64 -d 2>/dev/null | gzip -t 2>/dev/null
then
	echo "No valid BASE64 encoded gzip data (incomplete copy?): ${GC_INPUT_FILE}" 1>&2
	exit 1
fi
if ! print_cleaned_input | base64 -d > "${GC_OUTPUT_FILE}"
then
	echo "Writing the archive failed: ${GC_OUTPUT_FILE}" 1>&2
	exit 1
fi
echo "Done: ${GC_OUTPUT_FILE}"
