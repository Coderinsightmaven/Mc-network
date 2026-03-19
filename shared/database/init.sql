-- MariaDB/MySQL Initialization for ATM10 Network
-- Shared databases for cross-server data sync

-- Create databases
CREATE DATABASE IF NOT EXISTS luckperms CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE DATABASE IF NOT EXISTS network_data CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

-- Create service accounts with least-privilege access
CREATE USER IF NOT EXISTS 'luckperms'@'127.0.0.1' IDENTIFIED BY 'CHANGE_ME_luckperms_password';
GRANT ALL PRIVILEGES ON luckperms.* TO 'luckperms'@'127.0.0.1';

CREATE USER IF NOT EXISTS 'mc_network'@'127.0.0.1' IDENTIFIED BY 'CHANGE_ME_network_password';
GRANT ALL PRIVILEGES ON network_data.* TO 'mc_network'@'127.0.0.1';

FLUSH PRIVILEGES;

-- Network-wide player data table (optional, for custom tracking)
USE network_data;

CREATE TABLE IF NOT EXISTS player_data (
    uuid         CHAR(36) PRIMARY KEY,
    username     VARCHAR(16) NOT NULL,
    first_joined DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_seen    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    last_server  VARCHAR(32) DEFAULT NULL,
    play_time_minutes INT UNSIGNED DEFAULT 0
) ENGINE=InnoDB;

CREATE INDEX idx_player_username ON player_data(username);
CREATE INDEX idx_player_last_seen ON player_data(last_seen);
