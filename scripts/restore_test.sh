#!/usr/bin/env bash

set -Eeuo pipefail

# Locate project and load configuration
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

source "$PROJECT_DIR/config/backup.conf"

# Validate configuration
: "${SQL_SERVER:?SQL_SERVER is not set}"
: "${SQL_USER:?SQL_USER is not set}"
: "${DATABASE:?DATABASE is not set}"
: "${BACKUP_DIR:?BACKUP_DIR is not set}"
: "${VERIFY_DATABASE:?VERIFY_DATABASE is not set}"
: "${DATA_DIR:?DATA_DIR is not set}"
: "${LOG_DIR:?LOG_DIR is not set}"

# Require backup path as an argument
if [[ $# -ne 1 ]]; then
    echo "Usage: $0 /absolute/path/to/backup.bak"
    exit 1
fi

BACKUP_FILE="$1"

if [[ "$BACKUP_FILE" != /* ]]; then
    echo "ERROR: Provide an absolute backup file path."
    exit 1
fi

# Check required command
if ! command -v sqlcmd >/dev/null 2>&1; then
    echo "ERROR: sqlcmd is not installed or not in PATH."
    exit 1
fi

mkdir -p "$LOG_DIR"

# Generate unique scratch filenames and log
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="$LOG_DIR/restore_test_${TIMESTAMP}.log"

DATA_FILE="${DATA_DIR}/${VERIFY_DATABASE}_${TIMESTAMP}.mdf"
LOG_DATA_FILE="${DATA_DIR}/${VERIFY_DATABASE}_${TIMESTAMP}_log.ldf"

# Escape SQL identifiers and string values
VERIFY_DB_ESCAPED="${VERIFY_DATABASE//]/]]}"
BACKUP_FILE_SQL="${BACKUP_FILE//\'/\'\'}"
DATA_FILE_SQL="${DATA_FILE//\'/\'\'}"
LOG_DATA_FILE_SQL="${LOG_DATA_FILE//\'/\'\'}"

START_SECONDS="$(date +%s)"

{
    echo "========================================"
    echo "SQL Server restore verification test"
    echo "Started: $(date)"
    echo "Source database: $DATABASE"
    echo "Scratch database: $VERIFY_DATABASE"
    echo "Backup file: $BACKUP_FILE"
    echo "========================================"
} | tee -a "$LOG_FILE"

SQL_QUERY="
SET NOCOUNT ON;

-- Never overwrite an existing scratch database
IF DB_ID(N'$VERIFY_DB_ESCAPED') IS NOT NULL
BEGIN
    THROW 50001, 'Scratch database already exists. Aborting restore.', 1;
END;

-- Restore backup to separate physical files
RESTORE DATABASE [$VERIFY_DB_ESCAPED]
FROM DISK = N'$BACKUP_FILE_SQL'
WITH
    MOVE N'AdventureWorks2022' TO N'$DATA_FILE_SQL',
    MOVE N'AdventureWorks2022_log' TO N'$LOG_DATA_FILE_SQL',
    RECOVERY,
    CHECKSUM,
    STATS = 10;

PRINT 'RESTORE DATABASE completed successfully.';

-- Run database integrity check
DBCC CHECKDB (N'$VERIFY_DB_ESCAPED')
WITH ALL_ERRORMSGS;

IF @@ERROR <> 0
BEGIN
    THROW 50002, 'DBCC CHECKDB reported an error.', 1;
END;

PRINT 'DBCC CHECKDB completed successfully.';

-- Validate a known table
SELECT COUNT_BIG(*) AS SalesOrderDetailRows
FROM [$VERIFY_DB_ESCAPED].Sales.SalesOrderDetail;

-- Remove scratch database after successful validation
ALTER DATABASE [$VERIFY_DB_ESCAPED]
SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

DROP DATABASE [$VERIFY_DB_ESCAPED];

PRINT 'Scratch database cleanup completed.';
"

# Execute restore, integrity check and cleanup
if sqlcmd -S "$SQL_SERVER" -U "$SQL_USER" -C -b -Q "$SQL_QUERY" 2>&1 | tee -a "$LOG_FILE"; then

    END_SECONDS="$(date +%s)"
    DURATION=$((END_SECONDS - START_SECONDS))

    {
        echo
        echo "RESULT: SUCCESS"
        echo "Restore and integrity verification passed."
        echo "Scratch database cleaned up."
        echo "Restore test duration: ${DURATION} seconds"
        echo "Completed: $(date)"
    } | tee -a "$LOG_FILE"

else
    STATUS=$?

    {
        echo
        echo "RESULT: FAILED"
        echo "Exit status: $STATUS"
        echo "Scratch database, if created, has been left for investigation."
        echo "Failed: $(date)"
    } | tee -a "$LOG_FILE"

    exit "$STATUS"
fi
