# Design Document 006: Self-Hosted AI Harness via OpenRouter (Mobile Access)

- **Status**: Parked (2026-12-11: owner monthly budget is $0 — design only, no install. Revisit if budget changes; note OpenRouter also offers free-tier models with rate limits, which would fit a $0 budget if ever wanted)
- **Date**: 2026-12-11
- **Related**: [`001-immich-remote-access-and-backup.md`](./001-immich-remote-access-and-backup.md) (tunnel pattern), [`005-vaultwarden.md`](./005-vaultwarden.md) (no-Access-behind-tunnel rationale), [`004-backup-local-restic-google-photos.md`](./004-backup-local-restic-google-photos.md) (backup scope)

### Implementation Progress
- [ ] Owner decision: approve recommended stack (Section 4) or pick alternative (Section 3)
- [ ] Owner creates OpenRouter account + API key with spend limit; sets monthly budget ceiling
- [ ] Phase 1: LiteLLM gateway + Open WebUI, LAN-only, first user, signups disabled
- [ ] Phase 2: Tunnel exposure `ai.<DOMAIN>` + Android PWA install + cellular test
- [ ] Phase 3 (optional): MCP tools / OpenCode coding harness, sandboxed (separate review)

---

## 1. Goal and assumptions

Run an AI chat/agent harness on this server, backed by models from OpenRouter (pay-per-token, no local GPU needed — this host has Intel iGPU only), and use it from an Android phone.

Assumptions (confirm at approval):
- Primary use is a personal AI assistant: chat, questions, writing, light research, file/chat history — accessed from phone.
- "Harness" may also imply tool/agent use (web search, home-service lookups, code execution). The recommendation supports tools incrementally; a full autonomous coding agent (OpenHands-style, Docker-in-Docker on the host) is a separate, higher-risk design (Phase 3).
- Prompts leave the home: OpenRouter forwards them to the chosen model provider. Nothing sensitive (passwords, vault contents, tokens) must ever be pasted into chats.

## 2. How the pieces fit

```mermaid
flowchart LR
    Phone["Android phone<br/>(PWA / browser)"]
    Phone -- "HTTPS via tunnel<br/>ai.<DOMAIN>" --> CF["Cloudflare Edge"]
    CF --> Tunnel["cloudflared"]
    Tunnel --> WebUI["Open WebUI<br/>(LAN-IP :3002)"]
    WebUI -- "OpenAI-compatible API<br/>+ virtual key (scoped)" --> LiteLLM["LiteLLM Proxy<br/>(internal network only)"]
    LiteLLM -- "OPENROUTER_API_KEY<br/>(server-side only)" --> OR["OpenRouter"]
    OR --> Models["Model providers<br/>(Anthropic/OpenAI/Google/...)"]
```

Key principle: **the OpenRouter key never leaves the server.** The phone and UI only ever hold a LiteLLM virtual key with a spend cap and model allowlist.

## 3. Options considered

### Harnesses / front-ends (self-hosted)

| Option | Agent/tools | Mobile Android | Footprint | Notes |
| :--- | :--- | :--- | :--- | :--- |
| **Open WebUI** | Tools/functions, RAG, pipelines; MCP support maturing | **PWA** (Add to Home Screen), responsive, voice input | 1 container, ~0.5-1 GB RAM | Simplest ops; OpenAI-compatible backends; own user accounts + passkeys |
| LibreChat | Strong agents, MCP, code interpreter, multi-model compare | Mobile web (no native app) | 4+ containers (Mongo, Redis, Meilisearch) | Most capable, heaviest to run/backup |
| AnythingLLM | Workspaces, agents with tools, RAG | Mobile web (mediocre) | 1 container | Desktop-first; agent tooling nice, polish lower |
| Khoj | Personal knowledge agents, research | **Native Android app** (only one here) | 1-2 containers | Best phone app; weaker as general multi-model chat |
| LobeChat / Big-AGI | Agents/plugins, MCP (Lobe) | PWA | 1 container | Polished chat UIs; thinner tool ecosystem |
| Dify / Flowise / Langflow | Visual workflow/agent builders | None (web admin) | 2-4 containers | Builder platforms, not a phone assistant; overkill |
| OpenHands (coding) | Autonomous SWE agent in sandbox | Web UI only | Heavy (Docker-in-Docker) | Coding tasks on this host; highest risk, Phase 3 |
| OpenCode (coding) | Best-in-class terminal coding agent: file edits, shell, LSP, MCP, sessions; multi-provider incl. OpenRouter; `opencode serve` headless + web UI | No mobile app; TUI-first (SSH client + tmux from phone is workable but cramped) | Binary on host, light | **Preferred Phase 3 coding harness** — but shell/file access means sandboxing is mandatory (Section 6); not a chat assistant replacement |

### Access from Android

1. **PWA** (Open WebUI / LobeChat / LibreChat): Chrome "Add to Home Screen" — full-screen, mic input, no store app. Push notifications limited. Feels app-like; zero extra installs.
2. **Native Android apps talking to your server** (harness stays on this host):
   - **Khoj official Android app** → self-hosted Khoj server: chat, voice, personal agents/docs. Best native experience; Khoj is weaker as a general multi-model assistant.
   - **Chatbox (Android)** → any OpenAI-compatible endpoint: point it at LiteLLM (virtual key) or OpenRouter directly. Chat-only (no server tools/RAG), but simple and polished.
   - **Generic BYOK chat clients** (Play Store / F-Droid apps accepting a custom API base URL + key): same pattern as Chatbox; quality varies — prefer open-source/F-Droid builds.
   - **Telegram (native app) → bot front-end**: community bots bridge Telegram to Open WebUI/LibreChat-style backends; convenient, but prompts transit Telegram's cloud. Not recommended as primary.
   - **SSH apps (Termius, JuiceSSH) → OpenCode in tmux**: the coding-harness-from-phone path (Phase 3, sandboxed user only).
3. **On-phone only** (no server harness): a BYOK chat app holding an OpenRouter key directly. Simplest, but the key lives on the phone (mitigate with OpenRouter dashboard spend limit) and there are no server tools, shared history, or budgets. Not recommended as the main setup.

   **App + gateway combo (best of both):** a native client (Chatbox/Khoj) pointed at **LiteLLM with a virtual key** — native UX, server-side budgets/allowlists, real OpenRouter key never on the phone.

### Gateway (recommended regardless of front-end)

**LiteLLM Proxy**: one OpenAI-compatible endpoint in front of OpenRouter; per-key budgets (`max_budget`), model allowlists, fallbacks, spend logging. This is what makes phone access safe: a lost phone or leaked virtual key can only spend its capped budget on allowed models, and the real OpenRouter key stays in server `.env` (600).

### Android app -> self-hosted server -> OpenRouter (owner requirement, 2026-12-11)

On-phone-only clients are excluded. Three options meet the constraint:

| Path | Server side | Harness features | Trade-off |
| :--- | :--- | :--- | :--- |
| Khoj app -> Khoj server -> LiteLLM -> OpenRouter | Khoj (chat, agents, RAG over your docs, voice) | Full: agents, research, document Q&A, voice | **Rejected by owner (2026-12-11)** — do not use |
| **Chatbox -> LiteLLM -> OpenRouter** | LiteLLM only (gateway) | None server-side: routing, budgets, model allowlists only | Simplest native app; but the "harness" is just a proxy — no tools/RAG/agents/history sync beyond the phone. LiteLLM must be tunnel-exposed (`ai.<DOMAIN>`) with virtual-key auth (admin endpoints protected by master key) |
| Chatbox -> Open WebUI API -> LiteLLM -> OpenRouter | Open WebUI (tools/RAG/history) + LiteLLM internal | Partial via API: chat completions + history; tools/RAG over API limited, compatibility unverified | **Rejected by owner (2026-12-11): no compatibility experiments** |
| Telegram -> bot -> harness server -> OpenRouter | LibreChat/Open WebUI backend via community bot | Depends on backend | **Rejected by owner (2026-12-11): prompts must not transit Telegram cloud** |

**Converged recommendation (all constraints applied): Chatbox (native Android) -> LiteLLM -> OpenRouter.** Both integrations are documented and standard (Chatbox custom OpenAI-compatible endpoint; LiteLLM OpenAI-compatible proxy) — no experimentation. Architecture: Chatbox -> tunnel (`ai.<DOMAIN>`) -> LiteLLM (virtual-key auth; admin UI protected by master key, never on the phone) -> OpenRouter (key server-side only). The server is a gateway — budgets, model allowlists, fallbacks, spend logging — not a full harness (no tools/RAG/shared history). If harness features are wanted later, add Open WebUI alongside the same LiteLLM for browser/LAN use; Chatbox remains the phone chat client.

**Update 2026-12-11 (later same day): owner softened the native-app requirement to a slight preference.** The Section 4 recommendation is therefore restored as primary: **Open WebUI (Android PWA, installable) + LiteLLM (internal network only) -> OpenRouter** — full harness (tools/RAG/history/multi-device), standard documented integrations, LiteLLM not tunnel-exposed. Chatbox + exposed LiteLLM remains the fallback if a native app is later insisted upon.

## 4. Recommendation

**LiteLLM Proxy + Open WebUI, exposed at `ai.<DOMAIN>` via the existing tunnel, used from Android as a PWA.**

Why:
- **Fits this host and your ops pattern**: two more containers in the established style (LAN-IP binds, own networks, digest pins, `.env` 600), no database stack to babysit (contrast LibreChat's Mongo/Redis/Meilisearch).
- **Best phone experience for the effort**: Open WebUI's PWA is genuinely app-like; Khoj's native app is nicer but Khoj is weaker as a general assistant.
- **Cost-safe**: OpenRouter key spend limit (dashboard) + LiteLLM per-key budgets + model allowlist (cheap default model; expensive models opt-in per key). Worst case is bounded dollars, not an open tap.
- **Key hygiene**: OpenRouter key exists only in LiteLLM's env on the server. Virtual keys are revocable per device.
- **No Cloudflare Access in front** (same rationale as Design 005): Access OTP breaks app/PWA flows; Open WebUI's own accounts (signups disabled after first user, strong password/passkey) are the control. Tunnel-only exposure, no open ports.
- **Extensible**: MCP/tools can be added later (read-only home lookups first); LibreChat remains the upgrade path if agent depth outgrows Open WebUI.

## 5. Security and cost controls (mandatory)

- OpenRouter key: server-side only; dashboard spend limit set day one; rotate if ever exposed.
- LiteLLM virtual keys: one per device/user, `max_budget` (e.g. $5-10/mo per key to start), model allowlist, expiry.
- Open WebUI: signups disabled after first account; strong password + passkey/WebAuthn where supported.
- Binds: Open WebUI on LAN IP `:3002` only; LiteLLM on internal Docker network only (no host port, or LAN-IP admin port if needed).
- Provider privacy: in OpenRouter settings, prefer providers with zero-retention/no-training data policies where the model allows; never paste secrets into chats.
- Backups: Open WebUI data volume joins Design 004 restic scope; LiteLLM config in repo (keys only in `.env`).
- Monitoring: Uptime Kuma monitor on `https://ai.<DOMAIN>` health/login page.

## 6. Phased implementation

1. **Phase 1 (LAN-only):** LiteLLM + Open WebUI containers (live project `~/docker-compose/ai-harness/` + repo target state), OpenRouter key in server `.env`, virtual key issued, first user created, signups disabled, test chat on LAN.
2. **Phase 2 (remote):** `ai.<DOMAIN>` tunnel ingress + DNS CNAME (same pattern as Vaultwarden), Android Chrome PWA install, cellular test, Kuma monitor added.
3. **Phase 3 (optional, separate review):** MCP tools (read-only first: e.g. Kuma status), web search, or a coding harness. For coding, **OpenCode is preferred over OpenHands on this host** (light binary, no Docker-in-Docker, excellent agent loop, OpenRouter support) — with mandatory sandboxing: dedicated Unix user, workdir confined to a specific repo, no Docker socket, no access to home secrets (`.env` files, Vaultwarden data), LAN/SSH access first (phone via SSH client + tmux); tunnel exposure only behind Cloudflare Access + `OPENCODE_SERVER_PASSWORD`, after explicit risk review. An agent that can run shell commands as your user must never be internet-facing by default. No home-admin credentials (Vaultwarden/Pi-hole admin) are ever exposed to any LLM.

## 7. Open questions for owner

- [ ] Approve LiteLLM + Open WebUI (recommended) or prefer LibreChat (deeper agents) / Khoj (native Android app)?
- [x] Monthly budget ceiling for OpenRouter: **$0 (2026-12-11)** — design parked; revisit only if budget > $0 or free-tier models are explicitly wanted
- [ ] Is a coding-agent harness (run coding tasks on this server from phone) in scope, or chat/tools assistant only?
- [ ] Any model preferences (e.g. default cheap model for everyday chat)?

---

*No install until owner approval + OpenRouter key. Repo target-state changes (compose services, `.env.example` placeholders, tunnel template) land with Phase 1, following the Vaultwarden pattern (Design 005).*
