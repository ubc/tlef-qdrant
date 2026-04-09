#!/usr/bin/env bash
# generate-dev-keys.sh
#
# Generates HS256 JWT tokens for Qdrant app-specific API keys.
# Tokens are signed with the master API key, which Qdrant uses as the JWT secret.
#
# Usage:
#   export QDRANT_MASTER_KEY="your-master-key"
#   ./scripts/generate-dev-keys.sh
#
# Output: two JWT tokens, clearly labelled. Paste them into docker-compose.yml
# as comments (see the placeholder section in the config block).
#
# Requirements: bash, openssl, base64 (all standard on macOS and Linux)

set -euo pipefail

# ── Helpers ──────────────────────────────────────────────────────────────────

die() { echo "ERROR: $*" >&2; exit 1; }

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

# ── Main ─────────────────────────────────────────────────────────────────────

if [ -z "${QDRANT_MASTER_KEY:-}" ]; then
    die "QDRANT_MASTER_KEY environment variable is not set.
Set it to the value of 'api_key' in your docker-compose.yml, e.g.:
  export QDRANT_MASTER_KEY=\"super-secret-dev-key\""
fi

SECRET="$QDRANT_MASTER_KEY"

# my-app-1: manage access (full r/w + admin across all collections)
# "m" = manage level — the only global r/w option Qdrant JWT supports
PAYLOAD_APP1='{"access":"m"}'
JWT_APP1=$(make_jwt "$PAYLOAD_APP1" "$SECRET")

# my-app-2: read-write scoped to the my-app-2 collection only
PAYLOAD_APP2='{"access":[{"collection":"my-app-2","access":"rw"}]}'
JWT_APP2=$(make_jwt "$PAYLOAD_APP2" "$SECRET")

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Qdrant App JWT Tokens"
echo "  Signed with master key. For LOCAL DEV only — do not commit to a"
echo "  shared repo with real production keys."
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "QDRANT_APP_KEY_MY_APP_1"
echo "  Access : all collections (manage/admin)"
echo "  Token  : $JWT_APP1"
echo ""
echo "QDRANT_APP_KEY_MY_APP_2"
echo "  Access : my-app-2 collection only (read-write)"
echo "  Token  : $JWT_APP2"
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "Next steps:"
echo "  1. Paste the tokens into the comment block in docker-compose.yml"
echo "  2. Set them as env vars before running test-keys.sh:"
echo "     export QDRANT_MASTER_KEY=\"$SECRET\""
echo "     export QDRANT_APP_KEY_MY_APP_1=\"$JWT_APP1\""
echo "     export QDRANT_APP_KEY_MY_APP_2=\"$JWT_APP2\""
echo "  3. Run: ./scripts/test-keys.sh"
echo ""
