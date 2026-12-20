#!/bin/bash
# Sync Keydo dictionaries from upstream commits of an external Rime repository with the sync-dicts skill
#
# Usage: sync-dicts.sh --name <name> --source <owner/repo> --commit <sha> [--commit ...]
#                      --map <upstream:keydo> [--map ...] [--badge] [--output <dir>] [--publish]
#
# The upstream commits (oldest first) are merged into one diff from the parent of the oldest to the newest,
# so the skill runs once per dictionary and changes that cancel out upstream never reach Keydo. Without
# --publish, the changes are left staged for local review. With --publish, they become one bot-signed commit
# created via the GitHub REST API (needs GH_TOKEN of a GitHub App and GITHUB_REPOSITORY), on top of HEAD but
# not on any branch. Its message lists every upstream commit as "@<short-sha>".
#
# --badge also updates the KeyTao badge in README.md, for syncs from KeyTao.
#
# --output collects the results: commits.md (a markdown table row per upstream commit), summary.md (a markdown
# table row of counts per Keydo dictionary), unmapped.md (a markdown checklist item per upstream dictionary
# without a mapping), report.txt (the skill output per Keydo dictionary), and with --publish, head (the signed
# commit) and latest (the newest upstream commit).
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
                echo "" >&2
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
            echo "" >&2
            exit 1
            ;;
    esac
done

if [[ -z "${SOURCE_NAME}" || -z "${SOURCE_REPO}" || ${#COMMITS[@]} -eq 0 || ${#DICT_MAP[@]} -eq 0 ]]; then
    echo "🔴 --name, --source, and at least one --commit and --map are required." >&2
    echo "" >&2
    exit 1
fi

if [[ ${PUBLISH} -eq 1 && ( -z "${GH_TOKEN:-}" || -z "${GITHUB_REPOSITORY:-}" ) ]]; then
    echo "🔴 --publish needs GH_TOKEN and GITHUB_REPOSITORY." >&2
    echo "" >&2
    exit 1
fi

# Only the sync changes may end up in the commit, so start from a clean slate
if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
    echo "🔴 The working tree has uncommitted changes." >&2
    echo "" >&2
    exit 1
fi

WORK_DIR=$(mktemp -d)
SOURCE_DIR="${WORK_DIR}/source"
OUTPUT_DIR="${OUTPUT_DIR:-${WORK_DIR}/output}"
trap 'rm -rf "${WORK_DIR}"' EXIT

mkdir -p "${OUTPUT_DIR}"
: > "${OUTPUT_DIR}/commits.md"
: > "${OUTPUT_DIR}/summary.md"
: > "${OUTPUT_DIR}/unmapped.md"
: > "${OUTPUT_DIR}/report.txt"
rm -f "${OUTPUT_DIR}/head" "${OUTPUT_DIR}/latest"

echo "🟣 Cloning ${SOURCE_REPO} history..."
git clone --quiet --filter=blob:none --no-checkout "https://github.com/${SOURCE_REPO}.git" "${SOURCE_DIR}"
echo ""

# Commit the unstaged changes via the GitHub REST API, so the commit is signed by the bot
# The index holds the last committed state, so its tree is already on GitHub
signed_commit() {
    local MESSAGE="$1" TREE_PAYLOAD="[]" FILE BLOB_SHA TREE_SHA RESULT

    for FILE in $(git diff --name-only); do
        BLOB_SHA=$(openssl base64 -A -in "${FILE}" | jq -Rs '{content: ., encoding: "base64"}' |
            gh api --method POST "repos/${GITHUB_REPOSITORY}/git/blobs" --input - --jq '.sha') ||
            { echo "🔴 Failed to create a blob for ${FILE}." >&2; echo "" >&2; exit 1; }

        TREE_PAYLOAD=$(jq -c --arg path "${FILE}" --arg sha "${BLOB_SHA}" '. + [{path: $path, mode: "100644", type: "blob", sha: $sha}]' <<< "${TREE_PAYLOAD}")
    done

    TREE_SHA=$(jq -n --arg base "$(git write-tree)" --argjson tree "${TREE_PAYLOAD}" '{base_tree: $base, tree: $tree}' |
        gh api --method POST "repos/${GITHUB_REPOSITORY}/git/trees" --input - --jq '.sha') ||
        { echo "🔴 Failed to create the new tree." >&2; echo "" >&2; exit 1; }

    RESULT=$(jq -n --arg msg "${MESSAGE}" --arg tree "${TREE_SHA}" --arg parent "${PARENT_SHA}" '{message: $msg, tree: $tree, parents: [$parent]}' |
        gh api --method POST "repos/${GITHUB_REPOSITORY}/git/commits" --input - --jq '"\(.sha) \(.verification.verified)"') ||
        { echo "🔴 Failed to create the new commit." >&2; echo "" >&2; exit 1; }

    if [[ "${RESULT#* }" != "true" ]]; then
        echo "🔴 Commit ${RESULT%% *} was not signed due to unverified bot fingerprints." >&2
        echo "" >&2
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

SHAS=()

for COMMIT in "${COMMITS[@]}"; do
    if ! SHA=$(git -C "${SOURCE_DIR}" rev-parse --verify --quiet "${COMMIT}^{commit}"); then
        echo "🔴 Commit ${COMMIT} does not exist in ${SOURCE_REPO}." >&2
        echo "" >&2
        exit 1
    fi

    SHAS+=("${SHA}")
done

FIRST_SHA="${SHAS[0]}"
LATEST_SHA="${SHAS[${#SHAS[@]}-1]}"
LATEST_SHORT=${LATEST_SHA:0:7}

# Safety net: the merged diff only makes sense for commits on one line of history, oldest first
if ! git -C "${SOURCE_DIR}" merge-base --is-ancestor "${FIRST_SHA}" "${LATEST_SHA}"; then
    echo "🔴 Commit ${FIRST_SHA:0:7} is not an ancestor of ${LATEST_SHORT}, so the commits cannot be merged in order." >&2
    echo "" >&2
    exit 1
fi

DIFF="${WORK_DIR}/merged.diff"
git -C "${SOURCE_DIR}" diff --no-color --no-ext-diff --no-renames "${FIRST_SHA}^1" "${LATEST_SHA}" > "${DIFF}"

for SHA in "${SHAS[@]}"; do
    SUBJECT=$(git -C "${SOURCE_DIR}" log -1 --format=%s "${SHA}")

    # The earliest release containing the commit, linked in the PR
    RELEASE=$(git -C "${SOURCE_DIR}" tag --list 'v*' --contains "${SHA}" --sort=v:refname | sed -n 1p)
    RELEASE_LINK="Upcoming Release"

    if [[ -n "${RELEASE}" ]]; then
        RELEASE_LINK="[${RELEASE}](https://github.com/${SOURCE_REPO}/releases/tag/${RELEASE})"
    fi

    echo "| [\`${SHA:0:7}\`](https://github.com/${SOURCE_REPO}/commit/${SHA}) | ${SUBJECT//|/\\|} | ${RELEASE_LINK} |" >> "${OUTPUT_DIR}/commits.md"
done

if [[ ${#SHAS[@]} -eq 1 ]]; then
    echo "🟣 Syncing the changes of 1 ${SOURCE_NAME} commit..."
else
    echo "🟣 Syncing the merged changes of ${#SHAS[@]} ${SOURCE_NAME} commits..."
fi

# Report each Keydo dictionary: its path, the listed rows, then the counts with the numbers aligned
{
    for PAIR in "${DICT_MAP[@]}"; do
        RESULT=$(python3 -I .claude/skills/sync-dicts/sync-dicts.py "${DIFF}" "${PAIR%%:*}" "${PAIR#*:}")
        ROWS=$(tail -n +2 <<< "${RESULT}" | sed 's/^  //')

        # The skill's summary line:
        # "<file>: added=N skipped=N deleted=N removed-upstream-but-absent=N duplicate-groups=N stacked-groups=N"
        COUNTS=($(head -1 <<< "${RESULT}" |
            sed -E 's/.*added=([0-9]+) skipped=([0-9]+) deleted=([0-9]+) removed-upstream-but-absent=([0-9]+) duplicate-groups=([0-9]+) stacked-groups=([0-9]+).*/\1 \2 \3 \4 \5 \6/'))
        LABELS=("Added:" "Skipped:" "Deleted:" "Absent:" "Duplicate:" "Stacked:")

        echo "${PAIR#*:}"
        echo

        if [[ -n "${ROWS}" ]]; then
            echo "${ROWS}"
            echo
        fi

        echo "| \`${PAIR#*:}\` | ${COUNTS[0]} | ${COUNTS[1]} | ${COUNTS[2]} | ${COUNTS[3]} | ${COUNTS[4]} | ${COUNTS[5]} |" >> "${OUTPUT_DIR}/summary.md"

        for i in "${!LABELS[@]}"; do
            printf '%-10s %s\n' "${LABELS[$i]}" "${COUNTS[$i]}"
        done

        echo
    done

    # Upstream dictionaries without a mapping are listed in one last section for a manual decision
    UNMAPPED=$(grep '^diff --git' "${DIFF}" | awk '{print substr($4, 3)}' | grep -E '\.dict\.yaml$' |
        grep -vxF -f <(printf '%s\n' "${DICT_MAP[@]%%:*}") || true)

    if [[ -n "${UNMAPPED}" ]]; then
        echo "Unmapped (not synced, needs a manual decision)"
        echo
        echo "${UNMAPPED}"
        echo

        # Remind the reviewer of each one in the PR checklist
        sed 's/.*/- [ ] Decide how to handle the unmapped dictionary `&` before merging (not synced)/' <<< "${UNMAPPED}" > "${OUTPUT_DIR}/unmapped.md"
    fi
} | tee "${OUTPUT_DIR}/report.txt"

# Only dictionary changes count, a badge bump alone is not worth a commit
if git diff --quiet -- "${DICT_TARGETS[@]}"; then
    UNMAPPED_COUNT=$(grep -c '' "${OUTPUT_DIR}/unmapped.md" || true)

    case "${UNMAPPED_COUNT}" in
        0) EXCEPTION="" ;;
        1) EXCEPTION=" except for 1 unmapped file" ;;
        *) EXCEPTION=" except for ${UNMAPPED_COUNT} unmapped files" ;;
    esac

    echo "🟡 ${SOURCE_NAME} dictionary updates found, but already match Keydo${EXCEPTION}!"
    echo ""
    exit 0
fi

# The tag pointing at the newest commit updates the badge (as the skill does)
if [[ ${BADGE} -eq 1 ]]; then
    update_badge "${LATEST_SHORT}" "$(git -C "${SOURCE_DIR}" tag --list 'v*' --points-at "${LATEST_SHA}" --sort=v:refname | sed -n 1p)"
fi

if [[ ${PUBLISH} -eq 0 ]]; then
    git add -u
    echo "🟢 ${SOURCE_NAME} dictionary updates are staged for review!"
    echo ""
    exit 0
fi

MESSAGE="Sync dictionaries from ${SOURCE_NAME} @${LATEST_SHORT}"

# List every merged upstream commit, so each of them can be told apart as synced later
if [[ ${#SHAS[@]} -gt 1 ]]; then
    MESSAGE+=$'\n'

    for SHA in "${SHAS[@]}"; do
        MESSAGE+=$'\n'"- @${SHA:0:7} $(git -C "${SOURCE_DIR}" log -1 --format=%s "${SHA}")"
    done
fi

PARENT_SHA=$(git rev-parse HEAD)
signed_commit "${MESSAGE}"

echo "${PARENT_SHA}" > "${OUTPUT_DIR}/head"
echo "${LATEST_SHA}" > "${OUTPUT_DIR}/latest"
echo "🟢 ${SOURCE_NAME} dictionary updates are ready as signed commit ${PARENT_SHA:0:7}!"
echo ""
