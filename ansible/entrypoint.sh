#!/bin/bash
set -e

# Windows Docker mounts files with 0777 permissions which SSH strictly rejects.
# We mount the Windows keys to /mnt/ssh, copy them to $HOME/.ssh, and fix permissions.
mkdir -p "$HOME/.ssh"
if [ -d "/mnt/ssh" ]; then
    cp -R /mnt/ssh/* "$HOME/.ssh/" 2>/dev/null || true
    chmod 700 "$HOME/.ssh"
    chmod 600 "$HOME/.ssh/id_"* "$HOME/.ssh/"*.pem 2>/dev/null || true
fi

# Disable interactive prompts for unknown SSH fingerprints
export ANSIBLE_HOST_KEY_CHECKING=False

# Execute the requested ansible-playbook command
exec ansible-playbook "$@"
