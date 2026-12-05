# Scenario `grid_rac`

Synthetic first node of a two node RAC cluster with Grid Infrastructure 19c.

- ORACLE_HOMEs: GI home (owner `grid`), database home (owner `oracle`)
- `/etc/oracle/ocr.loc` with `local_only=FALSE`, `/etc/oracle/olr.loc`
- CRS resources: ASM (`+ASM1`), database `ORCL` (instance `ORCL1`, running,
  `USR_ORA_ENV` with `TNS_ADMIN` and a value containing a blank), database
  `TEST` with mixed case DB_UNIQUE_NAME `Test_Fra` (instance `TEST1`, not
  running), a listener resource
- `/etc/oratab`: entries for `+ASM1`, `ORCL` and `TEST_FRA` that must not be
  listed twice
- Running listeners: `ASMNET1LSNR_ASM`, `LISTENER`, `LISTENER_SCAN1`
