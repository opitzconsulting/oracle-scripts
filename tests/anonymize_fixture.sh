#!/usr/bin/env bash
################################################################################
# Anonymize a test scenario that was collected with collect_fixture.sh.
#
# The archive is read directly, its original data is not written to disk.
# Anonymizing takes two steps:
#
# 1. Write a mapping proposal with the names found in the archive:
#      anonymize_fixture.sh -g -a <archive> [-m <mapping file>]
#    Review the file: remove lines that must not be replaced, add missing
#    values and adapt the replacements.
#    If the mapping file exists, only the values that are not covered by it
#    yet are appended. Existing lines are kept, new replacements do not
#    reuse existing ones. This allows one mapping for several archives,
#    e.g. all nodes of a RAC.
# 2. Apply the mapping and write the anonymized scenario:
#      anonymize_fixture.sh -a <archive> [-m <mapping file>] [-n <name>]
#                           [-o <base dir>]
#
# Usage: anonymize_fixture.sh [-g] -a <archive> [-m <map>] [-n <name>]
#                             [-o <base dir>]
#   -a <archive>   <name>.tar.gz created by collect_fixture.sh
#   -g             only write the mapping proposal (extends an existing
#                  mapping file)
#   -m <map>       mapping file (default: <archive> with .map instead of
#                  .tar.gz)
#   -n <name>      scenario name (default: anonymized directory name in the
#                  archive)
#   -o <base dir>  directory for the scenario (default: fixtures/scenarios
#                  next to this script); with -g the proposed host names
#                  (host01, host02, ...) skip scenarios that exist there,
#                  because the anonymized host becomes the scenario name
#
# Other mapping files (*.map) in the directory of the mapping file belong to
# other scenarios: with -g their replacements are not proposed as host
# names, and their originals must not remain in the anonymized scenario
# (all nodes of a RAC need one mapping).
#
# Mapping file: one "<original>=<replacement>" per line, "#" starts a
# comment. Originals are found regardless of case and also within longer
# words (ORCL in ORCL1). The longest original wins, replaced text is not
# replaced again. Each occurrence keeps its case: an upper or lower case
# occurrence gets the replacement in upper or lower case, any other
# occurrence the replacement as written. For an IPv4 address the
# hexadecimal form contained in GUIDs (e.g. in PDB service names) is
# replaced as well. In expected/list_env.txt the columns stay aligned.
#
# Afterwards the scenario is checked for remaining originals of all mapping
# files in that directory (exit code 2) and for names and public IP addresses that are not in the mapping
# (warning).
#
# The mapping file contains the original names. Never add it or the archive
# to the repository.
################################################################################

set -o pipefail

# shellcheck disable=SC2164 # standard snippet, pwd -P still runs if cd fails
GC_SCRIPTBASE_DIR="$(cd "$(dirname "$0")"; pwd -P)"
## Separates the files in a stream: <marker><relative path>
GC_MARKER="$(printf '\001')FILE$(printf '\001')"

GV_ARCHIVE=""
GV_MAP_FILE=""
GV_SCENARIO_NAME=""
GV_BASE_DIR="${GC_SCRIPTBASE_DIR}/fixtures/scenarios"
GV_GENERATE="FALSE"
GV_TOP_DIR=""
GV_MEMBERS=()
GV_OTHER_MAP_FILES=()
GV_EXIT_CODE=0

function print_usage() {
	## Complete header comment between the first two "####" lines
	awk '/^#####/ { v_count++; if (v_count == 2) { exit }; next }
		v_count == 1 { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"
}

function exit_with_error() {
	echo "${1}" 1>&2
	exit 1
}

################################################################################
# awk programs
################################################################################

## Functions used by all programs
function print_awk_common() {
	cat <<-'EOF'
	BEGIN {
		gc_ip_regex = "^[0-9]{1,3}(\\.[0-9]{1,3}){3}$"
		gc_name_regex = "^[A-Za-z0-9_.@-]+$"
		## Words that may remain next to replaced names (ORCL_XDB, LISTENER_ORCL)
		split("xdb listener lsnr scan vip", a_tmp, " ")
		for (v_i in a_tmp) { gc_generic_word[a_tmp[v_i]] = 1 }
	}

	## Public IPv4 address: not private, loopback, link local, shared,
	## multicast, reserved or documentation range
	function is_public_ip(v_ip,   a_octet, v_i) {
		if (split(v_ip, a_octet, ".") != 4) { return 0 }
		for (v_i = 1; v_i <= 4; v_i++) {
			a_octet[v_i] += 0
			if (a_octet[v_i] > 255) { return 0 }
		}
		if (a_octet[1] == 0 || a_octet[1] == 10 || a_octet[1] == 127 || a_octet[1] >= 224) { return 0 }
		if (a_octet[1] == 172 && a_octet[2] >= 16 && a_octet[2] <= 31) { return 0 }
		if (a_octet[1] == 192 && a_octet[2] == 168) { return 0 }
		if (a_octet[1] == 169 && a_octet[2] == 254) { return 0 }
		if (a_octet[1] == 100 && a_octet[2] >= 64 && a_octet[2] <= 127) { return 0 }
		if (a_octet[1] == 192 && a_octet[2] == 0 && a_octet[3] == 2) { return 0 }
		if (a_octet[1] == 198 && a_octet[2] == 51 && a_octet[3] == 100) { return 0 }
		if (a_octet[1] == 203 && a_octet[2] == 0 && a_octet[3] == 113) { return 0 }
		return 1
	}

	## Replace every occurrence of v_find in v_text by a blank
	function blank_out(v_text, v_find,   v_pos, v_result) {
		v_result = ""
		while ((v_pos = index(v_text, v_find)) > 0) {
			v_result = v_result substr(v_text, 1, v_pos - 1) " "
			v_text = substr(v_text, v_pos + length(v_find))
		}
		return v_result v_text
	}

	## A value is covered if it only consists of other values (lower case,
	## longest first in a_keys), digits, separators and generic words,
	## e.g. ORCL1 or LISTENER_ORCL with the value ORCL.
	function is_covered(v_value, a_keys, v_count,   v_rest, v_i, v_removed, a_token, v_tokens) {
		v_rest = tolower(v_value)
		v_removed = 0
		for (v_i = 1; v_i <= v_count; v_i++) {
			if (a_keys[v_i] == tolower(v_value) || index(v_rest, a_keys[v_i]) == 0) { continue }
			v_rest = blank_out(v_rest, a_keys[v_i])
			v_removed = 1
		}
		if (!v_removed) { return 0 }
		v_tokens = split(v_rest, a_token, /[^a-z]+/)
		for (v_i = 1; v_i <= v_tokens; v_i++) {
			if (a_token[v_i] != "" && !(a_token[v_i] in gc_generic_word)) { return 0 }
		}
		return 1
	}

	function shell_quote(v_text) {
		gsub(/'/, "'\\''", v_text)
		return "'" v_text "'"
	}

	function c_string(v_text,   v_pos) {
		v_pos = index(v_text, "\0")
		return v_pos ? substr(v_text, 1, v_pos - 1) : v_text
	}

	function octal_value(v_text,   v_i, v_value) {
		v_text = c_string(v_text)
		gsub(/[^0-7]/, "", v_text)
		v_value = 0
		for (v_i = 1; v_i <= length(v_text); v_i++) { v_value = v_value * 8 + substr(v_text, v_i, 1) }
		return v_value
	}

	## Read a gzip compressed tar archive (GNU, ustar or pax format) into
	## ga_tar_type, ga_tar_name and ga_tar_data [1..gv_tar_count]. Parsing it
	## here avoids a tar process per file, which is slow on Windows.
	function read_tar(v_archive,   v_command, v_data, v_saved_rs, v_rc, v_offset, v_header, v_name, v_size,
		v_type, v_prefix, v_content, v_long_name, a_match) {
		v_command = "gzip -dc " shell_quote(v_archive) " 2>/dev/null"
		v_saved_rs = RS
		RS = "^$"
		v_data = ""
		v_rc = (v_command | getline v_data)
		RS = v_saved_rs
		if (v_rc < 0 || close(v_command) != 0 || length(v_data) < 512) { return 0 }

		gv_tar_count = 0
		v_offset = 0
		v_long_name = ""
		while (v_offset + 512 <= length(v_data)) {
			v_header = substr(v_data, v_offset + 1, 512)
			if (substr(v_header, 1, 1) == "\0") { break }
			v_name = c_string(substr(v_header, 1, 100))
			v_size = octal_value(substr(v_header, 125, 12))
			v_type = substr(v_header, 157, 1)
			v_prefix = (substr(v_header, 258, 6) == "ustar\0") ? c_string(substr(v_header, 346, 155)) : ""
			v_content = substr(v_data, v_offset + 513, v_size)
			v_offset += 512 + int((v_size + 511) / 512) * 512
			if (v_type == "L") {
				v_long_name = c_string(v_content)
				continue
			}
			if (v_type == "x") {
				if (match(v_content, /(^|\n)[0-9]+ path=([^\n]*)/, a_match)) { v_long_name = a_match[2] }
				continue
			}
			if (v_type == "g") { continue }
			if (v_long_name != "") {
				v_name = v_long_name
				v_long_name = ""
			} else if (v_prefix != "") {
				v_name = v_prefix "/" v_name
			}
			gv_tar_count++
			ga_tar_type[gv_tar_count] = (v_type == "\0") ? "0" : v_type
			ga_tar_name[gv_tar_count] = v_name
			ga_tar_data[gv_tar_count] = v_content
		}
		return 1
	}

	## Indexes 1..v_count of a_value in a_order, longest value first
	function sort_by_length(a_value, v_count, a_order,   v_i, v_j, v_current) {
		for (v_i = 1; v_i <= v_count; v_i++) { a_order[v_i] = v_i }
		for (v_i = 2; v_i <= v_count; v_i++) {
			v_current = a_order[v_i]
			for (v_j = v_i - 1; v_j >= 1 && length(a_value[a_order[v_j]]) < length(a_value[v_current]); v_j--) {
				a_order[v_j + 1] = a_order[v_j]
			}
			a_order[v_j + 1] = v_current
		}
	}
	EOF
}

## Find names in a file stream; prints "<category>\t<value>\t<file>"
function print_awk_extract() {
	cat <<-'EOF'
	BEGIN {
		split("root oracle grid", a_tmp, " ")
		for (v_i in a_tmp) { gc_standard_user[a_tmp[v_i]] = 1 }
		split("root oinstall dba oper asmadmin asmdba asmoper backupdba dgdba kmdba racdba dbaoper", a_tmp, " ")
		for (v_i in a_tmp) { gc_standard_group[a_tmp[v_i]] = 1 }
	}

	function add_candidate(v_category, v_value) {
		if (v_value == "" || v_value ~ /^[+-]/ || v_value ~ /[%$*]/) { return }
		if (v_category == "user" && v_value in gc_standard_user) { return }
		if (v_category == "group" && v_value in gc_standard_group) { return }
		if (v_category == "listener" && toupper(v_value) ~ /^(LISTENER|LISTENER_SCAN[0-9]+|ASMNET[0-9]+LSNR_ASM|MGMTLSNR)$/) {
			return
		}
		printf("%s\t%s\t%s\n", v_category, v_value, gv_file)
	}

	function add_domain(v_value,   v_lower) {
		v_lower = tolower(v_value)
		if (v_lower !~ /\./ || v_lower ~ /^[0-9.]+$/ || v_lower ~ /(^|\.)oracle\.com$/ \
			|| v_lower ~ /(^|\.)(localdomain|example\.(com|org|net))$/) {
			return
		}
		add_candidate("domain", v_value)
	}

	## Name with optional domain (host.example.com)
	function add_fqdn(v_category, v_value,   v_pos) {
		v_pos = index(v_value, ".")
		if (v_pos == 0) {
			add_candidate(v_category, v_value)
			return
		}
		add_candidate(v_category, substr(v_value, 1, v_pos - 1))
		add_domain(substr(v_value, v_pos + 1))
	}

	## Public IP addresses; version numbers, kernel releases and paths
	## (19.0.0.0, 6.1.2.3-generic, /u01/app/19.0.0.0) are skipped
	function scan_ips(v_line,   v_rest, v_ip, v_before, v_after) {
		if (tolower(v_line) ~ /version|compatible|_ver/) { return }
		v_rest = v_line
		while (match(v_rest, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/)) {
			v_ip = substr(v_rest, RSTART, RLENGTH)
			v_before = substr(v_rest, RSTART - 1, 1)
			v_after = substr(v_rest, RSTART + RLENGTH, 1)
			if (v_before !~ /[A-Za-z0-9_.\/-]/ && v_after !~ /[A-Za-z0-9_.\/-]/ && is_public_ip(v_ip)) {
				add_candidate("ip", v_ip)
			}
			v_rest = substr(v_rest, RSTART + RLENGTH)
		}
	}

	function parse_crsctl_line(v_line,   v_pos, v_key, v_value, a_match, a_part, v_count, v_i) {
		v_pos = index(v_line, "=")
		if (v_pos == 0) { return }
		v_key = substr(v_line, 1, v_pos - 1)
		v_value = substr(v_line, v_pos + 1)
		if (match(v_key, /@SERVERNAME\(([^)]+)\)/, a_match)) { add_candidate("host", a_match[1]) }
		sub(/@.*/, "", v_key)
		if (v_value == "") { return }
		if (v_key == "HOSTING_MEMBERS" || v_key == "GEN_RUNNING_NODE" || v_key == "LAST_SERVER") {
			v_count = split(v_value, a_part, /[ ,]+/)
			for (v_i = 1; v_i <= v_count; v_i++) { add_candidate("host", a_part[v_i]) }
		} else if (v_key == "USR_ORA_DOMAIN") {
			add_domain(v_value)
		} else if (v_key == "USR_ORA_VIP" || v_key == "SCAN_NAME") {
			if (v_value !~ /^[0-9.]+$/) { add_fqdn("host", v_value) }
		} else if (v_key == "USR_ORA_DB_NAME" || v_key == "DB_NAME") {
			add_candidate("db", v_value)
		} else if (v_key == "DB_UNIQUE_NAME") {
			add_candidate("dbunique", v_value)
		} else if (v_key == "GEN_USR_ORA_INST_NAME" || v_key == "USR_ORA_INST_NAME") {
			add_candidate("sid", v_value)
		} else if (v_key == "PLUGGABLE_DATABASE") {
			add_candidate("pdb", v_value)
		} else if (v_key == "SERVICE_NAME" || v_key == "GEN_SERVICE_NAME") {
			v_count = split(v_value, a_part, /[ ,]+/)
			for (v_i = 1; v_i <= v_count; v_i++) { add_fqdn("service", a_part[v_i]) }
		} else if (v_key ~ /ACL$/) {
			v_count = split(v_value, a_part, ",")
			for (v_i = 1; v_i <= v_count; v_i++) {
				if (match(a_part[v_i], /^(owner|user|group|pgrp):([^:]+):/, a_match)) {
					add_candidate(a_match[1] ~ /^(group|pgrp)$/ ? "group" : "user", a_match[2])
				}
			}
		}
	}

	function parse_listener_line(v_line,   a_match, v_name, v_pos) {
		if (match(v_line, /^Service "([^"]+)"/, a_match)) {
			v_name = a_match[1]
			v_pos = index(v_name, ".")
			## Service names of PDBs consist of the GUID and the domain
			if (v_name ~ /^[0-9a-fA-F]{32}(\.|$)/) {
				if (v_pos > 0) { add_domain(substr(v_name, v_pos + 1)) }
			} else {
				add_fqdn("service", v_name)
			}
		}
		if (match(v_line, /^ *Instance "([^"]+)"/, a_match)) { add_candidate("sid", a_match[1]) }
		if (match(v_line, /\(HOST=([^)]+)\)/, a_match) && a_match[1] !~ /^[0-9.]+$/) { add_fqdn("host", a_match[1]) }
	}

	index($0, v_marker) == 1 {
		gv_file = substr($0, length(v_marker) + 1)
		gv_line = 0
		next
	}
	{
		gv_line++
		sub(/\r$/, "")
		scan_ips($0)
	}
	gv_file == "meta.env" && match($0, /^## by user ([^,]+), host (.+)$/, a_match) {
		add_candidate("user", a_match[1])
		add_fqdn("host", a_match[2])
	}
	gv_file == "homes.txt" && $0 !~ /^#/ {
		split($0, a_field, "|")
		add_candidate("user", a_field[3])
	}
	gv_file == "ps.txt" && gv_line > 1 {
		add_candidate("user", $1)
		if (match($2, /^[a-z0-9]+_pmon_(.+)$/, a_match)) { add_candidate("sid", a_match[1]) }
		if ($2 ~ /\/bin\/tnslsnr$/) { add_candidate("listener", $3) }
	}
	gv_file == "id.txt" && NF == 3 {
		add_candidate("user", $3)
	}
	gv_file == "passwd.txt" && index($0, ":") > 0 {
		split($0, a_field, ":")
		add_candidate("user", a_field[1])
	}
	gv_file == "group.txt" && index($0, ":") > 0 {
		split($0, a_field, ":")
		add_candidate("group", a_field[1])
		v_count = split(a_field[4], a_part, ",")
		for (v_i = 1; v_i <= v_count; v_i++) { add_candidate("user", a_part[v_i]) }
	}
	gv_file ~ /(^|\/)oratab$/ && $0 ~ /^[^#*[:space:]]/ {
		split($0, a_field, ":")
		add_candidate("sid", a_field[1])
	}
	gv_file ~ /\/ocr\.loc$/ && match($0, /^ocrconfig_loc=\+[^\/]+\/([^\/]+)\//, a_match) {
		add_candidate("cluster", a_match[1])
	}
	gv_file ~ /^sql\/.*\.sidinfo$/ && match($0, /^REALOUTPUT::export GV_DB_(UNIQUE_)?NAME="?([^"]*)"?$/, a_match) {
		add_candidate(a_match[1] == "" ? "db" : "dbunique", a_match[2])
	}
	gv_file ~ /^sql\/.*\.pdbs$/ && index($0, "|") > 0 {
		split($0, a_field, "|")
		add_candidate("pdb", a_field[1])
	}
	gv_file ~ /^lsnrctl\// { parse_listener_line($0) }
	gv_file == "crsctl.txt" { parse_crsctl_line($0) }
	EOF
}

## Mapping proposal from the output of print_awk_extract
function print_awk_propose() {
	cat <<-'EOF'
	BEGIN {
		FS = "\t"
		gc_category_count = split("db dbunique pdb sid service listener host cluster domain user group ip", gc_category, " ")
		for (v_i = 1; v_i <= gc_category_count; v_i++) { gc_priority[gc_category[v_i]] = v_i }
		gc_title["db"] = "Database names (DB_NAME)"
		gc_title["dbunique"] = "DB_UNIQUE_NAME"
		gc_title["pdb"] = "PDB names"
		gc_title["sid"] = "Instance names (ORACLE_SID)"
		gc_title["service"] = "Service names"
		gc_title["listener"] = "Listener names"
		gc_title["host"] = "Host names"
		gc_title["cluster"] = "Cluster names"
		gc_title["domain"] = "Domains"
		gc_title["user"] = "OS users"
		gc_title["group"] = "OS groups"
		gc_title["ip"] = "Public IP addresses"
		gc_prefix["db"] = "DB"
		gc_prefix["pdb"] = "PDB"
		gc_prefix["sid"] = "SID"
		gc_prefix["service"] = "SVC"
		gc_prefix["listener"] = "LSNR"
		gc_prefix["cluster"] = "cluster"
		gc_prefix["user"] = "user"
		gc_prefix["group"] = "group"
		## Skipped if they consist of other names (ORCL1, LISTENER_ORCL)
		split("dbunique sid service listener host", a_tmp, " ")
		for (v_i in a_tmp) { gc_coverable[a_tmp[v_i]] = 1 }
		## Existing scenarios: the anonymized host name becomes the scenario
		## name, so proposed host names must not exist there yet
		v_count = split(v_existing, a_tmp, "\n")
		for (v_i = 1; v_i <= v_count; v_i++) { gc_existing[tolower(a_tmp[v_i])] = 1 }
		## Replacements of the other mapping files (e.g. VIP or SCAN names of a
		## RAC) are no scenario names, but must not be proposed as host names
		v_count = split(v_other_maps, a_tmp, "\n")
		for (v_i = 1; v_i <= v_count; v_i++) {
			if (a_tmp[v_i] == "") { continue }
			while ((v_rc = (getline v_line < a_tmp[v_i])) > 0) {
				sub(/\r$/, "", v_line)
				if (v_line ~ /^[[:space:]]*(#|$)/ || (v_pos = index(v_line, "=")) <= 1) { continue }
				gc_existing[tolower(substr(v_line, v_pos + 1))] = 1
			}
			close(a_tmp[v_i])
			if (v_rc < 0) {
				print "Cannot read mapping file: " a_tmp[v_i] > "/dev/stderr"
				exit 1
			}
		}
		## Extending an existing mapping file: its originals are not proposed
		## again, its replacements are not proposed for other values
		if (v_extend_map != "") {
			while ((v_rc = (getline v_line < v_extend_map)) > 0) {
				sub(/\r$/, "", v_line)
				if (v_line ~ /^[[:space:]]*(#|$)/ || (v_pos = index(v_line, "=")) <= 1) { continue }
				gv_map_value[tolower(substr(v_line, 1, v_pos - 1))] = substr(v_line, v_pos + 1)
				gv_used[tolower(substr(v_line, v_pos + 1))] = 1
			}
			close(v_extend_map)
			if (v_rc < 0) {
				print "Cannot read mapping file: " v_extend_map > "/dev/stderr"
				exit 1
			}
		}
	}

	## Preferred spelling of a value: mixed case, upper case, lower case
	function spelling_rank(v_value) {
		if (v_value ~ /[a-z]/ && v_value ~ /[A-Z]/) { return 3 }
		if (v_value ~ /[A-Z]/) { return 2 }
		return 1
	}

	## Next proposal of a category, every call returns a new value
	function propose_by_category(v_category, v_lower,   v_db, v_best, v_host) {
		if (v_category == "ip") { return "203.0.113." (++ga_next[v_category]) }
		if (v_category == "host") {
			do {
				v_host = sprintf("host%02d", ++ga_next[v_category])
			} while (v_host in gc_existing)
			return v_host
		}
		if (v_category == "domain") { return sprintf("dom%02d.example.com", ++ga_next[v_category]) }
		if (v_category == "dbunique") {
			## DB_UNIQUE_NAME based on DB_NAME (ORCL_SITE1): keep the relation
			v_best = ""
			for (v_db in ga_db_replacement) {
				if (index(v_lower, v_db) == 1 && length(v_db) > length(v_best)) { v_best = v_db }
			}
			if (v_best != "") { return sprintf("%s_S%02d", ga_db_replacement[v_best], ++ga_site_count[v_best]) }
			return sprintf("UNQ%02d", ++ga_next[v_category])
		}
		return sprintf("%s%02d", gc_prefix[v_category], ++ga_next[v_category])
	}

	## A replacement must be unused and must not contain its original
	## (cluster -> cluster01)
	function propose(v_category, v_lower,   v_proposal, v_try) {
		v_proposal = propose_by_category(v_category, v_lower)
		for (v_try = 1; v_try <= 999 && tolower(v_proposal) in gv_used; v_try++) {
			v_proposal = propose_by_category(v_category, v_lower)
		}
		for (v_try = 1; v_try <= 999 && (index(tolower(v_proposal), v_lower) > 0 || tolower(v_proposal) in gv_used); v_try++) {
			v_proposal = sprintf("ANON%02d", ++gv_alternative_count)
		}
		gv_used[tolower(v_proposal)] = 1
		return v_proposal
	}

	function join_files(v_lower,   v_file, v_result) {
		v_result = ""
		for (v_file in ga_found[v_lower]) { v_result = v_result (v_result == "" ? "" : ", ") v_file }
		return v_result
	}

	NF >= 3 {
		v_lower = tolower($2)
		if (!(v_lower in ga_value) || spelling_rank($2) > spelling_rank(ga_value[v_lower])) { ga_value[v_lower] = $2 }
		if (!(v_lower in ga_category) || gc_priority[$1] < gc_priority[ga_category[v_lower]]) { ga_category[v_lower] = $1 }
		ga_found[v_lower][$3] = 1
	}

	END {
		## Originals of an extended mapping file cover names, too (ORCL2 with
		## ORCL from the mapping of the first RAC node)
		v_count = 0
		for (v_lower in ga_category) {
			if (ga_category[v_lower] !~ /^(ip|user|group)$/) { a_key[++v_count] = v_lower }
		}
		for (v_lower in gv_map_value) {
			if (!(v_lower in ga_category)) { a_key[++v_count] = v_lower }
		}
		sort_by_length(a_key, v_count, a_order)
		for (v_i = 1; v_i <= v_count; v_i++) { a_cover[v_i] = a_key[a_order[v_i]] }
		for (v_lower in ga_category) {
			if (v_lower in gv_map_value) {
				if (ga_category[v_lower] == "db") { ga_db_replacement[v_lower] = gv_map_value[v_lower] }
				a_drop[v_lower] = 1
			} else if ((ga_category[v_lower] in gc_coverable) && is_covered(v_lower, a_cover, v_count)) {
				a_drop[v_lower] = 1
			}
		}
		for (v_lower in a_drop) { delete ga_category[v_lower] }

		if (v_extend_map == "") {
			print "# Mapping for anonymize_fixture.sh, proposed for " v_archive " on " v_date "."
			print "# Format: <original>=<replacement>. Originals are found regardless of case"
			print "# and also within longer words, each occurrence keeps its case."
			print "# Review before applying:"
			print "# - remove lines that must not be replaced, add missing values"
			print "# - names that ocenv sorts (instances, homes, listeners) must keep their"
			print "#   order, otherwise expected/list_env.txt no longer matches"
			print "# THIS FILE CONTAINS THE ORIGINAL NAMES. Do not add it to the repository."
		} else if (length(ga_category) > 0) {
			print ""
			print "# Added for " v_archive " on " v_date "."
		}
		PROCINFO["sorted_in"] = "@ind_str_asc"
		for (v_c = 1; v_c <= gc_category_count; v_c++) {
			v_number = 0
			for (v_lower in ga_category) {
				if (ga_category[v_lower] != gc_category[v_c]) { continue }
				if (v_number++ == 0) { printf("\n## %s\n", gc_title[gc_category[v_c]]) }
				v_proposal = propose(gc_category[v_c], v_lower)
				if (gc_category[v_c] == "db") { ga_db_replacement[v_lower] = v_proposal }
				printf("# found in: %s\n%s=%s\n", join_files(v_lower), ga_value[v_lower], v_proposal)
			}
		}
	}
	EOF
}

## Apply the mapping file v_map. Modes (v_mode):
##   path      anonymize the paths read from stdin
##   content   read "<member>\t<target file>" from stdin, anonymize the member
##             of the archive v_archive (directory v_top) into the target
##             file and print the number of replacements per original
##   check     report originals in a file stream
##   unmapped  report names of print_awk_extract that are not replacements
function print_awk_apply() {
	cat <<-'EOF'
	## Write a member of the archive anonymized, byte-exact apart from the
	## replacements. In expected/list_env.txt the columns stay aligned.
	function anonymize_member(v_member, v_target,   v_pad, v_count, a_line, v_i) {
		if (!((v_top "/" v_member) in ga_member_index)) {
			print "Not in the archive: " v_member > "/dev/stderr"
			gv_failed = 1
			return
		}
		v_pad = (v_member == "expected/list_env.txt")
		v_count = split(ga_tar_data[ga_member_index[v_top "/" v_member]], a_line, "\n")
		printf("") > v_target
		for (v_i = 1; v_i <= v_count; v_i++) {
			printf("%s%s", anonymize(a_line[v_i], v_pad), (v_i < v_count) ? "\n" : "") > v_target
		}
		if (close(v_target) != 0) {
			print "Cannot write " v_target > "/dev/stderr"
			gv_failed = 1
		}
	}

	function map_error(v_text) {
		print v_text > "/dev/stderr"
		gv_map_error = 1
	}

	function ip_to_guid_hex(v_ip,   a_octet) {
		split(v_ip, a_octet, ".")
		return sprintf("%02x%02x%02x%02x", a_octet[4], a_octet[3], a_octet[2], a_octet[1])
	}

	function read_map(v_file,   v_line, v_rc, v_nr, v_pos, v_key, v_value, v_count, a_key, a_value, a_derived,
		a_seen, a_order, v_i, v_lower, v_value_count, a_values, a_value_order) {
		v_count = 0
		while ((v_rc = (getline v_line < v_file)) > 0) {
			v_nr++
			sub(/\r$/, "", v_line)
			if (v_line ~ /^[[:space:]]*(#|$)/) { continue }
			v_pos = index(v_line, "=")
			v_key = substr(v_line, 1, v_pos - 1)
			v_value = substr(v_line, v_pos + 1)
			if (v_pos == 0 || v_key !~ gc_name_regex || v_value !~ gc_name_regex || v_value ~ /^\.+$/) {
				map_error(v_file ":" v_nr ": expected <original>=<replacement> (letters, digits, _ . @ -)")
				continue
			}
			if (tolower(v_key) in a_seen) {
				map_error(v_file ":" v_nr ": duplicate original " v_key)
				continue
			}
			a_seen[tolower(v_key)] = 1
			a_key[++v_count] = v_key
			a_value[v_count] = v_value
			a_derived[v_count] = 0
			## The GUIDs of PDBs contain the IP address in reverse byte order
			if (v_key ~ gc_ip_regex && v_value ~ gc_ip_regex && !(ip_to_guid_hex(v_key) in a_seen)) {
				a_seen[ip_to_guid_hex(v_key)] = 1
				a_key[++v_count] = ip_to_guid_hex(v_key)
				a_value[v_count] = ip_to_guid_hex(v_value)
				a_derived[v_count] = 1
			}
		}
		close(v_file)
		if (v_rc < 0) {
			map_error("Cannot read mapping file: " v_file)
		} else if (v_count == 0 && !gv_map_error) {
			map_error("No mapping found in " v_file)
		}
		if (gv_map_error) { exit 1 }

		sort_by_length(a_key, v_count, a_order)
		for (v_i = 1; v_i <= v_count; v_i++) {
			gv_key[v_i] = a_key[a_order[v_i]]
			gv_value[v_i] = a_value[a_order[v_i]]
			gv_derived[v_i] = a_derived[a_order[v_i]]
			gv_key_lower[v_i] = tolower(gv_key[v_i])
			gv_key_length[v_i] = length(gv_key[v_i])
			gv_key_is_ip[v_i] = (gv_key[v_i] ~ gc_ip_regex)
			gv_value_set[tolower(gv_value[v_i])] = 1
		}
		gv_count = v_count

		## Replacements, longest first: names consisting of them are anonymized
		v_value_count = 0
		for (v_lower in gv_value_set) { a_values[++v_value_count] = v_lower }
		sort_by_length(a_values, v_value_count, a_value_order)
		for (v_i = 1; v_i <= v_value_count; v_i++) { gv_cover[v_i] = a_values[a_value_order[v_i]] }
		gv_cover_count = v_value_count
	}

	## An IP address must not be part of a longer number (1.2.3.4 in 11.2.3.45)
	function key_bounds_ok(v_i, v_text, v_pos) {
		if (!gv_key_is_ip[v_i]) { return 1 }
		return substr(v_text, v_pos - 1, 1) !~ /[0-9]/ && substr(v_text, v_pos + gv_key_length[v_i], 1) !~ /[0-9]/
	}

	## Position of original v_i in the lower case text, 0 if not found
	function find_key(v_lower, v_i,   v_offset, v_pos) {
		v_offset = 0
		while ((v_pos = index(substr(v_lower, v_offset + 1), gv_key_lower[v_i])) > 0) {
			v_pos += v_offset
			if (key_bounds_ok(v_i, v_lower, v_pos)) { return v_pos }
			v_offset = v_pos
		}
		return 0
	}

	function keep_case(v_text, v_i) {
		if (v_text == gv_key[v_i]) { return gv_value[v_i] }
		if (v_text ~ /[a-z]/ && v_text !~ /[A-Z]/) { return tolower(gv_value[v_i]) }
		if (v_text ~ /[A-Z]/ && v_text !~ /[a-z]/) { return toupper(gv_value[v_i]) }
		return gv_value[v_i]
	}

	## Replace all originals in one pass, longest original first. With v_pad
	## a run of at least two blanks absorbs the change of length, so the
	## following column keeps its position.
	function anonymize(v_line, v_pad,   v_lower, v_out, v_pos, v_length, v_i, v_hit, v_blanks, v_width) {
		v_lower = tolower(v_line)
		for (v_i = 1; v_i <= gv_count; v_i++) {
			if (find_key(v_lower, v_i)) { break }
		}
		if (v_i > gv_count) { return v_line }

		v_out = ""
		v_pos = 1
		v_length = length(v_line)
		while (v_pos <= v_length) {
			v_hit = 0
			for (v_i = 1; v_i <= gv_count; v_i++) {
				if (substr(v_lower, v_pos, gv_key_length[v_i]) == gv_key_lower[v_i] && key_bounds_ok(v_i, v_lower, v_pos)) {
					v_hit = v_i
					break
				}
			}
			if (v_hit) {
				v_out = v_out keep_case(substr(v_line, v_pos, gv_key_length[v_hit]), v_hit)
				ga_hits[v_hit]++
				v_pos += gv_key_length[v_hit]
				continue
			}
			if (v_pad && substr(v_line, v_pos, 2) == "  ") {
				match(substr(v_line, v_pos), /^ +/)
				v_blanks = RLENGTH
				v_width = v_blanks - (length(v_out) - (v_pos - 1))
				v_out = v_out sprintf("%*s", (v_width < 1 ? 1 : v_width), "")
				v_pos += v_blanks
				continue
			}
			v_out = v_out substr(v_line, v_pos, 1)
			v_pos++
		}
		return v_out
	}

	function check_line(v_line,   v_where, v_lower, v_i) {
		if (index(v_line, v_marker) == 1) {
			gv_file = substr(v_line, length(v_marker) + 1)
			gv_line = 0
			v_line = gv_file
			v_where = gv_file " (path)"
		} else {
			gv_line++
			v_where = gv_file ":" gv_line
		}
		v_lower = tolower(v_line)
		for (v_i = 1; v_i <= gv_count; v_i++) {
			if (find_key(v_lower, v_i)) { printf("  %s: %s\n", v_where, gv_key[v_i]) }
		}
	}

	function collect_unmapped(v_line,   a_field) {
		if (split(v_line, a_field, "\t") < 3) { return }
		if (tolower(a_field[2]) in gv_value_set || is_covered(a_field[2], gv_cover, gv_cover_count)) { return }
		ga_unmapped[a_field[1] " " a_field[2]][a_field[3]] = 1
	}

	BEGIN {
		read_map(v_map)
		if (v_mode == "content") {
			if (!read_tar(v_archive)) {
				print "Cannot read archive: " v_archive > "/dev/stderr"
				gv_failed = 1
				exit 1
			}
			for (v_i = 1; v_i <= gv_tar_count; v_i++) { ga_member_index[ga_tar_name[v_i]] = v_i }
		}
	}
	v_mode == "path" { print anonymize($0, 0) }
	v_mode == "content" {
		split($0, a_field, "\t")
		anonymize_member(a_field[1], a_field[2])
	}
	v_mode == "check" { check_line($0) }
	v_mode == "unmapped" { collect_unmapped($0) }
	END {
		if (gv_map_error || gv_failed) { exit 1 }
		if (v_mode == "content") {
			for (v_i = 1; v_i <= gv_count; v_i++) {
				printf("%s\t%d\t%d\n", gv_key[v_i], ga_hits[v_i] + 0, gv_derived[v_i])
			}
		}
		if (v_mode == "unmapped") {
			PROCINFO["sorted_in"] = "@ind_str_asc"
			for (v_entry in ga_unmapped) {
				v_files = ""
				for (v_file in ga_unmapped[v_entry]) { v_files = v_files (v_files == "" ? "" : ", ") v_file }
				printf("  %s (%s)\n", v_entry, v_files)
			}
		}
	}
	EOF
}

################################################################################
# Archive and file streams
################################################################################

function run_gawk() {
	LC_ALL=C gawk -v "v_marker=${GC_MARKER}" -f <(print_awk_common) "$@"
}

## List ("<type>\t<name>") or stream (marker and content) the files of the
## archive v_archive; v_top is the top-level directory
function print_awk_archive() {
	cat <<-'EOF'
	BEGIN {
		if (!read_tar(v_archive)) {
			print "Cannot read archive (gzip compressed tar expected): " v_archive > "/dev/stderr"
			exit 1
		}
		for (v_i = 1; v_i <= gv_tar_count; v_i++) {
			if (v_mode == "list") {
				if (ga_tar_name[v_i] ~ /[\t\n]/) {
					print "Unexpected path in archive: " ga_tar_name[v_i] > "/dev/stderr"
					exit 1
				}
				printf("%s\t%s\n", ga_tar_type[v_i], ga_tar_name[v_i])
			} else if (v_mode == "stream" && ga_tar_type[v_i] == "0") {
				printf("\n%s%s\n%s", v_marker, substr(ga_tar_name[v_i], length(v_top) + 2), ga_tar_data[v_i])
			}
		}
		exit 0
	}
	EOF
}

## Files of the archive: exactly one top-level directory with regular files
## (layout of collect_fixture.sh)
function read_archive_members() {
	local LV_TYPE LV_NAME LV_LISTING
	LV_LISTING="$(run_gawk -v "v_archive=${GV_ARCHIVE}" -v v_mode=list -f <(print_awk_archive))" || exit 1
	while IFS=$'\t' read -r LV_TYPE LV_NAME
	do
		if [[ -z "${LV_NAME}" || "${LV_TYPE}" == "5" ]]
		then
			continue
		fi
		if [[ "${LV_TYPE}" != "0" ]]
		then
			exit_with_error "Archive contains links or special files: ${LV_NAME}"
		fi
		if [[ "${LV_NAME}" != */* || "${LV_NAME}" == /* || "/${LV_NAME}/" == */../* || "/${LV_NAME}/" == */./* ]]
		then
			exit_with_error "Unexpected path in archive: ${LV_NAME}"
		fi
		if [[ -z "${GV_TOP_DIR}" ]]
		then
			GV_TOP_DIR="${LV_NAME%%/*}"
		elif [[ "${LV_NAME%%/*}" != "${GV_TOP_DIR}" ]]
		then
			exit_with_error "Archive must contain exactly one top-level directory: ${GV_ARCHIVE}"
		fi
		GV_MEMBERS+=("${LV_NAME#*/}")
	done <<< "${LV_LISTING}"
	if [[ "${#GV_MEMBERS[@]}" -eq 0 ]]
	then
		exit_with_error "No files in archive: ${GV_ARCHIVE}"
	fi
}

## All files for gawk: a marker line with the relative path, then the content
function stream_archive() {
	run_gawk -v "v_archive=${GV_ARCHIVE}" -v "v_top=${GV_TOP_DIR}" -v v_mode=stream -f <(print_awk_archive)
}

## Same for the files of a directory
function stream_directory() {
	find "${1}" -type f | sort | run_gawk -v "v_dir=${1}" -e '
		{
			printf("\n%s%s\n", v_marker, substr($0, length(v_dir) + 2))
			while ((getline v_line < $0) > 0) { print v_line }
			close($0)
		}'
}

################################################################################
# Steps
################################################################################

## Mapping files in the directory of GV_MAP_FILE except GV_MAP_FILE itself
## (other scenarios) into GV_OTHER_MAP_FILES
function find_other_map_files() {
	local LV_MAP_DIR="." LV_FILE
	if [[ "${GV_MAP_FILE}" == */* ]]
	then
		LV_MAP_DIR="${GV_MAP_FILE%/*}"
	fi
	for LV_FILE in "${LV_MAP_DIR}"/*.map
	do
		if [[ -f "${LV_FILE}" && "${LV_FILE##*/}" != "${GV_MAP_FILE##*/}" ]]
		then
			GV_OTHER_MAP_FILES+=("${LV_FILE}")
		fi
	done
}

## Write a new mapping file or append the values that are missing in an
## existing one (e.g. the second node of a RAC)
function write_mapping_proposal() {
	local LV_DIR LV_EXISTING="" LV_EXTEND_MAP="" LV_PROPOSAL
	if [[ -e "${GV_MAP_FILE}" ]]
	then
		if [[ ! -f "${GV_MAP_FILE}" || ! -r "${GV_MAP_FILE}" || ! -w "${GV_MAP_FILE}" ]]
		then
			exit_with_error "Mapping file is not a writable file: ${GV_MAP_FILE}"
		fi
		LV_EXTEND_MAP="${GV_MAP_FILE}"
	fi
	## Scenarios in the base directory, their names are not proposed
	for LV_DIR in "${GV_BASE_DIR}"/*/
	do
		if [[ -d "${LV_DIR}" ]]
		then
			LV_DIR="${LV_DIR%/}"
			LV_EXISTING+="${LV_DIR##*/}"$'\n'
		fi
	done
	if ! LV_PROPOSAL="$(stream_archive \
		| run_gawk -f <(print_awk_extract) \
		| run_gawk -v "v_archive=${GV_ARCHIVE##*/}" -v "v_date=$(date '+%Y-%m-%d')" \
			-v "v_existing=${LV_EXISTING}" -v "v_extend_map=${LV_EXTEND_MAP}" \
			-v "v_other_maps=$(printf '%s\n' "${GV_OTHER_MAP_FILES[@]}")" -f <(print_awk_propose))"
	then
		exit_with_error "Cannot create the mapping proposal for ${GV_ARCHIVE}"
	fi
	if [[ -z "${LV_EXTEND_MAP}" ]]
	then
		printf "%s\n" "${LV_PROPOSAL}" > "${GV_MAP_FILE}" \
			|| exit_with_error "Cannot write mapping file: ${GV_MAP_FILE}"
		echo "Mapping proposal written: ${GV_MAP_FILE}"
	elif [[ -z "${LV_PROPOSAL}" ]]
	then
		echo "No new values found, mapping file unchanged: ${GV_MAP_FILE}"
		return 0
	else
		printf "%s\n" "${LV_PROPOSAL}" >> "${GV_MAP_FILE}" \
			|| exit_with_error "Cannot extend mapping file: ${GV_MAP_FILE}"
		echo "Mapping file extended with the new values of ${GV_ARCHIVE##*/}: ${GV_MAP_FILE}"
	fi
	echo "Review it, then run again without -g. The mapping file contains the"
	echo "original names, do not add it to the repository."
}

function print_replacement_counts() {
	echo "Replacements per original:"
	awk -F'\t' 'NF >= 3 { a_hits[$1] += $2; a_derived[$1] = $3 }
		END {
			for (v_key in a_hits) {
				if (a_derived[v_key] && a_hits[v_key] == 0) { continue }
				printf("  %6d  %s%s\n", a_hits[v_key], v_key, a_derived[v_key] ? " (IP address in GUIDs)" : "")
			}
		}' <<< "${1}" | sort -k2
}

function apply_mapping() {
	local LV_INDEX LV_NEW_REL LV_RESULT LV_MAP LV_FOUND LV_TARGETS=""
	local -a LV_NEW_PATHS=() LV_DIRS=()
	local -A LV_SEEN=()
	if [[ ! -f "${GV_MAP_FILE}" ]]
	then
		exit_with_error "Mapping file not found: ${GV_MAP_FILE} (create a proposal with -g)"
	fi

	## Anonymized paths; this also validates the mapping file
	LV_RESULT="$(printf '%s\n' "${GV_TOP_DIR}" "${GV_MEMBERS[@]}" \
		| run_gawk -v "v_map=${GV_MAP_FILE}" -v v_mode=path -f <(print_awk_apply))" || exit 1
	while read -r LV_NEW_REL
	do
		if [[ "/${LV_NEW_REL}/" == */../* || "/${LV_NEW_REL}/" == */./* ]]
		then
			exit_with_error "Invalid path after anonymizing: ${LV_NEW_REL}"
		fi
		LV_NEW_PATHS+=("${LV_NEW_REL}")
	done <<< "${LV_RESULT}"

	GV_SCENARIO_NAME="${GV_SCENARIO_NAME:-${LV_NEW_PATHS[0]}}"
	if [[ -z "${GV_SCENARIO_NAME}" || "${GV_SCENARIO_NAME}" == */* || "${GV_SCENARIO_NAME}" == "." \
		|| "${GV_SCENARIO_NAME}" == ".." ]]
	then
		exit_with_error "Invalid scenario name: ${GV_SCENARIO_NAME}"
	fi
	GV_OUT_DIR="${GV_BASE_DIR}/${GV_SCENARIO_NAME}"
	if [[ -e "${GV_OUT_DIR}" ]]
	then
		exit_with_error "Output directory already exists: ${GV_OUT_DIR}"
	fi
	mkdir -p "${GV_OUT_DIR}" || exit 1
	echo "Anonymizing ${GV_ARCHIVE} into ${GV_OUT_DIR}"

	## All files in one gawk run (starting processes is slow on Windows)
	for LV_INDEX in "${!GV_MEMBERS[@]}"
	do
		LV_NEW_REL="${LV_NEW_PATHS[LV_INDEX + 1]}"
		if [[ -n "${LV_SEEN[${LV_NEW_REL}]}" ]]
		then
			exit_with_error "Two files are mapped to the same name: ${LV_NEW_REL}"
		fi
		LV_SEEN[${LV_NEW_REL}]=1
		LV_NEW_REL="${GV_OUT_DIR}/${LV_NEW_REL}"
		LV_DIRS+=("${LV_NEW_REL%/*}")
		LV_TARGETS+="${GV_MEMBERS[LV_INDEX]}"$'\t'"${LV_NEW_REL}"$'\n'
	done
	mkdir -p "${LV_DIRS[@]}" || exit 1
	LV_RESULT="$(printf '%s' "${LV_TARGETS}" \
		| run_gawk -v "v_map=${GV_MAP_FILE}" -v v_mode=content -v "v_archive=${GV_ARCHIVE}" \
			-v "v_top=${GV_TOP_DIR}" -f <(print_awk_apply))" \
		|| exit_with_error "Anonymizing failed, the output directory is incomplete: ${GV_OUT_DIR}"
	print_replacement_counts "${LV_RESULT}"

	## Originals of this mapping and of the other mapping files next to it
	## (e.g. a RAC node anonymized with its own mapping)
	LV_RESULT=""
	for LV_MAP in "${GV_MAP_FILE}" "${GV_OTHER_MAP_FILES[@]}"
	do
		## Validate the mapping first, otherwise the stream breaks off
		if ! run_gawk -v "v_map=${LV_MAP}" -v v_mode=check -f <(print_awk_apply) < /dev/null \
			|| ! LV_FOUND="$(stream_directory "${GV_OUT_DIR}" \
				| run_gawk -v "v_map=${LV_MAP}" -v v_mode=check -f <(print_awk_apply))"
		then
			LV_FOUND="  (check failed)"
		fi
		if [[ -n "${LV_FOUND}" ]]
		then
			LV_RESULT+="${LV_MAP}:"$'\n'"${LV_FOUND}"$'\n'
		fi
	done
	if [[ -n "${LV_RESULT}" ]]
	then
		{
			echo
			echo "ERROR: Originals remain in the anonymized scenario. A replacement contains"
			echo "       an original, or the scenario contains names of another mapping"
			echo "       (anonymize all nodes of a RAC with one mapping):"
			printf '%s' "${LV_RESULT}"
		} 1>&2
		GV_EXIT_CODE=2
	fi

	LV_RESULT="$(stream_directory "${GV_OUT_DIR}" \
		| run_gawk -f <(print_awk_extract) \
		| run_gawk -v "v_map=${GV_MAP_FILE}" -v v_mode=unmapped -f <(print_awk_apply))"
	if [[ -n "${LV_RESULT}" ]]
	then
		{
			echo
			echo "WARNING: Possibly not anonymized, these values are not in the mapping:"
			echo "${LV_RESULT}"
			echo "Add them to the mapping if necessary and write the scenario again."
		} 1>&2
	fi

	if [[ -f "${GV_OUT_DIR}/expected/list_env.stderr" ]]
	then
		echo "Note: remove expected/list_env.stderr after analysis (see tests/README.md)."
	fi
	echo "Done: ${GV_OUT_DIR}"
}

################################################################################
# Main
################################################################################

while getopts ":a:gm:n:o:h" GV_OPTION
do
	case "${GV_OPTION}" in
		a) GV_ARCHIVE="${OPTARG}" ;;
		g) GV_GENERATE="TRUE" ;;
		m) GV_MAP_FILE="${OPTARG}" ;;
		n) GV_SCENARIO_NAME="${OPTARG}" ;;
		o) GV_BASE_DIR="${OPTARG}" ;;
		h) print_usage; exit 0 ;;
		*) print_usage 1>&2; exit 1 ;;
	esac
done

if [[ -z "${GV_ARCHIVE}" ]]
then
	print_usage 1>&2
	exit 1
fi
if [[ ! -f "${GV_ARCHIVE}" ]]
then
	exit_with_error "Archive not found: ${GV_ARCHIVE}"
fi
for GV_COMMAND in gawk gzip
do
	command -v "${GV_COMMAND}" >/dev/null 2>&1 || exit_with_error "Command not found: ${GV_COMMAND}"
done
if [[ -z "${GV_MAP_FILE}" ]]
then
	case "${GV_ARCHIVE}" in
		*.tar.gz) GV_MAP_FILE="${GV_ARCHIVE%.tar.gz}.map" ;;
		*.tgz) GV_MAP_FILE="${GV_ARCHIVE%.tgz}.map" ;;
		*) GV_MAP_FILE="${GV_ARCHIVE}.map" ;;
	esac
fi

read_archive_members
find_other_map_files
if [[ "${GV_GENERATE}" == "TRUE" ]]
then
	write_mapping_proposal
else
	apply_mapping
fi
exit "${GV_EXIT_CODE}"
