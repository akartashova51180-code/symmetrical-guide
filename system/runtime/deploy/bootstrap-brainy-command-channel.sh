#!/usr/bin/env bash
# One-time bootstrap on the owner's Brainy Cygnus VPS (Ubuntu 24.04).
# Execute from Timeweb Cloud's authenticated server console AS ROOT.
# It creates a non-privileged key-only account and installs secrets directly
# into the owner's GitHub Actions. No password/private key is printed to chat.
set -Eeuo pipefail

REPO="akartashova51180-code/symmetrical-guide"
HOST="82.97.248.11"
DEPLOY_USER="kartashova-deploy"
KEY_FILE="/root/.ssh/kartashova_gha_ed25519"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run inside the authenticated Brainy Cygnus console as root."
  exit 1
fi
if ! command -v sshd >/dev/null 2>&1 || [[ ! -r /etc/ssh/ssh_host_ed25519_key.pub ]]; then
  echo "SSH service or server host key is missing. No changes were made."
  exit 1
fi
if ! command -v gh >/dev/null 2>&1; then
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq gh
fi

if ! id "$DEPLOY_USER" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash "$DEPLOY_USER"
  passwd -l "$DEPLOY_USER" >/dev/null
fi

install -d -m 700 /root/.ssh
if [[ ! -f "$KEY_FILE" ]]; then
  ssh-keygen -q -t ed25519 -N '' -f "$KEY_FILE" -C "brainy-gha-restricted"
fi
chmod 600 "$KEY_FILE"
install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "/home/$DEPLOY_USER/.ssh"
AUTHORIZED="/home/$DEPLOY_USER/.ssh/authorized_keys"
touch "$AUTHORIZED"
chmod 600 "$AUTHORIZED"
chown "$DEPLOY_USER:$DEPLOY_USER" "$AUTHORIZED"
PUB_KEY="$(cat "$KEY_FILE.pub")"
if ! grep -Fxq -- "$PUB_KEY" "$AUTHORIZED"; then
  printf '%s\n' "$PUB_KEY" >> "$AUTHORIZED"
fi

# Use actual host key on the server, not unauthenticated ssh-keyscan.
KEY_TYPE="$(awk '{print $1}' /etc/ssh/ssh_host_ed25519_key.pub)"
HOST_PUB="$(awk '{print $2}' /etc/ssh/ssh_host_ed25519_key.pub)"
if [[ "$KEY_TYPE" != "ssh-ed25519" || -z "$HOST_PUB" ]]; then
  echo "Unexpected SSH host key; stopping."
  exit 1
fi
HOST_RECORD="$HOST $KEY_TYPE $HOST_PUB"

NEED_LOGOUT=0
if ! gh auth status --hostname github.com >/dev/null 2>&1; then
  NEED_LOGOUT=1
  echo "One-time GitHub account authorization is required."
  gh auth login --hostname github.com --web --scopes repo
fi

printf '%s' "$HOST" | gh secret set BRAINY_SSH_HOST --repo "$REPO"
printf '%s' "$DEPLOY_USER" | gh secret set BRAINY_SSH_USER --repo "$REPO"
gh secret set BRAINY_SSH_PRIVATE_KEY --repo "$REPO" < "$KEY_FILE"
printf '%s' "$HOST_RECORD" | gh secret set BRAINY_SSH_KNOWN_HOSTS --repo "$REPO"

echo "GitHub Actions SSH connection settings uploaded securely."
echo "Remote account: $DEPLOY_USER (no sudo permissions, key-only SSH)."
echo "Attempting a real authenticated GitHub Actions channel check."
if gh workflow run brainy-ssh-channel.yml --repo "$REPO" --ref main; then
  echo "Remote channel check queued. Review GitHub Actions run status."
else
  echo "Channel settings are present; run '06 | Secure Brainy Cygnus SSH channel' in GitHub Actions."
fi

if [[ "$NEED_LOGOUT" == 1 ]]; then
  gh auth logout --hostname github.com --user "$(gh api user --jq .login)" >/dev/null
fi
