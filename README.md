<!-- Language: **English** | [Русский](README.ru.md) -->

# Zabbix Agent 2 on Photon OS 4 (Cloud Director Appliance / vCSA)

**English** | [Русский](README.ru.md)

Portable installation of **Zabbix Agent 2 (LTS 7.0)** on VMware **Photon OS 4**
appliances — Cloud Director Appliance (≥ 10.6) and vCenter Server Appliance 8 —
**without installing foreign RPMs into the system**.

The agent binary and configs are placed in their normal locations, while the
missing shared libraries (`libssl.so.1.1`, `libcrypto.so.1.1`, `libpcre2-8.so.0`)
are kept in an isolated directory and loaded *only* for the agent service via
`LD_LIBRARY_PATH` in the systemd unit. This keeps the appliance's own system
libraries untouched, so VMware/Broadcom updates and support are not put at risk.

---

## Why this is needed

Photon OS is VMware's minimal base distro for appliances. Installing a Zabbix
Agent on it isn't officially supported, and the built-in `tdnf` package manager
can't satisfy the agent's dependencies:

- Photon OS 4 ships **OpenSSL 3** (`libssl.so.3`, `libcrypto.so.3`) and **no PCRE2**.
- Zabbix Agent 2 built for **EL8** expects `libssl.so.1.1`, `libcrypto.so.1.1`
  and `libpcre2-8.so.0`.

Access to VMware repos from the appliance is often blocked by network policy,
and installing "foreign" RHEL packages into the system can break appliance
updates. So we build a *portable* install: the libraries live separately and are
loaded only by the agent.

### Why EL8 RPMs, not EL9

EL9 already uses OpenSSL 3 (closer to Photon 4), but its Zabbix Agent 2 is built
against a newer glibc (2.34+). Photon OS 4 has glibc 2.32, so the EL9 binary
won't even start due to incompatible glibc symbols. The EL8 build (glibc 2.28)
runs fine — we only need to supply OpenSSL 1.1 and PCRE2.

---

## Repository structure

```
cloud4y-zabbix-photonos/
├── README.md / README.ru.md
├── LICENSE
├── prepare.sh          # download + unpack RPMs, extract .so (run on a host with internet)
├── install.sh          # install agent + libs + systemd unit on the appliance
├── uninstall.sh        # full removal
├── config/
│   ├── zabbix-agent2.service.override   # LD_LIBRARY_PATH + RuntimeDirectory
│   └── zabbix-agent2.logrotate          # log rotation config
└── firewall/
    ├── cloud-director.md                # opening port 10050 on Cloud Director Appliance
    └── vcsa-services.conf               # persistent firewall block for vCSA
```

---

## Quick start

### 1. Prepare artifacts (on a machine with internet)

Edit the RPM versions near the top of `prepare.sh` (defaults were current as of
April 2026 — grab fresh ones from the same sources before deploying).

**You must also fill in the download URLs for `openssl-libs` and `pcre2`** — they
are intentionally left empty because pkgs.org mirror links rotate over time. Set
`OPENSSL_RPM_URL` and `PCRE2_RPM_URL` either at the top of `prepare.sh` or as
environment variables (see the comments at the top of the script). The Zabbix
Agent URL is pre-filled. If you skip this, `prepare.sh` exits with
`Empty download URL`.

Then run:

```bash
./prepare.sh
```

This downloads the three RPMs into `./zbx-portable/rpm/`, unpacks the agent, and
extracts only the needed `.so` files (plus `.hmac` files for FIPS / vCSA) into
`./zbx-portable/libs/`. Copy the whole `zbx-portable/` directory to the appliance.

### 2. Install on the appliance

```bash
# as root on the Photon OS appliance, from the repo dir
sudo ./install.sh /path/to/zbx-portable
```

The script creates the `zabbix` user/group and runtime dirs, copies configs and
the binary, installs the libraries into `/etc/zabbix/libs/`, drops in the systemd
override (`LD_LIBRARY_PATH`, `RuntimeDirectory`), and enables the service.

**Don't forget** to edit `/etc/zabbix/zabbix_agent2.conf` afterwards
(`Server`, `ServerActive`, `Hostname`). Keep `PidFile=/run/zabbix/zabbix_agent2.pid`
consistent with the unit's `RuntimeDirectory=zabbix`.

### 3. Open port 10050

See `firewall/cloud-director.md` or `firewall/vcsa-services.conf` depending on
your appliance type.

### 4. Verify from the Zabbix server

```bash
zabbix_get -s <appliance-ip> -p 10050 -k agent.ping       # -> 1
zabbix_get -s <appliance-ip> -p 10050 -k agent.version    # -> version number
```

---

## Verifying dependencies locally

A plain `ldd` will still report the libraries as `not found`, because
`LD_LIBRARY_PATH` is set only inside the unit, not in your shell. Check with the
same path the service uses:

```bash
LD_LIBRARY_PATH=/etc/zabbix/libs/usr/lib64 \
  ldd /usr/sbin/zabbix_agent2 | awk '/not found/{print $1}'
```

Empty output means all dependencies are resolved.

### Alternative: bake the path into the binary with patchelf

If you want the agent to find its libraries regardless of how it's launched:

```bash
patchelf --set-rpath /etc/zabbix/libs/usr/lib64 /usr/sbin/zabbix_agent2
```

Then `LD_LIBRARY_PATH` in the unit isn't needed. Downside: you must re-apply
patchelf after every agent binary upgrade.

---

## After an appliance upgrade

An upgrade may replace system libraries. Re-check:

```bash
LD_LIBRARY_PATH=/etc/zabbix/libs/usr/lib64 ldd /usr/sbin/zabbix_agent2 | awk '/not found/{print $1}'
systemctl status zabbix-agent2
zabbix_get -s 127.0.0.1 -k agent.ping
```

If something broke, rebuild `/etc/zabbix/libs/` from fresh RPMs (re-run
`prepare.sh`) and bump the agent version if needed.

---

## Notes

- The extracted `.so` files include symlinks — always copy them with `cp -a`
  or `rsync -a` to preserve the links.
- Every directory on the library path needs the execute bit (`chmod 755`),
  otherwise the linker can't traverse it.
- On systems with FIPS enabled (vCSA), OpenSSL needs the `.hmac` files next to
  the libraries or it refuses to load in FIPS mode.
- If you manually enabled AppArmor/SELinux, make sure `/usr/sbin/zabbix_agent2`
  is allowed to read `/etc/zabbix/libs/`.

## License

[LICENSE](LICENSE).
