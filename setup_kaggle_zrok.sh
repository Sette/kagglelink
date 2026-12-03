#!/bin/bash

set -e

if [ "$#" -ne 1 ]; then
    echo "Usage: ./setup_kaggle_zrok.sh <authorized_keys_url>"
    exit 1
fi

AUTH_KEYS_STRING=$1

setup_ssh_directory() {
    echo "Setting up SSH directory..."
    if [ -z "$AUTH_KEYS_STRING" ]; then
        echo "No SSH public key provided. Please set AUTH_KEYS_STRING."
        exit 1
    fi

    # A key that lost its body (unquoted -k with spaces, truncated paste) would be
    # accepted silently and then every login fails with "Permission denied (publickey)".
    local tmp_key
    tmp_key=$(mktemp)
    printf '%s\n' "$AUTH_KEYS_STRING" >"$tmp_key"
    if ! ssh-keygen -l -f "$tmp_key" >/dev/null 2>&1; then
        rm -f "$tmp_key"
        echo "ERROR: the public key passed with -k is not a valid OpenSSH public key."
        echo "       Quote it as one argument: -k 'ssh-ed25519 AAAA... comment'"
        exit 1
    fi
    echo "Authorizing key: $(ssh-keygen -l -f "$tmp_key")"
    rm -f "$tmp_key"

    # sshd logs in as root and reads root's home, which is /root even when $HOME
    # points elsewhere; also keep a copy in $HOME/.ssh for shells that use it.
    local dir
    for dir in /root/.ssh "$HOME/.ssh"; do
        mkdir -p "$dir"
        printf '%s\n' "$AUTH_KEYS_STRING" >"$dir/authorized_keys"
        chmod 700 "$dir"
        chmod 600 "$dir/authorized_keys"
        chown -R root:root "$dir" 2>/dev/null || true
    done
    # StrictModes rejects keys when the home directory is group/world writable.
    chmod go-w /root 2>/dev/null || true
}

copy_vscode_dir() {
    local vscode_dir_in_repo="/tmp/kagglelink/.vscode"
    if [ -d "$vscode_dir_in_repo" ]; then
        [ -d "/kaggle/.vscode" ] && rm -rf "/kaggle/.vscode"
        mkdir -p "/kaggle/.vscode"
        cp -r "$vscode_dir_in_repo/"* "/kaggle/.vscode/"
        echo ".vscode folder copied to /kaggle directory."
        
        mkdir -p "/kaggle/working"
        [ -d "/kaggle/working/.vscode" ] && rm -rf "/kaggle/working/.vscode"
        mkdir -p "/kaggle/working/.vscode"
        cp -r "$vscode_dir_in_repo/"* "/kaggle/working/.vscode/"
        echo ".vscode folder copied to /kaggle/working directory."
        
        echo "Contents of /kaggle/.vscode:"
        ls -l "/kaggle/.vscode"
        echo "Contents of /kaggle/working/.vscode:"
        ls -l "/kaggle/working/.vscode"
    else
        echo ".vscode directory not found in repository at $vscode_dir_in_repo."
    fi
}

configure_sshd() {
    mkdir -p /var/run/sshd /etc/ssh/sshd_config.d
    echo "Configuring sshd..."
    # sshd keeps the FIRST value of each directive. Appending to the end of sshd_config
    # loses to anything set earlier (e.g. a PermitRootLogin in sshd_config.d), so the
    # settings go in a drop-in that sorts first and that is included from the top.
    if ! grep -qE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/' /etc/ssh/sshd_config; then
        sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' /etc/ssh/sshd_config
    fi
    cat <<EOF >/etc/ssh/sshd_config.d/00-kagglelink.conf
Port 22
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
AuthorizedKeysFile .ssh/authorized_keys
StrictModes yes
TCPKeepAlive yes
X11Forwarding yes
X11DisplayOffset 10
IgnoreRhosts yes
HostbasedAuthentication no
PrintLastLog yes
UsePAM yes
AcceptEnv LANG LC_*
AllowTcpForwarding yes
GatewayPorts yes
PermitTunnel yes
ClientAliveInterval 60
ClientAliveCountMax 2
EOF
    echo "sshd drop-in written to /etc/ssh/sshd_config.d/00-kagglelink.conf"
}

# Print the effective sshd values that decide a key login, and fail if they are wrong.
check_sshd_effective() {
    local out
    out=$(/usr/sbin/sshd -T 2>/dev/null | grep -Ei '^(permitrootlogin|pubkeyauthentication|authorizedkeysfile|strictmodes) ' || true)
    echo "Effective sshd settings:"
    echo "$out" | sed 's/^/  /'
    if ! echo "$out" | grep -qi '^permitrootlogin yes' || ! echo "$out" | grep -qi '^pubkeyauthentication yes'; then
        echo "ERROR: sshd will not accept root key logins; something earlier in the config overrides ours."
        return 1
    fi
}

setup_environment_variables() {
    echo "Appending current environment variables to /root/.bashrc..."
    {
        echo ""
        echo "# Added by setup_kaggle_zrok.sh: Kaggle instance environment variables"
        printenv | while IFS='=' read -r key value; do
            # Skip PWD and OLDPWD to avoid setting working directory
            if [[ "$key" == "PWD" || "$key" == "OLDPWD" ]]; then
                continue
            fi
            # Properly escape single quotes for bash export
            escaped_value_final=$(printf "%s" "$value" | sed "s/'/'\\''/g")
            echo "export ${key}='${escaped_value_final}'"
        done
        echo "# End of Kaggle instance environment variables"
        
        echo "# Dynamic VS Code server path resolution"
        cat <<'EOT'
# Dynamic VS Code server path resolution
if [ -d "$HOME/.vscode-server" ]; then
  # Find the most recent VS Code server directory
  VSCODE_SERVER_DIR=$(find $HOME/.vscode-server/cli/servers -type d -name "Stable-*" | sort | tail -n 1)
  if [ -n "$VSCODE_SERVER_DIR" ]; then
    export PATH="$VSCODE_SERVER_DIR/server/bin/remote-cli:$PATH"
  fi
fi
EOT
        echo ""
    } >>/root/.bashrc

    echo "Sourcing /root/.bashrc for current script session (best effort)..."
    source /root/.bashrc || echo "Warning: Sourcing /root/.bashrc encountered an issue. SSH sessions should still inherit env vars."
}

install_packages() {
    echo "Installing openssh-server..."
    export DEBIAN_FRONTEND=noninteractive
    # Kaggle images ship third-party apt sources (e.g. r2u) that can warn or fail on
    # `update`; that must not stop the setup, only the install of what we need.
    apt-get update || echo "Warning: apt-get update reported problems, trying to install anyway."
    if ! command -v sshd &>/dev/null && [ ! -x /usr/sbin/sshd ]; then
        apt-get install -y --no-install-recommends openssh-server curl ca-certificates
    else
        echo "openssh-server already installed."
    fi
}

# zrok client version. Pinned on purpose: "latest" moved to zrok v2, whose release
# tarball ships a `zrok2` binary (not `zrok`) and a different service, so the old
# `grep linux_amd64` + `tar -C /usr/local/bin` flow left no `zrok` and the setup
# died at "zrok version". The v1 client matches tokens from https://api-v1.zrok.io
# and a local `zrok` 1.x. Override with ZROK_VERSION=x.y.z if needed.
ZROK_VERSION="${ZROK_VERSION:-1.1.13}"

install_zrok() {
    local arch
    case "$(uname -m)" in
        x86_64 | amd64) arch="amd64" ;;
        aarch64 | arm64) arch="arm64" ;;
        armv7l) arch="armv7" ;;
        *) echo "ERROR: unsupported architecture $(uname -m)"; exit 1 ;;
    esac

    local tarball="zrok_${ZROK_VERSION}_linux_${arch}.tar.gz"
    local url="https://github.com/openziti/zrok/releases/download/v${ZROK_VERSION}/${tarball}"
    local tmp
    tmp=$(mktemp -d)

    echo "Downloading zrok ${ZROK_VERSION} (${arch})"
    if ! curl -fsSL --retry 3 --retry-delay 2 -o "$tmp/$tarball" "$url"; then
        echo "ERROR: could not download $url"
        exit 1
    fi

    echo "Extracting zrok"
    if ! tar -xzf "$tmp/$tarball" -C "$tmp"; then
        echo "ERROR: Failed to extract zrok"
        exit 1
    fi

    # v1 ships `zrok`; v2 ships `zrok2`. Install whichever exists under the name `zrok`.
    local bin
    bin=$(find "$tmp" -maxdepth 2 -type f \( -name zrok -o -name zrok2 \) | head -n 1)
    if [ -z "$bin" ]; then
        echo "ERROR: no zrok binary in $tarball"
        ls -R "$tmp"
        exit 1
    fi
    install -m 0755 "$bin" /usr/local/bin/zrok
    rm -rf "$tmp"

    # check if zrok is installed correctly
    if ! zrok version &>/dev/null; then
        echo "Error: Zrok install failed"
        exit 1
    fi

    echo "Zrok installed successfully:"
    zrok version
}

setup_install_extensions_command() {
    echo "Setting up 'install_extensions' command..."
    # SCRIPT_DIR will point to the directory where setup_kaggle_zrok.sh is located
    local SCRIPT_DIR
    SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)
    local install_script_source="$SCRIPT_DIR/install_extensions.sh"
    local install_script_target="/usr/local/bin/install_extensions"

    if [ -f "$install_script_source" ]; then
        mkdir -p /usr/local/bin # Ensure target directory exists
        cp "$install_script_source" "$install_script_target"
        chmod +x "$install_script_target"
        echo "'install_extensions' command is now available from $install_script_target."
        echo "You can run 'install_extensions' in your terminal after SSHing."
    else
        echo "Warning: $install_script_source not found. 'install_extensions' command not set up."
    fi
}

start_ssh_service() {
    mkdir -p /var/run/sshd
    # Kaggle images can ship sshd without host keys (or apt skipped the postinst that
    # creates them): sshd then exits with "no hostkeys available". -A only creates the
    # missing ones.
    ssh-keygen -A
    if ! /usr/sbin/sshd -t; then
        echo "ERROR: sshd_config is invalid, see the message above."
        exit 1
    fi
    check_sshd_effective || exit 1
    service ssh restart || /usr/sbin/sshd
    sleep 1
    if ! (ss -ltn 2>/dev/null | grep -q ':22 ') && ! pgrep -x sshd >/dev/null; then
        echo "ERROR: sshd is not running."
        exit 1
    fi
    echo "SSH service is running."
}

# Log in to ourselves with a throwaway key: proves key auth works before the tunnel opens.
selftest_ssh_login() {
    command -v ssh >/dev/null || { echo "Warning: no ssh client, skipping the login self-test."; return 0; }
    local tmp
    tmp=$(mktemp -d)
    ssh-keygen -q -t ed25519 -N '' -C kagglelink-selftest -f "$tmp/k"
    cat "$tmp/k.pub" >>/root/.ssh/authorized_keys
    local ok=1
    # -n and </dev/null: setup.sh usually arrives through `curl | bash -s`, so its own
    # text is on stdin and a child that reads stdin would swallow the rest of it.
    ssh -n -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o ConnectTimeout=10 -i "$tmp/k" root@127.0.0.1 true </dev/null >/dev/null 2>&1 && ok=0
    grep -v 'kagglelink-selftest' /root/.ssh/authorized_keys >"$tmp/ak" || true
    cat "$tmp/ak" >/root/.ssh/authorized_keys
    chmod 600 /root/.ssh/authorized_keys
    rm -rf "$tmp"
    if [ "$ok" -ne 0 ]; then
        echo "ERROR: key login to this instance failed (Permission denied). Diagnostics:"
        ls -ld /root /root/.ssh /root/.ssh/authorized_keys
        /usr/sbin/sshd -T | grep -Ei '^(permitrootlogin|pubkeyauthentication|authorizedkeysfile|strictmodes) '
        tail -n 5 /var/log/auth.log 2>/dev/null || true
        exit 1
    fi
    echo "SSH key login self-test: OK"
}

(
    setup_environment_variables
    install_packages
    if [ "${TUNNEL:-zrok}" = zrok ]; then install_zrok; fi
    setup_ssh_directory # run sequentially
    configure_sshd      # run sequentially
    copy_vscode_dir &
    setup_install_extensions_command
    wait # for create_symlink
    start_ssh_service
    selftest_ssh_login
)

echo "Setup script completed. SSH service is running. Use start_zrok.sh to start zrok service."
