# Cinegy Air Pro / Titler Telegram Bridge

[![Windows CI](https://github.com/ahmedahmed1223/CinegyTelegramBridge/actions/workflows/windows-ci.yml/badge.svg)](https://github.com/ahmedahmed1223/CinegyTelegramBridge/actions/workflows/windows-ci.yml)

A Telegram bot that lets whitelisted operators drive Cinegy Air Pro's Titler
graphics layer from chat: push a named title template on air with text
filled in, hide it, exit the scene, or push a live text update to whatever
is already on air.

It's built directly on the HTTP control surfaces that Cinegy demonstrates in
[`Cinegy/Cinegy.Powershell`](https://github.com/Cinegy/Cinegy.Powershell)
(`Titler/PushTitlerTemplateOnAir.ps1`, `HideTitlerTemplateOnAir.ps1`,
`ExitSceneTitlerTemplateOnAir.ps1`, `PushTitlerVariableToPostbox.ps1`) —
those scripts were refactored into reusable functions in
`Modules/CinegyAirTitler.psm1`, and `TelegramBridge.ps1` wires them to a Telegram
long-polling loop.

## Version 9.1.39

Direct template pushes retain a bounded, masked display summary in the bridge scene state and the named pipe status response. Consumers such as AQ Tasks can read `status.layers[].text` even when no urgent list or cycle is active. Old state without text stays empty until a fresh show or a verified edit. The copy is informational only and never authorizes a command.

## Version 9.1.38

Authenticated integration responses include the bridge clock in `X-Newsroom-Time-Ms`. Clients can account for clock differences when setting a command deadline. The 15-second maximum and worker verification are unchanged.

Authorized newsroom clients can now show the public headline from `GET /urgent/on-air` even for read-only viewers. The response includes the bridge's masked summary when available. Editing and air control still require their existing permissions and reviews.

## Version 9.1.37

Urgent monitoring retains the headline across metadata updates to the same scene. Timed removal checks the device and scene again before acting. An empty saved scene list is valid on startup. Install the matching worker and web package together to keep the Madar monitoring and control operations available.

## Version 9.1.36

Telegram notices identify the Madar operator of a manual action and distinguish an automatic end from the employee who scheduled it. Attribution travels with the relevant timer, scene, bulletin run or ticker publication. A display label never changes permissions, audience or playout.

## Version 9.1.35

Live text isolation can recognize a completed bulletin that Cinegy still reports after exit, even if the bridge retains the original show snapshot and the engine assigned a different ID. The current device, start, engine ID and local file must match that snapshot. The completed schedule and show log must also independently identify the scene. Shared fields and unknown peers still block the edit. No on-air action is retried.

## Version 9.1.34

Telegram operators can request the ticker draft from a web-only owner through the ticker menu. The owner can approve or deny the request in Madar or the web panel. Approval or expiry of the configured response window preserves the headlines, clears scheduled publication and reserves the draft for the requester according to the existing hold setting. The operator still needs to take over the draft. No change is made to the published ticker.

## Version 9.1.33

Graphics notices can show the display name of the authenticated Madar operator on existing deliveries. Each notice still follows the template's audience and mute settings. See the [integration guide](Web/NewsroomIntegration.md).

## Version 9.1.32

Connected newsrooms can insert an urgent, bulletin row with or without a photo, or ticker headline before an existing row. The editor saves the chosen position in one revision-checked operation. See the [integration guide](Web/NewsroomIntegration.md).

## Version 9.1.31

Urgent exit timers now keep working when Cinegy reports its own ID for the same verified scene. Confirmation still checks the layer, the live scene identity and its start time.

## Version 9.1.30

Administrators can change the scopes of an existing newsroom API key from Accounts. Updated scopes apply on the next request with the existing credential.

## Version 9.1.29

Connected newsrooms can capture a JPEG from broadcast output and review corrections or removal for the urgent scene on air. An administrator can link external user IDs to station operator accounts and set per-user permissions within the integration key scope. See the [integration guide](Web/NewsroomIntegration.md).

## Version 9.1.28

Administrators can issue and revoke newsroom API keys in Accounts. Each key belongs to a web-only operator and grants its own read, edit, or broadcast permissions for urgents, bulletins, and ticker. The original token is shown once. See the [integration guide](Web/NewsroomIntegration.md).

## Version 9.1.27

The newsroom API now includes urgent rehearsal and timing, bulletin schedules and images, and ticker imports, backups and shared drafts. The [integration guide](Web/NewsroomIntegration.md) lists the endpoints, broadcast admission rules and client workflow.

## Version 9.1.26

An HTTPS integration API connects an external newsroom application to urgent stories, bulletins and the news ticker. It uses a dedicated web-only bridge identity and keeps remote playout opt-in. See the [newsroom integration guide](Web/NewsroomIntegration.md) for configuration, supported actions and retry behavior.

## Version 9.1.25

The urgent exit timer works with configured display limits. It schedules normal exit before the hide deadline and keeps the hard hide available for the same scene if exit fails. The urgent card uses the earlier deadline for its countdown.

## Version 9.1.24

Live text review recognizes local template registries configured with a dot path such as `./templates.json`. The urgent desk can schedule the scene's normal exit 15, 30, 60, or a custom number of seconds after confirmation. The urgent card shows elapsed time and the countdown when a timer is armed. The timer follows the reviewed urgent scene and skips a replacement.

## Version 9.1.23

Live text review can identify a completed bulletin that Cinegy continues reporting by matching its current item, completed schedule, show log and unchanged scene files. It checks the bulletin's fields before offering confirmation for a text-only correction.

## Version 9.1.22

Live text review can follow a new engine-assigned ID when matching Cinegy responses confirm the scene started during the show. Urgent rows open in a separate editor with all template fields and the save action in view.

## Version 9.1.21

Ordinary shows use the submitted event identifier to verify Cinegy responses that omit the template name, including on previously empty layers. The live text editor checks that both Cinegy status reads identify the same event before any correction.

## Version 9.1.20

Review live text corrections, hiding, and exit from the urgent desk and the active web template card. A confirmed urgent from the template list is copied to the shared urgent board when its fields can be shared. The copy starts disabled so Play All does not replay it automatically. Authorized urgent notifications include the headline.

## Version 9.1.19

Resize and reorder columns in the web broadcast schedule and the main newsroom, scheduling, reporting, and administration tables. The browser remembers each layout, and the reset button restores its original column widths and order.

## Version 9.1.18

Template playout returns the verified Cinegy scene identity so bulletin playback can persist it and prove ownership during restart recovery.

## Version 9.1.17

Air Control loads the current and cued programmes and the paginated broadcast schedule when it opens. It refreshes while visible and offers a broadcast photo capture alongside the programme status.

## Version 9.1.16

Bulletin recovery retries unavailable layer reads and checks the confirmed scene identity before resuming or requesting exit. An unconfirmed exit keeps the run available for operator follow-up.

## Version 9.1.15

The web app and the Manager window are now named Graphics Management (إدارة الجرافيك). Browser tabs carry the page name, a red banner appears when the bridge or the engine stops answering, the three status lamps stay in the header on phones, and the appearance follows the system light or dark setting by default.

## Version 9.1.14

The bulletin desk shows the current and next headlines from the running plan. The bulletin library and editor offer broadcast photo capture even when no bulletin is on air.

## Version 9.1.13

The urgent newsroom puts the current and next headlines beside the live controls. Operators can capture, preview, and download a photo of the channel output from the same section.

## Version 9.1.12

The urgent playback review lists each planned headline once and keeps the timing and repeat steps in an expandable section.

## Version 9.1.11

The web sends an explicit selected-row action during urgent playback review and confirmation. The bridge rejects a missing selection, and Telegram describes the repeat order for the selected rows.

The urgent newsroom places live and sequence controls above search and the table so operators can still reach them if the table fails to load.

## Version 9.1.10

The urgent newsroom reads the last displayed public text directly from the shared template, including after a direct show with no corresponding board row.

## Version 9.1.9

The urgent board displays the live layer and reviewed Hide and Exit controls above the table. Operators retain access while searching and paging, including when a single row was shown manually.

## Version 9.1.8

Telegram binds selected playback to the reviewed stories. A successful start clears the consumed selection, and web row badges follow the same checkboxes used for playback.

Saved urgent board edits refresh open Telegram boards and the web newsroom. The web template editor can reuse the last successful show's public text fields from either channel during the current bridge session.

## Version 9.1.7

The web interface reports accepted Show, Hide and Exit commands from Telegram and the web. The bridge retains a short event queue and applies template rules, personal mute and access checks before delivery.

## Version 9.1.6

Every urgent row offers Hide and Exit for the currently displayed urgent scene. Air Control also opens a scene review by layer number when its status feed has no usable snapshot.

## Version 9.1.5

The urgent table can open the layer removal review when the bridge tracks an urgent template without a confirmed individual show. Air Control lets operators open layer reviews while the bridge is online, even when the shared snapshot is stale. The bridge verifies the selected scene before applying a reviewed action.

## Version 9.1.4

The web bulletin opens the same form from **Add row** and **Add row with a picture**. Enter the headline, story and location, choose the previous picture or upload a new one, and save once. The standard design places the optional location on the first line of the story because it has no separate location field.

## Version 9.1.3

The web editor saves a standard bulletin's headline, story and optional uploaded picture in one row. Its table and preview use the same saved text as Telegram playback, and the editor remains available if the scene file cannot be read.

Phone photos are rotated according to their EXIF orientation before the shared picture converter crops them to the template's dimensions and saves them as PNG.

## Version 9.1.2

Periodic broadcast picture checks run between Telegram polling cycles without blocking them while FFmpeg captures a frame. Retries and dark-frame confirmation still run when needed.

The ticker draft owner can accept or decline a pending handover from the Telegram ticker screen. The bot confirms the outcome and explains when an older button refers to a closed request.

## Version 9.1.1

Set the web viewing link in the bot's settings. Signed-in web operators can watch that stream or copy its viewing link. Relay credentials remain private. The web help's What's New tab includes the recent version 9 releases.

The Windows Manager makes bridge health, lifecycle controls, and the live log easier to scan. Its executable can still be updated separately from the web build.

## Version 9.1.0

Web editors can contribute to a shared ticker draft at the same time. Changes to different headlines merge, and a stale edit to the same headline stays in the editor for review. The draft owner manages handover and publishing. Once the owner schedules publication, contributors can read the draft until the schedule is removed.

Telegram and the web share the urgent headline table. The web offers separate controls for playing every enabled row or just the selected rows, with a review of the sequence mode before starting. Both interfaces can receive notices for confirmed individual urgent playout.

The web-only installer updates the server and static assets with Manager left running. It checks the required bridge version and keeps a verified rollback copy. See [the web upgrade procedure](RELEASE.md#update-the-web-without-restarting-manager).

## Version 9.0.0

The Arabic web newsroom combines template-driven editorial tables, right-to-left entry, search and sorting, and live monitoring with a floating player or browser picture-in-picture. Operators can review direct or timed urgent playout, manage the ticker draft and publication order, upload bulletin images and correct the confirmed live programme row.

Multiple image fields on a bulletin row can be filled from the same dialog with mixed JPEG and PNG files. The web editor saves each field against the latest confirmed bulletin revision and keeps successful uploads if a later file fails. The same workspace provides template browsing, layer status and schedule controls, account management, diagnostics, reports, and shift handover. A Windows distribution with the manager and web binaries can be built using the instructions in [RELEASE.md](RELEASE.md).

## Version 8.144.0

The web account list can be searched by display name or username, filtered by role, and sorted by name or last login. Account reset and deletion confirmations show the username to distinguish similar display names. The list offers retry when loading fails and refresh when a deletion outcome is uncertain.

## Version 8.143.0

Find a programme board by name, then search every text field across all its pages. Sorting the search results preserves stored row numbers and does not change publication order. The confirmed live row remains available for correction even when the search hides it.

## Version 8.142.0

Web operators can search across all pages of breaking news, the bulletin library, and the published ticker. Alphabetical display sorting preserves the saved position of each row and its editing and playout controls.

The ticker draft supports search, display sorting, adding several headlines in succession, and moving a headline to a specific publication position. Programme boards expose correction for the confirmed live row on every page of the board.

## Version 8.141.0

Editorial text fields keep right-to-left direction when text begins with a number or Latin word. The breaking-news grid has separate direct and timed show actions and a stop-and-hide control for the active individual headline. Both show actions use the existing on-air review and confirmation.

Newsroom editors retain draft input when switching tabs. The air board distinguishes unavailable status from a fresh empty board, and supports copying a cached summary while offline. The schedule form can retry loading templates. Account controls show failed logout attempts without clearing the session and refresh the account list after password resets.

## Version 8.140.0

The web account menu offers a navy appearance for the newsroom, live player and management screens. The browser remembers the appearance selected in the account menu.

## Version 8.139.0

The web bulletin editor accepts TIFF files in picture fields and in new rows created from a picture. The shared bridge converter sizes and stores the result as PNG for Cinegy and the web preview.

## Version 8.138.0

The Telegram usage digest limits its template and cancellation tables and reports omitted rows. The template ranking keeps the busiest templates at the top even for larger histories.

## Version 8.137.0

Web layer comparison can replace a stale external catalogue record with a new record for a verified current external scene. The bridge checks the event and start marker in both observations and binds the review to the layer, definitions, and current operator permissions. The transaction is local to the catalogue and starts the new record independently.

## Version 8.136.0

Web administration provides on-demand engine health readings with sampled frame counts, input loss, license state, and the probe's timing. This read uses the native diagnostic path and requires the engine health option and a current administrator.

## Version 8.135.0

The Air dashboard can read the programme currently playing and the item cued in Cinegy. Operators can also copy a plain-text air summary with the engine status, reading time, and recorded layers.

Operators can acknowledge the displayed handover report period. The Bot and Web workspace share that acknowledgement and retain its original timestamp on retry.

## Version 8.134.0

Web administration can preview and restore supported settings from a local host backup or return them to defaults. The bridge applies only the reviewed settings and checks that the backup and current configuration still match the reviewed copies.

When remote restart is enabled, an administrator can review and request a graceful restart for a bridge launched and tracked by the desktop Manager. The Web workflow follows the attempt through the replacement process's first successful poll and tick.

## Version 8.133.0

Telegram Access adds a paged, searchable last-interaction view for administrators. Test-layer readiness verifies that the same active event appears in both Cinegy status reads before reporting what it observed.

## Version 8.132.0

Layer comparison offers reviewed removal of one stale external record from the bridge catalogue when two reads identify the same empty Cinegy filler and there is no managed layer work. The desktop Manager preserves the original launch paths when locally restarting its own child and refuses to replace a competing bridge instance.

## Version 8.131.0

The admin Health view adds a read-only operating metrics panel with uptime, command outcomes, Telegram throttling and dropped notifications, heartbeat date, and message size pressure. The Web panel and Telegram stats share the bridge process counters.

## Version 8.130.0

The Web workspace adds a role-aware operator guide and release notes. Administrators can review and change supported editorial timing and reminder settings and open a usage summary that separates template counts, current-process outcomes, and the past seven calendar days.

## Version 8.129.0

Web administration offers a runtime diagnostic download with health counters and a categorized timeline, alongside test-layer and restart readiness checks. Layer comparison supports reviewed adoption of a confirmed external scene that matches a registered template on its physical layer. Operators can acknowledge or snooze personal reminders from the signed-in workspace.

## Version 8.128.0

The Air dashboard can compare a selected layer with the engine and review the station-wide Hide All scope. Web administrators can review relay destination changes while the relay is stopped. The Live page includes acknowledgement and five-minute snooze for actionable follow-up reminders.

## Version 8.127.0

Administrators can review and rename a broadcast layer in the web interface using the shared layer names used by the Bot. The Schedule page can review pausing and resuming the station-wide template queue. Shift History can look up a recorded air operation by its short reference.

## Version 8.126.0

Web administrators can download and review an exact template registry copy before importing changes. The settings screen also supports downloading and applying a reviewed batch of Web-editable values.

The template library shares each operator's favorites with the Bot. The administrator can review and change the maximum air time for future shows from the template card.

## Version 8.125.0

Web administration adds the Bot shift readiness checks, notification coverage counts, and a bounded Telegram delivery quarantine list. An administrator can review and clear a private chat quarantine. The existing sender resumes normal delivery after persistence succeeds.

Shift History now links to station-wide weekly and handover reports. The shared template definition editor supports per-template reminders.

## Version 8.124.0

The web template library adds reviewed backup restoration and safe management of invalid entries. Shift History links to scoped template, bulletin and ticker reports with bounded HTML exports. Telegram administration adds reviewed working-name edits and a read-only activity view. Shared schedule mutations preserve existing entry references after persisting the new state.

## Version 8.123.0

Web Hide and Exit support a reviewed scene, device and start time. Bulletin editors can select an approved existing image from the scene directory. Telegram administration shows previous access decisions and supports reviewed temporary operator suspension and restoration.

## Version 8.122.0

The web catalogue can review a compatible scene-file replacement while preserving a template's registered fields and presets. Bulletin operators can review clearing rows or deleting a bulletin, and queue playback after an active urgent. Web operators can read their work totals, with station totals available to administrators. The status and live views add reviewed maintenance, eligible emergency hide and live timer controls that follow existing bridge policies.

## Version 8.121.0

Administrators can review Telegram operator revocations, unblock chats and manage queued announcements. Operators with Telegram delivery can manage their air notification preference. Administrators can review station-wide notification audiences and two Telegram presentation settings. The schedule execution history and runtime file diagnostics expose bounded status summaries.

## Version 8.120.0

The web schedule now supports reviewed editing, copying, cancellation and one-time appointments anchored to a scheduled material. Operators can review a short-lived rollback when enabled and correct verified text fields on an eligible live scene. The administration dashboard reports service health and lets administrators review and save selected access-request and pending-input settings. The shift history provides a filtered operator view and an administrator audit view with bounded CSV export.

## Version 8.119.0

The newsroom website adds reviewed template scheduling using the station clock and the shared Telegram schedule, administrator review of access requests, owner-only Telegram role changes, and reviewed repeat or retry of an operator's last show.

## Version 8.118.0

The web template library offers reviewed edits and deletion of existing definitions in the shared catalogue. Edits include the display name, category, numeric layer and field settings. Reviews expire when the definition changes, and the bridge protects active or scheduled templates during deletion and keeps saved preset values aligned with their fields.

## Version 8.117.0

Administrators can browse and search the configured scene folder in the web template library. They can review a scene file, its target layer and its input fields, then register the definition in the catalogue shared with Telegram. The bridge backs up the catalogue before writing. Use a station-managed scene folder with write access limited to scene maintainers.

## Version 8.116.0

Administrators can review and rehearse a template from the web library using sample values. Rehearsal requires single-scene mode and an empty test device separate from registered graphics. Automatic hide uses the reviewed duration from the show request and requires confirmation of the rehearsal event.

## Version 8.115.0

The web template editor can load a saved preset before playout. Administrators can create, edit, rename and delete the same presets the bot uses. Sensitive saved values stay on the bridge, and an outdated review cannot act on a replacement preset.

## Version 8.114.0

Editors can review and apply selected text corrections to a programme row already on air. The bridge checks the scene identity and the scope of the channel-wide field update. The saved board remains available for the next playout.

## Version 8.113.0

Programme-board rows can go on air from the web newsroom after the operator reviews the template fields, target layer, and any affected playback. The bridge rechecks the reviewed scene before showing the row and verifies its identity before hiding it.

## Version 8.112.0

The web ticker keeps the TXT import dialog open until it reloads the saved draft. Operators can then continue editing against the new revision.

## Version 8.111.0

Administrators can delete programme boards from the web newsroom after reviewing the board name and row count. The bridge checks the reviewed revision before deleting and keeps the board and backup when the primary file cannot be moved.

## Version 8.110.0

Programme boards accept pasted spreadsheet rows or pipe-separated text. The editor previews the columns and skipped entries before committing the approved rows together. Individual edits and batches use the bridge's configured field-length limit.

## Version 8.109.0

Programme boards are available in the web newsroom when enabled in bridge settings. They use the same template-backed columns and saved rows as the bot. Administrators can create boards and set who edits their text. Authorized operators can reorder, enable, and disable rows. The bridge rejects edits made against a stale revision.

## Version 8.108.0

Use Add row with a photo in the web bulletin editor to start a row in a selected picture column, including in designs without text fields. The bridge validates and converts the image before committing the row, and rejects a stale revision without creating a duplicate.

## Version 8.107.0

The web bulletin editor can upload a photo into an individual media column in a saved row, including custom columns in alternate designs. The bridge uses each field's declared dimensions when available and preserves referenced uploads during cleanup of registered designs' photo directories.

## Version 8.106.0

Alternate bulletin designs with a scene clock can run from the web preview or the shared schedule. The run uses the selected template fields and retains its scene identity through restart. An alternate appointment uses the latest saved rows and starts only when its booked target still matches and its layer is empty.

## Version 8.105.0

The bulletin editor can save and preview timing for alternate designs that declare a scene clock. Timing uses the selected scene frame rate and any loop markers, and the shared planner preserves fractional row durations.

## Version 8.104.0

Operators can start the standard bulletin from the web preview, follow its current row in the editor, and request the outro. The bridge verifies the reviewed bulletin revision and layer before starting, and matches the live scene identity before stopping.

## Version 8.103.0

The live monitor stays visible beside the editor on wide screens and above it on narrow screens. Its space is reserved so editors can reach every input and Save button while watching.

## Version 8.102.0

The bulletin editor can book and cancel future appointments for supported designs using the same schedule as Telegram. Appointments use the latest saved content and wait behind an urgent or running bulletin. The bridge checks the web scheduler's access again before starting the appointment.

## Version 8.101.0

Bulletin previews can open attached, inherited and template images on demand. The bridge resolves media against the saved revision and selected scene. The server streams supported raster images within the configured scene directory to signed-in operators.

## Version 8.100.0

The bulletin editor has a read-only, paginated preview with the selected design fields, full editorial text, attachment indicators and excluded rows. On supported designs it shares the playback planner for row start times and the exit cue. Paging requires the same saved revision and timing plan.

## Version 8.99.0

The bulletin image column uploads a picture to a saved row for designs using the shared Mojaz picture folder and field. The bridge accepts up to 10 MiB, decodes and resizes the image off the playout thread, and verifies the row revision again before updating the shared library. The web client receives the updated row without station file paths.

## Version 8.98.0

The bulletin image column can retain the current source, continue the previous image, restore the template image, or reuse an image from another row in the same bulletin. The bridge saves the image choice and editorial text together against the same revision. The browser receives source row references without station file paths.

## Version 8.97.0

Web editors can change the design of an existing bulletin when multiple designs are enabled. The table adopts the selected design's columns while the shared library retains the saved rows and attachments. A stale edit or an on-air bulletin cannot be switched. Telegram uses the same library update.

## Version 8.96.0

Administrators can rehearse an urgent story from its web review when full template management and a dedicated test layer are configured. The rehearsal uses the story's template fields, requires a fresh review and an empty test layer, and avoids programme playback and the shared postbox. The bridge binds auto-hide to the confirmed test scene and reports an unconfirmed timer.

## Version 8.95.0

The web urgent board can review and show an individual story, with a shared preset or custom duration. The review displays any effective time cap and warns when the current graphic or urgent run will be replaced. The bridge checks the live scene again before acting, and a separate reviewed hide command targets the same manually shown scene.

## Version 8.94.0

Each urgent-board row in the web editor can override its duration, repeats and display mode or inherit the board defaults. The bridge validates and saves the three options together against the current board revision. The row's editorial fields and on-air plan already in progress are retained.

## Version 8.93.0

The web urgent board exposes the shared timing defaults for duration, repeats, repeat order, run ceiling, display mode and exit gap. It shows the scene's minimum duration and rejects stale changes or edits during an active urgent run. Configured intervals below eight seconds now read back correctly in both clients; the planner still applies the scene's effective floor.

The Telegram timing screen also blocks changes during an active run. The bridge secures the staged configuration and backups before committing a save, so an access-permission failure leaves the prior file in place.

## Version 8.92.0

Web ticker editors can upload a UTF-8 TXT file, compare its parsed headlines with the current draft, and confirm the replacement. The bridge applies the configured upload and headline limits, verifies the reviewed file and draft revision, and cancels a scheduled publication when replacing the draft. An empty file is rejected. The existing clear command handles deliberate emptying under its own permission rules.

## Version 8.91.0

Web editors can request another editor's ticker draft, answer a pending request, or adopt the draft when the reply window expires. Web handovers preserve the headlines and cancel scheduled publication. Administrators can release an occupied draft while preserving its contents. Telegram reply buttons now identify their individual request. Pending requests created before this change must be sent again so owners get working response buttons.

## Version 8.90.0

The web ticker draft supports reviewed bulk paste, with duplicate and limit counts and the configured insertion order. Draft options include a permission-checked clear and an owner-confirmed discard. Editors can download a text copy before confirming. Clearing or discarding cancels the existing scheduled publication.

Telegram clear confirmations now apply to the reviewed draft revision. A pending lock request belongs to the draft it was created for, protecting replacement drafts even when the editor is the same person.

## Version 8.89.0

Operators who own the ticker draft and have sheet-pull access can compare the station's configured Google Sheets CSV with the draft or published headlines, then confirm the destination. The bridge rechecks the content and ownership before applying the review. A successful import cancels any existing draft publication time and direct publication preserves the editorial draft.

## Version 8.88.0

Authorized web operators can browse ticker backups, compare a saved copy with the current publication, and confirm a restore. The bridge checks the reviewed source and destination, backs up the previous publication, and preserves editorial drafts in the web and Telegram restore flows. Restoring cancels any scheduled publication of the draft. A valid backup can replace a corrupt current file when the bridge can read its original bytes within the review limit.

## Version 8.87.0

The web ticker editor shares Telegram's named set library. Operators can save a draft and load a set into their current draft. Updating and deleting a set requires the saver or an administrator. Loading changes the draft, and any existing publication schedule still applies.

## Version 8.86.0

The selected editorial theme uses warm neutral surfaces and blue for selection and primary actions across the web app. New browsers open in light mode, and the account menu offers a matching dark mode. The interface retains IBM Plex Sans Arabic and its distinct on-air and alert colors.

Web ticker editors can schedule, reschedule, or cancel publication of the shared draft. The bridge uses the same scheduled publication and conflict checks as the bot. Publication requires the draft owner to remain authorized. Editors can also move headlines to the shared paused list and restore them to a draft.

## Version 8.85.0

Signed-in operators can capture a still or record a short clip from Live Broadcast, see the capture time and source, and download the result for five minutes. The bridge shares capture settings, the job queue, the still-photo cooldown, and standby input with the Telegram controls. Clip playback in the browser depends on the source codecs. The original recording is available for download.

## Version 8.84.0

Watch the configured output in Picture-in-Picture while editing Newsroom data. The web app keeps playback running on navigation and provides an in-app floating player when a browser window is unavailable. Administrators can also review the Telegram relay state and confirm start or stop from Live Broadcast. Both interfaces use the same relay process and watchdog. Stopping browser playback affects only the current viewer.

The web interface has a new shared theme with deep navy surfaces, teal selection and action states, and consistent headers and navigation across sign-in, Newsroom, Live Broadcast, air monitoring, templates, and access management. Both color modes retain IBM Plex Sans Arabic and IBM Plex Mono.

## Version 8.83.0

The web control room has a Live Broadcast page with an output player, signal health, and recent outages. Set **رابط مشاهدة البث** (`WebLivePlaybackUrl`) in the bot's settings to a browser-facing HTTPS HLS or MP4 URL without credentials or query parameters. The Telegram Mini App and the Web player use that address, and signed-in Web operators can copy it from the Live Broadcast page. After changing the media host, reload the Web page so it uses the updated security policy. For HLS, serve the playlist and its resources from that origin and allow the web app's origin with CORS. The player contacts the media host directly. The bridge's ingest and relay destinations stay private. The Web host's legacy `LivePlaybackUrl` is supported when using an older bridge.

Newsroom now previews rows pasted from a spreadsheet or the bot's headline format before saving the batch. The built-in bulletin design also has frame-based timing controls that save to the shared library.

## Version 8.82.0

Open a saved bulletin in Newsroom or create one from the bulletin library. The table follows the design's field order. Operators can edit its text, reorder rows, skip or remove a story, and rename or copy a bulletin. Edits save to the Telegram library and check its revision before writing. Existing media stays attached when editing text. Alternate designs can be prepared in the editor, and the bridge blocks on-air playback for them until their scene is supported.

## Version 8.81.0

Newsroom can open, edit, reorder, hand over, and publish the same ticker draft that Telegram uses. Every edit checks draft ownership and revision. If an external writer changes the published file, the editor can review the current headlines and choose to keep them before the draft or replace them.

## Version 8.80.1

The website uses self-hosted IBM Plex fonts throughout. IBM Plex Sans Arabic renders the interface, and IBM Plex Mono keeps timecodes and counters aligned.

## Version 8.80.0

Review the order and timing of all or selected breaking-news rows in Newsroom before starting a run. The web screen shows the current and next story and offers pause, resume, advance, and stop. The bridge checks the reviewed plan again on confirmation and retains the stop control if the exit cannot be confirmed.

## Version 8.79.0

The web interface opens on the breaking-news board in Newsroom. Its data-entry table takes its columns from the configured template fields. Operators can add, edit, enable, reorder, and delete rows. Edits share the bot's board and reject stale revisions. Extra fields travel with the saved row into playback. Newsroom also has paged views of saved bulletins and the published ticker.

The template library uses the bridge's field labels, required fields, and text limits. The bridge validates display requests and the browser shows refusal details when available. Operators can confirm Hide or Exit from the air board. The development bridge includes simulated content and air controls.

## Version 8.78.0

A web interface, foundation release. `CinegyBridge.Web` (ASP.NET Core, .NET 9, loopback only) serves a React/TypeScript/Mantine app and talks to the bridge over a local named pipe that only the current Windows user can open. The bridge stays the single writer to Cinegy and the single judge of permission: the web server carries requests, the bridge decides. Sign-in is by approving a code in the bot, or with a password an administrator creates; browser-only accounts get a bridge identity outside Telegram's id range and pass the same checks. This release shows the air state live, accounts and sessions. The control program starts the server and a Cloudflare quick tunnel from one window. Off by default (`WebAccessEnabled`); when off, the bridge runs exactly as before.

## Version 8.77.2

After 8.77.0 an urgent SHOW still took about five seconds. The log placed the gap between two adjacent lines of code: every open breaking-news board in every chat (eight on the station) was being redrawn with a synchronous message edit inside the operation. Those redraws are now queued and done one per tick, so the operation returns once Cinegy has accepted it. Not yet measured on the station.

## Version 8.77.1

The improved logging named the reason for the refused widgets: Telegram answers `sendWidget` with `INPUT_MEDIA_WIDGET_NOT_ALLOWED` for this bot, on every send since 2026-11-13 17:22, with all sizes within limits. The error is not in the Widgets guide. After that refusal the bridge now skips widgets for an hour and opens the ordinary screen directly, instead of spending a round trip and a warning on every menu.

## Version 8.77.0

A stability and speed pass driven by a week of station logs. Showing or hiding a graphic took a median of 5.5 seconds and up to 55, although Cinegy accepted each command in under a second: the rest was the on-air notice being sent to twelve chats in turn on the polling thread, during which no button was answered and no timer fired. The notice now goes through the background outbox, so the operation ends when Cinegy does.

Telegram requests from the main thread and the long poll now reuse their HTTPS connection instead of opening one per call (about 700 ms versus 150-450 ms measured from the station). The outbox wakes the loop every second while it holds anything, where it used to send one deferred message per long poll, and it retries once after a network failure.

## Version 8.76.2

A day of station logs settled the `answerWidgetQuery` failures as network timeouts to Telegram, not refusals. Two `sendWidget` calls were refused with HTTP 400 and the log did not carry Telegram's reason; the warning now includes the description and every size the server limits (raw and packed HTML, state, caption, keyboard). The cause of those two refusals is still unknown. The on-air counter now parses a stored show time month-first regardless of the station culture.

## Version 8.76.1

Reviewing the station log after 8.75.0 and 8.76.0 showed every `answerWidgetQuery` call failing, logged at DEBUG without a status or reason. The answer is now sent from a background worker with a 10-second timeout instead of a 3-second synchronous call on the polling thread, and a failure is logged as a warning with the HTTP status, Telegram's description, the request kind, and the payload size. The cause was not reproduced; if the warning returns, the log now says whether it is a timeout or a refusal.

## Version 8.76.0

On the live main menu, a layer's **Hide** and **Timer** buttons are now disabled in place as soon as that layer's scene changes or the menu expires, using `editMessageReplyMarkup` and Bot API 10.3's disabled buttons. Before, they stayed red and live above a panel showing a different scene and only refused after the press. Rows, order, and labels never change, so nothing moves under the thumb and no button is ever retargeted; reopen the menu for working buttons. The press-time check remains the actual lock. The timer button on a live menu no longer carries a seconds count frozen at send time, because the panel above counts it down.

## Version 8.75.0

The live status panel and the live air status card now carry instants instead of rendered text, and count from them on the device every second: how long each layer has been on air, how long until its auto-hide timer fires, and how old the last successful Cinegy read is. A running counter costs no Telegram traffic, because the widget state only changes when the air does. Counters stop while a reading is unconfirmed.

A card no longer dies after 30 minutes or a bridge restart. When a card that is showing stale data comes back on screen it asks the bridge once, without a tap, and the bridge resumes updating it for another 30 minutes; **Refresh now** does the same. An older message never takes over from a newer card that is still live, and layer buttons on a revived menu stay refused until the menu is reopened. Verified against the [Telegram Widgets guide](https://core.telegram.org/bots/widgets) published with Bot API 10.4.

## Version 8.74.0

The main menu now shows a live HTML status panel above its buttons. It displays Cinegy health, the last successful layer read, and compact layer rows with the template, start time, and operator when known. The latest menu updates in place (see 8.75.0 for how a paused panel resumes). If Telegram cannot send the widget, the rich or text menu offers a Refresh button.

The panel updates independently of the administrator's full-status card. A layer button on a widget menu is tied to the scene it showed when the menu opened. If the scene changes, reopen the menu before using that layer button.

## Version 8.73.0

Administrators and the owner can open **Live air status card** from **Full status** in their private Telegram chat. The native HTML widget shows active templates on monitored layers, Cinegy health, and the time of the last successful layer read. It updates in place and has a **Refresh now** button that retrieves the latest reading held by the bridge.

The newest card in each chat updates in place. The card marks unconfirmed readings, and **Full status** opens the existing detailed view. When the Bot API refuses the widget, the bridge sends a text snapshot. The card uses [Telegram Bot API 10.4 and the Telegram Widget SDK](https://core.telegram.org/bots/widgets).

## Version 8.72.4

BridgeManager keeps live/paused log reading visible beside the filter, counts incoming matching lines while paused, and offers a jump back to the latest retained output. On-air monitoring preserves row selection during refresh and exposes full selectable scene text. Monitoring and reports open alongside the main window, while larger secondary text and clearer debug colors improve readability.

## Version 8.72.3

Settings exports now omit options whose names contain `token`, `secret`, `password`, or `apikey`, including the join code; importing an export leaves those destination settings unchanged. Import review displays the proposed changes again and masks secret values. Integer settings are checked against the same safety bounds used by the settings controls before an import can be confirmed.

## Version 8.72.2

Output monitor test stills and transient error captures (`monitor-*.jpg`, `monitor-*.err`) are now automatically swept by the snapshot retention cleaner alongside operator snapshots, and frame luminance probes ensure prompt cleanup even if analysis fails.

## Version 8.72.1

Permanent graphics reject ordinary auto-hide timers, including external Cinegy scene names and buttons in older messages. Restored ordinary timers are removed before their deadline. Manual hiding and explicitly configured safety lifetime limits remain available.

## Version 8.72.0

Permanent graphic recovery is enabled by default for templates marked `longRunning`. Each confirmed missing graphic gets a separate delivered warning with Show now and Keep hidden buttons. After one minute without a reply, one recovery attempt is allowed only on a freshly verified empty layer, through the normal access and maintenance gates. Data-driven templates require values from their last successful show.

Deliberate hide/exit, hide-all, and Keep hidden cancel recovery until the graphic returns or the bridge restarts. Pending incidents are in memory; a restart starts a fresh warning and countdown. No live SHOW/HIDE commands are used by the release checks.

## Version 8.71.21

Scheduled weekly summaries now pass HTML formatting through the administrator broadcast path, preventing literal tags in usage figures and setting names. Notices held during quiet hours are converted to readable plain text for the morning digest.

## Version 8.71.20

Bulletin image previews resolve relative image paths beside the selected scene, matching uploaded image storage rather than the bridge working directory. Inherited template images are read from that same design. Absolute paths remain supported, and preview does not change air or save the bulletin.

## Version 8.71.19

Telegram home keeps content and live controls visible while reports, handover and help move under Reports and help. Bulletin rows and ticker backups are paged in groups of eight; breaking news uses at most four stories and drops decorative button rows. Row details expose ordering and a read-only preview of the effective image, including inherited images; timing and bulletin maintenance are under Bulletin tools. An unavailable local image produces an explicit message without altering the rundown.

The desktop review also fixes raw formatting in rich weekly reports, help and release notes, role-inappropriate empty programme instructions, untranslated digest connection states and ambiguous reset labels. Feed outage diagnostics remain available behind Technical details. Read-only navigation reuses the current message where supported, with the existing send fallback. No production air actions are needed to validate these changes.

## Version 8.71.18

BridgeManager wraps secondary actions within smaller windows, resizes the settings account list and permission controls, and explicitly names fields for assistive technology. Preferences are saved through a unique staging file and atomic replacement; a persistent warning explains when a change could only be applied for the current session.

The deeper bot review fixes ordered dictionary handling across settings, authorization, scheduling, Cinegy reconciliation, bulletin lookup and install readiness. Settings initialization now writes serializable dictionary keys while preserving configured values and identities. Manual urgent state recovers from its validated backup and skips incomplete records. JSON recovery uses an isolated temporary file with cleanup on failure, and DPAPI readiness compares account name boundaries rather than accepting any matching suffix.

## Version 8.71.17

The usage digest's outcome block and the health centre's counters block carried a literal line break and a ` 
 ` between every two lines, doubling each gap; the digest also added an unconditional blank line after the weekly figure and rendered the capped-list tail as `•  (+N أخرى)`. Literal breaks removed, blank line dropped, tail trimmed.

## Version 8.71.16

The personal reminder's "hide the template" button carried `hidego:<layer>`, but that handler expects a removal ticket id, so every press answered that the confirmation had expired. It now carries `hide:<layer>` and takes the ordinary hide road.

## Version 8.71.15

`Get-UrgentLiveStamp` is now key plus engine item id only, so it survives the timestamp's change of shape across a restart; `Test-UrgentSceneUnchanged` lets "show this story" proceed over a live sequence as long as the layer still holds the board's scene, since the sequence's line changes rewrote the item id and made the exact stamp stale within a minute.

## Version 8.71.14

Confirming or cancelling an urgent paste review redraws the board on the review message (`$state.MessageId`) rather than on the recorded board message, which had scrolled up past the paste.

## Version 8.71.13

The shared paste review gains a third kind, `urgent`: `ConvertFrom-UrgentPasteText` takes one story per line, a 📋 button on the board (or several lines typed into the add prompt) opens the review, and `Add-UrgentPastedRows` adds the confirmed lines in order with one save, appending each to a live sequence.

## Version 8.71.12

`Get-UrgentCurrentItemId` believes a "shown alone" record only while its `LiveStamp` still matches the layer, the same test the hide button applies; a record restored from disk after the story had left, as found in `urgent-manual.json` this morning, is dropped and logged instead of marking the story on air.

## Version 8.71.11

The manual "shown alone" record is dropped from `Remove-OnAirLayerScenes`, the one door every on-air record removal passes through, so a story that left air by its timer, another operator or the engine no longer reads "on air" with a stop button that can only refuse. Each chat's board message id is persisted in `urgent-manual.json` and restored at startup.

## Version 8.71.10

`Update-UrgentHomeScreens` redraws every chat's board message, with a notice saying what happened and by whom, whenever the urgent template is shown, hidden, exited or ended from outside; it is called from `Send-TemplateAirNotice` ahead of its audience and duplicate gates. Refreshes are edit-only (`-EditOnly` on `Send-UrgentScreen`): a board that cannot be edited is forgotten rather than replaced by an unrequested message.

## Version 8.71.9

The main menu's urgent button is now `urgmenu:open`, which sends a fresh board at the bottom of the chat (`-Fresh` on `Show-UrgentBoardScreen`); sharing `urgentb:open` with the in-screen back buttons had made it edit the old menu message since 8.71.7. The add-story prompt carries a back button and a hint; a run start says which story is up; a hide from the board stops quietly and redraws once with a notice; a story shown alone answers on the board message.

## Version 8.71.8

`Send-PreShowValues` writes the variables to the postbox immediately before SHOW, in the general pipeline and in the board's re-show, under the same `SetValuesAfterShow` setting: a postbox-driven scene initialises from what the postbox holds, so a new urgent flashed the previous story until the post-show write landed a tick later.

## Version 8.71.7

The urgent board works on one message: every urgent callback prefix rides the refresh mark, and a new `Send-UrgentScreen` anchors the board, item and timing screens to a per-chat home message that typed replies come back to; a new message is sent only when the old one cannot be edited, and it becomes the home. Rich sends now record their message id. The end of a run is said on the board rather than as a separate message.

## Version 8.71.6

A story added while the board is on air is appended to the live run (`Add-UrgentRunStep`) as one more moment after the last, under the same ceiling, persisted with the run; a selected-only run keeps its scope. The board says which headline number the story became, or that it waits for the next run. With the newest-first view the run plays in the order the table shows.

## Version 8.71.5

Every line the board re-shows is now also written through the post-show postbox queue, with the on-air record moved to the engine's new item id: the scene honours the postbox rather than SHOW variables, and the postbox is channel-wide state, so exit-mode lines came up with the first line's text. Stop, pause, resume and skip redraw the pressed message with a one-line notice above the board.

## Version 8.71.4

The urgent story's timed button now opens the shared duration picker (a new `urgt` prefix on `Get-DurationKeyboard`) with the story's own gap (its effective hold time in a sequence) starred and added to the presets when absent; the `UrgentManualAutoHideSeconds` setting and its timing-screen button from 8.71.2 are removed; "another duration" takes a typed number through the urgent text completer. The review takes the seconds as a number instead of a switch. The board screen no longer shows the template's 30-minute ceiling as a button or warning: the button only opened the timing screen, where nothing edits it; the ceiling stays a template policy enforced by the tick. The gap buttons are relabelled "auto-hide", which is what the gap is in a sequence, and every line the board re-shows now logs the item id and duration Cinegy made for it, because two runs lost their layer shortly after the third line with nothing in Cinegy's own logs. When the on-air sync finds the board's layer empty mid-run it now re-shows the current line once (`Restore-UrgentBoardLine`) and keeps the run and its record; a second emptying of the same line ends the run as before.

## Version 8.71.3

A story's screen now has two ways on air: the plain button with no timer, as before, and a timed button that passes the board's manual auto-hide (or the bridge's default hide time) into the show; the review carries the chosen duration in its state. The urgent board's manual/sequence choice is keyed by user instead of chat, migrates old chat-keyed files, and logs each change; the state import no longer drops negative (group) chat ids. AGENTS.md documents the fifth registration door for a new setting.

## Version 8.71.2

A story shown alone from the urgent board can now hide itself. A new `UrgentManualAutoHideSeconds` setting (default 0, meaning the hide button only) sits with the board timings in urgent management and is passed to the show, so the existing auto-hide timer and its ceilings apply; the confirmation and the "shown alone" message both state the time.

## Version 8.71.1

Pre-release audit of 8.70.5 through 8.71.0. Three silent failures fixed: a refresh mark left pointing at a table message that had just been replaced by a new one, so the next screen in that chat arrived as a duplicate; the watchdog's external-change log line now quotes Cinegy's Client node and the replacing item, whitespace-collapsed; and the paused-headline and saved-set writers logged nothing on a failed write because their catch blocks guarded a function that returns false instead of throwing.

## Version 8.71.0

Saved ticker sets: a draft can be saved under a name in `logs/news-sets.json` (up to twenty) and loaded back into a draft through the import path, never touching air until published. This completes the ticker/bulletin/boards review begun in 8.70.4.

## Version 8.70.9

The ticker can be published at a set time. The time rides the draft (`PublishAt`), which stays editable until then, and the tick publishes through `Publish-NewsTickerDraft`, the same path as the button - conflict check, audit, sheet mirror, notice. A conflict clears the time and tells the owner; a scheduled draft is exempt from draft expiry.

## Version 8.70.8

The ticker's management screen and the programme board screen are now rich tables with their text kept as fallback; the ticker's shows its first forty in air order. A refused rich edit no longer consumes the refresh mark, so the text fallback still redraws the pressed message. And, merged with 8.70.7 from another session: the watchdog's removal log line now quotes Cinegy's Client node and active item XML.

## Version 8.70.7

Programme boards and the bulletin now review a paste before adding it, as the ticker has since 8.69.8, through one shared review with a parser per kind. The bulletin gains a Paste rows button ("title | story" per line, built-in design only); boards' immediate-add paste path is removed in favour of the review.

## Version 8.70.6

Headlines and bulletin rows can be paused instead of deleted. A paused headline goes to a shelf, `logs/news-paused.json`, that outlives the published draft and comes back through the draft's own block insert. A skipped bulletin row stays in the table marked ⏸ and is left out where every run is built, handing its picture to the next row that inherits.

## Version 8.70.5

Bulletin rows and programme-board values are now cleaned of the invisible characters a paste carries, as the ticker has been since 8.69.8, from one list in a new `BridgeAirText.psm1` that all three modules call; bulletin stories keep their line breaks. The tests for this now compare ordinally: `Should -Be` compares through the culture, which ignores exactly these characters, so the earlier cleaning tests would have passed with the cleaning removed.

## Version 8.70.4

The bulletin screens redraw in place: row moves, deletes, paging, sync and fit-to-loop ride the refresh mark from 8.70.3 instead of sending a new copy. And the bulletin library's pager shared the rows' `mojazpage:` prefix, so its next page opened the selected bulletin; it now has `mojazlib:`.

## Version 8.70.3

Every 🔄 Refresh button redraws the message it is on. Fixed once at the send:
a press whose button reads Refresh marks its message, and the first reply -
text or rich - edits it instead of sending another. The mark is per press and
cleared every tick, notices never take it, and Telegram's "message is not
modified" now counts as redrawn rather than triggering a duplicate.

## Version 8.70.2

The stale on-air alert exempted any graphic whose Cinegy duration had not run
out, and every graphic this station shows is accepted as 86400 s with manual
end - so an urgent stayed up eleven hours with a one-hour alert and not one
notice. A manual-end item the bridge put up is no longer exempt; templates
meant to stay are marked LongRunning. And a programme board's add-row button
takes a paste instead of keeping the first line and dropping the rest.

## Version 8.70.1

The news management screen shows its draft's owner the draft - new headlines
marked against the air, and how many live ones publishing would drop - puts
review-and-publish first, cuts long headlines on the screen, and redraws in
place from refresh and the menu door, as the bulletin and boards screens do.

## Version 8.70.0

Settings are grouped. Every setting belongs to one group of one door, from a
single list the door is read from; a door with several groups opens on them
first, a one-group door on its settings as before. The bulletin and Cinegy
health get doors of their own, and manual quiet moves beside the quiet hours
it overrides. No setting name or stored value changed. Three settings that
had never been assigned a door, and fell silently into Advanced, now have one.

## Version 8.69.10

The template maximum-air editor's custom-amount button always answered
"the buttons have expired": its action was missing from the pattern every
button there is checked against. Typed durations are now read in Arabic
digits too, and only from the prompt that asked, by an administrator.

## Version 8.69.9

The ticker screen's execution-log button always showed an empty log: only
the automatic sheet sync wrote to it, and a station publishing by hand never
did. Every ticker publish - from the draft, a manual sheet pull or the
automatic sync - is now recorded once, from the one function they all pass
through, named for how it was made.

## Version 8.69.8

**Paste several ticker headlines at once.** "Add headline" now takes one or
many, one per line; several get a review (new, already in the draft, too
long, no room) and nothing is added until it is confirmed, in the order
pasted. A paste Telegram splits into several messages joins one batch.
Every entry path now strips what a paste smuggles in - direction marks that
reorder words on air, zero-width characters, soft hyphens, tabs and line
breaks inside a headline - while keeping emoji sequences whole.

## Version 8.69.7

Removal confirmations now expire after two minutes, belong to the requesting operator and reviewed scene, and can be consumed only once. Changed scenes or an unverifiable recorded active item require a fresh review. Account edits in BridgeManager preserve administrator ordering so an implicit owner cannot change just because the account list is sorted; managed permission changes can no longer be saved with a knowingly transient result.

The manager distinguishes unreadable on-air data from a valid empty record, retains the last good rows, and labels stale or missing heartbeats. Usage charts scroll and expose their labels and values to assistive readers, report refresh reads the current error count, and primary buttons meet a 4.5:1 text contrast target in both palettes. The settings footer wraps and stop/save waits no longer block repainting. No new settings are required.

## Version 8.69.6

When the Cinegy side takes a bridge-shown graphic off air, the chats that got
the "on air" notice now get the matching "off air" one, saying it ended from
Cinegy rather than the bridge; before, only the bridge's own hide announced a
take-down. And every personal and administrator notice now leaves a log line,
so "was anyone told?" has an answer.

## Version 8.69.5

The four content screens are back on a row each, at the station's request:
they are the buttons reached for fastest, and a full-width target is easier
to hit. The 📡 feed-state mark from 8.69.4 stays.

## Version 8.69.4

The main menu's 📡 feed watch button now reads 🔴 while the feed is not
arriving and 🖤 while the screen is black, from the same outage ledger the
watch screen reads; a quiet feed gets no mark, since green with the regular
watch off would be unchecked. And the four content screens sit two to a row.

## Version 8.69.3

With nothing on air, the main menu's red "🚨 Hide everything" becomes a plain
"🧹 Clear the layers": the same action, which still clears graphics the bridge
does not know about, without an alarm claiming something is live. And the
timer button no longer counts below zero on a menu drawn earlier.

## Version 8.69.2

Every button back to the menu now carries one label; three screens used the
news screen's own "⬅️ Main menu" and looked like a different destination. And
each administrator-tools page has 🏠 beside its back button, so the menu with
the live controls is one tap away rather than two.

## Version 8.69.1

**The feed watch's Refresh edits its own message** instead of posting a new
copy per press. And a row in `stream-outages.json` whose dates do not parse is
refused when the ledger is read, rather than throwing inside the screen and
taking the whole outage history down with it.

## Version 8.69.0

**🎬 A clip from air**, beside the still on the feed watch. 📸 answers what is
on screen; 🎬 answers what it is doing — a few seconds of the channel output,
sent as video. The stream is copied rather than re-encoded, so it costs the
playout machine nothing, and the clip rides the snapshot machinery rather
than duplicating its in-flight guard, its per-job error file and its switch
to Cinegy's standby input. Measured on a real source: 2.09 MB against
Telegram's 50 MB limit, 1920x1080 with sound, 8.015 seconds.

**📺 Watch the feed inside Telegram.** `docs/watch.html` is a Mini App that
plays the channel's own HLS output, opened from a button and handed the same
link the output monitor already watches. It is one static file with no server
side at all, and it prefers native HLS where the platform has it, falling back
to hls.js where it does not.

Testing it against a live station found a fault worth naming: the stream
server sends `Access-Control-Allow-Origin` twice, which is invalid CORS that
every browser refuses, so iPhone plays and Android and Desktop are blocked.
curl and PowerShell do not enforce CORS and read it as open. The page names
that cause rather than shrugging at "could not play" — and hosting the page on
the stream's own origin sidesteps it entirely, since a same-origin fetch runs
no CORS check at all.

## Version 8.68.0

A new **feed watch** screen under Administration tools: whether the feed is
arriving and since when, the source in use and the cycle behind it, the last
day's outages with their lengths, and a snapshot button. Refresh grabs one
frame to measure — read-only, and nothing is sent to Cinegy.

It is backed by `Modules/BridgeStreamOutages.psm1`, an outage ledger that
survives a restart. The bridge previously had nothing to answer "how long was
the feed gone last night" with: a consecutive counter that the next success
resets, and a six-hour list of failure moments that is pruned, both in memory
alone. The module is pure — no config, no clock, no disk — so its two rules
are tested: opening an outage is idempotent, because the watchdog runs once
per failed capture and a source that is down stays down, and an outage still
open is never trimmed away however old, because that is the row an operator
opens the screen for.

And a fix that had been hiding in plain sight: the operator was never told
their own graphic had left the air. The external-change alert went to
`Send-AdminBroadcast`, so the administrators were told and the one person
mid-task with that graphic was not. They now get their own line, and it is
deliberately not behind the administrator notice setting.

## Version 8.67.0

The translation sweep is finished: every screen the bot draws is bilingual.
The catalogue holds 3023 keys across twenty-five domain files, each with both
languages, and a test requires it of every key. What is still Arabic in
`Parts/` is Arabic on purpose — the words an operator types and the four
expressions that read them, the Arabic machinery the headline checker measures
against, the Arabic manual whose English half is `Parts/Bridge.Help.En.ps1`,
and the release archive, whose English half is now the ten newest releases in
`Get-WhatsNewSectionsEn`.

Two fixes came out of the sweep. Durations were being formatted by a second
counting machine hidden inside `Format-DurationMinutes` that never learned
English, so a relative time stayed Arabic beside numbers that had been
translated; both formatters now call the one counter, and `-BareOne` keeps the
Arabic reading exactly as it did. And a whole-literal substitution turned two
template warnings into a function call shown where the message should be — a
class of mistake that passes every other test, now guarded by a check that
cuts the holes out of every string in `Parts/` and fails on a call left behind.

The layer-removal log also says why now. `Get-TitlerLayerStatus` reads a layer
as off air either because Cinegy reported no active item at all or because the
active item is its own `IsEmpty` filler; both used to be logged as "Cinegy
confirmed hidden", which is the one question that log is asked when a graphic
leaves on its own. It now names which, with the id the bridge expected and the
one the engine returned, and every show records the engine's declared duration
and manual-end flag for the item it just placed.

## Version 8.66.0

**The operator manual now exists in English, chapter for chapter**, in `Parts/Bridge.Help.En.ps1`.

- This is the one surface deliberately **not** in the catalogue, and the file says why: a chapter is forty lines of prose with live settings interpolated mid-sentence, and the number lands in a different clause in English than in Arabic. A `{0}` can move; the clauses around it cannot follow by substitution.
- The duplication is **guarded rather than avoided**. A test requires both languages to define exactly the same chapter keys in the same order, with identical `AdminOnly` flags, a non-empty title and body for each, and **no Arabic left in an English chapter** — which is the failure this shape invites.

**All 208 setting descriptions** joined the labels, so the settings area is complete: doors, summaries, labels and descriptions. One new `Get-SettingDescription` resolver replaced three separate readers of `$script:SettingDisplayMetadata` — three readers of one fact is three places for a translation to be applied twice and forgotten once.

**Operator-facing keyboard screens**: the confirmations (hide, exit, hide-all, send, approve, reject, undo, restore defaults), the layer controls and timer steps, the on-air status lines, the template list, detail and search screens, and the weekday names.

**Still to convert**, rendering Arabic in both modes until then: the administrator screens, the reports, the alert texts, and the screens of the three content systems. None of them render blank or as a bare key.

## Version 8.65.0

**All 208 setting labels now exist in both languages**, along with the eleven doors and their summaries. An English settings screen no longer shows a lone Arabic label in the middle of it.

- The catalogue holds the Arabic beside the English, and **a test requires the catalogue's Arabic to be identical to the label the bridge actually ships** in `$script:SettingNavigationLabels`. Rewording a label in the shipped table without touching the catalogue is the likeliest drift there is - that table is where somebody goes to reword one - and it now fails the gate by name instead of quietly approving a label no operator sees.
- A second test requires every declared setting to have a catalogue entry at all, so a new setting cannot arrive English-only or Arabic-only.
- A third checks that asking for one language does not pin the bridge to it: `Get-SettingNavigationMetadata` returns a copy, and mutating the schema record would have made the first language asked for the last one available.

**Progress: 342 catalogue keys.** Converted: the main menu, the whole settings area including every label, hide-all, permission refusals, and the programme content boards.

## Version 8.64.0

**Fixed: "external change in Cinegy" accused somebody who was never there.** Reported from the field, on layer 7: *"استُبدل خارجيًا · العنصر الحالي: عنصر غير مسمّى · المصدر: مصدر خارجي غير معرّف"* — while the bridge's own log line for that same decision read `Cinegy state sync (watchdog) removed on-air record for layer 7 after Cinegy confirmed hidden`.

- When a graphic ends, Cinegy leaves the spent playlist item **Active on the layer with its Id intact and no name**. `Resolve-BridgeCinegyLayerState` derived "replaced" from `ActualActiveId` being non-empty — which an ended scene satisfies — so an operator whose urgent banner had simply run out was told a stranger had taken the layer.
- **The rule already existed, one branch away.** The discovery path has refused to treat an unnamed or `"Item"`-named entry as a scene for years, with a long comment about the phantom scene that taught it. The removal path asked a different question about the same status. Now both call one `Test-BridgeCinegyNamedScene`, and the decision carries `Replaced` rather than leaving the notice to re-derive it from an id.
- **The notice says what happened:** "لم يعد على الهواء" instead of "استُبدل خارجيًا", plus one line stating that no other item holds the layer and nobody took it. No "source" is named for an empty layer — naming one sent an operator hunting an intruder who was never there.
- **A genuine take-over is unchanged:** a named scene on the layer still reports as a replacement, with its name and its source. Restoring the old derivation turns the two new tests red on the exact reported shape.

## Version 8.63.0

**The main menu and the settings doors now speak both languages.** Every button on the menu - the live rows, the rollback, favourites, the four content systems, the admin row - and the eleven settings doors with their summaries are drawn from the catalogue.

- A test renders the menu in both languages and requires **the same number of buttons**: a translation changes what a control says, never which controls exist. It also fails on any label that is blank or that looks like an untranslated catalogue key.
- **Translation resolves at read time, not at load.** `$script:SettingSchema` and `$script:SettingCategoryDefinitions` are built once when the bridge starts, and the language is changed from a button while it runs - a label baked in at load would stay in whichever language the bridge booted into. `Get-SettingNavigationMetadata` and `Get-SettingCategoryDefinitions` now translate on the way out, returning a copy rather than mutating the schema record, which would pin the bridge to whichever language asked first.
- **`-Fallback`, so several hundred strings can be translated a few at a time.** A setting whose label nobody has translated renders exactly as it always did instead of as a bare key.

**A defect found while building it:** `[string]$Fallback = $null` coerces an unpassed argument to the empty string, so `$null -ne $Fallback` was true even when no fallback was given - and *every* unknown key came back empty rather than as its own name. It now asks `$PSBoundParameters`, with a test for each of the four cases.

**Progress: 134 catalogue keys.** Converted: the main menu, the settings home and its doors, hide-all, permission refusals, and all of the programme content boards. **Roughly 4,200 Arabic lines remain** across the other files - chiefly the release notes, the in-bot manual, and the per-setting labels. They render Arabic in both modes until converted.

## Version 8.62.0

**Fixed: programme content boards failed on the first press.** Reported from the field; the log said `The variable '$script:MojazDesignCache' cannot be retrieved because it has not been set`.

- The cache was created by `if ($null -eq $script:MojazDesignCache) { $script:MojazDesignCache = @{} }` **inside** `Get-MojazDesignFields` — which under `Set-StrictMode -Version Latest` throws on the *read*, before it can assign. The guard was unreachable, so the function could not run at all on a station whose bulletin screens had never been opened. The boards were its first caller and its first casualty. Now declared at load.
- **Why 2078 green tests said nothing.** `Tests/Bridge.TestContext.ps1` dot-sources the bridge inside `BeforeAll`, which leaves `It` blocks in a sibling scope — so every test called the bridge's code *less strictly than production runs it*. `Set-StrictMode -Version Latest` now applies at container level. (It cost zero failures, and it still does not reproduce this particular bug: under Pester the function's `$script:` scope is not the one that trips.)
- **So the guard is structural, and it is red-proofed against the real defect.** A new test asserts that every `$script:` name is declared at load, at column 0 — not created by whichever function happens to be called first. A conditional assignment inside a function is not a declaration; it is a race between the first reader and the first writer. Recreating the original code makes it fail and name `MojazDesignCache`. It also found `BridgeSelfTestFailed`, same shape, not yet bitten.

**English language support: the foundation.** One setting for the whole bridge (**⚙️ الإعدادات → 🌐 English**), applied to everyone immediately, no restart.

- `Modules/BridgeLanguage.psm1` holds both languages side by side, keyed. A test asserts every key carries both, non-empty, with the same `{0}` placeholders in each — a translation that drops the layer number is a silent hole.
- An unknown key renders as the key itself: visible, greppable, impossible to mistake for a sentence. A key with no translation falls back to Arabic rather than blanking a screen. `Get-BridgeTextMisses` reports what was asked for at runtime and not found.
- One choice for the bridge, not one per operator: a gallery reads one language, and per-user would mean the same layer described two ways in the same audit trail.
- **Converted so far:** the settings home screen, hide-all, permission refusals, and all of 🗂 محتوى البرامج. **Everything else still renders Arabic in both modes** — roughly 4,300 lines across thirty files remain. Conversion continues.

**New: [`docs/GUIDE.md`](docs/GUIDE.md)** — a full English operator and administrator guide: install, configure, templates, roles, the four content systems, scheduling, settings, diagnostics, and the house rules for working on the code.

## Version 8.61.0

**A content board is bound to a template you choose, and now the screens say so.** Asked what the feature is built on, the answer was in the code and not on any screen: the board's whole contract is its template — it decides which fields a row has and which layer the row goes out on — and the screens reported "الحقول: 2" without naming them.

- The template picker is now **step 1 of 2** and states what the choice decides, before it is made. The name prompt is step 2 and confirms the chosen template and its field names back, because that is the last screen before the binding is fixed.
- The board header names the template, its layer and **its fields by name**, and says plainly that the template does not change after creation — another programme means another board.
- **The edit-role button now exists.** `EditRole` was stored, defaulted to `all` and honoured by `Test-BoardEditAllowed`, but no screen could set it, so a board created open stayed open forever — and the manual described a control that was not there. New `Set-BoardEditRole` in the domain, and a cycling button (الجميع → المشرفون → المالك) that shows the current role on its face and writes the change to the audit trail.
- The empty-state screen explains the two steps rather than only reporting that there are no boards.

## Version 8.60.0

**The urgent board and the programme boards each have their own settings door.** Both were born out of the news ticker and were filed with it, so 📰 شريط الأخبار had grown to carry three unrelated systems and thirty-four settings. Nobody looking for the urgent board's interval opens a door named after the ticker — which is exactly how `UrgentExitGapSeconds` stayed unfound until 8.57.0 moved its button, and the underlying filing was never corrected.

- New categories 🚨 جدول العواجل (eleven settings) and 🗂 محتوى البرامج (three). The news door keeps the ticker, its file, its limits and the Google Sheets link — nothing else.
- Eleven doors now, and the manual counts them rather than a developer doing it by hand: `Bridge.Help.Tests.ps1` asserts the settings chapter names every category the code defines, which is how the ninth door came to be missing from a list that said "eight".
- No setting changed, no value changed, no callback changed. `Get-SettingNavigationMetadata` reports the new category and every setting is still reachable from exactly one door — a test that has held since Version 6 and still does.

## Version 8.59.0

**Hide-all now honours per-layer protection for an ordinary operator, and the repository is fit for GitHub.**

- `Invoke-HideAllLayers` passed `-System` for every caller, so the one control an operator reaches in a panic was also the only one that skipped the owner/admin question `Test-TemplateAccess` asks. A graphic the ordinary hide button had just refused came off air through the emergency button. An operator now clears what they may and is **told which layers were refused and why** — kept separate from "فشلت", because a refusal and a Cinegy timeout are not the same news and only one of them is worth retrying. An **administrator (and the owner, who inherits the role) still clears everything — logo, ticker, any protected or long-running template**: that is what the button is for, and an emergency a protection rule can veto is not an emergency control.
- The README carried 3,700 lines of release history above its own documentation. That history moved to [`docs/RELEASES.md`](docs/RELEASES.md) unchanged; the README now opens with the current release and reaches "How it works" in 35 lines.
- New `.gitattributes`. The index was already LF throughout, so nothing renormalised — but every `git add` on a Windows workstation printed a CRLF warning, and a Linux clone could end up with a mixed-ending tree.
- New `LICENSE` (MIT), `SECURITY.md` (private reporting, and what is in scope — the Cinegy control port's lack of authentication is Cinegy's surface, not a defect here), `.github/dependabot.yml` for the workflow's actions, and a CI badge.
- Nothing local was touched: `config.json`, `templates.json`, `logs/`, `dist/` and `artifacts/` were already ignored and remain on disk exactly as the running bridge left them.

## Version 8.58.0

**محتوى البرامج: a prepared table of texts per programme template.** The urgent board and the mojaz each solve one station-wide job and are shaped around it. Programme banners are a different job with a different division of labour: a producer writes the episode's texts in advance, and the operator on air only chooses which line goes up and when. There is no fixed number of these — the station cuts new programme scenes as it commissions new programmes — so this is a general mechanism rather than a fourth hard-coded board.

- One door: 🗂 محتوى البرامج in the main menu. An admin creates a board, names it ("بنر برنامج الاقتصاد"), and binds it to a template.
- **The scene declares the fields.** `Get-BoardTextFields` filters `Get-MojazDesignFields` to text kinds; nothing invents a field name, and a template that declares none is shown in the picker as ineligible with the reason, rather than offered and then failing.
- Entry both ways: row by row in the bot, or one pasted block — one line per row, fields separated by `|`. Short lines fill their tail fields; over-long ones are refused **by line number with the reason**, because "23 rows added" with no mention of the seven skipped is how an operator stops believing a screen.
- Rows reorder, disable without deleting (ten prepared, six needed today), and delete. ▶️ shows through `Invoke-ShowTemplateResult`, so the audit trail, the layer protection and the on-air identity are the ones already in place — a second path to air would be a second set of bugs.
- Per-board edit role: all / admin / owner. Default `all`, because a table nobody may fill is dead on delivery.
- **A field the scene no longer declares is not sent and not destroyed.** Re-cutting a scene in Titler must not silently delete a producer's text; `Get-BoardOrphanFields` names it on the screen instead.
- Text only, deliberately. Images are a different problem (upload, storage, lifetime) and are not in scope here.
- New: `Modules/BridgeContentBoards.psm1` (pure domain, no I/O) and `Parts/Bridge.Boards.ps1` (storage, screens, air). Boards live one file per board under `logs/boards/`, so the directory *is* the index — no index file to fall out of step with it.

## Release history

Every earlier release, newest first, is in
[`docs/RELEASES.md`](docs/RELEASES.md). The maintainer-facing changelog —
what changed in the code and why — is [`CHANGELOG.md`](CHANGELOG.md).

## How it works

```
Telegram operator  →  Telegram Bot API (getUpdates long-poll)
                            ↓
                   TelegramBridge.ps1 (PowerShell 7, runs on/near Air Pro)
                            ↓
                   Modules/CinegyAirTitler.psm1
                            ↓
      HTTP POST  http://<air-host>:<5521+channel>/video/command   (SHOW/HIDE/EXIT)
      HTTP POST  http://<air-host>:<5521+channel>/postbox         (live SetValue)
                            ↓
                     Cinegy Air Pro engine → on-air graphics
```

No inbound port is opened on the playout machine — the bridge only makes
outbound calls to `api.telegram.org` (long polling) and to the local/LAN Air
Pro engine. Run it on the Air Pro box itself, or on any Windows/PowerShell 7
host that can reach the engine's control port.

## What's included

| File | Purpose |
|---|---|
| `Modules/` | Reusable Cinegy, security, settings, and validated-storage PowerShell modules. |
| `TelegramBridge.ps1` | The bot itself — polling loop, button dispatch, authorization, async ffmpeg jobs, watchdog, logging. |
| `config.example.json` | Bot token, whitelists, Air server address/channel, `LiveStream` and `Settings` blocks. Copy to `config.json` and edit. |
| `templates.example.json` | Named title templates (friendly key → `.cintitle` path, GFX layer, field list, optional `order` and `presets`). Copy to `templates.json` and edit. |
| `scripts/Install-BridgeTask.ps1` / `scripts/Uninstall-BridgeTask.ps1` | Registers/removes a Windows Scheduled Task so the bridge auto-starts at boot and auto-restarts on crash — see "Make it run like a service" below. |
| `scripts/Install-BridgeService-NSSM.ps1` / `scripts/Uninstall-BridgeService-NSSM.ps1` | Alternative to the above: registers/removes a real Windows Service via [NSSM](https://nssm.cc/), with its own stdout/stderr logs. |
| `Manager/BridgeManager/` / `scripts/Build-BridgeManager.ps1` | A third alternative: a WinForms `BridgeManager.exe` with Start/Stop/Restart, a live log view, and a settings editor — for running the bridge without installing a service or opening PowerShell. See "A desktop manager app (BridgeManager.exe)" below. |
| `Run-Checks.ps1` | Required-file and JSON validation + syntax check + PSScriptAnalyzer + Pester in one command. Run it after every change; it touches nothing live. |
| `Tests\` | Pester suites, one file per subject (`Bridge.Templates`, `Bridge.OnAir`, `Bridge.Admin`, `Bridge.Cinegy`, `Bridge.NewsScreens`, `Bridge.SettingsScreens`, `Bridge.Users`, `Bridge.Schedule`, plus `Bridge.Tests.ps1` for the pure helpers). The shared bridge load lives in `Tests\Bridge.TestContext.ps1` and is dot-sourced by each of them. |
| `docs/archive/` | Archived technical reviews and historical implementation logs retained for traceability. |

## Setup

### 1. Prerequisites

- PowerShell 7.x on the machine that will run the bridge (matches the
  version the Cinegy repo's scripts are written for).
- Network line-of-sight from that machine to the Air Pro engine's control
  port (`5521 + channel number`, e.g. `5521` for channel 0).
- A Telegram bot token: message **@BotFather** on Telegram, run `/newbot`,
  follow the prompts, copy the token it gives you.
- The chat ID(s) that should be allowed to operate the bot: message your new
  bot once from each Telegram account/group you want to authorize, then hit
  `https://api.telegram.org/bot<token>/getUpdates` in a browser and read
  `message.chat.id` from the JSON. (Simplest one-time check — no code
  needed.)

### 2. Configure

```powershell
Copy-Item config.example.json config.json
Copy-Item templates.example.json templates.json
```

Edit `config.json`:

```json
{
  "BotToken": "<token from BotFather>",
  "AllowedChatIds": [111111111, 222222222],
  "AdminChatIds": [111111111],
  "AirServerAddress": "127.0.0.1",
  "AirChannelNumber": 0,
  "TemplateRegistryPath": ".\\templates.json",
  "LogPath": ".\\logs\\bridge.log",
  "PollTimeoutSeconds": 30
}
```

- `AllowedChatIds` — anyone not on this list gets a polite refusal and the
  attempt is logged. Keep this list tight; anyone on it can put graphics on
  air.
- `AdminChatIds` — subset of the above allowed to use the Settings screen,
  the live relay controls, the audit log, and `/أمر` (the raw Device/Cmd
  escape hatch).
- `AllowedUserIds` / `AdminUserIds` — the same two lists expressed as
  Telegram **user** ids rather than chat ids. In a private chat the two are
  identical, so an existing config keeps working untouched. They matter in
  **groups**, where the chat id belongs to the group and the user id to the
  person: with `Settings.RequireUserLevelAuth` on (the default) only people
  on the user lists may operate the bot there, so adding a group to
  `AllowedChatIds` no longer implicitly authorizes every current and future
  member of it.
- `AirServerAddress` / `AirChannelNumber` — the Air Pro engine's host and
  channel/instance number.
- `Settings` — every runtime option, all editable live from the bot's
  ⚙️ Settings screen. Missing keys are auto-filled with their defaults on
  first run. See `docs/archive/TASKS.md` for the historical settings rationale.

All of these are lists, so any number of Telegram accounts can control the
bot.

#### Adding operators without editing the file

You don't have to hand-edit `config.json` for every new operator. When
someone who isn't authorized messages the bot or taps a button, the bot
sends every admin a notification with their name, chat id and user id, plus
**✅ موافقة** / **❌ رفض** (Approve / Reject) buttons. Tapping **موافقة**
adds them to both `AllowedChatIds` and `AllowedUserIds` right away — no
restart, no manual editing — and the new operator gets a message saying
they're in. Admins can also check **👤 طلبات الوصول** in the main menu at
any time to see who's waiting.

The queue is capped at `MaxPendingApprovals` and requests expire after
`PendingApprovalExpiryHours`, so a bot whose link leaks can't be used to
flood the admins. Self-service requests can be switched off entirely with
`Settings.EnableSelfServiceRequests`.

Edit `templates.json` — one entry per title template you want operators to
be able to trigger by name, e.g.:

```json
{
  "lower3rd": {
    "description": "Standard lower-third: headline + supporting line",
    "path": "C:\\Cinegy\\Titler\\Scenes\\Lower3rd.cintitle",
    "layer": 5,
    "order": 10,
    "fields": ["TopText.Text", "BottomText.Text"],
    "presets": [
      { "name": "ترحيب", "values": ["أهلاً بكم", "نتابع معكم البث المباشر"] }
    ]
  }
}
```

- `path` and `layer` are **required**; a template missing either is skipped
  with a warning (shown in ℹ️ الحالة and logged) rather than crashing the bot.
- `fields` must list the template's variable names in the order operators
  will supply values in chat. Field names come from the `.cintitle` scene
  itself — open it in Cinegy Titler to check exact names, or use
  `Titler/AutoVariableReader.ps1` from the Cinegy repo as a reference for
  reading them programmatically.
- A `fields` entry may be a plain variable name, **or** an object carrying a
  human label, an optional character limit, and `required: true` when the
  operator must not leave it empty or use the skip button. Use
  `sensitive: true` to prevent a field's values from entering recent-value
  history:
  ```json
  "maxLength": 120,
  "fields": [ { "name": "Ajel.center", "label": "نص الخبر العاجل", "maxLength": 80, "required": true, "sensitive": false } ]
  ```
  Both forms can be mixed freely; plain strings keep working unchanged.
- **Character limits** resolve in this order: the field's own `maxLength` →
  the template's `maxLength` → the global `Settings.MaxFieldLength` (200 by
  default, editable from ⚙️ الإعدادات). The applicable limit is shown in the
  prompt *before* the operator types, and text that exceeds it is rejected
  with the flow left open so they can simply retype. This matters because a
  headline strap and a scrolling ticker have very different usable lengths —
  one global number can only ever be a floor.
- `order` (optional) fixes the button position in the menu. Templates sort by
  `order`, then by name, so buttons never move around between renders.
- `presets` (optional) are saved sets of field values. Each becomes a
  ⚡ one-tap button under its template — handy for phrases you send often.

`templates.json` is re-read automatically whenever the file changes, so
adding a template or preset takes effect without restarting the bridge.

**Do not commit `config.json` to source control** — it holds your bot
token. `config.example.json` is the template to share instead, and the
included `.gitignore` already excludes `config.json` and `logs/`.

> ⚠️ **Rotate the bot token.** The token currently in `config.json` was
> shared in plain chat, so treat it as compromised: anyone holding it can
> impersonate the bot completely, read every message sent to it, and pose as
> the bot to your admins. Message **@BotFather** → `/revoke` → `/token`, put
> the new token in `config.json`, and restart the service. This is the one
> item from the review that can't be automated.

### 3. Check, then run

Before starting a new build — especially on the playout machine — run the
checks. They're static and offline: no Telegram, no Air Pro, no config writes.

```powershell
cd CinegyTelegramBridge
.\Run-Checks.ps1
```

Then start it:

```powershell
pwsh -File .\TelegramBridge.ps1 -ConfigPath .\config.json
```

> In a lab or on a dedicated non-production Cinegy layer, follow the checks with
> a quick Telegram smoke test: `/بدء` → a template with required fields → review
> → confirm → hide the layer → 🚨 إخفاء الكل → confirm. If the only available
> system is a live working environment, do **not** send test SHOW/HIDE/EXIT
> commands merely to satisfy a release checklist. Record the operational waiver,
> keep a rollback copy, and use the readiness and automated checks instead.

Leave it running — it long-polls Telegram in a loop. Good for a first test;
for anything beyond that, install it as a persistent background task (next
section) so it survives reboots and restarts itself if it ever crashes.

Only one bridge may run at a time: a second instance would compete for
`getUpdates` and make Telegram return 409 Conflict, so startup takes a
global mutex and any extra instance exits immediately with a line in the
log. If Windows cannot create or acquire that mutex, the default is tolerant:
the bridge logs a warning and continues. Add `-RequireSingleInstance` when a
deployment must refuse startup unless the lock is enforceable. **Stop the
service before running manually.** (`-AllowMultipleInstances` overrides this
if you ever genuinely need two, e.g. two different bots.)

### 4. Make it run like a service (auto-start, auto-restart)

`scripts/Install-BridgeTask.ps1` registers the bridge as a Windows **Scheduled
Task** — starts at boot, runs as `SYSTEM` (no one needs to be logged in),
restarts automatically if it crashes. No third-party tool required.

```powershell
cd 'D:\cingy cg\CinegyTelegramBridge'
# Right-click PowerShell -> "Run as Administrator" first, then:
.\scripts\Install-BridgeTask.ps1
```

It'll ask if you want to start it immediately. Useful commands afterward:

```powershell
Start-ScheduledTask -TaskName 'CinegyTelegramBridge'      # start now
Stop-ScheduledTask  -TaskName 'CinegyTelegramBridge'      # stop
Get-ScheduledTask   -TaskName 'CinegyTelegramBridge' | Get-ScheduledTaskInfo   # status / last run
Get-Content .\logs\bridge.log -Wait -Tail 20              # tail the log live
```

To remove it: `.\scripts\Uninstall-BridgeTask.ps1` (also as Administrator).

#### Alternative: a real Windows Service via NSSM

If you'd rather have an actual service entry in `services.msc` — with its
own stdout/stderr logs and more fine-grained restart control — use
[NSSM](https://nssm.cc/) (the Non-Sucking Service Manager) instead of the
Scheduled Task above. `scripts/Install-BridgeService-NSSM.ps1` automates this too:

```powershell
cd 'D:\cingy cg\CinegyTelegramBridge'
# Right-click PowerShell -> "Run as Administrator" first, then:
.\scripts\Install-BridgeService-NSSM.ps1
```

NSSM itself is a small third-party `.exe`, not part of Windows, so the
script looks for it first (on `PATH`, next to itself, common install
folders) and, if it can't find it, prints exactly how to get it instead of
downloading anything on your behalf:

```powershell
winget install -e --id NSSM.NSSM
# or: choco install nssm -y
# or manually: download from https://nssm.cc/download, unzip, and copy
#   win64\nssm.exe into this folder (or anywhere on PATH), then re-run
```

Once installed, manage it like any Windows service:

```powershell
Start-Service 'CinegyTelegramBridge'
Stop-Service  'CinegyTelegramBridge'
Get-Service   'CinegyTelegramBridge'          # or open services.msc
```

It logs the bridge's own output to `logs\bridge.log` as usual, plus raw
process stdout/stderr to `logs\service-stdout.log` / `logs\service-stderr.log`
(auto-rotated by NSSM). To remove it: `.\scripts\Uninstall-BridgeService-NSSM.ps1`
(also as Administrator).

Only run **one** of the two options (Scheduled Task *or* NSSM service) at a
time — running both would start two competing instances of the bridge
polling the same bot token.

#### Alternative: a desktop manager app (BridgeManager.exe)

If you'd rather not install a service or open PowerShell at all, build the
included WinForms supervisor once (requires the
[.NET 9 SDK](https://dotnet.microsoft.com/download) on the build machine
only — the published exe is self-contained and needs nothing installed to
run it):

```powershell
.\scripts\Build-BridgeManager.ps1
```

This produces `dist\BridgeManager\BridgeManager.exe`. Run it, point it at
`TelegramBridge.ps1` the first time it asks, and it gives you:

- **Start / Stop / Restart** buttons, plus a tray icon so it keeps
  supervising while minimized.
- **Auto-restart on crash** (checkbox, on by default) — belt-and-suspenders
  if you're not also running it as a service/task. A crash-loop breaker stops
  after 5 restarts that each died within seconds, so a bad token or an
  unreachable engine surfaces instead of hammering Telegram forever.
- **🩺 Hang detection** (checkbox, on by default). A stuck bridge keeps its
  process alive, so watching for exit is not enough. The bridge stamps
  `logs\bridge.liveness` after every poll loop and the manager restarts it if
  that stamp goes stale — 5 minutes by default, changed with
  `HangWatchdogMinutes` in `BridgeManager.settings.json`. It deliberately does
  *not* infer a hang from log silence: a healthy bridge is routinely silent for
  10+ hours overnight. Against an older bridge that publishes no stamp, the
  watchdog says so once and stays out of the way.
- **🔁 Start with Windows** (per-user Run key, no admin rights). The manager
  comes back straight into the tray and starts the bridge with it, so a power
  cut or a Windows update does not leave the bridge stopped until somebody
  notices.
- A **live view of everything the bridge prints** (the same lines that go to
  `logs\bridge.log`), with errors and warnings coloured, a filter box and an
  "errors and warnings only" toggle (Ctrl+F).
- An **⚙ الإعدادات** button to edit the bot token, Air Pro engine
  address/channel, and the chat/user id whitelists — the only `config.json`
  fields *not* already editable live from the bot's own in-chat Settings
  screen. The token is masked; where DPAPI protection is on it is not editable
  here at all (use `scripts\Protect-BridgeSecrets.ps1`). Because the bridge
  owns the four id lists while it runs, editing one of them offers a restart —
  without it the bridge's next save would quietly put its own copy back.
- Its own log of what the *manager* did, in `logs\manager.log`, so "why did it
  restart at 3am" is answerable after the on-screen scrollback is gone.

Do not run this alongside the Scheduled Task or NSSM service — pick one
supervisor, not two. Only one manager runs at a time, machine-wide: a second
launch (including from another Windows session) points at the one already
running rather than starting a rival supervisor.

## Chat controls: buttons, not typed commands (Arabic, primary)

Operators drive the bot entirely with Telegram inline keyboard buttons — no
command syntax to remember. Send `/بدء` (or `/start`) once to open the main
menu:

```
📋 القوالب            ℹ️ الحالة
⭐ عاجل   ⭐ logo                      ← أكثر القوالب استخدامًا
🙈 اخفاء طبقة          🚪 خروج من المشهد
🚨 إخفاء الكل          🔁 إعادة الأخير
✏️ تحديث نص           ⏱ عرض مؤقّت
📅 الجدولة
📸 صورة من البث        ❓ مساعدة
⚙️ الإعدادات           👤 طلبات الوصول    ← مشرفون فقط
⚡ إدارة النصوص الجاهزة                    ← مشرفون فقط
▶️ بدء البث            🔗 رابط البث       ← مشرفون فقط
📜 السجل              🛠 أمر خام         ← مشرفون فقط
```

**For every operator**

- **📋 القوالب** → lists every template from `templates.json` as a button.
  The bot collects editable fields one message at a time, then always shows a
  final review before Cinegy receives `SHOW`; templates without fields and
  preset buttons follow the same review gate. Previous/edit/preview/cancel
  controls preserve the draft while navigating.
- **⭐ المفضلة** → every operator edits an independent list from
  **إدارة المفضلة**. Selections live in `logs/favorites.json`; usage-ranked
  templates remain the fallback until the user makes a selection.
- Administrators set an operator Alias with `/alias USER_ID الاسم` and remove
  it with `/alias USER_ID -`. Aliases are stored in `logs/user-aliases.json`.
- **🙈 اخفاء طبقة** / **🚪 خروج من المشهد** → shows a button per known GFX
  layer (derived from the layers used in `templates.json`) — tap one to
  hide that layer / exit its scene, no need to type a layer number.
- **🚨 إخفاء الكل** → emergency button: shows the administrator-selected
  layers and requires a second confirmation before hiding only those layers
  and cancelling pending timers.
- **🔴 على الهواء** → a row appears at the top of the menu with one button per
  layer the bridge believes is currently live, labelled with the template
  name; tapping it hides that layer. The same information (with how long it
  has been up) appears in ℹ️ الحالة, and the confirmation you get after
  putting something on air carries its own **🙈 إخفاء هذا (طبقة N)** button —
  so taking a mistake off air is always one tap, never a menu hunt.
  The quick-action row reflects what this bot put on air. The full `ℹ️ الحالة`
  screen additionally queries Cinegy itself, so an active item started outside
  the bot appears as **خارجي**; a failed query appears as **غير معروف**, never
  as hidden.
- **🔁 تكرار مع تعديل** → opens the last values as a new editable draft.
- **📅 الجدولة** → creates reviewed one-time/daily/weekly events and lists or
  cancels upcoming events. Persistent execution keys prevent replay after a
  restart at the critical moment. The event keeps its captured values, but the
  template key is resolved again at execution time so edits, removals, and
  safety policies are respected after a restart.
- **✏️ تحديث نص** → pick a template (used only as a reference for its field
  names), then pick the field, then send the new text — pushed live via
  `/postbox` without re-showing the template.
- **⏱ عرض مؤقّت** → same as القوالب, but you pick how long it stays up: after
  choosing the template a duration picker appears (⭐ marks the default), with
  **⌨️ مدة أخرى** for any other value in seconds. The bot confirms when the
  auto-hide fires, and warns you if it failed so you can hide it manually.
  The auto-hide deadline is stored in `logs/autohide.json`, so a bridge restart
  restores the remaining timer. Before hiding, the bridge confirms that the
  same tracked scene is still on the layer; if Cinegy or an operator replaced
  it, the old timer is discarded instead of hiding the replacement.
  Some Cinegy installations replace the client `SHOW` event id with an engine
  active id for the same scene. The bridge resolves that identity synchronously
  inside `SHOW` using an exact template-name match, before arming the timer.
  A missing or ambiguous identity leaves no destructive timer behind; every
  later id change is treated as a replacement for safety.
  - The quick-pick buttons come from `AutoHidePresetSeconds`
    (`5,10,15,30,60,120`) and the pre-selected one from
    `AutoHideDefaultSeconds` — both editable in ⚙️ الإعدادات.
  - A timer can also be attached to something **already on air**: every live
    layer in the 🔴 row (and the confirmation after a show) carries an
    **⏱ مؤقت** button. Setting a new timer on a layer replaces any existing
     one rather than stacking, so a layer can never be hidden twice.
- **🔔 تنبيه الظهور** → in **📚 القوالب والإعدادات**, the administrator or
  owner opens a template and selects a number of minutes from 0 to 1440.
  `0` disables it. When that template is shown—manually or by its scheduled
  event—the bridge stores the deadline in `logs/template-reminders.json` and
  later messages the same operator directly—even when the template was launched
  from a group—only if the exact scene remains on air.
  The message includes **✅ تمت المعالجة**. If that operator does not press it,
  one follow-up is sent after `TemplateReminderFollowUpMinutes` (default 5;
  `0` disables the follow-up). The pending acknowledgement survives restart.
  Replacing or hiding the scene silently cancels its reminder. Templates marked
  `longRunning: true` (such as a logo or ticker working 24/7) are deliberately
  excluded from this feature.
- **👥 نشاط المستخدمين** → administrator tools classify each authorized user
  as recently active, idle, or unknown from the last interaction cached by the
  bot. `UserActivityRecentMinutes` controls the recent window (default 5).
  This is deliberately labelled approximate: Telegram bots do not receive a
  real-time online/offline presence signal.
- **📸 صورة من البث** → grabs a single frame from `LiveStream.SourceUrl` via
  ffmpeg and sends it back as a photo. It runs **asynchronously**, so it
  never delays anyone else's command; repeat taps within
  `SnapshotCooldownSeconds` return the last frame instead of re-running
  ffmpeg. Each photo caption names the actual source used: **البث الأساسي**
  or **بث Cinegy الاحتياطي**; the retained cooldown frame keeps its own source
  label. Works independently of the RTMP relay below — no Video Chat or
  `RtmpDestination` needed. If ffmpeg fails, the reply includes ffmpeg's own
  error line, not just an exit code. Snapshot files are disposable and clean
  themselves up: the previous frame is deleted on each success, failed or
  timed-out captures delete their own output, and a sweep every few minutes
  (plus one at startup) removes anything older than
  `SnapshotRetentionMinutes` that a hard kill may have orphaned.
- **ℹ️ الحالة** → a lightweight report for every authorized user: Air
  host/channel, template count, and the bridge-tracked on-air summary.

**Admins only**

- **⚙️ الإعدادات** → eight Arabic sections: security, on-air operation,
  templates/layers, news, scheduling, monitoring, storage, and advanced.
  Each page contains at most eight settings. Booleans toggle in place with
  ✅/❌; numbers open a "send me the new value" prompt. Every change is saved
  to `config.json` immediately and recorded in the audit trail, and
  **♻️ استعادة الافتراضي** resets everything. Full option table in
  `docs/archive/TASKS.md`. **🚨 طبقات إخفاء الكل** opens a checkbox panel: select exactly
  the layers the emergency action may hide, or restore the default of all
  configured layers.
- Settings now show their real units and Arabic purpose, for example seconds,
  minutes, files, characters, and megabytes, while retaining the technical
  key for support.
- Full-row values are bounded to 64 visible characters so long paths and lists
  remain readable and safe inside Telegram inline buttons.
- **🏷️ أسماء الطبقات** lets an administrator choose a layer and enter one
  operational label at a time. The bot stores the format internally, so the
  administrator never has to type a compound value such as `7=عاجل`. The label
  and layer number are shown together in status, layer actions, emergency
  confirmation, and alerts.
- **📚 القوالب والإعدادات** → administrators can always read every parsed
  template definition. `EnableFullTemplateManagement` is off by default and
  protected; once deliberately enabled, it permits reviewed creation, editing,
  and deletion of template definitions. Every successful change is validated,
  atomically saved, and backed up. Template keys cannot be renamed, and an
  on-air or scheduled template cannot be deleted.
- **📊 الحالة الكاملة** → administrator-only layer dashboard, service health,
  telemetry, and operational details.
- **👤 طلبات الوصول** → anyone who messaged the bot but isn't authorized yet,
  each with Approve/Reject buttons. The label carries a live count, e.g.
  `👤 طلبات الوصول (2)`.
- **Automatic Cinegy alerts** → external replacement/hide events and telemetry
  health transitions are sent only to admins. The defaults are controlled by
  `CinegyStateCheckSeconds`, `CinegyHealthCheckSeconds`,
  `CinegyMonitorTimeoutSeconds`, `NotifyAdminsOnExternalChange`, and
  `NotifyAdminsOnCinegyHealth`. Repeated unhealthy samples are deduplicated;
  recovery produces one green notice.
  External-change alerts include the bridge template, layer, original show
  details, current Cinegy item, Air server/channel, and Cinegy client identity
  when the API supplies one. The API does not provide an external program or
  source IP, so the alert explicitly marks that source as unknown when absent.
- **▶️/⏹ البث** and **🔗 رابط البث** → live relay controls, see the next
  section.
- **📜 السجل** → the last 20 on-air actions with who did what and when,
  without opening `bridge.log`.
- **🛠 أمر خام** → still requires typing `/أمر Device Cmd [Op1]` since
  Device/Cmd values are arbitrary (see "Extending" below); everything else
  needs no typing at all.

Every bot reply carries the main menu keyboard again, so operators can keep
tapping through a full session without ever typing.

Show drafts are written atomically to `logs/drafts.json` and restored after a
restart, but still expire after `PendingStateTimeoutMinutes`. This prevents a
stray message sent much later from becoming an unintended on-air value.

### If you get lost: three ways back

The inline keyboard is attached to a specific message, so it scrolls away —
and a brand-new chat, a cleared history, or a half-finished field prompt can
all leave an operator with nothing obvious to tap. There are three
independent escape hatches:

1. **🏠 القائمة / 🆘 مساعدة** — a keyboard bar pinned permanently below the
   input box. Tapping 🏠 cancels whatever was in progress and reopens the
   main menu; it is checked *before* pending field input, so it works even
   mid-flow. Disable with `EnablePersistentMenuButton` if you'd rather not
   have the bar.
2. **The ☰ Menu button** next to the message box, populated automatically at
   startup, listing every command with an Arabic description.
3. **`/بدء`, `/قائمة`, or `/الغاء`** typed manually. `/الغاء` specifically
   cancels any pending operation.

> Telegram only accepts lowercase Latin letters, digits and `_` for the
> commands shown in the ☰ menu, so the entries registered there are the
> English aliases (`/start`, `/menu`, `/cancel`, …) — each with an Arabic
> description, which is what operators actually read. The Arabic commands
> keep working when typed.

Typed slash commands still work, kept for compatibility and scripting, but
buttons are the primary way to operate the bot:

| عربي | English alias |
|---|---|
| `/بدء` `/قائمة` `/الغاء` | `/start` `/menu` `/cancel` |
| `/مساعدة` `/قوالب` `/عرض` | `/help` `/templates` `/show` |
| `/اخفاء` `/اخفاءالكل` `/خروج` | `/hide` `/hideall` `/exit` |
| `/تحديث` `/حالة` `/صورة` | `/set` `/status` `/snapshot` |
| `/عملياتي` | `/myoperations` `/myops` |
| `/سجل` `/اعدادات` `/أمر` | `/audit` `/settings` `/cmd` |
| `/تشخيص` `/حزمةتشخيص` | `/diagnostics` `/diagbundle` |

## Watching the live air output in Telegram

The Telegram **Bot API has no method to push continuous video** to a chat —
a bot can send a photo or a video *file*, but not a live feed. The actual
mechanism for real continuous live video inside Telegram is a **Group or
Channel Video Chat with RTMP ingestion**: you start a Video Chat, Telegram
gives you an `rtmp://` server URL + stream key, and anything you push to
that URL with standard streaming tools (ffmpeg, OBS, etc.) plays live for
everyone in the chat — natively, no separate app needed to watch.

This bridge automates the *pushing* side: it runs `ffmpeg` in the
background to relay your existing air output (m3u8/HLS, SRT, or NDI) into
that Telegram RTMP endpoint, controlled by two admin-only buttons in the
main menu.

### One-time setup

1. **Install ffmpeg** on the machine running the bridge, if it isn't
   already: `winget install ffmpeg` (or download from
   [ffmpeg.org](https://ffmpeg.org/download.html) and add it to `PATH`).
   NDI as a source needs an NDI-enabled ffmpeg build (the NDI SDK ships
   one) — if you have m3u8 or SRT available instead, prefer those, since
   stock ffmpeg handles them natively with no extra build.
2. **Set the source** in `config.json`'s `LiveStream` block:
   ```json
    "LiveStream": {
      "SourceType": "m3u8",
      "SourceUrl": "https://your-source/stream.m3u8",
      "BackupSourceType": "srt",
      "BackupSourceUrl": "srt://127.0.0.1:5421",
      "RtmpDestination": "",
     "VideoBitrateKbps": 2500,
     "CopyCodec": false
   }
   ```
   - `SourceType`: `m3u8` (HLS), `srt`, or `ndi`.
    - `SourceUrl`: the HLS URL, `srt://host:port?...` URL, or NDI source
      name, matching `SourceType`.
     - `BackupSourceType` / `BackupSourceUrl`: optional standby input. The first
       failed primary probe switches snapshots and the Telegram relay to it; the
       bridge returns to the primary after a successful primary capture. For Cinegy Playout instance
      `N` on the same machine, use `srt://127.0.0.1:<5421+N>`.
   - `VideoBitrateKbps`: target bitrate when re-encoding (default 2500).
   - `CopyCodec`: set to `true` to pass the stream through with `-c copy`
     (no re-encoding — much lighter on CPU) *if* your source is already
     H.264/AAC-compatible with FLV/RTMP; leave `false` to always
     transcode, which is safer if you're not sure.
3. **Create (or reuse) a private Telegram group or channel** for whoever
   should watch — this is just a normal Telegram group, unrelated to the
   bot's `AllowedChatIds`.
4. **Start a Video Chat** in that group (📹 icon / group menu), then open
   its streaming settings ("Start with another app" / "إعدادات خدمة البث")
   to get the RTMP **server URL** and **stream key**. Combine them into one
   full URL, e.g. `rtmp://dc4-1.rtmp.t.me/s/<your-key>`.
5. In the bot, open the main menu (admin account) and tap **🔗 رابط البث**,
   then paste that full RTMP URL. It's saved straight into `config.json`.

### Day to day

- **▶️ بدء البث** — starts the ffmpeg relay in the background and returns
  immediately; a moment later the bot confirms "البث يعمل الآن", or reports
  the exit code if ffmpeg died on startup (logs in `logs\relay-stdout.log` /
  `logs\relay-stderr.log`).
- **⏹ إيقاف البث** — stops it.
- **ℹ️ الحالة** shows whether the relay is running, restarting, or stopped.
- Whoever's in the Telegram group just opens its Video Chat to watch live —
  no bot interaction needed on their end.

**The relay is watchdogged.** Every `RelayWatchdogSeconds` the bridge checks
that ffmpeg is still alive. If it died on its own — a dropped source, a
network blip — it is restarted automatically (up to `RelayMaxRestarts`) and
the admins are notified; previously the stream would just go quiet with
nobody noticing. The watchdog distinguishes a crash from a deliberate stop,
so pressing ⏹ keeps it stopped. Both behaviours are configurable
(`RelayAutoRestart`, `NotifyAdminsOnRelayFailure`).

Two things worth knowing: Telegram issues a **new stream key each time a
Video Chat session (re)starts**, so you'll need to repeat step 4-5 above
whenever you start a fresh Video Chat. And if the bridge process itself is
killed forcefully (not stopped via the button) while relaying, ffmpeg can
be left running as an orphan process — the bot tracks it via
`logs\relay.pid` and will pick it back up (and let you stop it normally)
the next time it starts, but if in doubt, check Task Manager for a
lingering `ffmpeg.exe`.

### Keeping the playout machine's CPU free

Both the relay and the snapshot run ffmpeg on whichever machine hosts the
bridge — usually the Air Pro box itself, which is the last place you want
avoidable load. Two mitigations, in order of effectiveness:

1. Set `"CopyCodec": true` if your source is already H.264/AAC. This drops
   `libx264` re-encoding entirely and passes the stream through, which is
   dramatically cheaper.
2. Run the bridge on a **second machine** that can reach both the Air Pro
   control port and the m3u8/SRT source. Nothing in the design requires it
   to be on the playout box.

## Extending to playlist / clip transport control

This bridge, and the Cinegy example repo it's based on, only demonstrate
**Titler graphics control** (`SHOW` / `HIDE` / `EXIT_SCENE_LOOP` on `*GFX_n`
devices) and the **postbox** live-variable channel. The same
`/video/command` endpoint is understood to also carry playlist transport
commands (play, pause, cue, skip) in Cinegy's Air Remote Control API, but no
example of those Device/Cmd values ships in the public repo, so none are
hard-coded here.

If you need playlist transport from Telegram too:

1. Confirm the exact `Device`/`Cmd`/`Op1` values with Cinegy support or
   their Air Remote Control API documentation.
2. Either add a dedicated function to `Modules/CinegyAirTitler.psm1` (same pattern
   as `Show-TitlerTemplate`), or use the admin-only `/cmd <Device> <Cmd>
   [Op1]` command already wired up as a generic passthrough to
   `Send-AirCommand`.
3. Add a matching case to the `switch` in `TelegramBridge.ps1` once you're
   confident in the values, so operators get a friendly command instead of
   the raw `/cmd` escape hatch.

## Security notes

- This bridge is for one-to-one Telegram chats only. Updates from groups,
  supergroups, and channels are ignored before authorization or dispatch.
- **The bot token is the crown jewel.** Anyone holding it *is* the bot: they
  can read everything sent to it and impersonate it to your admins. Rotate
  the current one (see the warning in Setup), keep it out of source control
  (`.gitignore` covers `config.json`) and out of screenshots.
- DPAPI protection is optional and disabled by default. Enable
  `EnableDpapiSecrets` from the administrator Settings screen while the bridge
  is running under its final task/service account, or run
  `pwsh -File .\scripts\Protect-BridgeSecrets.ps1 -Confirm:$false` as that same account.
  The resulting `secrets.dpapi.json` can be decrypted only by that Windows
  identity on that machine; changing the service account requires disabling
  the option first or migrating again under the new account. Keep the protected
  `config.json.pre-dpapi.bak` offline until the migration is verified, then
  remove it through your normal secure-retention procedure.
- The whitelists are the only access control — anyone on them can put
  graphics on air. Keep the operator group small.
- Authorization is evaluated against the **user id**, not just the chat id,
  when `RequireUserLevelAuth` is on (default). Turning it off restores the
  old chat-level-only behaviour, which means whitelisting a group authorizes
  every member of that group — only do that deliberately.
- Admin-gated separately: the Settings screen, live relay controls, the
  audit log, and `/أمر` (which can send any Device/Cmd pair the engine
  accepts). `/أمر` can also be disabled outright via `EnableRawCommand`.
- Text values from chat are XML-escaped before being sent (see
  `Escape-XmlValue` in the module) to avoid malformed XML or injected markup
  breaking the request, but there's no content moderation — anyone
  authorized can put arbitrary text on air. That's a chat-membership problem
  to manage on the Telegram side, not something the script can fix.
- Runtime commands and failures are appended to `LogPath` (rotated at
  `LogMaxSizeMB`, keeping `LogKeepFiles` generations). Permanent structured
  control and security events are written separately to `logs/audit.jsonl`,
  with secrets redacted and air-operation correlation ids preserved. The last `AuditTrailSize` actions are also
  readable in-chat via 📜 السجل.
- Self-service access requests are rate-limited (`MaxPendingApprovals`),
  expire (`PendingApprovalExpiryHours`), and can be disabled
  (`EnableSelfServiceRequests`).
`Run-Checks.ps1` passes a temporary runtime directory to the bridge. Tests do
not read or write the live `logs/onair.json`, schedule, draft, usage, or log
files.
# إدارة شريط الأخبار

عند تفعيل `EnableNewsTickerManagement` يظهر زر Telegram دائم باسم `📰 إدارة شريط الأخبار`. يعمل التحرير في مسودة واحدة مقفلة ولا يكتب إلى `NewsFilePath` إلا بعد المراجعة وتأكيد النشر. يدعم الإدخال اليدوي واستيراد ملفات TXT بترميز UTF-8؛ والفاصل الافتراضي `|` قابل للتغيير من `NewsItemSeparator`. ينشئ النشر نسخة احتياطية ويرفض الكتابة إذا تغيّر الملف خارجيًا منذ فتح المسودة.

## License

MIT — see [`LICENSE`](LICENSE). To report a vulnerability privately, see
[`SECURITY.md`](SECURITY.md).
