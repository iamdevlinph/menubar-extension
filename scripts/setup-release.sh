#!/bin/bash
# Run locally on the maintainer's Mac. Credentials go only to the environment
# below via the GitHub CLI's standard input. Never enable tracing.
set +x
set -euo pipefail
umask 077
unset GH_DEBUG
export GH_HOST=github.com GH_PAGER=cat
repo=iamdevlinph/menubar-extension
environment=macos-release
endpoint="repos/$repo/environments"
resource="$endpoint/$environment"
fail() { printf '%s\n' "$*" >&2; exit 1; }

cd "$(dirname "$0")/.."
[[ $(uname -s) == Darwin ]] || fail "Run setup on your Mac."
command -v gh >/dev/null || fail "Install GitHub CLI with brew install gh and sign in using gh auth login."
[[ $(gh api user --jq .login) == iamdevlinph ]] || fail "Sign in to github.com as iamdevlinph with gh auth login."
[[ $(gh api "repos/$repo" --jq .permissions.admin) == true ]] || fail "Repository admin access is required."
[[ $# == 0 || ( $# == 1 && "$1" == --replace-apple ) ]] || fail "Usage: bash scripts/setup-release.sh [--replace-apple]"

ensure_environment() {
    local names policies custom
    names=$(gh api "$endpoint" --paginate --jq '.environments[].name')
    if ! grep -Fxq "$environment" <<< "$names"; then
        echo "Creating the macos-release environment for Menubar Extension."
        gh api --method PUT "$resource" --silent --input - <<'JSON'
{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
JSON
    fi
    # Do not silently replace an existing approval rule or widen an allowlist.
    custom=$(gh api "$resource" --jq '.deployment_branch_policy.custom_branch_policies')
    [[ "$custom" == true ]] || fail "In Settings → Environments → macos-release, select Selected branches and tags and allow only the main branch. Then rerun setup."
    policies=$(gh api "$resource/deployment-branch-policies" --paginate --jq '.branch_policies[] | [.type, .name] | join(":")')
    if [[ -z "$policies" ]]; then
        gh api --method POST "$resource/deployment-branch-policies" -f name=main -f type=branch --silent
        policies=$(gh api "$resource/deployment-branch-policies" --paginate --jq '.branch_policies[] | [.type, .name] | join(":")')
    fi
    [[ "$policies" == "branch:main" ]] || fail "Check the macos-release deployment policy. Only the main branch should be allowed."
}

secret_names() {
    gh secret list --repo "$repo" --env "$environment" --json name --jq '.[].name'
}

# No shell arguments, configuration files, or clipboard are used for passwords.
prompt_secret() {
    local answer
    printf '%s' "$1" >&2
    IFS= read -r -s answer || fail "No input received."
    printf '\n' >&2
    [[ -n "$answer" ]] || fail "Empty input. No value saved."
    printf '%s' "$answer"
}

save_secret() {
    printf '%s' "$2" | gh secret set "$1" --repo "$repo" --env "$environment"
    echo "Configured $1."
}

configure_apple() {
    local p12 pass meta cert subject team encoded email password
    local -a flags
    echo "Choose the Developer ID Application .p12 export in the file picker."
    p12=$(osascript -e 'POSIX path of (choose file with prompt "Select your Developer ID Application .p12 for Menubar Extension")')
    [[ -f "$p12" && -r "$p12" && "$p12" == *.[pP]12 ]] || fail "Select a readable .p12 file."
    pass=$(prompt_secret "Export password for the .p12 (hidden) → ")
    flags=(-in "$p12" -passin stdin)
    # Apple exports may require OpenSSL 3's legacy PKCS#12 reader.
    if ! meta=$(printf '%s\n' "$pass" | openssl pkcs12 "${flags[@]}" -info -noout 2>&1); then
        flags+=(-legacy)
        meta=$(printf '%s\n' "$pass" | openssl pkcs12 "${flags[@]}" -info -noout 2>&1) ||
            fail "Cannot open this .p12. Check the file and its export password."
    fi
    grep -Eiq 'shrouded keybag|key bag|keybag' <<< "$meta" ||
        fail "This export has no private key. Export the identity from My Certificates in Keychain Access."
    cert=$(printf '%s\n' "$pass" | openssl pkcs12 "${flags[@]}" -clcerts -nokeys 2>/dev/null)
    [[ $(grep -c 'BEGIN CERTIFICATE' <<< "$cert") == 1 ]] ||
        fail "Select an export with one Developer ID Application identity."
    subject=$(openssl x509 -subject -noout -nameopt RFC2253 <<< "$cert")
    [[ "$subject" == *"Developer ID Application:"* ]] || fail "Select a Developer ID Application certificate."
    openssl x509 -checkend 0 -noout <<< "$cert" >/dev/null || fail "This certificate has expired."
    [[ "$subject" =~ OU=([A-Z0-9]{10})(,|$) ]] || fail "Could not determine the Apple Team ID."
    team=${BASH_REMATCH[1]}
    encoded=$(base64 < "$p12" | tr -d '\r\n')
    (( ${#encoded} > 0 && ${#encoded} <= 49152 )) || fail "This export does not fit in one GitHub secret."
    echo "Developer ID Application certificate checked. Team ID detected."
    email=$(prompt_secret "Apple Account email for notarization (hidden) → ")
    [[ "$email" == ?*@?*.?* ]] || fail "Enter the email used for your Apple Developer account."
    password=$(prompt_secret "Apple app-specific password (hidden) → ")
    [[ "$password" =~ ^[a-zA-Z0-9]{4}(-[a-zA-Z0-9]{4}){3}$ ]] ||
        fail "Use the four groups separated by hyphens from account.apple.com."
    save_secret APPLE_CERTIFICATE_BASE64 "$encoded"
    save_secret APPLE_CERTIFICATE_PASSWORD "$pass"
    save_secret APPLE_TEAM_ID "$team"
    save_secret APPLE_ID "$email"
    save_secret APPLE_APP_SPECIFIC_PASSWORD "$password"
}

echo "Setting up $repo → $environment (main only)."
ensure_environment
existing=$(secret_names)
apple_count=$(grep -Ecx 'APPLE_(CERTIFICATE_BASE64|CERTIFICATE_PASSWORD|TEAM_ID|ID|APP_SPECIFIC_PASSWORD)' <<< "$existing" || :)
if [[ ${1:-} == --replace-apple || $apple_count == 0 ]]; then
    configure_apple
elif [[ $apple_count == 5 ]]; then
    echo "Apple settings already exist. Leaving them unchanged."
else
    fail "Incomplete Apple settings. Rerun with --replace-apple to replace all five Apple values together."
fi
bash scripts/setup-sparkle.sh
configured=$(secret_names)
for name in APPLE_CERTIFICATE_BASE64 APPLE_CERTIFICATE_PASSWORD APPLE_TEAM_ID APPLE_ID APPLE_APP_SPECIFIC_PASSWORD SPARKLE_PRIVATE_KEY; do
    grep -Fxq "$name" <<< "$configured" || fail "Missing $name."
done
echo "Signing setup complete. All six secret names and the Sparkle public key are configured."
