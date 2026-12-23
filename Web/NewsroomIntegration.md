# Newsroom application integration · CinegyTelegramBridge

This is the handoff for the team implementing the external newsroom app. Build three modules, **Urgents**, **Bulletins**, and **News ticker**. The bridge owns station permissions, review validation, scheduling and Cinegy execution. Display the bridge results in the newsroom app and use its existing editorial login to enforce the permissions of the person using the shared integration credential.

Use the station's HTTPS hostname and the base path `/api/integrations/newsroom/v1`. The external application's backend sends the requests and holds the credential. The station can use the existing named HTTPS tunnel for the web server. Keep the web server on loopback and the Cinegy port on the broadcast network.

## Station setup

In 9.1.28 and later, sign in as an administrator and open **الحسابات** → **مفاتيح API** → **مفتاح جديد**. Select a web-only operator account and set a level separately for urgents, bulletins, and ticker. Each level includes those below it. The web app shows the token once. Copy it into the connected program's server-side secret store. You can create a separate key for each program and revoke any key from the same page.

For keys created in the web app, choose broadcast access explicitly for the relevant section. An explicit NewsroomIntegration:AllowAir=false in the server configuration blocks broadcast commands from all keys. Ordinary bridge account and template permissions also apply.

### Keys configured in the server settings

1. Enable bridge web access and create a dedicated web-only account under **الحسابات** → **حساب جديد**. While signed in as an administrator, open `/api/accounts` on the same web host and copy the `userId` of the matching account. Start with operator permissions and grant only the rights needed for the intended tasks. The bridge enforces the account's existing permissions, including maintenance and template controls.
2. Generate a random 32-byte token encoded as 64 hex characters. Store the exact token in the external backend's secret store. Compute SHA-256 over the UTF-8 text of that token and configure its 64-character hex digest on the station. The token is case-sensitive.
3. On a Manager installation, open or create `dist/web/appsettings.json` under the bridge folder. Add the `NewsroomIntegration` section to the existing JSON object and restart the web server from Manager. Keep any other settings in that file. The web updater preserves configuration beside the executable.

```json
{
  "NewsroomIntegration": {
    "ActorId": "<exact numeric ID of the dedicated web account>",
    "TokenSha256": "<64-character SHA-256 digest>",
    "AllowAir": false
  }
}
```

Deployments that configure the web server through environment variables can use these equivalents. An environment variable takes precedence over the matching JSON setting.

| Variable | Value |
|---|---|
| `NewsroomIntegration__ActorId` | The dedicated account's exact numeric ID |
| `NewsroomIntegration__TokenSha256` | Hex digest of the credential |
| `NewsroomIntegration__AllowAir` | Defaults to `false`. Set to `true` after approval and rehearsal to enable broadcast commands. |

Authenticated integration responses that reach the endpoint filter include `X-Newsroom-Time-Ms`, the bridge's UTC Unix time in milliseconds as response headers are sent. Use a recent reading from the same station to estimate clock skew before preparing a command. Account for transit time. The existing command window and worker expiry check still apply. If the bridge rejects a deadline, let the operator review the current state before issuing a new command. Never replay a command automatically.

Send `Authorization: Bearer <token>` on every request. Share the original token with the external backend through its secret store. Keep the SHA-256 digest in the station configuration. Send JSON for POST. For any command that changes playout, send `X-Command-Expires-At` with a UTC Unix timestamp **in milliseconds**, up to 15 seconds in the future. Keep both hosts synchronized. The bridge checks expiry again when it takes the command off its queue. To revoke the integration, remove the token digest from the web process configuration and restart it, or revoke the dedicated account in the bridge.

## Routes

Paths are relative to the base path above. [OpenAPI](openapi.json) specifies the JSON schemas. The [Arabic UI handoff](../Newsroom-Web-UI-Guide.md) describes the screens and workflows for the external app.

| Method and path | Actions or result |
|---|---|
| GET `/urgent` | Paginated list, template `fields` and board `revision`. Optional `page` and `search`. |
| POST `/urgent` | `add`, `insert`, `update`, `remove`, `up`, `down`, `timing`. Returns the affected `id` and saved `revision`. |
| GET, POST `/urgent/manual` | GET reads manual state. POST accepts `options`, `preview`, `show`, `hide`, `rehearse-preview`, `rehearse`. |
| GET, POST `/urgent/playback` | GET reads the run. POST accepts `preview`, `preview-selected`, `start`, `start-selected`, `pause`, `resume`, `skip`, `stop`. |
| GET, POST `/urgent/timing` | Read or save board timing defaults, using the returned revision and bounds. |
| POST `/urgent/layers/{layer}/exit-timer` | `inspectExit`, `previewExit`, `applyExit`. Use the layer from the confirmed manual urgent. |
| GET `/bulletins`, `/bulletins/designs` | List bulletins or available designs. The list accepts `page` and `search`. |
| GET `/bulletins/{id}/editor` | Read the bulletin, including editable fields, rows and revision. Optional `page`. |
| POST `/bulletins/editor` | `create`, `copy`, `rename`, `design`, `timing`, `add`, `insert`, `update`, `remove`, `up`, `down`, `skip`. |
| GET `/bulletins/{id}/playback`, POST `/bulletins/playback` | Read playout state or send `review`, `start`, `stop`. |
| GET `/bulletins/{id}/schedule`, POST `/bulletins/schedule` | List, add or cancel scheduled runs. |
| POST `/bulletins/after-urgent/review`, `/bulletins/after-urgent/confirm` | Queue the reviewed bulletin after the current urgent. |
| POST `/bulletins/management/review`, `/bulletins/management/confirm` | Review and confirm clearing or deleting a bulletin. |
| GET `/bulletins/preview`, `/bulletins/preview-image` | Preview a bulletin or an image at its current revision. |
| POST `/bulletins/photo`, `/bulletins/photo-row`, GET and POST `/bulletins/scene-images` | Upload a photo or select an image from the scene. Use the media types in OpenAPI. |
| POST `/bulletins/paste` | Preview or commit pasted headlines or a table. |
| GET `/ticker`, `/ticker/published` | Read the draft and lock state, or list published stories. |
| POST `/ticker` | Edit and reorder headlines, share or hand over drafts, handle locks, pause or resume draft headlines, resolve publish conflicts, publish or schedule. |
| GET, POST `/ticker/sets`, `/ticker/backups` | Manage saved sets and preview or restore backups. |
| POST `/ticker/txt`, `/ticker/sheet` | Review and apply TXT imports or the configured newsroom sheet. |
| GET `/reports/bulletins`, `/reports/ticker` and each `/export` | Read and export editorial reports within the account's scope. |

### Insert before a row

These operations require the section's edit scope. Fetch fresh editor state before choosing an anchor. Enable insertion when the server advertises the relevant capability and the actor has edit access. Each successful operation saves the new row at that position in one edit. If the revision has changed, reload and confirm the intended position again.

| Capability | Request |
|---|---|
| GET `/urgent` returns `canInsert: true` | POST `/urgent` with `action: "insert"`, the existing anchor `id`, `revision`, and the same `row` as for `add`. The response `id` belongs to the new row. |
| GET `/bulletins/{id}/editor` returns `canInsert: true` | POST `/bulletins/editor` with `action: "insert"`, bulletin `id`, anchor `rowId`, `revision`, and the same fields as for `add`. The returned editor page contains the new row. |
| The bulletin editor returns `canInsertPhoto: true` | POST `/bulletins/photo-row/insert` with query parameters `id`, `beforeRowId`, `revision` and `field`, and the same multipart `image` and `values` as `/bulletins/photo-row`. |
| GET `/ticker` returns `draft.canInsert: true` | POST `/ticker` with `action: "insert"`, `revision`, `text` and the zero-based `index` of an existing draft headline. When the draft is shared, pass `draft.sharedDraftKey` as `review`. Scheduled shared drafts remain read-only for contributors. |

### Broadcast admission

Enable `AllowAir` and attach the expiry header for urgent show, hide, rehearsal execution, run controls, timing changes and exit-timer apply. The same applies to bulletin start, stop, scheduling and cancellation, management confirmation and queue-after-urgent confirmation. For the ticker, the requirement applies to publish, append, replace, schedule, unschedule, backup restore and spreadsheet apply to the published ticker. A schedule retains its own execution time after the bridge accepts it. A scheduled ticker publishes the draft as it exists at that time.

For example, after reviewing a bulletin and receiving its review token:

```http
POST /api/integrations/newsroom/v1/bulletins/playback
Authorization: Bearer <token>
Content-Type: application/json
X-Command-Expires-At: <current Unix milliseconds plus 10000>

{"action":"start","id":"<bulletin id>","review":"<review token>"}
```

- **Urgent.** Read the board, then add or update a row using its current `revision` and the field names returned by the board. For manual playout, send `preview` with the returned `itemId` and desired `autoHideSeconds`. Pass the same parameters and the returned `preview.review` to `show`. Check `sceneConfirmed` and `autoHideFailed` in the response. To hide, use the review value from the current `live` state.
- **Bulletin.** Read its editor state before editing. Send `review` with the bulletin ID and current revision, then pass the returned review token to `start`. For `stop`, pass the bulletin ID and current run ID.
- **Ticker.** Start a draft, use the current draft revision for each edit, then publish the exact revision reviewed by the operator. If another editor owns the draft, handle the lock through the existing editorial workflow.

On a conflict, fetch fresh state and present it to the operator. If a mutation times out or returns an uncertain outcome, fetch the relevant state before deciding whether another command is appropriate. Commands bound to a review or revision can be rejected after another operator changes the target. When a request returns `integration_expired`, the bridge rejected it before dispatch.

### Acceptance for the external app

- Keep the credential in the app backend and record the signed-in operator, target item, action and bridge result in the app's audit log.
- In an isolated station test, exercise urgent preview, confirm and hide; bulletin scheduling and cancellation; and ticker import, review and publish.
- Verify the screens display disabled playout, publication conflicts, expired commands and unavailable bridge status. An unconfirmed request remains pending verification until the app fetches fresh state.

## Broadcast output snapshots and urgent layer controls

Create a managed key in **Accounts → API keys** with output capture enabled. Use the same bearer header for every request, including the JPEG download.

| Operation | Method and path under `/api/integrations/newsroom/v1` |
| --- | --- |
| Start a JPEG snapshot of broadcast output | `POST /output/captures` with no body |
| Read snapshot state | `GET /output/captures/{id}` |
| Download the JPEG after the capture is ready | `GET /output/captures/{id}/file` |
| Read the tracked urgent scene, its public text when available, and the monitoring timestamp | `GET /urgent/on-air` |
| Inspect, preview, or apply text correction | `POST /urgent/layers/{layer}/text` with `inspect`, `preview`, or `apply` |
| Review or apply hide/exit | `POST /urgent/layers/{layer}/removal` with `action` set to `preview` or `apply` and `operation` set to `hide` or `exit` |

When available, `tracked.text` carries the bridge's public summary of the current scene, with sensitive values masked. It may be shortened or empty, and older versions may omit it. Display it as plain text. Discard it when the scene changes or disappears. It carries no authorization to edit the layer. Keep using the separate inspection and review steps for edits.

Treat `tracked` as the bridge's record. `lastReadAt` and `freshUntil` are Unix milliseconds. When monitoring is stale, display the scene as unconfirmed. Poll capture status while it is pending. A failed capture has an error state or an HTTP error that the newsroom should display. Keep the download on the newsroom server and serve it through the newsroom session. Capture IDs and review tokens belong to the bridge operator that created them. For correction, send `values` when previewing and applying. For correction and removal, send the returned `review` when applying, and attach the short-lived `X-Command-Expires-At` header.

## Edit an existing key

In **Accounts → API keys → Edit permissions**, update the permissions for urgents, bulletins, ticker and broadcast captures. Changes apply on the next request with the existing credential. Setting all permissions to none and disabling capture pauses the editorial and capture operations for that key.

Administrators can also use `PUT /api/accounts/newsroom-keys/{id}/permissions` with the normal web session and CSRF header. Send a complete `NewsroomKeyPermissions` object. Linked user permissions remain bounded by the key scope.

`X-Newsroom-Operator-Name` is an optional unpadded base64url-encoded UTF-8 display name, at most 100 UTF-16 code units after trimming. Derive it server-side from the current authenticated user. The bridge honors it only for admitted air commands, and uses it for operator attribution in existing graphics notices. It has no effect on the linked subject, key scopes, or command review. Missing or invalid values preserve the existing notice format.

## Per-user identity for Madar, intranet and other connected newsrooms

Each connected backend authenticates its own users. A station administrator links a stable user ID from that backend to a dedicated web-only account with the operator role. Make a separate managed key for each backend. Save the key on that backend and take the subject from its authenticated session for every request. Send it as `X-Newsroom-Subject`. Ignore subject and role values submitted by browsers.

In the station web app, open **Accounts → API keys → Linked accounts**. A station administrator can also read or replace the mappings with `GET` or `PUT /api/accounts/newsroom-keys/{id}/users` using the normal web account session and CSRF protection. PUT replaces the whole list. Remove a mapping to revoke the user's access. Set `requireExternalUser` to require a mapped subject on all requests. Example body:

```json
{
  "requireExternalUser": true,
  "users": [
    {
      "subject": "madar:editor-152",
      "username": "editor152",
      "permissions": { "urgent": "air", "bulletins": "edit", "ticker": "read", "capture": true }
    }
  ]
}
```

A subject is case-sensitive and supports ASCII letters, digits, `-`, `_`, `.`, `:` and `@`, up to 128 characters. A key supports up to 100 mappings with distinct subjects and station accounts. Each section is capped by both the key and the user mapping. The bridge also applies the linked operator's station permissions. `GET /identity` shows the linked username and subject, the managed scopes and whether the station permits integration air commands. A missing required subject or an unknown subject fails with 401. A request outside the granted scopes fails with 403. Existing managed service keys can retain their service-account mode.
