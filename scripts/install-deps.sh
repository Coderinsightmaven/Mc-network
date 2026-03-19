#!/usr/bin/env bash
# Dependency Installation Script for ATM10 Network
# Run on a fresh Hetzner AX102 (Ubuntu 22.04/24.04 or Debian 12)
set -euo pipefail

echo "=== ATM10 Network - Dependency Installation ==="

# --- Java 21 (Adoptium Temurin) ---
echo "Installing Java 21 (Adoptium Temurin)..."
if ! java -version 2>&1 | grep -q '"21'; then
    apt-get update
    apt-get install -y wget apt-transport-https gnupg
    wget -qO - https://packages.adoptium.net/artifactory/api/gpg/key/public | gpg --dearmor -o /usr/share/keyrings/adoptium.gpg
    echo "deb [signed-by=/usr/share/keyrings/adoptium.gpg] https://packages.adoptium.net/artifactory/deb $(lsb_release -cs) main" > /etc/apt/sources.list.d/adoptium.list
    apt-get update
    apt-get install -y temurin-21-jdk
    echo "Java 21 installed."
else
    echo "Java 21 already installed."
fi

# --- MariaDB ---
echo "Installing MariaDB..."
if ! command -v mariadb &>/dev/null; then
    apt-get install -y mariadb-server mariadb-client
    systemctl enable --now mariadb
    echo "MariaDB installed. Run mysql_secure_installation next."
else
    echo "MariaDB already installed."
fi

# --- mcrcon (for RCON commands) ---
echo "Installing mcrcon..."
if ! command -v mcrcon &>/dev/null; then
    apt-get install -y gcc make
    TMPDIR=$(mktemp -d)
    git clone https://github.com/Tiiffi/mcrcon.git "$TMPDIR/mcrcon"
    cd "$TMPDIR/mcrcon"
    make
    cp mcrcon /usr/local/bin/
    cd /
    rm -rf "$TMPDIR"
    echo "mcrcon installed."
else
    echo "mcrcon already installed."
fi

# --- Monitoring Stack ---
echo "Installing Prometheus and Grafana..."

# Prometheus
if ! command -v prometheus &>/dev/null; then
    apt-get install -y prometheus
    systemctl enable prometheus
    echo "Prometheus installed."
fi

# Node exporter
if ! command -v prometheus-node-exporter &>/dev/null; then
    apt-get install -y prometheus-node-exporter
    systemctl enable prometheus-node-exporter
    echo "Node exporter installed."
fi

# Grafana
if ! command -v grafana-server &>/dev/null; then
    apt-get install -y apt-transport-https software-properties-common
    wget -qO - https://apt.grafana.com/gpg.key | gpg --dearmor -o /usr/share/keyrings/grafana.gpg
    echo "deb [signed-by=/usr/share/keyrings/grafana.gpg] https://apt.grafana.com stable main" > /etc/apt/sources.list.d/grafana.list
    apt-get update
    apt-get install -y grafana
    systemctl enable grafana-server
    echo "Grafana installed (port 3000)."
fi

# --- Firewall ---
echo "Configuring firewall..."
if command -v ufw &>/dev/null; then
    ufw allow 25565/tcp comment "Velocity Proxy"
    ufw allow 3000/tcp comment "Grafana"
    # Do NOT expose individual server ports or RCON externally
    echo "Firewall rules added."
fi

echo ""
echo "=== Installation Complete ==="
echo "Next steps:"
echo "  1. Run mysql_secure_installation"
echo "  2. Import shared/database/init.sql into MariaDB"
echo "  3. Copy prometheus.yml to /etc/prometheus/"
echo "  4. Download server JARs and modpacks"
echo "  5. Create systemd services (see docs/systemd-services.md)"
