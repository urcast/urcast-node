#!/usr/bin/env bash
# Configure host-specific Docker Compose values for the urcast node.
#
# Run this on the Raspberry Pi host, from the repository root, before building:
#   chmod +x setup_docker.sh
#   ./setup_docker.sh
#
# It writes NODE_UID, NODE_GID, NODE_GPIO_CHIP, GPIO_GID and I2C_GID into .env
# so the container runs as the current user and can open the GPIO and I2C
# devices it is given.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$REPO_DIR"

ENV_FILE="$REPO_DIR/.env"
ENV_EXAMPLE="$REPO_DIR/.env.example"

say() {
    printf '%s\n' "$*"
}

warn() {
    printf 'setup_docker: %s\n' "$*" >&2
}

die() {
    printf 'setup_docker: %s\n' "$*" >&2
    exit 1
}

[ "$(uname -s)" = "Linux" ] || die "run this on the Raspberry Pi host, not inside the container"
[ "$(id -u)" -ne 0 ] || die "run this as your normal Pi user, not with sudo"

if [ ! -f "$ENV_FILE" ]; then
    if [ -f "$ENV_EXAMPLE" ]; then
        cp "$ENV_EXAMPLE" "$ENV_FILE"
        say "Created .env from .env.example"
    else
        die ".env and .env.example are both missing"
    fi
fi

set_env() {
    local key="$1"
    local value="$2"

    if grep -q "^${key}=" "$ENV_FILE"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$ENV_FILE"
    elif grep -q "^#${key}=" "$ENV_FILE"; then
        sed -i "s|^#${key}=.*|${key}=${value}|" "$ENV_FILE"
    else
        printf '%s=%s\n' "$key" "$value" >> "$ENV_FILE"
    fi
}

set_env NODE_UID "$(id -u)"
set_env NODE_GID "$(id -g)"
say "Container user: uid $(id -u), gid $(id -g)"

if [ ! -e /dev/i2c-1 ]; then
    warn "/dev/i2c-1 is missing; enable I2C with 'sudo raspi-config'"
else
    I2C_GID="$(stat -L -c '%g' /dev/i2c-1)"
    set_env I2C_GID "$I2C_GID"
    say "I2C: /dev/i2c-1 group gid $I2C_GID"
fi

# Pick the Pi header controller: the pinctrl-* chip with the most lines.
GPIO_CHIP=""
if command -v gpiodetect >/dev/null 2>&1; then
    GPIO_CHIP="$(
        gpiodetect 2>/dev/null | awk '
            /pinctrl-rp1|pinctrl-bcm2711|pinctrl-bcm2835/ {
                lines = $3
                gsub(/[^0-9]/, "", lines)
                if (lines + 0 > best) {
                    best = lines + 0
                    chip = $1
                }
            }
            END {
                if (chip != "") {
                    print chip
                }
            }
        '
    )"
fi

if [ -z "$GPIO_CHIP" ]; then
    for candidate in /dev/gpiochip*; do
        if [ -e "$candidate" ]; then
            GPIO_CHIP="$(basename "$candidate")"
            break
        fi
    done
    if [ -n "$GPIO_CHIP" ]; then
        warn "gpiodetect is unavailable or found no Raspberry Pi controller; using /dev/$GPIO_CHIP"
    fi
fi

if [ -z "$GPIO_CHIP" ]; then
    warn "no /dev/gpiochip* found; the BMP280 and DHT22 will fail"
else
    GPIO_CHIP_PATH="$(readlink -f "/dev/$GPIO_CHIP" 2>/dev/null || printf '/dev/%s' "$GPIO_CHIP")"
    if [ -e "$GPIO_CHIP_PATH" ]; then
        GPIO_GID="$(stat -L -c '%g' "$GPIO_CHIP_PATH")"
        set_env NODE_GPIO_CHIP "$GPIO_CHIP_PATH"
        set_env GPIO_GID "$GPIO_GID"
        say "GPIO: $GPIO_CHIP_PATH group gid $GPIO_GID"
    else
        warn "$GPIO_CHIP_PATH does not exist"
    fi
fi

if [ ! -d /proc/device-tree ]; then
    warn "/proc/device-tree is missing; Blinka board detection may fail"
fi

chmod 600 "$ENV_FILE" 2>/dev/null || true
say "Updated $ENV_FILE"
say "Next: docker compose -f docker-compose.prod.yml up -d --build --force-recreate"
