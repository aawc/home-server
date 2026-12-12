# Design Document 006: Self-Hosted Personal AI Assistant (OpenRouter, $0 Free Models)

- **Status**: Proposed — revised 2026-12-11 by integrating an external design doc. Design only; no install until owner says go.
- **Budget**: $0/month (owner, 2026-12-11) — viable via OpenRouter **free-tier models** (rate-limited). Paid models only if budget later > $0.
- **Server facts**: 14 GiB RAM (6.5 GiB available), 16 cores, Docker Compose pattern, Cloudflare Tunnel via `cloudflared` container + config file. Ample for this stack.

### Implementation Progress
- [ ] Phase 1: LiteLLM + Open WebUI (LAN-only, free models, signups locked)
- [ ] Phase 2: Tunnel `chat.<DOMAIN>` + Android PWA test
- [ ] Phase 3: OpenCode in isolated container (`code.<DOMAIN>`, Access-protected)
- [ ] Phase 4: MCP research tools (web search/fetch)
- [ ] Phase 5: Evaluate unified chat->coding delegation

---

## 1. Goal

A personal AI assistant on this server, used from Android browser/PWA:

1. **General AI** — chat, web research, document analysis/summarization.
2. **Coding agent** — read/modify project files, run commands, Git workflows.

Models come from OpenRouter (free tier at $0 budget). No Telegram, no third-party hosted AI platform, no native-app requirement (PWA is enough).

## 2. Recommended architecture (two apps, separate permissions)

```mermaid
flowchart LR
    Phone["Android browser / PWA"]
    Phone -- "chat.<DOMAIN>" --> WebUI["Open WebUI<br/>(general AI)"]
    Phone -- "code.<DOMAIN> + Access" --> Code["OpenCode container<br/>(coding, sandboxed)"]
    WebUI --> LiteLLM["LiteLLM gateway<br/>(virtual keys, free-model allowlist)"]
    Code --> LiteLLM
    LiteLLM --> OR["OpenRouter<br/>(free models)"]
```

- **Open WebUI** — general chat/research/docs. Own accounts; signups locked after first user.
- **OpenCode** (`opencode serve`, web UI) — coding agent in its **own container**: non-root, only approved project dirs mounted, no Docker socket, caps dropped, resource limits. Separate config/permissions from chat.
- **LiteLLM** — both apps use virtual keys (free-models-only allowlist, rate limits). The real OpenRouter key stays server-side in `.env` (600) — critically, the coding container never holds it (a prompt-injected agent with shell access could otherwise exfiltrate it).
- **Remote access** — existing tunnel: `chat.<DOMAIN>` -> Open WebUI, `code.<DOMAIN>` -> OpenCode. LAN-IP binds only; no public ports.

## 3. Alternatives considered

| Option | Verdict |
| :--- | :--- |
| **Open WebUI + OpenCode + LiteLLM (recommended)** | Lightweight, separate permissions, standard integrations, $0-capable |
| LibreChat (unified) | Deferred: strong agents/MCP/code-interpreter, but Mongo+Redis+Meilisearch stack is heavy to run/backup; reconsider if unified UI becomes priority |
| Unified UI delegating to isolated OpenCode | Long-term (Phase 5): best UX, most build effort; start separate, integrate later if wanted |
| Khoj + Android app | Rejected by owner |
| Chatbox (native app) + LiteLLM | Fallback only: native app, but server is gateway-only (no harness features) |
| Telegram bot front-end | Rejected by owner: prompts must not transit Telegram cloud |
| Chatbox -> Open WebUI API | Rejected by owner: compatibility unverified, no experiments |
| OpenHands coding agent | Superseded by OpenCode: heavier (Docker-in-Docker), OpenCode fits this host better |
| On-phone-only BYOK app | Rejected by owner: harness must be self-hosted |

## 4. Security (non-negotiable for the coding agent)

- OpenCode: dedicated container, non-root user, mount **only** approved project directories (read-write only there), no Docker socket, no privileged mode, `cap_drop: ALL`, CPU/RAM limits, Git changes reviewable. Never mount home dir or `.env` files.
- **Cloudflare Access on `code.<DOMAIN>` is mandatory** (browser-based UI, so Access OTP works fine; plus OpenCode's own server password). On `chat.<DOMAIN>`: Access recommended (PWA is browser-based, long session OK); Open WebUI login is the second factor.
- Keys: OpenRouter key only in server `.env`; apps get LiteLLM virtual keys scoped to free models. Treat webpages/documents the assistant reads as untrusted input (prompt injection).
- Backups: Open WebUI data + OpenCode config/workspaces join Design 004 restic scope. Monitoring: Uptime Kuma on both hostnames.

## 5. Research tools (Phase 4)

MCP integrations as needed: web search (Brave/Exa free tiers), page fetch, GitHub, controlled filesystem. Note: search providers need their own API keys (free tiers exist) — separate from OpenRouter. Start with search+fetch only.

## 6. Phases

1. **Phase 1 — General AI (LAN-only):** LiteLLM + Open WebUI containers (live project `~/docker-compose/ai-harness/` + repo target state), free-model allowlist, first user, signups locked. Test chat quality/rate limits of free models.
2. **Phase 2 — Remote chat:** tunnel `chat.<DOMAIN>` (+ Access), Android PWA install, cellular test.
3. **Phase 3 — Coding:** OpenCode container per Section 4, `code.<DOMAIN>` behind Access + server password, test on a throwaway repo first.
4. **Phase 4 — Research:** add MCP search/fetch.
5. **Phase 5 — Evaluate:** is two-app UX enough, or build chat->coding delegation?

## 7. Open decisions at install time

- Which free OpenRouter models to allowlist (tool-calling + coding quality varies; test in Phase 1).
- Access session duration for `chat.<DOMAIN>`.
- Whether paid models are ever enabled (requires budget > $0).

---

*History: first drafted 2026-12-11 (Open WebUI vs LibreChat/Khoj/Chatbox/Telegram analysis, owner constraints recorded in DECISIONS.md). Revised same day integrating an external LLM design doc: two-app split, free-models $0 path, containerized OpenCode, Access on coding UI. No install until owner approval.*
