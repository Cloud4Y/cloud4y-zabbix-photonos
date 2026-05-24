[English](README.md) | **Русский**

# Zabbix Agent 2 на Photon OS 4 (Cloud Director Appliance / vCSA)

Портативная установка **Zabbix Agent 2 (LTS 7.0)** на VMware **Photon OS 4** —
Cloud Director Appliance (≥ 10.6) и vCenter Server Appliance 8 — **без установки
чужих RPM в систему**.

Бинарь агента и конфиги кладутся в штатные пути, а недостающие разделяемые
библиотеки (`libssl.so.1.1`, `libcrypto.so.1.1`, `libpcre2-8.so.0`) хранятся в
отдельном каталоге и подгружаются *только* службе агента через `LD_LIBRARY_PATH`
в systemd-юните. Системные библиотеки аплайнса остаются нетронутыми, поэтому
обновления и поддержка со стороны VMware/Broadcom не оказываются под угрозой.

---

## Зачем это нужно

Photon OS — компактный базовый дистрибутив VMware для appliance-решений.
Официально установка Zabbix Agent на нём не поддерживается, а штатный `tdnf`
не закроет зависимости агента:

- Photon OS 4 поставляется с **OpenSSL 3** (`libssl.so.3`, `libcrypto.so.3`) и
  **без PCRE2**.
- Zabbix Agent 2, собранный под **EL8**, ждёт `libssl.so.1.1`,
  `libcrypto.so.1.1` и `libpcre2-8.so.0`.

Доступ к репозиторию VMware с самого аплайнса часто закрыт сетевыми политиками,
а ставить «чужие» RHEL-пакеты в систему рискованно — сломаются обновления
аплайнса. Поэтому делаем портативную установку: библиотеки лежат отдельно и
подгружаются только агенту.

### Почему RPM под EL8, а не EL9

EL9 уже идёт на OpenSSL 3 (ближе к Photon 4), но его Zabbix Agent 2 собран против
более свежего glibc (2.34+). В Photon OS 4 — glibc 2.32, поэтому бинарь EL9 просто
не запустится из-за несовместимых символов glibc. Сборка EL8 (glibc 2.28)
совместима — остаётся лишь «донести» OpenSSL 1.1 и PCRE2.

---

## Структура репозитория

```
cloud4y-zabbix-photonos/
├── README.md / README.ru.md
├── LICENSE
├── prepare.sh          # скачать + распаковать RPM, извлечь .so (на машине с интернетом)
├── install.sh          # установка агента + библиотек + systemd-юнита на аплайнсе
├── uninstall.sh        # полное удаление
├── config/
│   ├── zabbix-agent2.service.override   # LD_LIBRARY_PATH + RuntimeDirectory
│   └── zabbix-agent2.logrotate          # ротация логов
└── firewall/
    ├── cloud-director.md                # открытие порта 10050 на Cloud Director
    └── vcsa-services.conf               # постоянное правило firewall для vCSA
```

---

## Быстрый старт

### 1. Подготовка артефактов (на машине с интернетом)

Поправьте версии RPM в начале `prepare.sh` (значения по умолчанию актуальны на
апрель 2026 — возьмите свежие из тех же источников перед развёртыванием).

**Также обязательно впишите ссылки для скачивания `openssl-libs` и `pcre2`** —
они намеренно оставлены пустыми, поскольку ссылки на зеркала pkgs.org со временем
меняются. Задайте `OPENSSL_RPM_URL` и `PCRE2_RPM_URL` либо в начале `prepare.sh`,
либо через переменные окружения (см. комментарии в начале скрипта). Ссылка на сам
Zabbix Agent уже прописана. Если этого не сделать, `prepare.sh` завершится с
ошибкой `Empty download URL`.

Затем запустите:

```bash
./prepare.sh
```

Скрипт скачает три RPM в `./zbx-portable/rpm/`, распакует агента и извлечёт
только нужные `.so` (плюс `.hmac` для FIPS / vCSA) в `./zbx-portable/libs/`.
Скопируйте весь каталог `zbx-portable/` на аплайнс (с сохранением симлинков:
`cp -a` / `rsync -a`).

### 2. Установка на аплайнсе

```bash
# от root на аплайнсе Photon OS, из каталога репозитория
sudo ./install.sh /path/to/zbx-portable
```

Скрипт создаёт пользователя/группу `zabbix` и runtime-каталоги, копирует конфиги
и бинарь, ставит библиотеки в `/etc/zabbix/libs/`, кладёт systemd-override
(`LD_LIBRARY_PATH`, `RuntimeDirectory`) и включает службу.

**Не забудьте** после этого отредактировать `/etc/zabbix/zabbix_agent2.conf`
(`Server`, `ServerActive`, `Hostname`). Держите `PidFile=/run/zabbix/zabbix_agent2.pid`
согласованным с `RuntimeDirectory=zabbix` в юните.

### 3. Открыть порт 10050

См. `firewall/cloud-director.md` или `firewall/vcsa-services.conf` в зависимости
от типа аплайнса.

### 4. Проверка с Zabbix-сервера

```bash
zabbix_get -s <appliance-ip> -p 10050 -k agent.ping       # -> 1
zabbix_get -s <appliance-ip> -p 10050 -k agent.version    # -> номер версии
```

---

## Локальная проверка зависимостей

«Голый» `ldd` всё равно покажет библиотеки как `not found`, потому что
`LD_LIBRARY_PATH` выставлен только внутри юнита, а не в вашем шелле. Проверяйте
с тем же путём, который видит служба:

```bash
LD_LIBRARY_PATH=/etc/zabbix/libs/usr/lib64 \
  ldd /usr/sbin/zabbix_agent2 | awk '/not found/{print $1}'
```

Пустой вывод означает, что все зависимости разрешены.

### Альтернатива: вшить путь в бинарь через patchelf

Если хотите, чтобы агент находил библиотеки независимо от способа запуска:

```bash
patchelf --set-rpath /etc/zabbix/libs/usr/lib64 /usr/sbin/zabbix_agent2
```

Тогда `LD_LIBRARY_PATH` в юните не нужен. Минус — patchelf придётся применять
заново после каждого обновления бинарника агента.

---

## После обновления аплайнса

Обновление может заменить системные библиотеки. Перепроверьте:

```bash
LD_LIBRARY_PATH=/etc/zabbix/libs/usr/lib64 ldd /usr/sbin/zabbix_agent2 | awk '/not found/{print $1}'
systemctl status zabbix-agent2
zabbix_get -s 127.0.0.1 -k agent.ping
```

Если что-то отвалилось — пересоберите `/etc/zabbix/libs/` из свежих RPM
(перезапустите `prepare.sh`) и при необходимости поднимите версию агента.

---

## Заметки

- Извлечённые `.so` содержат симлинки — копируйте их только через `cp -a` или
  `rsync -a`, чтобы сохранить ссылки.
- На каждом каталоге по пути к библиотекам нужен execute-bit (`chmod 755`),
  иначе линкер не зайдёт в директорию.
- На системах с FIPS (vCSA) OpenSSL требует рядом с библиотеками файлы `.hmac`,
  иначе в FIPS-режиме откажется грузиться.
- Если вы вручную включали AppArmor/SELinux — убедитесь, что
  `/usr/sbin/zabbix_agent2` имеет право читать `/etc/zabbix/libs/`.

## Лицензия

[LICENSE](LICENSE).
