# Testing ocenv and collecting test data

This guide describes how to check a pre-release version of `ocenv` on a real
database server and how to collect test data for the automated test suite,
without changing the running system.

## Package contents

| File | Purpose |
| --- | --- |
| `ocenv` | version under test (only sourced by the scripts) |
| `ocenv_smoke.sh` | smoke test: checks `ocenv` against the real server |
| `collect_fixture.sh` | collects configuration and state as a test scenario |

## What the scripts change and what they do not

Both scripts source `ocenv` in a clean Bash with a temporary HOME directory.
Your real HOME stays unchanged, in particular `~/.bashrc`, `~/.ocenvrc` and
`~/.vimrc`.

The scripts write only:

- `sql/login.sql` in the directory containing the `ocenv` under test (as in
  normal operation). Therefore always put the test files into a **separate,
  new directory**, never next to an `ocenv` that is used in production.
- a temporary directory below `${TMPDIR:-/tmp}`
  (`ocenv-smoke.XXXXXX` or `ocenv-collect.XXXXXX`).
- the result archive of `collect_fixture.sh` in the current directory.

All access to the system is read-only:

- files like `/etc/oratab`, `/etc/oraInst.loc`, `olr.loc`, inventories,
- the process list (`ps`), for your own `smon` processes also their variable
  `ORACLE_HOME` from the process environment,
- `crsctl stat res`, `lsnrctl status`,
- in the database only `SELECT` queries, connected as SYSDBA with operating
  system authentication (`/ as sysdba`).

Note: Like every logon, the SYSDBA logons appear in the database audit or
in the audit files of the operating system.

## Requirements

- Linux or AIX, Bash 3.2 or later
- GNU awk (`gawk`), also on AIX
- `tar` and `gzip`; for option `-b` additionally `base64` (GNU) or
  `openssl`
- run as the owner of the Oracle software (e.g. `oracle`, with a separate
  Grid installation additionally `grid`), not as `root`

## Preparation

```bash
mkdir ~/ocenv_test
cd ~/ocenv_test
# copy ocenv, ocenv_smoke.sh and collect_fixture.sh into this directory
```

If the files were transferred via Windows, they must not contain Windows
line endings (CRLF). Check with:

```bash
grep -c $'\r' ocenv ocenv_smoke.sh collect_fixture.sh
```

All counts must be `0`. The scripts are called with `bash`, `chmod +x` is
not required.

Important: do **not** source `ocenv` directly in your own shell
(`. ./ocenv`). This would change `~/.ocenvrc`, the alias in `~/.bashrc` and
`~/.vimrc`. To try `ocenv` interactively, start a shell with a temporary
HOME:

```bash
GV_TEST_DIR=~/ocenv_test HOME="$(mktemp -d)" bash --noprofile --norc
. "${GV_TEST_DIR}/ocenv"
```

In this shell `~` points to the temporary HOME. Leave it with `exit`.

## Step 1: Smoke test

```bash
cd ~/ocenv_test
bash ./ocenv_smoke.sh ./ocenv 2>&1 | tee "smoke_$(uname -n | cut -d. -f1)_$(id -un).txt"
```

Always pass the path to `ocenv`: without a parameter the script looks for it
at its location in the Git repository, which does not exist in the test
package.

Among other things, the following is checked:

- sourcing without TTY produces no output at all, with TTY no error output
- same state after repeated sourcing and `u`
- complete alias list
- for every known instance: the alias sets `ORACLE_SID`, `ORACLE_HOME`
  exists, for running instances of your own user a status query and
  `SELECT ... FROM dual`
- Grid Infrastructure (if present), `clroraenv`, help commands

Every line starts with `PASS`, `FAIL`, `SKIP` or `INFO`. The last line is
`Failed checks: <count>`; the count is also the exit code. `SKIP` is no
error, e.g. for stopped instances or instances of another user. If needed,
test these again as their owner.

The temporary directory, whose path is printed at the end, is kept for
analysis and can be removed afterwards.

## Step 2: Collecting test data

```bash
cd ~/ocenv_test
bash ./collect_fixture.sh -e ./ocenv -s
```

The result is `<hostname>.tar.gz` in the current directory. The script
removes its working directory and the temporary HOME itself.

Options:

| Option | Meaning |
| --- | --- |
| `-e <ocenv>` | creates the reference output of `ocenv` (always pass it) |
| `-s` | additionally queries all running instances with `SELECT` |
| `-n <name>` | name of the scenario (default: short host name) |
| `-o <dir>` | target directory of the archive (default: current directory) |
| `-b` | archive BASE64 encoded as `<name>.base64` instead of `.tar.gz` |
| `-h` | help |

### Instances of other users

Instances that could not be queried (e.g. ASM running as `grid`) are listed
by the script at the end in a warning, together with their process owner.
Run the script again as that user with a separate scenario name:

```bash
bash ./collect_fixture.sh -e ./ocenv -s -n "$(uname -n | cut -d. -f1)_grid"
```

The user needs write access to the directory containing `ocenv`, because
`sql/` is created there, and to the current directory (otherwise use `-o`).
The easiest way is to copy the files to be tested to a separate directory
owned by this user.

### Servers without file transfer

If the server only allows copying text via the clipboard, use option `-b`:

```bash
bash ./collect_fixture.sh -e ./ocenv -s -b
cat "$(uname -n | cut -d. -f1).base64"
```

Copy the complete content of the file (lines of 64 characters) and send it
back as `<name>.base64`. We convert it back.

## What to send back

- the output of the smoke test (`smoke_<host>_<user>.txt`)
- all archives (`<name>.tar.gz` or `<name>.base64`)
- a short note about anything unusual, e.g. wrong information in the
  overview printed while sourcing, or error messages

The archives contain host names, paths, instance and user names as well as
excerpts of `ps`, `crsctl` and `lsnrctl`, but no passwords and no
application data. Please send them only via an internal or approved
channel. We anonymize the data before adding it to the repository.

## Cleaning up

After the test you can remove:

- the test directory (e.g. `~/ocenv_test`) including `sql/login.sql`
- the temporary directory printed by the smoke test
