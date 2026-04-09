#!/usr/bin/env bash
# new-app-key.sh
#
# Interactively generates a scoped Qdrant app JWT token for a named application.
# The token is signed with the master API key and grants per-collection access.
#
# Usage:
#   ./scripts/new-app-key.sh
#
# The script will prompt for:
#   - App name (for labelling and Vault secret name suggestion)
#   - Master key (input hidden)
#   - One or more collections and their access levels (r or rw)
#
# Requirements: bash, openssl, base64 (all standard on macOS and Linux)

set -euo pipefail

# ── Colour helpers ────────────────────────────────────────────────────────────

BOLD='\033[1m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
RESET='\033[0m'
DIM='\033[2m'

die() { echo -e "${RED}ERROR:${RESET} $*" >&2; exit 1; }

# ── JWT helpers ───────────────────────────────────────────────────────────────

# Encode a string as URL-safe base64 (no padding)
b64url() {
    printf '%s' "$1" | base64 | tr '+/' '-_' | tr -d '='
}

# Build a JWT: b64url(header).b64url(payload) signed with HMAC-SHA256
make_jwt() {
    local payload="$1"
    local secret="$2"

    local header='{"alg":"HS256","typ":"JWT"}'
    local h
    h=$(b64url "$header")
    local p
    p=$(b64url "$payload")

    local signing_input="$h.$p"
    local sig
    sig=$(printf '%s' "$signing_input" \
        | openssl dgst -sha256 -hmac "$secret" -binary \
        | base64 | tr '+/' '-_' | tr -d '=')

    printf '%s' "$signing_input.$sig"
}

# ── Prompt helpers ────────────────────────────────────────────────────────────

DIVIDER="━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

prompt() {
    local label="$1"
    local hint="${2:-}"
    if [ -n "$hint" ]; then
        echo -e "  ${BOLD}${label}${RESET} ${DIM}${hint}${RESET}"
    else
        echo -e "  ${BOLD}${label}${RESET}"
    fi
    printf "  > "
}

# ── Main ─────────────────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}${DIVIDER}${RESET}"
echo -e "${BOLD}  New Qdrant App Key${RESET}"
echo -e "${BOLD}${DIVIDER}${RESET}"
echo ""

# 1. App name
prompt "App name:" "(e.g. biocbot, wp-indexer)"
read -r APP_NAME
[ -n "$APP_NAME" ] || die "App name cannot be empty."

# 2. Master key (hidden)
echo ""
prompt "Master key:" "(the api_key value from your Qdrant config — input hidden)"
read -rs MASTER_KEY
echo ""   # newline after hidden input
[ -n "$MASTER_KEY" ] || die "Master key cannot be empty."

# 3. Collection loop
echo ""
echo -e "  ${BOLD}Collections${RESET} ${DIM}(add one or more — press Enter with no name when done)${RESET}"
echo ""

COLLECTION_NAMES=()
COLLECTION_ACCESS=()

while true; do
    printf "  Collection name (e.g. wp_rag_1): "
    read -r COLL_NAME

    [ -n "$COLL_NAME" ] || break

    echo ""
    echo -e "  Access level for ${BOLD}${COLL_NAME}${RESET}:"
    echo -e "    1) r   — read-only"
    echo -e "    2) rw  — read + write"
    printf "  Choice [1/2]: "
    read -r ACCESS_CHOICE
    echo ""

    case "$ACCESS_CHOICE" in
        1|r)  COLL_ACCESS="r"  ;;
        2|rw) COLL_ACCESS="rw" ;;
        *) echo -e "  ${RED}Invalid choice — enter 1 or 2.${RESET}"; echo ""; continue ;;
    esac

    COLLECTION_NAMES+=("$COLL_NAME")
    COLLECTION_ACCESS+=("$COLL_ACCESS")

    echo -e "  ${GREEN}Added:${RESET} ${COLL_NAME} → ${COLL_ACCESS}"
    echo ""
done

[ ${#COLLECTION_NAMES[@]} -gt 0 ] || die "At least one collection is required."

# 4. Confirmation summary
echo -e "${BOLD}${DIVIDER}${RESET}"
echo -e "${BOLD}  Confirm${RESET}"
echo -e "${BOLD}${DIVIDER}${RESET}"
echo ""
echo -e "  App name : ${BOLD}${APP_NAME}${RESET}"
echo -e "  Collections:"
for i in "${!COLLECTION_NAMES[@]}"; do
    LABEL="read-only"
    [ "${COLLECTION_ACCESS[$i]}" = "rw" ] && LABEL="read-write"
    printf "    %-30s →  %s\n" "${COLLECTION_NAMES[$i]}" "$LABEL"
done
echo ""

printf "  Generate key? [y/N]: "
read -r CONFIRM
echo ""

[[ "$CONFIRM" =~ ^[Yy]$ ]] || { echo "  Aborted."; echo ""; exit 1; }

# 5. Build payload
# Construct JSON access array: [{"collection":"name","access":"r|rw"},…]
ACCESS_ARRAY="["
for i in "${!COLLECTION_NAMES[@]}"; do
    [ $i -gt 0 ] && ACCESS_ARRAY+=","
    ACCESS_ARRAY+="{\"collection\":\"${COLLECTION_NAMES[$i]}\",\"access\":\"${COLLECTION_ACCESS[$i]}\"}"
done
ACCESS_ARRAY+="]"

PAYLOAD="{\"access\":${ACCESS_ARRAY}}"

# 6. Generate JWT
TOKEN=$(make_jwt "$PAYLOAD" "$MASTER_KEY")

# Derive Vault secret name: lowercase, spaces/hyphens → underscores
VAULT_NAME="qdrant_$(echo "$APP_NAME" | tr '[:upper:]' '[:lower:]' | tr ' -' '_')_app_key"

# 7. Output
echo -e "${BOLD}${DIVIDER}${RESET}"
echo -e "${BOLD}  New Qdrant App Key — ${APP_NAME}${RESET}"
echo -e "${BOLD}${DIVIDER}${RESET}"
echo ""
echo -e "  Collections:"
for i in "${!COLLECTION_NAMES[@]}"; do
    LABEL="read-only"
    [ "${COLLECTION_ACCESS[$i]}" = "rw" ] && LABEL="read-write"
    printf "    %-30s →  %s\n" "${COLLECTION_NAMES[$i]}" "$LABEL"
done
echo ""
echo -e "  Vault secret name: ${BOLD}${VAULT_NAME}${RESET}"
echo ""
echo -e "  Token:"
echo -e "    ${TOKEN}"
echo ""

# 8. Clipboard
if command -v pbcopy &>/dev/null; then
    printf '%s' "$TOKEN" | pbcopy
    echo -e "  ${GREEN}✓ Copied to clipboard (pbcopy)${RESET}"
    echo ""
fi

echo -e "${BOLD}${DIVIDER}${RESET}"
echo ""
