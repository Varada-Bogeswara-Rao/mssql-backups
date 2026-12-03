#!/usr/bin/env bash

# Load SQL Server credentials securely
CRED_FILE="${CRED_FILE:-$HOME/.mssql_creds}"

if [[ ! -r "$CRED_FILE" ]]; then
    echo "ERROR: Credentials file missing or unreadable: $CRED_FILE" >&2
    return 1
fi

if [[ "$(stat -c %a "$CRED_FILE")" != "600" ]]; then
    echo "ERROR: Credentials file must have permissions 600." >&2
    return 1
fi

source "$CRED_FILE"

: "${SQLCMDPASSWORD:?SQLCMDPASSWORD missing in credentials file}"

export SQLCMDPASSWORD
