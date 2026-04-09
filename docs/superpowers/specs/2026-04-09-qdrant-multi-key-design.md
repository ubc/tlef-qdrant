# Qdrant Multi-Key Authentication Design

**Date:** 2026-04-09
**Status:** Approved

## Overview

Add support for multiple application-specific API keys to the Qdrant Docker setup, using Qdrant's JWT RBAC feature. Includes a local dev configuration with hardcoded keys, a test suite to verify all access control scenarios, and a production plan for HashiCorp Vault + Ansible integration.

---

## 1. Docker & Config Changes

**Version upgrade:** `qdrant/qdrant:v1.14.1` → `qdrant/qdrant:v1.17.1`

**Config addition** (inline config in `docker-compose.yml`):

```yaml
service:
  api_key: "master-key-here"
  jwt_rbac: true   # enables JWT tokens as valid API credentials
```

The master key doubles as the JWT signing secret. Qdrant verifies JWT tokens by checking the HS256 signature against the master key — no list of valid tokens is stored anywhere.

**Qdrant global JWT access levels** (from official docs):
- `"r"` — read-only across all collections
- `"m"` — manage/admin (full access including collection creation/deletion)
- Array of `{"collection": "<name>", "access": "r"|"rw"}` — per-collection scoping

There is no global "read-write without admin" level. For an app key that must access all collections with r/w, `"m"` is the closest available option.

---

## 2. API Keys

Three credentials in total for local dev:

| Label | Type | JWT `access` claim | Permissions |
|---|---|---|---|
| `QDRANT_MASTER_KEY` | Plain string | N/A (signing secret) | Full admin |
| `QDRANT_APP_KEY_MY_APP_1` | JWT (HS256) | `"m"` | All collections r/w + admin |
| `QDRANT_APP_KEY_MY_APP_2` | JWT (HS256) | `[{"collection":"my-app-2","access":"rw"}]` | Only `my-app-2` collection, r/w |

All three are used identically by clients: passed as the `api-key` request header. Consumers do not need to know that app keys are JWTs.

**JWT token properties for local dev:**
- Algorithm: HS256
- Signing secret: the master key value
- No `exp` claim (tokens do not expire) — acceptable for local dev only

### Generation script

`scripts/generate-keys.sh` — bash script using `openssl` and standard base64 tools. Takes no arguments; reads the master key from a `QDRANT_MASTER_KEY` environment variable. Outputs the two app JWTs clearly labelled. Run once; paste output into `docker-compose.yml` as comments alongside the config block. The values are stored as comments (not environment variables) so they are visible for local testing but clearly marked as dev-only. These values must never be committed to a shared repo with real production keys.

---

## 3. Test Script

`scripts/test-keys.sh` — bash + curl. Reads the three key values from environment variables (`QDRANT_MASTER_KEY`, `QDRANT_APP_KEY_MY_APP_1`, `QDRANT_APP_KEY_MY_APP_2`).

### Setup phase (master key)
- Creates two test collections: `my-app-1` and `my-app-2`
- Inserts one test vector into each

### Test scenarios

| # | Key | Action | Expected |
|---|---|---|---|
| 1 | None | GET `/collections` | 401 |
| 2 | Wrong key | GET `/collections` | 401 |
| 3 | Master | GET `/collections` | 200, sees both |
| 4 | Master | Read from `my-app-1` | 200 |
| 5 | Master | Read from `my-app-2` | 200 |
| 6 | Master | Write to `my-app-1` | 200 |
| 7 | Master | Write to `my-app-2` | 200 |
| 8 | `my-app-1` key | GET `/collections` | 200 |
| 9 | `my-app-1` key | Read from `my-app-1` | 200 |
| 10 | `my-app-1` key | Write to `my-app-1` | 200 |
| 11 | `my-app-1` key | Read from `my-app-2` | 200 |
| 12 | `my-app-1` key | Write to `my-app-2` | 200 |
| 13 | `my-app-2` key | Read from `my-app-2` | 200 |
| 14 | `my-app-2` key | Write to `my-app-2` | 200 |
| 15 | `my-app-2` key | Read from `my-app-1` | 403 |
| 16 | `my-app-2` key | Write to `my-app-1` | 403 |
| 17 | `my-app-2` key | GET `/collections` | 200 (filtered) or 403 — verify actual behaviour |

### Output
- Colour-coded `PASS` / `FAIL` per test with HTTP status shown
- Summary: total pass/fail count

### Cleanup phase
- Deletes `my-app-1` and `my-app-2` test collections
- Leaves `wp_rag_1` (and any other existing collections) untouched

---

## 4. Production Vault Plan

### Vault secrets

Extend existing pattern — same naming convention, new entries:

```
qdrant_biocbot_production_api_key        # existing master key
qdrant_biocbot_app_key_my_app_1          # new: JWT for my-app-1
qdrant_biocbot_app_key_my_app_2          # new: JWT for my-app-2
```

### Ansible variable additions

```yaml
# existing
qdrant_api_key_vault_var: 'qdrant_biocbot_production_api_key'

# new
qdrant_app_key_my_app_1_vault_var: 'qdrant_biocbot_app_key_my_app_1'
qdrant_app_key_my_app_2_vault_var: 'qdrant_biocbot_app_key_my_app_2'
```

### Qdrant config template change

One addition only: `jwt_rbac: true`. Master key reference is unchanged. App JWTs are not configured in Qdrant — they live only in consuming app configs and are fetched from Vault by those apps' Ansible roles.

### Key rotation procedure

Because app JWTs are signed with the master key, rotating the master key invalidates all app JWTs simultaneously. Rotation must be atomic:

1. Generate new master key
2. Re-sign all app JWTs with the new master key (re-run `scripts/generate-keys.sh` equivalent)
3. Update all Vault secrets (master + all app JWTs) before deploying
4. Use Qdrant's `alt_api_key` config (v1.17+) to hold the old master key during the deployment window, allowing zero-downtime rotation
5. Deploy updated Qdrant config + all app configs in one Ansible run
6. Remove `alt_api_key` from config in a follow-up run once all apps are confirmed updated

Rotation procedure is documented in `docs/key-rotation.md`.

---

## 5. Files Created / Modified

| File | Change |
|---|---|
| `docker-compose.yml` | Bump version to v1.17.1, add `jwt_rbac: true`, add app key comments |
| `scripts/generate-keys.sh` | New: generates app JWTs from master key |
| `scripts/test-keys.sh` | New: full test suite (bash + curl) |
| `docs/key-rotation.md` | New: key rotation runbook |
| `readme.md` | Update: document new keys, how to generate, how to test |
