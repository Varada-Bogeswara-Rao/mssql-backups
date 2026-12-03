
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
: "${VERIFY_DATABASE:?VERIFY_DATABASE is not set}"
: "${DATA_DIR:?DATA_DIR is not set}"
: "${LOG_DIR:?LOG_DIR is not set}"

# Require full, differential and log backup paths
if [[ $# -ne 3 ]]; then
    echo "Usage: $0 /path/full.bak /path/differential.bak /path/log.trn"
    exit 1
fi

FULL_BACKUP="$1"
DIFF_BACKUP="$2"
LOG_BACKUP="$3"

for BACKUP_FILE in "$FULL_BACKUP" "$DIFF_BACKUP" "$LOG_BACKUP"; do
    if [[ "$BACKUP_FILE" != /* ]]; then
        echo "ERROR: All backup paths must be absolute."
        exit 1
    fi
done

# Check required command
if ! command -v sqlcmd >/dev/null 2>&1; then
    echo "ERROR: sqlcmd is not installed or not in PATH."
    exit 1
fi

mkdir -p "$LOG_DIR"

# Generate unique scratch filenames and log
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="$LOG_DIR/restore_chain_test_${TIMESTAMP}.log"

DATA_FILE="${DATA_DIR}/${VERIFY_DATABASE}_${TIMESTAMP}.mdf"
LOG_DATA_FILE="${DATA_DIR}/${VERIFY_DATABASE}_${TIMESTAMP}_log.ldf"

# Escape SQL identifiers and string values
VERIFY_DB_ESCAPED="${VERIFY_DATABASE//]/]]}"

FULL_BACKUP_SQL="${FULL_BACKUP//\'/\'\'}"
DIFF_BACKUP_SQL="${DIFF_BACKUP//\'/\'\'}"
LOG_BACKUP_SQL="${LOG_BACKUP//\'/\'\'}"
DATA_FILE_SQL="${DATA_FILE//\'/\'\'}"
LOG_DATA_FILE_SQL="${LOG_DATA_FILE//\'/\'\'}"

# Execute one SQL operation and preserve its exit status through tee
run_sql() {
    sqlcmd -S "$SQL_SERVER" -U "$SQL_USER" -C -b -Q "$1" 2>&1 | tee -a "$LOG_FILE"
}

# Stop immediately when an individual operation fails
run_step() {
    local STEP_NAME="$1"
    local SQL_QUERY="$2"
    local STATUS

    echo
    echo "STEP: $STEP_NAME" | tee -a "$LOG_FILE"

    if run_sql "$SQL_QUERY"; then
        echo "STEP RESULT: SUCCESS - $STEP_NAME" | tee -a "$LOG_FILE"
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
    echo "SQL Server full + differential + log restore test"
    echo "Started: $(date)"
    echo "Scratch database: $VERIFY_DATABASE"
    echo "Full backup: $FULL_BACKUP"
    echo "Differential backup: $DIFF_BACKUP"
    echo "Log backup: $LOG_BACKUP"
    echo "========================================"
} | tee -a "$LOG_FILE"

# Step 1: Ensure no previous scratch database exists
run_step "Scratch database pre-check" "
SET NOCOUNT ON;

IF DB_ID(N'$VERIFY_DB_ESCAPED') IS NOT NULL
BEGIN
    THROW 50001, 'Scratch database already exists. Aborting restore.', 1;
END;

PRINT 'Scratch database pre-check passed.';
"

# Step 2: Restore full backup and leave database in RESTORING state
RESTORE_START=$SECONDS

run_step "Full backup restore (NORECOVERY)" "
RESTORE DATABASE [$VERIFY_DB_ESCAPED]
FROM DISK = N'$FULL_BACKUP_SQL'
WITH
    MOVE N'AdventureWorks2022' TO N'$DATA_FILE_SQL',
    MOVE N'AdventureWorks2022_log' TO N'$LOG_DATA_FILE_SQL',
    NORECOVERY,
    CHECKSUM,
    STATS = 10;
"

# Step 3: Apply differential backup and remain in RESTORING state
run_step "Differential backup restore (NORECOVERY)" "
RESTORE DATABASE [$VERIFY_DB_ESCAPED]
FROM DISK = N'$DIFF_BACKUP_SQL'
WITH
    NORECOVERY,
    CHECKSUM,
    STATS = 10;
"

# Step 4: Apply transaction log and bring database online
run_step "Transaction-log backup restore (RECOVERY)" "
RESTORE LOG [$VERIFY_DB_ESCAPED]
FROM DISK = N'$LOG_BACKUP_SQL'
WITH
    RECOVERY,
    CHECKSUM,
    STATS = 10;
"

RESTORE_DURATION=$((SECONDS - RESTORE_START))

echo "RESTORE_CHAIN_DURATION_SECONDS=$RESTORE_DURATION" | tee -a "$LOG_FILE"

# Step 5: Run integrity check separately
CHECKDB_START=$SECONDS

run_step "Database integrity check (DBCC CHECKDB)" "
DBCC CHECKDB (N'$VERIFY_DB_ESCAPED')
WITH ALL_ERRORMSGS;
"

CHECKDB_DURATION=$((SECONDS - CHECKDB_START))

echo "CHECKDB_DURATION_SECONDS=$CHECKDB_DURATION" | tee -a "$LOG_FILE"

# Step 6: Verify both recovery-chain markers
run_step "Recovery-chain marker validation" "
SET NOCOUNT ON;

SELECT TestID, Marker, CreatedAt
FROM [$VERIFY_DB_ESCAPED].dbo.BackupChainTest
ORDER BY TestID;

IF
(
    SELECT COUNT(*)
    FROM [$VERIFY_DB_ESCAPED].dbo.BackupChainTest
    WHERE Marker IN
    (
        'AFTER_FULL_BEFORE_DIFFERENTIAL',
        'AFTER_DIFFERENTIAL_BEFORE_LOG'
    )
) <> 2
BEGIN
    THROW 50002, 'Recovery-chain marker validation failed.', 1;
END;

PRINT 'Both recovery-chain markers were recovered successfully.';
"

# Step 7: Clean up only after all verification steps pass
run_step "Scratch database cleanup" "
ALTER DATABASE [$VERIFY_DB_ESCAPED]
SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

DROP DATABASE [$VERIFY_DB_ESCAPED];

PRINT 'Scratch database cleanup completed.';
"

TOTAL_DURATION=$((SECONDS - START_SECONDS))

{
    echo
    echo "RESULT: SUCCESS"
    echo "Full + differential + log restore passed."
    echo "DBCC CHECKDB passed."
    echo "Both recovery-chain markers were verified."
    echo "Scratch database cleaned up."
    echo "Restore-chain duration: ${RESTORE_DURATION} seconds"
    echo "CHECKDB duration: ${CHECKDB_DURATION} seconds"
    echo "Total duration: ${TOTAL_DURATION} seconds"
    echo "Completed: $(date)"
} | tee -a "$LOG_FILE"

