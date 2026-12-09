# Runbook: Pi-hole DNS Forwarding Loop

**Symptoms**: Pi-hole CPU spikes, query log shows rapid repeated queries
for local domains, `dig @<SERVER_LAN_IP> local.host` times out or loops.

## Diagnosis

```bash
# 1. Check Pi-hole conditional forwarding
docker exec pihole grep revServers /etc/pihole/pihole.toml
#    Must be: revServers = []

# 2. Check Google router Custom DNS
#    Google Home app -> Wi-Fi -> Settings -> Advanced Networking -> DNS
#    Primary should be <SERVER_LAN_IP>; Secondary MUST be blank
```

## Fix

1. Disable conditional forwarding in Pi-hole (Settings -> DNS -> uncheck)
2. Ensure Google router Secondary DNS is blank
3. Restart Pi-hole: `docker compose restart pihole`
4. Verify: `dig @<SERVER_LAN_IP> example.com +short`
