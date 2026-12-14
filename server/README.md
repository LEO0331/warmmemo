# WarmMemo Node API (Express)

Experimental LINE Pay Sandbox proxy. Not used by the active hosted Stripe checkout; disabled by default and unavailable when NODE_ENV=production.

## Prerequisites
- Node 20+
- Environment variables:
  - `PORT` (default 8080)
  - `WARMEMO_ENABLE_EXPERIMENTAL_LINEPAY=true` (explicit non-production opt-in)
  - `LINEPAY_CHANNEL_ID`
  - `LINEPAY_CHANNEL_SECRET`
  - `LINEPAY_BASE_URL` (default `https://sandbox-api-pay.line.me`)
  - `LINEPAY_CONFIRM_URL` (e.g. `https://your-host/#/packages?payment=success`)
  - `LINEPAY_CANCEL_URL` (e.g. `https://your-host/#/packages?payment=cancel`)
  - Optional: `ALLOW_INSECURE_LOCAL=true` to skip Firebase token check locally
  - Optional: Firebase Admin creds (e.g. `GOOGLE_APPLICATION_CREDENTIALS=./serviceAccount.json`)

## Install & Run
```bash
cd server
npm ci
WARMEMO_ENABLE_EXPERIMENTAL_LINEPAY=true \
PORT=8080 \
LINEPAY_CHANNEL_ID=xxx \
LINEPAY_CHANNEL_SECRET=yyy \
LINEPAY_CONFIRM_URL=https://your-host/#/packages?payment=success \
LINEPAY_CANCEL_URL=https://your-host/#/packages?payment=cancel \
npm run dev
```

## Firebase Admin Credentials (important for auth)

The API verifies the user's Firebase ID token. For local dev, make sure Firebase Admin can initialize:

- Set `GOOGLE_APPLICATION_CREDENTIALS` to a service account JSON from the **same Firebase project** as the Flutter app.

Example:
```bash
export GOOGLE_APPLICATION_CREDENTIALS=./serviceAccount.json
```

If you don't have credentials yet, you can temporarily set `ALLOW_INSECURE_LOCAL=true` for local-only testing, but it has no effect in production mode.

## Endpoints
- `POST /api/payments/line/request`
  - Body: `{ amount: number, currency?: "TWD", orderId: string, description: string }`
  - Auth: Bearer Firebase ID token (skip if `ALLOW_INSECURE_LOCAL=true`)
  - Returns: `{ provider: "linepay", invoiceId, checkoutUrl }`

## Frontend configuration
The active Flutter checkout cannot import or invoke this experimental adapter. These historical settings are for isolated compatibility testing only:
```bash
flutter run -d chrome \
  --dart-define=WARMEMO_PAYMENT_BACKEND_URL=http://localhost:8080 \
  --dart-define=WARMEMO_LINEPAY_FUNCTION=api/payments/line/request
```
