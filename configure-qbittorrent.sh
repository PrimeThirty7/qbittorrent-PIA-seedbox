#!/usr/bin/env bash

set -Eeuo pipefail

CONFIG="$HOME/secrets/qbittorrent.conf"
QBT_URL="http://127.0.0.1:8080"

log() {
    echo "[$(date '+%F %T')] $*"
}

fail() {
    log "ERROR: $*"
    exit 1
}

# Load configuration
[[ -f "$CONFIG" ]] || fail "Configuration file missing: $CONFIG"
PREFERENCES=$(jq -c . ~/secrets/qbittorrent-preferences.json) || fail "JSON not loaded."
source "$CONFIG"

: "${QBT_USER:?Missing QBT_USER}"
: "${QBT_PASS:?Missing QBT_PASS}"

# Dependencies
for cmd in curl jq; do
    command -v "$cmd" >/dev/null 2>&1 ||
        fail "Missing dependency: $cmd"
done

COOKIE_FILE=$(mktemp)
trap 'rm -f "$COOKIE_FILE"' EXIT

log "Connecting to qBittorrent"


# Authenticate
LOGIN_BODY=$(mktemp)

LOGIN_STATUS=$(curl -sS \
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

LOGIN=$(<"$LOGIN_BODY")
rm -f "$LOGIN_BODY"

if [[ "$LOGIN_STATUS" == "204" ]] ||
   [[ "$LOGIN_STATUS" == "200" && "$LOGIN" == "Ok." ]]; then
    log "Authentication successful"
else
    fail "Authentication rejected (HTTP $LOGIN_STATUS): $LOGIN"
fi








## Set default download directory
#PREFERENCES=$(jq -nc \
#    --arg path "$DOWNLOAD_PATH" \
#    '{save_path:$path}')

curl -fsS \
    --connect-timeout 5 \
    --max-time 15 \
    -b "$COOKIE_FILE" \
    -H "Referer: $QBT_URL" \
    --data-urlencode "json=$PREFERENCES" \
    "$QBT_URL/api/v2/app/setPreferences" >/dev/null ||
    fail "Failed to update preferences"

# Verify
RESULT=$(curl -fsS \
    --connect-timeout 5 \
    --max-time 15 \
    -b "$COOKIE_FILE" \
    -H "Referer: $QBT_URL" \
    "$QBT_URL/api/v2/app/preferences") ||
    fail "Failed to retrieve preferences"

# Logout
curl -fsS \
    --max-time 10 \
    -X POST \
    -b "$COOKIE_FILE" \
    -H "Referer: $QBT_URL" \
    "$QBT_URL/api/v2/auth/logout" >/dev/null || true

log "Configuration completed successfully"
exit 0
