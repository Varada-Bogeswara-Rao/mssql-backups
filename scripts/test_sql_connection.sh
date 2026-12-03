#!/usr/bin/env bash

set -Eeuo pipefail

# Ensure SQL Server tools are available
export PATH="$PATH:/opt/mssql-tools18/bin"

# Locate project and load configuration
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

source "$PROJECT_DIR/config/backup.conf"
source "$SCRIPT_DIR/common.sh" || exit 1

echo "=================================="
echo " SQL Server Connection Test"
echo "=================================="

if sqlcmd -S "$SQL_SERVER" -U "$SQL_USER" -C -b \
    -Q "SET NOCOUNT ON; SELECT @@SERVERNAME AS ServerName, DB_NAME() AS CurrentDatabase;"
then
    echo "SUCCESS: SQL Server connection established."
else
    echo "ERROR: SQL Server connection failed."
    exit 1
fi

echo "Connection test completed."
