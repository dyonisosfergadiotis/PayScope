# PayScope Push (iOS)

Cloudflare Worker with automatic Apple App Attest device enrollment. iCloud remains the authoritative app database. Only upcoming shift snapshots, device tokens and delivery bookkeeping live in a SQLite Durable Object per device. Each installation has its own Apple-held private key and its own schedule. Production App Attest evidence is required; the common pairing key and client-selected device identifiers are no longer accepted.

## iPhone

In Settings → Push & Erinnerungen, enable automatic pushes and allow notifications. Registration happens automatically on supported physical iPhones. Choose reminders (5/15/30/60 minutes) and Live Activities (off, at shift start, 15 minutes before). Existing Live Activity settings and iOS permission still apply. Preferences are device-local. App Attest holds the private key; only its public identifier is persisted by the app. The iOS App ID / provisioning profile must support the App Attest capability. The entitlement is explicitly production, including Debug builds; APNs environment is still selected separately.

The app sends a replacement snapshot for up to 35 days through RootView's merged local/iCloud schedule. Deleted shifts cancel pending jobs. Disabling automatic pushes must successfully sync before the server stops pending deliveries. The status and last successful sync are shown in settings. App opening and local changes retry failed synchronization. A closed/offline app cannot forward changes from other devices until it runs again.

## Widgets

When the plan carries `widgetToken`, the server sends a WidgetKit push (`apns-push-type: widgets`) at the start and end of each shift. WidgetKit budgets these pushes, so they only back up the timeline the widgets already hold. They carry no data: the widgets read the plan the app last stored in the app group. Changes from other devices still arrive through the silent CloudKit push, which wakes the app and rewrites that plan.

## Build and deploy

`npm ci`, `npm test`, `npm run build`, `npx tsc`.

Use `cf deploy --dry-run`, then `cf deploy --secrets-file <private-file-outside-repository>` with APNS_KEY, APNS_KEY_ID and APNS_TEAM_ID. Never commit secret values. The config uses the free-compatible SQLite storage engine and no paid resource upgrade.

`GET /health` is public. POST `/v2/challenge` and `/v2/register` enroll an App Attest key. PUT `/v1/plan` and `/v1/activity` require X-App-Attest-Key, X-App-Attest-Challenge and X-App-Attest-Assertion. Assertions cover the method, path, nonce and exact body separated by newlines. Nonces expire in five minutes and are consumed once; counters must increase. SQL operations consume challenges and update counters synchronously. A repeated enrollment never resets a counter. Registration/challenge endpoints are limited to 30 requests/minute per hashed source IP; other protected endpoints to 120. Challenges are bounded to eight per key. These are abuse limits, not an unlimited availability guarantee. Legacy shared-key schedules are cleared on their next alarm. Request bodies are limited to 100 KB and 64 shifts. No APNs tokens, payloads or key values are logged.

## Limits and validation

APNs is best effort, not an exact alarm. One Live Activity lasts at most eight hours; this implementation does not restart it to bypass that limit. Start pushes expire five minutes after shift start; old shifts are not started late. Timer rendering uses the existing ActivityKit layout. APNs 429/5xx and network failures retry with bounded backoff; permanent errors terminate that delivery. Device debug builds use APNs sandbox; release builds use production.

Twelve scheduling/auth tests use a simulated Durable Object store, including real ECDSA signatures but not a real Cloudflare runtime. Build/type checks do not validate real APNs delivery, background token callbacks or device permission behavior. Test an upcoming shift, edit/delete it, toggle settings, and verify on a physical iPhone with the app closed. Dates in ActivityKit payloads use Swift Codable's reference-date encoding; APNs timestamps and scheduling times use Unix seconds.

App Attest enrollment with an Apple-issued production certificate, signed device builds, and APNs delivery still require physical-device validation. Unsupported devices retain local app functionality but cannot opt into server pushes. Existing multi-device iCloud changes are still forwarded only when the respective app syncs; this does not add direct private-iCloud access to the server.
