#!/usr/bin/env bash
#
# uninstall.sh - Remove the portable Zabbix Agent 2 install from a Photon OS 4
#                appliance. Does NOT touch system libraries (we never installed
#                any). Remember to also remove the port 10050 firewall rule —
#                see the firewall/ directory.
#                Удаляет портативную установку Zabbix Agent 2. Системные
#                библиотеки НЕ трогает. Не забудьте убрать правило firewall для
#                порта 10050 — см. каталог firewall/.
#
set -euo pipefail

log()  { printf '\033[1;32m[+]\033[0m %s\n' "$*"; }

[ "$(id -u)" -eq 0 ] || { echo "Run as root." >&2; exit 1; }

log "Stopping and disabling the service"
systemctl disable --now zabbix-agent2.service 2>/dev/null || true

log "Removing unit, override, binary, configs, logs and runtime dirs"
rm -f  /usr/lib/systemd/system/zabbix-agent2.service
rm -rf /etc/systemd/system/zabbix-agent2.service.d
rm -f  /usr/sbin/zabbix_agent2
rm -f  /etc/logrotate.d/zabbix-agent2
rm -rf /etc/zabbix
rm -rf /var/log/zabbix
rm -rf /run/zabbix

log "Removing zabbix user and group"
userdel zabbix 2>/dev/null || true
groupdel zabbix 2>/dev/null || true

log "Reloading systemd"
systemctl daemon-reload

echo
log "Uninstall finished."
echo "Don't forget to remove the port 10050 firewall rule (see firewall/)."
