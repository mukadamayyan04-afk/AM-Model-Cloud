# AM Model Cloud — Cloud Storage API

This Worker keeps R2 credentials on the server and issues short-lived, object-scoped upload/download URLs. The Android app never receives the R2 access key or secret.

## What this first cloud version supports
- Private R2 bucket listing for the single configured app token
- Upload URL generation and direct model-file upload (up to 5 GB per object in this first single-request flow)
- Short-lived download URLs
- Object deletion
- The app token is stored using Android secure storage, not committed to the repository

## Setup
Cloud account ownership, credentials, and any billing settings should be managed by a parent/guardian where required. Keep all generated secrets private.

1. Create an R2 Standard bucket named `am-model-cloud-models` (or change `bucket_name` in `wrangler.toml`).
2. Create an R2 S3 API token scoped only to this bucket with read/write object permissions.
3. From this folder, install and deploy:
   ```sh
   npm install
   npx wrangler login
   npx wrangler secret put R2_ACCOUNT_ID
   npx wrangler secret put R2_BUCKET_NAME
   npx wrangler secret put R2_ACCESS_KEY_ID
   npx wrangler secret put R2_SECRET_ACCESS_KEY
   npx wrangler secret put APP_ACCESS_TOKEN
   npm run deploy
   ```
   Enter each value only in the secure interactive prompt. Never paste secrets into source files, chat, or GitHub commits.
4. Set `R2_BUCKET_NAME` to `am-model-cloud-models`. Set `APP_ACCESS_TOKEN` to a long random token. Use the same app token in the Android app's Cloud settings.
5. Copy the deployed Worker URL into the app, along with the app token.

## Security notes
- This is a single-owner personal cloud gateway, not a multi-user account system.
- Anyone with the app token can list, upload, download, and delete objects in this bucket. Revoke/rotate the token if it is exposed.
- R2 credentials stay in Worker secrets; never put them in the Android APK.
- API routes use bearer-token authentication and presigned URLs expire after 15 minutes.
- CORS is permissive for the mobile client; authorization is enforced by the bearer token.
- First version uses single PUT uploads, capped at 5 GB. Multipart/resumable uploads and per-user identity are future hardening work.
