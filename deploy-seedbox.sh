#!/usr/bin/env bash

set -Eeuo pipefail

# ============================================================
# Take 2 - Seedbox Deployment
# Debian / Ubuntu / Docker / binhex-qBittorrentVPN / PIA
# ============================================================

SCRIPT_NAME="$(basename "$0")"
HOST_IP=$(hostname -I | awk '{print $1}')

# ------------------------------------------------------------
# Configuration defaults
# Values may be overridden through environment variables.
# ------------------------------------------------------------

SEEDBOX_USER="${SEEDBOX_USER:-qbt}"
DOWNLOAD_PATH="${DOWNLOAD_PATH:-/mnt/downloads}"
INSTALL_DIR="${INSTALL_DIR:-/home/${SEEDBOX_USER}/seedbox}"
VIRTIOFS_TAG="${VIRTIOFS_TAG:-Unraid}"

VPN_PROVIDER="${VPN_PROVIDER:-pia}"
VPN_CLIENT="${VPN_CLIENT:-openvpn}"
VPN_LOCATION="${VPN_LOCATION:-netherlands}"

WEBUI_PORT="${WEBUI_PORT:-8080}"

LAN_NETWORK="${LAN_NETWORK:-192.168.1.0/24}"

# ------------------------------------------------------------
# Logging
# ------------------------------------------------------------

log() {
    printf '[INFO] %s\n' "$*"
}

warn() {
    printf '[WARN] %s\n' "$*" >&2
}

die() {
    printf '[ERROR] %s\n' "$*" >&2
    exit 1
}

# ------------------------------------------------------------
# Preflight
# ------------------------------------------------------------

preflight() {
    log "Running preflight checks..."

    [[ $EUID -eq 0 ]] || die "This script must be run as root."

    [[ -f /etc/os-release ]] || die "/etc/os-release not found."

    source /etc/os-release

    case "${ID:-}" in
        debian|ubuntu)
            ;;
        *)
            die "Unsupported operating system: ${ID:-unknown}"
            ;;
    esac

    log "Operating system: ${PRETTY_NAME}"
    log "Preflight checks passed."
}

validate_config() {
    log "Validating configuration..."
    local prefix

    [[ "$SEEDBOX_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] \
        || die "Invalid username: ${SEEDBOX_USER}"

    [[ "$WEBUI_PORT" =~ ^[0-9]+$ ]] \
        || die "Invalid WebUI port: ${WEBUI_PORT}"

    (( WEBUI_PORT >= 1024 && WEBUI_PORT <= 65535 )) \
        || die "WebUI port must be between 1024 and 65535."

    [[ "$DOWNLOAD_PATH" == /* ]] \
        || die "Download path must be an absolute path."

    [[ "$INSTALL_DIR" == /* ]] \
        || die "Installation directory must be an absolute path."

    if [[ "$LAN_NETWORK" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)/([0-9]+)$ ]]; then
        for octet in "${BASH_REMATCH[@]:1:4}"; do
            (( 10#$octet <= 255 )) \
                || die "Invalid IPv4 address in LAN_NETWORK."
        done

        prefix="${BASH_REMATCH[5]}"

        (( 10#$prefix <= 32 )) \
            || die "LAN_NETWORK prefix must be between 0 and 32."
    else
        die "LAN_NETWORK must be specified as a valid IPv4 CIDR."
    fi

    log "Configuration validation passed."
}

ensure_user() {
    log "Checking seedbox user..."

    if id "$SEEDBOX_USER" &>/dev/null; then
        log "User '${SEEDBOX_USER}' already exists."
    else
        log "Creating user '${SEEDBOX_USER}'..."

        useradd --create-home --shell /bin/bash "$SEEDBOX_USER" \
            || die "Failed to create user '${SEEDBOX_USER}'."

        log "User '${SEEDBOX_USER}' created successfully."
    fi
}

ensure_install_dir() {
    log "Checking installation directory..."

    if [[ ! -d "$INSTALL_DIR" ]]; then
        log "Creating ${INSTALL_DIR}..."
        mkdir -p "$INSTALL_DIR" \
            || die "Failed to create installation directory."
    fi

    chown "$SEEDBOX_USER:$SEEDBOX_USER" "$INSTALL_DIR" \
        || die "Failed to set ownership of installation directory."

    log "Installation directory ready: ${INSTALL_DIR}"
}

ensure_download_mount() {
    log "Configuring download mount..."

    # Create mount point if necessary
    mkdir -p "$DOWNLOAD_PATH" \
        || die "Failed to create mount point: ${DOWNLOAD_PATH}"

    # Check for fstab entries for this mount point
    FSTAB_ENTRY=$(awk -v mount="$DOWNLOAD_PATH" '$2 == mount {print}' /etc/fstab)
    FSTAB_COUNT=$(awk -v mount="$DOWNLOAD_PATH" '$2 == mount {count++} END {print count+0}' /etc/fstab)

    [[ "$FSTAB_COUNT" -le 1 ]] \
        || die "Multiple fstab entries found for ${DOWNLOAD_PATH}."

    if [[ -n "$FSTAB_ENTRY" ]]; then
        log "Existing fstab entry found."

        FSTAB_SOURCE=$(awk '{print $1}' <<< "$FSTAB_ENTRY")
        FSTAB_TYPE=$(awk '{print $3}' <<< "$FSTAB_ENTRY")

        [[ "$FSTAB_SOURCE" == "$VIRTIOFS_TAG" && "$FSTAB_TYPE" == "virtiofs" ]] \
            || die "Existing fstab entry for ${DOWNLOAD_PATH} does not match expected VirtIOFS configuration."
    else
        log "Adding VirtIOFS entry to /etc/fstab..."

        cp /etc/fstab /etc/fstab.backup.$(date +%Y%m%d-%H%M%S) \
            || die "Failed to back up /etc/fstab."

        printf '%s %s virtiofs defaults 0 0\n' \
            "$VIRTIOFS_TAG" "$DOWNLOAD_PATH" >> /etc/fstab
    fi

    # Check whether the mount is already present
    if mountpoint -q "$DOWNLOAD_PATH"; then
        log "Download path is already mounted. Skipping mount operation."

        MOUNT_INFO=$(findmnt --mountpoint "$DOWNLOAD_PATH" -n -o SOURCE,FSTYPE)

        [[ -n "$MOUNT_INFO" ]] \
            || die "Unable to verify existing mount at ${DOWNLOAD_PATH}."

        while IFS= read -r MOUNT_LINE; do
            MOUNT_SOURCE=$(awk '{print $1}' <<< "$MOUNT_LINE")
            MOUNT_TYPE=$(awk '{print $2}' <<< "$MOUNT_LINE")

            [[ "$MOUNT_SOURCE" == "$VIRTIOFS_TAG" && "$MOUNT_TYPE" == "virtiofs" ]] \
                || die "Unexpected mount detected at ${DOWNLOAD_PATH}."
        done <<< "$MOUNT_INFO"

    else
        log "Mounting ${DOWNLOAD_PATH}..."

        mount "$DOWNLOAD_PATH" \
            || die "Failed to mount ${DOWNLOAD_PATH}."
    fi

    # Verify mount
    mountpoint -q "$DOWNLOAD_PATH" \
        || die "${DOWNLOAD_PATH} is not mounted."

    # Verify write access as the seedbox user
    if ! runuser -u "$SEEDBOX_USER" -- test -w "$DOWNLOAD_PATH"; then
        die "User '${SEEDBOX_USER}' cannot write to ${DOWNLOAD_PATH}."
    fi

    log "Download mount is configured, mounted and writable by ${SEEDBOX_USER}."
}

install_dependencies() {
    log "Installing Docker and Docker Compose..."

    apt-get update \
        || die "Failed to update package lists."

    apt-get install -y docker.io docker-compose curl unzip \
        || die "Failed to install Docker and Docker Compose."

    log "Docker and Docker Compose installed successfully."
}

ensure_docker_service() {
    log "Ensuring Docker service is enabled and running..."

    systemctl enable docker \
        || die "Failed to enable Docker service."

    systemctl start docker \
        || die "Failed to start Docker service."

    systemctl is-active --quiet docker \
        || die "Docker service is not active."

    log "Docker service is running and enabled."
}

ensure_config_dirs() {
    log "Preparing configuration directories..."

    mkdir -p \
        "${INSTALL_DIR}/config/openvpn" \
        "${INSTALL_DIR}/config/qBittorrent/config" \
        "${INSTALL_DIR}/config/qBittorrent/rss" \
        || die "Failed to create configuration directories."

    chown -R "${SEEDBOX_USER}:${SEEDBOX_USER}" "${INSTALL_DIR}/config" \
        || die "Failed to set configuration directory ownership."

    log "Configuration directories prepared."
}

ensure_env_file() {

    local env_file="${INSTALL_DIR}/.env"
    local vpn_dir="${INSTALL_DIR}/config/openvpn"
    local credentials_file="${vpn_dir}/credentials.conf"

    log "Checking VPN credentials file..."

    if [[ -f "$env_file" ]]; then

        log "Existing .env file found. Preserving contents."

        chown "${SEEDBOX_USER}:${SEEDBOX_USER}" "$env_file" \
            || die "Failed to set .env file ownership."

        chmod 600 "$env_file" \
            || die "Failed to secure .env file permissions."

        if [[ -f "$credentials_file" ]]; then
            chmod 600 "$credentials_file"
            chown "${SEEDBOX_USER}:${SEEDBOX_USER}" "$credentials_file"
            log "Existing OpenVPN credentials file secured."
            return
        fi

        warn "OpenVPN credentials file is missing."
        echo "Please re-enter your VPN credentials to generate it."

    fi

    echo
    echo "Enter VPN credentials for provider: ${VPN_PROVIDER}"
    echo "Input will be hidden where appropriate."
    echo

    read -r -p "VPN username: " vpn_user
    read -r -s -p "VPN password: " vpn_pass
    echo

    [[ -n "$vpn_user" ]] || die "VPN username cannot be empty."
    [[ -n "$vpn_pass" ]] || die "VPN password cannot be empty."

    [[ "$vpn_user" != *$'\n'* && "$vpn_pass" != *$'\n'* ]] \
        || die "Credentials cannot contain newlines."

    # Escape values for Docker Compose .env syntax

    vpn_user_escaped="${vpn_user//\\/\\\\}"
    vpn_user_escaped="${vpn_user_escaped//\'/\\\'}"

    vpn_pass_escaped="${vpn_pass//\\/\\\\}"
    vpn_pass_escaped="${vpn_pass_escaped//\'/\\\'}"

    if [[ ! -f "$env_file" ]]; then

        {
            printf "VPN_USER='%s'\n" "$vpn_user_escaped"
            printf "VPN_PASS='%s'\n" "$vpn_pass_escaped"
        } > "$env_file" \
            || die "Failed to create credentials file."

        chmod 600 "$env_file"
        chown "${SEEDBOX_USER}:${SEEDBOX_USER}" "$env_file"

    fi

    # Create OpenVPN credentials file

    printf '%s\n%s\n' "$vpn_user" "$vpn_pass" \
        > "$credentials_file" \
        || die "Failed to create OpenVPN credentials file."

    chmod 600 "$credentials_file"
    chown "${SEEDBOX_USER}:${SEEDBOX_USER}" "$credentials_file"

    unset vpn_user vpn_pass vpn_user_escaped vpn_pass_escaped

    log "VPN credentials files created and protected."

}

generate_compose() {
    local compose_file="${INSTALL_DIR}/docker-compose.yml"

    log "Generating Docker Compose configuration..."

    if [[ -f "$compose_file" ]]; then
        cp "$compose_file" "${compose_file}.backup.$(date +%Y%m%d-%H%M%S)" \
            || die "Failed to back up existing Compose file."

        log "Existing Compose file backed up."
    fi

    local user_id
    local group_id

    user_id=$(id -u "$SEEDBOX_USER")
    group_id=$(id -g "$SEEDBOX_USER")

    cat > "$compose_file" <<EOF
services:
  qbittorrentvpn:
    image: binhex/arch-qbittorrentvpn:latest
    container_name: qbittorrentvpn
    restart: unless-stopped

    cap_add:
      - NET_ADMIN

    ports:
      - "${WEBUI_PORT}:${WEBUI_PORT}"

    volumes:
      - ${DOWNLOAD_PATH}:${DOWNLOAD_PATH}
      - ./config:/config
      - /etc/localtime:/etc/localtime:ro

    environment:
      VPN_ENABLED: "yes"
      VPN_PROV: "${VPN_PROVIDER}"
      VPN_CLIENT: "${VPN_CLIENT}"
      VPN_USER: "\${VPN_USER}"
      VPN_PASS: "\${VPN_PASS}"

      STRICT_PORT_FORWARD: "yes"

      LAN_NETWORK: "${LAN_NETWORK}"
      NAME_SERVERS: "84.200.69.80,37.235.1.174,1.1.1.1,37.235.1.177,84.200.70.40,1.0.0.1"

      WEBUI_PORT: "${WEBUI_PORT}"

      ENABLE_PRIVOXY: "no"
      ENABLE_SOCKS: "no"
      ENABLE_STARTUP_SCRIPTS: "no"

      DEBUG: "false"
      UMASK: "002"
      PUID: "${user_id}"
      PGID: "${group_id}"
EOF

    [[ -s "$compose_file" ]] \
        || die "Compose file generation failed."

    chown "$SEEDBOX_USER:$SEEDBOX_USER" "$compose_file"
    chmod 600 "$compose_file"

    log "Docker Compose configuration generated."
}

acquire_openvpn_files() {
    local vpn_dir="${INSTALL_DIR}/config/openvpn"
    local archive_url="https://www.privateinternetaccess.com/openvpn/openvpn.zip"
    local selected_ovpn="${VPN_LOCATION}.ovpn"
    local tmpdir

    log "Checking VPN configuration files..."

    # If a complete configuration already exists, preserve it.
    if [[ -f "${vpn_dir}/${selected_ovpn}" ]] &&
       [[ -f "${vpn_dir}/ca.rsa.2048.crt" ]] &&
       [[ -f "${vpn_dir}/crl.rsa.2048.pem" ]]; then
        log "Required VPN files already exist. Preserving them."
        return 0
    fi

    # Refuse to partially overwrite an existing configuration.
    if [[ -n "$(find "$vpn_dir" -maxdepth 1 -type f \
        \( -name '*.ovpn' -o -name 'ca.rsa.2048.crt' \
        -o -name 'crl.rsa.2048.pem' \) -print -quit)" ]]; then
        die "Incomplete VPN configuration exists. Refusing to overwrite existing files."
    fi

    log "Downloading PIA OpenVPN configuration archive..."

    tmpdir="$(mktemp -d)"

    if ! curl -fsSL --retry 2 \
        -o "${tmpdir}/openvpn.zip" "$archive_url"; then
        rm -rf "$tmpdir"
        die "Failed to download PIA OpenVPN archive."
    fi

    if ! unzip -q "${tmpdir}/openvpn.zip" -d "${tmpdir}/extracted"; then
        rm -rf "$tmpdir"
        die "Failed to extract PIA OpenVPN archive."
    fi

    # Verify the requested location exists in the archive.
    if [[ ! -f "${tmpdir}/extracted/${selected_ovpn}" ]]; then
        rm -rf "$tmpdir"
        die "VPN location '${VPN_LOCATION}' was not found in the PIA archive."
    fi

    # Verify required supporting files.
    for file in ca.rsa.2048.crt crl.rsa.2048.pem; do
        if [[ ! -f "${tmpdir}/extracted/${file}" ]]; then
            rm -rf "$tmpdir"
            die "Required VPN file missing from archive: ${file}"
        fi
    done

    cp "${tmpdir}/extracted/${selected_ovpn}" "${vpn_dir}/"
    cp "${tmpdir}/extracted/ca.rsa.2048.crt" "${vpn_dir}/"
    cp "${tmpdir}/extracted/crl.rsa.2048.pem" "${vpn_dir}/"
    sed -i 's/nl-amsterdam\.privacy\.network/netherlands.pvt.site/' "${vpn_dir}/${selected_ovpn}"

    chown "${SEEDBOX_USER}:${SEEDBOX_USER}" "${vpn_dir}"/*
    chmod 644 "${vpn_dir}"/*.ovpn "${vpn_dir}/ca.rsa.2048.crt" \
        "${vpn_dir}/crl.rsa.2048.pem"

    rm -rf "$tmpdir"

    log "VPN configuration files acquired successfully."
}

verify_openvpn_config() {
    log "Verifying OpenVPN configuration..."

    local vpn_dir="${INSTALL_DIR}/config/openvpn"

    [[ -d "$vpn_dir" ]] \
        || die "OpenVPN configuration directory is missing."

    local ovpn_count
    ovpn_count=$(find "$vpn_dir" -maxdepth 1 -type f -name '*.ovpn' | wc -l)

    (( ovpn_count == 1 )) \
        || die "Expected exactly one .ovpn file in ${vpn_dir}, found ${ovpn_count}."

    [[ -f "${vpn_dir}/ca.rsa.2048.crt" ]] \
        || die "PIA CA certificate is missing."

    [[ -f "${vpn_dir}/crl.rsa.2048.pem" ]] \
        || die "PIA CRL file is missing."

    [[ -f "${vpn_dir}/credentials.conf" ]] \
        || die "OpenVPN credentials file is missing."

    log "OpenVPN configuration files verified."
}

generate_systemd_service() {
    log "Generating systemd service..."

    local service_file="/etc/systemd/system/seedbox.service"

    if [[ -f "$service_file" ]]; then
        cp "$service_file" "${service_file}.backup.$(date +%Y%m%d-%H%M%S)" \
            || die "Failed to back up existing systemd service."
    fi

    cat > "$service_file" <<EOF
[Unit]
Description=Seedbox Docker Stack
Requires=docker.service
After=docker.service
RequiresMountsFor=${DOWNLOAD_PATH}

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=${INSTALL_DIR}
ExecStart=/usr/bin/docker-compose up -d
ExecStop=/usr/bin/docker-compose down

[Install]
WantedBy=multi-user.target
EOF

    chmod 644 "$service_file"

    systemctl daemon-reload \
        || die "Failed to reload systemd."

    systemctl enable seedbox.service \
        || die "Failed to enable seedbox service."

    log "Systemd service generated and enabled."
}

start_seedbox() {
    log "Restarting seedbox service..."

    SUPERVISORD_LOG="${INSTALL_DIR}/config/supervisord.log"
    STARTUP_LOG_LINES=$(wc -l < "$SUPERVISORD_LOG" 2>/dev/null || echo 0)

    systemctl restart seedbox.service \
        || die "Failed to restart seedbox service."

    systemctl is-active --quiet seedbox.service \
        || die "Seedbox service did not become active."

    log "Seedbox service started successfully."
}

# ------------------------------------------------------------
# Main
# ------------------------------------------------------------

main() {
    preflight
    validate_config
    ensure_user
    ensure_install_dir
    ensure_download_mount
    install_dependencies
    ensure_docker_service
    ensure_config_dirs
    ensure_env_file
    generate_compose
    acquire_openvpn_files
    verify_openvpn_config
    generate_systemd_service
    start_seedbox

    log "Configuration:"
    log "  User:                ${SEEDBOX_USER}"
    log "  Install dir:         ${INSTALL_DIR}"
    log "  Host Downloads:      ${DOWNLOAD_PATH}"
    log "  Container Downloads: ${DOWNLOAD_PATH}"
    log "  VPN provider:        ${VPN_PROVIDER}"
    log "  VPN client:          ${VPN_CLIENT}"
    log "  WebUI port:          ${WEBUI_PORT}"
    log "  LAN network:         ${LAN_NETWORK}"

    # Report qBittorrent WebUI credentials from the current startup
    SUPERVISORD_LOG="${INSTALL_DIR}/config/supervisord.log"
    WEBUI_USERNAME=""
    WEBUI_PASSWORD=""

    log "Waiting for WebUI credentials..."
    printf "[INFO] This can take some time as we need to wait for VPN to be established."
    for ((i=1; i<=500; i++)); do
        if [[ -f "$SUPERVISORD_LOG" ]]; then
            NEW_STARTUP_LOG=$(tail -n +"$((STARTUP_LOG_LINES + 1))" "$SUPERVISORD_LOG")

            WEBUI_USERNAME=$(echo "$NEW_STARTUP_LOG" | grep "WebUI administrator username is:" | tail -n 1 | sed 's/.*username is: //' || true)
            WEBUI_PASSWORD=$(echo "$NEW_STARTUP_LOG" | grep "temporary password is provided for this session:" | tail -n 1 | sed 's/.*session: //' || true)


            if [[ -n "$WEBUI_USERNAME" && -n "$WEBUI_PASSWORD" ]]; then
                break
            fi
        fi

        printf "."
        sleep 1
    done
    printf "\n"

    if [[ -n "$WEBUI_USERNAME" && -n "$WEBUI_PASSWORD" ]]; then
        log "WebUI credentials:"
        log "  Username: ${WEBUI_USERNAME}"
        log "  Password: ${WEBUI_PASSWORD}"
        log "  WebUI URL: http://${HOST_IP}:${WEBUI_PORT}/"
        log "  Please change this password after logging in."
        log " "
        log "Seedbox deployment completed successfully."
    else
        log "WARNING: WebUI credentials were not found in the new startup log."
    fi
}

main "$@"

