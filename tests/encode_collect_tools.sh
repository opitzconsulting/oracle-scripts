#!/usr/bin/env bash
################################################################################
# Print ocenv and tests/collect_fixture.sh as BASE64 encoded .tar.gz on stdout,
# to transfer them to a server that only accepts text via the clipboard.
#
# Usage: encode_collect_tools.sh
#
# The output has lines of 64 characters, so it can be pasted in several parts.
# On the server, paste all parts into one file (e.g. with "cat > tools.base64"
# and Ctrl-D), then unpack it into the current directory:
#   Linux: base64 -d tools.base64 | gzip -dc | tar -xf -
#   AIX:   openssl base64 -d -in tools.base64 | gzip -dc | tar -xf -
# Then collect the scenario with: bash collect_fixture.sh -e ./ocenv -s -b
################################################################################

set -o pipefail

# shellcheck disable=SC2164 # standard snippet, pwd -P still runs if cd fails
GC_SCRIPTBASE_DIR="$(cd "$(dirname "$0")"; pwd -P)"
GC_REPO_DIR="$(dirname "${GC_SCRIPTBASE_DIR}")"

for GV_COMMAND in tar gzip base64
do
	if ! command -v "${GV_COMMAND}" >/dev/null 2>&1
	then
		echo "Command not found: ${GV_COMMAND}" 1>&2
		exit 1
	fi
done
for GV_FILE in "${GC_REPO_DIR}/ocenv" "${GC_SCRIPTBASE_DIR}/collect_fixture.sh"
do
	if [[ ! -f "${GV_FILE}" ]]
	then
		echo "File not found: ${GV_FILE}" 1>&2
		exit 1
	fi
	## A checkout with CRLF line endings would break the scripts on the server
	if grep -q $'\r' "${GV_FILE}"
	then
		echo "File contains CRLF line endings: ${GV_FILE}" 1>&2
		exit 1
	fi
done

## Both files at the top level of the archive
tar -cf - -C "${GC_REPO_DIR}" ocenv -C "${GC_SCRIPTBASE_DIR}" collect_fixture.sh \
	| gzip -9 \
	| base64 -w 64
