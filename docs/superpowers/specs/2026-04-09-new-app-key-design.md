---
date: 2026-04-09
status: Approved
---

# New App Key Generation Utility — Design Spec

## Overview

Add an interactive script (`scripts/new-app-key.sh`) for generating production-ready Qdrant app JWT keys scoped to one or more specific collections. Rename the existing `scripts/generate-keys.sh` to `scripts/generate-dev-keys.sh` to better reflect its local-dev-only purpose, and update all references in docs accordingly. Also correct the Vault secret naming convention in existing docs.

---

## 1. Files Changed

| File | Change |
|---|---|
| `scripts/new-app-key.sh` | New: interactive production key generation utility |
| `scripts/generate-keys.sh` | Renamed to `scripts/generate-dev-keys.sh` |
| `readme.md` | Update `generate-keys.sh` → `generate-dev-keys.sh`; add section documenting `new-app-key.sh` |
| `docs/key-rotation.md` | Update `generate-keys.sh` → `generate-dev-keys.sh`; fix Vault secret naming convention |

---

## 2. `new-app-key.sh` — Interactive Flow

The script prompts the user in this order:

1. **App name** — a label for display and Vault naming only (e.g. `biocbot`, `wp-indexer`). Not included in the JWT payload. Spaces/hyphens normalised to underscores for the Vault name suggestion.
2. **Master key** — prompted with `read -s` (input hidden, no echo). Validated non-empty.
3. **Collection loop** — repeats until the user indicates they are done:
   - Collection name (e.g. `wp_rag_1`), with an example shown
   - Access level: `r` (read-only) or `rw` (read-write), presented as a numbered choice
4. **Confirmation summary** — prints app name and all collection/access pairs, then asks `Generate key? [y/N]`. Defaults to no.
5. **JWT generation** — builds the access array payload, signs with the master key using the same HS256 / `openssl` approach as `generate-dev-keys.sh`.
6. **Clipboard** — if `pbcopy` is available, copies the token and prints a confirmation note.

No `exp` claim is added — token lifetime is managed by master key rotation.

`"m"` (manage) access is intentionally not offered by this script. It is available via the master key only.

---

## 3. JWT Payload

The payload is always an access array (no global-level access):

```json
{"access":[{"collection":"<name>","access":"r|rw"},…]}
```

Example for two collections:

```json
{"access":[{"collection":"wp_rag_1","access":"r"},{"collection":"wp_rag_2","access":"rw"}]}
```

---

## 4. Output Format

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
  New Qdrant App Key — biocbot
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

  Collections:
    wp_rag_1   →  read-only
    wp_rag_2   →  read-write

  Vault secret name: qdrant_biocbot_app_key

  Token:
    eyJhbGci...

  ✓ Copied to clipboard (pbcopy)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

---

## 5. Vault Secret Naming Convention

The correct pattern is:

```
qdrant_<appname>_app_key
```

Example: `qdrant_biocbot_app_key`

All existing docs that used the old pattern (`qdrant_biocbot_app_key_my_app_1`, etc.) are updated to reflect this.

---

## 6. Implementation Notes

- JWT helpers (`b64url`, `make_jwt`) are duplicated from `generate-dev-keys.sh` — acceptable given there are only two scripts. Extract to a shared lib if a third script is needed.
- `read -s` is used for the master key prompt; a newline is printed after to keep terminal output clean.
- The script exits with a non-zero status if the user declines at the confirmation prompt.
- `pbcopy` availability is checked with `command -v pbcopy` before attempting to copy.
