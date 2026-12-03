#!/bin/bash

set -e

echo "===================================="
echo "kagglelink setup tool"
echo "For more information check out: https://github.com/sette/kagglelink"
echo "===================================="

# Default repository URL and branch
REPO_URL="https://github.com/sette/kagglelink.git"
INSTALL_DIR="/tmp/kagglelink"

# Function to display usage information
usage() {
    echo "Usage: curl -sS https://raw.githubusercontent.com/sette/kagglelink/refs/heads/main/setup.sh | bash -s -- -k <your_public_key_url> -t <your_zrok_token>"
    echo ""
    echo "Options:"
    echo "  -k, --keys-string     Key string"
    echo "  -t, --token TOKEN     Your zrok token"
    echo "  -n, --ngrok-token T   Your ngrok authtoken (use instead of -t to tunnel with ngrok)"
    echo "  -h, --help            Display this help message"
    exit 1
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -k|--keys-url)
            AUTH_KEYS_STRING="$2"
            shift 2
            ;;
        -t|--token)
            ZROK_TOKEN="$2"
            shift 2
            ;;
        -n|--ngrok-token)
            NGROK_TOKEN="$2"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "Unknown option: $1"
            usage
            ;;
    esac
done

# Check for required parameters
if [ -z "$AUTH_KEYS_STRING" ]; then
    echo "Error: Public key URL (-k or --keys-url) is required"
    usage
fi

if [ -z "$ZROK_TOKEN" ] && [ -z "$NGROK_TOKEN" ]; then
    echo "Error: a tunnel token is required: zrok (-t) or ngrok (-n)"
    usage
fi
if [ -n "$ZROK_TOKEN" ] && [ -n "$NGROK_TOKEN" ]; then
    echo "Error: use only one of -t (zrok) and -n (ngrok)"
    usage
fi
if [ -n "$NGROK_TOKEN" ]; then TUNNEL=ngrok; else TUNNEL=zrok; fi
export TUNNEL

echo "⏳ Cloning repository..."
if [ -d "$INSTALL_DIR" ]; then
    echo "Repository directory already exists. Removing it..."
    rm -rf "$INSTALL_DIR"
fi

git clone "$REPO_URL" "$INSTALL_DIR"

echo "⏳ Changing to repository directory..."
cd "$INSTALL_DIR"

echo "⏳ Making scripts executable..."
chmod +x setup_kaggle_zrok.sh start_zrok.sh start_ngrok.sh

echo "⏳ Setting up SSH with your public keys..."
./setup_kaggle_zrok.sh "$AUTH_KEYS_STRING" </dev/null

if [ "$TUNNEL" = ngrok ]; then
    echo "⏳ Starting ngrok tunnel with your token..."
    ./start_ngrok.sh "$NGROK_TOKEN" </dev/null
else
    echo "⏳ Starting zrok service with your token..."
    ./start_zrok.sh "$ZROK_TOKEN"
fi

echo "✅ Setup complete!"
echo "✅ You should now be able to connect to your Kaggle instance via SSH."
echo "✅ If you see a URL above, use that to connect from your local machine."
echo "✅ For more information, visit: https://github.com/sette/kagglelink"
