#!/usr/bin/env bash

echo "=================================="
echo " SQL Server Connection Test"
echo "=================================="

sqlcmd -S localhost -U labuser -C -b \
    -Q "SET NOCOUNT ON; SELECT @@SERVERNAME AS ServerName, DB_NAME() AS CurrentDatabase;"

if [ $? -eq 0 ]; then
    echo "SUCCESS: SQL Server connection established."
else
    echo "ERROR: SQL Server connection failed."
    exit 1
fi

echo "Connection test completed."
