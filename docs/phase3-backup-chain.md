# Phase 3 — Full, Differential and Transaction Log Backup Automation

## Objective

Extend the Phase 2 full-backup automation to support differential and transaction-log backups, then prove that the three backup types can be restored together.

## Environment

- OS: RHEL 10.2
- Database: SQL Server 2025 Developer Edition
- Database name: AdventureWorks2022
- Recovery model: FULL
- Backup directory: `/var/opt/mssql/backup`
- Scratch database: AdventureWorks_verify

## 1. Recovery Model Verification

Verified that AdventureWorks2022 was:

- ONLINE
- Using FULL recovery model
- Reporting `NOTHING` for log reuse wait

Inspected backup history through `msdb.dbo.backupset` and `msdb.dbo.backupmediafamily`.

## 2. Differential Backup Automation

Created:

`scripts/differential_backup.sh`

Features:

- Loads project configuration from `config/backup.conf`
- Generates timestamped differential backup filenames
- Uses compression and backup checksums
- Runs `RESTORE VERIFYONLY WITH CHECKSUM`
- Records execution details and results in log files
- Uses `sqlcmd -b` and Bash pipeline failure handling

Example output file:

`AdventureWorks2022_DIFF_20261203_223604.bak`

## 3. Transaction Log Backup Automation

Created:

`scripts/log_backup.sh`

Features:

- Generates timestamped `.trn` files
- Executes `BACKUP LOG`
- Uses compression and checksums
- Runs `RESTORE VERIFYONLY WITH CHECKSUM`
- Logs execution status

Example output file:

`AdventureWorks2022_LOG_20261203_223647.trn`

## 4. Controlled Recovery Test

Created a test table inside AdventureWorks2022:

`dbo.BackupChainTest`

Inserted two records at controlled points:

1. `AFTER_FULL_BEFORE_DIFFERENTIAL`
2. `AFTER_DIFFERENTIAL_BEFORE_LOG`

The first record was inserted before the differential backup. The second was inserted after the differential backup and before the log backup.

This allowed the restore test to verify that changes from both backup stages were recovered.

## 5. Restore Chain Automation

Created:

`scripts/restore_chain_test.sh`

The script accepts three absolute backup paths:

1. Full backup
2. Differential backup
3. Transaction-log backup

Restore sequence:

```sql
RESTORE DATABASE ... WITH NORECOVERY;
RESTORE DATABASE ... WITH NORECOVERY;
RESTORE LOG ... WITH RECOVERY;
```

After restoring, the script:

- Runs `DBCC CHECKDB`
- Queries both recovery-test markers
- Confirms both records exist
- Removes the scratch database after successful validation
- Logs success or failure

## 6. Successful End-to-End Test

The restore chain completed successfully.

Results:

- Full restore: SUCCESS
- Differential restore: SUCCESS
- Transaction-log restore: SUCCESS
- Both test markers recovered: SUCCESS
- DBCC CHECKDB: completed
- Scratch database cleanup: SUCCESS
- Total restore-test duration: 14 seconds

The test proved that the full, differential and transaction-log backups could be restored together and that the expected data changes survived recovery.

## 7. LSN Verification

Inspected backup metadata in `msdb.dbo.backupset`.

Confirmed that the differential backup's `differential_base_lsn` matched the checkpoint LSN of the full backup used as its base.

The transaction-log backup's `database_backup_lsn` also matched that full-backup checkpoint LSN.

## 8. Scripts Added

- `scripts/differential_backup.sh`
- `scripts/log_backup.sh`
- `scripts/restore_chain_test.sh`

Existing `scripts/backup.sh` continues to handle full backups.

## 9. Git Milestone

Commit:

`1759583`

Message:

`Phase 3: automate differential and log backups`

Pushed successfully to `origin/main`.

## 10. Important Lessons

- A differential backup depends on its full-backup base.
- Transaction-log backups are required to preserve and recover changes under FULL recovery.
- `NORECOVERY` leaves the database in the RESTORING state so subsequent differential or transaction-log backups can be applied.
- `RECOVERY` brings the database online and ends the restore sequence.
- `RESTORE VERIFYONLY` checks backup readability but does not replace a real restore test.
- A successful backup is not sufficient proof of recoverability; a complete restore test is stronger evidence.
- SQL commands must explicitly select the intended database when creating or querying database-specific test objects.

