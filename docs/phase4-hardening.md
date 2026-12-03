# Phase 4 - Hardening, Scheduling and Operational Reliability

## 1. Secure credentials

SQL Server credentials are stored outside the Git repository:

`/home/bunny/.mssql_creds`

The file contains the SQLCMDPASSWORD environment variable.

Security measures:
- Created with a restrictive umask.
- File permissions set to 600.
- Owned by the Linux user running the scripts.
- Excluded from Git.
- `scripts/common.sh` checks that the file exists and is readable.
- It rejects the credentials file unless permissions are exactly 600.
- Credentials are exported for sqlcmd without interactive prompts.

All SQL scripts source the shared `scripts/common.sh` helper.

## 2. Cron environment compatibility

The scripts explicitly add `/opt/mssql-tools18/bin` to PATH.

Bare-environment testing used:

`env -i HOME="$HOME" PATH=/usr/bin:/bin`

Results:
- Full backup: passed.
- Differential backup: passed.
- Transaction-log backup: passed.
- Standalone restore verification: passed.
- Restore-chain verification: passed.
- SQL connection test: passed.

This verifies that the scripts do not depend on interactive shell environment variables or profile configuration.

## 3. CHECKDB error handling
CHECKDB runs with `-b`, so any reported error fails the script.


Database integrity checks execute through sqlcmd with the `-b` option.

`sqlcmd -b` returns a non-zero exit status for SQL errors with severity greater than 10. CHECKDB consistency errors are reported as errors and cause the verification step to fail.

The scripts use `set -Eeuo pipefail` so failures propagate through Bash pipelines, including output piped through `tee`.

## 4. Separate restore and CHECKDB timing

Restore and integrity-check operations are executed as separate sqlcmd calls.

Bash `$SECONDS` records their durations independently.

Example standalone restore test:
- Restore: 1 second.
- CHECKDB: 5 seconds.
- Total: 6 seconds.

Example restore-chain test:
- Full + differential + log restore: 2 seconds.
- CHECKDB: 5 seconds.
- Total: 7 seconds.

These are lab measurements, not performance guarantees.

## 5. Corrupted-backup negative test

A deliberately corrupted backup fixture was used:

`/var/opt/mssql/backup/corrupt_test_fixture.bak`

Observed SQL Server errors:

- Msg 11801: RESTORE detected corrupted pages in the backup set.
- Msg 3013: RESTORE DATABASE terminated abnormally.

The script recorded:

`RESULT: FAILED`

`Failed step: Database restore`

`Exit status: 1`

The script did not continue to CHECKDB and did not print a misleading success result.

The failed restore left the scratch database in RESTORING state. It was inspected and manually dropped.

This demonstrates that the verification tool detects a failed restore and returns a non-zero status.

## 6. Stale scratch database policy

The selected policy is **abort and preserve evidence**.

If the scratch database already exists, the restore script aborts with a clear error instead of automatically deleting it.

Reason:
- A failed restore may contain useful diagnostic evidence.
- Automatically dropping it could destroy evidence needed for troubleshooting.
- Preserving the database requires operator intervention before another verification run.

The operator must inspect the database and remove it manually when appropriate.

## 7. Backup wrapper and locking

`scripts/run_all.sh` accepts three modes:

- `full`
- `diff`
- `log`

It uses:

`flock -n /tmp/mssql-backup-verify.lock`

This prevents overlapping backup jobs.

Test results:
- Invalid mode returned exit code 2.
- Full mode passed, exit code 0.
- Differential mode passed, exit code 0.
- Log mode passed, exit code 0.
- Concurrent lock test correctly returned:
  `RESULT: SKIPPED - another backup job is running`

The wrapper propagates failures from the selected backup script.

## 8. Cron scheduling

The RHEL cron service was confirmed active.

Production schedule:

```cron
0 1 * * 0 /home/bunny/mssql-backup-verify/scripts/run_all.sh full >> /home/bunny/mssql-backup-verify/logs/cron.log 2>&1
0 1 * * 1-6 /home/bunny/mssql-backup-verify/scripts/run_all.sh diff >> /home/bunny/mssql-backup-verify/logs/cron.log 2>&1
0 * * * * /home/bunny/mssql-backup-verify/scripts/run_all.sh log >> /home/bunny/mssql-backup-verify/logs/cron.log 2>&1
