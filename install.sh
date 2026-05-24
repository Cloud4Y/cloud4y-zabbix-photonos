#!/usr/bin/env bash
#
# install.sh - Portable install of Zabbix Agent 2 on Photon OS 4
#              (Cloud Director Appliance / vCSA).
#              Портативная установка Zabbix Agent 2 на Photon OS 4.
#
# Run as root ON THE APPLIANCE, passing the path to the zbx-portable directory
# produced by prepare.sh:
# Запускать от root НА АПЛАЙНСЕ, передав путь к каталогу zbx-portable из prepare.sh:
#
#     sudo ./install.sh /root/zbx-portable
#
# Idempotent where reasonable: skips creating the user/dirs if they already
# exist and won't fail on re-runs.
# Идемпотентен: пропускает создание уже существующих user/каталогов, не падает
# при повторном запуске.
#
set -euo pipefail

SRC="${1:-./zbx-portable}"
LIB_TARGET="/etc/zabbix/libs"
LD_PATH="$LIB_TARGET/usr/lib64"
UNIT="/usr/lib/systemd/system/zabbix-agent2.service"
OVERRIDE_DIR="/etc/systemd/system/zabbix-agent2.service.d"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Run as root."
[ -d "$SRC" ]        || die "Source dir not found: $SRC (run prepare.sh first)."
[ -f "$SRC/usr/sbin/zabbix_agent2" ] || die "Agent binary not found under $SRC — did prepare.sh unpack the RPM?"
[ -d "$SRC/libs/usr/lib64" ]         || die "Extracted libs not found under $SRC/libs."

# --- 1. User, group, runtime dirs / Пользователь, группа, runtime-каталоги ---
if ! getent group zabbix >/dev/null; then
    log "Creating group: zabbix"
    groupadd --system zabbix
fi
if ! getent passwd zabbix >/dev/null; then
    log "Creating user: zabbix"
    useradd --system -g zabbix -d /usr/lib/zabbix -s /sbin/nologin \
        -c "Zabbix Monitoring System" zabbix
fi

log "Creating log and runtime directories"
mkdir -p /var/log/zabbix /run/zabbix
chown -R zabbix:zabbix /var/log/zabbix /run/zabbix

# --- 2. Configs and binary / Конфиги и бинарь агента ---
log "Installing configs into /etc/zabbix"
mkdir -p /etc/zabbix
cp -r "$SRC/etc/zabbix/." /etc/zabbix/
chown -R root:zabbix /etc/zabbix
chmod 755 /etc/zabbix
[ -d /etc/zabbix/zabbix_agent2.d ] && chmod -R 755 /etc/zabbix/zabbix_agent2.d
[ -f /etc/zabbix/zabbix_agent2.conf ] && chmod 640 /etc/zabbix/zabbix_agent2.conf

log "Installing agent binary"
cp "$SRC/usr/sbin/zabbix_agent2" /usr/sbin/zabbix_agent2
chown root:root /usr/sbin/zabbix_agent2
chmod 755 /usr/sbin/zabbix_agent2

# --- 3. Libraries in an isolated dir / Библиотеки в отдельном каталоге ---
log "Installing portable libraries into $LIB_TARGET"
mkdir -p "$LIB_TARGET"
cp -a "$SRC/libs/." "$LIB_TARGET/"   # -a preserves symlinks

# Every dir on the path needs the execute bit so the linker can traverse it.
chmod 755 /etc/zabbix "$LIB_TARGET" "$LIB_TARGET/usr" "$LIB_TARGET/usr/lib64"
chmod 644 "$LIB_TARGET"/usr/lib64/libcrypto.so.1.1.* \
          "$LIB_TARGET"/usr/lib64/libssl.so.1.1.* \
          "$LIB_TARGET"/usr/lib64/libpcre2-8.so.0.* 2>/dev/null || true

# --- 4. systemd unit + LD_LIBRARY_PATH override / systemd-юнит и override ---
if [ -f "$SRC/usr/lib/systemd/system/zabbix-agent2.service" ]; then
    log "Installing systemd unit"
    cp "$SRC/usr/lib/systemd/system/zabbix-agent2.service" "$UNIT"
fi

# Use a drop-in override instead of editing the shipped unit — survives
# re-installs cleanly and keeps the vendor unit pristine.
log "Writing systemd override (LD_LIBRARY_PATH, RuntimeDirectory)"
mkdir -p "$OVERRIDE_DIR"
sed "s#@LD_PATH@#$LD_PATH#" \
    "$SCRIPT_DIR/config/zabbix-agent2.service.override" \
    > "$OVERRIDE_DIR/override.conf"

# --- 5. logrotate / Ротация логов ---
if [ -f "$SCRIPT_DIR/config/zabbix-agent2.logrotate" ]; then
    log "Installing logrotate config"
    cp "$SCRIPT_DIR/config/zabbix-agent2.logrotate" /etc/logrotate.d/zabbix-agent2
fi

# --- 6. Enable + start / Включение и запуск службы ---
log "Reloading systemd and enabling the service"
systemctl daemon-reload
systemctl enable --now zabbix-agent2.service

# --- 7. Verify dependencies / Проверка зависимостей ---
log "Checking that all shared libraries resolve"
missing="$(LD_LIBRARY_PATH="$LD_PATH" ldd /usr/sbin/zabbix_agent2 2>/dev/null | awk '/not found/{print $1}' || true)"
if [ -n "$missing" ]; then
    warn "Some libraries are still unresolved:"
    printf '    %s\n' $missing
    warn "Check the RPM versions / .so names extracted by prepare.sh."
else
    log "All dependencies resolved."
fi

echo
log "Install finished."
echo "Next steps:"
echo "  1. Edit /etc/zabbix/zabbix_agent2.conf  (Server, ServerActive, Hostname)."
echo "     Keep PidFile=/run/zabbix/zabbix_agent2.pid consistent with the unit."
echo "  2. systemctl restart zabbix-agent2"
echo "  3. Open port 10050 — see firewall/cloud-director.md or firewall/vcsa-services.conf"
echo "  4. From the Zabbix server:  zabbix_get -s <ip> -p 10050 -k agent.ping  ->  1"
