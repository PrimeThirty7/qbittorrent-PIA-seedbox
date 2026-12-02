
#!/usr/bin/env bash

set -Eeuo pipefail

CONFIG="$HOME/secrets/qbittorrent.conf"
QBT_URL="http://127.0.0.1:8080"

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

# Load credentials
[[ -f "$CONFIG" ]] || fail "Configuration file missing"

source "$CONFIG"

: "${QBT_USER:?Missing QBT_USER}"
: "${QBT_PASS:?Missing QBT_PASS}"

command -v curl >/dev/null || fail "curl is required"
command -v jq >/dev/null || fail "jq is required"

COOKIE_FILE=$(mktemp)
LOGIN_BODY=$(mktemp)

cleanup() {
    curl -fsS -X POST \
        -b "$COOKIE_FILE" \
        -H "Referer: $QBT_URL" \
        "$QBT_URL/api/v2/auth/logout" \
        >/dev/null 2>&1 || true

    rm -f "$COOKIE_FILE" "$LOGIN_BODY"
}

trap cleanup EXIT

echo "Connecting to qBittorrent..."

# Authenticate
STATUS=$(curl -sS \
    --connect-timeout 5 \
    --max-time 15 \
    -o "$LOGIN_BODY" \
    -w "%{http_code}" \
    -c "$COOKIE_FILE" \
    -H "Referer: $QBT_URL" \
    --data-urlencode "username=$QBT_USER" \
    --data-urlencode "password=$QBT_PASS" \
    "$QBT_URL/api/v2/auth/login") ||
    fail "Authentication request failed"

RESPONSE=$(<"$LOGIN_BODY")

if [[ "$STATUS" != "204" ]] &&
   [[ "$STATUS" != "200" || "$RESPONSE" != "Ok." ]]; then
    fail "Authentication failed (HTTP $STATUS)"
fi

echo "Authentication successful"
echo

# Application version
echo "========================================"
echo "APPLICATION INFORMATION"
echo "========================================"

curl -fsS -b "$COOKIE_FILE" \
    "$QBT_URL/api/v2/app/version"

echo
echo

echo "WebAPI version:"
curl -fsS -b "$COOKIE_FILE" \
    "$QBT_URL/api/v2/app/webapiVersion"

echo
echo

# Retrieve all preferences
echo "========================================"
echo "APPLICATION PREFERENCES"
echo "========================================"

PREFERENCES=$(curl -fsS \
    --max-time 15 \
    -b "$COOKIE_FILE" \
    -H "Referer: $QBT_URL" \
    "$QBT_URL/api/v2/app/preferences") ||
    fail "Unable to retrieve preferences"

jq -S . <<< "$PREFERENCES"

echo
echo "========================================"
echo "REPORT COMPLETE"
echo "========================================"

