# GO dUDe Sri Lanka — Production Architecture & Google Cloud Deployment Guide

This guide walks you step-by-step from your Dockerized Node.js + PostgreSQL (PostGIS) + Redis backend through Google Cloud Console VM hosting, Cloudflare TLS/WebSockets, and Google Play Store / Apple App Store builds.

---

## 1. Architecture Overview

| Layer | Technology | Role |
| :--- | :--- | :--- |
| **Mobile Apps (iOS & Android)** | Flutter (`godude_app` — `customer` & `partner` flavors) | **GO dUDe** (`lk.godude.app`: Rides, Courier, Eats, Savings) & **GO dUDe Partner** (`lk.godude.partner`: Driver & Restaurant Consoles) |
| **Maps & Routing** | Google Maps Platform (`google_maps_flutter`, Routes, Geocoding, Places) | Live interactive Sri Lanka map, road polylines, ETA & route calculation |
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
- `OTP_MODE=sms` with Text.lk credentials (`TEXTLK_API_URL=https://app.text.lk/api/v3/sms/send`, `TEXTLK_API_TOKEN=<your_textlk_bearer_token>`, `TEXTLK_SENDER_ID=<approved_sender_id>`, `TEXTLK_SMS_TIMEOUT_MS=8000`, `OTP_RESEND_COOLDOWN_SECONDS=30`, `OTP_MAX_PER_HOUR=10`)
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

### Images (Google Cloud Storage)

App images (dishes, restaurant covers, category pictures) live in a **private** GCS bucket
(public access prevention enforced). Only object *paths* are stored in PostgreSQL
(`media_assets`, `food_items.image_object_path`, `restaurants.logo_object_path/cover_object_path`,
`food_categories.image_object_path`). The backend serves them at `GET /api/media/<path>`
(registry whitelist, `Cache-Control` + `ETag`), so no bucket URL or credential ever reaches the apps.

1. Set `GCS_BUCKET=<bucket>` in `backend/.env`.
2. The backend authenticates with Application Default Credentials: on the VM that is the VM's
   service account, which needs `roles/storage.objectViewer` on the bucket **and** an access scope
   that allows reading Storage (`devstorage.read_only` or `cloud-platform`). No key file is required.
3. Keep `ALLOW_SAMPLE_CONTENT=false` in production (see `backend/sample-data/README.md`).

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
3. Run either Flutter app pointing to the Cloud VM by default (`http://136.83.130.138`), local backend, or production HTTPS domain:
   ```bash
   # Customer App connecting to Cloud VM (136.83.130.138) by default
   flutter run --flavor customer -t lib/main.dart

   # Partner App (Driver + Restaurant) connecting to Cloud VM by default
   flutter run --flavor partner -t lib/main_partner.dart

   # Against local Node API on Android Emulator
   flutter run --flavor customer -t lib/main.dart --dart-define=API_BASE_URL=http://10.0.2.2:4000

   # Over production Cloudflare domain
   flutter run --flavor customer -t lib/main.dart --dart-define=API_BASE_URL=https://api.godude.lk
   flutter run --flavor partner -t lib/main_partner.dart --dart-define=API_BASE_URL=https://api.godude.lk
   ```

---

## 6. Building for Google Play Store & Apple App Store

Because **GO dUDe** (Customer) and **GO dUDe Partner** (Driver + Restaurant) ship as two separate Play Store / App Store listings against one unified backend:

### Android (`.aab` App Bundles for Play Console)
1. Generate release upload keystore(s):
   ```bash
   keytool -genkey -v -keystore ~/godude-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias godude
   ```
2. Configure `android/key.properties` and wire `signingConfigs` in `android/app/build.gradle.kts` (the `customer` flavor sets `applicationId = "lk.godude.app"`, and the `partner` flavor sets `applicationId = "lk.godude.partner"`).
3. Build both signed App Bundles pointing to your live Cloudflare API:
   ```bash
   # 1) Customer App (GO dUDe — lk.godude.app)
   flutter build appbundle --release --flavor customer -t lib/main.dart --dart-define=API_BASE_URL=https://api.godude.lk

   # 2) Partner App (GO dUDe Partner — lk.godude.partner)
   flutter build appbundle --release --flavor partner -t lib/main_partner.dart --dart-define=API_BASE_URL=https://api.godude.lk
   ```
4. Upload each `.aab` under `build/app/outputs/bundle/` (`customerRelease/app-customer-release.aab` and `partnerRelease/app-partner-release.aab`) to its respective app listing in **Google Play Console**.

### iOS (`.ipa` for App Store Connect)
1. Open `ios/Runner.xcworkspace` in Xcode on macOS and configure two schemes/targets (or bundle IDs `lk.godude.app` for Customer and `lk.godude.partner` for Partner) with your Apple Developer Signing Team.
2. `ios/Runner/Info.plist` already includes `NSLocationWhenInUseUsageDescription` and `NSLocationAlwaysAndWhenInUseUsageDescription`.
3. Build archives:
   ```bash
   flutter build ipa --release -t lib/main.dart --dart-define=API_BASE_URL=https://api.godude.lk
   flutter build ipa --release -t lib/main_partner.dart --dart-define=API_BASE_URL=https://api.godude.lk
   ```
4. Upload the `.ipa` files via **Transporter** or **Xcode Organizer** to **App Store Connect**.
