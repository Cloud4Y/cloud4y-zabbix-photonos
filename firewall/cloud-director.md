# Opening port 10050 — Cloud Director Appliance

Add a rule next to the similar entries in `/etc/systemd/scripts/ip4save-vmw`:

```
-A INPUT -p tcp -m state --state NEW -m tcp --dport 10050 -j ACCEPT
```

Then restart the firewall:

```bash
service iptables restart
```

To remove it later, delete that line and restart `iptables` again.

> Place the rule alongside the other `-A INPUT ... ACCEPT` lines so it isn't
> shadowed by a later DROP/REJECT rule.
