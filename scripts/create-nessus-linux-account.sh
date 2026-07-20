#!/usr/bin/env bash
set -euo pipefail

# Nessus credentialed-scan account provisioner.
#
# BEFORE FIRST USE:
#   1. Generate a scan key pair:  ssh-keygen -t ed25519 -f nessus-scan -C "nessus-scan"
#   2. Paste the contents of nessus-scan.pub into EMBEDDED_PUBKEY below.
#   3. Set SCANNER_IP's default to your Nessus scanner's IP.
#
# Then on each target you can just run:
#     sudo ./create-nessus-linux-account.sh
#
# Optional overrides (positional):
#     sudo ./create-nessus-linux-account.sh <username> <pubkey_file> <scanner_ip>
# If a pubkey_file is given it takes precedence over the embedded key.

USERNAME="${1:-svc_nessus}"
PUBKEY_FILE="${2:-}"
SCANNER_IP="${3:-192.0.2.10}"   # CHANGE ME: your Nessus scanner's source IP

# --- Embedded Nessus scan public key ---------------------------------------
# CHANGE ME: replace with the contents of YOUR nessus-scan.pub
EMBEDDED_PUBKEY="ssh-ed25519 REPLACE_WITH_YOUR_PUBLIC_KEY nessus-scan"
# ---------------------------------------------------------------------------

if [[ $EUID -ne 0 ]]; then
  echo "Must run as root (sudo)." >&2
  exit 1
fi

# Resolve the public key: file arg if provided, otherwise the embedded key
if [[ -n "$PUBKEY_FILE" ]]; then
  if [[ ! -f "$PUBKEY_FILE" ]]; then
    echo "ERROR: pubkey file '$PUBKEY_FILE' not found." >&2
    exit 1
  fi
  KEY_CONTENT="$(cat "$PUBKEY_FILE")"
else
  KEY_CONTENT="$EMBEDDED_PUBKEY"
fi

# Validate the public key before trusting it
# (the CHANGE_ME placeholder above will fail here until you replace it)
if ! ssh-keygen -l -f <(printf '%s\n' "$KEY_CONTENT") >/dev/null 2>&1; then
  echo "ERROR: public key is not valid. Did you replace the EMBEDDED_PUBKEY placeholder?" >&2
  exit 1
fi

# Create the account if missing (service account, no password)
if ! id "$USERNAME" >/dev/null 2>&1; then
  useradd -m -s /bin/bash -c "Nessus scan service account" "$USERNAME"
fi
# Ensure password login is disabled (key-only)
passwd -l "$USERNAME" >/dev/null

# Build authorized_keys line with source + forwarding restrictions
if [[ -n "$SCANNER_IP" ]]; then
  RESTRICT="from=\"$SCANNER_IP\",no-port-forwarding,no-agent-forwarding,no-X11-forwarding"
else
  RESTRICT="no-port-forwarding,no-agent-forwarding,no-X11-forwarding"
  echo "WARNING: no scanner IP set; key is not source-restricted." >&2
fi

USER_HOME="$(getent passwd "$USERNAME" | cut -d: -f6)"
install -d -m 700 -o "$USERNAME" -g "$USERNAME" "$USER_HOME/.ssh"
printf '%s %s\n' "$RESTRICT" "$KEY_CONTENT" > "$USER_HOME/.ssh/authorized_keys"
chown "$USERNAME:$USERNAME" "$USER_HOME/.ssh/authorized_keys"
chmod 600 "$USER_HOME/.ssh/authorized_keys"

# Sudoers rule for Nessus scanning -- validate to a temp file first, then commit
SUDOERS_FILE="/etc/sudoers.d/90-nessus-scan-$USERNAME"
TMP_SUDOERS="$(mktemp)"
cat > "$TMP_SUDOERS" <<EOF
Defaults:$USERNAME !requiretty
$USERNAME ALL=(ALL) NOPASSWD: ALL
EOF
if visudo -cf "$TMP_SUDOERS"; then
  install -m 440 -o root -g root "$TMP_SUDOERS" "$SUDOERS_FILE"
  rm -f "$TMP_SUDOERS"
else
  rm -f "$TMP_SUDOERS"
  echo "ERROR: sudoers validation failed; no changes applied." >&2
  exit 1
fi

echo "Nessus Linux scan account configured: $USERNAME"
echo "Auth: SSH key only (password login locked)."
echo "Key restricted to source IP: ${SCANNER_IP:-<none>}"
