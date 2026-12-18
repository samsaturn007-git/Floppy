# Floppy Box sign-in

This Cloudflare Worker handles Box consent and token renewal for Floppy. The Mac needs only the public client ID and service URL. File transfers go directly to Box. Keep the [privacy policy](https://samsaturn007-git.github.io/privacy.html) current when changing what the service processes.

## Production settings

- Register `https://floppy-box-auth.ox-ervice.workers.dev/callback` with the Box OAuth app. Enable read and write access to files and folders. Keep the loopback callback registered for older releases.
- Keep the Worker origin, Box redirect, Swift client settings and the endpoint checks in `Scripts/cloud-pkce.patch` in sync. Existing connections also store the token URL. Retain that endpoint across releases.
- Configure `BOX_SECRET` and `SEAL_KEY` as Worker secrets. The first is the confidential Box client secret. The second is an independent random 32-byte key encoded as unpadded base64url. Both are already set in production. Never put values in source, build output, logs or shell arguments.
- Keep Worker observability and request logging off. Avoid tracing requests, cookies, redirects, query strings or token responses. The Worker has no database. Its per-location limit is 60 requests per minute per IP. Free plan quotas also apply.

## Test and deploy

Run from the repository root using Node with Web Crypto and an authorized Wrangler session for the Floppy account.

```sh
node BoxService/test.mjs
Scripts/test-cloud-drive.sh --auth-only
(cd BoxService && npx --yes wrangler@4.176.0 deploy)
curl -fsS https://floppy-box-auth.ox-ervice.workers.dev/health
```

The health check verifies Worker configuration and availability. To verify Box itself, use an isolated account connection, approve access, check upload and download in a private folder, exercise renewal, eject, verify a remote edit on remount and remove the test data. See [Cloud Drive checks](../Docs/CloudDrive.md).

## Recovery

Use the previous compatible deployment in Cloudflare if an update fails. Preserve both secrets and the encrypted grant format during routine deploys. Coordinate changes to the Box secret with the Box developer console. Changing the sealing key invalidates all existing service-issued refresh grants and pending logins. Users will need to sign in again.

Browser state expires after 10 minutes. The loopback code expires after 60 seconds and requires the matching S256 verifier. Box enforces single use of the underlying codes and rotating refresh tokens. Floppy receives an encrypted refresh grant with a 60-day limit on each exchange. After an interrupted exchange, a consumed token may require fresh consent.
