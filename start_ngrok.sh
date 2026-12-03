#!/bin/bash
# Alternative to start_zrok.sh: expose sshd (port 22) through an ngrok TCP tunnel.
# Needs no client on your machine: ngrok prints a ready `ssh root@host -p port` line.
# Usage: ./start_ngrok.sh <ngrok_authtoken>
# Note: ngrok may require a verified account (card) and the free plan caps data transfer.

set -e

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
    echo "Usage: ./start_ngrok.sh <ngrok_authtoken>"
    exit 1
fi

NGROK_TOKEN=$1

install_ngrok() {
    if command -v ngrok &>/dev/null; then
        return
    fi
    local arch
    case "$(uname -m)" in
        x86_64 | amd64) arch="amd64" ;;
        aarch64 | arm64) arch="arm64" ;;
        *) echo "ERROR: unsupported architecture $(uname -m)"; exit 1 ;;
    esac
    echo "Installing ngrok (${arch})"
    local tmp
    tmp=$(mktemp -d)
    curl -fsSL --retry 3 --retry-delay 2 -o "$tmp/ngrok.tgz" \
        "https://bin.equinox.io/c/bNyj1mQVY4c/ngrok-v3-stable-linux-${arch}.tgz"
    tar -xzf "$tmp/ngrok.tgz" -C "$tmp"
    install -m 0755 "$tmp/ngrok" /usr/local/bin/ngrok
    rm -rf "$tmp"
    ngrok version
}

install_ngrok
ngrok config add-authtoken "$NGROK_TOKEN" >/dev/null

LOG=/tmp/ngrok.log
ngrok tcp 22 --log=stdout >"$LOG" 2>&1 &
NGROK_PID=$!
trap 'kill "$NGROK_PID" 2>/dev/null || true' EXIT

URL=""
for _ in $(seq 1 30); do
    if ! kill -0 "$NGROK_PID" 2>/dev/null; then
        echo "ERROR: ngrok exited, last log lines:"
        tail -n 15 "$LOG"
        exit 1
    fi
    URL=$(curl -fs http://localhost:4040/api/tunnels 2>/dev/null |
        python3 -c 'import sys,json
for t in json.load(sys.stdin).get("tunnels", []):
    if t.get("proto") == "tcp":
        print(t["public_url"]); break' 2>/dev/null || true)
    [ -n "$URL" ] && break
    sleep 2
done

if [ -z "$URL" ]; then
    echo "ERROR: ngrok tunnel did not come up, last log lines:"
    tail -n 15 "$LOG"
    exit 1
fi

HOSTPORT=${URL#tcp://}
echo "ngrok tunnel: $URL"
echo "Connect with:  ssh -p ${HOSTPORT##*:} root@${HOSTPORT%:*}"
echo "(set HostName/Port in your ~/.ssh/config for the 'Kaggle' host)"
wait "$NGROK_PID"
