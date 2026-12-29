#!/usr/bin/env bash
set -eo pipefail

# Podman port of opencodeHalogenDocker.sh (rootless-friendly).
#
# This is the preferred launcher for the OpenCode + Halogen coding sandbox.
# The Docker variant (opencodeHalogenDocker.sh / Dockerfile.opencode-halogen)
# is retained in the repo for historical reference only.
#
# Build file: Containerfile.opencode-halogen -- a byte-for-byte copy of
# Dockerfile.opencode-halogen. The image is plain OCI and needs no changes to
# build under podman/buildah.
#
# Why the run flags differ from the Docker script:
#
#   --userns=keep-id:uid=1000,gid=1000
#       Rootless podman does NOT map container UID 1000 to your host user by
#       default; it lands somewhere in your subuid range (e.g. host 100999),
#       which makes the mounted /workspace unreadable/unwritable and leaves new
#       files owned by a phantom UID. This flag maps whoever runs the script
#       (any host UID) onto the image's `developer` user (1000), so workspace
#       files come out owned by you -- the same result rootful Docker gives.
#       (The uid=/gid= options require podman >= 3.3; Debian 12 ships 4.x.)
#
#   --network host
#       Same as Docker: shares the host network namespace so 127.0.0.1:8731
#       inside the container reaches the Halogen server on the host loopback.
#
#   :Z mount relabel (auto-appended only when SELinux is active)
#       SELinux hosts (Fedora/RHEL/CentOS) must relabel bind mounts or the
#       container cannot access them. Detected at runtime so this one script
#       works on both SELinux and non-SELinux hosts.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_NAME="opencode-halogen"
CONTAINERFILE="$SCRIPT_DIR/Containerfile.opencode-halogen"
CONTAINER_NAME="opencode-halogen-sandbox"

REBUILD=0
TARGET_DIR=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -r|--rebuild)
            REBUILD=1
            shift
            ;;
        *)
            TARGET_DIR="$1"
            shift
            ;;
    esac
done

# If --rebuild was explicitly passed: build, report status, and exit immediately
if [ $REBUILD -eq 1 ]; then
    echo "[*] Explicit rebuild requested."
    echo "[*] Building Podman image: $IMAGE_NAME from $CONTAINERFILE..."
    podman build --no-cache -t "$IMAGE_NAME" -f "$CONTAINERFILE" "$SCRIPT_DIR"
    echo "[+] Image $IMAGE_NAME built successfully. Exiting without launching OpenCode."
    exit 0
fi

# Auto-build only if the image does not exist at all (podman-native check)
if ! podman image exists "$IMAGE_NAME"; then
    echo "[*] Image $IMAGE_NAME not found. Running initial build..."
    podman build --no-cache -t "$IMAGE_NAME" -f "$CONTAINERFILE" "$SCRIPT_DIR"
fi

if [ -z "$TARGET_DIR" ]; then
    TARGET_DIR=$(pwd)
fi
TARGET_DIR=$(readlink -f "$TARGET_DIR")

# Relabel the workspace bind mount only when SELinux is enforcing/permissive.
MOUNT_SUFFIX=""
if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce 2>/dev/null)" != "Disabled" ]; then
    MOUNT_SUFFIX=":Z"
fi

# Clean up any lingering container with the same name before running
podman rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true

echo "[*] Launching OpenCode Halogen Container (Podman, rootless)..."
echo "[*] Workspace: $TARGET_DIR"
echo "[*] Routing AI requests to Halogen Server via host loopback (Port 8731)"

podman run -it --rm \
    --name "$CONTAINER_NAME" \
    --userns=keep-id:uid=1000,gid=1000 \
    --network host \
    --ipc=host \
    -e OPENCODE_EXPERIMENTAL_PLAN_MODE=1 \
    -v "$TARGET_DIR:/workspace${MOUNT_SUFFIX}" \
    "$IMAGE_NAME" opencode-select
