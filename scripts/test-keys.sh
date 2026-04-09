#!/usr/bin/env bash
# test-keys.sh
#
# Tests Qdrant multi-key authentication and collection-level access control.
# Covers all scenarios from the design spec.
#
# Usage:
#   export QDRANT_MASTER_KEY="super-secret-dev-key"
#   export QDRANT_APP_KEY_MY_APP_1="<jwt from generate-keys.sh>"
#   export QDRANT_APP_KEY_MY_APP_2="<jwt from generate-keys.sh>"
#   ./scripts/test-keys.sh
#
# The script creates test collections my-app-1 and my-app-2, runs all tests,
# then deletes those collections. Existing collections (e.g. wp_rag_1) are
# left untouched.

set -uo pipefail

QDRANT_URL="${QDRANT_URL:-http://localhost:6333}"

# ── Colour helpers ────────────────────────────────────────────────────────────

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
RESET='\033[0m'

pass() { echo -e "  ${GREEN}PASS${RESET} $1"; }
fail() { echo -e "  ${RED}FAIL${RESET} $1"; FAILURES=$((FAILURES + 1)); }

# ── Env validation ────────────────────────────────────────────────────────────

FAILURES=0
TESTS=0

die() { echo -e "${RED}ERROR:${RESET} $*" >&2; exit 1; }

[ -n "${QDRANT_MASTER_KEY:-}" ]       || die "QDRANT_MASTER_KEY is not set"
[ -n "${QDRANT_APP_KEY_MY_APP_1:-}" ] || die "QDRANT_APP_KEY_MY_APP_1 is not set"
[ -n "${QDRANT_APP_KEY_MY_APP_2:-}" ] || die "QDRANT_APP_KEY_MY_APP_2 is not set"

MASTER="$QDRANT_MASTER_KEY"
APP1="$QDRANT_APP_KEY_MY_APP_1"
APP2="$QDRANT_APP_KEY_MY_APP_2"

# ── curl helpers ──────────────────────────────────────────────────────────────

# GET with optional api-key header; returns HTTP status code only
http_get() {
    local url="$1"
    local key="${2:-}"
    if [ -n "$key" ]; then
        curl -s -o /dev/null -w "%{http_code}" -H "api-key: $key" "$url"
    else
        curl -s -o /dev/null -w "%{http_code}" "$url"
    fi
}

# PUT/POST with body and optional api-key header; returns HTTP status code only
http_put() {
    local url="$1"
    local body="$2"
    local key="${3:-}"
    if [ -n "$key" ]; then
        curl -s -o /dev/null -w "%{http_code}" \
            -X PUT -H "Content-Type: application/json" -H "api-key: $key" \
            -d "$body" "$url"
    else
        curl -s -o /dev/null -w "%{http_code}" \
            -X PUT -H "Content-Type: application/json" \
            -d "$body" "$url"
    fi
}

# DELETE with optional api-key header; returns HTTP status code only
http_delete() {
    local url="$1"
    local key="${2:-}"
    if [ -n "$key" ]; then
        curl -s -o /dev/null -w "%{http_code}" -X DELETE -H "api-key: $key" "$url"
    else
        curl -s -o /dev/null -w "%{http_code}" -X DELETE "$url"
    fi
}

# Assert an HTTP status code matches expected; increment TESTS counter
assert_status() {
    local description="$1"
    local expected="$2"
    local actual="$3"
    TESTS=$((TESTS + 1))
    if [ "$actual" = "$expected" ]; then
        pass "[$actual] $description"
    else
        fail "[$actual != $expected expected] $description"
    fi
}

# ── Collection config used for setup ─────────────────────────────────────────

# Minimal collection: 4-dim vectors, cosine distance
COLLECTION_CONFIG='{"vectors":{"size":4,"distance":"Cosine"}}'

# A test vector point
VECTOR_POINT='{"points":[{"id":1,"vector":[0.1,0.2,0.3,0.4],"payload":{"test":true}}]}'

# ── Setup ─────────────────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo -e "${BOLD}  Qdrant Multi-Key Authentication Tests${RESET}"
echo -e "${BOLD}  Target: $QDRANT_URL${RESET}"
echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo ""

echo -e "${YELLOW}[Setup] Creating test collections and inserting vectors...${RESET}"

# Delete test collections if they exist from a previous run
http_delete "$QDRANT_URL/collections/my-app-1" "$MASTER" > /dev/null
http_delete "$QDRANT_URL/collections/my-app-2" "$MASTER" > /dev/null

STATUS=$(http_put "$QDRANT_URL/collections/my-app-1" "$COLLECTION_CONFIG" "$MASTER")
[ "$STATUS" = "200" ] || die "Failed to create collection my-app-1 (got $STATUS). Is Qdrant running?"

STATUS=$(http_put "$QDRANT_URL/collections/my-app-2" "$COLLECTION_CONFIG" "$MASTER")
[ "$STATUS" = "200" ] || die "Failed to create collection my-app-2 (got $STATUS)."

# Insert a test vector into each collection
http_put "$QDRANT_URL/collections/my-app-1/points" "$VECTOR_POINT" "$MASTER" > /dev/null
http_put "$QDRANT_URL/collections/my-app-2/points" "$VECTOR_POINT" "$MASTER" > /dev/null

echo -e "${YELLOW}[Setup] Done. Collections my-app-1 and my-app-2 created.${RESET}"
echo ""

# ── Tests: No key / wrong key ─────────────────────────────────────────────────

echo -e "${BOLD}── No key / wrong key ───────────────────────────────────────────────────${RESET}"

assert_status "No key → GET /collections"          "401" "$(http_get  "$QDRANT_URL/collections")"
assert_status "Wrong key → GET /collections"       "401" "$(http_get  "$QDRANT_URL/collections" "totally-wrong-key")"

# ── Tests: Master key ─────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}── Master key ───────────────────────────────────────────────────────────${RESET}"

assert_status "Master → GET /collections"                  "200" "$(http_get "$QDRANT_URL/collections" "$MASTER")"
assert_status "Master → GET /collections/my-app-1"         "200" "$(http_get "$QDRANT_URL/collections/my-app-1" "$MASTER")"
assert_status "Master → GET /collections/my-app-2"         "200" "$(http_get "$QDRANT_URL/collections/my-app-2" "$MASTER")"
assert_status "Master → PUT point into my-app-1"           "200" "$(http_put "$QDRANT_URL/collections/my-app-1/points" "$VECTOR_POINT" "$MASTER")"
assert_status "Master → PUT point into my-app-2"           "200" "$(http_put "$QDRANT_URL/collections/my-app-2/points" "$VECTOR_POINT" "$MASTER")"

# ── Tests: my-app-1 key (manage access, all collections) ─────────────────────

echo ""
echo -e "${BOLD}── App key: my-app-1 (manage — all collections) ────────────────────────${RESET}"

assert_status "APP1 → GET /collections"                    "200" "$(http_get "$QDRANT_URL/collections" "$APP1")"
assert_status "APP1 → GET /collections/my-app-1"           "200" "$(http_get "$QDRANT_URL/collections/my-app-1" "$APP1")"
assert_status "APP1 → PUT point into my-app-1"             "200" "$(http_put "$QDRANT_URL/collections/my-app-1/points" "$VECTOR_POINT" "$APP1")"
assert_status "APP1 → GET /collections/my-app-2"           "200" "$(http_get "$QDRANT_URL/collections/my-app-2" "$APP1")"
assert_status "APP1 → PUT point into my-app-2"             "200" "$(http_put "$QDRANT_URL/collections/my-app-2/points" "$VECTOR_POINT" "$APP1")"

# ── Tests: my-app-2 key (scoped to my-app-2 only) ────────────────────────────

echo ""
echo -e "${BOLD}── App key: my-app-2 (scoped to my-app-2 collection only) ──────────────${RESET}"

assert_status "APP2 → GET /collections/my-app-2 (permitted)"  "200" "$(http_get "$QDRANT_URL/collections/my-app-2" "$APP2")"
assert_status "APP2 → PUT point into my-app-2 (permitted)"    "200" "$(http_put "$QDRANT_URL/collections/my-app-2/points" "$VECTOR_POINT" "$APP2")"
assert_status "APP2 → GET /collections/my-app-1 (blocked)"    "403" "$(http_get "$QDRANT_URL/collections/my-app-1" "$APP2")"
assert_status "APP2 → PUT point into my-app-1 (blocked)"      "403" "$(http_put "$QDRANT_URL/collections/my-app-1/points" "$VECTOR_POINT" "$APP2")"

# Test 17: list all collections with scoped token — discover actual behaviour
echo ""
echo -e "${YELLOW}[Info] Testing GET /collections with scoped token (behaviour discovery)...${RESET}"
STATUS_T17=$(http_get "$QDRANT_URL/collections" "$APP2")
TESTS=$((TESTS + 1))
if [ "$STATUS_T17" = "200" ] || [ "$STATUS_T17" = "403" ]; then
    pass "[$STATUS_T17] APP2 → GET /collections (200=filtered list, 403=denied — both valid)"
    echo -e "        ${YELLOW}→ Qdrant returned $STATUS_T17 for a scoped token listing all collections.${RESET}"
else
    fail "[$STATUS_T17] APP2 → GET /collections (expected 200 or 403)"
fi

# ── Cleanup ───────────────────────────────────────────────────────────────────

echo ""
echo -e "${YELLOW}[Cleanup] Deleting test collections my-app-1 and my-app-2...${RESET}"
http_delete "$QDRANT_URL/collections/my-app-1" "$MASTER" > /dev/null
http_delete "$QDRANT_URL/collections/my-app-2" "$MASTER" > /dev/null
echo -e "${YELLOW}[Cleanup] Done. Existing collections (e.g. wp_rag_1) were not touched.${RESET}"

# ── Summary ───────────────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
PASSED=$((TESTS - FAILURES))
if [ "$FAILURES" -eq 0 ]; then
    echo -e "${GREEN}${BOLD}  All $TESTS tests passed.${RESET}"
else
    echo -e "${RED}${BOLD}  $FAILURES of $TESTS tests FAILED. ($PASSED passed)${RESET}"
fi
echo -e "${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RESET}"
echo ""

exit "$FAILURES"
