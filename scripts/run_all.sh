#!/usr/bin/env bash

set -Eeuo pipefail

# Ensure required commands are available in cron environments
export PATH="$PATH:/usr/bin:/bin:/opt/mssql-tools18/bin"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

LOCK_FILE="/tmp/mssql-backup-verify.lock"

# Validate requested backup mode
MODE="${1:-}"

case "$MODE" in
    full)
        BACKUP_SCRIPT="$SCRIPT_DIR/backup.sh"
        ;;
    diff)
        BACKUP_SCRIPT="$SCRIPT_DIR/differential_backup.sh"
        ;;
    log)
        BACKUP_SCRIPT="$SCRIPT_DIR/log_backup.sh"
        ;;
    *)
        echo "Usage: $0 {full|diff|log}"
        exit 2
        ;;
esac

# Check required commands
if ! command -v flock >/dev/null 2>&1; then
    echo "RESULT: FAILED - flock command not found"
    exit 1
fi

# Acquire non-blocking lock to prevent overlapping backup jobs
exec 9>"$LOCK_FILE"

if ! flock -n 9; then
    echo "RESULT: SKIPPED - another backup job is running"
    exit 1
fi

# Execute selected backup script
if "$BACKUP_SCRIPT"; then
    echo "RESULT: SUCCESS - mode=$MODE"
else
    STATUS=$?
    echo "RESULT: FAILED - mode=$MODE exit_status=$STATUS"
    exit "$STATUS"
fi
