# Runbook: Immich Admin Password Reset

**Symptom**: Cannot log in to Immich (`photos.<DOMAIN>` or LAN
`http://<SERVER_LAN_IP>:2283`) — forgotten admin password.

Use Immich's built-in admin CLI (verified on Immich v3). Do **not**
edit the Postgres `users` table directly.

## Procedure

1. (Optional) List accounts to confirm the admin email:
   ```bash
   docker exec immich_server immich-admin list-users
   ```
2. Reset the admin password interactively — you type the new password
   at the prompt, so it never appears in shell history or chat:
   ```bash
   docker exec -it immich_server immich-admin reset-admin-password
   ```
   Follow the prompts (new password + confirmation). The `-it` flags
   are required for the interactive prompt.
3. Log in with the admin email from step 1 and the new password, then
   store the password in a password manager.

## Notes

- `reset-admin-password` targets the admin account automatically; no
  email argument is needed.
- Related CLI commands: `grant-admin` / `revoke-admin` (by email),
  `enable-password-login` / `disable-password-login`,
  `enable-oauth-login` / `disable-oauth-login`.
- If password login was disabled (`disable-password-login`), re-enable
  it first: `docker exec -it immich_server immich-admin enable-password-login`.
