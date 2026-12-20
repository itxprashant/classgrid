#!/usr/bin/env bash
# Download the room allotment PDF, extract venues, and update production catalog.
#
# Requires:
#   - Network access to roombooking.iitd.ac.in (or --use-local)
#   - python3 + pypdf/PyPDF2
#   - SSH to prod (Host alias mydevclub, or deploy.env / DEPLOY_*)
#
# Usage (from repo root):
#   ./scripts/sync_venues.sh 2601
#   ./scripts/sync_venues.sh 2601 --no-deploy    # skip API + static deploy
#   ./scripts/sync_venues.sh 2601 --use-local    # skip PDF download; use data/Room_Allotment_Chart.pdf
#   ./scripts/sync_venues.sh 2601 --dry-run      # download + extract only
#
# Steps:
#   1. Download Room_Allotment_Chart.pdf → data/
#   2. Extract data/venue_map.json + regenerate campus_rooms.json
#   3. Update lectureHall on the VM via run_on_prod.sh sync_venues.js
#   4. Restart API cache + deploy static campus_rooms.json
#
# Lower-level: scripts/extract_venue_map.py, scripts/db/sync_venues.js

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SEMESTER="${1:-}"
shift || true

if [[ -z "$SEMESTER" || "$SEMESTER" == -* ]]; then
    echo "Usage: $0 <semester> [--no-deploy] [--use-local] [--dry-run]" >&2
    echo "Example: $0 2601" >&2
    exit 1
fi

NO_DEPLOY=0
DRY_RUN=0
USE_LOCAL=0
for arg in "$@"; do
    case "$arg" in
        --no-deploy) NO_DEPLOY=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --use-local) USE_LOCAL=1 ;;
        -h|--help)
            sed -n '2,22p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (try --no-deploy | --use-local | --dry-run)" >&2
            exit 1
            ;;
    esac
done

PDF_URL="${ROOM_ALLOTMENT_PDF_URL:-https://roombooking.iitd.ac.in/allot/files/Room_Allotment_Chart.pdf}"
PDF_PATH="${REPO_ROOT}/data/Room_Allotment_Chart.pdf"
MAP_PATH="${REPO_ROOT}/data/venue_map.json"
export ROOM_ALLOTMENT_SOURCE_SEMESTER="${ROOM_ALLOTMENT_SOURCE_SEMESTER:-${SEMESTER}}"

mkdir -p "${REPO_ROOT}/data"

if [[ "$USE_LOCAL" -eq 1 ]]; then
    if [[ ! -f "$PDF_PATH" ]]; then
        echo "Local PDF not found: ${PDF_PATH}" >&2
        exit 1
    fi
    echo "==> [1/4] Using local PDF ${PDF_PATH}"
else
    echo "==> [1/4] Download allotment PDF"
    TMP_PDF="$(mktemp)"
    # IITD TLS often lacks a public chain locally; curl -k matches extract_venue_map.py.
    if ! curl -k -sS -L -o "${TMP_PDF}" --connect-timeout 30 "${PDF_URL}"; then
        rm -f "${TMP_PDF}"
        echo "PDF download failed: ${PDF_URL}" >&2
        exit 1
    fi
    if ! file "${TMP_PDF}" | grep -qi 'PDF'; then
        rm -f "${TMP_PDF}"
        echo "Downloaded file is not a PDF from ${PDF_URL}" >&2
        exit 1
    fi
    mv "${TMP_PDF}" "${PDF_PATH}"
    echo "Saved ${PDF_PATH} ($(wc -c < "${PDF_PATH}") bytes)"
fi

echo ""
echo "==> [2/4] Extract venue map + campus rooms list"
python3 "${REPO_ROOT}/scripts/extract_venue_map.py" > "${MAP_PATH}"
COURSE_COUNT="$(python3 -c "import json; print(len(json.load(open('${MAP_PATH}'))))")"
echo "Wrote ${MAP_PATH} (${COURSE_COUNT} courses)"
"${REPO_ROOT}/scripts/generate_campus_rooms.sh"

if [[ "$DRY_RUN" -eq 1 ]]; then
    echo ""
    echo "==> [dry-run] Skipping prod import / deploy"
    echo "Venue map courses: ${COURSE_COUNT}"
    exit 0
fi

echo ""
echo "==> [3/4] Sync lectureHall into production catalog (${SEMESTER})"
"${REPO_ROOT}/scripts/db/run_on_prod.sh" \
    sync_venues.js "--semester=${SEMESTER}"

if [[ "$NO_DEPLOY" -eq 1 ]]; then
    echo ""
    echo "Skipped deploy (--no-deploy). Run: ./deploy.sh --api && ./deploy.sh --static"
    exit 0
fi

echo ""
echo "==> [4/4] Restart API + deploy static campus_rooms.json"
"${REPO_ROOT}/deploy.sh" --api
"${REPO_ROOT}/deploy.sh" --static

echo ""
echo "Done. ${SEMESTER} venues updated on production (${COURSE_COUNT} courses in map)."
echo "Verify: ./scripts/db/check_semester.sh"
