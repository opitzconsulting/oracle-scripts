# OPITZ CONSULTING Oracle scripts

## Description

This library contains scripts created and used by consultants from OPITZ
CONSULTING Deutschland GmbH. They help us when working on our customers servers
which are not always configured in a homogeneous way.

In general these scripts should be licensed GPL-3.0 or later.

## Scripts

### ocenv

| License          | OS compatibility | Required Shell |
| ---------------- | ---------------- | -------------- |
| GPL-3.0 or later | Linux, AIX       | Bash >= 4.0    |

This script should be used by sourcing it directly or via .bashrc. When
sourced in a session with a TTY, it will create an alias "ocenv" in the
.bashrc of the current user (if not already present). If the script was
renamed or moved, an existing alias is updated to the new location.

After sourcing the script, the commands envhelp and varhelp can be used to get
more information about available commands and variables respectively.

#### Requirements

- Bash >= 4.0
- GNU awk and GNU grep (also on AIX, e.g. via the IBM AIX Toolbox for Open
  Source Software in `/opt/freeware/bin`, which the script adds to the front
  of `PATH`)

Optional tools, used if available:

- `curl` and `unzip`: required by `update_ocenv`, `get_tpt_oracle` and
  `get_sqlzauberkasten_oracle`
- `wget`: required by `update_autoupgrade`
- `rlwrap`: wraps SQL*Plus, RMAN, DGMGRL and other command line tools
- `bat`: used as pager instead of `less`/`more`
- `vim`: used as editor instead of `vi`

#### Changes to the environment

When sourced, the script

- creates the file `~/.ocenvrc` containing the installation directory
  (`GV_SCRIPT_DIR`), if it does not exist yet
- creates the subdirectory `sql/` in the installation directory and generates
  a `login.sql` there; `SQLPATH` and `ORACLE_PATH` point to this directory
- adds the subdirectory `bin/` of the installation directory to `PATH`, if it
  exists
- appends a color scheme and syntax highlighting to `~/.vimrc`, if `vim` is
  installed and these settings are not configured yet
- sets `NLS_LANG` and `NLS_DATE_FORMAT` (configurable via `~/.ocenvrc`)
- sets a two-line shell prompt (only with a TTY)

#### Usage without a TTY

Sourcing the script without a TTY produces no output. This allows the usage
in CRON jobs, in `.profile`/`.bash_profile`/`.bashrc` and in SSH batch mode
logins. In this case the detection of instances and listeners is skipped.

Scripts can set the environment for an instance with `myoraenv`:

```bash
. ~/ocenv 1>/dev/null 2>&1 && myoraenv "ORCL"
```

#### Useful commands

- `envhelp`: overview of all available commands
- `varhelp`: overview of all variables defined by the script
- `envstatus`: version and configuration of the installation
- `myoraenv <ORACLE_SID>`: sets the environment for an instance; for
  instances registered in Grid Infrastructure, the configuration is read
  from there
- `update_ocenv`: downloads the current version of the script and
  distributes it to all other RAC nodes

#### Debugging

The script can be sourced with the parameter `--debug`. This enables
`set -x` with timestamps and line numbers in the trace output:

```bash
. ~/ocenv --debug
```

#### Tests

Automated tests (bats-core in Docker containers, no Oracle software
required), a smoke test for real database servers and a tool to collect test
scenarios from real servers are located in [tests/](tests/README.md):

```bash
tests/run_tests.sh
```
