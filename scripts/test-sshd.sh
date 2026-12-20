#!/usr/bin/env bash
# Starts a throwaway sshd on 127.0.0.1 for the live SSH tests (Linux, as root,
# in CI or a container). Prints the KEBOS_SSHD line to use:
#   eval "$(scripts/test-sshd.sh)" && swift test --package-path Packages/IShellSSH
set -euo pipefail
PORT="${KEBOS_SSHD_PORT:-2299}"
USER_NAME=kebostest
PASSWORD="test-only-$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n')"
DIR="$(mktemp -d)"
command -v sshd >/dev/null 2>&1 || [ -x /usr/sbin/sshd ] || { apt-get update -qq >&2; apt-get install -y -qq openssh-server openssh-client >&2; }
mkdir -p /run/sshd
id "$USER_NAME" >/dev/null 2>&1 || useradd -m -s /bin/bash "$USER_NAME"
echo "$USER_NAME:$PASSWORD" | chpasswd
HOME_DIR="$(getent passwd "$USER_NAME" | cut -d: -f6)"
mkdir -p "$HOME_DIR/.ssh"
ssh-keygen -q -t ed25519 -N "" -f "$DIR/id"
cat "$DIR/id.pub" > "$HOME_DIR/.ssh/authorized_keys"
chown -R "$USER_NAME" "$HOME_DIR/.ssh"; chmod 700 "$HOME_DIR/.ssh"; chmod 600 "$HOME_DIR/.ssh/authorized_keys"
chmod 644 "$DIR/id"; chmod 755 "$DIR"
ssh-keygen -q -t ed25519 -N "" -f "$DIR/host"
cat > "$DIR/sshd.conf" <<CONF
Port $PORT
ListenAddress 127.0.0.1
HostKey $DIR/host
PasswordAuthentication yes
PubkeyAuthentication yes
UsePAM no
StrictModes no
PidFile $DIR/sshd.pid
CONF
/usr/sbin/sshd -f "$DIR/sshd.conf" -E "$DIR/sshd.log"
sleep 1
echo "export KEBOS_SSHD='127.0.0.1:$PORT:$USER_NAME:$PASSWORD:$DIR/id'"
