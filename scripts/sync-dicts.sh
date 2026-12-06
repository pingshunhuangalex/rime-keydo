#!/bin/bash
# Sync Keydo dictionaries from upstream commits of an external Rime repository with the sync-dicts skill
#
# Usage: sync-dicts.sh --name <name> --source <owner/repo> --commit <sha> [--commit ...]
#                      --map <upstream:keydo> [--map ...] [--badge] [--output <dir>] [--publish]
#
# Each upstream commit is synced on top of the previous one. Without --publish, the changes are left staged
# for local review. With --publish, each upstream commit becomes a bot-signed commit created via the GitHub
# REST API (needs GH_TOKEN of a GitHub App and GITHUB_REPOSITORY), chained on top of HEAD but not on any branch.
#
# --badge also updates the KeyTao badge in README.md, for syncs from KeyTao.
#
# --output collects the results: commits.md (a markdown table row per synced commit), report.txt (the skill
# output), and with --publish, head (the last signed commit) and latest (the newest synced upstream commit).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "${REPO_ROOT}"

SOURCE_NAME=""
SOURCE_REPO=""
COMMITS=()
DICT_MAP=()
BADGE=0
OUTPUT_DIR=""
PUBLISH=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --publish)
            PUBLISH=1
            shift
            ;;
        --badge)
            BADGE=1
            shift
            ;;
        --name|--source|--commit|--map|--output)
            # Ensure the next argument exists and isn't another flag
            if [[ -z "${2:-}" || "$2" == -* ]]; then
                echo "🔴 Value for $1 flag not found." >&2
                exit 1
            fi

            case "$1" in
                --name) SOURCE_NAME="$2" ;;
                --source) SOURCE_REPO="$2" ;;
                --commit) COMMITS+=("$2") ;;
                --map) DICT_MAP+=("$2") ;;
                --output) OUTPUT_DIR="$2" ;;
            esac

            shift 2
            ;;
        *)
            echo "🔴 Argument $1 not found." >&2
            exit 1
            ;;
    esac
done

if [[ -z "${SOURCE_NAME}" || -z "${SOURCE_REPO}" || ${#COMMITS[@]} -eq 0 || ${#DICT_MAP[@]} -eq 0 ]]; then
    echo "🔴 --name, --source, and at least one --commit and --map are required." >&2
    exit 1
fi

if [[ ${PUBLISH} -eq 1 && ( -z "${GH_TOKEN:-}" || -z "${GITHUB_REPOSITORY:-}" ) ]]; then
    echo "🔴 --publish needs GH_TOKEN and GITHUB_REPOSITORY." >&2
    exit 1
fi

# Every upstream commit is synced on top of the previous one, so start from a clean slate
if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
    echo "🔴 The working tree has uncommitted changes." >&2
    exit 1
fi

WORK_DIR=$(mktemp -d)
SOURCE_DIR="${WORK_DIR}/source"
OUTPUT_DIR="${OUTPUT_DIR:-${WORK_DIR}/output}"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${OUTPUT_DIR}"
: > "${OUTPUT_DIR}/commits.md"
: > "${OUTPUT_DIR}/report.txt"
rm -f "${OUTPUT_DIR}/head" "${OUTPUT_DIR}/latest"

echo "🟣 Cloning ${SOURCE_REPO} history..."
git clone --quiet --filter=blob:none --no-checkout "https://github.com/${SOURCE_REPO}.git" "${SOURCE_DIR}"

# Commit the unstaged changes via the GitHub REST API, so the commit is signed by the bot
# The index holds the last committed state, so its tree is already on GitHub
signed_commit() {
    local MESSAGE="$1" TREE_PAYLOAD="[]" FILE BLOB_SHA TREE_SHA RESULT

    for FILE in $(git diff --name-only); do
        BLOB_SHA=$(openssl base64 -A -in "${FILE}" | jq -Rs '{content: ., encoding: "base64"}' |
            gh api --method POST "repos/${GITHUB_REPOSITORY}/git/blobs" --input - --jq '.sha') ||
            { echo "🔴 Failed to create a blob for ${FILE}." >&2; exit 1; }

        TREE_PAYLOAD=$(jq -c --arg path "${FILE}" --arg sha "${BLOB_SHA}" '. + [{path: $path, mode: "100644", type: "blob", sha: $sha}]' <<< "${TREE_PAYLOAD}")
    done

    TREE_SHA=$(jq -n --arg base "$(git write-tree)" --argjson tree "${TREE_PAYLOAD}" '{base_tree: $base, tree: $tree}' |
        gh api --method POST "repos/${GITHUB_REPOSITORY}/git/trees" --input - --jq '.sha') ||
        { echo "🔴 Failed to create the new tree." >&2; exit 1; }

    RESULT=$(jq -n --arg msg "${MESSAGE}" --arg tree "${TREE_SHA}" --arg parent "${PARENT_SHA}" '{message: $msg, tree: $tree, parents: [$parent]}' |
        gh api --method POST "repos/${GITHUB_REPOSITORY}/git/commits" --input - --jq '"\(.sha) \(.verification.verified)"') ||
        { echo "🔴 Failed to create the new commit." >&2; exit 1; }

    if [[ "${RESULT#* }" != "true" ]]; then
        echo "🔴 Commit ${RESULT%% *} was not signed due to unverified bot fingerprints." >&2
        exit 1
    fi

    PARENT_SHA="${RESULT%% *}"
}

# Update the SHA in the KeyTao badge alt text and the version in its shields.io label
# The badge is cosmetic, so a missing badge never blocks the sync
update_badge() {
    local SHORT="$1" VERSION="$2"

    if ! grep -qE "alt=\"星空键道 \(KeyTao\) - [0-9a-f]+\"" README.md; then
        echo "🟡 Could not find the KeyTao badge in README.md. Skipped the badge update."
        return
    fi

    sed -i.bak -E "s/(alt=\"星空键道 \(KeyTao\) - )[0-9a-f]+/\1${SHORT}/" README.md

    if [[ -n "${VERSION}" ]]; then
        sed -i.bak -E "s/(星空键道%20\(KeyTao\)-)[0-9][0-9.]*-/\1${VERSION#v}-/" README.md
    else
        echo "🟡 No release points at ${SHORT}. Only the badge SHA is updated."
    fi

    rm -f README.md.bak
}

DICT_TARGETS=()

for PAIR in "${DICT_MAP[@]}"; do
    DICT_TARGETS+=("${PAIR#*:}")
done

PARENT_SHA=$(git rev-parse HEAD)
LATEST_SHA=""

for COMMIT in "${COMMITS[@]}"; do
    if ! SHA=$(git -C "${SOURCE_DIR}" rev-parse --verify --quiet "${COMMIT}^{commit}"); then
        echo "🔴 Commit ${COMMIT} does not exist in ${SOURCE_REPO}." >&2
        exit 1
    fi

    SHORT=${SHA:0:7}
    SUBJECT=$(git -C "${SOURCE_DIR}" log -1 --format=%s "${SHA}")
    DIFF="${WORK_DIR}/${SHORT}.diff"

    echo "🟣 Syncing ${SHORT} (${SUBJECT})..."
    git -C "${SOURCE_DIR}" diff --no-color --no-ext-diff --no-renames "${SHA}^1" "${SHA}" > "${DIFF}"

    {
        echo "# ${SHORT} ${SUBJECT}"

        for PAIR in "${DICT_MAP[@]}"; do
            python3 -I .claude/skills/sync-dicts/sync-dicts.py "${DIFF}" "${PAIR%%:*}" "${PAIR#*:}"
        done

        # Upstream dictionaries without a mapping are reported for a manual decision
        grep '^diff --git' "${DIFF}" | awk '{print substr($4, 3)}' | grep -E '\.dict\.yaml$' |
            grep -vxF -f <(printf '%s\n' "${DICT_MAP[@]%%:*}") | sed 's/.*/  UNMAPPED & (not synced, needs a manual decision)/' || true

        echo
    } | tee -a "${OUTPUT_DIR}/report.txt"

    # Only dictionary changes count, a badge bump alone is not worth a commit
    if git diff --quiet -- "${DICT_TARGETS[@]}"; then
        echo "🟡 ${SHORT} (${SUBJECT}) brought no changes to Keydo dictionaries. Skipped."
        continue
    fi

    # The tag pointing at the commit updates the badge (as the skill does), the earliest tag containing it is linked
    RELEASE=$(git -C "${SOURCE_DIR}" tag --list 'v*' --contains "${SHA}" --sort=v:refname | sed -n 1p)
    RELEASE_LINK=""

    if [[ -n "${RELEASE}" ]]; then
        RELEASE_LINK="[${RELEASE}](https://github.com/${SOURCE_REPO}/releases/tag/${RELEASE})"
    fi

    if [[ ${BADGE} -eq 1 ]]; then
        update_badge "${SHORT}" "$(git -C "${SOURCE_DIR}" tag --list 'v*' --points-at "${SHA}" --sort=v:refname | sed -n 1p)"
    fi

    echo "| [\`${SHORT}\`](https://github.com/${SOURCE_REPO}/commit/${SHA}) | ${SUBJECT//|/\\|} | ${RELEASE_LINK} |" >> "${OUTPUT_DIR}/commits.md"

    if [[ ${PUBLISH} -eq 1 ]]; then
        signed_commit "Sync dictionaries from ${SOURCE_NAME} @${SHORT}"
        echo "🟣 Synced ${SHORT} as signed commit ${PARENT_SHA:0:7}!"
    else
        echo "🟣 Synced ${SHORT}!"
    fi

    git add -u
    LATEST_SHA="${SHA}"
done

if [[ -z "${LATEST_SHA}" ]]; then
    echo "🟡 ${SOURCE_NAME} dictionary updates found, but already match Keydo!"
    exit 0
fi

if [[ ${PUBLISH} -eq 0 ]]; then
    echo "🟢 ${SOURCE_NAME} dictionary updates are staged for review!"
    exit 0
fi

echo "${PARENT_SHA}" > "${OUTPUT_DIR}/head"
echo "${LATEST_SHA}" > "${OUTPUT_DIR}/latest"
echo "🟢 ${SOURCE_NAME} dictionary updates are ready as signed commit ${PARENT_SHA:0:7}!"
