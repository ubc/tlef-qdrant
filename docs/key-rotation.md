# Qdrant API Key Rotation Runbook

This document describes how to rotate Qdrant API keys in production.

## Background

Qdrant uses JWT RBAC for application-specific keys. The master `api_key` in the Qdrant config serves as the JWT signing secret — all app JWT tokens are signed with it. This means:

**Rotating the master key invalidates all app JWTs simultaneously.**

You must regenerate and redeploy all app tokens in the same operation as the master key rotation. Qdrant v1.17+ provides an `alt_api_key` field that allows a second (old) master key to remain valid during the deployment window, enabling zero-downtime rotation.

---

## Rotation Procedure

### Step 1: Generate a new master key

Generate a strong random string. For example:

```bash
openssl rand -base64 48 | tr -d '=/+' | head -c 64
```

### Step 2: Regenerate all app JWT tokens

Use `scripts/generate-dev-keys.sh` with the **new** master key:

```bash
export QDRANT_MASTER_KEY="<new-master-key>"
./scripts/generate-dev-keys.sh
```

Note the output — you will need the new tokens for all consuming apps.

### Step 3: Update Vault

Store all secrets in Vault before deploying anything:

```
qdrant_<appname>_production_api_key   ← new master key
qdrant_<appname>_app_key              ← new JWT for each consuming app (signed with new master)
```

For example, if the consuming apps are named `biocbot` and `wp-indexer`:

```
qdrant_biocbot_production_api_key
qdrant_biocbot_app_key
qdrant_wp_indexer_app_key
```

### Step 4: Add alt_api_key to Qdrant config (zero-downtime window)

Before deploying the new master key, temporarily add `alt_api_key` pointing to the **old** master key. This lets Qdrant accept both old and new master keys during the rollout:

```yaml
service:
  api_key: "<new-master-key>"
  alt_api_key: "<old-master-key>"   # temporary — remove after rollout
  jwt_rbac: true
```

Add `alt_api_key` to your Ansible config template and the corresponding Vault secret (e.g. `qdrant_<appname>_alt_api_key`) before this step.

### Step 5: Deploy Qdrant config

Run the Ansible playbook to deploy the updated Qdrant config (with both `api_key` and `alt_api_key`). Qdrant will now accept both master keys.

### Step 6: Deploy all app configs

Run the Ansible playbooks for all consuming apps. Each app picks up its new JWT token from Vault. Old JWTs (signed with the old master key) continue to work via `alt_api_key` during this window.

### Step 7: Remove alt_api_key

Once all apps are confirmed updated, remove `alt_api_key` from the Qdrant config and Vault, then redeploy Qdrant:

```yaml
service:
  api_key: "<new-master-key>"
  # alt_api_key removed
  jwt_rbac: true
```

The old master key is now invalid. Old JWTs will be rejected.

---

## Checklist

- [ ] New master key generated
- [ ] All app JWTs regenerated with new master key
- [ ] All new secrets stored in Vault
- [ ] `alt_api_key` added to Qdrant config
- [ ] Qdrant deployed (accepting both old and new keys)
- [ ] All consuming apps deployed (using new JWTs)
- [ ] All apps confirmed healthy
- [ ] `alt_api_key` removed from Qdrant config and Vault
- [ ] Qdrant redeployed (old key fully retired)

---

## Adding a New App Key

When onboarding a new application that needs its own scoped Qdrant key:

1. Decide the access scope: one or more specific collections with `r` (read-only) or `rw` (read-write) access per collection
2. Run `scripts/new-app-key.sh` — the script will prompt for the app name, master key, and collection/access pairs, then generate and copy the token
3. Store the JWT in Vault using the suggested secret name (`qdrant_<appname>_app_key`)
4. Reference it in the consuming app's Ansible role

No master key rotation is needed when adding new app keys.

---

## Revoking a Single App Key

Individual JWT tokens cannot be revoked without rotating the master key (there is no token blocklist in Qdrant). If a single app key is compromised:

- If the key has collection-scoped access: the blast radius is limited to that collection. Assess whether full rotation is needed.
- If the key has `"m"` (manage) access: treat as a full master key compromise and rotate immediately.

For non-emergency revocation (e.g. decommissioning an app), simply stop deploying that JWT to the app. It will remain technically valid until the next master key rotation.
