# AM Model Cloud — Redmi Self-hosted Server

Runs on your own Android phone using Termux. Python standard library only; no paid cloud account or GPU rental.

## Features
- Bearer-token API; random token generated on first launch
- Local model storage and SQLite catalog
- SHA-256 calculated during upload
- Immutable versions: re-uploading the same filename creates a new version
- Cursor-paginated model/version listings (26 by default; configurable up to 100 per request)
- Stable keyset ordering: model name, then version created_at and unique id
- Persistent SQLite background jobs for long compute startup and inference tasks; automatic bounded retries and restart recovery
- SQL query-count/timing logs for API list queries
- List models/versions, download a chosen version, delete a version or all versions
- Maximum upload size 20 GiB (also limited by free phone storage)

## Install on Redmi (Termux)
Install Termux from its official F-Droid/GitHub distribution. In Termux run:

\`\`\`sh
pkg update && pkg upgrade
pkg install python
termux-setup-storage
mkdir -p ~/am-model-cloud
\`\`\`

Download both \`server.py\` and \`job_queue.py\` from the repository's \`server/\` folder into \`~/am-model-cloud/\`, then:

\`\`\`sh
cd ~/am-model-cloud
python server.py
\`\`\`

On first run, the server prints a private access token and stores it in \`~/.am-model-cloud/server.json\`. Save the token directly in the app's Self-hosted Server settings. Never share it or commit it.

Default address: \`http://127.0.0.1:8765\` (same phone only).

## Trusted Wi-Fi access
For another device on the same trusted Wi-Fi, run \`python server.py --host 0.0.0.0\` and use the phone's LAN IP. This is plain HTTP; use only on a trusted private network. Never expose this port directly to the public internet. Remote HTTPS/VPN access is a later hardening task.

## Important limitations
- The phone is server and storage. Termux must remain running; Android may stop background work due to battery management.
- Large models consume phone storage. Keep spare space and make backups.
- The SQLite job queue runs inside the same Termux server process; keep Termux running for jobs to progress. Interrupted jobs are recovered when the server restarts.
- Compute startup/inference are queued; file transfers still show upload/download progress because the bytes must reach the phone before processing can finish.
- GPU compute still requires a compatible llama.cpp binary built with Vulkan support. The queue does not provide a GPU.
- Back up \`~/AMModelCloud/data\` and \`~/.am-model-cloud/server.json\`.
- For accounts/billing and device security settings, involve a parent/guardian where required.

## API
All endpoints except \`/health\` require \`Authorization: Bearer <token>\`.

- \`GET /health\`
- \`GET /api/models?limit=26&cursor=<cursor>&q=<search>\` returns a page and \`nextCursor\`/\`hasMore\` metadata
- \`GET /api/models/{url_encoded_name}/versions?limit=26&cursor=<cursor>\` returns a version page
- \`GET /api/models/{url_encoded_name}/versions\`
- \`PUT /api/models\` with raw file bytes and \`X-Model-Name\`, \`X-Model-Format\` headers
- \`GET /api/models/{url_encoded_name}/download?version=<version_id>\`
- \`DELETE /api/models/{url_encoded_name}?version=<version_id>\` deletes one version; omit version to delete all versions
- \`POST /api/compute/start\` and \`POST /api/compute/infer\` return HTTP 202 with a job ID
- \`GET /api/jobs/{job_id}\` checks job status; \`GET /api/jobs\` lists recent jobs
- \`POST /api/jobs/{job_id}/retry\` retries a failed job

The Android app client uses these endpoints. No Cloudflare credentials are needed.
