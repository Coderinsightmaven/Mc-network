# ATM10 Server Network

A production-ready multi-instance Minecraft server network for **All The Mods 10** on NeoForge 1.21.x, designed for **50–100+ concurrent players** on a single dedicated machine (Hetzner AX102).

## Architecture

```
[Velocity Proxy :25565] ─── 1 GB RAM
    ├── [Paper Lobby :25566]        ─── 2 GB RAM (vanilla clients)
    ├── [NeoForge ATM10-1 :25567]   ─── 20 GB RAM (ATM10 client)
    ├── [NeoForge ATM10-2 :25568]   ─── 20 GB RAM (ATM10 client)
    └── [NeoForge Create-1 :25569]  ─── 12 GB RAM (Create client)

    [MariaDB]  ←── LuckPerms, player data (shared)
    [Prometheus + Grafana]  ←── Monitoring & alerting
```

**Target hardware:** Hetzner AX102 — Ryzen 9 7950X3D, 128 GB DDR5, 2×1.92 TB NVMe (~€109/month)

## Directory Structure

```
├── proxy/velocity/          # Velocity proxy config + startup
├── servers/
│   ├── lobby/               # Paper lobby server
│   ├── atm10-1/             # ATM10 instance 1 (20 GB heap)
│   ├── atm10-2/             # ATM10 instance 2 (20 GB heap)
│   └── create-1/            # Create-focused server (12 GB heap)
├── shared/database/         # MariaDB init scripts
├── monitoring/              # Prometheus, Grafana, Docker Compose
├── scripts/
│   ├── install-deps.sh      # One-shot dependency installer
│   ├── backup.sh            # Differential rsync backups
│   ├── pregen.sh            # Chunky pre-generation via RCON
│   ├── restart-all.sh       # Graceful network restart with warnings
│   ├── reset-mining-dim.sh  # Weekly mining dimension reset
│   ├── crontab.example      # Scheduled tasks
│   └── systemd/             # Service files for all instances
└── docs/
```

## Quick Start

### 1. Install Dependencies

```bash
sudo bash scripts/install-deps.sh
```

This installs Java 21 (Temurin), MariaDB, mcrcon, Prometheus, and Grafana.

### 2. Initialize Database

```bash
sudo mariadb < shared/database/init.sql
```

Edit passwords in `init.sql` and matching config files **before** running.

### 3. Download Server Software

- **Velocity**: Download from [papermc.io/downloads/velocity](https://papermc.io/downloads/velocity) → `proxy/velocity/velocity.jar`
- **Paper**: Download from [papermc.io/downloads/paper](https://papermc.io/downloads/paper) → `servers/lobby/paper-server.jar`
- **ATM10**: Install the ATM10 server pack from CurseForge into `servers/atm10-1/` and `servers/atm10-2/`
- **Additional mods**: See `servers/atm10-1/config/mods-to-install.txt` for required performance, economy, and proxy mods

### 4. Configure Secrets

Update these placeholder values across all config files:

| Placeholder | Files | Description |
|---|---|---|
| `CHANGE_ME` | `server.properties`, systemd services | RCON passwords (unique per server) |
| `CHANGE_ME_*` | `init.sql`, `luckperms-server.conf` | Database passwords |
| `forwarding.secret` | Velocity + PCF mod config | Modern forwarding secret |
| `yournetwork.com` | `velocity.toml` | Your domain |

Generate the forwarding secret:
```bash
openssl rand -hex 16 > proxy/velocity/forwarding.secret
```

### 5. Install systemd Services

```bash
sudo cp scripts/systemd/*.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable mc-velocity mc-lobby mc-atm10-1 mc-atm10-2 mc-create-1
```

### 6. Pre-generate Chunks (Before Opening to Players)

```bash
# Start server first, then run pre-gen
sudo systemctl start mc-atm10-1
bash scripts/pregen.sh atm10-1 12000
```

This takes 60–80+ hours but eliminates exploration lag entirely.

### 7. Start the Network

```bash
sudo systemctl start mc-velocity mc-lobby mc-atm10-1 mc-atm10-2 mc-create-1
```

### 8. Set Up Monitoring

```bash
# Option A: Docker (recommended)
cd monitoring && docker compose up -d

# Option B: Native (installed by install-deps.sh)
sudo cp monitoring/prometheus/prometheus.yml /etc/prometheus/
sudo systemctl restart prometheus grafana-server
```

Access Grafana at `http://your-server:3000`. Import dashboard IDs: **20659**, **16508**, **11993**.

## JVM Tuning

All ATM10 instances use **Generational ZGC** (Java 21) with 20 GB heaps:

- Sub-millisecond GC pauses (vs 500–4200ms with G1GC)
- `-Xms` and `-Xmx` always matched to avoid resize pauses
- `ConcGCThreads=4` (~25% of cores), `ParallelGCThreads=8` (~50% of cores)
- JIT compiler tuning for modded Minecraft's large methods

The lobby uses G1GC with Aikar's flags (appropriate for its 2 GB heap).

## Key Performance Settings

| Setting | Value | Impact |
|---|---|---|
| `simulation-distance` | 4 | 81 chunks/player vs 441 at default — **81% reduction** |
| `view-distance` | 6 | Reduced chunk sending without major visual impact |
| `entity-broadcast-range-percentage` | 50 | Halves entity packet bandwidth |
| Create `idleTickRate` | 40 | ~60% less Create-related lag |
| FTB Chunks `max_force_loaded_chunks` | 4 | Prevents offline chunk ticking from killing TPS |
| `sync-chunk-writes` | false | Async I/O for chunk saves |

## Economy Stack

- **Money & Sign Shops** — Virtual currency + player sign shops on any storage block
- **FTB Chunks** — Land claiming (included in ATM10)
- **FTB Quests** — Currency rewards for quest completion (included)
- **LuckPerms** — Network-wide permissions via shared MySQL

## Operational Runbooks

**Scheduled restarts** (every 6–12 hours):
```bash
bash scripts/restart-all.sh
```

**Check pre-gen progress**:
```bash
bash scripts/pregen.sh atm10-1 status
```

**Manual backup**:
```bash
bash scripts/backup.sh
```

**Reset mining dimension** (weekly):
```bash
bash scripts/reset-mining-dim.sh
```

## Cron Schedule

Install with `crontab -u mc scripts/crontab.example`:

- **Every 4 hours**: Differential backups
- **Daily 6 AM**: Full network restart
- **Sundays 5 AM**: Mining dimension reset

## Monitoring Alerts

Configured in `monitoring/prometheus/alerts.yml`:

- TPS < 18 for 2 min → warning
- TPS < 15 for 1 min → critical
- MSPT > 40ms → warning
- JVM heap > 90% for 5 min → warning
- Server down for 2 min → critical
- Disk > 85% → warning

## Network Limitations

- Players **cannot** seamlessly switch between servers running different modpacks (registry mismatch)
- Same-modpack switching (atm10-1 ↔ atm10-2) **does** work transparently via Velocity
- No FAWE for NeoForge — WorldEdit runs synchronously (admin-only, capped at 25k blocks)
- No Towny equivalent for NeoForge — land selling requires manual admin transfers or KubeJS scripting

## Cost Summary

| Component | Monthly Cost |
|---|---|
| Hetzner AX102 | ~€109 |
| Domain | ~€1 |
| Total | **~€110/month** for 60–100+ players |
