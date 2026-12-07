# Changelog for ocenv

Changlog starts with changes after version 2024-08-23.

## 2026-12-07

### New features

- SQL*Plus: login.sql sets LINESIZE to the width of the terminal (200 if
  stdin or stdout of SQL*Plus is no terminal), also after CONNECT
  - "@cols" adjusts LINESIZE after resizing the terminal window
  - Generated files in GV_SQL_DIR: cols.sql, cols_tmp.sql, set_linesize.sh
  - GV_SKIP_DETECT_LINESIZE="TRUE" (.ocenvrc) keeps LINESIZE 200, the files
    are created anyway and "@cols" can be called manually
- Add "adrci_show_control" method
  - Shows purge policies, last purge times and size of all ADR_HOMEs in an
    ADR_BASE (default: ADR_BASE of the current environment)
- Use the Autonomous Recovery Service (DBRS) as recovery catalog in "rmanc"
  - On systems with "/bin/dbaascli" (OCI) the backup configuration of a
    database is gathered in the background when its environment is set and
    stored in "SCRIPT_DIR/backupconfig/<ORACLE_SID>.conf"
  - If the backup destination is "dbrs", "rmanc" connects to the catalog
    "/@DBRS" using the wallet in
    "/var/opt/oracle/dbaas_acfs/<DB_NAME>/TEMP_TNS"
  - TNS_ADMIN is only set for the rman process, the shell keeps its value
- Use "bat" (if installed) as pager and for "taa", "tad" and "talsnr"
- grplogs: allow case-insensitive search with parameter "-i"
- sta: show the version of the ORACLE_HOME ("oraversion -compositeVersion")
- Evaluate the compatible parameter for 23ai/26ai, recommended value depends
  on the release update (23.4.0, 23.5.0, 23.6.0)
- Add variable GV_DB_VERSION_FULL
- Add variable GV_OCENV_BUILD ("release" or "interim YYYY-MM-DD"), shown in
  version banner and "envstatus"
- Update the alias "ocenv" in .bashrc if it points to another location of the
  script (e.g. after renaming or moving it)
  - GV_UPDATE_OCENV_ALIAS="FALSE" (environment or .ocenvrc) keeps .bashrc
    unchanged, e.g. to test a copy of the script:
    `GV_UPDATE_OCENV_ALIAS=FALSE . /path/to/ocenv`
- "u" (list_env) re-activates the previously selected instance environment
- sta: check running databases for common misconfigurations
  - Findings are listed as WARN or CRIT, the summary line "CHECKS" shows OK
    (green), disabled (yellow) or the number of findings
  - Disable the checks globally ("GV_STA_CHECKS_ENABLED") or per
    DB_UNIQUE_NAME ("GV_STA_CHECKS_DISABLED_DBS") in .ocenvrc
  - Accept findings per database in .ocenvrc with
    "GV_STA_CHECKS_ACCEPTED_<DB_UNIQUE_NAME>", shown as OK (green) with the
    hint "manually accepted"
  - The SQL queries of all checks are executed with one SQL*Plus call before
    the checks; SQL errors are listed as WARN
  - Check "LIC_MGMT_PACK_ACCESS": control_management_pack_access must be
    NONE on Standard Edition and XE/Free (CRIT), on Enterprise Edition other
    values are listed as WARN (license for Diagnostics/Tuning Pack required)
  - Check "LIC_INMEMORY": CRIT if inmemory_force is CELLMEMORY_LEVEL on
    Exadata (In-Memory in the storage cells) or if inmemory_force is DEFAULT
    or CELLMEMORY_LEVEL and inmemory_size is greater than 0
  - Check "LIC_SQL_TUNING_SETS": CRIT on Standard Edition if SQL Tuning Sets
    exist or the "Auto STS Capture Task" is enabled (all open containers);
    not evaluated if the database is not open (e.g. MOUNTED standby)
  - Check "LIC_SQL_TUNING_ADVISOR": CRIT on Standard Edition if the
    automated maintenance task "sql tuning advisor" (Tuning Pack) is enabled
    (all open containers); not evaluated if the database is not open
    - Uses DBA_AUTOTASK_WINDOW_CLIENTS instead of DBA_AUTOTASK_CLIENT, which
      evaluates the scheduler log and can take minutes on databases with a
      large SCHEDULER$_EVENT_LOG
  - Check "LIC_ACTIVE_DATA_GUARD": WARN if dg_broker_start is TRUE and
    _query_on_physical is not FALSE (the broker starts Redo Apply when a
    physical standby is opened READ ONLY, which requires Active Data Guard)
  - The summary line "CHECKS" refers to the new method "sta_checks_info" if
    there are findings. It shows the findings per check with background,
    remedies and license links, and the lines for .ocenvrc to accept the open
    findings or disable the checks for the database
  - Findings are wrapped at the terminal width (not in pipes), following
    lines are indented below the message
- Running instances without oratab entry and without CRS registration get
  their ORACLE_HOME from the environment of the smon process ("ps ewww",
  Linux and AIX), so an alias is created and "myoraenv" works for them
  - Only possible for instances of the current OS user; the home is only
    used if it contains "bin/oracle"
  - "ewww" instead of "eww": on AIX "eww" truncates the output at LINE_MAX
    characters, the environment of Oracle processes is often longer
  - Linux: if the GID of the process is only a supplementary group of the
    user, the environment is read via `sg GROUP`. "sg" is only called if
    it does not ask for a password (member of the group in the group
    database or primary group in passwd), without controlling terminal
    ("setsid") and with stdin from /dev/null. Each call is logged by "sg"
    to syslog. Not possible if the oracle binary is setgid to another group
    (role separation, e.g. "asmadmin")
- Add variable GV_ORA_HOME_LIST with the paths of all ORACLE_HOMEs found by
  the last "list_homes" call
- Document GV_DB_SID_LIST and GV_ORA_HOME_LIST in "varhelp"
- read_proxy: `<ENTER>` keeps the current HTTPS_PROXY, a single space clears it
- Document "list_pdbs", "list_user_sessions" and "exec_on_all_sids" in
  "envhelp"

### Changes

- Bash 3.2 or newer is required now, sourcing aborts in older versions
  - No Bash 4 features are used (case modification `${VAR,,}`/`${VAR^^}`,
    `typeset -l`, associative arrays), new function "to_upper"
  - The test suite also sources ocenv with Bash 3.2.51
- Sourcing without TTY does not produce any output anymore (search for rlwrap
  and hint for missing script directory are skipped)
- All messages and prompts are in English now
- Rename global variables `ORIGINAL_*_PRE_ENVLOAD` to
  `GC_ORIGINAL_*_PRE_ENVLOAD`
  - Values from an earlier version sourced in the same shell are taken over
- Read environment variables of Grid Infrastructure database resources
  (USR_ORA_ENV) from crsctl instead of a separate "srvctl getenv" call
- Add "crsctl_stat_res" method, used for all "crsctl stat res" calls
  - Restricts output to the local node and filters resources in awk, because
    crsctl ignores filters ("-w") when called with "-n"
- Sort listeners by name
- Append /usr/local/bin to PATH once during initialization instead of on
  every environment change
- update_ocenv: validate download and keep the current version on errors,
  distribute to other RAC nodes only after a successful download
- distribute_env: do nothing on non-RAC systems
- get_tpt_oracle, get_sqlzauberkasten_oracle: use common method
  "install_github_zip", keep the current version on errors
- sql, sqlcl, pdbsql, pdbsqlcl, exec_sql_data: handle TWO_TASK in a subshell
  instead of changing and restoring it in the current shell
- exec_sql_data: do not execute login.sql (SQLPATH and ORACLE_PATH cleared)
- Reduce calls of external tools (crsstat, asmdu, edu, string handling)
- Remove check for multiple ASM instances in /etc/oratab
- GV_CUSTOM_LOGIN_SQL: a relative path is relative to GV_SQL_DIR (before:
  relative to the current directory while sourcing)
- sta: revised output
  - Separator lines with 60 characters, also before the PDB list and before
    the results of the checks
  - The line "DB is CDB" is only shown for non-CDBs, a CDB shows the PDB list
    (a CDB without PDBs: "DB is CDB : YES (no PDBs created)")
  - Findings of the checks are indented by 3 blanks like the PDB list (also
    in "sta_checks_info")

### Fixes

- CDB without PDBs: GV_PDB_LIST contained one empty entry, so "pdbsql" and
  "pdbsqlcl" tried to connect to an empty PDB name instead of reporting that
  there are no PDBs
- Lower case SIDs and DB_UNIQUE_NAMEs got their alias defined twice and
  registered twice in GV_ALIAS_LIST, now only one alias is created
- varhelp: GV_ASM_SID was described partly in German
- Grid Infrastructure 11.2: CRS resources were not found, because crsctl
  11.2 does not support "-attr" (parse error). "crsctl_stat_res" now reads
  all attributes and filters them itself. Affected: CRS databases in the
  environment list, DB_UNIQUE_NAME aliases, "myoraenv" and the ASM SID if
  ASM is not running
- myoraenv: on RAC, use the oratab entry of the database (ORCL for ORCL1) if
  the instance has no own entry, like the environment list
- asmdu: no longer closes the shell if no ASM instance is running
- Unsupported OS: abort sourcing with "return" instead of closing the shell
- clroraenv: also reset ORACLE_UNQNAME, LIBPATH and LD_LIBRARY_PATH
- get_sid_info: also reset GV_DB_VERSION_FULL and GV_IS_CDB, do not change
  the shell option "pipefail"
- "u" (list_env) rescans Grid Infrastructure and ASM instance
- Remove all generated aliases reliably when re-listing the environment
- Listener aliases determine the diagnostic directory when used instead of
  when created
- list_homes: ignore non-existing oraInst.loc files
- list_listener: no errors if no listener is running
- Repeated sourcing without TTY no longer adds the bin directory and
  "/opt/freeware/bin/" to PATH again
- Running instances without oratab entry: no error message and no alias
  without ORACLE_HOME, "u" no longer tries to activate them
- envhelp: show "${HOME}/.ocenvrc" literally instead of the expanded path
- /etc/oratab: use only the first matching entry of an ORACLE_SID
- get_running_sids: support ORACLE_SIDs containing "_"
- pdbsql, pdbsqlcl: fix parameter handling, PDB name is optional if the CDB
  contains only one PDB
- bkup_api_list_jobs: line count parameter was ignored
- hugepageinfo: sort by exact size, show HugePages entries with value 0
- grplogs: restart line numbers for every file, support filenames with blanks
- vil: suppress duplicate files in selection
- sta: show DB NAME and DB UNIQUE NAME if only DB_UNIQUE_NAME is known
- vit, vil, talsnr, vilsnr: do not change the global PS3 prompt
- Restore the previous value of the shell option "expand_aliases"
- AIX compatibility: "ps -o args" instead of "cmd" (asmsql, asmcmd),
  "gunzip -c" (grplogs), date format in rotate_file
- Generated login.sql no longer contains leading blanks and duplicate lines
- Fix name of config file in error message for GV_DEFAULT_ENV_NAME
- Fix help text for GV_CUSTOM_LOGIN_SQL and hint for GV_SCRIPT_DIR
- Process and string checks with "grep" no longer use "grep -q" in pipes:
  if the calling shell has "set -o pipefail", the writing command ("ps",
  "echo") could get SIGPIPE and a match was reported as failure, e.g. a
  running instance as stopped (ShellCheck 0.12.0, SC2337)

## 2026-02-17

- Fix empty entries in GV_DB_SID_LIST for instances from /etc/oratab and
  running processes that are not registered in Grid Infrastructure
- Fix detection of instance names from CRS on cluster nodes other than the
  first node

## 2025-09-26

- Reduce number of crsctl calls
  - myoraenv: one call instead of four
  - Instance detection: one call for all database resources instead of one
    call per resource, restricted to the local node
- Fix duplicate output lines from crsctl

## 2025-09-17

- Add "envstatus" method
  - Shows version, Bash version, installation paths and custom settings
- sqlcl: support new location of the "sql" binary in ORACLE_HOME/bin
  (moved with RU JUL2024/OCT2024)
- Instance detection from CRS
  - Support attribute GEN_USR_ORA_INST_NAME (also per server)
  - Owner of the instance is taken from the ACL of the resource
  - Running state is checked against the process list instead of separate
    "ps" calls
- Save detected instance names in global array GV_DB_SID_LIST
- Reduce calls to "ps" when listing instances and listeners
- get_lsnr_tracefile: write error message to STDERR
- Homogenize header comments

## 2025-03-06

- Rename "pull_ocenv_main" to "update_ocenv"
- Automatically distribute updated ocenv to other RAC nodes when calling
  update_ocenv
- Add "update_autoupgrade" method
  - This will try to download the current autoupgrade.jar from oracle.com
  - Only if the current ORACLE_HOME contains /rdbms/admin directory
  - If possible it will replace file in /rdbms/admin with the downloaded file
- Add alias for "oratop" (part of RDBMS ORACLE_HOME)
- Fix most of help-texts to <80 column width
- Add check for current Bash version (script does not work in Bash 2.x)
  - Testing is only done in Bash 4.x, script will show a WARNING for Bash 3.x
- Do not use v$instance for prompt in login.sql

## 2024-11-29

- Enhance handling of PDBs in pdbsql
- add "get_sqlzauberkasten_oracle" method to download SQL-Zauberkasten
  - This will be downloaded and extracted to SCRIPT_DIR/sql/zauberkasten
  - include "zauberkasten/sql" directory in SQLPATH
- Prevent alias for "ls" and "which" to be used by script-commands
