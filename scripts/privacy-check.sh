#!/bin/bash
# privacy-check.sh — look for personal details in the files about to be committed.
#
# Usage:  scripts/privacy-check.sh          (checks staged files; the pre-commit hook runs this)
#         scripts/privacy-check.sh --all    (checks every tracked file)
#
# It flags IPv4 addresses other than the documented examples, email
# addresses other than GitHub no-reply ones, folder paths under /Users/<name>,
# and any word listed in LocalSettings/privacy-terms.txt (one per line; that
# folder is gitignored, so put your own host names, folders and the like there).

set -uo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--all" ]]; then
    files=$(git ls-files)
else
    files=$(git diff --cached --name-only --diff-filter=ACMR)
fi
[[ -n "$files" ]] || exit 0

# Addresses that are fine in the repository: loopback, "any", the examples,
# and the ranges set aside for documentation (192.0.2.x, 198.51.100.x, 203.0.113.x).
allowed_ips='^(127\.0\.0\.1|0\.0\.0\.0|192\.168\.1\.20|10\.0\.0\.1|255\.255\.255\.255|192\.0\.2\.[0-9]+|198\.51\.100\.[0-9]+|203\.0\.113\.[0-9]+)$'
found=0

report() {
    echo "privacy-check: $1" >&2
    found=1
}

while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    case "$file" in
        LICENSE|*.png|*.icns|*.jpg|*.dng|*.pef) continue ;;
    esac
    if [[ "${1:-}" == "--all" ]]; then
        content=$(cat "$file")
    else
        content=$(git show ":$file" 2>/dev/null) || continue
    fi

    while IFS= read -r ip; do
        [[ -z "$ip" ]] && continue
        [[ "$ip" =~ $allowed_ips ]] && continue
        report "$file: IP address $ip"
    done < <(grep -oE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' <<<"$content" | sort -u)

    while IFS= read -r mail; do
        [[ -z "$mail" ]] && continue
        case "$mail" in
            *@users.noreply.github.com|noreply@anthropic.com|*@example.com|*@example.org) continue ;;
        esac
        report "$file: email address $mail"
    done < <(grep -oE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' <<<"$content" | sort -u)

    # "/Users/<name>/" never matches, since "<" isn't a name character, so a
    # file that shows the placeholder is still checked for real home folders.
    if grep -qE '/Users/[A-Za-z0-9._-]+/' <<<"$content"; then
        report "$file: a /Users/<name>/ folder path"
    fi

    if [[ -f LocalSettings/privacy-terms.txt ]]; then
        while IFS= read -r term; do
            term="${term%%#*}"
            term="$(echo "$term" | xargs)"
            [[ -z "$term" ]] && continue
            if grep -qiF -- "$term" <<<"$content"; then
                report "$file: contains a term from LocalSettings/privacy-terms.txt"
            fi
        done < LocalSettings/privacy-terms.txt
    fi
done <<<"$files"

if [[ $found -ne 0 ]]; then
    echo "privacy-check: fix the lines above, or commit with --no-verify if they're fine." >&2
    exit 1
fi
exit 0
