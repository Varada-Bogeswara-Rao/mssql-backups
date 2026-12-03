# Phase 0: SQL Server 2025 on RHEL 10

## Environment
- VM: linuxlab (RHEL 10.2, VirtualBox)
- SQL Server 2025 RTM-CU11 (17.0.5065.9), Developer edition
- Client: SSMS 22 on Windows

## Commands run
1. Added the SQL Server repo, `yum install -y mssql-server`, `mssql-conf setup`
2. Opened firewall port 1433/tcp
3. Installed mssql-tools18 and unixODBC-devel (RHEL 9 prod repo)
4. Downloaded AdventureWorks2022.bak, copied to /var/opt/mssql/backup, chown mssql:mssql, restorecon
5. RESTORE FILELISTONLY, then RESTORE DATABASE ... WITH MOVE
6. Enabled SQL Server Agent: `mssql-conf set sqlagent.enabled true`

## Problems and fixes
| Problem | Cause | Fix |
|---|---|---|
| 403 from RHEL BaseOS repo | Red Hat registration deleted (HTTP 410) | `subscription-manager clean`, registered a new account |
| Login failed for user 'sa' (18456, state 8) | Mistyped password | Retyped it carefully |
| Permission denied on /var/opt/mssql/backup | Folder is restricted to mssql | Used sudo to list it |
| SSMS "connection is broken" | Stale session, no server crash | Disconnected and reconnected |

## Verification
- @@VERSION output: (paste here)
- sys.databases: (paste here)
