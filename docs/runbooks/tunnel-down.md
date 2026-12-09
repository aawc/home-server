# Runbook: Cloudflare Tunnel Down

**Alert**: Uptime Kuma monitor `photos.yourdomain.com` (HTTP) or
`status.yourdomain.com` (DNS) is DOWN, or Cloudflare dashboard shows
tunnel "Unhealthy".

## Diagnosis

```bash
cd ~/home-server/compose
# 1. Check cloudflared container
docker compose ps cloudflared
docker logs cloudflared --tail 50

# 2. Check tunnel health in Cloudflare dashboard
#    Zero Trust -> Networks -> Tunnels -> immich-tunnel

# 3. Check host connectivity to Cloudflare
curl -I https://cloudflare.com
```

## Common Causes & Fixes

| Cause | Fix |
|-------|-----|
| Host internet down | Check `ping 1.1.1.1`, router, ISP |
| `cloudflared` crashed | `docker compose restart cloudflared` (from `~/home-server/compose`) |
| Tunnel credentials expired | Recreate tunnel (see `docs/secret-rotation.md` section 3) |
| Cloudflare edge issue | Check Cloudflare status page; wait |

## Escalation

If tunnel cannot be restored in 30 min: switch Google router DNS back to
Automatic (temporary), notify household, engage Cloudflare support if needed.
