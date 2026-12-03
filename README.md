# SQL Server Backup and Restore Verification on RHEL

A Bash-based automation project for SQL Server backup creation, backup validation, and restore verification on Red Hat Enterprise Linux.

The project automates full, differential, and transaction-log backups. It also tests recoverability by restoring backups to a separate scratch database and running `DBCC CHECKDB`.

## Environment

- Red Hat Enterprise Linux 10.2
- Microsoft SQL Server 2025
- Bash
- SQL Server command-line tools (`mssql-tools18`)
- cron
- Test database: `AdventureWorks2022`

## Features

- Full, differential, and transaction-log backups.
- `RESTORE VERIFYONLY` after backup creation.
- Full backup restore testing against a scratch database.
- Full, differential, and transaction-log restore-chain testing.
- Database integrity verification using `DBCC CHECKDB`.
- Recovery-marker validation after restore-chain testing.
- Separate restore and CHECKDB execution timings.
- Secure credential loading from a file outside the repository.
- Non-blocking job locking using `flock`.
- Cron scheduling and execution logging.
- Failure handling that preserves scratch databases for investigation.

## Project structure

```text
mssql-backup-verify/
├── config/
│   └── backup.conf
├── docs/
│   ├── phase0-setup.md
│   ├── phase1-manual-run.md
│   ├── phase2-automation.md
│   ├── phase3-backup-chain.md
│   └── phase4-hardening.md
├── scripts/
│   ├── backup.sh
│   ├── differential_backup.sh
│   ├── log_backup.sh
│   ├── restore_test.sh
│   ├── restore_chain_test.sh
│   ├── common.sh
│   ├── run_all.sh
│   └── test_sql_connection.sh
├── logs/
└── README.md
```

## Usage

Run the backup wrapper from the project directory:

```bash
./scripts/run_all.sh full
./scripts/run_all.sh diff
./scripts/run_all.sh log
```

The wrapper validates the requested mode and uses `flock` to prevent overlapping backup jobs.

Restore verification scripts are available separately:

- `scripts/restore_test.sh` — tests a full backup by restoring it to the scratch database.
- `scripts/restore_chain_test.sh` — tests a full, differential, and transaction-log restore sequence.

See the phase documentation for setup, configuration, and detailed execution instructions.

## Automated schedule

The configured cron schedule is:

| Job | Schedule |
|---|---|
| Full backup | Sunday at 01:00 |
| Differential backup | Monday–Saturday at 01:00 |
| Transaction-log backup | Every hour |

Cron output is appended to the project log directory.

## Security and failure handling

- SQL credentials are stored outside the Git repository in `~/.mssql_creds`.
- The credentials file must have permission mode `600`.
- Scripts load credentials through `scripts/common.sh`.
- SQL command failures are propagated using `sqlcmd -b` and strict Bash error handling.
- If a scratch database already exists, restore testing stops rather than overwriting it.
- Failed restore tests preserve the scratch database for investigation. The operator must inspect and remove stale scratch databases before retrying.

## Scope and limitations

This is a lab and portfolio project, not a production-ready enterprise backup platform.

- The SQL login used for the lab has broader permissions than a dedicated production service account should have.
- Automated backup retention and deletion are not implemented. Backup-chain dependencies must be considered before introducing retention.
- The project requires appropriate monitoring and operational procedures before production use.

## Documentation

The `docs/` directory contains the project walkthrough:

- Phase 0 — Environment setup
- Phase 1 — Manual backup and restore testing
- Phase 2 — Backup automation
- Phase 3 — Backup-chain restore verification
- Phase 4 — Hardening and scheduling

## Repository

GitHub: https://github.com/Varada-Bogeswara-Rao/mssql-backups

The local working directory is named `mssql-backup-verify`; the GitHub repository is named `mssql-backups`.
