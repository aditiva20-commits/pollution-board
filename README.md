# Pollution Board – Sample Collection & Chain of Custody

Field officers collect environmental samples (water, effluent, soil, air filters, stack, sludge, solid waste…).
For every sample, the app records **GPS → photos → one continuous video**. During that video the officer prints the
**two barcode seal labels (H and V)**. Labels are printed from inside the app, so the recording never stops.
The lab later scans the barcode and the server shows whether the photos, video, seal record or custody log
have been altered since sealing.

```
pollution-board/
├── backend/            Node.js 22 + PostgreSQL 16 REST API  (tested end-to-end)
├── app/                Flutter app – Android, iPhone, Windows
├── docker-compose.yml  one-command server (API + database)
└── .github/workflows/build.yml   builds APK, iPhone app, Windows app + runs backend tests
```

## Two apps: video evidence and photo evidence

One code base builds two separately installable apps that share the same server and database:

| | **Pollution Board** (video) | **Pollution Board Photo** (photo only) |
|---|---|---|
| Build | `flutter build apk` | `flutter build apk --dart-define=EDITION=photo` (run `EDITION=photo python tool/configure_platforms.py` first for its own name and app id) |
| Evidence at the sample point | up to 15 photos + one continuous 1080p sealing video, labels printed while recording | 7 guided photos in a fixed order: site · collection · closed container · sealed packet (seal number visible) · label H · label V · witness |
| Order of events | visible in the video | proven by the server: photos of the open sample are refused after printing; label photos are accepted only after that label was printed |
| Extra safeguards | lab video compared side by side with the collection video | numbered tamper-evident seal; witness name + photo; lab types the seal number without seeing it (mismatch = damaged/tampered) |
| Data per sample | ≈ 250–300 MB | ≈ 15–30 MB |

Each collection stores its `evidenceMode` (`video` / `photo`), chosen by the app that created it; every later step follows that mode, so either app can open any sample.
The screen catalogue (`.github/workflows/screens.yml`) renders every screen of both apps with sample data.

### Nearby establishments
The new-collection screen lists establishments near the live GPS point. Sources, in order:
1. **Google Places** – same places as Google Maps. Set `GOOGLE_PLACES_API_KEY` on the server (Render → Environment). Needs a Google Cloud project with billing and *Places API (New)* enabled; 5,000 nearby searches a month are free, then about US$32 per 1,000.
2. **OpenStreetMap** (free) – public Overpass servers, tried one after another; if the server cannot reach them, the phone asks them directly. Coverage of small businesses in India is limited and the public servers are sometimes down.
3. **Other** – the officer types the establishment.

## 1. Run the server

```bash
cp backend/.env.example .env           # set DB_PASSWORD and JWT_SECRET (long random string)
docker compose up -d                   # API: http://<server-ip>:8080/api   health: /health
```
Migrations and seed data (regions, 9 sample types, demo users) run automatically on start.
**Production:** put the API behind HTTPS (nginx/Caddy), set `SEED_DEMO_USERS=false`, and create real users through `POST /api/users` as admin.
Evidence files live in the `evidence` volume – back it up together with the database.

Without Docker: `cd backend && npm ci && npm run migrate && npm run seed && npm start` (needs PostgreSQL 13+).
Tests: `npm test` (runs the whole workflow against the database, including tamper attempts).

**Demo accounts** (password `Demo@1234`, region *Regional Office – Lucknow*):

| Role | Email | Mobile |
|---|---|---|
| Field officer | ravi@demo.pb.gov.in | 9876500001 |
| Field officer | priya@demo.pb.gov.in | 9876500002 |
| Supervisor (approves reprints) | anil@demo.pb.gov.in | 9876500009 |
| Lab receiving | lab@demo.pb.gov.in | 9876500010 |
| Admin (user management) | admin@demo.pb.gov.in | 9876500000 |

## Web portal

Open the server address in any browser – e.g. **https://pollution-board-api.onrender.com** – and sign in with the same
region / email / mobile / password as the app. It has:

* **Dashboard** – tests performed, sealed / in progress / not started, awaiting lab, received at lab, reprint requests,
  flagged samples; tests per day; tests by type; officer activity; recent custody events. Period and (admin) region filters.
  Every tile opens the matching list of samples.
* **Samples** – searchable, filterable register with CSV export; each sample shows details, GPS, photos, video with the
  custody timeline, labels, reprints, the custody log, and a one-click integrity check. Lab users record receipt here too.
* **Reprint approvals** (supervisors) and **Users** (admin: create officers, reset passwords, disable accounts).

## 2. Get the apps (APK / iPhone / Windows)

Push this folder to a GitHub repository. The **Actions** tab runs *Build Pollution Board* and produces:

| Artifact | What it is |
|---|---|
| `PollutionBoard-android-apk` | `PollutionBoard.apk` – install directly on Android 7+ phones |
| `PollutionBoard-ios-unsigned-ipa` | iPhone build, **not signed** – see below |
| `PollutionBoard-windows` | folder with `pollution_board.exe` – copy the whole folder to the PC |

To make the app connect to your server by default, add a repository variable `API_BASE = https://your-server/api`.
Users can also change the server on the login screen (**Server: …** link).

**iPhone:** iOS does not install APK files, and Apple only lets *signed* apps onto iPhones. You need an Apple Developer
account (US$99 per year). Then either open `app/ios/Runner.xcworkspace` on a Mac, choose your team under
*Signing & Capabilities* and use **Product → Archive** to send it to TestFlight / App Store, or add your
signing certificate and provisioning profile to the workflow. For enterprise-wide internal distribution
use the Apple Developer Enterprise Program or Apple Business Manager (custom apps).

**Build locally instead** (Flutter 3.29+):
```bash
cd app
flutter create --platforms=android,ios,windows --org com.pollutionboard --project-name pollution_board .
python tool/configure_platforms.py     # permissions, app name, iOS 15.5, Kotlin/NDK versions
flutter pub get && dart run flutter_launcher_icons
flutter build apk --release --dart-define=API_BASE=https://your-server/api
```
The APK from the workflow is signed with Flutter's debug key, which is fine for sideloading.
For Google Play, create an upload keystore ([Flutter guide](https://docs.flutter.dev/deployment/android#signing-the-app)).

### Logo
`app/assets/images/logo.png` is a **placeholder emblem**. Replace it with your board's official logo
(square PNG, 1024×1024, same file name). The app icon on all platforms is generated from this file.

## Sign-in codes (OTP) and nearby places – server settings

Set these on the API service (Render → pollution-board-api → Environment):

| Setting | Purpose |
|---|---|
| `BREVO_API_KEY`, `OTP_EMAIL_FROM` (optional `OTP_EMAIL_NAME`) | Email sign-in codes through Brevo (free 300/day; works on hosts that block SMTP) |
| `MSG91_AUTH_KEY`, `MSG91_OTP_TEMPLATE_ID` | SMS sign-in codes through MSG91 (DLT-approved template). Email is used if SMS fails |
| `OTP_TEST_MODE=true` | Trials only: the code is shown on screen; anyone who knows a registered mobile number can sign in |
| `SESSION_DAYS` (default 7) | How long a sign-in lasts. Sign-out, disabling a user and "Sign out everywhere" end sessions immediately |
| `OSM_CONTACT` | Contact e-mail sent to OpenStreetMap with nearby-place lookups (recommended by their usage policy) |

Nearby establishments come from OpenStreetMap (Overpass API) and village/district from Nominatim, requested by the
server with caching and one request at a time. Places © OpenStreetMap contributors.

## 3. How the app works

1. **Login** – regional area + official email + mobile + password must all match (5 wrong attempts lock the account for 15 min).
2. **Transactions** – a *sample collection* at a site (industry, river point, dump site…) with one or more
   **sub-transactions** = tests. Any officer in the region can take any test; the server records who did it.
3. **Per test:** details form (fields depend on the test) → **GPS** (from the device; weak fixes over ±100 m and
   mock locations are rejected/flagged) → **≥ 2 photos** (in-app camera only, stamped with code/GPS/time, SHA-256 fingerprinted)
   → **video & seal**.
4. **Video & seal** – recording starts in the app. The officer collects, packs and seals on camera, taps
   **Generate & print seal labels** → the server issues labels H and V once → the app prints them on the
   Bluetooth printer (Android/iPhone) or the selected printer (Windows) without leaving the screen. The officer applies H horizontally and V
   vertically, ticks the checklist, and **Stop & seal** uploads the video and seals the record.
   If the app is interrupted (call, app switch), the video is kept as segments, and the interruption is flagged.
5. **Damaged label** – the officer writes a reason → a supervisor approves or rejects → after approval the officer
   records a short video and prints the approved label(s) **once**, marked *REPRINT #n · Approved: name*.
6. **Lab** – scan the barcode → **Run integrity check** → record *seal intact / damaged*.

### Printers
Portable 58 mm or 80 mm Bluetooth thermal printers that accept **ESC/POS** raster commands (most "mini receipt / label"
printers). Pair-free: the app connects over Bluetooth LE from *Settings → Label printer*. Printers that use only TSPL/ZPL
(dedicated label printers) need an extra command set in `app/lib/services/printer_service.dart`.
On Windows, any installed printer works (label size 100 × 48 mm).

### What makes it tamper-evident
* The server re-hashes every upload and rejects it if the fingerprint differs from the one computed on the phone.
* **Database rules** (triggers): original labels H and V can each be issued only once; sealed samples cannot be edited; evidence
  files and the custody log cannot be deleted or changed; label print records are append-only.
* Every action (claim, GPS, photo, print, checklist tick, app sent to background, approval, lab receipt) goes into a
  **hash-chained custody log** – changing or removing any entry breaks the chain.
* The **seal hash** covers details, GPS, photo and video fingerprints, the label print times and the checklist.
* **Limits:** the GPS/time overlay is shown on screen while recording, and the same timeline is stored on the server and
  shown next to the video in the lab. It is not burned into the video pixels. Burning it in can be added on the server with ffmpeg.
  Printing and sealing need network. Evidence files are queued on the phone if the upload fails.

## 4. API reference (all under `/api`, JSON, `Authorization: Bearer <token>`)

| Method & path | Who | Purpose |
|---|---|---|
| `GET /regions` | public | regional areas for login |
| `POST /auth/login` | public | `{regionCode,email,mobile,password}` → `{token,user}` |
| `GET /me` | any | current user |
| `GET /test-types`, `GET /purposes` | any | catalogue (test forms are defined in the DB) |
| `GET /transactions?q=` / `POST /transactions` | region | list / create collection with `tests[]` |
| `GET /transactions/:id` · `POST /transactions/:id/subs` | region | detail / add a test |
| `GET /subs/:id` | region | full sample record |
| `POST /subs/:id/claim` · `/release` | officer | take / hand back a test |
| `PUT /subs/:id/details` · `PUT /subs/:id/location` | collecting officer | form fields · GPS |
| `POST /subs/:id/media` (multipart: file, kind, sha256…) | collecting officer | photo / video / reprint_video |
| `DELETE /subs/:id/media/:mid` | collecting officer | remove a photo before sealing (logged) |
| `POST /subs/:id/events` | collecting officer | device events with video offsets |
| `POST /subs/:id/prints` `{copy, reprintId?}` | officer | authorise one label → label content |
| `POST /subs/:id/prints/:pid/failed` | officer | report a jam within 5 min (allows retry, logged) |
| `POST /subs/:id/seal` | collecting officer | seal (needs details, GPS, photos, video, H+V, checklist) |
| `POST /subs/:id/reprints` | officer | request reprint with reason |
| `GET /reprints?status=` · `POST /reprints/:id/decision` | supervisor | queue · approve/reject (not own) |
| `POST /reprints/:id/complete` | officer | after reprint video + labels |
| `GET /samples` · `GET /samples/:code` | region | sealed list · lookup by barcode |
| `POST /samples/:code/verify` | any | integrity report (files, seal, custody chain) |
| `POST /samples/:code/receipt` | lab | seal intact / damaged (once) |
| `GET /media/:id/file` | region | stream evidence (supports Range) |
| `GET/POST/PATCH /users` | admin | manage accounts |

Database schema: `backend/migrations/001_init.sql`. Sample types and their form fields: `backend/scripts/seed.js`
(edit there or in the `test_types` table – the app builds its forms from it).
