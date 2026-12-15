#!/bin/bash
# install-hooks.sh — run privacy-check.sh before every commit in this repository.
set -euo pipefail
cd "$(dirname "$0")/.."
hook=".git/hooks/pre-commit"
cat > "$hook" <<'HOOK'
#!/bin/bash
exec "$(git rev-parse --show-toplevel)/scripts/privacy-check.sh"
HOOK
chmod +x "$hook"
echo "Installed $hook"
