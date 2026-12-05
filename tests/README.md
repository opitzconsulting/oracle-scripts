# Tests for ocenv

The test suite verifies `ocenv` before a release. It consists of

- automated tests with [bats-core](https://github.com/bats-core/bats-core)
  that run in Docker containers without any Oracle software,
- a smoke test for real database servers (`smoke/ocenv_smoke.sh`),
- tools to collect test scenarios from real servers
  (`collect_fixture.sh`) and to anonymize them (`anonymize_fixture.sh`).

## Running the automated tests

Requirements on the host: Docker, Bash and `shellcheck`.

```bash
tests/run_tests.sh                     # shellcheck + bats on all images
tests/run_tests.sh -i oraclelinux:8    # one base image only
tests/run_tests.sh -i oraclelinux:8+bash3.2.51   # ocenv in Bash 3.2.51
tests/run_tests.sh -f 'myoraenv'       # only tests matching a regex
tests/run_tests.sh -s                  # skip shellcheck
tests/run_tests.sh -b                  # skip bats (shellcheck only)
tests/run_tests.sh -v                  # show the output of the image builds
```

The script

1. runs `shellcheck` for `ocenv` and all test files on the host,
2. builds a test image per base image (`oraclelinux:8` = Bash 4.4,
   `oraclelinux:9` = Bash 5.1) with bats-core, bats-support and bats-assert,
3. runs all `*.bats` files in a container that is removed afterwards.

By default a third image `oraclelinux:8+bash3.2.51` is tested. The suffix
`+bash<x.y.z>` builds Bash `x.y` with the official GNU patches up to patch
level `z` from source (build argument `OCENV_TEST_BASH` of
`docker/Dockerfile`, downloaded from `ftp.gnu.org`). `ocenv_run` and the
syntax check `bash -n` use this Bash (`GC_OCENV_TEST_BASH`), bats, the test
helpers and the tools in `09_test_tools.bats` keep the Bash of the base
image. A test in `02_sourcing.bats` verifies that the configured version is
really used. `ocenv` must run in Bash 3.2, the test code may require a newer
Bash.

The tests change the root file system of the container (symlinks for
`/etc/oratab`, `/u01`, ...). They refuse to run outside the test container.

## GitHub Actions

The workflow `.github/workflows/tests.yml` runs the suite on every push and
pull request (manually via "Run workflow" as well):

- job `shellcheck`: `tests/run_tests.sh -b` with the `shellcheck` version
  of the runner (printed in the log, it may differ from the local one),
- job `bats`: `tests/run_tests.sh -s -i <image>`, one job per base image
  (`oraclelinux:8`, `oraclelinux:9`, `oraclelinux:8+bash3.2.51`), running
  in parallel.

The release checks in `01_release_checks.bats` accept interim builds, so
the workflow also passes on development branches.

## How the tests work

Every test sources `ocenv` in a separate `bash` process (`ocenv_run` in
`helpers/common.bash`), so the script runs in the global scope like in a real
shell. A TTY is simulated by a shell function `tty` that is defined before
sourcing.

Oracle specific files and commands come from a **scenario**:

| File or directory | Content |
| --- | --- |
| `fs/` | files at their absolute path, e.g. `fs/etc/oratab`, inventory |
| `homes.txt` | ORACLE_HOMEs: `<path>\|<db\|grid\|agent\|oms\|client>\|<owner>\|<ORACLE_BASE>` |
| `ps.txt` | output of `ps -eo user,args` |
| `environ.txt` | optional, `<args> ORACLE_HOME=<path>` per instance process (`ps ewww`) |
| `ids.txt` | optional, `<args> <ruid> <euid> <suid> <rgid> <egid> <sgid>` per process (`ps -o`) |
| `group.txt`, `passwd.txt` | optional, answers of `getent group`/`getent passwd` |
| `id.txt` | optional, `<uid> <gid> <name>` of the collecting user (`id -u`, `id -g`, `id -un`) |
| `crsctl.txt` | output of `crsctl stat res -n <node> -p` (GI only) |
| `sql/<SID>.sidinfo` | SQL*Plus output of the `get_sid_info` query |
| `sql/<SID>.pdbs` | SQL*Plus output of the PDB query |
| `sql/<SID>.stadata` | SQL*Plus output of the `sta` check queries |
| `expected/list_env.txt` | reference: environment list printed while sourcing |
| `meta.env` | optional, `GV_SCENARIO_LANG` (locale, affects sort order) |
| `lsnrctl/<LISTENER>.txt` | optional, output of `lsnrctl status` |

`load_scenario <name>` copies the scenario into the test directory, creates
the ORACLE_HOMEs with stubs and symlinks every path of `fs/` and `homes.txt`
into the container file system. Stubs replace the external commands:

| Stub | Behaviour |
| --- | --- |
| `ps` | formats used by ocenv, derived from `ps.txt`, `environ.txt` and `ids.txt`; environment hidden if the UIDs or GIDs from `ids.txt` differ from the caller's UID or effective GID |
| `sg` | runs the command with the GID of the group as effective GID (for `ps`), logs every call to `sg.log` |
| `getent` | `group`/`passwd` from `group.txt`/`passwd.txt`, otherwise the real `getent` |
| `id` | `-u`, `-g`, `-un` from `id.txt`, otherwise the real `id` |
| `stat -c %U` | owner of the ORACLE_HOME from `homes.txt` |
| `<home>/bin/sqlplus` | answers from `sql/`, logs every call |
| `<grid home>/bin/crsctl` | `crsctl.txt` filtered by `-attr`, logs every call |
| `<home>/bin/orabase` | ORACLE_BASE from `homes.txt` |
| `/var/opt/oracle/bkup_api/bkup_api` | OCI backup API (on demand) |

## Test files

| File | Topic |
| --- | --- |
| `01_release_checks.bats` | shebang, version/build, changelog, AIX rules, no Bash 4 features |
| `02_sourcing.bats` | output with/without TTY, `.ocenvrc`, `login.sql`, `.bashrc` |
| `03_idempotency.bats` | repeated sourcing and `u`, `clear_aliases`, `clroraenv` |
| `04_helper_functions.bats` | `in_list`, `check_compatible_param_value`, `bkup_api_*` |
| `05_environment.bats` | homes, instances, listeners, aliases without GI |
| `06_grid_infrastructure.bats` | GI/RAC, `crsctl_stat_res`, `myoraenv` with CRS |
| `07_sql.bats` | `exec_sql_data`, `get_sid_info`, `sta`, PDBs |
| `08_scenario_listings.bats` | reference lists of all scenarios, no duplicate aliases |
| `09_test_tools.bats` | self test of smoke test, `collect_fixture.sh`, `anonymize_fixture.sh` |

## Adding a scenario from a real server

Run on the server as the Oracle software owner:

```bash
bash collect_fixture.sh -e /path/to/ocenv      # files, processes, CRS, list
bash collect_fixture.sh -e /path/to/ocenv -s   # additionally SQL*Plus answers
```

The script only reads (`-s` executes read-only queries as SYSDBA) and writes
`<host>.tar.gz` in the current directory. The directory `<host>/` packed into
the archive and the temporary HOME are removed at the end; if the archive
cannot be created, `<host>/` is kept.

With `-s` all running instances including ASM are queried. Instances that
cannot be queried (e.g. logon denied) are listed in a warning at the end,
together with their process owner. Run the script again as that user with a
different name (`-n <host>_<user>`) and copy the missing `sql/` files into
the scenario.

On Linux the UIDs and GIDs of the smon processes (`ids.txt`), the
collecting user (`id.txt`) and the matching entries of `getent passwd` and
`getent group` are stored as well (`passwd.txt` without GECOS, home and
shell; `group.txt` with the collecting user as the only member). If the
environment of an smon process is not readable, `environ.txt` gets the
home that `expected/list_env.txt` shows for the instance (ocenv may have read
it via `sg`; no entry if the list shows no home). Without `-e` the first
database home of `homes.txt` is used, whether it is the right one or not.
The ps stub only shows a generated entry if ocenv would read it via `sg`.
`sg` is not executed while collecting. On AIX no IDs are written, homes are
generated in the same way (the stub always shows them).

### Servers without file transfer (clipboard only)

`encode_collect_tools.sh` prints `ocenv` and `collect_fixture.sh` as
BASE64 encoded `.tar.gz` with lines of 64 characters. Copy the output in
parts into one file on the server and unpack it:

```bash
bash tests/encode_collect_tools.sh > tools.base64        # on the workstation
cat > tools.base64                                       # on the server, paste, Ctrl-D
base64 -d tools.base64 | gzip -dc | tar -xf -            # Linux
openssl base64 -d -in tools.base64 | gzip -dc | tar -xf -   # AIX
bash collect_fixture.sh -e ./ocenv -s -b
```

With `-b` the archive is written BASE64 encoded as `<host>.base64` instead
of `<host>.tar.gz` (GNU `base64` or `openssl`). Copy its content into
`fixtures/scenarios/<host>.base64` and convert it back:

```bash
bash tests/decode_fixture.sh tests/fixtures/scenarios/<host>.base64
```

`decode_fixture.sh` ignores carriage returns and blanks, checks the data
with `gzip -t` before writing (an incomplete copy creates no archive) and
does not overwrite an existing `<host>.tar.gz`. `*.base64` files in
`fixtures/scenarios/` are ignored by Git like the archives.

### Anonymizing

Anonymize the archive with `anonymize_fixture.sh` before adding the
scenario. The script reads the archive directly and writes only the
anonymized files.

```bash
bash tests/anonymize_fixture.sh -g -a <host>.tar.gz   # mapping proposal
bash tests/anonymize_fixture.sh -a <host>.tar.gz      # anonymized scenario
```

1. `-g` writes `<host>.map` with the names found in the archive and
   proposed replacements, one `<original>=<replacement>` per line:
   database, DB_UNIQUE_NAME, PDB, instance, service, listener, host,
   cluster and domain names, non-standard OS users and groups, public IP
   addresses. Instance or service names that consist of other names (e.g.
   `ORCL1` with `ORCL`) are covered automatically.
2. Review the mapping: remove lines that must not be replaced, add missing
   values. Names that ocenv sorts (instances, homes, listeners) must keep
   their order, otherwise the reference list no longer matches.
3. Without `-g` the mapping is applied to all files and file names. The
   scenario is written to `fixtures/scenarios/<anonymized host>/` (`-n`,
   `-o` change name and directory). Host names are proposed as `host01`,
   `host02`, ...; names of scenarios that already exist in that directory
   and replacements of the other mapping files (`*.map` next to the
   mapping, e.g. VIP or SCAN names of a RAC) are skipped. Pass the same
   `-o` to both steps.

Several archives that share names (e.g. the nodes of a RAC) need one
mapping, otherwise equal originals get different replacements. If the
mapping file exists, `-g` appends only the values that are not covered by it
yet. Existing lines stay unchanged, new replacements continue the numbering
and do not reuse existing ones.

```bash
bash tests/anonymize_fixture.sh -g -a <node1>.tar.gz -m <rac>.map  # create
bash tests/anonymize_fixture.sh -g -a <node2>.tar.gz -m <rac>.map  # extend
bash tests/anonymize_fixture.sh -a <node1>.tar.gz -m <rac>.map
bash tests/anonymize_fixture.sh -a <node2>.tar.gz -m <rac>.map
```

Rules for the replacement:

- Originals are found regardless of case and also within longer words.
  The longest original wins, replaced text is not replaced again.
- Each occurrence keeps its case: upper or lower case occurrences get the
  replacement in upper or lower case (`ora.orcl.db`), all others the
  replacement as written.
- Equal originals get equal replacements. If an instance has the name of
  its database, both are replaced by the same value.
- For an IP address the hexadecimal form in GUIDs (service names of PDBs)
  is replaced as well.
- In `expected/list_env.txt` the columns stay aligned.

Afterwards the script reports remaining originals (exit code 2) and names
or public IP addresses that are not in the mapping (warning). Remaining
originals are searched with all mapping files next to the mapping, so a
RAC node anonymized with its own mapping is detected by the names of the
other nodes.

**The mapping file and the archive contain the original names. Never add
them to the repository.**

Before adding the scenario to `fixtures/scenarios/<name>/`:

- Review the result, e.g. paths and file contents not covered by the
  mapping.
- Check `homes.txt`; the owners are taken from the file system.
- Remove `expected/list_env.stderr` after analysis. The reference test
  expects no output on stderr.

`expected/list_env.txt` is created with the `ocenv` version given by `-e`.
If the list changes intentionally in a later version, update the file.

## Smoke test on a real server

```bash
bash tests/smoke/ocenv_smoke.sh /path/to/ocenv
```

Checks sourcing with and without TTY, idempotency, alias registration, the
environment of every known instance (with `exec_sql_data` for running
instances of the current user), Grid Infrastructure and `clroraenv`. The
user's `~/.bashrc` and `~/.ocenvrc` are not changed; a temporary HOME is used.
The exit code is the number of failed checks.
