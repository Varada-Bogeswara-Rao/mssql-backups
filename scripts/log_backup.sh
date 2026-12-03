
#!/usr/bin/env bash

set -Eeuo pipefail

# Ensure SQL Server tools are available in cron environments
export PATH="$PATH:/opt/mssql-tools18/bin"

# Locate project and load configuration
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

source "$PROJECT_DIR/config/backup.conf"
source "$SCRIPT_DIR/common.sh" || exit 1

# Validate required configuration
: "${SQL_SERVER:?SQL_SERVER is not set}"
: "${SQL_USER:?SQL_USER is not set}"
: "${DATABASE:?DATABASE is not set}"
: "${BACKUP_DIR:?BACKUP_DIR is not set}"
: "${LOG_DIR:?LOG_DIR is not set}"

# Check required command
if ! command -v sqlcmd >/dev/null 2>&1; then
    echo "ERROR: sqlcmd is not installed or not in PATH."
    exit 1
fi

mkdir -p "$LOG_DIR"

# Generate unique filenames
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
BACKUP_FILE="${BACKUP_DIR}/${DATABASE}_LOG_${TIMESTAMP}.trn"
LOG_FILE="${LOG_DIR}/log_backup_${TIMESTAMP}.log"

# Escape SQL identifier and file path
DB_ESCAPED="${DATABASE//]/]]}"
BACKUP_FILE_SQL="${BACKUP_FILE//\'/\'\'}"

# Log execution details
{
    echo "========================================"
    echo "SQL Server transaction-log backup"
    echo "Started: $(date)"
    echo "Server: $SQL_SERVER"
    echo "Database: $DATABASE"
    echo "Backup file: $BACKUP_FILE"
    echo "========================================"
} | tee -a "$LOG_FILE"

SQL_QUERY="
BACKUP LOG [$DB_ESCAPED]
TO DISK = N'$BACKUP_FILE_SQL'
WITH COMPRESSION, CHECKSUM, STATS = 10;

RESTORE VERIFYONLY
FROM DISK = N'$BACKUP_FILE_SQL'
WITH CHECKSUM;
"

# Execute backup and verification
if sqlcmd -S "$SQL_SERVER" -U "$SQL_USER" -C -b -Q "$SQL_QUERY" 2>&1 | tee -a "$LOG_FILE"; then
    {
        echo
        echo "RESULT: SUCCESS"
        echo "Transaction-log backup and RESTORE VERIFYONLY completed successfully."
        echo "Completed: $(date)"
        echo "Backup file: $BACKUP_FILE"
    } | tee -a "$LOG_FILE"
else
    STATUS=$?

    {
        echo
        echo "RESULT: FAILED"
        echo "Exit status: $STATUS"
        echo "Failed: $(date)"
    } | tee -a "$LOG_FILE"

    exit "$STATUS"
fi

