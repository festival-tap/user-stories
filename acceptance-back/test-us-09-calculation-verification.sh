#!/bin/bash
# =============================================================================
# Acceptance Test: US-09 - Verify spending calculation accuracy
# =============================================================================
#
# Associated User Story:
#   US-09: As a festival administrator, I want to verify that the spending
#          report accurately calculates the dispensed volume and total cost
#          based on the tap's flow rate and the time it was left open, so that
#          billing is fair and transparent.
#
# Scenario Description:
#   This test verifies the mathematical integrity of the /spending endpoint.
#   It creates a dispenser, simulates a precise pour duration by providing
#   explicit ISO-8601 timestamps for open/close events, and then asserts that
#   the returned API values match the expected mathematical calculations.
#
# Mathematical Formulas Verified:
#   1. duration_seconds = closed_epoch - opened_epoch
#   2. expected_volume = duration_seconds * flow_volume
#   3. expected_total_spent = expected_volume
#   4. expected_total_price = expected_total_spent * beer_price
#
# Prerequisites:
#   - The backend must be running (BASE_URL injected by cloud-deploy)
#   - Admin credentials (ADMIN_USER / ADMIN_PASS injected by cloud-deploy)
#   - Required tools: curl, jq, awk, and python3 or date
#
# Expected output:
#   Each step prints PASS or FAIL; final line prints "✅ US-09 PASSED" on success.
# =============================================================================

set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080/api/v1}"
ADMIN_USER="${ADMIN_USER:-admin}"
ADMIN_PASS="${ADMIN_PASS:-admax}"
ADMIN_AUTH="-u ${ADMIN_USER}:${ADMIN_PASS}"

fail() { echo "FAIL: $1"; exit 1; }
pass() { echo "PASS: $1"; }

echo "=== US-09: Calculation Verification ==="

# Helper to perform curl and extract status code and body
do_curl() {
    local method=$1
    local url=$2
    local data=$3
    local response_file
    response_file=$(mktemp)
    local http_code
    http_code=$(curl -s -w "%{http_code}" $ADMIN_AUTH -X "$method" "$url" -H "Content-Type: application/json" -d "$data" -o "$response_file")
    local body
    body=$(cat "$response_file")
    rm -f "$response_file"
    echo "$http_code|$body"
}

# Portable ISO-8601 UTC timestamp -> Unix epoch seconds (works on macOS BSD & Linux GNU)
iso_to_epoch() {
    local iso_ts="$1"
    if command -v python3 >/dev/null 2>&1; then
        python3 -c 'import datetime, sys; s = sys.argv[1].replace("Z", "+00:00"); print(int(datetime.datetime.fromisoformat(s).timestamp()))' "$iso_ts"
        return 0
    fi
    if date -u -d "$iso_ts" +%s >/dev/null 2>&1; then
        date -u -d "$iso_ts" +%s
        return 0
    fi
    if date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$iso_ts" +%s >/dev/null 2>&1; then
        date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$iso_ts" +%s
        return 0
    fi
    fail "Unable to parse ISO-8601 timestamp: $iso_ts"
}

# Helper for float comparison (allows tiny margin for floating point differences)
assert_float_equal() {
    local actual=$1
    local expected=$2
    local message=$3
    awk -v actual="$actual" -v expected="$expected" 'BEGIN {exit !(actual == expected || (actual > expected - 0.0001 && actual < expected + 0.0001))}' || {
        fail "$message. Expected: $expected, Got: $actual"
    }
}

# 1. Create a dispenser with a known flow volume
FLOW_VOLUME="0.064"
result=$(do_curl "POST" "$BASE_URL/dispenser" "{\"flow_volume\": $FLOW_VOLUME}")
http_code=$(echo "$result" | cut -d'|' -f1)
body=$(echo "$result" | cut -d'|' -f2-)
if [ "$http_code" != "201" ]; then
    fail "Failed to create dispenser: HTTP $http_code, body: $body"
fi
tapId=$(echo "$body" | jq -r '.id')
if [ -z "$tapId" ] || [ "$tapId" = "null" ]; then
    fail "Failed to extract tapId from response: $body"
fi

# 2. Open the tap with a fixed timestamp
OPENED_AT="2026-01-01T12:00:00Z"
status=$(curl -s -o /dev/null -w "%{http_code}" -X PUT "$BASE_URL/dispenser/$tapId/status" -H "Content-Type: application/json" -d "{\"status\": \"open\", \"updated_at\": \"$OPENED_AT\"}")
if [ "$status" != "204" ]; then
    fail "Failed to open tap: HTTP $status"
fi

# 3. Close the tap 10 seconds later
CLOSED_AT="2026-01-01T12:00:10Z"
status=$(curl -s -o /dev/null -w "%{http_code}" -X PUT "$BASE_URL/dispenser/$tapId/status" -H "Content-Type: application/json" -d "{\"status\": \"close\", \"updated_at\": \"$CLOSED_AT\"}")
if [ "$status" != "204" ]; then
    fail "Failed to close tap: HTTP $status"
fi

# 4. Fetch the spending report
REPORT=$(curl -s $ADMIN_AUTH "$BASE_URL/dispenser/$tapId/spending")
usages_len=$(echo "$REPORT" | jq -r '.usages | length // 0')
if [ "$usages_len" -lt 1 ]; then
    fail "Expected at least 1 usage entry in spending report, got: $REPORT"
fi

# Extract fields from the first usage line
ACTUAL_OPENED_AT=$(echo "$REPORT" | jq -r '.usages[0].opened_at')
ACTUAL_CLOSED_AT=$(echo "$REPORT" | jq -r '.usages[0].closed_at')
ACTUAL_FLOW_VOLUME=$(echo "$REPORT" | jq -r '.usages[0].flow_volume')
ACTUAL_TOTAL_SPENT=$(echo "$REPORT" | jq -r '.usages[0].total_spent')
ACTUAL_VOLUME_DISPENSED=$(echo "$REPORT" | jq -r '.usages[0].volume_dispensed')
ACTUAL_BEER_PRICE=$(echo "$REPORT" | jq -r '.usages[0].beer_price')
ACTUAL_TOTAL_PRICE=$(echo "$REPORT" | jq -r '.usages[0].total_price')

# Verify the required fields are present (Red phase guard)
if [ "$ACTUAL_OPENED_AT" == "null" ] || [ "$ACTUAL_CLOSED_AT" == "null" ] || [ "$ACTUAL_FLOW_VOLUME" == "null" ] || [ "$ACTUAL_TOTAL_SPENT" == "null" ] || [ "$ACTUAL_VOLUME_DISPENSED" == "null" ] || [ "$ACTUAL_BEER_PRICE" == "null" ] || [ "$ACTUAL_TOTAL_PRICE" == "null" ]; then
    fail "Missing required calculation fields in API response: $REPORT"
fi

# 5. Calculate Expected Values
OPENED_EPOCH=$(iso_to_epoch "$ACTUAL_OPENED_AT")
CLOSED_EPOCH=$(iso_to_epoch "$ACTUAL_CLOSED_AT")
DURATION=$((CLOSED_EPOCH - OPENED_EPOCH))

EXPECTED_VOLUME=$(awk -v d="$DURATION" -v f="$ACTUAL_FLOW_VOLUME" 'BEGIN {print d * f}')
EXPECTED_TOTAL_SPENT="$EXPECTED_VOLUME"
EXPECTED_TOTAL_PRICE=$(awk -v s="$EXPECTED_TOTAL_SPENT" -v p="$ACTUAL_BEER_PRICE" 'BEGIN {print s * p}')

# 6. Assert Calculations
echo "  -> Duration: $DURATION seconds"

assert_float_equal "$ACTUAL_VOLUME_DISPENSED" "$EXPECTED_VOLUME" "volume_dispensed calculation mismatch"
pass "Check 1: volume_dispensed = duration * flow_volume"

assert_float_equal "$ACTUAL_TOTAL_SPENT" "$EXPECTED_TOTAL_SPENT" "total_spent calculation mismatch"
pass "Check 2: total_spent = volume_dispensed"

assert_float_equal "$ACTUAL_TOTAL_PRICE" "$EXPECTED_TOTAL_PRICE" "total_price calculation mismatch"
pass "Check 3: total_price = total_spent * beer_price"

echo "✅ US-09 PASSED"