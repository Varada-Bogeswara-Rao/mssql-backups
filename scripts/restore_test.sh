
#!/usr/bin/env bash

set -Eeuo pipefail

# Ensure SQL Server tools are available in cron environments
export PATH="$PATH:/opt/mssql-tools18/bin"

# Locate project and load configuration
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

source "$PROJECT_DIR/config/backup.conf"
source "$SCRIPT_DIR/common.sh" || exit 1

# Validate configuration
: "${SQL_SERVER:?SQL_SERVER is not set}"
: "${SQL_USER:?SQL_USER is not set}"
: "${DATABASE:?DATABASE is not set}"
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

# SQL execution helper
run_sql() {
    sqlcmd -S "$SQL_SERVER" -U "$SQL_USER" -C -b \
        -Q "$1" 2>&1 | tee -a "$LOG_FILE"
}

# Run one step and stop immediately if it fails
run_step() {
    local STEP_NAME="$1"
    local SQL_QUERY="$2"
    local STATUS

    if run_sql "$SQL_QUERY"; then
        return 0
    else
        STATUS=$?

        {
            echo
            echo "RESULT: FAILED"
            echo "Failed step: $STEP_NAME"
            echo "Exit status: $STATUS"
            echo "Scratch database, if created, retained for investigation."
            echo "Failed: $(date)"
        } | tee -a "$LOG_FILE"

        exit "$STATUS"
    fi
}

START_SECONDS=$SECONDS

{
    echo "========================================"
    echo "SQL Server restore verification test"
    echo "Started: $(date)"
    echo "Source database: $DATABASE"
    echo "Scratch database: $VERIFY_DATABASE"
    echo "Backup file: $BACKUP_FILE"
    echo "========================================"
} | tee -a "$LOG_FILE"

# Step 1: Refuse to overwrite an existing scratch database
run_step "Scratch database pre-check" "
SET NOCOUNT ON;

IF DB_ID(N'$VERIFY_DB_ESCAPED') IS NOT NULL
BEGIN
    THROW 50001, 'Scratch database already exists. Aborting restore.', 1;
END;

PRINT 'Scratch database pre-check passed.';
"

# Step 2: Restore backup
R0=$SECONDS

run_step "Database restore" "
RESTORE DATABASE [$VERIFY_DB_ESCAPED]
FROM DISK = N'$BACKUP_FILE_SQL'
WITH
    MOVE N'AdventureWorks2022' TO N'$DATA_FILE_SQL',
    MOVE N'AdventureWorks2022_log' TO N'$LOG_DATA_FILE_SQL',
    RECOVERY,
    CHECKSUM,
    STATS = 10;
"

RESTORE_SECS=$((SECONDS - R0))

echo "RESTORE_DURATION_SECONDS=$RESTORE_SECS" | tee -a "$LOG_FILE"

# Step 3: Check database integrity
C0=$SECONDS

run_step "DBCC CHECKDB" "
DBCC CHECKDB (N'$VERIFY_DB_ESCAPED')
WITH ALL_ERRORMSGS;
"

CHECKDB_SECS=$((SECONDS - C0))

echo "CHECKDB_DURATION_SECONDS=$CHECKDB_SECS" | tee -a "$LOG_FILE"

# Step 4: Validate a known table
run_step "Row count validation" "
SET NOCOUNT ON;

SELECT COUNT_BIG(*) AS SalesOrderDetailRows
FROM [$VERIFY_DB_ESCAPED].Sales.SalesOrderDetail;
"

# Step 5: Clean up scratch database after successful validation
run_step "Scratch database cleanup" "
ALTER DATABASE [$VERIFY_DB_ESCAPED]
SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

DROP DATABASE [$VERIFY_DB_ESCAPED];

PRINT 'Scratch database cleanup completed.';
"

END_SECONDS=$SECONDS
DURATION=$((END_SECONDS - START_SECONDS))

{
    echo
    echo "RESULT: SUCCESS"
    echo "Restore and integrity verification passed."
    echo "Scratch database cleaned up."
    echo "Restore duration: ${RESTORE_SECS} seconds"
    echo "CHECKDB duration: ${CHECKDB_SECS} seconds"
    echo "Total restore test duration: ${DURATION} seconds"
    echo "Completed: $(date)"
} | tee -a "$LOG_FILE"
