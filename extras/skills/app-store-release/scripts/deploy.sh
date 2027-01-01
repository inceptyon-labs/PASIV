#!/bin/bash
# deploy.sh (app-store-release 2027-01-01): bump the version, write the notes, archive and upload, then TestFlight or
# App Store review. Canonical copy: the app-store-release skill. Don't edit an installed copy; per-app values come from
# scripts/release.json and app-specific steps from scripts/release-hooks/.
#
# Usage: opr scripts/deploy.sh [prod|beta] [--tv] [-y] | --preflight | --help
#   prod  App Store (default): TestFlight as below, then submitted for review, released automatically on approval, and
#         the release tagged v<version>. Asks before it starts unless -y. Also: production, release.
#         The first version only gets its build attached; submit it from the version page with the in-app purchases.
#   beta  TestFlight only: upload, set "What to Test", the internal group gets it. Also: testflight.
#   --tv  only the Apple TV app (schemes.TV_OS) instead of release.json's platforms.
#   -y    no prompts: the build number only, or a patch bump when v<version> already exists.
#   --preflight  run the release checks and exit; archives and uploads nothing.
#
# Preflight (refuses to continue): a clean git tree (the two notes files aside), the App Store Connect key and app
# record, the tests and the preflight hooks.
# The key comes from 1Password: opr fills ASC_KEY_ID, ASC_ISSUER_ID and ASC_PRIVATE_KEY from env.op.
# release.json:
#   buildNumber  "increment" (CURRENT_PROJECT_VERSION + 1) or "timestamp"
#   signing      "api-key" (archive and upload with the key) or "account" (archive through the Xcode account; the key
#                is only for the upload and asc.mjs)
#   hooks        file names in scripts/release-hooks/; they get LANE and PLATFORMS and not the key
# Every upload is tagged build/<n> (build/tv/<n> with --tv), which starts the next build's "What to Test".
# Env: SKIP_WHATS_NEW=1 keeps the existing notes; WHATS_NEW_MODEL picks claude's model (default sonnet).

set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'

NOTES="docs/app-store/what-to-test.txt"
WHATS_NEW="docs/app-store/whats-new.txt"

usage() { sed -n '/^# Usage:/,/^#   --preflight/p' "$ROOT/scripts/$(basename "$0")" | sed 's/^# \{0,1\}//'; }

LANE="release"; ASSUME_YES=0; TV=0; PREFLIGHT_ONLY=0
for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        --preflight) PREFLIGHT_ONLY=1 ;;
        beta|testflight) LANE="beta" ;;
        prod|production|release) LANE="release" ;;
        --tv) TV=1 ;;
        -y|--yes) ASSUME_YES=1 ;;
        *) usage >&2; exit 1 ;;
    esac
done

# ─── release.json ────────────────────────────────────────────────────
command -v jq >/dev/null 2>&1 || { echo -e "${RED}✗ jq not found${NC}"; exit 1; }
[ -f scripts/release.json ] || { echo -e "${RED}✗ scripts/release.json not found${NC}"; exit 1; }
cfg() { jq -r "$1 // empty" scripts/release.json; }
NAME=$(cfg .name)
KIND=$(cfg .project.kind); SPEC=$(cfg .project.spec); XCODEPROJ=$(cfg .project.xcodeproj)
BUILD_MODE=$(cfg .buildNumber); SIGNING=$(cfg .signing); TESTS=$(cfg .tests)
NOTES_SOURCE=$(cfg .notes.source)
PUSH=$(cfg .pushEntitlement)
if [ "$TV" = "1" ]; then
    PLATFORMS="TV_OS"; TAG="build/tv"
else
    PLATFORMS=$(jq -r '(.platforms // ["IOS"]) | join(" ")' scripts/release.json); TAG="build"
fi
# The file that holds MARKETING_VERSION and CURRENT_PROJECT_VERSION.
PBXPROJ="$XCODEPROJ/project.pbxproj"
[ -f "$PBXPROJ" ] || PBXPROJ="$XCODEPROJ/project.xcproj"
if [ "$KIND" = "xcodegen" ]; then VERSION_FILE="$SPEC"; else VERSION_FILE="$PBXPROJ"; fi

# setting <NAME>: its first value in the version file. set_setting <NAME> <value>: every value.
setting() { sed -n "s/.*$1[\": =]*\([0-9][0-9.]*\).*/\1/p" "$VERSION_FILE" 2>/dev/null | head -1; }
set_setting() { sed -i '' -E "s/($1\"?(:| =) *\"?)[0-9][0-9.]*/\1$2/g" "$VERSION_FILE"; }

# The key is taken out of the environment for everything but asc.mjs.
without_key() { env -u ASC_KEY_ID -u ASC_ISSUER_ID -u ASC_PRIVATE_KEY "$@"; }

run_hooks() {
    local hook
    for hook in $(jq -r "(.hooks.$1 // [])[]" scripts/release.json); do
        echo -e "${BLUE}Hook: $hook${NC}"
        LANE="$LANE" PLATFORMS="$PLATFORMS" without_key "scripts/release-hooks/$hook" \
            || { echo -e "${RED}✗ Hook $hook failed${NC}"; return 1; }
    done
}

# release_preflight: runs every check, prints each failure, returns non-zero if any failed.
release_preflight() {
    local fail=0 tool var platform dirty tools="xcodebuild node git python3"
    [ "$KIND" = "xcodegen" ] && tools="$tools xcodegen"
    [ "$NOTES_SOURCE" = "cliff" ] && tools="$tools git-cliff"
    for tool in $tools; do
        command -v "$tool" >/dev/null 2>&1 || { echo -e "${RED}✗ $tool not found${NC}"; fail=1; }
    done
    for var in ASC_KEY_ID ASC_ISSUER_ID ASC_PRIVATE_KEY; do
        [ -n "${!var}" ] || { echo -e "${RED}✗ $var isn't set; run through opr, which reads env.op${NC}"; fail=1; }
    done
    for platform in $PLATFORMS; do
        case "$platform" in
            IOS|TV_OS) [ -n "$(cfg ".schemes.$platform")" ] || { echo -e "${RED}✗ release.json has no schemes.$platform${NC}"; fail=1; } ;;
            *) echo -e "${RED}✗ Unknown platform $platform${NC}"; fail=1 ;;
        esac
    done
    case "$BUILD_MODE" in increment|timestamp) ;; *) echo -e "${RED}✗ buildNumber must be increment or timestamp${NC}"; fail=1 ;; esac
    case "$SIGNING" in api-key|account) ;; *) echo -e "${RED}✗ signing must be api-key or account${NC}"; fail=1 ;; esac
    case "$NOTES_SOURCE" in cliff|changelog) ;; *) echo -e "${RED}✗ notes.source must be cliff or changelog${NC}"; fail=1 ;; esac
    [ -n "$(setting MARKETING_VERSION)" ] || { echo -e "${RED}✗ No MARKETING_VERSION in $VERSION_FILE${NC}"; fail=1; }
    [ "$BUILD_MODE" != "increment" ] || [ -n "$(setting CURRENT_PROJECT_VERSION)" ] \
        || { echo -e "${RED}✗ No CURRENT_PROJECT_VERSION in $VERSION_FILE${NC}"; fail=1; }
    [ -f CHANGELOG.md ] || { echo -e "${RED}✗ CHANGELOG.md not found${NC}"; fail=1; }
    if ! [ -f scripts/ExportOptions.plist ] || grep -q TEAM_ID scripts/ExportOptions.plist; then
        echo -e "${RED}✗ scripts/ExportOptions.plist is missing or still has TEAM_ID${NC}"; fail=1
    fi
    git check-ignore -q build/deploy.log || { echo -e "${RED}✗ build/ isn't gitignored${NC}"; fail=1; }
    dirty=$(git status --porcelain --untracked-files=all -- . ":(exclude)$NOTES" ":(exclude)$WHATS_NEW")
    if [ -n "$dirty" ]; then
        echo -e "${RED}✗ The git tree is dirty; commit or stash first:${NC}"; echo "$dirty" | sed 's/^/    /'; fail=1
    else
        echo -e "${GREEN}✓ git tree clean${NC}"
    fi
    command -v node >/dev/null 2>&1 && { ASC_PLATFORMS="${PLATFORMS// /,}" node scripts/asc.mjs check || fail=1; }
    [ -z "$TESTS" ] || without_key "$TESTS" || fail=1
    run_hooks preflight || fail=1
    return $fail
}

if [ "$PREFLIGHT_ONLY" = "1" ]; then
    release_preflight && echo -e "${GREEN}✓ Preflight passed${NC}"
    exit $?
fi

LANE_LABEL="TestFlight"
[ "$LANE" = "release" ] && LANE_LABEL="App Store (production)"

echo ""
echo -e "${CYAN}════════════════════════════════════════════════════════════${NC}"
echo -e "${CYAN}  ${NAME} DEPLOYMENT → ${LANE_LABEL} (${PLATFORMS})${NC}"
echo -e "${CYAN}════════════════════════════════════════════════════════════${NC}"
echo ""

echo -e "${BLUE}Pre-flight checks...${NC}"
release_preflight || { echo -e "${RED}Preflight failed; nothing was archived${NC}"; exit 1; }
echo -e "${GREEN}✓ Pre-flight checks passed${NC}"
echo ""

# ─── Version ─────────────────────────────────────────────────────────
CURRENT_VERSION=$(setting MARKETING_VERSION)
MAJOR=$(echo "$CURRENT_VERSION" | cut -d. -f1); MINOR=$(echo "$CURRENT_VERSION" | cut -d. -f2); PATCH=$(echo "$CURRENT_VERSION" | cut -d. -f3)
[ -z "$MINOR" ] && MINOR=0
[ -z "$PATCH" ] && PATCH=0
if [ "$BUILD_MODE" = "increment" ]; then NEW_BUILD=$(( $(setting CURRENT_PROJECT_VERSION) + 1 )); else NEW_BUILD=$(date -u +%s); fi
echo -e "Current version: ${YELLOW}${CURRENT_VERSION}${NC}"
RELEASED=0
git rev-parse -q --verify "refs/tags/v${CURRENT_VERSION}" >/dev/null && RELEASED=1
[ "$RELEASED" = "1" ] \
    && echo -e "${YELLOW}${CURRENT_VERSION} is already released (v${CURRENT_VERSION}); App Store Connect won't take new builds for it. Bump it.${NC}"
echo ""
echo -e "${BLUE}Bump version? (build ${NEW_BUILD})${NC}"
echo "  1) Keep               -> ${CURRENT_VERSION}"
echo "  2) Patch (bug fix)    -> ${MAJOR}.${MINOR}.$(( PATCH + 1 ))"
echo "  3) Minor (new feature)-> ${MAJOR}.$(( MINOR + 1 )).0"
echo "  4) Major              -> $(( MAJOR + 1 )).0.0"
echo ""
# From /dev/tty: without a terminal (or with -y) it's option 1, or option 2 if this version is already released.
bump_choice=""
[ "$RELEASED" = "1" ] && bump_choice=2
[ "$ASSUME_YES" = "0" ] && { read -r -p "Enter choice [1-4] (default: ${bump_choice:-1}): " c </dev/tty && [ -n "$c" ] && bump_choice=$c; }
VERSION="$CURRENT_VERSION"
case "$bump_choice" in
    2) VERSION="${MAJOR}.${MINOR}.$(( PATCH + 1 ))" ;;
    3) VERSION="${MAJOR}.$(( MINOR + 1 )).0" ;;
    4) VERSION="$(( MAJOR + 1 )).0.0" ;;
esac
echo -e "Version: ${GREEN}${VERSION}${NC}"

# The files a release changes and commits.
RELEASE_FILES=("$VERSION_FILE" CHANGELOG.md)
[ "$KIND" = "xcodegen" ] && git ls-files --error-unmatch "$PBXPROJ" >/dev/null 2>&1 && RELEASE_FILES+=("$PBXPROJ")

# The tree was clean, so a failure before the first upload puts the bump and the changelog back; after an upload the
# version and build number are spent and stay. The key file goes either way.
SPENT=0; KEY_DIR=""
on_exit() {
    local status=$? file
    [ -z "$KEY_DIR" ] || rm -rf "$KEY_DIR"
    if [ $status -ne 0 ] && [ $SPENT -eq 0 ]; then
        for file in "${RELEASE_FILES[@]}"; do git checkout -q -- "$file" 2>/dev/null || true; done
        echo -e "${YELLOW}Reverted the version bump${NC}"
    fi
}
trap on_exit EXIT
set_setting MARKETING_VERSION "$VERSION"
[ "$BUILD_MODE" = "increment" ] && set_setting CURRENT_PROJECT_VERSION "$NEW_BUILD"
echo ""

# ─── Notes ───────────────────────────────────────────────────────────
echo -e "${BLUE}[1/5] Writing What to Test and What's New...${NC}"
mkdir -p docs/app-store
if [ "${SKIP_WHATS_NEW:-0}" = "1" ]; then
    echo -e "${YELLOW}Keeping the existing notes (SKIP_WHATS_NEW=1)${NC}"
else
    without_key scripts/whats_new.sh "$VERSION" "$TAG" || echo -e "${YELLOW}⚠ Notes failed; continuing with the existing ones${NC}"
fi
[ -f "$NOTES" ] || echo "- Fixes behind the scenes; nothing new to try." >"$NOTES"
[ -f "$WHATS_NEW" ] || echo "- Fixes and improvements." >"$WHATS_NEW"
echo -e "${GREEN}What to Test:${NC}"; sed 's/^/    /' "$NOTES"
if [ "$LANE" = "release" ]; then echo -e "${GREEN}What's New:${NC}"; sed 's/^/    /' "$WHATS_NEW"; fi
echo ""

# A hand-kept changelog's [Unreleased] section becomes this version's, under a new empty [Unreleased]. With cliff,
# whats_new.sh has already written the section.
if [ "$LANE" = "release" ] && [ "$NOTES_SOURCE" = "changelog" ]; then
    VERSION="$VERSION" python3 - <<'PY'
import os, re
from datetime import date
from pathlib import Path

path, version = Path("CHANGELOG.md"), os.environ["VERSION"]
text = path.read_text()
if not re.search(rf"^## \[{re.escape(version)}\]", text, flags=re.M):
    text = text.replace("## [Unreleased]\n", f"## [Unreleased]\n\n## [{version}] - {date.today().isoformat()}\n", 1)
    path.write_text(text)
PY
fi

# ─── Project ─────────────────────────────────────────────────────────
if [ "$KIND" = "xcodegen" ]; then
    echo -e "${BLUE}[2/5] Regenerating the Xcode project...${NC}"
    (cd "$(dirname "$SPEC")" && without_key xcodegen generate --quiet --spec "$(basename "$SPEC")")
    # xcodegen rewrites the shared schemes differently from the checked-in ones; keep the checked-in ones.
    git checkout -q -- "$XCODEPROJ/xcshareddata" 2>/dev/null || true
    echo -e "${GREEN}✓ Project regenerated${NC}"
    echo ""
fi

# Production submits for review and releases on approval, so confirm first. Read from /dev/tty: claude can drain the
# inherited stdin, and a read that hits EOF would end the script under set -e before the check.
if [ "$LANE" = "release" ] && [ "$ASSUME_YES" = "0" ]; then
    echo -e "${YELLOW}This uploads ${VERSION} (${PLATFORMS}) and submits it to App Review, released on approval.${NC}"
    confirm=""
    read -r -p "Continue? (y/N): " confirm </dev/tty || confirm=""
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo -e "${RED}Aborted${NC}"; exit 1; }
    echo ""
fi

run_hooks preArchive

# ─── Archive ─────────────────────────────────────────────────────────
LOG="build/deploy.log"; mkdir -p build; : >"$LOG"
KEY_DIR=$(mktemp -d)
(umask 077; printf '%s\n' "$ASC_PRIVATE_KEY" >"$KEY_DIR/AuthKey_$ASC_KEY_ID.p8")
KEY_FLAGS=(-authenticationKeyPath "$KEY_DIR/AuthKey_$ASC_KEY_ID.p8" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
# With account signing the key can't register identifiers (401), so the archive goes through the Xcode account.
ARCHIVE_FLAGS=()
[ "$SIGNING" = "api-key" ] && ARCHIVE_FLAGS=("${KEY_FLAGS[@]}")
# A timestamp build number is passed in; a "Set Build Number" build phase may still replace it.
[ "$BUILD_MODE" = "timestamp" ] && ARCHIVE_FLAGS+=(CURRENT_PROJECT_VERSION="$NEW_BUILD")

echo -e "${BLUE}[3/5] Archiving (log: ${LOG})...${NC}"
BUILD=""
for platform in $PLATFORMS; do
    scheme=$(cfg ".schemes.$platform")
    destination="generic/platform=iOS"
    [ "$platform" = "TV_OS" ] && destination="generic/platform=tvOS"
    archive="build/$platform.xcarchive"
    rm -rf "$archive" "build/export-$platform"
    echo "    $scheme"
    without_key xcodebuild -project "$XCODEPROJ" -scheme "$scheme" -configuration Release -destination "$destination" \
        -archivePath "$archive" -allowProvisioningUpdates ${ARCHIVE_FLAGS[@]+"${ARCHIVE_FLAGS[@]}"} archive >>"$LOG" 2>&1 \
        || { grep -E "error:" "$LOG" | sort -u | head -20; echo -e "${RED}$scheme archive failed; see $LOG${NC}"; exit 1; }
    built=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" "$archive/Info.plist")
    [ -z "$BUILD" ] || [ "$BUILD" = "$built" ] \
        || { echo -e "${RED}$scheme is build $built and the first archive is $BUILD; asc.mjs needs one build number${NC}"; exit 1; }
    BUILD="$built"
    if [ "$PUSH" = "true" ]; then
        aps=$(codesign -d --entitlements - "$archive"/Products/Applications/*.app 2>/dev/null | grep -A2 aps-environment | grep -o 'production\|development' | head -1)
        [ "$aps" = "production" ] || { echo -e "${RED}$scheme push entitlement is '${aps}', not production${NC}"; exit 1; }
    fi
done
echo -e "${GREEN}✓ Archived ${VERSION} (build ${BUILD})${NC}"
echo ""

# ─── Upload ──────────────────────────────────────────────────────────
echo -e "${BLUE}[4/5] Uploading to App Store Connect...${NC}"
for platform in $PLATFORMS; do
    SPENT=1
    without_key xcodebuild -exportArchive -archivePath "build/$platform.xcarchive" -exportOptionsPlist scripts/ExportOptions.plist \
        -exportPath "build/export-$platform" -allowProvisioningUpdates "${KEY_FLAGS[@]}" >>"$LOG" 2>&1 \
        || { grep -E "error" "$LOG" | sort -u | tail -20; echo -e "${RED}$platform upload failed; see $LOG. Build ${BUILD} may have uploaded, so the version stays bumped.${NC}"; exit 1; }
    echo -e "${GREEN}✓ Uploaded $platform build ${BUILD}${NC}"
done
echo ""

# ─── Commit and tag ──────────────────────────────────────────────────
# What shipped: the version and the changelog, plus the notes where the repo doesn't ignore them. Only these paths,
# so other work stays unstaged.
echo -e "${BLUE}Committing the release files...${NC}"
for file in "$NOTES" "$WHATS_NEW"; do git check-ignore -q "$file" || RELEASE_FILES+=("$file"); done
git add -- "${RELEASE_FILES[@]}"
if git diff --cached --quiet; then
    echo -e "${YELLOW}Nothing new to commit${NC}"
elif [ "$LANE" = "release" ]; then
    git commit -q -m "chore: release v${VERSION} (build ${BUILD})"
else
    git commit -q -m "chore: TestFlight ${VERSION} (build ${BUILD})"
fi
git tag -f "${TAG}/${BUILD}" >/dev/null
[ "$LANE" = "release" ] && [ "$TV" = "0" ] && ! git rev-parse -q --verify "refs/tags/v${VERSION}" >/dev/null \
    && git tag -a "v${VERSION}" -m "Release ${VERSION} (build ${BUILD})"
git push -q && git push -q --tags 2>/dev/null && echo -e "${GREEN}✓ Committed, tagged ${TAG}/${BUILD} and pushed${NC}" \
    || echo -e "${YELLOW}⚠ Push failed; run git push && git push --tags${NC}"
echo ""

# ─── App Store Connect ───────────────────────────────────────────────
export ASC_PLATFORMS="${PLATFORMS// /,}"
echo -e "${BLUE}[5/5] TestFlight${NC}"
node scripts/asc.mjs testflight "$BUILD" "$NOTES"
if [ "$LANE" = "release" ]; then
    echo -e "${BLUE}App Store review${NC}"
    # 3: the first version, left for the version page. 4: another version isn't out yet.
    set +e; node scripts/asc.mjs release "$VERSION" "$BUILD" "$WHATS_NEW"; status=$?; set -e
    [ $status -eq 0 ] || [ $status -eq 3 ] || [ $status -eq 4 ] || exit $status
    # Tell the reporters: comment on the issues this release fixes ("Fixes #N" in a commit), with the version, and
    # close the open ones. Only when it was submitted.
    if [ $status -eq 0 ] && [ "$TV" = "0" ] && [ -x scripts/close-shipped-issues.sh ]; then
        echo -e "${BLUE}Issues fixed in ${VERSION}${NC}"
        BUILD="$BUILD" without_key scripts/close-shipped-issues.sh "$VERSION" \
            "It's on TestFlight now and reaches the App Store once Apple approves it."
    fi
fi

echo ""
echo -e "${GREEN}════════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  ${NAME} DEPLOYMENT COMPLETE${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════════════${NC}"
echo -e "Version: ${CYAN}${VERSION} (build ${BUILD})${NC} → ${CYAN}${LANE_LABEL}${NC}"
echo ""
