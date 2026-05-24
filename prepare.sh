#!/usr/bin/env bash
#
# prepare.sh - Download Zabbix Agent 2 + dependency RPMs and extract the files
#              needed for a portable install on Photon OS 4.
#              Скачивает RPM агента и зависимостей и извлекает файлы, нужные
#              для портативной установки на Photon OS 4.
#
# Run this on a machine WITH internet access. It produces ./zbx-portable/ which
# you then copy to the target appliance and feed to install.sh.
# Запускайте на машине С интернетом. Результат — каталог ./zbx-portable/,
# который копируется на аплайнс и передаётся в install.sh.
#
# Requires / Требуется: rpm2cpio, cpio, curl (или wget).
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Package versions. These were current as of April 2026.
# Grab fresh versions from the same sources before deploying — the dependency
# chain and paths don't change between versions.
#   Zabbix:        https://repo.zabbix.com/zabbix/7.0/rhel/8/x86_64/
#   openssl-libs:  https://pkgs.org  (or Rocky/AlmaLinux 8 mirrors)
#   pcre2:         same as above
# ---------------------------------------------------------------------------
ZABBIX_RPM_URL="https://repo.zabbix.com/zabbix/7.0/rhel/8/x86_64/zabbix-agent2-7.0.23-release1.el8.x86_64.rpm"
OPENSSL_RPM_NAME="openssl-libs-1.1.1k-15.el8_6.x86_64.rpm"
PCRE2_RPM_NAME="pcre2-10.32-3.el8_6.x86_64.rpm"

# openssl-libs and pcre2 come from pkgs.org mirrors; set the full URLs here.
# (pkgs.org links rotate, so fill these in with current mirror URLs.)
OPENSSL_RPM_URL="${OPENSSL_RPM_URL:-}"   # e.g. https://.../${OPENSSL_RPM_NAME}
PCRE2_RPM_URL="${PCRE2_RPM_URL:-}"       # e.g. https://.../${PCRE2_RPM_NAME}

WORKDIR="${WORKDIR:-$(pwd)/zbx-portable}"
RPMDIR="$WORKDIR/rpm"
LIBDIR="$WORKDIR/libs"

# ---------------------------------------------------------------------------
log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "Missing required tool: $1"; }

fetch() {
    # fetch <url> <dest>
    local url="$1" dest="$2"
    [ -n "$url" ] || die "Empty download URL for $(basename "$dest"). Set it at the top of prepare.sh."
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 -o "$dest" "$url"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "$dest" "$url"
    else
        die "Need curl or wget to download files."
    fi
}

# ---------------------------------------------------------------------------
need rpm2cpio
need cpio

log "Work directory: $WORKDIR"
mkdir -p "$RPMDIR" "$LIBDIR"

# --- 1. Download RPMs -------------------------------------------------------
# Шаг 1. Скачиваем RPM (агент + openssl-libs 1.1 + pcre2).
log "Downloading Zabbix Agent 2 RPM"
fetch "$ZABBIX_RPM_URL" "$RPMDIR/$(basename "$ZABBIX_RPM_URL")"

log "Downloading openssl-libs 1.1 RPM"
fetch "$OPENSSL_RPM_URL" "$RPMDIR/$OPENSSL_RPM_NAME"

log "Downloading pcre2 RPM"
fetch "$PCRE2_RPM_URL" "$RPMDIR/$PCRE2_RPM_NAME"

# --- 2. Unpack the agent RPM fully -----------------------------------------
# Шаг 2. Полностью распаковываем пакет с агентом.
log "Unpacking the agent RPM into $WORKDIR"
( cd "$WORKDIR" && rpm2cpio "$RPMDIR"/zabbix-agent2-*.rpm | cpio -idmv )

# --- 3. Extract only the needed .so files ----------------------------------
# Шаг 3. Извлекаем только нужные .so и складываем в ./libs/.
log "Extracting PCRE2 library"
( cd "$LIBDIR" && rpm2cpio "$RPMDIR/$PCRE2_RPM_NAME" \
    | cpio -idmv './usr/lib64/libpcre2-8.so.0*' )

log "Extracting OpenSSL 1.1 libraries"
( cd "$LIBDIR" && rpm2cpio "$RPMDIR/$OPENSSL_RPM_NAME" \
    | cpio -idmv './usr/lib64/libssl.so.1.1*' './usr/lib64/libcrypto.so.1.1*' )

# --- 4. FIPS / vCSA: extract .hmac files -----------------------------------
# Without these, OpenSSL refuses to load in FIPS mode. Harmless to extract even
# if you don't use FIPS; skip with NO_FIPS=1 if the files don't exist in the RPM.
if [ "${NO_FIPS:-0}" != "1" ]; then
    log "Extracting OpenSSL .hmac files (for FIPS / vCSA)"
    ( cd "$LIBDIR" && rpm2cpio "$RPMDIR/$OPENSSL_RPM_NAME" | cpio -idmv \
        './usr/lib64/.libcrypto.so.1.1.1k.hmac' \
        './usr/lib64/.libcrypto.so.1.1.hmac' \
        './usr/lib64/.libssl.so.1.1.1k.hmac' \
        './usr/lib64/.libssl.so.1.1.hmac' ) || \
        warn "Some .hmac files not found in this RPM version — adjust names if you need FIPS."
fi

log "Done."
echo
echo "Artifacts are in: $WORKDIR"
echo "Copy that whole directory to the appliance (preserve symlinks: use 'cp -a' / 'rsync -a'),"
echo "then run:  sudo ./install.sh $WORKDIR"
