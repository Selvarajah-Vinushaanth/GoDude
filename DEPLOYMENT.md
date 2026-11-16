# GO dUDe Sri Lanka — Production Architecture & Google Cloud Deployment Guide

This guide walks you step-by-step from your Dockerized Node.js + PostgreSQL (PostGIS) + Redis backend through Google Cloud Console VM hosting, Cloudflare TLS/WebSockets, and Google Play Store / Apple App Store builds.

---

## 1. Architecture Overview

| Layer | Technology | Role |
| :--- | :--- | :--- |
| **Mobile Apps (iOS & Android)** | Flutter (`godude_app`) | Passenger Ride-Hailing, Courier, GoDude Eats, 10% Savings Wallet, & Driver Partner Console |
| **Maps & Routing** | OpenStreetMap (`flutter_map`) + OSRM | Live interactive Sri Lanka map, road polylines, ETA & route calculation |
| **Live GPS Telemetry** | `geolocator` + Socket.IO WebSockets | Real-time driver movement, anti-jitter/teleportation GPS filter, metered fare calculation |
| **Backend API & Dispatch** | Node.js 22 + TypeScript + Express + Socket.IO | OTP Auth (JWT), Ride Dispatch, Fare & 10% Savings Ledger, Eats Orders |
| **Primary Database** | Dockerized PostgreSQL 16 + PostGIS 3.4 | Spatial driver lookup (`ST_DWithin`), GPS breadcrumbs, ACID financial ledger |
| **Real-Time Spatial Cache** | Dockerized Redis 7 | Driver `GEOADD`/`GEOSEARCH` index & Socket.IO pub/sub adapter |
| **Edge Proxy & Security** | Cloudflare + Nginx | DDoS protection, Full (Strict) TLS, WebSocket proxy (`Upgrade` headers) |

---

## 2. Google Cloud Console Setup (Compute Engine VM)

Using a single Compute Engine VM with Docker Compose is the simplest, most cost-effective production setup for launching in Sri Lanka.

### Step 2.1 — Create the VM
1. Open **Google Cloud Console → Compute Engine → VM instances → Create Instance**.
2. **Name**: `godude-prod-vm`
3. **Region**: `asia-south1` (Mumbai — lowest latency to Sri Lanka, ~30–40ms) or `asia-southeast1` (Singapore).
4. **Machine type**: `e2-medium` (2 vCPU, 4 GB RAM) for launch; upgrade to `e2-standard-2` (8 GB RAM) as traffic grows.
5. **Boot disk**: Ubuntu 24.04 LTS, **50 GB SSD persistent disk**.
6. **Firewall**: Check **Allow HTTP traffic** and **Allow HTTPS traffic**.
7. **Networking → External IP**: Reserve a **Static External IPv4 address** (e.g., `34.93.x.x`).

### Step 2.2 — Restrict Firewall Rules (Security Best Practice)
- **Never** expose PostgreSQL (`5432`) or Redis (`6379`) to the public internet (`docker-compose.yml` binds them to `127.0.0.1` only).
- In **VPC Network → Firewall**, allow TCP `80` and `443` only from [Cloudflare IPv4 ranges](https://www.cloudflare.com/ips-v4) (or keep `0.0.0.0/0` while verifying `CF-Connecting-IP` in Nginx).

---

## 3. Cloudflare DNS, SSL & WebSockets

1. Add your domain (e.g. `godude.lk`) to **Cloudflare**.
2. **DNS → Records**:
   - Type `A`, Name `api` (`api.godude.lk`), IPv4 address = your GCE Static IP, **Proxy status: Proxied (Orange Cloud)**.
3. **SSL/TLS → Overview**: Set encryption mode to **Full (Strict)**.
4. **SSL/TLS → Origin Server → Create Certificate**:
   - Generate a 15-year Cloudflare Origin Certificate for `*.godude.lk, godude.lk`.
   - Save the certificate to `deploy/nginx/certs/origin.pem` and private key to `deploy/nginx/certs/origin.key` on your VM (`chmod 600 origin.key`).
5. **Network**: Ensure **WebSockets** is toggled **ON** (enabled by default on Cloudflare; required for Socket.IO).

---

## 4. Deploy Backend & Database on the GCE VM

SSH into your GCE VM from Google Cloud Console:

```bash
# 1. Install Docker & Docker Compose plugin
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
newgrp docker

# 2. Clone your repository onto the VM
git clone <YOUR_REPO_URL> /opt/godude
cd /opt/godude

# 3. Create production environment file
cp .env.example .env
nano .env
```

Fill `.env` with strong secrets:
- `POSTGRES_PASSWORD`, `REDIS_PASSWORD`
- `JWT_ACCESS_SECRET` & `JWT_REFRESH_SECRET` (generate with `openssl rand -hex 32`)
- `OTP_MODE=sms`, `SMS_PROVIDER_URL`, `SMS_PROVIDER_API_KEY` (e.g. Notify.lk / Dialog eSMS)
- `PAYHERE_MERCHANT_ID`, `PAYHERE_MERCHANT_SECRET`

Place your Cloudflare Origin certs:
```bash
mkdir -p deploy/nginx/certs
# Paste origin.pem and origin.key into deploy/nginx/certs/
chmod 600 deploy/nginx/certs/origin.key
```

Launch the entire production stack:
```bash
docker compose up -d --build
```

Verify containers and health:
```bash
docker compose ps
curl -s https://api.godude.lk/health
```
Expected response:
```json
{"status":"ok","service":"godude-api","postgres":"connected","redis":"PONG"}
```

### Automated Daily PostgreSQL Backups
Add a cron job (`crontab -e`) to back up PostgreSQL daily:
```bash
0 2 * * * docker exec godude-postgres pg_dump -U godude godude | gzip > /opt/backups/godude-$(date +\%F).sql.gz
```

---

## 5. Local Development (Backend + Flutter App)

1. Start local PostgreSQL (PostGIS) + Redis:
   ```bash
   docker compose -f docker-compose.dev.yml up -d
   ```
2. Start the Node.js API:
   ```bash
   cd backend
   DATABASE_URL="postgres://godude:godude_dev_password@127.0.0.1:5433/godude" REDIS_URL="redis://127.0.0.1:6379" npm run dev
   ```
3. Run the Flutter app pointing to your local backend (or staging/production):
   ```bash
   # On Android Emulator (uses 10.0.2.2:4000 automatically)
   flutter run

   # On physical phone over Wi-Fi or production domain
   flutter run --dart-define=API_BASE_URL=https://api.godude.lk
   ```

---

## 6. Building for Google Play Store & Apple App Store

### Android (`.aab` App Bundle for Play Console)
1. Generate a release upload keystore:
   ```bash
   keytool -genkey -v -keystore ~/godude-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias godude
   ```
2. Configure `android/key.properties` and wire `signingConfigs` in `android/app/build.gradle.kts` (`applicationId` is already set to `lk.godude.app`).
3. Build the signed App Bundle pointing to your live Cloudflare API:
   ```bash
   flutter build appbundle --release --dart-define=API_BASE_URL=https://api.godude.lk
   ```
4. Upload `build/app/outputs/bundle/release/app-release.aab` in **Google Play Console**.

### iOS (`.ipa` for App Store Connect)
1. Open `ios/Runner.xcworkspace` in Xcode on macOS, set Bundle Identifier (`lk.godude.app`) and your Apple Developer Signing Team.
2. `ios/Runner/Info.plist` already includes `NSLocationWhenInUseUsageDescription` and `NSLocationAlwaysAndWhenInUseUsageDescription`.
3. Build archive:
   ```bash
   flutter build ipa --release --dart-define=API_BASE_URL=https://api.godude.lk
   ```
4. Upload the `.ipa` via **Transporter** or **Xcode Organizer** to **App Store Connect**.
