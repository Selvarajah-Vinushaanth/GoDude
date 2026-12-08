# GO dUDe — Sri Lanka Super App

**GO dUDe** is a production-ready Sri Lankan ride-hailing, parcel courier, food delivery (**GoDude Eats**), and **10% Automatic Savings** super app built with **Flutter**, **Node.js + TypeScript + Socket.IO**, **PostgreSQL + PostGIS**, and **Redis**.

---

## Key Features

- **Two Dedicated Mobile Apps, One Unified Backend:**
  - **Customer App (`GO dUDe`, `lk.godude.app`, `lib/main.dart`):** Ride-hailing, Pick & Drop courier, GoDude Eats, 10% Automatic Savings Wallet, Offers, and Activity.
  - **Partner App (`GO dUDe Partner`, `lk.godude.partner`, `lib/main_partner.dart`):** Built for both **Driver Partners** and **Restaurant Partners** inside one partner console.
- **Ride-Hailing & Courier (`Pick & Drop`):**
  - **Point-to-Point Rides & Parcels:** Bike, Three-Wheeler (Tuk-Tuk), and AC Sedan Car tiers with server-authoritative LKR fares.
  - **Flexible GPS-Metered Rides:** Open-destination metered trips with real-time GPS distance tracking and live running fare over WebSockets.
  - **Interactive Google Maps (`google_maps_flutter`) with a custom GO dUDe map style:** Live pickup/dropoff pins, road polylines, ETA calculation, and nearby online drivers.
- **Partner App — Driver Console:**
  - Register vehicle (`bike`, `tuktuk`, `car`), toggle Online/Offline, stream live GPS coordinates (`geolocator` → Socket.IO → Redis & PostGIS), accept ride dispatches, arrive, start metered trips, and complete rides.
- **Partner App — Restaurant Console:**
  - Register or claim a restaurant, toggle Open/Closed live, receive real-time food orders via Socket.IO (`merchant:order:new`), progress kitchen status (`Confirmed` → `Preparing Kitchen` → `Rider Assigned` → `Completed`), and manage menu items & dish availability.
- **GoDude Eats:**
  - Sri Lankan restaurant discovery, dish customization (portions, spice levels, add-ons), cart & checkout, and promo voucher validation.
- **10% Automatic Savings Wallet:**
  - Automatically credits **10%** of eligible ride and food transactions to an ACID-protected PostgreSQL savings ledger, supporting once-per-calendar-month Sri Lankan bank withdrawals and verified Sri Lankan charity donations.
- **Offers & Merchant Ad Portal:**
  - Browse city/category vouchers and publish merchant promotional campaigns.

---

## Architecture & Tech Stack

| Layer | Technology |
| :--- | :--- |
| **Mobile Apps** | Flutter (`godude_app` — `customer` & `partner` flavors), `google_maps_flutter`, `geolocator`, `socket_io_client`, `http`, `shared_preferences` |
| **Backend API & Realtime** | Node.js 22, TypeScript, Express, Socket.IO (`@socket.io/redis-adapter`), Zod, JWT |
| **Database** | PostgreSQL 16 + PostGIS 3.4 (`GEOGRAPHY(Point, 4326)` + `GIST` spatial indexes) |
| **Spatial Cache & Pub/Sub** | Redis 7 (`GEOADD` / Socket.IO adapter) |
| **Edge Proxy & SSL** | Nginx + Cloudflare (Full Strict TLS + WebSockets) |

---

## Project Structure

```text
GoDude-app/
├── lib/                        # Shared Flutter codebase for both apps
│   ├── main.dart               # Customer App entrypoint (GO dUDe — lk.godude.app)
│   ├── main_partner.dart       # Partner App entrypoint (GO dUDe Partner — lk.godude.partner)
│   ├── components/             # Brand logo, illustrations & interactive LiveRouteMap
│   ├── screens/                # Auth, Customer screens, Driver Mode, Restaurant Mode
│   ├── services/               # ApiClient, SocketService, LocationService, AppConfig
│   ├── theme/                  # AppTheme (Navy, Sky Blue, Food Green, Savings Orange)
│   ├── types/                  # Domain models & JSON serialization
│   └── utils/                  # Fare, cart, route & savings calculations
├── backend/                    # Unified Node.js + TypeScript API & Socket.IO server
│   ├── src/
│   │   ├── config/             # Environment & Redis setup
│   │   ├── db/migrations/      # PostgreSQL + PostGIS schema, Sri Lanka catalog seed & merchant ownership
│   │   ├── middleware/         # JWT auth middleware
│   │   ├── routes/             # Auth, Bootstrap, Profile, Rides, Driver, Merchant, Foods, Savings, Offers, PayHere
│   │   ├── services/           # Geo/Google Maps routing/GPS filter, Pricing, Dispatch, Savings, Auth
│   │   └── websocket/          # Socket.IO real-time location & dispatch server
│   ├── tests/                  # Unit & full E2E integration tests (PostGIS + Redis + Socket.IO)
│   └── Dockerfile
├── deploy/nginx/godude.conf    # Nginx reverse proxy for Cloudflare + WebSockets
├── docker-compose.yml          # Production stack (Postgres/PostGIS, Redis, API, Nginx)
├── docker-compose.dev.yml      # Local development Postgres (5433) + Redis (6379)
├── .env.example                # Production environment template
└── DEPLOYMENT.md               # Google Cloud VM + Cloudflare + Play Store / App Store guide
```

---

## Local Development Setup

### Prerequisites
- [Docker & Docker Compose](https://docs.docker.com/get-docker/)
- [Node.js 22+](https://nodejs.org/)
- [Flutter SDK](https://docs.flutter.dev/get-started/install)

### 1. Start PostgreSQL (PostGIS) & Redis
```bash
docker compose -f docker-compose.dev.yml up -d
```

### 2. Configure & Start the Local Backend
Copy `backend/.env.example` to `backend/.env`:
```env
PORT=4000
NODE_ENV=development
DATABASE_URL=postgres://godude:godude_dev_password@127.0.0.1:5433/godude
REDIS_URL=redis://127.0.0.1:6379
OTP_MODE=log
GOOGLE_MAPS_API_KEY=your_google_maps_platform_api_key
CORS_ORIGINS=*
```

Install dependencies and start the server (migrations and Sri Lanka catalog seeding run automatically on startup):
```bash
cd backend
npm install
npm run dev
```
Verify health at `http://127.0.0.1:4000/health`.

### 3. Switch Frontend Backend via `app.env` (Local vs Cloud VM vs Domain)
Copy `app.env.example` to `app.env` (gitignored so local endpoint changes stay private):
```bash
cp app.env.example app.env
```
All frontend environment configuration lives in **`app.env`** (zero hardcoded URLs in Dart):
- **Cloud VM (default in `app.env`):** `API_BASE_URL=http://136.83.130.138`
- **Local Backend (Android Emulator):** `API_BASE_URL=http://10.0.2.2:4000`
- **Local Backend (Physical USB via `adb reverse tcp:4000 tcp:4000`):** `API_BASE_URL=http://127.0.0.1:4000`
- **Production Domain (HTTPS):** `API_BASE_URL=https://api.godude.lk`

```bash
flutter pub get
```
- **Customer App (`GO dUDe`, `lk.godude.app`):**
  ```bash
  flutter run --flavor customer -t lib/main.dart
  ```
- **Partner App (`GO dUDe Partner`, `lk.godude.partner` — Driver & Restaurant Console):**
  ```bash
  flutter run --flavor partner -t lib/main_partner.dart
  ```
- **Physical Android Device via USB** (bypasses Wi-Fi/firewall):
  ```bash
  adb reverse tcp:4000 tcp:4000
  flutter run --flavor customer -t lib/main.dart --dart-define=API_BASE_URL=http://127.0.0.1:4000
  # Or for Partner App:
  flutter run --flavor partner -t lib/main_partner.dart --dart-define=API_BASE_URL=http://127.0.0.1:4000
  ```
- **Physical Device over LAN Wi-Fi:**
  ```bash
  flutter run --flavor customer -t lib/main.dart --dart-define=API_BASE_URL=http://<YOUR_PC_LAN_IP>:4000
  flutter run --flavor partner -t lib/main_partner.dart --dart-define=API_BASE_URL=http://<YOUR_PC_LAN_IP>:4000
  ```

---

## Running Tests

### Backend Unit & E2E Integration Tests
*(Requires `docker compose -f docker-compose.dev.yml up -d`)*
```bash
cd backend
npm run build
DATABASE_URL="postgres://godude:godude_dev_password@127.0.0.1:5433/godude" \
REDIS_URL="redis://127.0.0.1:6379" \
npm test
```

### Flutter Analysis & Tests
```bash
flutter analyze
flutter test
```

---

## Production Deployment

See **[DEPLOYMENT.md](DEPLOYMENT.md)** for the full step-by-step guide covering:
1. Google Cloud Compute Engine VM (`e2-medium`, Ubuntu 24.04 LTS) & firewall setup
2. Cloudflare DNS, **Full (Strict)** SSL Origin Certificates & WebSockets
3. Running `docker compose up -d --build` and automated daily `pg_dump` backups
4. Building signed **Android `.aab`** (Play Store) and **iOS `.ipa`** (App Store) releases with `--dart-define=API_BASE_URL=https://api.godude.lk`
