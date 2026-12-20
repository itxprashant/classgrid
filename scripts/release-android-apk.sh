#!/usr/bin/env bash
# One-shot Android release: bump version → build APK → upload APK → update DB.
#
# Order matters: the versioned APK must be on the web host before Postgres
# points GET /api/app/version at it (and before the API cache reloads).
#
# Prerequisites (once):
#   ./scripts/android-keystore-init.sh   # see docs/ANDROID_SIGNING.md
#
# Author notes under CHANGELOG.md [Unreleased], then:
#   ./scripts/release-android-apk.sh
#
# Flags:
#   --no-bump       Skip interactive bump; use current pubspec + CHANGELOG
#   --no-build      Skip flutter build (APK stamp must still match pubspec)
#   --no-deploy     Stage locally only (no APK upload, no DB, no API restart)
#   --apk-only      Upload APK + DB import; skip ./deploy.sh --api
#   --bump-minimum  Raise force-update floor to this release (also asked
#                   interactively during bump unless --no-bump)
#
# SSH: ~/.ssh/config Host alias mydevclub (default). Optional deploy.env.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_DIR="${REPO_ROOT}/app"
PUBSPEC="${APP_DIR}/pubspec.yaml"
CHANGELOG_FILE="${REPO_ROOT}/CHANGELOG.md"

# shellcheck disable=SC1091
source "${REPO_ROOT}/scripts/lib/deploy_ssh.sh"
load_deploy_env "${REPO_ROOT}"
DEPLOY_DOMAIN="${DEPLOY_DOMAIN:-${DOMAIN:-classgrid.devclub.in}}"

APK_PATH="${APK_PATH:-${APP_DIR}/build/app/outputs/flutter-apk/app-release.apk}"
APK_STAGED="${APK_SRC:-${REPO_ROOT}/dist/app/classgrid.apk}"

DO_BUMP=1
DO_BUILD=1
DO_DEPLOY=1
DO_DEPLOY_API=1
BUMP_MINIMUM=0
IMPORT_EXTRA_ARGS=()

for arg in "$@"; do
    case "$arg" in
        --no-bump) DO_BUMP=0 ;;
        --no-build) DO_BUILD=0 ;;
        --no-deploy) DO_DEPLOY=0 ;;
        --apk-only) DO_DEPLOY=1; DO_DEPLOY_API=0 ;;
        --bump-minimum) BUMP_MINIMUM=1 ;;
        -h|--help)
            sed -n '2,28p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (try --help)" >&2
            exit 1
            ;;
    esac
done

find_aapt() {
    local candidate
    for candidate in \
        "${ANDROID_HOME:-}/build-tools/"*/aapt \
        "${HOME}/Android/Sdk/build-tools/"*/aapt
    do
        if [[ -x "$candidate" ]]; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

bump_version_interactive() {
    if [[ ! -t 0 ]]; then
        echo "Interactive bump needs a TTY. Pass --no-bump or run in a terminal." >&2
        exit 1
    fi
    if [[ ! -f "$PUBSPEC" || ! -f "$CHANGELOG_FILE" ]]; then
        echo "Missing pubspec.yaml or CHANGELOG.md" >&2
        exit 1
    fi

    local current cur_version cur_build
    current="$(grep -E '^version:' "$PUBSPEC" | awk '{print $2}')"
    if [[ ! "$current" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]]; then
        echo "Could not parse version from pubspec (expected X.Y.Z+N): ${current}" >&2
        exit 1
    fi
    cur_version="${BASH_REMATCH[1]}"
    cur_build="${BASH_REMATCH[2]}"

    local major minor patch suggest_version suggest_build
    IFS='.' read -r major minor patch <<< "$cur_version"
    suggest_version="${major}.${minor}.$((patch + 1))"
    suggest_build=$((cur_build + 1))

    echo "Current app version: ${cur_version}+${cur_build}"
    echo ""

    local new_version new_build force_reply
    read -rp "New version (${suggest_version}): " new_version
    new_version="${new_version:-$suggest_version}"
    read -rp "New build number (${suggest_build}): " new_build
    new_build="${new_build:-$suggest_build}"

    if [[ ! "$new_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "Invalid version (use semver X.Y.Z): ${new_version}" >&2
        exit 1
    fi
    if [[ ! "$new_build" =~ ^[0-9]+$ ]] || [[ "$new_build" -le 0 ]]; then
        echo "Invalid build number: ${new_build}" >&2
        exit 1
    fi

    echo ""
    echo "Release type:"
    echo "  optional — latest APK only; users above minimum see an optional update prompt"
    echo "  forced   — also raise minimum version (blocks older builds until they update)"
    read -rp "Force-update users below ${new_version}+${new_build}? [y/N]: " force_reply
    force_reply="${force_reply,,}"
    if [[ "$force_reply" == "y" || "$force_reply" == "yes" ]]; then
        BUMP_MINIMUM=1
    fi

    local release_date tmp
    release_date="$(date +%Y-%m-%d)"
    tmp="$(mktemp)"
    trap 'rm -f "$tmp"' RETURN

    awk -v ver="$new_version" -v dt="$release_date" '
        BEGIN { in_unreleased = 0; unreleased = "" }
        /^## \[Unreleased\]/ {
            print "## [Unreleased]"
            print ""
            in_unreleased = 1
            next
        }
        in_unreleased && /^## / {
            in_unreleased = 0
            print "## [" ver "] - " dt
            gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", unreleased)
            if (unreleased == "") {
                print "### Fixed"
                print "- Bug fixes"
            } else {
                print unreleased
            }
            print ""
            print
            next
        }
        in_unreleased {
            unreleased = unreleased $0 "\n"
            next
        }
        { print }
    ' "$CHANGELOG_FILE" > "$tmp"
    mv "$tmp" "$CHANGELOG_FILE"
    trap - RETURN

    sed -i "s/^version: .*/version: ${new_version}+${new_build}/" "$PUBSPEC"

    echo ""
    echo "==> Bumped to ${new_version}+${new_build}"
    echo "    CHANGELOG.md ← [Unreleased] → [${new_version}] - ${release_date}"
    if [[ "$BUMP_MINIMUM" -eq 1 ]]; then
        echo "    Force-update: yes (minimum will match this release)"
    else
        echo "    Force-update: no (optional update window)"
    fi
    echo ""
}

# --- bump ---
if [[ "$DO_BUMP" -eq 1 ]]; then
    bump_version_interactive
elif [[ "$BUMP_MINIMUM" -eq 1 ]]; then
    echo "==> --no-bump with --bump-minimum (force-update floor will rise)"
fi

if [[ "$BUMP_MINIMUM" -eq 1 ]]; then
    IMPORT_EXTRA_ARGS+=(--bump-minimum)
fi

VERSION="$(grep -E '^version:' "$PUBSPEC" | awk '{print $2}')"
VERSION_NAME="${VERSION%%+*}"
BUILD_NUM="${VERSION#*+}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]]; then
    echo "Could not parse version from pubspec: ${VERSION}" >&2
    exit 1
fi

if [[ ! -f "$CHANGELOG_FILE" ]]; then
    echo "Missing ${CHANGELOG_FILE}" >&2
    exit 1
fi

echo "==> Validating CHANGELOG.md for v${VERSION_NAME}..."
node -e "
const { parseChangelogSection } = require('${REPO_ROOT}/scripts/lib/parse_changelog.js');
parseChangelogSection('${CHANGELOG_FILE}', '${VERSION_NAME}');
console.log('    Changelog section OK');
"

# --- build ---
if [[ "$DO_BUILD" -eq 1 ]]; then
    KEY_PROPS="${APP_DIR}/android/key.properties"
    if [[ ! -f "$KEY_PROPS" ]]; then
        echo "Missing ${KEY_PROPS} — run ./scripts/android-keystore-init.sh first." >&2
        echo "See docs/ANDROID_SIGNING.md" >&2
        exit 1
    fi
    echo "==> flutter build apk --release (release keystore)"
    (cd "$APP_DIR" && flutter build apk --release)
fi

if [[ ! -f "$APK_PATH" ]]; then
    echo "APK not found: $APK_PATH" >&2
    echo "Build first (default) or pass a path via APK_PATH=..." >&2
    exit 1
fi

APK_SIZE="$(du -h "$APK_PATH" | cut -f1)"

# Refuse to ship a binary whose stamp does not match pubspec.
AAPT_BIN="$(find_aapt || true)"
if [[ -n "$AAPT_BIN" ]]; then
    echo "==> Checking APK versionName/versionCode via aapt..."
    BADGING="$("$AAPT_BIN" dump badging "$APK_PATH" 2>/dev/null | head -1 || true)"
    APK_NAME="$(sed -n "s/.*versionName='\([^']*\)'.*/\1/p" <<<"$BADGING")"
    APK_CODE="$(sed -n "s/.*versionCode='\([^']*\)'.*/\1/p" <<<"$BADGING")"
    if [[ "$APK_NAME" != "$VERSION_NAME" || "$APK_CODE" != "$BUILD_NUM" ]]; then
        echo "APK is ${APK_NAME}+${APK_CODE} but pubspec is ${VERSION_NAME}+${BUILD_NUM}." >&2
        echo "Re-run without --no-build so Flutter rebuilds the APK." >&2
        exit 1
    fi
    echo "    APK stamp OK (${APK_NAME}+${APK_CODE})"
else
    echo "==> Warning: aapt not found; skipping APK version stamp check" >&2
fi

mkdir -p "$(dirname "$APK_STAGED")"
cp -f "$APK_PATH" "$APK_STAGED"

APK_VERSIONED_NAME="classgrid-${VERSION_NAME}+${BUILD_NUM}.apk"
APK_VERSIONED_STAGED="${REPO_ROOT}/dist/app/${APK_VERSIONED_NAME}"
cp -f "$APK_PATH" "$APK_VERSIONED_STAGED"
APK_PUBLIC_URL="https://${DEPLOY_DOMAIN}/app/${APK_VERSIONED_NAME}"

echo "==> Staged ${APK_STAGED} (${APK_SIZE}, ${VERSION})"
echo "==> Versioned ${APK_VERSIONED_STAGED}"

if [[ "$DO_DEPLOY" -eq 0 ]]; then
    echo ""
    echo "==> Skipped deploy (--no-deploy). When ready:"
    echo "      ./deploy.sh --apk   # upload APK first"
    echo "      ./scripts/db/run_on_prod.sh --minimal import_app_version.js \\"
    echo "          --version=${VERSION_NAME} --build=${BUILD_NUM} \\"
    echo "          --url=${APK_PUBLIC_URL} --notes-file=CHANGELOG.md"
    echo "      ./deploy.sh --api   # reload version cache"
    echo "    Public APK URL (after upload): ${APK_PUBLIC_URL}"
    exit 0
fi

# 1) Upload APK before any client can be told about the new build.
echo "==> Deploying APK (stable + versioned paths)..."
(cd "$REPO_ROOT" && APK_VERSIONED_NAME="${APK_VERSIONED_NAME}" ./deploy.sh --apk)

# 2) Point Postgres at the uploaded APK.
echo "==> Updating app_release_config + release history in Postgres..."
if can_deploy_ssh; then
    "${REPO_ROOT}/scripts/db/run_on_prod.sh" --minimal import_app_version.js \
        --version="${VERSION_NAME}" \
        --build="${BUILD_NUM}" \
        --url="${APK_PUBLIC_URL}" \
        --notes-file=CHANGELOG.md \
        ${IMPORT_EXTRA_ARGS+"${IMPORT_EXTRA_ARGS[@]}"}
else
    echo "    (ssh ${DEPLOY_SSH_HOST:-mydevclub} unavailable — using local DATABASE_URL)"
    (cd "${REPO_ROOT}/server" && NODE_PATH=./node_modules node ../scripts/db/import_app_version.js \
        --version="${VERSION_NAME}" \
        --build="${BUILD_NUM}" \
        --url="${APK_PUBLIC_URL}" \
        --notes-file="${CHANGELOG_FILE}" \
        ${IMPORT_EXTRA_ARGS+"${IMPORT_EXTRA_ARGS[@]}"})
fi

# 3) Restart API so /api/app/version serves the new row.
if [[ "$DO_DEPLOY_API" -eq 1 ]]; then
    echo "==> Deploying API (restart picks up version cache)..."
    (cd "$REPO_ROOT" && ./deploy.sh --api)
else
    echo "==> Skipped API deploy (--apk-only). Restart classgrid-api when ready."
fi

echo ""
echo "==> Done. Public APK URL:"
echo "    ${APK_PUBLIC_URL}"
