# Scenario `single_instance`

Synthetic single instance server without Grid Infrastructure.

- ORACLE_HOMEs: 19c database home, 13c agent home, removed 12.2 home in
  the inventory
- `/etc/oratab`: comments, `*` entry, `-MGMTDB`, listener entry with flag
  `L`, agent entry
- Running: `ORCL` (non-CDB), `CDB1` (CDB with two PDBs), listener
  `LISTENER`
- Not running: `TEST`, listener `LISTENER_OLD`
