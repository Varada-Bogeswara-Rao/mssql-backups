# Phase 2 — Automated SQL Server Backup and Restore Verification

## 1. Objective

The objective of Phase 2 was to automate a reliable SQL Server full-backup workflow on RHEL using Bash and `sqlcmd`.

The project addresses an important operational question:

**Can we actually restore our database from the backup we created?**

The workflow consists of:

1. Taking a timestamped full backup.
2. Enabling backup compression and checksums.
3. Verifying the backup using `RESTORE VERIFYONLY`.
4. Restoring the backup into a separate scratch database.
5. Running `DBCC CHECKDB` on the restored database.
6. Validating data using a known table's row count.
7. Measuring restore-test duration.
8. Cleaning up the scratch database.
9. Recording execution results in log files.

## 2. Environment

| Component | Configuration |
|---|---|
| OS | RHEL 10.2 |
| Database | SQL Server 2025 |
| Database used | AdventureWorks2022 |
| SQL connection | localhost |
| SQL client | sqlcmd |
| Automation | Bash |
| Backup directory | /var/opt/mssql/backup |
| SQL data directory | /var/opt/mssql/data |
| Scratch database | AdventureWorks_verify |
| Project directory | ~/mssql-backup-verify |

## 3. Project structure

```text
mssql-backup-verify/
├── config/
│   └── backup.conf
├── docs/
│   ├── phase0-setup.md
│   ├── phase1-manual-run.md
│   └── phase2-automation.md
├── logs/
├── reports/
├── scripts/
│   ├── backup.sh
│   ├── restore_test.sh
│   └── test_sql_connection.sh
└── .gitignore
```

## 4. Configuration

File: `config/backup.conf`

```bash
SQL_SERVER="localhost"
SQL_USER="labuser"
DATABASE="AdventureWorks2022"

BACKUP_DIR="/var/opt/mssql/backup"

VERIFY_DATABASE="AdventureWorks_verify"

DATA_DIR="/var/opt/mssql/data"

LOG_DIR="$HOME/mssql-backup-verify/logs"
REPORT_DIR="$HOME/mssql-backup-verify/reports"
```

The configuration file centralizes environment-specific values so that scripts do not need to repeat them.

No SQL password is stored in this configuration file.

Load the configuration manually:

```bash
cd ~/mssql-backup-verify
source config/backup.conf
```

Inspect the configuration:

```bash
printf 'SQL Server: %s\n' "$SQL_SERVER"
printf 'Database: %s\n' "$DATABASE"
printf 'Backup directory: %s\n' "$BACKUP_DIR"
printf 'Scratch database: %s\n' "$VERIFY_DATABASE"
```

## 5. Linux permissions

The SQL Server directories are owned by the `mssql` service account.

Inspect permissions:

```bash
sudo ls -ld /var/opt/mssql/backup
sudo ls -ld /var/opt/mssql/data
sudo ls -l /var/opt/mssql/backup
```

Observed ownership:

```text
drwxr-xr-x. mssql mssql /var/opt/mssql/backup
drwxr-xr-x. mssql mssql /var/opt/mssql/data
```

The Bash user does not need direct write access to these directories. SQL Server writes the backup and database files using its own service account.

This maintains separation between the Linux user and the SQL Server service.

## 6. Automated full backup

Script: `scripts/backup.sh`

The script performs the following operations:

- Loads `backup.conf`.
- Validates required configuration.
- Checks that `sqlcmd` is available.
- Generates a timestamped backup filename.
- Executes a full backup.
- Runs `RESTORE VERIFYONLY WITH CHECKSUM`.
- Captures output and execution status in a log.

Execute:

```bash
./scripts/backup.sh
```

The script generates filenames similar to:

```text
AdventureWorks2022_FULL_20261203_221903.bak
```

### SQL backup command used

```sql
BACKUP DATABASE AdventureWorks2022
TO DISK = N'/var/opt/mssql/backup/AdventureWorks2022_FULL_20261203_221903.bak'
WITH COMPRESSION, CHECKSUM, STATS = 10;
```

Important options:

- `COMPRESSION`: reduces backup storage requirements.
- `CHECKSUM`: enables backup checksum generation.
- `STATS = 10`: displays progress in 10% increments.

Timestamped filenames prevent the script from overwriting earlier backup files.

### Backup verification

The script then executes:

```sql
RESTORE VERIFYONLY
FROM DISK = N'/var/opt/mssql/backup/AdventureWorks2022_FULL_20261203_221903.bak'
WITH CHECKSUM;
```

Successful output:

```text
The backup set on file 1 is valid.
```

This validates the backup set and checksums. It does not prove that a complete database restore will succeed.

## 7. Inspecting backup metadata

The backup header was inspected using:

```sql
RESTORE HEADERONLY
FROM DISK = N'/var/opt/mssql/backup/AdventureWorks2022_FULL_20261203_221903.bak';
```

The output included:

- Database name
- Backup type
- Backup start and finish times
- Backup size
- Recovery model
- Checksum information
- Damage status

The successful backup reported:

```text
DatabaseName       AdventureWorks2022
BackupType         1
HasBackupChecksums 1
IsDamaged          0
RecoveryModel      FULL
```

## 8. Automated restore testing

Script: `scripts/restore_test.sh`

Execute:

```bash
./scripts/restore_test.sh \
/var/opt/mssql/backup/AdventureWorks2022_FULL_20261203_221903.bak
```

The script accepts an absolute backup-file path.

### Step 1 — Inspect logical file names

Before implementing the restore, the backup was inspected:

```sql
RESTORE FILELISTONLY
FROM DISK = N'/var/opt/mssql/backup/AdventureWorks2022_FULL_20261203_221903.bak';
```

The returned logical file names were:

```text
AdventureWorks2022
AdventureWorks2022_log
```

These names are used in the `WITH MOVE` clause.

### Step 2 — Restore into a separate database

The restore operation uses separate physical file paths:

```sql
RESTORE DATABASE AdventureWorks_verify
FROM DISK = N'/var/opt/mssql/backup/AdventureWorks2022_FULL_20261203_221903.bak'
WITH
    MOVE N'AdventureWorks2022'
        TO N'/var/opt/mssql/data/AdventureWorks_verify_TIMESTAMP.mdf',
    MOVE N'AdventureWorks2022_log'
        TO N'/var/opt/mssql/data/AdventureWorks_verify_TIMESTAMP_log.ldf',
    RECOVERY,
    CHECKSUM,
    STATS = 10;
```

The actual script generates unique timestamped filenames.

`WITH MOVE` redirects the restored database files to separate locations instead of overwriting the original database files.

The script also checks whether the scratch database already exists and aborts rather than overwriting it.

### Step 3 — Database integrity check

After the restore:

```sql
DBCC CHECKDB (N'AdventureWorks_verify')
WITH ALL_ERRORMSGS;
```

This checks the restored database for allocation and consistency errors.

Successful output:

```text
CHECKDB found 0 allocation errors and 0 consistency errors
in database 'AdventureWorks_verify'.
```

### Step 4 — Validate restored data

A known table was queried:

```sql
SELECT COUNT_BIG(*) AS SalesOrderDetailRows
FROM AdventureWorks_verify.Sales.SalesOrderDetail;
```

Expected and observed result:

```text
SalesOrderDetailRows
--------------------
              121317
```

This provides an additional data-level validation.

### Step 5 — Scratch database cleanup

After successful validation:

```sql
ALTER DATABASE AdventureWorks_verify
SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

DROP DATABASE AdventureWorks_verify;
```

The script leaves the scratch database in place if the restore or validation process fails, allowing investigation.

## 9. Execution results

### Automated full backup

| Metric | Result |
|---|---|
| Backup operation | Successful |
| Backup type | Full |
| Compression | Enabled |
| Checksums | Enabled |
| Backup duration | Approximately 1 second |
| Header validation | Successful |
| Backup verification | Successful |

### Automated restore test

| Metric | Result |
|---|---|
| Restore operation | Successful |
| DBCC allocation errors | 0 |
| DBCC consistency errors | 0 |
| SalesOrderDetail rows | 121,317 |
| Scratch database cleanup | Successful |
| Total restore-test duration | 14 seconds |

## 10. Logging

Backup logs are stored under:

```text
logs/
```

Example:

```text
logs/backup_20261203_221903.log
logs/restore_test_TIMESTAMP.log
```

The logs capture execution details, SQL Server output, completion status and duration.

Runtime logs, reports, backup files and credential-related files are excluded through `.gitignore`.

## 11. Important operational learnings

### 1. A successful backup is not enough

A backup command completing successfully does not prove that the database can be recovered.

### 2. VERIFYONLY is not a restore test

`RESTORE VERIFYONLY` checks the backup set but does not perform a complete database restore.

An actual restore followed by `DBCC CHECKDB` provides stronger evidence of recoverability.

### 3. Linux permissions and SQL Server permissions are separate

The Linux user `bunny` does not need unrestricted access to SQL Server's data and backup directories.

SQL Server performs file operations through its own service account.

### 4. Logical and physical file names are different

`RESTORE FILELISTONLY` identifies logical database file names.

`WITH MOVE` maps those logical names to new physical file locations during restoration.

### 5. Scratch databases must be handled safely

A restore test should never overwrite the production database.

A separate scratch database, unique physical filenames and controlled cleanup reduce that risk.

### 6. Backup checksums and database consistency checks serve different purposes

- `CHECKSUM` validates backup data integrity.
- `DBCC CHECKDB` checks database allocation and consistency after restoration.

Both are useful, but neither replaces the other.

### 7. Recovery time is an operational measurement

The measured 14 seconds represents this lab's restore-test execution duration. It is not a guaranteed production Recovery Time Objective (RTO).

Actual recovery time depends on database size, storage performance, network throughput and recovery requirements.

## 12. Current limitations and next phase

The current implementation handles automated full backups and restore testing.

The following features are not yet implemented:

- Differential backup automation.
- Transaction-log backup automation.
- Backup-chain management.
- Automated retention and cleanup.
- Non-interactive secure authentication for scheduled execution.
- Cron or systemd timer scheduling.
- Consolidated reports and failure notifications.

These will be addressed in subsequent project phases.

## 13. Git milestone

Phase 2 was committed and pushed successfully.

```text
Commit: 8424399
Message: Phase 2: automate full backup and restore verification
Branch: main
Repository: mssql-backups
```

**Phase 2 status: Completed.**

