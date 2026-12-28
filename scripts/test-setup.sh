#!/bin/bash
# A temporary identity and a stub CLI exercise the wizard without accessing
# any GitHub account, Apple account or login Keychain.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MOCK_DIR="$tmp"
mkdir "$tmp/bin"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/uname" <<'STUB'
#!/bin/bash
if [[ "${1:-}" == -s ]]; then echo Darwin; else /usr/bin/uname "$@"; fi
STUB
cat > "$tmp/bin/osascript" <<'STUB'
#!/bin/bash
echo "$MOCK_DIR/Test Identity.p12"
STUB
cat > "$tmp/bin/gh" <<'STUB'
#!/bin/bash
set -euo pipefail
cd "$MOCK_DIR"
envpath=repos/iamdevlinph/menubar-extension/environments
[[ "$*" != *'example.invalid'* ]]
case "$*" in
    'api user --jq .login') echo iamdevlinph ;;
    'api repos/iamdevlinph/menubar-extension --jq .permissions.admin') echo true ;;
    "api $envpath --paginate "*) cat environments ;;
    "api --method PUT $envpath/macos-release --silent --input -")
        grep -q '"custom_branch_policies":true'
        echo macos-release > environments ;;
    "api $envpath/macos-release --jq .deployment_branch_policy.custom_branch_policies") echo true ;;
    "api $envpath/macos-release/deployment-branch-policies --paginate "*) cat policies ;;
    "api --method POST $envpath/macos-release/deployment-branch-policies -f name=main -f type=branch --silent")
        echo branch:main > policies ;;
    'secret list --repo iamdevlinph/menubar-extension --env macos-release '*) cat names ;;
    'secret set APPLE_'*' --repo iamdevlinph/menubar-extension --env macos-release')
        cat > "$3"
        echo "$3" >> names ;;
    'variable list --repo iamdevlinph/menubar-extension --env macos-release '*) printf '%043d=\n' 0 ;;
    *) echo "Unexpected mock request" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/"*
touch "$tmp/environments" "$tmp/policies"
echo SPARKLE_PRIVATE_KEY > "$tmp/names"
pass=$(openssl rand -hex 15)
email=test@example.invalid
password=$(openssl rand -hex 8 | sed 's/..../&-/g;s/-$//')
openssl req -new -newkey rsa:2048 -nodes -keyout "$tmp/key" -x509 -days 1 \
    -subj '/CN=Developer ID Application: Fixture (EXAMPLE123)/OU=EXAMPLE123/O=Tests' \
    -out "$tmp/cert" 2>/dev/null
printf '%s\n' "$pass" | openssl pkcs12 -export -inkey "$tmp/key" -in "$tmp/cert" \
    -out "$tmp/Test Identity.p12" -passout stdin
setup() { bash scripts/setup-release.sh "$@" > "$tmp/log" 2>&1; }
if setup <<< "invalid"; then exit 1; fi
grep -Fq "Cannot open this .p12" "$tmp/log" || { cat "$tmp/log"; exit 1; }
test "$(wc -l < "$tmp/names" | tr -d ' ')" = 1
printf '%s\n' "$pass" "$email" "$password" | setup || { cat "$tmp/log"; exit 1; }
test "$(cat "$tmp/APPLE_TEAM_ID")" = EXAMPLE123
test "$(cat "$tmp/APPLE_CERTIFICATE_PASSWORD")" = "$pass"
test "$(cat "$tmp/APPLE_CERTIFICATE_BASE64")" = "$(base64 < "$tmp/Test Identity.p12" | tr -d '\r\n')"
test "$(cat "$tmp/APPLE_ID")" = "$email"
test "$(cat "$tmp/APPLE_APP_SPECIFIC_PASSWORD")" = "$password"
for value in "$pass" "$email" "$password"; do
    if grep -Fq "$value" "$tmp/log"; then echo "Unexpected credential in output."; exit 1; fi
done
setup </dev/null
test "$(wc -l < "$tmp/names" | tr -d ' ')" = 6
echo 'branch:*' > "$tmp/policies"
if setup </dev/null; then exit 1; fi
grep -q 'deployment policy' "$tmp/log"
echo "Verified identity checks, hidden prompts, environment scope and safe retries."
