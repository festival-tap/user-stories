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
#   1. duration_seconds = (closed_at - opened_at) / 1000
#   2. expected_volume = duration_seconds * flow_volume
#   3. expected_total_spent = expected_volume (assuming 1 Liter = 1 unit of spent)
#   4. expected_total_price = expected_total_spent * beer_price
#
# Example Calculation:
#   - flow_volume = 0.064 L/s
#   - opened_at   = 2026-01-01T12:00:00Z
#   - closed_at   = 2026-01-01T12:00:10Z (Duration = 10 seconds)
#   - beer_price  = 12.25 €/L
#   - Volume Dispensed = 10 * 0.064 = 0.64 L
#   - Total Spent      = 0.64
#   - Total Price      = 0.64 * 12.25 = 7.84 €
#
# Prerequisites:
#   - The backend must be running (BASE_URL injected by cloud-deploy)
#   - Admin credentials (ADMIN_USER / ADMIN_PASS injected by cloud-deploy)
#   - Required tools: curl, jq, awk, date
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

# Helper to perform curl
do_curl() {
    local method=$1
    local url=$2
    local data=$3
    local response_file=$(mktemp)
    local http_code=$(curl -s -w "%{http_code}" $ADMIN_AUTH -X "$method" "$url" -H "Content-Type: application/json" -d "$data" -o "$response_file")
    local body=$(cat "$response_file")
    rm -f "$response_file"
    echo "$http_code|$body"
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

# Extract fields from the first usage line
ACTUAL_OPENED_AT=$(echo "$REPORT" | jq -r '.usages[0].opened_at')
ACTUAL_CLOSED_AT=$(echo "$REPORT" | jq -r '.usages[0].closed_at')
ACTUAL_FLOW_VOLUME=$(echo "$REPORT" | jq -r '.usages[0].flow_volume')
ACTUAL_TOTAL_SPENT=$(echo "$REPORT" | jq -r '.usages[0].total_spent')
ACTUAL_VOLUME_DISPENSED=$(echo "$REPORT" | jq -r '.usages[0].volume_dispensed')
ACTUAL_BEER_PRICE=$(echo "$REPORT" | jq -r '.usages[0].beer_price')
ACTUAL_TOTAL_PRICE=$(echo "$REPORT" | jq -r '.usages[0].total_price')

# Verify the required fields are present (Red phase guard)
if [ "$ACTUAL_VOLUME_DISPENSED" == "null" ] || [ "$ACTUAL_BEER_PRICE" == "null" ] || [ "$ACTUAL_TOTAL_PRICE" == "null" ]; then
    fail "Missing required calculation fields (volume_dispensed, beer_price, total_price) in API response."
fi

# 5. Calculate Expected Values
OPENED_EPOCH=$(date -d "$ACTUAL_OPENED_AT" +%s)
CLOSED_EPOCH=$(date -d "$ACTUAL_CLOSED_AT" +%s)
DURATION=$((CLOSED_EPOCH - OPENED_EPOCH))

EXPECTED_VOLUME=$(awk "BEGIN {print $DURATION * $ACTUAL_FLOW_VOLUME}")
EXPECTED_TOTAL_SPENT="$EXPECTED_VOLUME"
EXPECTED_TOTAL_PRICE=$(awk "BEGIN {print $EXPECTED_TOTAL_SPENT * $ACTUAL_BEER_PRICE}")

# Helper for float comparison (allows tiny margin for floating point differences)
assert_float_equal() {
    local actual=$1
    local expected=$2
    local message=$3
    awk -v actual="$actual" -v expected="$expected" 'BEGIN {exit !(actual == expected || (actual > expected - 0.0001 && actual < expected + 0.0001))}' || {
        fail "$message. Expected: $expected, Got: $actual"
    }
}

# 6. Assert Calculations
echo "  -> Duration: $DURATION seconds"

# Check 1: Volume Dispensed = Duration * Flow Volume
assert_float_equal "$ACTUAL_VOLUME_DISPENSED" "$EXPECTED_VOLUME" "volume_dispensed calculation mismatch"
pass "Check 1: volume_dispensed = duration * flow_volume"

# Check 2: Total Spent = Volume Dispensed
assert_float_equal "$ACTUAL_TOTAL_SPENT" "$EXPECTED_TOTAL_SPENT" "total_spent calculation mismatch"
pass "Check 2: total_spent = volume_dispensed"

# Check 3: Total Price = Total Spent * Beer Price
assert_float_equal "$ACTUAL_TOTAL_PRICE" "$EXPECTED_TOTAL_PRICE" "total_price calculation mismatch"
pass "Check 3: total_price = total_spent * beer_price"

echo "✅ US-09 PASSED"